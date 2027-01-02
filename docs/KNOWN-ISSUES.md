# Known issues

What is open now, then what each version fixed.

[Back to the README](../README.md)

## Open now

- **A WiFi set to WPA1 comes up with no password in 1.0.9**, so anyone nearby can join. Set it to WPA2 in the
  controller. Fixed in the 1.0.10 beta.
- **Band Steering can disconnect devices on OpenWrt 25.12**, in 1.0.9 and 1.0.10 beta 1: the newer steering service
  (usteer, December 2026) drops a 2.4 GHz device that does not move. Turn Band Steering off until you have beta 2.
- **A WiFi schedule can run at the wrong hours when the controller has an old time zone name**, such as
  `Asia/Calcutta`. Seen with the linuxserver.io controller image (Network 10.6.106): it has no data for the old
  name and sends the AP no time zone, so the AP keeps the one it had, often UTC. Pick the current name
  (`Asia/Kolkata`) in the controller's settings. `date` on the AP shows its clock.
- **Fast roaming *to* a UniFi Dream Machine 7 (UDM7) can fail.** Reported by [Danixu](https://github.com/Danixu)
  ([issue 3](https://github.com/Fantastic792/openUF/issues/3)), who sees it from genuine UniFi APs too, so it looks like a UniFi fault. There is a
  [thread on it](https://community.ui.com/questions/UDR-5G-Max-Express-7-Fast-Roaming-authentication-failures-and-a-possible-switch-ACL-issue/e1180d54-aa89-4803-99a3-de00a9e5cd0a)
  in the UniFi community. Not checked here.
- **Private pre-shared keys with a VLAN need a WiFi driver that lists `AP/VLAN`** in `iw phy`. Reported for the
  same feature elsewhere on ath11k (Linksys MX8500), whose standard driver does not. Up to 1.0.10 beta 2 one such key
  takes down every WiFi of that radio. Since beta 4 those keys are left out, the log says so, and the rest stays up.
- **A WiFi on a VLAN has no network on a meshed Xiaomi AX3000T, Cudy AP3000 Outdoor or BT Home Hub 5A**, or when the
  cable is not in the port the profile names. Found by [DEEJCUK](https://github.com/DEEJCUK), in
  [yesrab/openUF issue 25](https://github.com/yesrab/openUF/issues/25). Fixed in 1.0.10 beta 4 (proven in the lab only).
- **A VLAN you exclude on a LAN port is not kept off it** on boards with a DSA switch (most newer routers), when the port
  stays on the main network. Its tagged frames may still pass. Since 1.0.10 beta 5 the log says so. To keep a device
  away from your other networks, give its port a network of its own.
- **The guest portal's helper (port 8820) answers on every address of the AP**, not only on
  the guest network. A fix needs a guest-portal test on a router first.
- **One report: an iPhone that roamed between an openUF AP and a stock U6+ within a second got
  no address** until the gateway was restarted. Not reproduced; the cause is not known.
- **"Open UniFi Network" opens port 8443 on a UniFi OS controller**, because that is the link
  UniFi OS sends. 1.0.9 adds a second button, **UniFi OS (port 443)**, beside it whenever the
  link is on 8443. Not yet checked on a router; until then open `https://<controller address>/`.

## Open findings from our lab and code audit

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

## Found in testing on hardware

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

## 1.0.10 beta

**Fixed in the 1.0.10 beta, still in 1.0.9** ([short notes](https://github.com/Fantastic792/openUF/blob/beta/docs/release-notes/1.0.10_beta1.md),
[all details](https://github.com/Fantastic792/openUF/blob/beta/docs/release-notes/1.0.10_beta1_details.md)). The ones that hurt most:

- **OpenWrt 24.10:** the AP could stay at "Adopting", and WiFi could go down on WPA2/WPA3 or fast-roaming networks.
- **WiFi schedules** did nothing after a restart until the controller answered.
- **MAC filter or *Lock to AP*:** one change threw every client off that WiFi.
- **Client Isolation** did nothing with Multicast Enhancement or Proxy ARP on.
- **LAN ports:** a port turned off in the controller kept working, and a device on a port with its own VLAN got an
  address but could not reach anything.
- **Mesh:** an AP whose cable has link but no network behind it stayed cut off, and the controller's nightly radar
  clean-up could take a meshed AP's 5 GHz WiFi off the air.
- **Band steering and roaming help** stayed off after their service hung.
- **OpenWrt updates** removed openUF.

**Fixed in beta 2** ([notes](https://github.com/Fantastic792/openUF/blob/beta/docs/release-notes/1.0.10_beta2.md)), unit tests only so far:

- **Band Steering** disconnected devices with the newer usteer of OpenWrt 25.12.
- **WPA-Enterprise and RADIUS MAC login** on OpenWrt 24.10: nobody could log in.
- **VLAN on a LAN port** of a router with a swconfig switch never reached the uplink cable.
- **A damaged settings file** took WiFi down.

**Fixed in beta 5** ([notes](https://github.com/Fantastic792/openUF/blob/beta/docs/release-notes/1.0.10_beta5.md)), on a real router:

- **Moving between two APs on a WiFi with a VLAN** could leave a phone without data for up to 5 minutes.
- **Passpoint** could take every WiFi of a radio off the air.

Still open:

- **LuCI's Overview** prints only the status LED's name, not what the LED is doing. Trust the openUF device page.

## 1.0.9

**New in 1.0.9** ([release notes](release-notes/1.0.9.md)):

Confirmed:

- **Forget controller kept the AP away from its controller.** It went back to
  `http://unifi:8080/inform`, so where the name `unifi` does not resolve the AP never came back
  for adoption. It now keeps the address set under Local Settings, or else the one it was
  using. The Forget dialog now says to remove the AP in UniFi Network first.
- **The Controller address under Local Settings did nothing** once the AP had started once.
  Changing it (Local Settings, LuCI Settings, or `uci set openuf.main.inform_url` and a
  restart) now points the AP there. An address you set before this release is only noted:
  save it again to use it.
- **[Install and update guide](../INSTALL-GUIDE.md)** for people new to OpenWrt and SSH, from a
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
  over from OpenWrt's "running" light once it runs; boot and failsafe still show red. Blue when
  adopted is seen on a JIDU6401 since; the other looks are proven in the unit tests only.

## 1.0.8

**Fixed in 1.0.8** ([release notes](release-notes/1.0.8.md)):

- **A static IP could land on a bridge port instead of the bridge** on boards whose LAN
  port sits in br-lan, leaving the AP unreachable. It now goes on the bridge.
- **A static IP that could not be applied was still remembered**, so openUF kept
  retrying it at every start. It is now recorded only once it is in place.

## 1.0.6

**Fixed in 1.0.6** ([release notes](release-notes/1.0.6.md)):

- **Channel AI's quick scan swept every band on each radio** on boards where one radio
  can use several bands, and reported the other bands' channels as its own. Each radio
  now scans only its own band, which also makes the scan shorter.

## 1.0.4

**Fixed in 1.0.4** ([release notes](release-notes/1.0.4.md)):

- **The install command did not ask its questions** on OpenWrt 25.12: the copy of itself
  it downloads to talk to the keyboard failed (the same github.com download problem), so
  it ran with the default answers. It now fetches that copy through GitHub's API address.

## 1.0.2

**Fixed in 1.0.2** (upgrade if you run an older one; [release notes](release-notes/1.0.2.md)):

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

## 1.0.1

**Fixed in 1.0.1** (upgrade if you run 1.0.0; [release notes](release-notes/1.0.1.md)):

- **Compressed controller replies could exhaust memory.** A crafted reply of about 8 KB
  could make openUF use about 160 MB of RAM and take down an AP with 128 MB. Sending one
  needs the device's key, which before adoption is the public default key. openUF now
  refuses any reply that unpacks to more than 1 MiB, far more than a real one.
- **Guest rules missing on a guest WLAN without an id.** When the controller sent a guest
  WLAN without its id, the guest firewall rules were not installed. openUF now matches such
  a WLAN by its name.
