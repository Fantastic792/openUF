#!/bin/sh
# openuf channel [stable|beta] -- which openUF package feed this router follows.
#
#   stable  final releases only     (.../openUF/apk/packages.adb), the default
#   beta    betas and final releases (.../openUF/apk-beta/packages.adb)
#
# No argument prints the current one. Only openUF's feed line changes, and the
# package lists are refreshed in the background, so the next `apk upgrade` or
# LuCI's Updates tab offers that channel's newest openUF. Going back to stable
# keeps an installed beta until a newer stable release comes out.
ETC=${OPENUF_APK_ETC:-/etc/apk}
# Word-split on purpose below: these paths have no spaces.
files=$(grep -lsE '/openUF/apk(-beta)?/packages\.adb' "$ETC/repositories" "$ETC"/repositories.d/*.list)
[ -n "$files" ] || { echo "openuf: this router has no openUF package feed (installed from files)" >&2; exit 1; }

case "$1" in
	"")
		if grep -qs '/openUF/apk-beta/' $files; then echo beta; else echo stable; fi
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
	stable) sed -i 's|/openUF/apk-beta/packages\.adb|/openUF/apk/packages.adb|' $files || exit 1 ;;
	beta)   sed -i 's|/openUF/apk/packages\.adb|/openUF/apk-beta/packages.adb|' $files || exit 1 ;;
	*) echo "usage: openuf channel [stable|beta]" >&2; exit 2 ;;
esac
echo "$1"
[ -n "$OPENUF_APK_ETC" ] && exit 0   # tests: no package manager to poke
touch /tmp/openuf-apk-update
(apk update >/dev/null 2>&1 &)
