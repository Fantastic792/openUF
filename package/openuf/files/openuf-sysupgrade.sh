# Sourced by /sbin/sysupgrade (include /lib/upgrade). A plain OpenWrt image has
# no openUF, and sysupgrade keeps neither the feed line nor its key, so the AP
# would drop off the controller. Before the flash: the package names, the feed
# and a first-boot script go along with the settings (the idea is
# ipankajkumar93/flux's lib/upgrade/flux.sh). Not for a backup, and apk only:
# there is no .ipk feed to install from.
openuf_keep_packages() {
	[ -n "$IMAGE" ] && [ -z "$CONF_BACKUP" ] && [ "${CONF_BACKUP_LIST:-0}" -eq 0 ] || return 0
	local feeds f
	feeds=$(grep -lsE '/openUF/apk(-beta|-alpha)?/packages[.]adb' /etc/apk/repositories.d/*.list | grep -v '/distfeeds[.]list$')
	[ -n "$feeds" ] && [ -f /etc/apk/world ] || return 0
	mkdir -p /etc/openuf /etc/uci-defaults
	# World lines are a name, maybe with a version, or !name for "never this one".
	{ echo openuf; sed 's/[=<>~@].*//' /etc/apk/world \
		| grep -E '^(luci-app-openuf|luci-theme-halo|luasec|kmod-leds-gpio|!?wpad.*)$'; } > /etc/openuf/reinstall
	cp /usr/lib/openuf/hook/openuf-reinstall.sh /etc/uci-defaults/99-openuf-reinstall || return 0
	# The keep list is already made when this runs, so each file is named.
	for f in $feeds /etc/apk/keys/openuf-feed.pem /etc/openuf/reinstall /etc/uci-defaults/99-openuf-reinstall; do
		[ -f "$f" ] && echo "$f" >> "$1"
	done
	return 0
}
sysupgrade_init_conffiles="$sysupgrade_init_conffiles openuf_keep_packages"
