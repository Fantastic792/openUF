#!/bin/sh
# openuf channel [stable|beta|alpha] -- which openUF package feed this router follows.
#
#   stable  final releases only               (.../openUF/apk/packages.adb), the default
#   beta    betas and final releases          (.../openUF/apk-beta/packages.adb)
#   alpha   feature test builds, betas, finals (.../openUF/apk-alpha/packages.adb)
#
# No argument prints the current one. Only openUF's feed line changes, and the
# package lists are refreshed in the background, so the next `apk upgrade` or
# LuCI's Updates tab offers that channel's newest openUF. Going back keeps an
# installed build until a newer one comes out on the chosen channel (apk does
# not downgrade by itself).
ETC=${OPENUF_APK_ETC:-/etc/apk}
# Word-split on purpose below: these paths have no spaces.
files=$(grep -lsE '/openUF/apk(-beta|-alpha)?/packages\.adb' "$ETC/repositories" "$ETC"/repositories.d/*.list)
[ -n "$files" ] || { echo "openuf: this router has no openUF package feed (installed from files)" >&2; exit 1; }

case "$1" in
	"")
		if grep -qs '/openUF/apk-alpha/' $files; then echo alpha
		elif grep -qs '/openUF/apk-beta/' $files; then echo beta
		else echo stable; fi
		exit 0
		;;
	check)
		# `openuf check-update`: refresh the lists now, then say what is offered.
		touch /tmp/openuf-apk-update 2>/dev/null
		apk update >/dev/null 2>&1 || { echo "Could not refresh the package lists: is the device online?"; exit 1; }
		v=$(apk list -u openuf 2>/dev/null | sed -n 's/^openuf-\([0-9][^ ]*\)-r[0-9]* .*/\1/p')
		if [ -n "$v" ]; then echo "Update available: openUF $v"; else echo "openUF is up to date"; fi
		exit 0
		;;
	install)
		# `openuf install-update`: openUF's own installed packages only, never the
		# whole system. Detached, logged to /tmp/openuf-update.log: upgrading
		# luci-app-openuf restarts the web server, which would cut off the page's
		# call and with it a foreground apk halfway through.
		pk=""
		for p in openuf luci-app-openuf luci-theme-halo; do
			apk list -I "$p" 2>/dev/null | grep -q "^$p-[0-9]" && pk="$pk $p"
		done
		[ -n "$pk" ] || { echo "No openUF package is installed from the feed."; exit 1; }
		ss=""; command -v setsid >/dev/null 2>&1 && ss=setsid
		$ss sh -c 'apk add --upgrade "$@" > /tmp/openuf-update.log 2>&1; echo "exit $?" >> /tmp/openuf-update.log' _ $pk \
			</dev/null >/dev/null 2>&1 &
		echo "Installing:$pk"
		exit 0
		;;
	stable|beta|alpha)
		dir=apk; [ "$1" = stable ] || dir=apk-$1
		sed -i -E "s#/openUF/apk(-beta|-alpha)?/packages\.adb#/openUF/$dir/packages.adb#" $files || exit 1
		;;
	*) echo "usage: openuf channel [stable|beta|alpha]" >&2; exit 2 ;;
esac
echo "$1"
[ -n "$OPENUF_APK_ETC" ] && exit 0   # tests: no package manager to poke
touch /tmp/openuf-apk-update
(apk update >/dev/null 2>&1 &)
