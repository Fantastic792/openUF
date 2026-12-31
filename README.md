<p align="center">
  <img src="package/luci-theme-halo/htdocs/luci-static/halo/logo.svg" width="72" alt="">
</p>

<h1 align="center">openUF</h1>

<p align="center">
  <b>Run your OpenWrt access points from UniFi Network.</b><br>
  openUF makes an OpenWrt router look like a Ubiquiti access point to the UniFi controller:
  adopt it, push your WiFi networks to it, see its clients and radios, and mesh it with other
  openUF APs.
</p>

<p align="center">
  <a href="https://github.com/Fantastic792/openUF/actions/workflows/test.yml"><img src="https://github.com/Fantastic792/openUF/actions/workflows/test.yml/badge.svg" alt="Tests"></a>
  <a href="https://github.com/Fantastic792/openUF/releases/latest"><img src="https://img.shields.io/github/v/release/Fantastic792/openUF?label=stable&color=brightgreen" alt="Stable release"></a>
  <a href="https://github.com/Fantastic792/openUF/releases"><img src="https://img.shields.io/github/v/release/Fantastic792/openUF?include_prereleases&filter=%21%2Aalpha%2A&label=beta&color=orange" alt="Beta channel"></a>
  <a href="https://github.com/Fantastic792/openUF/releases"><img src="https://img.shields.io/github/v/release/Fantastic792/openUF?include_prereleases&label=alpha&color=red" alt="Alpha channel"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-GPL--3.0--or--later-blue.svg" alt="License: GPL-3.0-or-later"></a>
  <a href="https://www.lua.org/"><img src="https://img.shields.io/badge/Lua-5.1-blue.svg" alt="Lua 5.1"></a>
</p>

<p align="center">
  <a href="#install">Install</a> ·
  <a href="#using-it-with-unifi-network">Guide</a> ·
  <a href="#how-well-it-is-tested">Tested</a> ·
  <a href="#known-issues">Known issues</a> ·
  <a href="#hardware">Hardware</a> ·
  <a href="#contributing">Contributing</a> ·
  <a href="#credits">Credits</a>
</p>

---

