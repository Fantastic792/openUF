#!/bin/sh
# openUF install/uninstall script
#
# Installs the Lua emulator onto a writable OpenWrt device.
# Run from the project root after transferring files to the device.
#
# Usage:
#   ./install.sh install [--bootstrap-adopt] [--replace-conf]
#                           — copy files, enable the openuf
#                             service. An existing /opt/openuf/conf.lua is
#                             KEPT unless --replace-conf
#   ./install.sh uninstall  — remove files, disable service

INSTALL_DIR=/opt/openuf
STATE_DIR=/etc/openuf
BIN_LINK=/usr/bin/syswrapper.sh
INIT_SCRIPT=/etc/init.d/openuf

# ── Package manager ─────────────────────────────────────────────────────────
# OpenWrt 25.12 replaced opkg with apk. Both are supported: every package
# openUF needs is named identically in either feed, only the CLI differs.
# Hardcoding `apk` made every dependency check fail on a 24.10 device -- not
# loudly, but by reporting the whole list as missing and then failing to
# install it, which reads as "openUF needs nothing" right up until the daemon
# dies on a missing lua-cjson.
#
# Neither present (a stripped image, or a `sh install.sh` on something that is
# not OpenWrt at all) degrades to "nothing is installed and nothing can be":
# openUF's own files still land, and the warnings say exactly what to add by
# hand. pkg_add deliberately does NOT redirect output -- callers decide, and
# the REQUIRED install below wants apk's own error text on screen.
if command -v apk >/dev/null 2>&1; then
	PKG_CMD="apk add"
	# exact name: `apk info -e` is also true for a package that PROVIDES it
	pkg_installed() { apk list -I "$1" 2>/dev/null | grep -q "^$1-[0-9]"; }
	pkg_add()       { apk add "$@"; }
elif command -v opkg >/dev/null 2>&1; then
	PKG_CMD="opkg install"
	pkg_installed() { opkg list-installed "$1" 2>/dev/null | grep -q "^$1 "; }
	pkg_add()       { opkg install "$@"; }
else
	PKG_CMD="<no package manager found>"
	pkg_installed() { return 1; }
	pkg_add()       { return 1; }
fi

# ── Options ─────────────────────────────────────────────────────────────────
# The action comes first; anything after it is a flag. An unknown flag is an
# error rather than ignored -- a mistyped --bootstrap-adopt used to install
# silently without the account it was asked for.
ACTION=${1:-}
[ $# -gt 0 ] && shift
BOOTSTRAP_ADOPT=0
REPLACE_CONF=0
for _opt in "$@"; do
	case "$_opt" in
		--bootstrap-adopt) BOOTSTRAP_ADOPT=1 ;;
		--replace-conf)    REPLACE_CONF=1 ;;
		*) echo "ERROR: unknown option: $_opt" >&2; exit 1 ;;
	esac
done

