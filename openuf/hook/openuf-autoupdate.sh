#!/bin/sh
# openuf-autoupdate.sh -- openUF's own update for selfupdate.lua (the
# controller's Update button; option controller_updates).
#
#   look            write the newer openUF the feed offers to /tmp/openuf-offer
#                   (empty: none); the package lists are refreshed once a day
#   start VERSION   run the update detached, from a copy: the package replaces
#                   this file and restarts the daemon that called it
#   run VERSION     dry run, install, watch the new daemon, put the old files
#                   back when it does not run
#   own             `openuf install-update`: the same, by hand
#   boot            put the old files back after a power cut half way
#   refresh         refresh the package lists; fails only when openUF's own did not come
#
# Only packages of openUF's own, from the feed this router already has. The files
# go back from a copy made here: the feed keeps one version only, and a broken
# update may have cut the network. The copy is on flash, with a uci-defaults
# script (OpenWrt runs those at boot) that puts it back: a power cut may leave
# no openUF that could. Not under /etc/openuf, which a sysupgrade keeps.
R=$OPENUF_ROOT   # tests: another root
OWN="openuf luci-app-openuf luci-theme-halo"
OFFER=$R/tmp/openuf-offer
FAILED=$R/etc/openuf/update-failed
LOG=$R/tmp/openuf-update.log
STATUS=$R/tmp/openuf-status
KEEP=$R/usr/lib/openuf-rollback   # there only while an update is not proven
BOOT=$R/etc/uci-defaults/00-openuf-rollback
LOCK=$R/tmp/openuf-update.lock
DB=$R/lib/apk/db/installed
START_SECS=${OPENUF_START_SECS:-120}     # until the new daemon ends a first cycle
ANSWER_SECS=${OPENUF_ANSWER_SECS:-600}   # until the controller answers it (a mesh parent may be updating too)
STEADY_SECS=${OPENUF_STEADY_SECS:-30}    # and still answers this much later

# "name version-rN" of every newer own package.
newer() {
	for p in $OWN; do
		apk list -u "$p" 2>/dev/null | sed -n "s/^$p-\([0-9][^ ]*-r[0-9]*\) .*/$p \1/p"
	done
}
# apk fails when any list fails; OpenWrt's own, on a slow mirror, say nothing about ours.
refresh() {
	out=$(apk --wait 60 update 2>&1) && return 0
	echo "$out" | grep -q 'distinct packages available' \
		&& ! echo "$out" | grep -qE '^WARNING: .*/openUF/apk(-beta|-alpha)?/packages[.]adb'
}
say() { echo "$*" >> "$LOG"; logger -t openuf-update "$*"; }
status() { sed -n "s/^$1=\([0-9]*\).*/\1/p" "$STATUS" 2>/dev/null; }
files() { cat "$R"/lib/apk/packages/openuf.list "$R"/lib/apk/packages/luci-app-openuf.list \
	"$R"/lib/apk/packages/luci-theme-halo.list 2>/dev/null | grep -v '^/etc/config/' | sort -u; }

# 0 once the restarted daemon works; else the reason. $1: "answer" when the
# controller has to answer it, "run" when it did not answer the old one either.
healthy() {
	rm -f "$STATUS"
	"$R/etc/init.d/openuf" restart >/dev/null 2>&1 9>&-
	t=0 first=0 pid=""
	while :; do
		ok=$(status last_ok); ok=${ok:-0}
		if [ "$1" = run ] && [ -f "$STATUS" ]; then
			# One process all along: a crashing one is started again and again.
			now=$(pgrep -f 'lua inform[.]lua' | head -1)
			[ -n "$now" ] && [ "$now" = "$pid" ] || { pid=$now; first=$t; }
			[ -n "$pid" ] && [ $t -ge $((first + STEADY_SECS)) ] && return 0
		elif [ "$1" = run ]; then
			:
		elif [ "$first" -gt 0 ]; then
			[ "$ok" -ge $((first + STEADY_SECS)) ] && return 0
		elif [ "$ok" -gt 0 ]; then
			first=$ok
		fi
		[ $t -ge "$START_SECS" ] && [ ! -f "$STATUS" ] && { why="the new daemon did not run"; return 1; }
		if [ $t -ge "$ANSWER_SECS" ]; then
			why="the controller did not answer the new daemon"
			[ "$1" = run ] && why="the new daemon does not keep running"
			return 1
		fi
		sleep 2; t=$((t + 2))
	done
}

