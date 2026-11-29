# openUF and real UniFi access points: what matches, what is emulated, what cannot be done

openUF makes an OpenWrt device appear to a UniFi controller as a UniFi access point. This page
says, feature by feature, how close that is, and which families of real UniFi APs have each
feature. It replaces the older U6 In-Wall-only page.

## Which UniFi AP openUF shows

Each board's device map (`openuf/modelmap/`) names the identity it shows (`ufmodel`). The
identity sets the model, the radio slots and the port list the controller expects.

| Identity (`ufmodel`) | Shown as | Used by | Proof |
|---|---|---|---|
| `u6iw` (default) | U6 In-Wall (U6IW), WiFi 6, 5 ports | 5 board maps | hardware |
| `u7hd` | UAP-AC-HD (U7HD), WiFi 5 | 3 board maps | none |
| `uapg1-lr` | UAP-LR (BZ2LR), WiFi 4, single band | 2 board maps | none |
| `uhdiw` | UAP-IW-HD (UHDIW), WiFi 5, 5 ports | 3 board maps | lab (fresh adoption, five-port fake board) |
| `u7p` | UAP-Pro (U7P), WiFi 4 on both bands, 2 ports | 1 board map | lab (fresh adoption) |
| `uapg1`, `uapg2-ac-lr` | UAP (BZ2), UAP-AC-LR (U7LR) | no board map yet | none |

### Best identity per board

