#!/bin/sh
# openuf-reinstall.sh -- installs openUF again after an OpenWrt firmware update.
#
# Not run by hand. Before the update /lib/upgrade/openuf.sh copies this file to
# /etc/uci-defaults/, whose scripts OpenWrt sources at boot and deletes once they
# succeed: ending in failure keeps it for the next boot, until openUF is back.
[ -s /etc/openuf/reinstall ] || exit 0
(
	log() { logger -t openuf-reinstall "$*"; }
	add_all() {
		# openUF needs the full wpad: in one step, or the basic one stays in the way.
		apk add $(grep -E '^openuf$|wpad' /etc/openuf/reinstall) || return 1
		for p in $(grep -vE '^openuf$|wpad' /etc/openuf/reinstall); do
			apk add "$p" || log "$p could not be installed"
		done
	}
	log "a firmware update left openUF out: installing it again"
	until apk update && add_all; do
		log "no feed or no package yet, next try in 20 s"
		sleep 20   # the first try is before the network is up
	done
	rm -f /etc/openuf/reinstall /etc/uci-defaults/99-openuf-reinstall
	# openUF refused to start if it was unpacked before the full wpad: this
	# enables wpad, adds what is missing and starts openUF.
	/usr/sbin/openuf-deps --install
	/etc/init.d/openuf start   # deps restarts it only when it changed something
	wifi up
	log "openUF is back"
) </dev/null >/dev/null 2>&1 &
exit 1
