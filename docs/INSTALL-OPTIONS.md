# Install, update and release channels

All ways to install openUF. New to OpenWrt? Start with the [step-by-step guide](../INSTALL-GUIDE.md).

[Back to the README](../README.md)

> **Use the official OpenWrt firmware** for your router, from
> [firmware-selector.openwrt.org](https://firmware-selector.openwrt.org/), for the best
> compatibility. openUF is built and tested on the official OpenWrt 25.12 images. A snapshot,
> custom or vendor build may lack kernel modules openUF uses, because the official package
> source only fits the official kernel: openUF then installs with some features off, or
> not at all.

New to OpenWrt or SSH? The [install and update guide](../INSTALL-GUIDE.md) goes step by step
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
break things). The badges at the top of the README show the newest build on each
channel; every release updates them. Switch on the device page (**Local Settings → Updates → Release channel**) or
with `openuf channel stable`, `openuf channel beta` or `openuf channel alpha`. The device page shows
"update available" under Uptime once a newer openUF is offered; it checks once a day, or now
with **Check for updates** (`openuf check-update`). `openuf channel` refreshes the package lists in the background: if
`apk` then says `Unable to lock database`, wait a few seconds or use `apk --wait 60 …`. **Install update…** on the Overview shows that
release's notes and asks before installing (`openuf install-update`: openUF's own packages
only, in the background, logged to `/tmp/openuf-update.log`; it does a dry run first and stops when an
OpenWrt package would be upgraded too or the storage is too full, and the old version comes back by itself
when the new one does not work or the power goes half way). Going back to a quieter channel keeps the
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

## Install from LuCI, no SSH (OpenWrt 25.12)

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
([guide](../INSTALL-GUIDE.md#update-over-ssh)). `openuf-update` is for the files install
(`install.sh`) only.
Install the packages or the files, never both. The [usage guide](../USAGE.md) covers every
option, the device page, upgrading, uninstalling and troubleshooting.
