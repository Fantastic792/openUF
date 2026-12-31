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
#   own             `openuf install-update`: dry run and install, by hand
#   refresh         refresh the package lists; fails only when openUF's own did not come
#
# Only packages of openUF's own, from the feed this router already has. The files
# go back from a copy made here: the feed keeps one version only, and a broken
# update may have cut the network. shortcut: the copy is in RAM, so a power cut
# in these minutes leaves the new version in place; keep it on flash if that
# is ever seen.
R=$OPENUF_ROOT   # tests: another root
OWN="openuf luci-app-openuf luci-theme-halo"
OFFER=$R/tmp/openuf-offer
FAILED=$R/etc/openuf/update-failed
LOG=$R/tmp/openuf-update.log
STATUS=$R/tmp/openuf-status
KEEP=$R/tmp/openuf-rollback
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

# 0 once the restarted daemon works; else the reason.
healthy() {
	rm -f "$STATUS"
	"$R/etc/init.d/openuf" restart >/dev/null 2>&1
	t=0 first=0
	while :; do
		ok=$(status last_ok); ok=${ok:-0}
		if [ "$first" -gt 0 ]; then
			[ "$ok" -ge $((first + STEADY_SECS)) ] && return 0
		elif [ "$ok" -gt 0 ]; then
			first=$ok
		fi
		[ $t -ge "$START_SECS" ] && [ ! -f "$STATUS" ] && { why="the new daemon did not run"; return 1; }
		[ $t -ge "$ANSWER_SECS" ] && { why="the controller did not answer the new daemon"; return 1; }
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

put_back() {
	files > "$KEEP/new"
	# Another package change since ours: leave the package database alone.
	# (-X, not --exclude: OpenWrt's tar has only the short one.)
	: > "$KEEP/skip"; [ "$(md5sum < "$DB")" = "$sum" ] || echo 'lib/apk/db/*' > "$KEEP/skip"
	tar xzf "$KEEP/old.tar.gz" -C "$R/" -X "$KEEP/skip" || say "could not put every old file back"
	# What only the new version had.
	grep -vxF -f "$KEEP/old" "$KEEP/new" | while read -r f; do rm -f "$R$f"; done
	[ -x "$R/etc/init.d/rpcd" ] && "$R/etc/init.d/rpcd" restart >/dev/null 2>&1
	rm -f "$STATUS"
	"$R/etc/init.d/openuf" restart >/dev/null 2>&1
	say "openUF $(cat "$R/usr/lib/openuf/VERSION") is back"
}

fail() { say "openUF $want: $1"; echo "$want $1" > "$FAILED"; rm -rf "$KEEP"; exit 1; }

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
	mkdir "$KEEP" 2>/dev/null || exit 1   # one at a time
	: > "$LOG"
	mkdir -p "${FAILED%/*}"
	# Marked before it starts: a power cut half way counts as the one try.
	echo "$want did not finish" > "$FAILED"
	pk=$(newer | sed 's/ /=/')
	case "$pk" in "openuf=$want-r"*) ;; *) fail "is not what the feed offers now" ;; esac

	dry_run || fail "$why"

	files > "$KEEP/old"
	(cd "$R/" && { sed 's#^/##' "$KEEP/old"; ls lib/apk/packages/openuf.* lib/apk/packages/luci-app-openuf.* \
		lib/apk/packages/luci-theme-halo.* lib/apk/db/* etc/apk/world; } 2>/dev/null \
		| while read -r f; do [ -e "$f" ] || [ -L "$f" ] && echo "$f"; done > "$KEEP/list"
		tar czf "$KEEP/old.tar.gz" -T "$KEEP/list") || fail "no room to keep the old version"
	cp "$R/etc/apk/world" "$KEEP/world"

	say "installing openUF $want"
	apk --wait 60 add $pk >> "$LOG" 2>&1
	sum=$(md5sum < "$DB")
	if [ "$(cat "$R/usr/lib/openuf/VERSION" 2>/dev/null)" != "$want" ]; then
		why="the package was not installed"
	elif healthy; then
		# The exact versions asked for would pin the packages.
		cp "$KEEP/world" "$R/etc/apk/world"
		rm -rf "$FAILED" "$KEEP"
		say "openUF $want runs"
		exit 0
	fi
	say "openUF $want: $why -- going back"
	put_back
	fail "$why"
	;;
own)
	[ -d "$KEEP" ] && { say "the controller's update is running"; exit 1; }
	: > "$LOG"
	# Waits for a refresh still running (`openuf channel`); the feed keeps one
	# version only, so an old list names a file that is gone. Offline: go on.
	apk --wait 60 update >> "$LOG" 2>&1
	pk=$(newer | sed 's/ /=/')
	rc=0
	if [ -z "$pk" ]; then
		say "openUF is up to date"
	elif dry_run; then
		apk --wait 60 add $pk >> "$LOG" 2>&1; rc=$?
		# The exact versions asked for would pin the packages.
		sed -i -E 's/^(openuf|luci-app-openuf|luci-theme-halo)=.*/\1/' "$R/etc/apk/world"
	else
		say "openUF was not updated: $why"; rc=1
	fi
	echo "exit $rc" >> "$LOG"
	exit $rc
	;;
refresh) refresh ;;
*) echo "usage: openuf-autoupdate.sh look | start VERSION | run VERSION | own | refresh" >&2; exit 2 ;;
esac
