# Using openUF with UniFi Network

Tips for each part of UniFi Network.

[Back to the README](../README.md)

What running openUF against UniFi Network 10.6 has taught this project, in the order you
meet it.

**Adopting**
- On the same LAN the AP appears under Devices; click **Adopt**. On another subnet, point
  it at the controller first:
  `ssh root@<ap> 'syswrapper.sh set-inform http://<controller>:8080/inform'`
  (use your controller's inform port if you changed it from 8080). It then shows as
  *Pending*.
- After a **Forget**, wait for the AP to report in once before sending `set-inform` again;
  one sent too early is overwritten (see [Known issues](KNOWN-ISSUES.md)).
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
  rather than RadSec, and a full `wpad` build. A VLAN chosen by the
  RADIUS server works for every VLAN that a WiFi on the same AP uses, also with RADIUS MAC login.
  For any other VLAN the client stays in the WiFi's own network, or is refused when the profile
  says "required".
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