The closest real model by WiFi generation, streams and socket count (the controller's model list
and Ubiquiti's spec pages, e.g. https://techspecs.ui.com/unifi/wifi/uap-ac-hd),
next to the identity each map uses today. No board map has a 6 GHz radio, WiFi 7 or an outdoor
case, so the U6 Enterprise, U7 Pro and U7 Outdoor identities are not needed yet: they come with
the first such board.

| Board map | Board's radios, sockets | Uses | Closest real model | Note |
|---|---|---|---|---|
| `jiorouter-ax6000-jidu6101`, `-jidu6j01` | WiFi 6 / WiFi 6, 5 | `u6iw` | U6 In-Wall | match |
| `dynalink-dl-wrx36` | WiFi 6 / WiFi 6, 5 | `u6iw` | U6 In-Wall | match |
| `xiaomi-ax3000t` | WiFi 6 / WiFi 6, 4 | `u6iw` | U6 In-Wall | match |
| `generic-dualband-ap` | unknown, 2 | `u6iw` | - | the board decides |
| `archer-a7-v5` | WiFi 4 / WiFi 5, 5 | `uhdiw` | UAP-IW-HD | match |
| `archer-c5-v1` | WiFi 4 / WiFi 5, 5 | `uhdiw` | UAP-IW-HD | match (was `u6iw`: forget and adopt again after the upgrade) |
| `bt-homehub-v5a` | WiFi 4 / WiFi 5, 4 | `uhdiw` | UAP-IW-HD | match (was `u6iw`: as above) |
| `deco-m4r-v1`, `deco-m4r-v4`, `deco-m5` | WiFi 4 / WiFi 5, 2 | `u7hd` | UAP-AC-HD (WiFi 5 Wave 2 like these boards, 2 sockets) | match; `u7hd` adopted and meshed on a real Deco M4R |
| `tl-wdr3500-v1` | WiFi 4 / WiFi 4 (2x2 each), 5 at 100 Mbit/s | `u7p` | UAP-Pro | match (was `u6iw`: forget and adopt again after the upgrade) |
| `generic-singleband-ap`, `tl-wr1043ndv2` | WiFi 4 2.4 GHz only | `uapg1-lr` | UAP-LR | match |

## UniFi AP families

From the controller's own model list (`dl/uidb/uidb.json`, Network 10.6.109): 67 AP models.

| Family | Models | Examples |
|---|---|---|
| WiFi 4 | 9 | UAP-Pro (U7P), UAP-AC-IW gen1 (U2IW) |
| WiFi 5 | 19 | UAP-AC-Pro (U7PG2), UAP-AC-HD (U7HD), UAP-IW-HD (UHDIW), nanoHD (U7NHD) |
| WiFi 6 | 17 | U6 Lite (UAL6), U6 Pro (UAP6MP), U6 In-Wall (U6IW), U6 LR (UALR6) |
| WiFi 6E (6 GHz) | 3 | U6 Enterprise (U6ENT), U6 Enterprise In-Wall (U6ENTIW) |
| WiFi 7 | 19 | U7 Pro (U7PRO), U7 Pro Max (U7PROMAX), E7 (UAPA697) |

The first-generation UAP and UAP-LR (BZ2, BZ2LR) are not in that list. The controller still
knows them from its firmware catalog files.

## Status and proof words

**Status**

- `works`: the OpenWrt device really does it, set from the controller like on a real AP.
- `partly`: the controller sees what it expects, but openUF gets there another way, or the
  result is close and not equal. The difference is written in the row.
- `missing`: possible on OpenWrt, not done in openUF yet.
- `not possible`: the hardware or the platform has no way to do it. The row says what the
  controller shows instead.

**Proof**

- `hardware`: seen on real routers, listed in README "Tested on real hardware".
- `lab`: seen in the VM lab only (simulated radios, no switch chip, no PoE).
- `unit`: unit tests only.
- `inherited`: reported by the original project, not re-run on this code.
- `none`: not verified by anyone. Do not promise it.

## Features every family has

The "UniFi APs" column is what a real AP does (for the U6 In-Wall: Ubiquiti's public pages,
https://techspecs.ui.com/unifi/wifi/u6-iw and https://dl.ui.com/ds/u6-iw_ds).

| # | Feature | UniFi APs | openUF | Status | Proof | Benchmark |
|---|---|---|---|---|---|---|
| 1 | Adoption, inform, shown as the identity's model | all | yes | works | hardware (U6IW) | `single.boot` |
| 2 | Radio table | the model's radios | the board's real radios, shown inside the identity's radio slots; a choice the board cannot do (width, channel, power) is refused or clamped, never guessed | partly | hardware | H1 |
| 3 | WiFi 6 (802.11ax) | WiFi 6, 6E, 7 families | yes on an ax board | works | hardware | H1 |
| 3c | WiFi 6 on an ac or n board | n/a | the radio runs WiFi 5 or 4; the controller still shows the identity | not possible | none | H1 |
| 4 | OFDMA, MU-MIMO, BSS colouring, TWT | on, set by the stock firmware; the controller has no switch for them | whatever the OpenWrt driver turns on by default; openUF sets none of them | works (driver) | none | H1 records the values |
| 5 | Band steering | 56 of 67 models (dual-band ones) | yes | works | hardware | README row |
| 6 | Minimum RSSI | all | yes | works | hardware | README row |
| 7 | Load balance | all | yes | works | hardware | README row |
| 8 | Per-client speed limit | all | yes (4.69 / 1.80 Mbps measured for 5 / 2) | works | hardware | `single.rate_limit` |
| 9 | WiFi Blackout Schedule | all | yes | works | hardware | README row |
| 10 | Multicast and broadcast blocker | all | yes | works | hardware | README row |
| 11 | Client isolation | all | yes (`ap_isolate` + bridge rules) | works | lab | `single.client_isolation` |
| 12 | Guest portal, guest restrictions | all | yes | works | hardware (portal) | `single.guest_firewall` |
| 13 | VLAN per WiFi network | all | yes | works | hardware (private keys on VLANs), inherited (`vlan-ssid`) | `single.vlan_tag`, `single.vlan_isolation` |
| 18 | Wireless uplink (mesh) | all | yes, one hop proven; several hops in the lab only | works | hardware (one hop), lab (multi-hop) | `multi.mesh_failover`, `multi.mesh_restore` |
| 19 | 802.11r/k/v between two openUF APs | all | yes | works | hardware (iPhone FT-SAE, one lost ping) | `multi.roam`, `multi.kv_config` |
| 19b | Fast roaming to and from a genuine UniFi AP | all | through the key translator plugin | partly | inherited (`ft-unifi`) | H4 |
| 20 | Uplink Connectivity Monitor | all | yes | works | hardware | README row |
| 21 | WPA2, WPA3, Enhanced Open, private pre-shared keys | all | yes | works | hardware | README rows |
| 21b | RADIUS (802.1X), dynamic authorization, Hotspot 2.0 | all | yes | works | lab | `table` rows |
| 22 | Client statistics, WiFi Experience | measured by the radio firmware | computed by openUF from signal and rates; close, not equal | partly | hardware | - |
| 23 | Firmware upgrade from the controller | flashes Ubiquiti firmware | accepted and answered, nothing is flashed; openUF never writes firmware (the `guards` test proves it) | partly | lab | `guards` |
| 24 | Locate, LED on/off | LED ring | the board's LED where its device map names one | works where a LED exists, else not possible | hardware | README row |
| 25 | DFS channels | all with 5 GHz | per board and country; left out on the JioRouter AX6000 under India | not possible on that board | hardware | - |
| 27 | Client count (250+ on the U6 In-Wall) | stated by Ubiquiti | not measured | - | none | - |
| 28 | Loop protection | STP on in-wall models' switch | no STP or RSTP in openUF. BPDUs are dropped on WiFi and the mesh has a loop guard; the wired side relies on the upstream switch | partly | hardware ("no loop in any run") | `multi.loop_guard` |
| 29 | DHCP and DNS for clients | none (an AP) | none (an AP): they come from the router upstream | same | - | `single.client_dhcp`, `single.client_dns` |

## Features only some families have

Model counts are from the controller's model list (67 AP models).

| # | Feature | Which UniFi APs | openUF | Status | Proof | Benchmark |
|---|---|---|---|---|---|---|
| 14 | VLAN per wired port (port profile, native network) | models with switch ports: 9 (in-wall: U6IW, UHDIW, U6ENTIW, ...) | yes on a board with a DSA switch, with an in-wall identity | works | started on hardware, client test not finished | H2 |
| 14c | VLAN per wired port on a one-port board | n/a | nothing to set; the controller shows the ports the board has | not possible | none | - |
| 15 | Port list | 1 port on most; 2 to 5 on in-wall, outdoor and some WiFi 5 models | the board's ports, numbered by its device map; a board with another count shows that count | partly | lab (`fakeboard`), hardware | `fakeboard` stage |
| 16 | PoE output on a port, PoE on/off from the controller | in-wall models (one PoE-out port) | no PoE hardware. openUF reports `port_poe = false`, `poe_caps = 0`; the controller shows no PoE control and a PoE setting changes nothing | not possible | lab | H3 |
| 17 | Port speed and duplex, storm control, port mirroring, egress limit, 802.1X, per-port STP, port security | on a UniFi switch; partly on in-wall models | not supported: the controller mostly does not send them to an AP, and openUF applies none | not possible | lab (table rows `not_sent`, `ignored`) | `table --only 'port_overrides\|PortConf'` |
| 26 | Bluetooth setup from the phone app | 8 WiFi 6 models (U6 Lite, U6 Pro, U6 In-Wall, ...) | no Bluetooth; adopt over the LAN or by inform URL | not possible | - | - |
| 30 | 6 GHz radio (WiFi 6E, WiFi 7) | 17 models | a 6 GHz radio is reported in the 5 GHz slot; no identity has a 6 GHz slot | missing | none | roadmap Track P3, Phase 8 |
| 31 | WiFi 7 (802.11be, MLO) | 19 models | not set; no WiFi 7 identity | missing | none | roadmap Track P3, Phase 8 |
| 32 | Uplink faster than 1 Gbit/s (2.5 G, 10 G) | 25 models (U6 Enterprise, all WiFi 7) | every openUF identity is a 1 Gbit/s model | missing | none | roadmap Track P3 |
| 33 | Second uplink port (redundant Ethernet) | 7 E7 models | not done | missing | none | - |
| 34 | Outdoor mode | 26 models | not checked | not verified | none | `table --only outdoor` |
| 35 | Single-band 5 GHz or 6 GHz only (no 2.4 GHz) | 6 models | not checked: every identity has a 2.4 GHz slot | not verified | none | - |
| 36 | Spectrum scan (airView), airtime view | UAP-AC-SHD | not done | missing | none | - |

## Benchmarks named above

- Names like `single.boot` and `multi.roam` are checks of the automated suite
  (`python3 labtest/run.py single`, `python3 labtest/run.py multi`; see `labtest/README.md`).
- `README row` = the line of that feature in README "Tested on real hardware".
- H1 to H4 are run on real hardware, on the router over SSH:

| Id | Command | Passes when |
|---|---|---|
| H1 | `grep -h -E '^(interface\|hw_mode\|channel\|ieee80211ax\|ieee80211ac\|he_bss_color\|he_su_beamformer\|he_mu_beamformer\|he_twt_required)=' /var/run/hostapd-phy*.conf` | each radio of an ax board has `ieee80211ax=1`; the other lines are copied into the field report as they are |
| H2 | controller: give port 3 a native network on VLAN N. Router: `ip -o link show \| grep -E 'master br-' ` and a wired client on port 3 asks for an address | the port's line names a bridge that is not `br-lan`, and the client's address is in VLAN N's range |
| H3 | controller API: `stat/device`, the device's `port_table` | no port has `port_poe` true; no `poe_mode` control is offered |
| H4 | a phone that uses FT walks from an openUF AP to a genuine UniFi AP and back while pinging the gateway | at most one lost ping each way; the openUF log has no `FT: Failed` line |

A feature that is not in the table: run its setting through the `table` stage. `works` = works,
`ignored` or `not_sent` = not supported (say so, it is not a fault), `broken` = a fault to fix.
