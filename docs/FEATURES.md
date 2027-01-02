# Features

Every feature, and where it was tested.

[Back to the README](../README.md)

✅ tested on real hardware here · 🧪 tested in the VM lab only · ⚪ built, not yet validated
here (some have upstream's own results, [see here](TESTING.md#inherited-results-not-verified-here))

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
- UniFi's status colours on a JioRouter AX6000's LED: ✅ blue when adopted; 🧪 white until adopted, blue blinking
  off every 5 s when the controller cannot be reached, rapid blue blinking for Locate
- ✅ Release channels (stable, beta, alpha), the update check and `openuf install-update` over SSH;
  ⚪ "update available" and *Install update…* on the device page

**WiFi from the controller**
- ✅ WPA2, WPA3 (SAE) and Enhanced Open (OWE); private pre-shared keys, each on its own VLAN
- ✅ Band steering, minimum RSSI, load balance, per-client speed limits, WiFi Blackout
  Schedules, the multicast and broadcast blocker, the AP's name in the beacon
- ✅ VLAN per SSID, hidden SSIDs, channel, width and power per radio, 802.11r/k/v
- ✅ WPA-Enterprise (802.1X, WPA2 and WPA3) with the controller's RADIUS profile, RADIUS MAC
  authentication, accounting and CoA/Disconnect; Multicast Suppression (both modes)
- ✅ Hotspot 2.0 / Passpoint, MAC-based VLANs (Virtual Network Override), Lock to AP, guest
  restrictions, TDLS and Country IE
- ⚪ SNMP monitoring, DFS radar reporting
- ✅ Auto channel keeps to the channels the controller allows
- ✅ New in 1.0.2: remote logging to the syslog server set in the controller (the plain
  kind; UniFi's encrypted logging is not supported)
- ⚪ New in 1.0.2: WPA2 networks no longer offer the extra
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
- ✅ Fast roaming (802.11r) between openUF APs, also on a WiFi with a VLAN (needs 1.0.10 beta 5: before, a phone
  could be without data for minutes after the move)
- ⚪ Fast roaming to and from genuine UniFi APs, through
  [d-malinowski's rrb-unifi translator](https://github.com/d-malinowski/unifi-openwrt-roaming); a user reports that it
  works ([issue 3](https://github.com/Fantastic792/openUF/issues/3))

**Statistics**
- ✅ Clients with WiFi Experience, radios and channel use, the uplink, wired hosts per port,
  neighbouring APs and RF scans
- ⚪ New in 1.0.2: each client's channel width (20/40/80/160 MHz) in the client panel,
  which showed 20 MHz for everyone before

**Install**
- ✅ Pure Lua 5.1, no toolchain: one command installs it on OpenWrt 25.12 as packages or as
  files; ⚪ OpenWrt 24.10 with `opkg`

### New in the 1.0.10 beta

In the beta and alpha channels, **not in the stable release** ([how to switch](INSTALL-OPTIONS.md)). It is a test
release and may break things.

**Read more:** [beta 2](https://github.com/Fantastic792/openUF/blob/beta/docs/release-notes/1.0.10_beta2.md) ·
[beta 1](https://github.com/Fantastic792/openUF/blob/beta/docs/release-notes/1.0.10_beta1.md) ·
[beta 1 in detail](https://github.com/Fantastic792/openUF/blob/beta/docs/release-notes/1.0.10_beta1_details.md)
(every fix, who found it, how it was tested)

✅ passed on a JioRouter JIDU6401 · 🧪 VM lab only · ⚪ unit tests only

**Management and updates**
- 🧪 The controller's **Update** button updates openUF itself; a version that does not work is undone. Off by default
- 🧪 openUF installs itself again after an OpenWrt update (25.12, from our feed)
- 🧪 Adoption and WPA2/WPA3 networks on OpenWrt 24.10
- 🧪 A controller with only an IPv6 address
- ✅ A controller with a name the AP cannot look up
- ✅ A controller change is applied again when LuCI's unconfirmed *Save & Apply* undid it

**LAN ports**
- ✅ Turn a LAN port off and on from the controller
- ✅ A device on a LAN port with its own VLAN reaches its gateway

**WiFi and roaming**
- ✅ A WiFi set to WPA1 has its password again (it runs as WPA2); in 1.0.9 it is open
- ✅ WiFi schedules stay off when they should, also after a restart without the controller
- ✅ Transmit Power goes back to Auto from a Custom value
- ✅ The controller shows the IP address and VLAN of every WiFi client
- ✅ A MAC filter change no longer throws every client off that WiFi
- ✅ Client Isolation works together with Multicast Enhancement and Proxy ARP
- ✅ Band steering and roaming help start again when their service (usteer) hangs
- 🧪 usteer gets its settings back when a restart lost them, and learns the 5 GHz networks of a meshed AP
- 🧪 Fast roaming with genuine UniFi APs starts when the WiFi networks are on several VLANs
  (a user's AP beside a UniFi gateway: works, [issue 3](https://github.com/Fantastic792/openUF/issues/3))
- ✅ WPA-Enterprise clients no longer log in again every hour
- ✅ Band steering only asks a device to move, and never disconnects it, also with the newer usteer of OpenWrt 25.12 (beta 2;
  the settings checked on two routers, not with a device)
- ✅ Port VLANs and WiFi on a VLAN work beside your own `config bridge-vlan` list on `br-lan` (beta 2)
- ⚪ WPA-Enterprise and RADIUS MAC login on OpenWrt 24.10 (beta 2)
- ⚪ The controller shows the WiFi generation a device joined with, also while it is quiet (beta 2)
- 🧪 A WiFi on a VLAN works on a meshed Xiaomi AX3000T, Cudy AP3000 Outdoor or BT Home Hub 5A, and whichever port
  the cable is in (since 1.0.10 beta 4)
- ⚪ Private keys with a VLAN no longer take all WiFi down where the driver cannot do them (since 1.0.10 beta 4)
- ✅ After an openUF update the last settings are applied again by themselves (packages only, since 1.0.10 beta 4)

**Coming after beta 2**
- ✅ Block DHCP servers on WiFi, an openUF option, off by default (LuCI, the openUF settings, or `block_wifi_dhcp`) (since 1.0.10 beta 4)
- ✅ Force 40 MHz on 2.4 GHz, an openUF option, off by default (LuCI, the openUF settings, or `force_40mhz_24ghz`):
  without it a radio set to 40 MHz runs at 20 next to other networks (since 1.0.10 beta 4)
- ✅ LED colour from the controller on a JioRouter AX6000 (JIDU6401 and its sisters): the nearest of seven colours, no
  brightness (since 1.0.10 beta 4)
- ✅ The controller's support file button (needs TCP port 28082 open on the controller): the AP sends its `openuf support` log, names, addresses and keys already
  replaced (since 1.0.10 beta 4)
- ✅ DNS Assistance per WiFi network, off by default (option `dns_assistance`, needs the `dnsmasq` package): a DNS cache
  on the AP with backup servers. Only for networks without a VLAN, IPv4, and clients that use the AP's own DNS server
  (since 1.0.10 beta 4)
- ✅ Test and Commit: an AP that a tested change cut off goes back to its old settings by itself. Proven with a push we
  made by hand: our self-hosted controller (10.6.106) fails with an error of its own when it applies a test
- ⚪ The AP reports its temperature, where the board has a sensor. Our controller (10.6.106) notes the sensor but shows no number

**Mesh**
- ✅ An AP goes to the mesh when its cable has link but no network behind it
- ✅ The controller's nightly radar clean-up leaves a meshed AP's WiFi on the air
- ✅ With the cable pulled, the mesh starts after 11 s, not 15 to 22. Data flows again after about 18 s, because the 5 GHz
  radio restarts first
- 🧪 A meshed AP moves to the parent with the faster way to the wire (speed gain not measured)

**Status LED**
- ✅ The light goes back to OpenWrt when openUF stops
- ✅ Its colour repairs itself when something else changes it
- ⚪ LuCI's Overview shows what it does
