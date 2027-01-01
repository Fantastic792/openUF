# Credits

openUF is the work of many people over ten years. This file says who did what, which code
came from where, and what was only read or used as a tool. Commit hashes are in this
repository's history unless a line says otherwise. [NOTICE](NOTICE) holds the licence texts.

## Who maintains this repository

[Fantastic792](https://github.com/Fantastic792) maintains this fork
([Fantastic792/openUF](https://github.com/Fantastic792/openUF)). Fantastic792 also sends pull
requests to [yesrab/openUF](https://github.com/yesrab/openUF), the project this one is built
on. This fork is independent: yesrab, jonasevcik and the other authors below have not
reviewed or endorsed it, and it is not the "official" openUF. Neither project is affiliated
with Ubiquiti. UniFi is a Ubiquiti trademark.

Much of this fork's code, tests and documentation was written with the help of an AI coding
assistant (Claude, by Anthropic), and reviewed, tested and committed by the maintainer.

## Code this repository contains or was built from

| Project | Licence | What came from it |
|---|---|---|
| [trueserve/openUF](https://github.com/trueserve/openUF) (2016-2017) | in jonasevcik/openUF's history | The first openUF: the idea, the layout, and the first working discovery announce. Its commits are the oldest in this history. |
| [jonasevcik/openUF](https://github.com/jonasevcik/openUF), Jonas Sevcik | MIT | The openUF this repository grew from: the inform loop, the UCI translation, the device model profiles and most of the daemon. Later work is adopted from it on purpose (`port:` commits name the upstream commit); see [README § What this project changed](docs/FORK-CHANGES.md) for the features that came that way, among them the guest portal, Multicast Suppression, WPA-Enterprise, SAE options, Hotspot 2.0, RADIUS MAC auth and DFS radar reporting. |
| [yesrab/openUF](https://github.com/yesrab/openUF), Yesrab Ali and contributors | GPL-3.0-or-later | The base of this fork: everything up to its `6277bdf` (2026-10-26), including the OpenWrt packages (`package/`), the LuCI app and the Halo theme, plugins and hooks, and the relicence to GPL-3.0-or-later. The JIDU6J11 board profile there is by [wpfyorg](https://github.com/wpfyorg) (its pull request #19). Going back when an updated daemon does not run is an idea from its `644422a`. Later yesrab fixes are merged by hand; its `6702c4e` (2026-12-21) by [Kevin](https://github.com/kevinjosephjohn) found the GCM fault on lua-openssl 0.8.5 (own code here). |
| [fonix232/openUF](https://github.com/fonix232/openUF) | MIT (its LICENSE carries Jonas Sevcik's notice) | Read at `0afe453` and ported, with our own tests: RADIUS Dynamic Authorization relay (`das.lua`, `9f0c05d`); SNMP monitoring (`snmp.lua`, `48f70b6`, `8d8b389`); Hotspot 2.0 realm, HESSID, ANQP and QoS map reading (`a806043`, `fcd23fe`); guest restrictions without the portal (`50c480f`, `2e5d902`); Lock to AP (`07c338d`); and from its `168c362`: refusing an unencrypted controller reply, queries on renamed wiphys, Airtime Fairness and l2guard on renamed phys, blocked clients kept off the AP itself (`ba72836`, `8e15073`, `2b937b4`, `0bd8cc9`). Asking for the settings once after an update, by [fonix232](https://github.com/fonix232) in [pull request 5](https://github.com/fonix232/openUF/pull/5) (own code: from our copy of the last push). |
| [d-malinowski/openUF](https://github.com/d-malinowski/openUF), d-malinowski | MIT (a jonasevcik/openUF fork) | The BT Home Hub 5 Type A board profile (`cf8de43`, merged as pull request #1), and the first 802.11r interop with genuine UniFi APs (`pr/unifi-ft-interop`, adopted 2026-10-25). That interop code has since been replaced by the separate translator below. |
| [d-malinowski/unifi-openwrt-roaming](https://github.com/d-malinowski/unifi-openwrt-roaming) | GPL-3.0-or-later | The `rrb-unifi` translator that lets openUF APs fast-roam with genuine UniFi APs. Not part of this repository: `setup.sh` installs it at a pinned release (v1.5). `tests/fixtures/rrb-unifi/` keeps a copy of its plugin for the compatibility test. |
| luci-theme-bootstrap ([openwrt/luci](https://github.com/openwrt/luci)), Nut & Bolt / Twitter, Inc. | Apache-2.0 | The Halo theme's widget mechanics follow it, as `package/luci-theme-halo` says. |

## People who sent work to this repository

| Who | What |
|---|---|
| [KD Puvvadi](https://github.com/kdpuvvadi) | The U6 In-Wall drawing on the device page: four SVGs (light and dark, LED on and off), made into one drawing whose LED follows the router's real status LED (`017eb1a`). Pull request #1 (merged as `299c875`): openUF's version in the Halo theme's footer (`75f5c4c`) and LuCI tables that stay inside their box (`5c47414`). |
| [Danixu](https://github.com/Danixu) | The Cudy AP3000 Outdoor v1 profile ([issue 2](https://github.com/Fantastic792/openUF/issues/2)), which also showed that the board profile bot refused every profile. Found why fast roaming with UniFi APs did not start with WiFi networks on several VLANs, with the logs and the setting that fixes it ([issue 3](https://github.com/Fantastic792/openUF/issues/3)). |

## Forks whose fixes were ported (2026-12-27)

All are openUF forks. Each commit here names the one it follows; the code is our own unless it says ported.

| Project | What |
|---|---|
| [vulturm/openUF](https://github.com/vulturm/openUF), Mihai Vultur | Transmit Power Auto over an old number (`b53798d`), restarting a hung usteer (`547561e`), the nightly dfs-reset leaving a mesh child's uplink radio alone (`8e86a1b`), neighbour signal strength in dB over -96 (`7b4baf0`), no hourly WPA-Enterprise login (`761a245`), the client's IP address and VLAN learned from its ARP (`7b4c669`; its nft rule and parser are used here), the country table byte (`b24a3b6`) |
| [beimeowbei/openUF-mt7531](https://github.com/beimeowbei/openUF-mt7531) | Client Isolation over the hairpin repair (`17a2c22`), a client with a network override keeping its old uplink entry after a roam (`c903263`), a LAN port turned off in the controller that kept working (`f8b31f1`) |
| [jonasevcik/openUF](https://github.com/jonasevcik/openUF) | The refused WiFi commit (`29b15d5`), stricter reply checks (`eee1eb4`), the failed DHCP revert (`f6632f7`), the RADIUS option names of OpenWrt 24.10 (`95e2fc7`), the uplink and stock VLANs of swconfig boards (`2625d98`), a damaged state file that is no Forget (`131a929`), the random STUN id (`d336900`). Ported with its tests: the wired port on a VLAN on DSA boards (`82bf451`), DNS Assistance (`3e70d51`) |
| [ipankajkumar93/flux](https://github.com/ipankajkumar93/flux) (GPL-3.0-or-later; an OpenWrt UI, not an openUF fork) | Read at `0f8edb3`. Its LED rules: compare with the real light, keep a port light's netdev rule, give the light back on stop. Its finds: usteer without a name for a late SSID (`roam-names.uc`), LuCI's unconfirmed apply undoing a change (`auto-channel.uc`). Its weights for the least busy channel (`channelPick.ts`) are used in `acsguard.lua`. Its idea to reinstall itself after an OpenWrt update (`lib/upgrade/flux.sh`). The speed table and the numbers for choosing a mesh parent (`backhaul-rules.uc`) are used in `backhaul.lua`. Its dry run before a package update (`pkgUpdates.ts`), as an idea. The rest of the code is our own |
| [yesrab/openUF](https://github.com/yesrab/openUF), Yesrab Ali | The newer usteer that disconnects clients (`c482d16`) and its settings at the start (`f6ec162`), a client's WiFi generation from its association (`0fb2618`), LuCI's refused commands (`2d4e3c2`), Test and Commit's `fw3_caps` bit, `cfgtimeout` and `cfgversion_effective` (`0d5b484`); a WiFi VLAN dead on a mesh child, by [DEEJCUK](https://github.com/DEEJCUK) in [issue 25](https://github.com/yesrab/openUF/issues/25) |
| [finneu/openUF](https://github.com/finneu/openUF) | The GCM fault on lua-openssl 0.8.5, found on its own (`2ac9e00`) |

## Read for reference, no code taken

| Project | What we used it for |
|---|---|
| [amd989/unifi-gateway](https://github.com/amd989/unifi-gateway) | The main protocol reference early on: the inform packet, its encryption, the announce. Its daemon was also run against our controller as a cross-check (`8a4c8c4`, `2aa28d2`). |
| [jeffreykog/unifi-inform-protocol](https://github.com/jeffreykog/unifi-inform-protocol) | Inform protocol documentation. |
| [fxkr/unifi-protocol-reverse-engineering](https://github.com/fxkr/unifi-protocol-reverse-engineering) | Protocol notes and a real UAP's captured traffic, used to check field names and the discovery announce. |
| [jamesbraid/unifi-emu](https://github.com/jamesbraid/unifi-emu) (MIT) | Reviewed at `b180786`. Its upgrade handling gave the idea for the optional switch that reports a controller-pushed firmware version (`d923dd8`). No code copied. |
| [paultyng/go-unifi](https://github.com/paultyng/go-unifi), [unpoller/unifi](https://github.com/unpoller/unifi) | Controller REST models, read when looking for field names; [PROTOCOL-VALIDATION.md](PROTOCOL-VALIDATION.md) notes where they differ from the device protocol. |
| [zerotypic/unifi-ble-client](https://github.com/zerotypic/unifi-ble-client) | Bluetooth setup protocol research ([REVERSE-ENGINEERING.md](REVERSE-ENGINEERING.md), Investigation 4). Nothing built from it yet. |
| [antoniocosta/unifi-openwrt](https://github.com/antoniocosta/unifi-openwrt) (GPL-2.0-or-later) | Compared at `6d5a30d` (notes kept outside the repo). Its reverse-engineering of newer UAP firmware gave three features, written fresh in Lua: the remote syslog keys (`syslog.remote.*`), leaving out `WPA-PSK-SHA256` like a UAP, and the client channel width (`chwidth`). Read again at `71c7551` (2026-11-28) for four more, also written fresh: the wpad service enabled after the full-build swap (its `4dffa07`), 2.4 GHz auto-channel kept to 1/6/11 (`2564c0d`, by [rbferreira](https://github.com/rbferreira)), a channel for a radio whose auto-channel failed (`4ba788e`, by [rbferreira](https://github.com/rbferreira)), and WEP or bare Enhanced Open WLANs never built open (`5961f19`). OpenWrt 24.10 cutting raw hostapd options at spaces was found by [bi119aTe5hXk](https://github.com/bi119aTe5hXk) in its pull request #42; its `b552aa3` (2026-12-22) showed that every option with a space is hit. A mesh AP cut off by a cable with link but no gateway, and the loop its fix must avoid, come from its pull request #23 by [rbferreira](https://github.com/rbferreira). A controller reached over IPv6 only (`29f9d49`) and one whose name does not resolve on the AP (`d89b0d6`, `22c6001`) were found there; written fresh. So was the MAC filter change that restarted the WiFi (`ccb1171`). Since then, for 1.0.10 beta 2: no roaming request to a client that has gone silent (`745452e`, antoniocosta), and a WiFi VLAN that the user's own `bridge-vlan` list already carries, found through the report of [EzWiz21](https://github.com/EzWiz21) in [issue 57](https://github.com/antoniocosta/unifi-openwrt/issues/57). A driver without AP/VLAN failing the WiFi of private keys with a VLAN was found by [Darkwiiyou](https://github.com/Darkwiiyou) in [pull request 42](https://github.com/antoniocosta/unifi-openwrt/pull/42). |
| [dutchmillbytes/openwrt](https://github.com/dutchmillbytes/openwrt) | Its TP-Link Deco M5 images and port layout, for `openuf/modelmap/deco-m5.lua`. |

## Tools used in testing, not shipped

| Project | Licence | Use |
|---|---|---|
| [jda/pixiedust](https://github.com/jda/pixiedust) | MIT | Decoding inform captures, and its real UAP and USW captures as a reference for what an unadopted device sends. |
| [dmke/inform-inspect](https://github.com/dmke/inform-inspect) | MIT | Decoding inform captures from the lab. |
| [lua-openssl](https://github.com/zhaozg/lua-openssl) | MIT | AES-GCM/CBC for the inform crypto, on the device and in CI. |
| UniFi Network (Ubiquiti) | proprietary | Run in Docker as the test controller. Behaviour was observed on the wire; no Ubiquiti code is in this repository. |

## The platform

[OpenWrt](https://openwrt.org/), [LuCI](https://github.com/openwrt/luci), hostapd, usteer and
the rest of the OpenWrt package feed, which openUF configures and does not replace.

Missing someone, or a line is wrong? Open an issue and it will be fixed.
