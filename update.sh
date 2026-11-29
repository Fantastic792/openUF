#!/bin/sh
# openUF updater — upgrade an installed openUF in place, on the device, keeping
# its identity, its configuration and its adoption.
#
#   openuf-update                        # the latest release, sha256-checked
#   openuf-update --ref v1.2.0           # that release instead, sha256-checked
#   openuf-update --branch main --unverified   # a branch: no checksum, so say so
#   openuf-update --from /tmp/x.tar.gz   # a tarball already on the device
#   openuf-update --from /tmp/openUF     # an unpacked tree already on the device
#   openuf-update --check                # show what is installed; change nothing
#   openuf-update --no-rollback          # keep a failed update in place for debugging
#
# What it does, in this order:
#
#   1. fetch and unpack (or take --from), and refuse a tree with no install.sh
#   2. back up /opt/openuf and /etc/openuf to a tarball in /tmp
#   3. sh install.sh install  -- which KEEPS the device's conf.lua, and with it
#      the modelmap, and with THAT the identity MAC the controller adopted the
#      device under (CLAUDE.md, "lan_cpueth decides IDENTITY"). state.json is
#      never touched. That is what makes this safe on an adopted AP: nothing
#      to re-adopt, nothing to re-provision.
#   4. restart the service and WAIT for the new daemon to complete an inform
#      cycle (it writes /tmp/openuf-status after each one)
#   5. if it does not within the deadline, put the backup back and restart
#      the old version, loudly
#
# Nothing here touches the network config or the radios. A daemon restart
# between two ten-second informs is invisible to the controller and to
# clients: `wifi reload` only ever happens on a config push.
#
# Busybox ash. Check with `bash -n update.sh && dash -n update.sh`.

set -u

OPENUF_REPO=${OPENUF_REPO:-Fantastic792/openUF}
# A release tag; empty is the latest release. A release's source archive is
# checked against its SHA256SUMS; a branch (codeload) has no checksum, so it
# is only taken when asked for by name, and said to be unverified.
OPENUF_REF=${OPENUF_REF:-}
OPENUF_BRANCH=${OPENUF_BRANCH:-}
OPENUF_TARBALL_URL=${OPENUF_TARBALL_URL:-}
OPENUF_TARBALL_SHA256=${OPENUF_TARBALL_SHA256:-}

INSTALL_DIR=/opt/openuf
STATE_DIR=/etc/openuf
STATUS_FILE=/tmp/openuf-status
HEALTH_DEADLINE=75      # seconds to wait for the new daemon's first completed cycle

say()  { printf '%s\n' "$*"; }
ok()   { printf '  ok    %s\n' "$*"; }
info() { printf '  ..    %s\n' "$*"; }
warn() { printf '  warn  %s\n' "$*" >&2; }
die()  { printf '\nerror %s\n' "$*" >&2; exit 1; }

# ─── Options ────────────────────────────────────────────────────────────────
FROM=""
CHECK=0
UNVERIFIED=0
ROLLBACK=1
RESTART=1
KEEP_WORK=0
while [ $# -gt 0 ]; do
	case "$1" in
		--from)        shift; [ $# -gt 0 ] || die "--from needs a path"; FROM=$1 ;;
		--ref)         shift; [ $# -gt 0 ] || die "--ref needs a release tag"; OPENUF_REF=$1 ;;
		--branch)      shift; [ $# -gt 0 ] || die "--branch needs a branch name"; OPENUF_BRANCH=$1 ;;
		--unverified)  UNVERIFIED=1 ;;
		--check)       CHECK=1 ;;
		--no-rollback) ROLLBACK=0 ;;
		--no-restart)  RESTART=0 ;;
		--keep-work)   KEEP_WORK=1 ;;
		-h|--help)     sed -n '2,31p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
		*)             die "unknown option: $1 (see --help)" ;;
	esac
	shift
done
[ -n "$OPENUF_BRANCH" ] && [ -z "$OPENUF_TARBALL_URL" ] \
	&& OPENUF_TARBALL_URL="https://codeload.github.com/$OPENUF_REPO/tar.gz/$OPENUF_BRANCH"
if [ -n "$OPENUF_REF" ]; then
	OPENUF_RELEASE_URL="https://api.github.com/repos/$OPENUF_REPO/releases/tags/$OPENUF_REF"
