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
  <a href="#documentation">Documentation</a> ·
  <a href="#contributing">Contributing</a> ·
  <a href="#credits">Credits</a>
</p>

---

**Status: young, and still changing.** The stable version is 1.0.9; 1.0.10 is in beta. We test on two routers
and in a virtual lab. Read the [known issues](#known-issues) before people depend on this WiFi.
Not affiliated with Ubiquiti.

## What this is

You have a UniFi controller and a router that runs OpenWrt. openUF makes the controller see that router as a
**U6 In-Wall** access point. You adopt it with one click and set up WiFi in UniFi, as with Ubiquiti's own APs.

- **It is an access point only.** It does not act as a UniFi gateway or switch.
- **It is not firmware.** It is a package on top of OpenWrt, and you can remove it.
- **It is an independent fork** with its own releases, built on
  [yesrab/openUF](https://github.com/yesrab/openUF) and [jonasevcik/openUF](https://github.com/jonasevcik/openUF).
  They have not reviewed it. Much of the code was written with an AI assistant; changes are tested before release.

More: [how it works](docs/HOW-IT-WORKS.md) · [what this fork changed](docs/FORK-CHANGES.md) · [how close it is to a real UniFi AP](docs/UAP-PARITY.md)

## See it

| Waiting to be adopted | Managed by UniFi Network |
|:---:|:---:|
| ![The device page before adoption: "Waiting to be adopted", the controller's address and the device facts](screenshots/device-page-ready-for-adoption.png) | ![The device page after adoption: "This device is managed by UniFi Network"](screenshots/device-page-managed-by-unifi.png) |

More: [all screenshots](docs/SCREENSHOTS.md)

## Features

✅ tested on a real router here · 🧪 tested in our virtual lab only · ⚪ built, not tested here yet

| | What works |
|---|---|
| **Setup** | ✅ Found by the controller and adopted with one click · ✅ A simple page on the AP · ✅ Updates from our package feed |
| **WiFi** | ✅ WPA2, WPA3, Enhanced Open · ✅ A VLAN per WiFi · ✅ Private pre-shared keys · ✅ Channel, width and power · ✅ Schedules · ✅ Speed limits · 🧪 WPA-Enterprise · ⚪ Passpoint |
| **Roaming** | ✅ Fast roaming between openUF APs · ✅ Band steering · ✅ Minimum RSSI · ⚪ Fast roaming with real UniFi APs (a user [reports it works](https://github.com/Fantastic792/openUF/issues/3)) |
| **Mesh** | ✅ An AP goes to the mesh when its cable fails, and back when it returns · 🧪 More than one hop |
| **Guests** | ✅ UniFi's guest portal, with limits per guest |
| **LAN ports** | ✅ A VLAN per port (needs the 1.0.10 beta; in 1.0.9 such a port has no connection) |
| **In the controller** | ✅ Clients, WiFi Experience, channel use, neighbours, Locate, block a client |

More: [every feature and its test state](docs/FEATURES.md)

### New in the 1.0.10 beta

- ✅ Turn a LAN port off and on from the controller
- ✅ WiFi schedules stay off when they should, also after a restart without the controller
- ✅ An AP goes to the mesh when its cable has link but no network behind it
- 🧪 Update openUF with the controller's own **Update** button (off until you turn it on)
- 🧪 See the IP address and VLAN of every WiFi client
- 🧪 openUF comes back by itself after an OpenWrt update
- 🧪 OpenWrt 24.10 routers can be adopted

This is a test release, so things may break. More:
[beta 2](https://github.com/Fantastic792/openUF/blob/beta/docs/release-notes/1.0.10_beta2.md) ·
[beta 1](https://github.com/Fantastic792/openUF/blob/beta/docs/release-notes/1.0.10_beta1.md) ·
[all details](https://github.com/Fantastic792/openUF/blob/beta/docs/release-notes/1.0.10_beta1_details.md)

## Install

**You need:** a router with official OpenWrt (25.12 is best), at least 16 MB of flash, and about 5 MB free.

**New to OpenWrt?** Follow the [step-by-step guide](INSTALL-GUIDE.md). It also shows how to install from the web
page, without SSH.

**With SSH**, one command:

```sh
wget -qO- https://raw.githubusercontent.com/Fantastic792/openUF/main/setup.sh | sh
```

It asks a few questions, then **turns the router into an access point**: no WAN, no DHCP server, no firewall.
To undo it later, run `openuf-convert --revert` and restart. After the install:

1. Open UniFi Network → **Devices** and click **Adopt**.
2. Not in the list? The AP may be on another network. Point it at the controller:
   `ssh root@<ap> 'syswrapper.sh set-inform http://<controller>:8080/inform'`

**Want the beta?** On the AP's page: **Local Settings → Updates → Release channel → beta**. Or over SSH:

```sh
openuf channel beta
apk --wait 60 update && apk --wait 60 upgrade openuf luci-app-openuf
```

More: [other ways to install, channels, updating and going back](docs/INSTALL-OPTIONS.md) ·
[all settings, uninstalling, troubleshooting](USAGE.md)

## Using it with UniFi Network

- **Mesh:** turn on *Wireless Meshing* in UniFi, and *Allow meshing to another access point* on each AP.
- **VLAN per LAN port, or a port off:** tick *Port VLAN* in the AP's settings first.
- **Forget and adopt again:** wait until the AP has shown up once before you send `set-inform`.
- **WiFi schedule at the wrong hours?** Check the time zone in the controller. Use current names, such as
  `Asia/Kolkata`, not `Asia/Calcutta`.

More: [tips for every setting](docs/USING-WITH-UNIFI.md)

## How well it is tested

- **On real routers:** two JioRouter AX6000 (JIDU6401) with OpenWrt 25.12, on UniFi Network 10.6.106 and, for
  1.0.10, also on UniFi OS with 10.6.109. Phones were used for the WiFi tests in October 2026.
- **In a virtual lab:** several OpenWrt machines with simulated WiFi and a real UniFi controller. A full run is part
  of each release.
- **By users:** one runs three Cudy AP3000 Outdoor with a UniFi Dream Machine 7.

**Not tested here:** roaming with real UniFi APs, a UniFi gateway, OpenWrt 24.10 on a router, mesh over several hops
on routers, and a run longer than about a day.

More: [all results, and what earlier projects reported](docs/TESTING.md)

## Known issues

- **A WiFi set to WPA1 has no password in 1.0.9**, so anyone nearby can join. Set it to WPA2. Fixed in the beta.
- **WiFi schedules can run at the wrong hours** when the controller has an old time zone name. See the tip above.
- **A LAN port with its own VLAN has no connection in 1.0.9**, and a port turned off in UniFi stays on. Fixed in the
  beta.
- **On OpenWrt 24.10, 1.0.9 can hang at "Adopting".** Fixed in the beta (tested in the lab only).
- **Fast roaming *to* a UniFi Dream Machine 7 can fail.** A user reported it, also with real UniFi APs.
- **The guest portal's helper (port 8820)** answers on every address of the AP, not only for guests.
- **One iPhone got no address** after it roamed between an openUF AP and a UniFi U6+. The cause is not known.
- **"Open UniFi Network" opens the wrong port on UniFi OS.** Use the **UniFi OS (port 443)** button beside it.
- **India as the site's country:** channels 52 to 144 can't be used.

More: [every open issue, and what each version fixed](docs/KNOWN-ISSUES.md)

## Hardware

Any dual-band OpenWrt router with enough space can work. These have their own profile:

| Router | State |
|---|---|
| JioRouter AX6000 JIDU6401 and its family | ✅ JIDU6401 tested here |
| Cudy AP3000 Outdoor v1 | A user runs three (profile in the 1.0.10 beta) |
| JioRouter JIDU6101, Xiaomi AX3000T, TP-Link Archer C5 v1, TL-WDR3500 v1, Deco M4R, BT Home Hub 5A | Worked for earlier projects, not tested here |
| OpenWrt One, Linksys WRT3200ACM, TP-Link Archer A7 and C7, Deco M5, Dynalink DL-WRX36, and more | Profile only, never run by us |

No profile for yours? The installer makes one, or uses a general one.

More: [all routers and their profiles](docs/HARDWARE.md)

## Documentation

| I want to | Read |
|---|---|
| Install or update, step by step | [INSTALL-GUIDE.md](INSTALL-GUIDE.md) |
| Look up a setting, uninstall, fix a problem | [USAGE.md](USAGE.md) |
| See what changed in each release | [docs/release-notes/](docs/release-notes/) |
| See how each feature is built | [REFERENCE.md](REFERENCE.md) |
| Read how the UniFi protocol works | [PROTOCOL-VALIDATION.md](PROTOCOL-VALIDATION.md), [REVERSE-ENGINEERING.md](REVERSE-ENGINEERING.md) |
| Build the packages | [PACKAGING.md](PACKAGING.md) |
| Write a plugin | [docs/PLUGINS.md](docs/PLUGINS.md) |
| Work on the code | [CLAUDE.md](CLAUDE.md) |

## Contributing

- **Something is broken?** On the AP: **LuCI → openUF → Log → Download support log**, or `openuf support` over SSH.
  Addresses, names and passwords in it are replaced. Send it with a few words in a
  [new issue](https://github.com/Fantastic792/openUF/issues/new).
- **It works on your router?** Tell us that too, with a [field report](field-reports/README.md).
- **Want to add a router or change code?** Pull requests are welcome.

More: [how to contribute](docs/CONTRIBUTING.md)

## Credits

[trueserve](https://github.com/trueserve/openUF) started openUF.
[Jonas Sevcik](https://github.com/jonasevcik/openUF) built most of the daemon.
[yesrab](https://github.com/yesrab/openUF) added the packages, the LuCI app and the theme.
[d-malinowski](https://github.com/d-malinowski/unifi-openwrt-roaming) made fast roaming with UniFi APs possible, and
[KD Puvvadi](https://github.com/kdpuvvadi) drew the device page's picture.
Built on [OpenWrt](https://openwrt.org/) and [LuCI](https://github.com/openwrt/luci).

More: [everyone who helped, and what came from whom](CREDITS.md)

## License

[GPL-3.0-or-later](LICENSE), with an earlier MIT part listed in [NOTICE](NOTICE). `luci-theme-halo` is Apache-2.0.
UniFi is a trademark of Ubiquiti Inc.
