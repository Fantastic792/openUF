#!/bin/sh
# openuf support -- one text file with everything needed to troubleshoot this
# device. Every address, MAC, name and secret is swapped for a stable token by
# hook/support-scrub.lua on the way out; the raw text only lives in the pipe.
#
#   openuf support            write /tmp/openuf-support-<time>.txt, print its path
#   openuf support --stdout   print it instead (LuCI's "Download support log")
DIR=$(cd "$(dirname "$0")/.." && pwd)

sec() { printf '\n===== %s\n' "$*"; }
# A missing tool prints its own error, which is information too.
run() { sec "$*"; "$@" 2>&1; }
# Network probes get a time limit so a dead DNS server can't stall the log.
tl() { if command -v timeout >/dev/null 2>&1; then timeout 8 "$@"; else "$@"; fi; }

collect() {
	sec "openUF support log"
	date -u '+%Y-%m-%dT%H:%M:%SZ'
	"$DIR/hook/openuf-cli.sh" --version
	echo "install $DIR"
	run cat /etc/openwrt_release
	run ubus call system board
	run uptime
	run free
	run df -h / /overlay /tmp

	# Roles first: the tokens these addresses get name them in the rest of the log.
	sec "roles"
	echo "self    $(ip -4 -o addr show scope global 2>/dev/null | awk '{print $2, $4}' | tr '\n' ' ')"
	echo "gateway $(ip route show default 2>/dev/null | awk '{print $3; exit}')"
	url=$(sed -n 's/.*"inform_url" *: *"\([^"]*\)".*/\1/p' /etc/openuf/state.json 2>/dev/null)
	[ -n "$url" ] || url=$(uci -q get openuf.main.inform_url)
	echo "inform  ${url:-none}"
	host=$(echo "$url" | sed -n 's|^[a-z]*://\[\([^]%]*\).*|\1|p; t; s|^[a-z]*://\([^/:]*\).*|\1|p')

	run "$DIR/hook/openuf-cli.sh" status
	sec "openuf probe status"; (cd "$DIR" && lua hook/probe.lua status 2>&1)
	run cat /tmp/openuf-status
	run cat /etc/openuf/state.json
	run cat /etc/openuf/unhandled.json
	run ls -la /etc/openuf /tmp/openuf-status /var/run/openuf.clock-ok
	for c in openuf network wireless dhcp firewall lldpd system; do run uci -q show "$c"; done

	sec "services (enabled / running)"
	for s in openuf dnsmasq odhcpd firewall lldpd wpad usteer network; do
		[ -x "/etc/init.d/$s" ] || { echo "$s: not installed"; continue; }
		e=no; r=no
		/etc/init.d/"$s" enabled 2>/dev/null && e=yes
		/etc/init.d/"$s" running 2>/dev/null && r=yes
		echo "$s: enabled=$e running=$r"
	done

	run ls -l /etc/resolv.conf /tmp/resolv.conf /tmp/resolv.conf.d
	run cat /tmp/resolv.conf
	sec "nslookup unifi"; tl nslookup unifi 2>&1
	if [ -n "$host" ]; then
		sec "nslookup <inform host>"; tl nslookup "$host" 2>&1
		sec "reach inform url"; tl wget -q -O /dev/null -T 5 "$url" 2>&1; echo "wget rc=$? (8 = server answered with an error: reachable)"
	fi

	run ip addr
	run ip route
	run ip -6 route
	run ip -d link
	run bridge link
	run bridge vlan show
	run nft list ruleset
	run iw dev
	sec "iw phy (summary)"; iw phy 2>&1 | grep -E '^Wiphy|Band [0-9]|MHz \[|valid interface|\* (AP|mesh|managed)'
	for o in $(ubus list 'hostapd.*' 2>/dev/null); do run ubus call "$o" get_status; done
	run lldpcli -f keyvalue show neighbors
	if command -v apk >/dev/null 2>&1; then run apk list -I; else run opkg list-installed; fi
	sec "tail /var/log/apk.log"; tail -n 100 /var/log/apk.log 2>&1
	sec "dmesg (tail)"; dmesg 2>&1 | tail -n 200
	run logread
	sec "end"
}

if [ "$1" = "--stdout" ]; then
	collect | lua "$DIR/hook/support-scrub.lua"
	exit 0
fi
out=/tmp/openuf-support-$(date '+%Y%m%d-%H%M%S').txt
umask 077
collect | lua "$DIR/hook/support-scrub.lua" > "$out" || exit 1
echo "$out"
echo "Send this file and a few words on what happened. Addresses, MACs, names and keys in it are replaced by tokens like IP-3 / MAC-7." >&2