**Status: beta.** openUF runs every day on two routers here and passes 1,730 unit tests and
an automated two-AP lab suite. It is still young: read [Known issues](#known-issues) before
you put it in front of people who depend on the WiFi. Not affiliated with Ubiquiti.

## What this is

UniFi Network manages Ubiquiti's own access points. openUF is a daemon for OpenWrt that
speaks the same protocol, so the controller adopts an OpenWrt router as if it were a
**U6 In-Wall** and manages it like one. It is for people who already run a UniFi controller
and want to use OpenWrt hardware they own, or hardware UniFi doesn't make, as access points
in the same site.

openUF is an access point only: no gateway or switch emulation, by design. How close it gets
to real UniFi APs, family by family and feature by feature: [docs/UAP-PARITY.md](docs/UAP-PARITY.md).

**This repository is an independent fork.** openUF was started by
[trueserve](https://github.com/trueserve/openUF) in 2016, grew up as
[jonasevcik/openUF](https://github.com/jonasevcik/openUF), and this fork is built on
[yesrab/openUF](https://github.com/yesrab/openUF). It has its own releases, fixes and
testing, and is maintained by [Fantastic792](https://github.com/Fantastic792), who also
sends pull requests to yesrab/openUF. The upstream authors have not reviewed or endorsed this
fork. Much of its code was written with the help of an AI coding assistant, and every change
is reviewed and tested before it lands. [CREDITS.md](CREDITS.md) lists every project used and
what came from each.

## See it

The device's own page, before and after the controller adopts it. The picture's LED follows the
router's real status LED, which on a JioRouter AX6000 shows UniFi's colours: white while it
waits for adoption, blue once adopted. (Addresses in these screenshots are examples.)

| Waiting to be adopted | Managed by UniFi Network |
|:---:|:---:|
| ![The device page before adoption: "Waiting to be adopted", the controller's address and the device facts](screenshots/device-page-ready-for-adoption.png) | ![The device page after adoption: "This device is managed by UniFi Network"](screenshots/device-page-managed-by-unifi.png) |

In UniFi Network it shows up as a U6 In-Wall and adopts with one click:

![UniFi Network's device list with an openUF access point ready to adopt](screenshots/unifi-devices-ready-to-adopt.png)

The few settings that stay on the device, behind the root password:

| Controller, hardware profile, wireless | Updates, this page, service |
|:---:|:---:|
| ![Local Settings: inform URL, adoption state, hardware profile, the identity presented and the wireless options](screenshots/device-page-local-settings-top.png) | ![Local Settings: release channel and update check, the page switch, restarts](screenshots/device-page-local-settings-bottom.png) |

## Features

✅ tested on real hardware here · 🧪 tested in the VM lab only · ⚪ built, not yet validated
here (some have upstream's own results, [see below](#inherited-results-not-verified-here))

**Adoption and management**
- ✅ Discovery on the LAN (UniFi Network, the UniFi app, WiFiman) and one-click adoption
  through the same locked-down `ubnt` login a real AP has; adoption by inform URL across
  subnets
- ✅ Locate, client blocking, Forget and re-adopt, in-place upgrades
- ✅ A device page instead of LuCI's login, with LuCI one step away (*Open LuCI* in Local
  Settings), a dashboard, the Halo
  theme, and a Setup page that turns a new router into an AP
- ✅ The device page shows a U6 In-Wall with the router's real status LED: its lit colours
  mixed, steady, blinking for Locate or flickering with traffic (checked on one JioRouter;
  drawing by KD Puvvadi)
- 🧪 UniFi's status colours on a JioRouter AX6000's LED: white until adopted, blue when
  adopted, blue blinking off every 5 s when the controller cannot be reached, rapid blue
  blinking for Locate (not verified on the router yet)
- 🧪 Release channels (stable, beta, alpha) and "update available" on the device page;
  ⚪ *Install update…* from the page (needs a newer release to test)

**WiFi from the controller**
- ✅ WPA2, WPA3 (SAE) and Enhanced Open (OWE); private pre-shared keys, each on its own VLAN
- ✅ Band steering, minimum RSSI, load balance, per-client speed limits, WiFi Blackout
  Schedules, the multicast and broadcast blocker, the AP's name in the beacon
- ✅ VLAN per SSID, hidden SSIDs, channel, width and power per radio, 802.11r/k/v
- 🧪 WPA-Enterprise (802.1X) with the controller's RADIUS profile; Multicast Suppression
  (both modes)
- ⚪ Hotspot 2.0 / Passpoint, RADIUS MAC authentication and CoA/Disconnect, MAC-based VLANs
  (Virtual Network Override), Lock to AP, guest restrictions without the portal, SNMP
  monitoring, TDLS and Country IE, auto-channel limits, DFS radar reporting
- ⚪ New in 1.0.2: remote logging to the syslog server set in the controller (the plain
  kind; UniFi's encrypted logging is not supported); WPA2 networks no longer offer the extra
  `WPA-PSK-SHA256` mode that some older Apple devices refuse, matching a real UniFi AP
  (idea from [antoniocosta/unifi-openwrt](https://github.com/antoniocosta/unifi-openwrt))

**Guest network and uplink**
- ✅ The controller's guest portal: redirect, authorize, per-guest limits
- ✅ Uplink Connectivity Monitor: SSIDs off when the uplink stops answering, back when it
  returns

**Mesh and roaming**
- ✅ One-hop mesh: the AP switches to a wireless uplink when its cable goes and back when it
  returns, with a loop guard; cold boot without a cable
- 🧪 Multi-hop mesh
- ✅ Fast roaming (802.11r) between openUF APs
- ⚪ Fast roaming to and from genuine UniFi APs, through
  [d-malinowski's rrb-unifi translator](https://github.com/d-malinowski/unifi-openwrt-roaming)

**Statistics**
- ✅ Clients with WiFi Experience, radios and channel use, the uplink, wired hosts per port,
  neighbouring APs and RF scans
- ⚪ New in 1.0.2: each client's channel width (20/40/80/160 MHz) in the client panel,
  which showed 20 MHz for everyone before

**Install**
- ✅ Pure Lua 5.1, no toolchain: one command installs it on OpenWrt 25.12 as packages or as
  files; ⚪ OpenWrt 24.10 with `opkg`

### New in the 1.0.10 beta

In the beta and alpha channels, **not in the stable release** ([how to switch](#install)). ✅ here means
passed on a JioRouter JIDU6401 with two controllers, on alpha 6, alpha 8 or beta 1; the rest is lab or unit tests only and may break
things. Please [tell us](https://github.com/Fantastic792/openUF/issues/new) what happened. Who found or wrote
what is in the [release notes](docs/release-notes/1.0.10_beta1.md).

**Management and updates**
- 🧪 the controller's **Update** button updates openUF itself, on every AP from one
  place; a version that does not work is undone. Off by default *(alpha 6)*
- 🧪 openUF installs itself again after an OpenWrt update (25.12, from our feed) *(alpha 5)*
- ✅ a controller change that LuCI's unconfirmed *Save & Apply* undid is applied again
  *(alpha 5)*
- ⚪ WiFi settings that could not be saved are tried again; damaged or wrongly
  encrypted controller replies are refused *(alpha 1)*
- 🧪 adoption and WPA2/WPA3 networks on OpenWrt 24.10 *(alpha 1)*
- 🧪 a controller reached over IPv6 only, or by a name the AP cannot look up *(alpha 7)*
- 🧪 a plugin change is applied when openUF restarts *(alpha 7)*

**LAN ports**
- ✅ turn a LAN port off and on from the controller *(alpha 3)*
- ✅ a device on a LAN port with its own VLAN reaches its gateway *(alpha 2)*

**WiFi and roaming**
- 🧪 Client Isolation together with Multicast Enhancement or Proxy ARP *(alpha 1)*
- ✅ Transmit Power back to Auto from a Custom value *(alpha 1)*
- 🧪 a client with a Virtual Network Override gets its address right after it roams
  here *(alpha 2)*
- 🧪 usteer (band steering, roaming help) is restarted when it hangs, learns the
  5 GHz networks of a meshed AP, and gets its settings again when a restart lost them *(alpha 1, 5; beta 1)*
- 🧪 the log and `selfcheck.sh` name a WiFi network that did not start; a radio whose
  Auto channel failed gets the least busy one *(alpha 5)*
- ✅ WiFi schedules work after a reboot while the controller is away, and nothing
  switches the WiFi back on inside the off time *(alpha 5, 7)*
- 🧪 a radio on Auto that had to take a stand-in channel tries Auto again when the width,
  the country or the blocked channels change *(alpha 7)*
- 🧪 the controller shows the IP address and VLAN of every WiFi client, also on a
  WiFi with its own VLAN *(alpha 7)*
- 🧪 fast roaming with genuine UniFi APs starts when the WiFi networks are on several
  VLANs *(alpha 8)*
- ⚪ WPA-Enterprise clients no longer log in again every hour *(alpha 7)*
- ⚪ the signal strength of neighbour networks goes to the controller in UniFi's own unit
  *(alpha 7)*

**Mesh**
- 🧪 the mesh takes over 11 to 12 s after the cable goes, not 15 to 22 *(alpha 7)*
- ✅ fallback to the mesh when the cable has link but no network behind it *(alpha 4)*
- 🧪 a meshed AP moves to the parent with the faster way to the wire; the speed gain
  is not measured *(alpha 5)*
- ✅ the controller's nightly radar clean-up leaves a meshed AP's uplink radio
  alone *(alpha 4)*

**Status LED**
- ⚪ all colours of the LED come back after LED off, also when openUF restarted in between
  *(alpha 7)*
- ⚪ LuCI's Overview shows what the LED does; the colour repairs itself, a port light
  keeps its rule, and the light goes back to OpenWrt when openUF stops *(alpha 1, 5)*

## How it works

openUF runs beside OpenWrt's own services and drives them; it does not replace them.

1. **Announce.** It sends the discovery packets a UniFi AP sends, presenting a U6 In-Wall
   identity, so the controller and the UniFi app see a device waiting to be adopted.
2. **Inform.** Like a real AP it reports to the controller every few seconds over the inform
   protocol (HTTP, AES-encrypted with the device's key after adoption) and carries out the
   commands in each reply.
3. **Translate.** The controller's configuration (WLANs, radios, VLANs, guest rules, mesh)
   becomes OpenWrt UCI, hostapd and nftables settings, applied with the least disruption it
   can manage. A per-board hardware profile maps the controller's ports and radios onto the
   router's.
4. **Report.** Clients, radios, neighbours and the uplink are read from hostapd, `iw` and the
   kernel and sent back in the controller's own format.

## Install

> **Use the official OpenWrt firmware** for your router, from
> [firmware-selector.openwrt.org](https://firmware-selector.openwrt.org/), for the best
> compatibility. openUF is built and tested on the official OpenWrt 25.12 images. A snapshot,
> custom or vendor build may lack kernel modules openUF uses, because the official package
> source only fits the official kernel: openUF then installs with some features off, or
> not at all.

New to OpenWrt or SSH? The [install and update guide](INSTALL-GUIDE.md) goes step by step
from a factory reset to an adopted access point, from the web page or over SSH, and covers
updating later.

One command on the device, over SSH:

```sh
wget -qO- https://raw.githubusercontent.com/Fantastic792/openUF/main/setup.sh | sh
```

The guided installer identifies the board, asks the few things it cannot know, and does
the rest in an order that never leaves the device unreachable:

1. **Interview.** Every question first. The default installs the `openuf` and
   `luci-app-openuf` packages from this project's latest release, plus the Halo theme where
   there is room; `--headless` installs the daemon alone.
2. **Access-point conversion.** The router role goes: no WAN, the WAN socket joins the LAN,
   DHCP server and firewall off. Everything is left installed and is one command to undo.
3. **Hardware profile**, **controller address** and the **adoption account**, which locks
   itself once the device is adopted.
4. **Dependencies**, including the full `wpad` build, then install and reboot.

Unattended, with every answer as an option (`sh setup.sh --help` lists them):

```sh
wget -qO- https://raw.githubusercontent.com/Fantastic792/openUF/main/setup.sh | sh -s -- \
    --yes --controller 10.0.0.5 --modelmap jiorouter-ax6000-jidu6j01 --no-reboot
```

The packages alone, from the [release page](https://github.com/Fantastic792/openUF/releases):

```sh
apk add --allow-untrusted ./openuf-<ver>.apk ./luci-app-openuf-<ver>.apk   # OpenWrt 25.12
opkg install ./openuf_<ver>_all.ipk ./luci-app-openuf_<ver>_all.ipk         # OpenWrt 24.10
openuf deps --install        # swaps a wpad-basic build for the full one
```

Or from the signed apk feed (OpenWrt 25.12), so `apk upgrade` brings each release:

```sh
wget -O /etc/apk/keys/openuf-feed.pem https://raw.githubusercontent.com/Fantastic792/openUF/main/keys/openuf-feed.pem
echo https://fantastic792.github.io/openUF/apk/packages.adb > /etc/apk/repositories.d/openuf.list
apk update && apk add openuf luci-app-openuf
```

Later releases: `apk update && apk upgrade`. If `apk update` says `WARNING: updating and
opening ...openuf...: UNTRUSTED signature`, the key is not in `/etc/apk/keys/`.

**Stable, beta or alpha.** The feed comes in three channels: stable (final releases, the
default), beta (betas too) and alpha (feature test builds as well: for testers, and they may
break things). The badges at the top of this page show the newest build on each
channel; every release updates them. Switch on the device page (**Local Settings → Updates → Release channel**) or
with `openuf channel stable`, `openuf channel beta` or `openuf channel alpha`. The device page shows
"update available" under Uptime once a newer openUF is offered; it checks once a day, or now
with **Check for updates** (`openuf check-update`). **Install update…** on the Overview shows that
release's notes and asks before installing (`openuf install-update`: openUF's own packages
only, in the background, logged to `/tmp/openuf-update.log`; it does a dry run first and stops when an
OpenWrt package would be upgraded too). Going back to a quieter channel keeps the
installed build until a newer one comes out there (apk does not downgrade by itself). To go back
at once, switch the channel, run `apk update`, then install the build that feed has now by name:
`apk search openuf` shows it (each feed keeps only its newest build), for example
`apk add openuf=1.0.9_beta7-r1 luci-app-openuf=1.0.9_beta7-r1`.

**Updating all APs from the controller.** From 1.0.10 alpha 6, off by default. Turn it on for each AP
(**Local Settings → Updates → Update from the controller**, or `controller_updates` in
`/etc/config/openuf`). When a newer openUF is on that AP's channel, the controller offers an update and
its **Update** button installs it. A version that does not run, or that the controller does not
answer, is undone by itself. The controller shows a UniFi version number, not openUF's, and its
automatic updates (on by default in UniFi, 03:00) count as a click.

**On 1.0.9 beta 6 or older and want betas?** Those versions have no channel switch yet, so
move the router to the beta feed once over SSH, then upgrade:

```sh
sed -i 's|/openUF/apk/packages.adb|/openUF/apk-beta/packages.adb|' /etc/apk/repositories.d/*.list
apk update && apk upgrade
```

**Testing an alpha on 1.0.9 beta 7 or older?** Those versions have no alpha choice yet, so
move the router to the alpha feed once over SSH, then upgrade. The alpha brings the choice with it:

```sh
sed -i -E 's#/openUF/apk(-beta)?/packages.adb#/openUF/apk-alpha/packages.adb#' /etc/apk/repositories.d/*.list
apk update && apk upgrade
```

### Install from LuCI, no SSH (OpenWrt 25.12)

The same signed feed, from the web interface of a router fresh from a reset. The release
page's `.apk` files cannot go through LuCI's *Upload Package*: they are not signed one by
one (the feed's index is), so apk refuses them with `UNTRUSTED signature`. Use the feed:

1. **System → Administration → Repo Public Keys**: paste
   `https://raw.githubusercontent.com/Fantastic792/openUF/main/keys/openuf-feed.pem` and add it.
2. **System → Software → Configure apk**: add this line to `customfeeds.list` and save:
   `https://fantastic792.github.io/openUF/apk/packages.adb`
   Make sure the line does not start with `#`: apk skips a line that does, and openUF never
   shows up in the package list.
3. **Update lists...**, then install `luci-app-openuf` (it brings `openuf` and everything
   it needs) and, for the Halo look, `luci-theme-halo`.
4. If the install warns that the web server and its modules do not match, open the
   **Updates** tab and upgrade `uhttpd` and `uhttpd-mod-ubus`. Until then openUF's page
   stays out and LuCI keeps working.
5. **Services → openUF → Overview**: press *Replace hostapd with the full build* if it is
   offered (openUF does not start on a basic build).
6. **Services → openUF → Setup**: check the detected board, enter the controller address
   (`http://<controller>:8080/inform`), *Save & Apply*, then *Convert to an access point
   and reboot*. The conversion keeps a backup in `/etc/openuf/convert-backup.tgz`.
7. Adopt the device in the UniFi controller. Later releases arrive in LuCI's **Updates** tab.

Upgrading: a feed install takes `apk update && apk upgrade` (or LuCI's **Updates** tab).
From 1.0.9 `setup.sh` adds the feed itself on OpenWrt 25.12. A `setup.sh` install of 1.0.8 or
older has no feed and its packages are pinned to the downloaded files, so add the feed as
above once and run `apk add openuf luci-app-openuf` before the first `apk upgrade`
([guide](INSTALL-GUIDE.md#update-over-ssh)). `openuf-update` is for the files install
(`install.sh`) only.
Install the packages or the files, never both. The [usage guide](USAGE.md) covers every
option, the device page, upgrading, uninstalling and troubleshooting.

## Using it with UniFi Network

What running openUF against UniFi Network 10.6 has taught this project, in the order you
meet it.

**Adopting**
- On the same LAN the AP appears under Devices; click **Adopt**. On another subnet, point
  it at the controller first:
  `ssh root@<ap> 'syswrapper.sh set-inform http://<controller>:8080/inform'`
  (use your controller's inform port if you changed it from 8080). It then shows as
  *Pending*.
- After a **Forget**, wait for the AP to report in once before sending `set-inform` again;
  one sent too early is overwritten (see [Known issues](#known-issues)).
- **Name each device** in the controller. The name is what the beacon advertises when
  *Show Access Point Name in Beacon* is on; a device never named advertises its model,
  such as `U6IW`.

**WiFi settings**
- **Minimum RSSI** goes up to -67 dBm in the UI. openUF disconnects a client after 30 s
  below it and refuses it on that radio until it is 3 dB above.
- **Load balance** has no switch in Network 10.6's UI. It can be set through the
  controller's API on the device's `radio_table` (`loadbalance_enabled`, `maxsta`).
- **Channel width.** Some boards raise the controller's width to their own minimum (the
  JioRouter boards turn 40 MHz into 80 MHz). To run exactly the width the controller sends,
  so Channel AI's plan goes on the air as planned: openUF > Settings > Features > *Use the
  controller's channel width* (off by default).
- **Multicast Suppression** (the old multicast and broadcast blocker): *Aggressive* blocks
  group traffic toward clients except ARP, neighbour discovery and DHCP, and except
  senders on its allow-list; *Conservative* only rate-limits it (100 packets/s, and the same again for each of ARP, neighbour discovery and DHCP; openUF's own
  figure). A controller too old to send the ARP/DHCP bypass gets the strict blocker: then put
  your DHCP server's MAC on the allow-list, or wireless clients get no address.
- **Band steering** comes from the network's toggle or the device's own setting (Off /
  Prefer 5G). Balance is not supported.
- **Airtime Fairness:** set it On for the device after adoption; the controller can hold an
  old Off and push it.
- **Per-port VLANs:** turn on **Port VLAN** in the device's settings first, then set a
  port's Native VLAN. On DSA boards (most WiFi 6 routers) only the native VLAN is applied.
- **Turning a LAN port off** from the controller also needs **Port VLAN** on (1.0.10 alpha 3).
- **WPA-Enterprise (802.1X)** works with a RADIUS profile on the WLAN. Use one port and one
  shared secret for all of a profile's servers (OpenWrt has one of each per WLAN), plain RADIUS
  rather than RadSec, and a full `wpad` build. A RADIUS-assigned VLAN only works for VLANs the
  AP already carries.
- **A client's Virtual Network Override** (MAC-based VLAN, set on the client's page) puts it
  on that network's VLAN on any SSID. The controller only sends it when the site has a UniFi
  gateway and every AP and switch in the site supports it, so one older AP turns it off
  everywhere. The override network must be a corporate network.

**Mesh**
- Turn on **Wireless Meshing** for every AP that should take part. The wired AP then offers
  a hidden mesh network; an AP whose cable goes switches to it about 12 s later and is back
  on the controller within about 25 s, then returns to the cable within a second of it
  coming back. A cabled AP keeps its mesh station even though the controller only sends it
  the mesh name and key.
- A cable that has link but no gateway behind it counts as no cable (1.0.10 alpha 4; not on
  routers with an OpenWrt "swconfig" switch). While the AP is on the mesh that cable is held
  shut against loops, so devices behind it are not connected through the mesh.
- The Uplink Connectivity Monitor is on by default in new sites. An AP with no way out takes
  its SSIDs off the air after about 50 s, so clients move elsewhere.

**Checking an AP**
- `sh tools/selfcheck.sh` (from the source tree, copied over with `scp -O`) checks every
  feature the controller has turned on and prints OK, FAIL or SKIP for each.
- `logread | grep -E 'openuf|backhaul|uplinkmon'` shows what openUF did and why.

## How well it is tested

Only what this project has tested itself is marked tested. Lab VMs have simulated radios, no
switch chip and no PoE, so a lab pass is not a hardware pass.

**Unit tests:** 1,636 pure-Lua tests run on every push (see the badge), with the packaging
tests, an end-to-end adoption simulation and the field-report checks.

**VM lab:** three OpenWrt 25.12 VMs on a simulated WiFi medium and a UniFi Network 10.6.106
controller in Docker. An automated suite (`labtest/`) adopts two APs, pushes settings from the
controller and checks the result on the device and over the air: one AP (16 checks), two APs
with roaming and mesh (8 checks), and a table that changes each controller setting and puts
it back.

**Real hardware:** two **JioRouter AX6000 JIDU6401** units on OpenWrt 25.12.6, managed by a
self-hosted UniFi Network 10.6.106 with no UniFi gateway, 2026-10-27 to 2026-10-29. One unit
wired, the other on a cable or the mesh. Clients: an iPhone, a Samsung Galaxy S22 and a wired
PC. The full record:
[field-reports/2026-10-29-jiorouter-jidu6401-fantastic792.toml](field-reports/2026-10-29-jiorouter-jidu6401-fantastic792.toml).

| Feature | Result |
|---|---|
| Install and upgrade | ✅ 0.1.0 to 0.1.3 with `apk`; the upgrade restarts openUF and the translator |
| Adoption | ✅ Found on the LAN and adopted; Forget and adopt again (see Known issues) |
| WPA3 (SAE) | ✅ Both phones; WPA3 kept after adoption |
| Enhanced Open (OWE) | ✅ A phone joined with OWE |
| Private pre-shared keys | ✅ Two phones, each on its key's VLAN, also after the SSID went off and on |
| Fast roaming between the two units | ✅ iPhone with FT-SAE, one lost ping per roam, both ways. The S22 does not use FT and roamed with a full reconnect (1.5 to 1.8 s) |
| Band steering | ✅ On: a phone on 2.4 GHz was asked to move to 5 GHz about a minute later and accepted. Off: no request in 3 minutes |
| Minimum RSSI | ✅ At -67 dBm a phone walking away was disconnected 44 s after falling below, and refused until it came back |
| Load balance | ✅ With a cap of 1, the more idle of two phones was disconnected 11 s after the second joined |
| Speed limit | ✅ 5 / 2 Mbps measured as 4.69 / 1.80 Mbps; 92 / 92 Mbps without |
| WiFi Blackout Schedule | ✅ Off and on within about 15 s of the times, mesh link untouched |
| Multicast and broadcast blocker | ✅ A host not on the exception list could not reach a phone; listed, it could; DHCP kept working |
| AP name in the beacon | ✅ The controller's device name in both units' beacons, no WPS prompt (unnamed devices: Known issues) |
| Locate | ✅ The LED blinked and stopped |
| Guest portal | ✅ Redirected to the hotspot page, let through once authorized |
| Uplink Connectivity Monitor | ✅ SSIDs off about 50 s after the uplink stopped answering, back about 5 s after |
| Mesh, one hop | ✅ Cable pulled: station on at 16 s, joined at 20 s, controller reached at 24 s. Back on the cable 1 s after it returned. No loop in any run |
| Mesh, cold boot without a cable | ✅ Came up on the mesh |
| Clock after a reboot | ✅ Booted 4 to 6 minutes slow; corrected within about 2 minutes |
| `selfcheck.sh` | ✅ No failures on either unit |
| Per-port VLANs | ⏳ Started: the port moves to its VLAN's bridge; client test not finished |

**Not run here yet:** fast roaming with a genuine UniFi AP, multi-hop mesh on hardware,
Airtime Fairness measured, OpenWrt 24.10, any other board, a UniFi gateway, and a run longer
than a few hours. The upstream projects' results for some of these are
[below](#inherited-results-not-verified-here).

## Known issues

**Open in 1.0.9:**

- **A WiFi schedule can run at the wrong hours when the controller has an old time zone name**, such as
  `Asia/Calcutta` or `US/Eastern`. Seen with the linuxserver.io controller image (Network 10.6.106): it has no
  data for the old name and sends the AP no time zone, so the AP keeps the one it had, often UTC. Pick the
  current name (`Asia/Kolkata`, `America/New_York`) in the controller's settings. `date` on the AP shows its clock.
- **The guest portal's helper (port 8820) answers on every address of the AP**, not only on
  the guest network. A fix needs a guest-portal test on a router first.
- **One report: an iPhone that roamed between an openUF AP and a stock U6+ within a second got
  no address** until the gateway was restarted. Not reproduced; the cause is not known.
- **"Open UniFi Network" opens port 8443 on a UniFi OS controller**, because that is the link
  UniFi OS sends. 1.0.9 adds a second button, **UniFi OS (port 443)**, beside it whenever the
  link is on 8443. Not yet checked on a router; until then open `https://<controller address>/`.

**Fixed in 1.0.10 alpha 1** ([release notes](docs/release-notes/1.0.10_alpha1.md)), still in 1.0.9:

- On OpenWrt 24.10 the AP could stay at "Adopting", and WiFi could go down on WPA2/WPA3 or
  fast-roaming networks. Proven on a 24.10.8 virtual machine, not on a 24.10 router.
- Client Isolation did nothing with Multicast Enhancement or Proxy ARP on.
- Transmit Power set back to Auto could keep the last Custom value.
- WiFi settings that could not be saved, and a failed switch back to DHCP, counted as done.
- A hung usteer (band steering) stayed hung.
- LuCI's Overview prints only the status LED's name, not what the LED is doing. Until then
  trust the openUF device page.

**Fixed in 1.0.10 alpha 2** ([release notes](docs/release-notes/1.0.10_alpha2.md)), still in 1.0.9.
Proven in the VM lab only, which has no switch chip; not verified on a router:

- A wired device on a LAN port with its own VLAN got an address but could not reach anything.
- A client with a Virtual Network Override could wait minutes for an address after moving here
  from another AP.

**New in 1.0.10 alpha 3** ([release notes](docs/release-notes/1.0.10_alpha3.md)), not in 1.0.9.
Proven in the VM lab only; not verified on a router:

- A LAN port can be turned off and on from the controller. Before, a port turned off there kept
  working.

**Fixed in 1.0.10 alpha 4** ([release notes](docs/release-notes/1.0.10_alpha4.md)), still in 1.0.9.
Proven in the VM lab only; not verified on a router:

- An AP whose cable has link but no network behind it stayed cut off. It now goes to the mesh
  after about two minutes, and back when the cable works again.
- The controller's nightly radar clean-up could take all 5 GHz SSIDs of a meshed AP off the air.

**Fixed in 1.0.10 alpha 5** ([release notes](docs/release-notes/1.0.10_alpha5.md)), still in 1.0.9.
Proven in the VM lab only (the LED ones by unit tests); not verified on a router:

- After an OpenWrt firmware update openUF was gone. It now installs itself again (25.12, feed installs).
- A meshed AP could sit behind a close AP with a weak link of its own while a cabled AP was in
  reach. It now moves to the faster way (proven in the VM lab only, speed gain not measured).
- No band steering or roaming help on the 5 GHz SSIDs of a meshed AP.
- An SSID that did not start went unnoticed; the log and `selfcheck.sh` name it now.
- A LuCI change that was not confirmed in time undid a controller change that came meanwhile.
- A WLAN schedule did nothing after a reboot until the controller answered.
- A radio whose automatic channel choice failed got the first channel, not the least busy one.
- The status LED did not repair itself, lost its port rule, and stayed "adopted" after a stop.

**New in 1.0.10 beta 1** ([release notes](docs/release-notes/1.0.10_beta1.md)), which has everything from alpha 1
to 8. Proven in the VM lab:

- An AP whose roaming service (usteer) lost its settings in a restart no longer heard the other APs. It gets
  them again within about a minute. The fault was seen on a router.
- The check for a new openUF said "is the device online?" when one of OpenWrt's own package lists failed.

**New in 1.0.10 alpha 8** ([release notes](docs/release-notes/1.0.10_alpha8.md)):

- Fast roaming with genuine UniFi APs (the rrb-unifi add-on) did not start when the WiFi networks were on
  several VLANs. Reported by [Danixu](https://github.com/Danixu) ([issue 3](https://github.com/Fantastic792/openUF/issues/3)). Proven in
  the VM lab, without a UniFi AP; not verified on a router.
- A profile for the Cudy AP3000 Outdoor v1, sent by [Danixu](https://github.com/Danixu) ([issue 2](https://github.com/Fantastic792/openUF/issues/2)).

**New in 1.0.10 alpha 7** (never released as a build of its own; its changes are in alpha 8) ([release notes](docs/release-notes/1.0.10_alpha7.md)). Proven in the VM lab
at most; not verified on a router:

- **Security:** a WiFi set to WPA1 came up with no password, and one set to WPA1 / WPA2 as WPA3 only.
  Both run as WPA2 now.
- The controller shows each WiFi client's IP address and VLAN.
- A MAC filter or *Lock to AP* change no longer throws every client off that WiFi.
- The mesh takes over 11 to 12 s after the cable goes, not 15 to 22.
- LAN port settings were ignored after an AP had been on the mesh and was back on its cable. *Since proven on a
  router with two controllers, and so is the WiFi schedule fix.*
- A controller reached over IPv6 only, or by a name the AP cannot look up.
- WPA-Enterprise clients no longer log in again every hour; a plugin change is applied at the restart.

**New in 1.0.10 alpha 6** ([release notes](docs/release-notes/1.0.10_alpha6.md)). Proven in the VM lab
only; not verified on a router:

- The controller's **Update** button can update openUF itself (off by default; see *Updating all APs
  from the controller*).

**New in 1.0.9** ([release notes](docs/release-notes/1.0.9.md)):

Confirmed:

- **Forget controller kept the AP away from its controller.** It went back to
  `http://unifi:8080/inform`, so where the name `unifi` does not resolve the AP never came back
  for adoption. It now keeps the address set under Local Settings, or else the one it was
  using. The Forget dialog now says to remove the AP in UniFi Network first.
- **The Controller address under Local Settings did nothing** once the AP had started once.
  Changing it (Local Settings, LuCI Settings, or `uci set openuf.main.inform_url` and a
  restart) now points the AP there. An address you set before this release is only noted:
  save it again to use it.
- **[Install and update guide](INSTALL-GUIDE.md)** for people new to OpenWrt and SSH, from a
  factory reset to an adopted AP and on to the next update. Every step done on two JIDU6401s
  (one from LuCI, one over SSH), including 1.0.7 → 1.0.8 updates.
- **The installer could sit for many minutes on "Downloading openUF"** on a network where
  github.com does not answer: each file waited 30 s before taking the api.github.com way.
  After the first miss, `setup.sh` and `openuf-update` now fetch every other file straight
  from api.github.com. The stall was seen on a JIDU6401; the fix is proven by the packaging
  test.
- **`apk add luci-app-openuf` refused to install** ("kmod-nft-bridge (no such package)") on a
  router whose package source has no such kernel module. `kmod-nft-bridge` and
  `kmod-sched-act-police` are now optional: openUF installs, and only the multicast and
  broadcast blocker and the fallback upload speed limit stay off until they are added
  (`openuf deps --check` names them). Proven by the packaging test, not on that router.
- **A `setup.sh` install never updated with `apk upgrade`**: it installed the release's
  files, which apk pins, and added no feed. On OpenWrt 25.12 `setup.sh` now adds the signed
  feed (key built in) and names the packages, so `apk upgrade` and LuCI's Updates tab bring
  the next release. That step proven on a JIDU6401 (pinned 1.0.7 → feed → `apk upgrade` to
  1.0.8); a whole fresh `setup.sh` run with it not yet.
- **A router set up with `--no-reboot` stopped working until it was restarted.** The
  installer switched off the router's address handout and firewall straight away, but the
  AP setup only happens at the reboot, so in between phones and PCs got no address and the
  controller could not adopt the AP (only one port showed). Now the router keeps working as
  before until you reboot it, and openUF starts on that boot. Proven on a JioRouter AX6000.
- **After `apk upgrade` an AP lost its controller** ("connect failed: host or service not
  provided"): OpenWrt builds older than 2026-10-28 start every upgraded package's service,
  even one the AP setup switched off. dnsmasq came back, took over the AP's DNS, and the
  name `unifi` (the default controller address) no longer resolved. openUF now checks once
  a minute on an AP and stops such a service again (dnsmasq, odhcpd, firewall), and points
  DNS back at the network's own server. Seen on a JIDU6J01; the fix is proven in the VM
  lab. Until you have it, a reboot fixes it.
- **APs plugged into the same switch showed each other as their parent** ("U6 IW Port 5")
  in the controller. Many home switches and ISP routers pass the APs' neighbour messages
  (LLDP) from one AP to the next. Each openUF AP now marks the messages it sends upstream,
  and a marked one is never taken as the parent. Proven on three JioRouter AX6000 units;
  APs still on an older openUF version keep showing up until they are updated too.
- **The installer now stops if openUF is installed twice** (the package and a manual file
  install). Before, an update could land on the copy that is not running and change
  nothing. It says which copy to remove.
- **The one-line install failed at once with `_gh_down: parameter not set`** on the newest
  installer. Fixed in `setup.sh` and `openuf-update`.

Experimental, needs testing on the device:

- **Send a board profile to GitHub** from LuCI (*Share this profile*); a bot checks it and
  opens the pull request. Not yet run end to end.
- **The TP-Link Archer C5 v1 and the BT Home Hub 5 Type A now show as a UAP-IW-HD** (WiFi 5,
  like their radios) instead of a U6 In-Wall (WiFi 6). Proven in the VM lab, not yet on
  these boards. A unit adopted before keeps the old model in the controller and is offered a
  firmware update: after upgrading, forget it in the controller and adopt it again.
- **The TP-Link TL-WDR3500 v1 now shows as a UAP-Pro** (WiFi 4 on both bands, like its radios)
  instead of a U6 In-Wall. Same note: proven in the VM lab only; forget and adopt it again after
  upgrading.
- **The Halo theme shows openUF's version** at the bottom of every LuCI page, and **wide tables
  scroll inside their own box** instead of running past the page on a laptop or tablet
  (contributed by KD Puvvadi). Checked in the VM lab only.
- **The device page shows a U6 In-Wall with the router's real status LED** as it looks: every
  colour part of the LED, mixed (a JioRouter's red, green and blue together show white), and
  whether it is on, off, blinking (Locate) or flickering with traffic, in light and dark mode.
  Drawing by KD Puvvadi. Checked against the real LED on one JioRouter.
- **UniFi's status colours on the JioRouter AX6000's LED** (alpha 3): white until adopted,
  blue when adopted, blue blinking off every 5 s when the controller cannot be reached, rapid
  blue blinking for Locate, off with the controller's LED switch. openUF takes the LED's red
  over from OpenWrt's "running" light once it runs; boot and failsafe still show red. Proven
  in the unit tests only, not verified on the router.

**Fixed in 1.0.8** ([release notes](docs/release-notes/1.0.8.md)):

- **A static IP could land on a bridge port instead of the bridge** on boards whose LAN
  port sits in br-lan, leaving the AP unreachable. It now goes on the bridge.
- **A static IP that could not be applied was still remembered**, so openUF kept
  retrying it at every start. It is now recorded only once it is in place.

**Fixed in 1.0.6** ([release notes](docs/release-notes/1.0.6.md)):

- **Channel AI's quick scan swept every band on each radio** on boards where one radio
  can use several bands, and reported the other bands' channels as its own. Each radio
  now scans only its own band, which also makes the scan shorter.

**Fixed in 1.0.4** ([release notes](docs/release-notes/1.0.4.md)):

- **The install command did not ask its questions** on OpenWrt 25.12: the copy of itself
  it downloads to talk to the keyboard failed (the same github.com download problem), so
  it ran with the default answers. It now fetches that copy through GitHub's API address.

**Fixed in 1.0.2** (upgrade if you run an older one; [release notes](docs/release-notes/1.0.2.md)):

- **The install command stopped on a fresh OpenWrt 25.12 router**, first at "download
  failed" (its download tool gets no answer from github.com) and then at "not signed by the
  openUF release key" (it has no `openssl` to check the signature with), and on images
  with `iw-full` at "required and could not be installed: iw". The installer now fetches
  through GitHub's API address, adds `openssl-util` from OpenWrt's own feed and accepts
  `iw-full`.
- **After the install, neither the router's page nor adoption worked** on stock OpenWrt
  25.12.6: the feed's web server module does not load in the image's older web server, so
  the web server stopped starting, and on a general profile openUF looked for its address
  on a port outside the LAN and never announced itself. The installer now updates the web
  server first, openUF's page stays out (LuCI keeps working) while the two do not match,
  and the address is found on the LAN bridge.
- **A MAC filter with no addresses yet stopped every WiFi change** on that AP. It now
  applies, and with an empty allow list nobody joins that network, as on a UniFi AP.

**Fixed in 1.0.1** (upgrade if you run 1.0.0; [release notes](docs/release-notes/1.0.1.md)):

- **Compressed controller replies could exhaust memory.** A crafted reply of about 8 KB
  could make openUF use about 160 MB of RAM and take down an AP with 128 MB. Sending one
  needs the device's key, which before adoption is the public default key. openUF now
  refuses any reply that unpacks to more than 1 MiB, far more than a real one.
- **Guest rules missing on a guest WLAN without an id.** When the controller sent a guest
  WLAN without its id, the guest firewall rules were not installed. openUF now matches such
  a WLAN by its name.

**Open findings from this project's lab and code audit:**

- **Four settings in the lab's change-and-restore table** (disable a device, mesh station
  off, network enable, port security) do not restore cleanly. Some look like
  test-side problems; port security needs real switch ports to check.
- **A plugin change waited for the next change in the controller.** openUF asked the controller
  for its whole configuration, and a connected AP gets no answer to that. Fixed in 1.0.10
  alpha 7 (lab only so far): openUF applies its own copy of the last configuration. Right after
  the update there is no copy yet; any edit in the controller makes one.
- **On a phone, System > Software in the Halo theme moves about 22 pixels sideways.** Seen in
  the lab before and after the table fix above; the cause is not found yet.
- The file-by-file audit is about a third of the way through the core files. Findings are
  fixed or listed here before a release.

**Found in testing on hardware:**

- **A new neighbour reloaded WiFi once.** The code that did this left openUF with its former
  802.11r translator, before 1.0.0. Not checked again on a router since.
- **AP name and hostname.** With *Show Access Point Name in Beacon* on, a device not named in
  the controller beacons its model (such as `U6IW`), where a UniFi AP sends no name. WiFiman
  shows the router's hostname; openUF now sets it from the controller's name, which is not yet
  checked on a router.
- **Silent disconnects.** Minimum RSSI and load balance disconnect clients without a log line.
- **Re-adoption.** After a Forget, a `set-inform` sent while the reset's own one is pending
  is overwritten, and the `ubnt` account is locked only when openUF next restarts.
- **Mesh switch time.** After the cable goes, the mesh link started 15 to 22 s later instead of
  10. Fixed in 1.0.10 alpha 7: 11 to 12 s in the lab, not measured on a router yet.
- **IPv6-only controller.** The controller's wake-up call (STUN) works over IPv4 only. Without
  it a click in the controller waits for the AP's next report, a few seconds.
- **ath10k radios and background scans.** The firmware of some of these chips (QCA9882) can
  crash after a background scan (reported by aidanrigoni). openUF's own background scans are off
  unless you set `neighbour_scan_interval`; leave them off on such a router.
- **DFS channels under country India.** Linux's regulatory database gives India no DFS
  region, and the kernel then refuses the radar check on every driver, so channels 52-144
  cannot be used in a site set to India. The JioRouter profiles keep DFS out for this
  reason; whether the MT7986 runs DFS under another country is not yet checked.

## Hardware

Any dual-band OpenWrt device with **16 MB of flash or more** and about 5 MB free on
`/overlay` (the AES-GCM crypto the controller insists on needs `libopenssl3`). A **full
`wpad` build** is required and the installer swaps it in.

| Board | Profile | Tested here |
|---|---|---|
| JioRouter AX6000 JIDU6J01 family (JIDU6J01, 6201, 6401, 6601, 6701) | `jiorouter-ax6000-jidu6j01` | ✅ JIDU6401, see above. DFS channels are left out on purpose: the radar check failed when tested, under country India, where no Linux AP can run one (see Known issues) |
| JioRouter AX6000 JIDU6101 | `jiorouter-ax6000-jidu6101` | Not here; [inherited](#inherited-results-not-verified-here) |
| TP-Link Archer C5 v1 | `archer-c5-v1` | Not here; inherited |
| TP-Link TL-WDR3500 v1 | `tl-wdr3500-v1` | Not here; inherited (8 MB flash, needs an image with the crypto built in) |
| TP-Link Deco M4R v1 / v2 | `deco-m4r-v1` | Not here; inherited |
| Xiaomi Mi Router AX3000T | `xiaomi-ax3000t` | Not here; inherited |
| BT Home Hub 5 Type A | `bt-homehub-v5a` | Not here; [inherited](#inherited-results-not-verified-here) (adopted on 25.12.6 by a jonasevcik/openUF contributor) |
| TP-Link Archer A7 v5 / C7 v4 / C7 v5, Deco M5 v1-v3, Deco M4R v4, Dynalink DL-WRX36 | from the OpenWrt sources | Never run on the board |
| JioRouter AX6000 JIDU6J11 family (Qualcomm, JIDU6J11, 6111, 6411, 6611, 6711, 6811, 6911) | `jiorouter-ax6000-jidu6j11` | Not tested here; ported from yesrab/openUF, whose author checked the layout on a JIDU6J11 snapshot. Controller provisioning unverified |
| Linksys WRT3200ACM | `linksys-wrt3200acm` | Not tested here; ported from yesrab/openUF, from the OpenWrt sources, never run on the board |
| OpenWrt One | `openwrt-one` | Not tested here; ported from yesrab/openUF, from the OpenWrt sources, never run on the board. Presents as a U6 Mesh Pro, not adopted by any controller yet |
| Cudy AP3000 Outdoor v1 | `cudy-ap3000outdoor-v1` | Not here; sent by [Danixu](https://github.com/Danixu), who runs three of them. Its port entry and LED are changed from that profile and not run yet |
| TP-Link WR1043ND v2 | `tl-wr1043ndv2` | Single band; profile only |

Anything else runs on a generic dual-band or single-band profile, or on one the installer
generates from the running device. Each profile's details are in
[REFERENCE.md § Supported hardware](REFERENCE.md#supported-hardware). A board you have
tested belongs in a [field report](field-reports/README.md).

## Documentation

| Document | What it is for |
|---|---|
| [USAGE.md](USAGE.md) | Installing by hand, every configuration option, the device page and LuCI app, upgrading, troubleshooting |
| [REFERENCE.md](REFERENCE.md) | Every feature with its implementation status, the hardware matrix, local testing and protocol notes. Its status column is largely the upstream projects' |
| [PROTOCOL-VALIDATION.md](PROTOCOL-VALIDATION.md) | What was confirmed against a live controller, with the wire evidence; it wins where other documents disagree |
| [REVERSE-ENGINEERING.md](REVERSE-ENGINEERING.md) | What is not implemented yet, what is known about it, and the experiment plan |
| [PACKAGING.md](PACKAGING.md) | The OpenWrt packages, the LuCI app, the theme and the release workflow |
| [docs/PLUGINS.md](docs/PLUGINS.md) | The opt-in hook for third-party edits to each WLAN's options |
| [field-reports/](field-reports/README.md) | Hardware test results, and how to send yours |
| [docs/release-notes/](docs/release-notes/) | What changed in each release, in plain words |
| [CREDITS.md](CREDITS.md) | Every project openUF used, and what came from each |
| [CLAUDE.md](CLAUDE.md) | Working notes for contributors: the constraints and the landmines |

## Contributing

Issues and pull requests are welcome at [github.com/Fantastic792/openUF](https://github.com/Fantastic792/openUF).

**Reporting a problem.** Make a support log and send it with a few words on what happened:
LuCI > openUF > Log > **Download support log**, or over SSH `openuf support` (it prints the
file's path in `/tmp`). It is one text file with everything needed to look into the problem
(versions, openUF's state and log, the system log, network, WiFi, DNS and firewall setup,
services, packages). Every IP and MAC address, SSID, hostname, key and password in it is
replaced on the router by a token like `IP-3` or `MAC-7` (the same address is the same token
throughout) before the file is written. Read it before you send it if you like; it is plain text.

**Send a field report.** The most useful contribution: test a feature on your hardware and
send the result in the [field-report format](field-reports/README.md), as a pull request
with one TOML file or through the **Field report** issue form. A failure is as useful as a
pass. `python3 tools/field_report.py check <file>` validates it before you send it.

**Your router has no profile?** (Experimental: not yet run end to end.) On the router, LuCI > openUF > Settings: choose *Custom
profile* (filled in from what the board reports), check the sockets, radios and LED, save,
then *Share this profile* > **Send to openUF on GitHub**. That opens the **Board profile**
issue form already filled in; press Submit. A bot checks the file (exported by openUF, no
addresses, passes openUF's profile checks and the full test suite, and no shipped profile has
the board) and opens the pull request, or says on the issue what is wrong. A board that
already has a profile gets no share button and nothing is sent. Without LuCI,
`openuf probe export` prints the file and its `share_url`.

**Report a problem** with the board and OpenWrt version, the controller version, and the
output of `openuf status` and `logread -e openuf` on the device. Say what the controller
showed. Leave out passwords, WiFi keys and public addresses.

**Add a hardware profile.** On a DSA board the installer can generate one (`setup.sh`, or
*Export* on the LuCI settings page); otherwise write `openuf/modelmap/<vendor>-<model>.lua`
from the board's OpenWrt DTS and `board.d` entry, following
[the device-map guide](.claude/skills/add-device-map/SKILL.md), and say in its
header what was and was not confirmed on the hardware.

**Change the code.** The daemon is Lua 5.1 as OpenWrt ships it, the installers are POSIX
shell for busybox; the constraints are listed in [CLAUDE.md](CLAUDE.md). Before a pull
request:

```sh
eval $(luarocks path --local) && lua tests/run_tests.lua   # the suite, pure Lua, no hardware
bash -n setup.sh && dash -n setup.sh                         # both shells, for every script touched
sh tools/dist.sh --verify                                    # the stripped tree is bytecode-identical and still passes
```

A new test file is registered in `tests/run_tests.lua`. Comments explain *why*, naming the
failure that motivated the code. Where a fact cannot be determined, report nothing rather
than a plausible guess. Protocol changes start from PROTOCOL-VALIDATION.md. No device
addresses, passwords or controller keys go into the tree. CI runs the suite, the release
verification and the field-report check on every push.

**Test without hardware.** `sh tools/simulate.sh --adopt` runs an adoption round-trip against
the Python controller stub; `tools/validation/` has a Docker UniFi controller for the real
thing.

## Credits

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

**[CREDITS.md](CREDITS.md)** has the details: what came from each project (with commits),
what was only read, and the tools used in testing. Something missing or wrong there? Open an
issue.

## License

[GPL-3.0-or-later](LICENSE). [NOTICE](NOTICE) lists the copyright holders and preserves the
MIT notice of the earlier openUF work. `luci-theme-halo` is Apache-2.0.

UniFi is a trademark of Ubiquiti Inc. This project is not affiliated with or endorsed by
Ubiquiti.

---

## What this fork changed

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
| Plugins | — | An opt-in hook for third-party edits to each WLAN's options ([docs/PLUGINS.md](docs/PLUGINS.md)), off by default; from [jonasevcik/openUF](https://github.com/jonasevcik/openUF) |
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
| Install | — | One `setup.sh` command or the LuCI page; on OpenWrt 25.12 it adds a signed package feed, so `apk upgrade` and LuCI's Updates tab bring the next release; a step-by-step [install and update guide](INSTALL-GUIDE.md) |
| Required packages | `kmod-nft-bridge` and `kmod-sched-act-police` were required, so a router without them could not install | Optional: openUF installs, and only the multicast/broadcast blocker and the fallback upload speed limit wait for them (`openuf deps --check`) |
| Model shown per board | Every board showed as a U6 In-Wall | Older WiFi 5 boards show as a UAP-IW-HD and the WiFi 4 TL-WDR3500 as a UAP-Pro, to match their radios; proven in the VM lab only |
| Static IP | Could land on a bridge port and cut the AP off; one that failed was retried at every start | Goes on the bridge, and is remembered only once applied |
| LuCI | — | A Setup page for a new router |
| Device page picture | A round ceiling-AP icon | A U6 In-Wall drawing by KD Puvvadi whose LED follows the router's real status LED, its colours mixed as on the device; checked on one JioRouter |
| Updates | `apk upgrade` by hand, and every router on the feed was offered betas | Stable, beta and alpha channels; the device page says when an update is out and installs openUF's own packages after asking |
| LuCI footer and tables | No version shown; wide tables ran past the page | The Halo footer shows openUF's version, and wide tables scroll in their own box (pull request #1 by KD Puvvadi) |
| Tools | — | `tools/selfcheck.sh`, `tools/verify.py` (UniFi OS consoles and the self-hosted Network application), field reports with `tools/field_report.py`, and the VM lab suite in `labtest/`: before each release it checks that a test cannot lock out an AP, pushes more than 100 controller settings one by one and puts each back, installs and removes openUF cleanly, then runs one-AP and two-AP checks (clients, VLANs, guest, roaming, mesh). The lab's WiFi is simulated, so hardware results are listed apart |

## Inherited results, not verified here

The upstream projects ([yesrab/openUF](https://github.com/yesrab/openUF) and, before it,
[jonasevcik/openUF](https://github.com/jonasevcik/openUF)) reported the results below on
their own hardware. This fork has changed a lot since (the table above), and **has not
re-run these tests on its current code**. They are probably still true, but they are not
verified. If you can run any of them, please send a [field report](field-reports/README.md):
a pull request with one TOML file, or the **Field report** issue form. A confirmed result
moves up into [How well it is tested](#how-well-it-is-tested) with your name on it.

| Result reported by an upstream project | Field-report id |
|---|---|
| The core validated on real hardware against a **UniFi Cloud Gateway Ultra** on UniFi Network 10.x | `adoption`, `statistics` |
| **Fast roaming between openUF and a genuine UniFi AP** through the 802.11r translator | `ft-unifi` |
| **Per-port VLANs** on a Xiaomi AX3000T against a UCG Ultra, with a client getting its address on the assigned VLAN | `port-vlan` |
| **VLAN-tagged SSIDs**, end to end with a client on a tagged IoT network | `vlan-ssid` |
| **Airtime Fairness** On, pushed by a UCG Ultra and read back on four radios (ath10k, ath9k, two mt76) | `airtime-fairness` |
| **IoT Optimization: Force WiFi 4 Mode**, end to end | `radio-settings` |
| **Mesh** on a TP-Link Deco M4R v1, adopted and meshed by a user | `mesh-one-hop`, `board-profile` |
| **TP-Link Archer C5 v1** confirmed end to end, the reference device | `board-profile` |
| **TP-Link TL-WDR3500 v1** confirmed, with a custom image | `board-profile` |
| **BT Home Hub 5 Type A** (lantiq xrx200, DSA): adoption, the WiFi push and live clients on OpenWrt 25.12.6 against a UCG Ultra; `install.sh`, radio settings and Locate not confirmed; VLAN-tagged SSIDs build on `lan1`, so they assume the uplink cable is in `lan1` | `board-profile` |
| **JioRouter AX6000 JIDU6101**, the original lab APs | `board-profile` |
| **Xiaomi Mi Router AX3000T** confirmed, WiFi 6 | `board-profile` |
| **OpenWrt 24.10** with `opkg` | `openwrt-24.10` |
| **Multicast Suppression** from jonasevcik/openUF: both modes captured on the wire and the nft rules accepted by a real nft. This fork has since run all three modes over simulated WiFi in its VM lab (see [PROTOCOL-VALIDATION](PROTOCOL-VALIDATION.md#multicast-suppression-jonasevcik-f46cf36-2026-10-27)); not yet on a real radio | `blocker` |
| **TDLS and the Country IE** from jonasevcik/openUF: written into UCI and hostapd on two APs by a real push; the **pairwise cipher** probe read on two boards (one 5 GHz radio reports CCMP only) | `radio-settings` |
| **Hotspot 2.0 / Passpoint** from jonasevcik/openUF: wire captured and the generated config parsed by a real hostapd; no Passpoint client has associated | `passpoint` |
| **WPA-Enterprise** from jonasevcik/openUF: their lab push replayed end to end; this fork's VM lab has had a client log in with PEAP against FreeRADIUS. Not yet on a real radio | `wpa-enterprise` |
| **DFS radar event** from jonasevcik/openUF: the controller's handler accepted it and refused a copy without its channel; no live radar hit captured | `dfs` |
| **MAC-based VLANs** from jonasevcik/openUF: the push captured on a live controller with a UCG Ultra, and the accept file, VLAN section and live hostapd confirmed on two APs; no real client has been moved to a VLAN by MAC | `mac-vlan` |
| The feature-by-feature status in [REFERENCE.md](REFERENCE.md) and the evidence in [PROTOCOL-VALIDATION.md](PROTOCOL-VALIDATION.md), except where this README's own results cover it | any |

An upstream project's topology view, two openUF APs beside a UniFi Cloud Gateway Ultra:

![UniFi Network's topology view with two openUF access points and their clients](screenshots/unifi-topology.png)