# 0 when installing $pk changes openUF's own packages only; else the reason.
# Exact versions: `apk add --upgrade` would take every dependency along.
dry_run() {
	plan=$(apk --wait 60 add --simulate $pk 2>&1) || { echo "$plan" >> "$LOG"; why="the dry run failed"; return 1; }
	echo "$plan" >> "$LOG"
	bad=$(echo "$plan" | grep -E '^\( *[0-9]+/[0-9]+\) ' | sed 's/^([^)]*) //' \
		| grep -vE '^Upgrading (openuf|luci-app-openuf|luci-theme-halo) ' \
		| grep -vE '^Installing ' ; echo "$plan" \
		| sed -n 's/^([^)]*) \(Installing \(kmod-\|kernel\|base-files\|busybox\|libc\|wpad\|hostapd\).*\)/\1/p')
	[ -z "$bad" ] || { why="would change more than openUF: $(echo "$bad" | head -1)"; return 1; }
}

# Free space, a copy of openUF's files on flash, and the boot script, in that
# order; $KEEP appears only when it is whole. Else the reason.
save() {
	rm -rf "$KEEP.new"; mkdir -p "$KEEP.new" "${BOOT%/*}"
	files > "$KEEP.new/old"
	(cd "$R/" && { sed 's#^/##' "$KEEP.new/old"; ls lib/apk/packages/openuf.* lib/apk/packages/luci-app-openuf.* \
		lib/apk/packages/luci-theme-halo.* lib/apk/db/* etc/apk/world; } 2>/dev/null \
		| while read -r f; do [ -e "$f" ] || [ -L "$f" ] && echo "$f"; done > "$KEEP.new/list"
		tar czf "$KEEP.new/old.tar.gz" -T "$KEEP.new/list") 2>/dev/null \
		&& cp "$0" "$KEEP.new/update.sh" \
		|| { rm -rf "$KEEP.new"; why="not enough room: no copy of the old version fits"; return 1; }
	# apk writes each new file beside the old one, so both have to fit.
	need=$(cd "$R/" && tr '\n' '\0' < "$KEEP.new/list" | xargs -0 ls -ln | awk '{ n += $5 } END { print int(n / 1024) + 256 }')
	free=$(df -k "$R/usr/lib" | awk 'END { print $(NF-2) }')
	[ "$free" -ge "$need" ] || { rm -rf "$KEEP.new"; why="not enough room: $need KB needed, $free KB free"; return 1; }
	sync; mv "$KEEP.new" "$KEEP"
	cat > "$BOOT" <<-'EOF'
		# An openUF update was cut off: the old version goes back.
		[ -f "$OPENUF_ROOT/usr/lib/openuf-rollback/update.sh" ] || return 0
		sh "$OPENUF_ROOT/usr/lib/openuf-rollback/update.sh" boot
	EOF
	sync
}

# The update is settled, one way or the other. On flash before the copy goes.
settle() { sync; mv "$KEEP" "$KEEP.new"; rm -rf "$BOOT" "$KEEP.new"; }

put_back() {
	files > "$KEEP/new"
	# Another package change since ours: leave the package database alone.
	# (-X, not --exclude: OpenWrt's tar has only the short one.)
	# shortcut: cut off inside apk there is no sum, and the database goes back
	# too; a package added by hand before the next boot or update is forgotten.
	: > "$KEEP/skip"; [ ! -s "$KEEP/sum" ] || [ "$(md5sum < "$DB")" = "$(cat "$KEEP/sum")" ] \
		|| echo 'lib/apk/db/*' > "$KEEP/skip"
	tar xzf "$KEEP/old.tar.gz" -C "$R/" -X "$KEEP/skip"; rc=$?
	[ $rc = 0 ] || say "could not put every old file back; the next boot tries again"
	# What only the new version had.
	grep -vxF -f "$KEEP/old" "$KEEP/new" | while read -r f; do rm -f "$R$f"; done
	say "openUF $(cat "$R/usr/lib/openuf/VERSION") is back"
	return $rc
}
restart() {
	[ -x "$R/etc/init.d/rpcd" ] && "$R/etc/init.d/rpcd" restart >/dev/null 2>&1 9>&-
	rm -f "$STATUS"
	"$R/etc/init.d/openuf" restart >/dev/null 2>&1 9>&-
}

# One at a time. A lock, not a file: it is gone with its holder, and apk
# keeps it when only this script was killed.
lock() {
	exec 9> "$LOCK"; flock -n 9 || return 1
	: > "$LOG"
	mkdir -p "${FAILED%/*}"
	# The last one was killed half way, without a reboot since.
	[ ! -d "$KEEP" ] || { say "the last update was cut off"; put_back && settle; restart; }
}

# Install $pk and watch it; the old version goes back when it does not work.
# $1: what healthy() asks for, empty for nothing. 1: nothing changed or back.
install() {
	save || return 1
	say "installing $(echo $pk)"
	apk --wait 60 add $pk >> "$LOG" 2>&1; rc=$?
	md5sum < "$DB" > "$KEEP/sum"
	case "$pk" in openuf=*) v=${pk%%-r[0-9]*}; v=${v#openuf=} ;;
		*) v=$(cat "$R/usr/lib/openuf/VERSION"); [ $rc = 0 ] || v="$v web page" ;; esac
	if [ "$(cat "$R/usr/lib/openuf/VERSION" 2>/dev/null)" != "$v" ]; then
		why="the package was not installed"
	elif [ -z "$1" ] || healthy "$1"; then
		# The exact versions asked for would pin the packages.
		sed -i -E 's/^(openuf|luci-app-openuf|luci-theme-halo)=.*/\1/' "$R/etc/apk/world"
		rm -f "$FAILED"; settle
		say "openUF $v runs"
		return 0
	fi
	say "openUF $v: $why -- going back"
	put_back && settle
	[ -n "$1" ] && restart
	# No download is no fault of that version.
	a=""; [ "$why" = "the package was not installed" ] && a="again "
	echo "$a$v $why" > "$FAILED"
	return 1
}

# A first word that is no version: selfupdate.lua lets the button try again.
again() { say "openUF $want: $1"; echo "again $want $1" > "$FAILED"; exit 1; }
fail() { say "openUF $want: $1"; echo "$want $1" > "$FAILED"; exit 1; }

case "$1" in
look)
	if ! grep -qsE '/openUF/apk(-beta|-alpha)?/packages[.]adb' "$R"/etc/apk/repositories "$R"/etc/apk/repositories.d/*.list; then
		: > "$OFFER"; exit 0
	fi
	stamp=$R/tmp/openuf-apk-update   # shared with the web page's daily look
	if [ -z "$(find "$stamp" -mtime -1 2>/dev/null)" ]; then
		refresh || exit 1   # offline: the last answer stays, tried again next time
		touch "$stamp"
	fi
	newer | sed -n 's/^openuf \(.*\)-r[0-9]*$/\1/p' > "$OFFER.tmp" && mv "$OFFER.tmp" "$OFFER"
	;;
start)
	cp "$0" "$R/tmp/openuf-autoupdate.sh" || exit 1
	ss=""; command -v setsid >/dev/null 2>&1 && ss=setsid
	$ss sh "$R/tmp/openuf-autoupdate.sh" run "$2" </dev/null >/dev/null 2>&1 &
	;;
run)
	want=$2
	lock || exit 1
	# Marked before it starts. A power cut half way is forgiven once (`boot`),
	# so a version that takes the router down is not tried for ever.
	twice=""; grep -qsxF "again $want did not finish" "$FAILED" && twice=" twice"
	echo "$want did not finish$twice" > "$FAILED"
	pk=$(newer | sed 's/ /=/')
	# The daily look may be refreshing the lists: they are empty meanwhile.
	case "$pk" in "openuf=$want-r"*) ;; *) refresh; pk=$(newer | sed 's/ /=/') ;; esac
	case "$pk" in "openuf=$want-r"*) ;; *) again "is not what the feed offers now" ;; esac
	dry_run || { case "$why" in would*) fail "$why" ;; *) again "$why" ;; esac; }
	install answer && exit 0
	case "$why" in "not enough room"*) again "$why" ;; esac
	exit 1
	;;
own)
	lock || { logger -t openuf-update "another openUF update is running"; exit 1; }
	# Waits for a refresh still running (`openuf channel`); the feed keeps one
	# version only, so an old list names a file that is gone. Offline: go on.
	apk --wait 60 update >> "$LOG" 2>&1
	pk=$(newer | sed 's/ /=/')
	rc=0
	# Only what the old version managed is asked of the new one.
	ask=""
	if "$R/etc/init.d/openuf" running >/dev/null 2>&1; then
		ask=run; ok=$(status last_ok); bad=$(status last_fail)
		[ "${ok:-0}" -gt "${bad:-0}" ] && ask=answer
	fi
	if [ -z "$pk" ]; then
		say "openUF is up to date"
	elif ! dry_run || ! install "$ask"; then
		say "openUF was not updated: $why"; rc=1
	fi
	echo "exit $rc" >> "$LOG"
	exit $rc
	;;
boot)
	[ -d "$KEEP" ] || exit 0
	say "the power went during an update"
	put_back || exit 1
	sed -i 's/^[0-9][^ ]* did not finish$/again &/' "$FAILED" 2>/dev/null
	settle
	;;
refresh) refresh ;;
*) echo "usage: openuf-autoupdate.sh look | start VERSION | run VERSION | own | boot | refresh" >&2; exit 2 ;;
esac
