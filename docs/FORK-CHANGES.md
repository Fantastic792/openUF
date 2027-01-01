# What this fork changed

openUF compared with the project it was forked from.

[Back to the README](../README.md)

Compared with [yesrab/openUF](https://github.com/yesrab/openUF) `main` at `6277bdf`
(2026-10-26), the point this fork started from. Later yesrab fixes are merged in by hand.

yesrab has since taken some of these (yesrab `main` at `21505cc`, 2026-11-22): the static IP
fix, the STUN, Locate and discovery fixes and a set of security fixes came from this fork, and the
guest portal and walled garden from jonasevcik/openUF. yesrab also has things this fork does not
have yet: an `openuf ota` update command, U6 Pro counters with opt-in IGMP snooping and RTS, a
pure-Lua AES fallback (no `lua-openssl` needed), device login and encrypted remote logging. Its
JIDU6J11, Linksys WRT3200ACM and OpenWrt One board profiles are ported here (not tested here).

| Area | Before | Now |
|---|---|---|
| Parent Device | APs whose uplinks share a switch that passes LLDP on (most unmanaged switches and ISP routers) showed each other as parent, e.g. "U6 IW Port 5" | Each AP tags the LLDP it sends from its uplink, and a tagged neighbour is never taken as the parent |
| `setup.sh --no-reboot` | DHCP, the firewall and openUF stopped at once, so clients got no address and adoption hung until a reboot | The device stays a working router until the reboot; the AP conversion and openUF start on that boot |
| `setup.sh` over two copies | Installed over both the package and a file install, and an update could land on the copy the service does not run | Stops and says which copy to remove |
| Mesh | One hop | Several hops, with the loop guard and the controller's parent choice; a downlink beacons its path element even with no uplink station |
| Mesh parent | The loudest AP | The fastest way to the wire, when the controller names no parent |
| Mesh station on a cabled AP | A cabled AP whose "Allow meshing to another access point" is off still joined the mesh when its cable went: the station was built even when the controller sent none | Built only when the controller sends the station entry (the switch is on); an AP on its mesh uplink keeps it |
| Mesh failover time | Checked once per report, after two failed ones: 39 s to 98 s | The cable is read every second; the station comes up 10 to 16 s after it goes |
| Mesh failback (DSA) | A device that crossed the wireless link could stay unreachable from other ports until a reboot | The switch entries left behind are rewritten |
| Mesh child's SSIDs after a WiFi reload | The AP on the station's radio could stay up but silent until a reboot | Its beacon is restarted after two silent heartbeats |
| Clock after a reboot | A clock wrong at boot could stay wrong for hours, and fast roaming then failed | Time sync is restarted when the controller's clock disagrees by more than a minute, and also while the controller does not answer and has not yet confirmed the clock since boot (first after 5 minutes, then less and less often, at most hourly); the router's own time servers stay behind the controller's as a fallback |
| Uplink Connectivity Monitor | — | New |
| Guest portal | — | New, from [jonasevcik/openUF](https://github.com/jonasevcik/openUF): redirect, authorize, per-guest limits, offline mode, disconnect when authorization ends |
| AP name in the beacon | The toggle had no effect | The name is in the beacon |
| WPA3 and Enhanced Open | The controller's first push after adoption downgraded them | Kept |
| Private pre-shared keys | A key's VLAN was lost when its SSID went off and on | Comes back with the SSID |
| Load balance | Could kick a mesh child | Leaves the mesh link alone |
| Guest WLAN | Read as a mesh link | An ordinary AP |
| Multicast and broadcast blocker | Built once | Rebuilt when the live SSIDs change |
| Multicast Suppression | Conservative pushed nothing; Aggressive came without its ARP/DHCP bypass | Both modes, from [jonasevcik/openUF](https://github.com/jonasevcik/openUF) |
| MAC-based VLANs (Virtual Network Override) | Not claimed, so one openUF AP turned the feature off for the whole site | Claimed and applied through hostapd's accept-MAC list, from [jonasevcik/openUF](https://github.com/jonasevcik/openUF) |
| TDLS, the Country IE and the pairwise cipher | Sent by the controller and dropped | Applied; the cipher only where the radio supports it, and the Country IE kept on for 5 GHz, where turning it off takes the radio down; from [jonasevcik/openUF](https://github.com/jonasevcik/openUF) |
| Discovery replies (UniFi app, WiFiman) | Only some requests answered, by broadcast or unicast | Also the UniFi gateway's multicast probes and the MAC-addressed probe, rate-limited per asker; from [jonasevcik/openUF](https://github.com/jonasevcik/openUF) |
| Plugins | — | An opt-in hook for third-party edits to each WLAN's options ([docs/PLUGINS.md](PLUGINS.md)), off by default; from [jonasevcik/openUF](https://github.com/jonasevcik/openUF) |
| WPA-Enterprise (802.1X) | Skipped: the WLAN was never provisioned | Provisioned with the RADIUS servers the controller sends, from [jonasevcik/openUF](https://github.com/jonasevcik/openUF) |
| WPA3 station keys (`sae_psk`) | Sent by the controller and dropped | Each key on its own station entry, MAC-bound where the controller binds it; from [jonasevcik/openUF](https://github.com/jonasevcik/openUF) |
| SAE tuning (anti-clogging, sync time, groups) | Sent by the controller and dropped | Applied on WPA3 and WPA2/WPA3 WLANs, from [jonasevcik/openUF](https://github.com/jonasevcik/openUF) |
| Guest walled garden | Its address entries were dropped as unrecognised and its domains ignored | Both halves enforced, domains resolved on the AP every ten minutes; from [jonasevcik/openUF](https://github.com/jonasevcik/openUF) |
| Guest WLAN without the portal | Its guest rules were not enforced | Restricted subnets and restricted DNS enforced with the portal off or without a URL; from [fonix232/openUF](https://github.com/fonix232/openUF), lab-unvalidated |
| Hotspot 2.0 / Passpoint | A Passpoint WLAN could not be saved for this AP | Provisioned with its ANQP profile where hostapd can serve it, from [jonasevcik/openUF](https://github.com/jonasevcik/openUF); HESSID, ANQP domain and QoS map from [fonix232/openUF](https://github.com/fonix232/openUF) |
| RADIUS MAC authentication, CoA/Disconnect | Not applied: a MAC-authenticated WLAN was open to everyone | Each MAC checked against the RADIUS server, and the server can disconnect a client; from [jonasevcik/openUF](https://github.com/jonasevcik/openUF), with the Dynamic Authorization relay from [fonix232/openUF](https://github.com/fonix232/openUF) |
| SNMP monitoring | — | The controller's SNMP settings applied to OpenWrt's snmpd, opt-in; from [fonix232/openUF](https://github.com/fonix232/openUF) |
| Lock to AP | The site feature was refused while an openUF AP was in it | Claimed and enforced; from [fonix232/openUF](https://github.com/fonix232/openUF) |
| Auto-channel limits | The site's DFS switch and channel blacklist were never sent to the AP | Applied to hostapd's auto-channel; a board profile's DFS exclusion still wins; from [jonasevcik/openUF](https://github.com/jonasevcik/openUF) |
| DFS radar | A radar hit moved the radio off its channel, the controller logged nothing, and nothing ever moved it back | Reported to the controller as the AP's radar event, and the controller's nightly `dfs-reset` puts a pinned radio back; from [jonasevcik/openUF](https://github.com/jonasevcik/openUF) |
| 2.4 GHz auto-channel | ACS could pick 3 or 9 and overlap two neighbours | Picks only among 1, 6 and 11 unless the site's blacklist narrows it further; idea from [antoniocosta/unifi-openwrt](https://github.com/antoniocosta/unifi-openwrt); proven on hardware |
| Auto-channel that fails | A radio whose hostapd could not pick a channel stayed off the air with no SSIDs | After a minute openUF sets a non-DFS channel (1, 6, 11, 36 or 149) and keeps it while the controller asks for Auto; a fixed channel or a Forget ends it; idea from [antoniocosta/unifi-openwrt](https://github.com/antoniocosta/unifi-openwrt); proven on hardware |
| WEP and bare Enhanced Open WLANs | Came up as an open network | Skipped with a log line; idea from [antoniocosta/unifi-openwrt](https://github.com/antoniocosta/unifi-openwrt); proven on hardware |
| Full hostapd swap | The swap could leave the wpad service disabled, so the radios stayed down (seen on a JIDU6401) | The service is enabled and restarted after the swap; idea from [antoniocosta/unifi-openwrt](https://github.com/antoniocosta/unifi-openwrt); proven on hardware |
| STUN | Never looked the controller's name up again | Looks it up again after 3 unanswered requests |
| Package upgrade | Left the old daemon running | Restarts openUF on the new version. Packages up to 1.0.4 never ran this step (the hook had a name the build ignores); fixed in 1.0.5 |
| Install | — | One `setup.sh` command or the LuCI page; on OpenWrt 25.12 it adds a signed package feed, so `apk upgrade` and LuCI's Updates tab bring the next release; a step-by-step [install and update guide](../INSTALL-GUIDE.md) |
| Required packages | `kmod-nft-bridge` and `kmod-sched-act-police` were required, so a router without them could not install | Optional: openUF installs, and only the multicast/broadcast blocker and the fallback upload speed limit wait for them (`openuf deps --check`) |
| Model shown per board | Every board showed as a U6 In-Wall | Older WiFi 5 boards show as a UAP-IW-HD and the WiFi 4 TL-WDR3500 as a UAP-Pro, to match their radios; proven in the VM lab only |
| Static IP | Could land on a bridge port and cut the AP off; one that failed was retried at every start | Goes on the bridge, and is remembered only once applied |
| LuCI | — | A Setup page for a new router |
| Device page picture | A round ceiling-AP icon | A U6 In-Wall drawing by KD Puvvadi whose LED follows the router's real status LED, its colours mixed as on the device; checked on one JioRouter |
| Updates | `apk upgrade` by hand, and every router on the feed was offered betas | Stable, beta and alpha channels; the device page says when an update is out and installs openUF's own packages after asking |
| LuCI footer and tables | No version shown; wide tables ran past the page | The Halo footer shows openUF's version, and wide tables scroll in their own box (pull request #1 by KD Puvvadi) |
| Tools | — | `tools/selfcheck.sh`, `tools/verify.py` (UniFi OS consoles and the self-hosted Network application), field reports with `tools/field_report.py`, and the VM lab suite in `labtest/`: before each release it checks that a test cannot lock out an AP, pushes more than 100 controller settings one by one and puts each back, installs and removes openUF cleanly, then runs one-AP and two-AP checks (clients, VLANs, guest, roaming, mesh). The lab's WiFi is simulated, so hardware results are listed apart |

## Origins

UniFi Network manages Ubiquiti's own access points. openUF is a daemon for OpenWrt that
speaks the same protocol, so the controller adopts an OpenWrt router as if it were a
**U6 In-Wall** and manages it like one. It is for people who already run a UniFi controller
and want to use OpenWrt hardware they own, or hardware UniFi doesn't make, as access points
in the same site.

openUF is an access point only: no gateway or switch emulation, by design. How close it gets
to real UniFi APs, family by family and feature by feature: [docs/UAP-PARITY.md](UAP-PARITY.md).

**This repository is an independent fork.** openUF was started by
[trueserve](https://github.com/trueserve/openUF) in 2016, grew up as
[jonasevcik/openUF](https://github.com/jonasevcik/openUF), and this fork is built on
[yesrab/openUF](https://github.com/yesrab/openUF). It has its own releases, fixes and
testing, and is maintained by [Fantastic792](https://github.com/Fantastic792), who also
sends pull requests to yesrab/openUF. The upstream authors have not reviewed or endorsed this
fork. Much of its code was written with the help of an AI coding assistant, and every change
is reviewed and tested before it lands. [CREDITS.md](../CREDITS.md) lists every project used and
what came from each.

## Thanks

openUF exists because of the people who built it before this fork:
[trueserve](https://github.com/trueserve/openUF) started it,
[Jonas Sevcik](https://github.com/jonasevcik/openUF) built most of the daemon, and
[yesrab](https://github.com/yesrab/openUF) added the packages, the LuCI app and theme, and
the plugin system this fork is built on. Features were also ported from
[fonix232/openUF](https://github.com/fonix232/openUF) and
[d-malinowski/openUF](https://github.com/d-malinowski/openUF), and fast roaming with genuine
UniFi APs uses
[d-malinowski/unifi-openwrt-roaming](https://github.com/d-malinowski/unifi-openwrt-roaming).
The protocol groundwork came from [amd989/unifi-gateway](https://github.com/amd989/unifi-gateway),
[jeffreykog/unifi-inform-protocol](https://github.com/jeffreykog/unifi-inform-protocol) and
[fxkr/unifi-protocol-reverse-engineering](https://github.com/fxkr/unifi-protocol-reverse-engineering).
[KD Puvvadi](https://github.com/kdpuvvadi) drew the U6 In-Wall on the device page and added
openUF's version to the Halo footer and the table fixes.
Built on [OpenWrt](https://openwrt.org/) and [LuCI](https://github.com/openwrt/luci).

**[CREDITS.md](../CREDITS.md)** has the details: what came from each project (with commits),
what was only read, and the tools used in testing. Something missing or wrong there? Open an
issue.