case "$ACTION" in

	# ────────────────────────────────────────────────────────────────────────
	install)
		# The openuf package installs to /usr/lib/openuf, and the init script
		# runs that copy whenever it exists -- so a file install beside it
		# would be a second, ignored openUF whose conf.lua means nothing, and
		# a controller has shown a device in that state as two devices. One
		# or the other.
		if [ -f /usr/lib/openuf/inform.lua ]; then
			echo "ERROR: openUF is installed as the openuf package (/usr/lib/openuf)." >&2
			echo "  Upgrade it with the package manager ($PKG_CMD ./openuf-<version>.*)," >&2
			echo "  or remove the package first; a file install beside it would be a" >&2
			echo "  second copy, and the controller has shown such a device twice." >&2
			exit 1
		fi
		echo "Installing openUF to $INSTALL_DIR ..."

		# Free space on the filesystem holding $INSTALL_DIR, in KB. Used to
		# decide whether an OPTIONAL package can be afforded -- see below.
		overlay_free_kb() {
			df -k "$1" 2>/dev/null | awk 'NR==2 {print $4}'
		}

		# Feature packages are only installed when there is room to spare
		# AFTERWARDS. On a small-flash board they are collectively bigger than
		# openUF itself (nftables alone drags in ~210 KB of kernel modules), and
		# filling the overlay to 100% is far worse than losing one feature: it
		# breaks state.json writes, apk's own database, and any later upgrade.
		# Threshold is deliberately generous -- jffs2 needs slack to garbage
		# collect at all.
		OPTIONAL_MIN_FREE_KB=400
		try_optional() {
			pkg=$1; feature=$2
			if pkg_installed "$pkg"; then return 0; fi
			free=$(overlay_free_kb "$INSTALL_DIR")
			if [ -n "$free" ] && [ "$free" -lt "$OPTIONAL_MIN_FREE_KB" ]; then
				echo "SKIP $pkg (${free}KB free, need ${OPTIONAL_MIN_FREE_KB}KB): $feature"
				echo "     Bake it into your firmware image instead, or free space."
				return 0
			fi
			echo "Installing $pkg ($feature) ..."
			pkg_add "$pkg" >/dev/null 2>&1 \
				|| echo "WARNING: failed to install $pkg -- $feature will not function."
		}

		# ── openUF's own files go in FIRST ───────────────────────────────
		# Deliberately before any package install. The feature packages below
		# are collectively larger than openUF, and on a small-flash board
		# installing them first fills the overlay and leaves the product
		# itself unable to be copied at all -- observed on a 512 KB overlay,
		# where nftables' kernel modules alone (~210 KB) starved out the 126 KB
		# of Lua and the install "succeeded" with no /opt/openuf on disk.
		# Product first means a space shortage costs a feature, never openUF.

		# An existing conf.lua IS the device's configuration -- above all the
		# modelmap it was adopted under. Overwriting it on a reinstall, which
		# is the natural way to upgrade, reset the modelmap to the generic
		# one; on a DSA board that moves lan_cpueth and with it the identity
		# MAC, and every inform afterwards is rejected with HTTP 400 while the
		# old record goes Offline (CLAUDE.md: "lan_cpueth decides IDENTITY").
		# Keep it, and ship the new default alongside as conf.lua.dist.
		# setup.sh passes --replace-conf: it rewrites conf.lua from its own
		# interview on purpose, and a re-run is meant to reproduce the whole
		# configuration.
		KEEP_CONF=""
		if [ "$REPLACE_CONF" = 0 ] && [ -f "$INSTALL_DIR/conf.lua" ]; then
			KEEP_CONF="$INSTALL_DIR/conf.lua.keep.$$"
			cp "$INSTALL_DIR/conf.lua" "$KEEP_CONF" || KEEP_CONF=""
		fi

		# Copy Lua source. etc/ is excluded deliberately: the init script
		# belongs in /etc/init.d (installed further down) and a second copy
		# under $INSTALL_DIR would never be executed.
		mkdir -p "$INSTALL_DIR"
		cp -r openuf/* "$INSTALL_DIR/" || {
			echo "ERROR: failed to copy openUF into $INSTALL_DIR"
			echo "  Free space: $(overlay_free_kb "$INSTALL_DIR")KB. openUF needs ~130KB"
			echo "  (comment-stripped) plus room for state and logs."
			[ -n "$KEEP_CONF" ] && mv "$KEEP_CONF" "$INSTALL_DIR/conf.lua" 2>/dev/null
			exit 1
		}
		rm -rf "$INSTALL_DIR/etc"

		if [ -n "$KEEP_CONF" ]; then
			mv "$INSTALL_DIR/conf.lua" "$INSTALL_DIR/conf.lua.dist"
			mv "$KEEP_CONF" "$INSTALL_DIR/conf.lua"
			echo "Kept the existing $INSTALL_DIR/conf.lua (shipped default: conf.lua.dist)."
			echo "  Pass --replace-conf to overwrite it instead."
			# The kept file may select a modelmap this release no longer ships.
			_mm=$(sed -n 's/^dev = dofile("modelmap\/\(.*\)")$/\1/p' "$INSTALL_DIR/conf.lua" | head -1)
			if [ -n "$_mm" ] && [ ! -f "$INSTALL_DIR/modelmap/$_mm" ]; then
				echo "WARNING: conf.lua selects modelmap/$_mm, which this release does not ship."
				echo "  openUF will not start until conf.lua names a profile that exists."
			fi
		fi

		# `cp -r` above only adds: a file an older release shipped and this
		# one dropped would stay forever. Dead modules cost flash; a dropped
		# profile is worse, because modelmap/ and ufmodel/ are listed by
		# directory (uciconf.lua's 'auto', the web UI's lists), so it would
		# still be offered. .files is what the last install put here; what it
		# has and this tree has not goes. A file the user added is in no list.
		_new="$INSTALL_DIR/.files.new"
		( cd openuf && find . -type f ) | grep -v '^\./etc/' > "$_new"
		if grep -qxF ./inform.lua "$_new"; then
			# Installed before the list existed: what the tree has dropped since.
			[ -f "$INSTALL_DIR/.files" ] || printf '%s\n' ./ftinterop.lua ./hook/openuf-rrb.sh \
				./rrb/LICENSE ./rrb/README.md ./rrb/rrb-unifi.uc ./ufmodel/us8.lua > "$INSTALL_DIR/.files"
			grep -vxF -f "$_new" "$INSTALL_DIR/.files" | while IFS= read -r _f; do
				case "$_f" in ./conf.lua|*..*|"") continue ;; esac
				[ -f "$INSTALL_DIR/$_f" ] || continue
				case "$_f" in ./modelmap/*.lua|./ufmodel/*.lua)
					# A profile or identity this device still names (conf.lua, the
					# UCI file, another profile) stays: openUF would not start.
					_n=${_f##*/}; _n=${_n%.lua}
					if grep -lswF -e "$_n" "$INSTALL_DIR/conf.lua" /etc/config/openuf \
						"$INSTALL_DIR"/modelmap/*.lua | grep -qvxF "$INSTALL_DIR/${_f#./}"; then
						echo "Kept ${_f#./}: no longer shipped, but this device names it."
						continue
					fi ;;
				esac
				rm -f "$INSTALL_DIR/$_f" && echo "Removed ${_f#./} (no longer shipped)."
				rmdir "$INSTALL_DIR/${_f%/*}" 2>/dev/null
			done
			mv "$_new" "$INSTALL_DIR/.files"
		else
			rm -f "$_new"
		fi
		# The uninstaller, where a reboot cannot lose it (the release directory
		# usually sits in /tmp). Not there when this script came down a pipe.
		[ -f "$0" ] && cp "$0" "$INSTALL_DIR/install.sh" 2>/dev/null

		# Release tarballs arrive already comment-stripped (tools/dist.sh).
		# When installing from a git clone, strip on the way in using the same
		# tool so the device gets the same lean tree -- roughly half the bytes,
		# and flash is scarce. conf.lua and the modelmaps keep their comments:
		# they are the files meant to be hand-edited on the device. The
		# identities (ufmodel/*) keep theirs too, as in dist.sh's keep_comments:
		# the web UI lists them by their header title, which hook/probe.lua
		# reads off the installed file.
		if [ -f tools/strip.lua ] && command -v lua >/dev/null 2>&1; then
			echo "Stripping comments from installed Lua ..."
			for f in $(find "$INSTALL_DIR" -name '*.lua' ! -name conf.lua \
				! -path "$INSTALL_DIR/modelmap/*" ! -path "$INSTALL_DIR/ufmodel/*"); do
				lua tools/strip.lua "$f" > "$f.stripped" \
					&& mv "$f.stripped" "$f"
			done
		fi

		# A build stamp, so `openuf-update --check` can say what is running.
		# dist.sh writes one into a release tarball; a git checkout gets one
		# from git here; anything else keeps whatever the source carried.
		if [ ! -f "$INSTALL_DIR/BUILD" ] && command -v git >/dev/null 2>&1 \
			&& git rev-parse --short HEAD >/dev/null 2>&1; then
			printf '%s %s\n' "$(git describe --always --dirty 2>/dev/null)" \
				"$(date -u +%Y-%m-%dT%H:%MZ)" > "$INSTALL_DIR/BUILD"
		fi

		# Create state directory
		mkdir -p "$STATE_DIR"
		# The UCI file the OpenWrt package and its LuCI app configure openUF
		# through. Created EMPTY here: uciconf.lua only takes over when the
		# file has a `main` section, so a tarball install keeps running as its
		# conf.lua says -- but LuCI's uci.load() rejects a file that does not
		# exist, and the Settings page could not create it on first save.
		[ -e /etc/config/openuf ] || : > /etc/config/openuf

		# Keep the device's identity across a firmware upgrade.
		# sysupgrade preserves /etc/config and a short built-in list; it knows
		# nothing about $STATE_DIR or conf.lua, so a stock `sysupgrade` drops
		# state.json -- mac, authkey, cfgversion, swvlan_backup -- and the
		# board's modelmap selection along with it. The device comes back up
		# unadopted, as a generic dualband AP, and the controller no longer
		# recognises it. Upstream verified it on a live Archer C5:
		# `sysupgrade -b` produced 29 entries and neither file was among them.
		# The Lua itself is deliberately NOT preserved -- it is reinstalled
		# from this script anyway, and carrying an old tree onto a new OpenWrt
		# is how you get a silent version mismatch.
		#
		# Idempotent (grep -qxF), which matters here specifically: update.sh
		# and setup.sh both re-run `install.sh install`.
		SYSUPGRADE_CONF=/etc/sysupgrade.conf
		for keep in "$STATE_DIR/" "$INSTALL_DIR/conf.lua"; do
			if ! grep -qxF "$keep" "$SYSUPGRADE_CONF" 2>/dev/null; then
				# A hand-edited file need not end in a newline, and
				# appending straight onto one that does not splices our
				# path onto the user's last line: their entry is
				# destroyed and ours is never registered.  `tail -c1` is
				# empty exactly when the file already ends in a newline
				# (command substitution strips it), so this terminates
				# the last line only when it needs it.
				if [ -s "$SYSUPGRADE_CONF" ] \
					&& [ -n "$(tail -c1 "$SYSUPGRADE_CONF" 2>/dev/null)" ]; then
					echo >> "$SYSUPGRADE_CONF"
				fi
				echo "$keep" >> "$SYSUPGRADE_CONF"
				echo "Registered $keep with sysupgrade (survives a firmware upgrade)."
			fi
		done

		# Symlink syswrapper.sh into PATH
		ln -sf "$INSTALL_DIR/hook/syswrapper.sh" "$BIN_LINK"
		chmod +x "$BIN_LINK"
		# And the command-line front door (`openuf status`, `openuf --version`),
		# the same one the OpenWrt package installs.
		ln -sf "$INSTALL_DIR/hook/openuf-cli.sh" /usr/bin/openuf
		chmod +x "$INSTALL_DIR/hook/openuf-cli.sh"
		# The router-to-AP conversion as a command (setup.sh's last phase),
		# for the LuCI app's button and for --revert.
		ln -sf "$INSTALL_DIR/hook/openuf-convert.sh" /usr/sbin/openuf-convert
		chmod +x "$INSTALL_DIR/hook/openuf-convert.sh"
		# openuf-deps: what openUF needs installed, and the wpad swap.
		ln -sf "$INSTALL_DIR/hook/openuf-deps.sh" /usr/sbin/openuf-deps
		chmod +x "$INSTALL_DIR/hook/openuf-deps.sh"

		# The updater, as a command. Copied rather than symlinked: it has to
		# survive its own `rm -rf /opt/openuf` during a rollback.
		if [ -f update.sh ]; then
			cp update.sh /usr/bin/openuf-update && chmod +x /usr/bin/openuf-update
		fi

		# Install init.d service
		cp openuf/etc/init.d/openuf "$INIT_SCRIPT"
		chmod +x "$INIT_SCRIPT"
		mkdir -p /etc/hotplug.d/ntp
		cp openuf/etc/hotplug.d/ntp/90-openuf /etc/hotplug.d/ntp/90-openuf
		# Until 2026-11-02 the tree carried its own 802.11r translator as the
		# openuf-rrb service. It is a separate install now (d-malinowski's
		# rrb-unifi, through the plugin hook; USAGE.md § 6), so a device
		# upgraded from such a build loses the old service here. Its veth in
		# /etc/config/network goes after the daemon's next push, never before:
		# hostapd's BSSes may still name it.
		if [ -f /etc/init.d/openuf-rrb ]; then
			/etc/init.d/openuf-rrb stop 2>/dev/null
			/etc/init.d/openuf-rrb disable 2>/dev/null
			rm -f /etc/init.d/openuf-rrb
			echo "Removed the former built-in 802.11r translator service (openuf-rrb); for fast"
			echo "roaming with genuine UniFi APs install the rrb-unifi plugin (USAGE.md § 6)."
		fi

		# ── Dependencies, now that openUF itself is safely installed ──────
		# REQUIRED: openUF cannot function without these. They may already be
		# baked into the firmware image (the only way to fit them on a small
		# board), so a present package is silently fine.
		#
		# lua-openssl provides AES-128-CBC/GCM (luacrypto was dropped from the
		# feeds) and is effectively mandatory: the controller will not finish
		# provisioning a device that has never sent a genuine GCM inform. There
		# is no Lua zlib binding in 25.12, so inform-response decompression is
		# handled in-tree by openuf/inflate.lua and needs no package.
		#
		# libuci-lua provides require("uci") and is what every wireless read
		# and write goes through (ucihelper.lua, switchvlan.lua, usteer.lua).
		# It is NOT pulled in by `lua`, and its absence is the single most
		# invisible failure openUF has: every ucihelper call is pcall-wrapped
		# (correctly -- a UCI error must not take the inform loop down), so the
		# device adopts, reports its ports and statistics, and looks perfectly
		# healthy while radio_table goes out EMPTY and the controller has no
		# radio to provision a WLAN onto. Confirmed on a real JIDU6101: adopted,
		# port table correct, and not one pushed SSID ever appeared -- until
		# this package was installed, at which point the very next config push
		# created every VAP.
		MISSING=""
		for pkg in lua lua-cjson luasocket lua-openssl luabitop libuci-lua iw; do
			if ! pkg_installed "$pkg"; then
				MISSING="$MISSING $pkg"
			fi
		done
		if [ -n "$MISSING" ]; then
			echo "Installing required packages:$MISSING"
			pkg_add $MISSING || {
				echo "WARNING: failed to install:$MISSING"
				echo "  Install them by hand with: $PKG_CMD$MISSING"
				echo "  Without lua-openssl in particular, adoption cannot complete"
				echo "  (the controller requires a genuine AES-128-GCM inform)."
			}
		fi

		# OPTIONAL: each one silently disables exactly one feature when absent
		# -- provisioning still reports success while the feature does nothing
		# -- so they are installed when affordable rather than merely mentioned.
		# Only where the board declares gpio LEDs its running kernel cannot
		# drive: a Xiaomi AX3000T's case LED is a gpio pair the stock filogic
		# image has no driver for, so /sys/class/leds holds only the mt76 radio
		# LEDs -- which on that board are wired to nothing. Locate then
		# "succeeds" against an LED that does not physically exist. 9 KB, and
		# pointless on a board whose LEDs already registered (the JIDU6101's
		# three status LEDs do), hence the check rather than an unconditional
		# install. (Upstream's finding.)
		if [ -d /sys/bus/platform/devices/leds ] \
			&& ! ls /sys/class/leds 2>/dev/null | grep -qv '^mt76-'; then
			try_optional kmod-leds-gpio "status LED (Locate, Manage > LED)"
		fi
		try_optional lldpd         "LLDP topology / neighbour discovery"
		try_optional hostapd-utils "Minimum RSSI, client kick, block-deauth"
		try_optional usteer        "Band Steering"
		try_optional ip-bridge     "wired clients behind the AP (bridge fdb)"
		try_optional nftables      "client Block/Unblock + Multicast/Broadcast Blocker"
		# ...and the Blocker half additionally needs the bridge family's `meta`
		# expression, which lives in nft_meta_bridge and is NOT pulled in by
		# nftables. Missing on a stock filogic AND ath79 image alike. Without
		# it the table, chain and allow-list set all build fine and only the
		# drop rule is rejected, so the control reports success everywhere and
		# blocks nothing. firewall.lua's block-sta uses `ether saddr` only,
		# needs no module, and is unaffected -- which is what hid this.
		try_optional kmod-nft-bridge "Multicast/Broadcast Blocker (bridge meta)"
		# shaper.lua shells out to `tc` for the WiFi Speed Limit, and nothing
		# installed it -- busybox has no tc. tc-tiny is enough (htb + fq_codel).
		try_optional tc-tiny       "WiFi Speed Limit (tc)"
		# ...and the UPLINK half is queued on an IFB device the SSID's ingress
		# is redirected to (sch_ingress + act_mirred, both in kmod-sched-core).
		# Without kmod-ifb it falls back to policing (excess dropped, not
		# queued), which needs the act_police action: a separate module, and
		# not in every image. A filogic board has sch_htb, sch_ingress,
		# act_gact, act_mirred and act_skbedit but NO act_police: `tc filter
		# ... police` fails with "Failed to load TC action module", so the
		# download cap applies and the upload cap silently does not.
		try_optional kmod-ifb "WiFi Speed Limit, upload half (queued)"
		try_optional kmod-sched-act-police "WiFi Speed Limit, upload fallback (tc police)"
		# No coreutils-stat any more: inform.lua used to fork `stat -c %Y` to
		# notice an out-of-process state.json write and fell back to the file's
		# contents when the applet was missing (a real WDR3500 has none). The
		# contents are the stronger token and cost no fork, so they are the
		# only token now, and the 40 KB package bought nothing.

		# luasec, but only when it is actually needed: inform.lua TLS-wraps the
		# socket for an https:// inform URL and fails with a clear error
		# without it. The UniFi default is plain http on 8080, so installing it
		# unconditionally would spend flash on a feature almost nobody uses --
		# hence the check against the URL openUF will really use: the adopted
		# state file if there is one, otherwise conf.lua's default. (state.json
		# escapes its slashes, which does not affect the scheme match.)
		INFORM_URL=$(sed -n 's/.*"inform_url":"\([^"]*\)".*/\1/p' \
			"$STATE_DIR/state.json" 2>/dev/null | head -1)
		if [ -z "$INFORM_URL" ]; then
			INFORM_URL=$(sed -n 's/.*inform_url[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' \
				"$INSTALL_DIR/conf.lua" 2>/dev/null | head -1)
		fi
		case "$INFORM_URL" in
			https*) try_optional luasec "TLS for the https:// inform URL" ;;
		esac

		# A full wpad build, not negotiable: every controller-pushed WLAN
		# carries bss_transition, which wpad-basic-* rejects and takes the
		# radio down with. The swap -- the same crypto library, so no extra
		# flash; the radios bounce once -- lives in hook/openuf-deps.sh, the
		# command the LuCI overview's button runs too. The init script
		# refuses to start until a full build is in place.
		if ! "$INSTALL_DIR/hook/openuf-deps.sh" --install --only-wpad; then
			echo "WARNING: no full wpad build is installed -- openUF will not start until there is one (openuf deps --install)."
		fi

		# Enable and start services. restart, not start: procd ignores a start
		# whose instance command line is unchanged, so a reinstall over a running
		# daemon left the OLD code in memory (seen on a QEMU test VM, 2026-10-26:
		# same PID before and after). On a first install restart is a start.
		"$INIT_SCRIPT" enable 2>/dev/null
		"$INIT_SCRIPT" restart

		# Enable lldpd
		if [ -f /etc/init.d/lldpd ]; then
			/etc/init.d/lldpd enable
			/etc/init.d/lldpd start
		else
			echo "WARNING: lldpd init script not found; install lldpd and run:"
			echo "  /etc/init.d/lldpd enable && /etc/init.d/lldpd start"
		fi

		# ── Optional: --bootstrap-adopt ──────────────────────────────────
		# Creates a temporary, non-root SSH account (ubnt/ubnt) matching real
		# Ubiquiti hardware's factory-default login, so first adoption can
		# complete without presetting a root password. Scoped to only ever
		# run `syswrapper.sh set-adopt` (see hook/adopt-shell.sh) and only
		# able to write $STATE_DIR -- no other privilege. Self-locks once the
		# device is adopted and re-enables on factory reset (see
		# inform.lua's M._sync_bootstrap_account). See USAGE.md.
		if [ "$BOOTSTRAP_ADOPT" = 1 ]; then
			echo "Setting up SSH bootstrap adoption account (ubnt/ubnt) ..."
			# hook/openuf-bootstrap.sh, the same account the package install
			# creates (`openuf bootstrap-account`): skips an adopted device or an
			# existing account, hashes the password with what the image has and
			# never leaves it empty, and records the user in conf.lua here (no
			# UCI `main` section on a file install).
			sh "$INSTALL_DIR/hook/openuf-bootstrap.sh" --dir "$INSTALL_DIR" \
				|| echo "WARNING: the bootstrap account is not usable; see the message above."
		fi

		echo "Done.  Check status with: logread -e openuf"
		echo ""
		echo "Next steps:"
		# The URL already configured, not a hardcoded :8080: a controller moved
		# to another port (a container host with 8080 taken) read the old hint
		# as the URL to use. state.json escapes its slashes; undo that for show.
		_shown_url=$(printf '%s' "$INFORM_URL" | sed 's#\\/#/#g')
		echo "  1. openUF informs ${_shown_url:-the inform_url in $INSTALL_DIR/conf.lua}."
		echo "     For a controller elsewhere (another subnet, another port):"
		echo "       syswrapper.sh set-inform http://<controller>:<port>/inform   (UniFi's default port: 8080)"
		echo "  2. Open the UniFi controller → Devices → click Adopt"
		echo ""
		echo "To remove openUF later: sh $INSTALL_DIR/install.sh uninstall"
		;;

	# ────────────────────────────────────────────────────────────────────────
	uninstall)
		echo "Uninstalling openUF ..."

		# The openuf package beside this file install (setup.sh's switch to
		# the package, or a device left with both): the init scripts, the
		# links, the cron block, the veth pair and the bootstrap account are
		# the running package's now. Only this prefix's own files go.
		if [ -f /usr/lib/openuf/inform.lua ]; then
			echo "The openuf package is installed: removing only the file install under $INSTALL_DIR."
			rm -f /usr/bin/openuf-update
			# A bootstrap account made by this file install has its forced shell
			# under $INSTALL_DIR, about to go: point it at the package's copy,
			# registered in /etc/shells the way hook/openuf-bootstrap.sh does.
			_pkg_shell=/usr/lib/openuf/hook/adopt-shell.sh
			if awk -F: -v d="$INSTALL_DIR/" '$1=="ubnt" && $5=="openuf bootstrap adoption" && index($7, d) == 1 {f=1} END {exit !f}' /etc/passwd 2>/dev/null; then
				sed -i "s#^\(ubnt:.*:\)$INSTALL_DIR/hook/adopt-shell\.sh\$#\1$_pkg_shell#" /etc/passwd
				if ! grep -qxF "$_pkg_shell" /etc/shells 2>/dev/null; then
					[ -s /etc/shells ] && [ -n "$(tail -c1 /etc/shells)" ] && echo >> /etc/shells
					echo "$_pkg_shell" >> /etc/shells
				fi
				echo "The 'ubnt' bootstrap account now uses the package's $_pkg_shell."
			fi
			[ -f /etc/shells ] && sed -i "\#^$INSTALL_DIR/hook/adopt-shell\.sh\$#d" /etc/shells
		else

			# Stop and disable service
			if [ -f "$INIT_SCRIPT" ]; then
				"$INIT_SCRIPT" stop  2>/dev/null
				"$INIT_SCRIPT" disable 2>/dev/null
				rm -f "$INIT_SCRIPT"
			fi
			# The controller's reset-button lock (resetbtn.lua).
			umount /etc/rc.button/reset 2>/dev/null
			# DNS Assistance's redirect and its own dnsmasq (dnsassist.lua).
			nft delete table bridge openuf_dnsassist 2>/dev/null
			[ -s /var/run/openuf-dnsassist.pid ] && kill "$(cat /var/run/openuf-dnsassist.pid)" 2>/dev/null
			# The former built-in translator's service (before 2026-11-02), and
			# the veth pair openUF wrote into /etc/config/network for it.
			if [ -f /etc/init.d/openuf-rrb ]; then
				/etc/init.d/openuf-rrb stop 2>/dev/null
				/etc/init.d/openuf-rrb disable 2>/dev/null
				rm -f /etc/init.d/openuf-rrb
			fi
			if command -v uci >/dev/null 2>&1 && uci -q get network.openuf_ftveth >/dev/null 2>&1; then
				for _s in openuf_ftveth openuf_ftlink openuf_ftpeer; do uci -q delete network.$_s; done
				uci commit network
				/etc/init.d/network reload 2>/dev/null
				echo "Removed the translator's veth pair from /etc/config/network."
			fi

			rm -f /etc/hotplug.d/ntp/90-openuf
			# Remove symlink, and the updater command
			rm -f "$BIN_LINK" /usr/bin/openuf-update /usr/bin/openuf /usr/sbin/openuf-convert /usr/sbin/openuf-deps

			# The controller's cron jobs (sysconf.lua) call the symlink just
			# removed; take openUF's marked block out of root's crontab so crond
			# does not fail on it every night. Lines outside the markers stay.
			if grep -q '^# openuf-cron-begin' /etc/crontabs/root 2>/dev/null; then
				sed -i '/^# openuf-cron-begin/,/^# openuf-cron-end$/d' /etc/crontabs/root
				/etc/init.d/cron restart 2>/dev/null
				echo "Removed openUF's controller cron jobs from /etc/crontabs/root."
			fi

			# Remove the SSH bootstrap account/group if present (hygiene --
			# symmetric with what install --bootstrap-adopt added, regardless of
			# whether that flag is passed here). Only the account openUF made:
			# hook/openuf-bootstrap.sh writes "openuf bootstrap adoption" as its
			# gecos. A ubnt login the admin made before openUF is theirs, and
			# deleting it would lock them out.
			_ubnt_gid=$(awk -F: '$1=="ubnt" && $5=="openuf bootstrap adoption" {print $4}' /etc/passwd 2>/dev/null)
			if [ -n "$_ubnt_gid" ]; then
				sed -i '/^ubnt:/d' /etc/passwd
				sed -i '/^ubnt:/d' /etc/shadow
				echo "Removed SSH bootstrap account 'ubnt'."
				# Its group, by the gid the account had -- not any "openuf".
				sed -i "/^openuf:[^:]*:$_ubnt_gid:/d" /etc/group
			elif grep -q "^ubnt:" /etc/passwd 2>/dev/null; then
				echo "Left the 'ubnt' account alone: openUF did not create it."
			fi
			# The shell that account was registered with in /etc/shells (dropbear
			# refuses a login whose shell is not listed there) goes with it --
			# whichever prefix made the account, since the entry is the path.
			if grep -q '/hook/adopt-shell\.sh$' /etc/shells 2>/dev/null; then
				sed -i '/\/hook\/adopt-shell\.sh$/d' /etc/shells
				echo "Removed the bootstrap shell from /etc/shells."
			fi
			# The empty UCI file install made for LuCI. One with settings is
			# the user's and stays (named at the end).
			[ -s /etc/config/openuf ] || rm -f /etc/config/openuf
		fi

		# Drop the sysupgrade keep-list entry for conf.lua: that file goes
		# with $INSTALL_DIR (below), and a line pointing at nothing is just
		# litter in a file the user may also hand-edit.
		# $STATE_DIR/ deliberately stays registered. The directory outlives
		# this uninstall by design -- see the message at the end -- so that a
		# later reinstall still finds the authkey, and un-registering it would
		# hand the next sysupgrade precisely the deletion the entry exists to
		# prevent. It is also not necessarily ours: an admin may have added
		# that line by hand before openUF was ever installed. Should the user
		# later remove the directory themselves, the stale line costs nothing
		# -- add_conffiles swallows find's error and returns 0.
		# Fixed-string, whole-line matching -- the mirror of the grep -qxF
		# the install branch adds them with. Not sed: the entry contains the
		# delimiter, and busybox sed's -i is not the same animal as GNU's.
		if [ -f /etc/sysupgrade.conf ]; then
			SU_TMP=$(mktemp 2>/dev/null)
			if [ ! -f "$SU_TMP" ]; then
				echo "Warning: mktemp failed, leaving /etc/sysupgrade.conf alone."
			else
				grep -vxF -e "$INSTALL_DIR/conf.lua" \
					/etc/sysupgrade.conf > "$SU_TMP"
				su_rc=$?
				# 0 is matches; 1 is an empty result, legitimate here (the
				# file held nothing else). 2 is an error, and the temp file
				# is then whatever got written before it -- on these boards
				# a full /tmp tmpfs is the likely cause. Copying that back
				# would silently drop the user's own keep entries, and they
				# would find out at the next firmware upgrade.
				if [ "$su_rc" -le 1 ]; then
					cat "$SU_TMP" > /etc/sysupgrade.conf
				else
					echo "Warning: could not rewrite /etc/sysupgrade.conf," \
						"leaving it alone."
				fi
				rm -f "$SU_TMP"
			fi
		fi

		# Remove installed files (leave state dir so authkey is preserved)
		rm -rf "$INSTALL_DIR"

		echo "Done.  Left in place (remove by hand if not needed):"
		echo "  $STATE_DIR  the adoption (authkey), so a reinstall stays adopted"
		[ -e /etc/config/openuf ] && echo "  /etc/config/openuf  your openUF settings"
		echo "  packages openUF's features use (lldpd, usteer, nftables, kernel"
		echo "    modules): other software may need them"
		;;

	# ────────────────────────────────────────────────────────────────────────
	*)
		echo ""
		echo "Usage: $0 <install|uninstall> [--bootstrap-adopt] [--replace-conf]"
		echo ""
		echo "  install    Copy files to $INSTALL_DIR, create init.d service,"
		echo "             symlink syswrapper.sh to $BIN_LINK. An existing"
		echo "             conf.lua is kept (the shipped one lands as conf.lua.dist)"
		echo "             so a reinstall never changes the device's modelmap."
		echo "             Registers $STATE_DIR/ and conf.lua in /etc/sysupgrade.conf"
		echo "             so the adoption survives a firmware upgrade."
		echo ""
		echo "  install --replace-conf"
		echo "             Overwrite conf.lua with the shipped default instead."
		echo ""
		echo "  install --bootstrap-adopt"
		echo "             Also create a temporary, non-root SSH account"
		echo "             (ubnt/ubnt) restricted to running 'set-adopt' only,"
		echo "             so first adoption works without presetting a root"
		echo "             password. Self-locks once adopted. See USAGE.md."
		echo ""
		echo "  uninstall  Remove installed files and service."
		echo "             State directory ($STATE_DIR) is preserved."
		echo "             Removes the bootstrap account if present."
		echo ""
		;;
esac