else
	OPENUF_RELEASE_URL="https://api.github.com/repos/$OPENUF_REPO/releases/latest"
fi

# ─── What is installed ──────────────────────────────────────────────────────
status_val() { sed -n "s/^$1=//p" "$STATUS_FILE" 2>/dev/null | head -1; }
installed_build() { cat "$INSTALL_DIR/BUILD" 2>/dev/null || echo "unknown (no BUILD stamp)"; }
installed_modelmap() {
	sed -n 's/^dev = dofile("modelmap\/\(.*\)\.lua")$/\1/p' "$INSTALL_DIR/conf.lua" 2>/dev/null | head -1
}

show_installed() {
	say "== installed"
	if [ ! -f "$INSTALL_DIR/conf.lua" ]; then
		say "  openUF is not installed in $INSTALL_DIR (run setup.sh or install.sh first)"
		return 1
	fi
	say "  build       $(installed_build)"
	say "  modelmap    $(installed_modelmap)"
	if [ -f "$STATE_DIR/state.json" ]; then
		say "  adopted     $(grep -q '"adopted":true' "$STATE_DIR/state.json" && echo yes || echo no)"
		say "  identity    $(sed -n 's/.*"mac":"\([^"]*\)".*/\1/p' "$STATE_DIR/state.json")"
	fi
	if [ -f "$STATUS_FILE" ]; then
		_now=$(date +%s); _ok=$(status_val last_ok); _fail=$(status_val last_fail)
		[ -n "$_ok" ] && [ "$_ok" -gt 0 ] 2>/dev/null \
			&& say "  last inform $((_now - _ok))s ago ($(status_val last_type)), cfgversion $(status_val cfgversion)"
		[ -n "$_fail" ] && [ "$_fail" -gt 0 ] 2>/dev/null \
			&& say "  last fail   $((_now - _fail))s ago: $(status_val last_fail_msg)"
	else
		say "  status      no $STATUS_FILE yet (daemon older than this updater, or not running)"
	fi
	_n=$(ps w 2>/dev/null | grep -E 'lua (inform|announce)\.lua' | grep -vc grep)
	say "  daemons     $_n running"
	if [ -f /etc/openuf/plugins/rrb-unifi.lua ]; then
		say "  rrb-unifi   plugin installed$( /etc/init.d/rrb-unifi running >/dev/null 2>&1 && echo ', translator running' || echo ', translator not running') (802.11r with genuine UniFi APs)"
	fi
	return 0
}

if [ "$CHECK" = 1 ]; then
	show_installed
	exit $?
fi

[ "$(id -u 2>/dev/null || echo 0)" = 0 ] || die "must run as root."
# A package install: /usr/lib/openuf holds the tree, and since 2026-11-02
# /opt/openuf is a LINK to it (for plugin installers that look there). This
# updater's rm -rf and copy would otherwise run through the link into the
# package's files, or remove the link; a package is upgraded as a package.
if [ -L "$INSTALL_DIR" ] || [ -f /usr/lib/openuf/inform.lua ]; then
	die "openUF is installed as the openuf package (/usr/lib/openuf; $INSTALL_DIR is a link to it).
       Upgrade it with the package manager (apk add --allow-untrusted ./openuf-<version>.apk,
       or opkg install ./openuf_<version>_all.ipk), not with this updater.
       To test a working tree on it, use tools/hotpatch.sh from the dev machine instead."
fi
[ -f "$INSTALL_DIR/conf.lua" ] || die "openUF is not installed in $INSTALL_DIR -- this updates an existing install; use setup.sh for a first install."
command -v lua >/dev/null 2>&1 || die "lua not found; the installed openUF could not have been running either."

show_installed
BUILD_BEFORE=$(installed_build)

# ─── Source ─────────────────────────────────────────────────────────────────
# fetch, sha256_of, check_sha256 and release_asset: the same as setup.sh's.
# Certificate validation always: no retry without it (it made what runs as
# root anyone's on the path); an image with no CA bundle is told to add one.
fetch() {
	_url=$1; _dst=$2
	if command -v uclient-fetch >/dev/null 2>&1; then
		uclient-fetch -q -O "$_dst" "$_url" 2>/dev/null && return 0
	fi
	if command -v curl >/dev/null 2>&1; then
		curl -fsSL -o "$_dst" "$_url" 2>/dev/null && return 0
	fi
	if command -v wget >/dev/null 2>&1; then
		wget -q -O "$_dst" "$_url" 2>/dev/null && return 0
	fi
	if [ ! -s /etc/ssl/certs/ca-certificates.crt ] && ! ls /etc/ssl/certs/*.0 >/dev/null 2>&1; then
		warn "this image has no CA certificates, so no https download can be verified:"
		warn "  opkg update && opkg install ca-bundle   (or: apk add ca-bundle), then run again"
	fi
	return 1
}
sha256_of() {
	if command -v sha256sum >/dev/null 2>&1; then
		sha256sum "$1" | cut -d' ' -f1
	elif command -v openssl >/dev/null 2>&1; then
		openssl dgst -sha256 -r "$1" | cut -d' ' -f1
	else
		return 1
	fi
}
check_sha256() {
	_n=$(basename "$1")
	_want=$(awk -v f="$_n" '$2 == f || $2 == "*" f { print $1; exit }' "$2" 2>/dev/null)
	[ -n "$_want" ] || { warn "$_n is not listed in $(basename "$2")"; return 1; }
	_got=$(sha256_of "$1")
	[ -n "$_got" ] || { warn "no sha256sum or openssl on this image to check $_n with"; return 1; }
	[ "$_got" = "$_want" ] || { warn "$_n: sha256 $_got, but $(basename "$2") says $_want"; return 1; }
	return 0
}
# verify_sums_sig <SHA256SUMS> <SHA256SUMS.sig>: the list was signed by the release
# key built in below (keys/openuf-feed.pem). A checksum that comes from the same place
# as the file only shows the download is whole; the signature shows the maintainer made it.
verify_sums_sig() {
	# Stock OpenWrt 25.12 (mbedtls) has no openssl command: take openssl-util from
	# the system's own signed feed. Small, since lua-openssl needs libopenssl3 anyway.
	if ! command -v openssl >/dev/null 2>&1; then
		info "installing openssl-util to check the release signature with"
		if command -v apk >/dev/null 2>&1; then apk update && apk add openssl-util
		elif command -v opkg >/dev/null 2>&1; then opkg update && opkg install openssl-util
		fi >/dev/null 2>&1
	fi
	command -v openssl >/dev/null 2>&1 || { warn "no openssl on this image to check the signature with"; return 1; }
	_pub="$1.pub"
	feed_pem > "$_pub"
	openssl dgst -sha256 -verify "$_pub" -signature "$2" "$1" >/dev/null 2>&1
}
# The release key: signs SHA256SUMS and the apk feed's index.
feed_pem() {
	cat <<'PEM'
-----BEGIN PUBLIC KEY-----
MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEYJEk/j4lcP30UQBA7Xglqu+8hhkr
XhbAV+eV5dfX/VXbhQ/7nTBrNdPJ7V7mh4OdVyB+GMB48B20r5V9VvdbfA==
-----END PUBLIC KEY-----
PEM
}
release_asset() {
	tr ',' '\n' < "$1" \
		| sed -n 's/.*"browser_download_url"[[:space:]]*:[[:space:]]*"\(http[^"]*\/'"$2"'\)".*/\1/p'
}
# fetch_asset <release.json> <browser_download_url> <dst>: a release file. When
# github.com does not answer, the same file through the API's asset URL: OpenWrt
# 25.12's uclient-fetch drops any response with a header line over 4 KB, and
# github.com's release redirects carry a 4.2 KB Content-Security-Policy line,
# while the API's do not (lab, 2026-11-24). Integrity is
# unchanged: every file is still checked against the signed SHA256SUMS.
fetch_asset() {
	# github.com failed once: each try costs uclient-fetch's 30 s timeout where it never
	# answers (a home network, 2026-11-29: minutes per install), so the rest go to the API.
	if [ -z "${_gh_down:-}" ]; then fetch "$2" "$3" && return 0; _gh_down=1; fi
	_api=$(tr ',' '\n' < "$1" | awk -v want="\"$2\"" '
		match($0, /https:\/\/api\.github\.com\/repos\/[^"]*\/releases\/assets\/[0-9]+/) { u = substr($0, RSTART, RLENGTH) }
		/"browser_download_url"/ && index($0, want) { print u; exit }')
	[ -n "$_api" ] || return 1
	info "github.com did not answer; fetching $(basename "$2") through api.github.com"
	if command -v uclient-fetch >/dev/null 2>&1; then
		uclient-fetch -q --header='Accept: application/octet-stream' -O "$3" "$_api" 2>/dev/null && return 0
	fi
	if command -v curl >/dev/null 2>&1; then
		curl -fsSL -H 'Accept: application/octet-stream' -o "$3" "$_api" 2>/dev/null && return 0
	fi
	return 1
}

WORK="/tmp/openuf-update-$$"
cleanup() {
	[ "$KEEP_WORK" = 1 ] || rm -rf "$WORK"
	return 0
}
trap cleanup EXIT

say ""
say "== source"
SRC=""
if [ -n "$FROM" ]; then
	if [ -d "$FROM" ]; then
		SRC=$FROM
		ok "tree at $SRC"
	elif [ -f "$FROM" ]; then
		mkdir -p "$WORK" && ( cd "$WORK" && tar xzf "$FROM" ) || die "could not unpack $FROM"
		ok "unpacked $FROM"
	else
		die "$FROM is neither a directory nor a file"
	fi
else
	mkdir -p "$WORK" || die "cannot create $WORK"
	_dl_fail="download failed. Check the device's internet access and DNS, or fetch the
      tarball elsewhere and re-run with --from /tmp/<file>."
	if [ -n "$OPENUF_TARBALL_URL" ]; then
		# Asked for by name (--branch, or an archive URL of the caller's).
		info "$OPENUF_TARBALL_URL"
		fetch "$OPENUF_TARBALL_URL" "$WORK/src.tar.gz" || die "$_dl_fail"
		if [ -n "$OPENUF_TARBALL_SHA256" ]; then
			[ "$(sha256_of "$WORK/src.tar.gz")" = "$OPENUF_TARBALL_SHA256" ] \
				|| die "the archive does not match OPENUF_TARBALL_SHA256; not installing it"
			ok "sha256 matches OPENUF_TARBALL_SHA256"
		else
			[ "$UNVERIFIED" = 1 ] || die "$OPENUF_TARBALL_URL has no checksum, so nothing says it is
      genuine. Give one with OPENUF_TARBALL_SHA256, or add --unverified to install it anyway."
			warn "UNVERIFIED source: $OPENUF_TARBALL_URL (--unverified)"
		fi
		_what="$OPENUF_REPO @ ${OPENUF_BRANCH:-$OPENUF_TARBALL_URL}"
	else
		# A release: its source archive, checked against its SHA256SUMS.
		info "$OPENUF_RELEASE_URL"
		fetch "$OPENUF_RELEASE_URL" "$WORK/release.json" || die "$_dl_fail"
		_tgz_url=$(release_asset "$WORK/release.json" 'openuf-[0-9][-.0-9A-Za-z_]*\.tar\.gz' | head -1)
		_sums_url=$(release_asset "$WORK/release.json" 'SHA256SUMS' | head -1)
		[ -n "$_tgz_url" ] || die "the release at $OPENUF_RELEASE_URL has no openuf-<version>.tar.gz"
		[ -n "$_sums_url" ] || die "the release at $OPENUF_RELEASE_URL has no SHA256SUMS to check
      its archive against (a release made before checksums). Use a newer release,
      or --branch <branch> --unverified to update from a branch."
		info "$_tgz_url"
		_tgz="$WORK/$(basename "$_tgz_url")"
		_sig_url=$(release_asset "$WORK/release.json" 'SHA256SUMS\.sig' | head -1)
		[ -n "$_sig_url" ] || die "the release at $OPENUF_RELEASE_URL has no SHA256SUMS.sig, so its
      checksums are not signed. Use a newer release, or --branch <branch> --unverified."
		fetch_asset "$WORK/release.json" "$_tgz_url" "$_tgz" \
			&& fetch_asset "$WORK/release.json" "$_sums_url" "$WORK/SHA256SUMS" \
			&& fetch_asset "$WORK/release.json" "$_sig_url" "$WORK/SHA256SUMS.sig" || die "$_dl_fail"
		verify_sums_sig "$WORK/SHA256SUMS" "$WORK/SHA256SUMS.sig" \
			|| die "SHA256SUMS is not signed by the openUF release key; not installing it"
		ok "SHA256SUMS signature matches the release key"
		check_sha256 "$_tgz" "$WORK/SHA256SUMS" \
			|| die "the source archive does not match the release's SHA256SUMS; not installing it"
		ok "sha256 matches the release's SHA256SUMS"
		mv "$_tgz" "$WORK/src.tar.gz"
		_what="$(basename "$_tgz_url" .tar.gz)"
	fi
	( cd "$WORK" && tar xzf src.tar.gz ) || die "could not unpack the download"
	ok "downloaded $_what"
fi
if [ -z "$SRC" ]; then
	# A codeload tarball unpacks to <repo>-<ref>/; a release tarball (dist.sh)
	# has install.sh at its top level.
	for _c in "$WORK"/install.sh "$WORK"/*/install.sh; do
		[ -f "$_c" ] || continue
		SRC=$(dirname "$_c")
		break
	done
fi
[ -n "$SRC" ] && [ -f "$SRC/install.sh" ] || die "no install.sh in the source -- not an openUF tree"
[ -d "$SRC/openuf" ] || die "$SRC has no openuf/ directory"

# A source tree (not a dist.sh tarball) carries no build stamp; give it one so
# `openuf-update --check` can say what is running afterwards.
if [ ! -f "$SRC/openuf/BUILD" ]; then
	_stamp="${OPENUF_BRANCH:-${OPENUF_REF:-release}} $(date -u +%Y-%m-%dT%H:%MZ)"
	[ -n "$FROM" ] && _stamp="local $(date -u +%Y-%m-%dT%H:%MZ)"
	printf '%s\n' "$_stamp" > "$SRC/openuf/BUILD" 2>/dev/null
fi
BUILD_NEW=$(cat "$SRC/openuf/BUILD" 2>/dev/null || echo unknown)
say "  installed   $BUILD_BEFORE"
say "  new         $BUILD_NEW"

# ─── Preflight ──────────────────────────────────────────────────────────────
say ""
say "== preflight"
FREE_KB=$(df -k "$INSTALL_DIR" 2>/dev/null | awk 'NR==2 {print $4}')
NEED_KB=$(du -sk "$SRC/openuf" 2>/dev/null | awk '{print $1}')
NEED_KB=$(( ${NEED_KB:-300} + 256 ))
if [ -n "$FREE_KB" ] && [ "$FREE_KB" -lt "$NEED_KB" ]; then
	die "only ${FREE_KB} KB free on the overlay, the update needs about ${NEED_KB} KB.
      A full overlay breaks state.json writes and the package database;
      free space first (apk/opkg caches, old backups in /tmp do not count)."
fi
ok "${FREE_KB:-?} KB free on the overlay"

# ─── Backup ─────────────────────────────────────────────────────────────────
BACKUP="/tmp/openuf-backup-$(date +%Y%m%d-%H%M%S).tgz"
# Everything install.sh writes outside the state directory, not only the
# tree: the init scripts (a new version's could otherwise outlive a rollback
# and start the old tree with the new script), the command links, and the
# rc.d links that say which services are enabled. Relative to /, and only
# what exists: tar fails on a missing name.
INSTALLED_FILES="etc/init.d/openuf etc/init.d/openuf-rrb usr/bin/syswrapper.sh usr/bin/openuf
	usr/sbin/openuf-convert usr/sbin/openuf-deps"
BACKUP_PATHS=""
for _p in opt/openuf etc/openuf $INSTALLED_FILES $(cd / && ls -d etc/rc.d/*openuf* 2>/dev/null); do
	if [ -e "/$_p" ] || [ -L "/$_p" ]; then BACKUP_PATHS="$BACKUP_PATHS $_p"; fi
done
tar czf "$BACKUP" -C / $BACKUP_PATHS 2>/dev/null \
	|| die "could not write the backup $BACKUP; not updating without one"
ok "backup $BACKUP ($(wc -c < "$BACKUP" | tr -d ' ') bytes; /tmp is tmpfs, so it is gone at reboot)"

# The tree and the files beside it go first, so what the new version added
# (an init script, an rc.d link) does not survive next to the old version.
restore_backup() {
	warn "restoring $BACKUP"
	rm -rf "$INSTALL_DIR"
	for _p in $INSTALLED_FILES; do rm -f "/$_p"; done
	rm -f /etc/rc.d/*openuf*
	tar xzf "$BACKUP" -C / && ok "previous openUF restored" || warn "RESTORE FAILED -- $BACKUP is intact, unpack it by hand: tar xzf $BACKUP -C /"
	/etc/init.d/openuf restart >/dev/null 2>&1
}

# ─── Install ────────────────────────────────────────────────────────────────
say ""
say "== install"
# No --replace-conf: the device's conf.lua is the point. install.sh also
# installs any dependency a newer version added (kmods, packages), using the
# package manager it finds.
if ! ( cd "$SRC" && sh install.sh install ); then
	warn "install.sh failed"
	[ "$ROLLBACK" = 1 ] && restore_backup
	die "update aborted$( [ "$ROLLBACK" = 1 ] && echo '; the previous version is back' )"
fi

# New options this version knows about that the kept conf.lua does not name.
# Absent options take their documented default, so this is information, not
# an error -- but it is how an operator learns a knob exists.
if [ -f "$INSTALL_DIR/conf.lua.dist" ]; then
	_new=$(grep -oE '^[[:space:]]*[a-z_]+[[:space:]]*=' "$INSTALL_DIR/conf.lua.dist" | tr -d ' \t=' | sort -u | tr '\n' ' ')
	_have=$(grep -oE '^[[:space:]]*[a-z_]+[[:space:]]*=' "$INSTALL_DIR/conf.lua" | tr -d ' \t=' | sort -u | tr '\n' ' ')
	_missing=""
	for _k in $_new; do
		case " $_have " in *" $_k "*) ;; *) _missing="$_missing $_k" ;; esac
	done
	if [ -n "$_missing" ]; then
		info "options in conf.lua.dist that your conf.lua does not set (defaults apply):$_missing"
	fi
fi

[ "$RESTART" = 1 ] || { say ""; ok "installed; not restarted (--no-restart). Run: /etc/init.d/openuf restart"; exit 0; }

# ─── Restart and health ─────────────────────────────────────────────────────
say ""
say "== restart"
RESTART_AT=$(date +%s)
/etc/init.d/openuf restart >/dev/null 2>&1 || warn "init script returned non-zero"

# The new daemon writes $STATUS_FILE after every completed inform cycle. Wait
# for a stamp newer than the restart. A transport failure counts as "alive":
# the loop ran, and a controller that is down would fail the old version the
# same way -- so that is reported, not rolled back.
HEALTH="none"
_waited=0
while [ "$_waited" -lt "$HEALTH_DEADLINE" ]; do
	sleep 5; _waited=$((_waited + 5))
	_ok=$(status_val last_ok); _fail=$(status_val last_fail)
	if [ -n "$_ok" ] && [ "$_ok" -ge "$RESTART_AT" ] 2>/dev/null; then HEALTH="ok"; break; fi
	if [ -n "$_fail" ] && [ "$_fail" -ge "$RESTART_AT" ] 2>/dev/null; then HEALTH="unanswered"; fi
	# Both instances gone is a crash loop, whatever the file says.
	_n=$(ps w 2>/dev/null | grep -E 'lua inform\.lua' | grep -vc grep)
	if [ "$_n" = 0 ] && [ "$_waited" -ge 20 ]; then HEALTH="dead"; break; fi
done

say ""
case "$HEALTH" in
	ok)
		ok "the new daemon completed an inform ($(status_val last_type)) $(( $(date +%s) - $(status_val last_ok) ))s ago"
		ok "updated: $BUILD_BEFORE -> $BUILD_NEW"
		say "  conf.lua kept (modelmap $(installed_modelmap)); state.json untouched; no re-adoption needed."
		say "  backup: $BACKUP"
		;;
	unanswered)
		warn "the new daemon is running but the controller has not answered yet:"
		warn "  $(status_val last_fail_msg)"
		warn "Kept the update -- the old version would face the same controller. Watch with:"
		warn "  logread -f -e openuf        openuf-update --check"
		say "  backup: $BACKUP  (tar xzf $BACKUP -C / && /etc/init.d/openuf restart  to go back)"
		;;
	*)
		warn "the new daemon did not complete a cycle within ${HEALTH_DEADLINE}s (state: $HEALTH)"
		logread 2>/dev/null | grep -E 'openuf|inform|announce' | tail -8 | sed 's/^/    /' >&2
		if [ "$ROLLBACK" = 1 ]; then
			restore_backup
			die "update rolled back to $BUILD_BEFORE"
		else
			die "left in place (--no-rollback). Backup: $BACKUP"
		fi
		;;
esac
