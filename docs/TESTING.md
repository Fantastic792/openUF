# How well openUF is tested

Our own results first, then what earlier projects reported.

[Back to the README](../README.md)

Only what this project has tested itself is marked tested. Lab VMs have simulated radios, no
switch chip and no PoE, so a lab pass is not a hardware pass.

**Unit tests:** 1,730 pure-Lua tests run on every push (see the badge), with the packaging
tests, an end-to-end adoption simulation and the field-report checks.

**VM lab:** OpenWrt 25.12 VMs on a simulated WiFi medium and a UniFi Network 10.6.106
controller in Docker. An automated suite (`labtest/`) adopts two APs, pushes settings from the
controller and checks the result on the device and over the air: one AP (16 checks), two APs
with roaming and mesh (9 checks since 1.0.10), and a table that changes each controller setting and puts
it back.

**Real hardware:** two **JioRouter AX6000 JIDU6401** units on OpenWrt 25.12.6, managed by a
self-hosted UniFi Network 10.6.106 with no UniFi gateway, 2026-10-27 to 2026-10-29. One unit
wired, the other on a cable or the mesh. Clients: an iPhone, a Samsung Galaxy S22 and a wired
PC. The full record:
[field-reports/2026-10-29-jiorouter-jidu6401-fantastic792.toml](../field-reports/2026-10-29-jiorouter-jidu6401-fantastic792.toml).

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
| Per-port VLANs | ✅ On 1.0.10 alpha 6: a wired client on VLAN 77 got its address by DHCP, 300 of 300 pings to the gateway and the internet |

**1.0.10 on the same two routers**, 2026-12-30 to 2027-01-01, alpha 6 to beta 1, with UniFi Network 10.6.106 and with
10.6.109 on UniFi OS: LAN ports off and on, a port on its own VLAN, WiFi schedules, the mesh with a pulled and with
a dead cable, the nightly radar job, and updates from the feed all passed. A phone was not used in these.

**From a user:** [Danixu](https://github.com/Danixu) runs three Cudy AP3000 Outdoor v1 with a UniFi Dream Machine 7
(UniFi Network 11.1.65) on OpenWrt 25.12.7, and saw a laptop use fast roaming on an openUF AP ([issue 3](https://github.com/Fantastic792/openUF/issues/3)).

**Not run here yet:** fast roaming with a genuine UniFi AP, multi-hop mesh on hardware,
Airtime Fairness measured, OpenWrt 24.10 on a router, any other board, a UniFi gateway, and a run longer
than about a day. The upstream projects' results for some of these are
[below](TESTING.md#inherited-results-not-verified-here).

## Inherited results, not verified here

The upstream projects ([yesrab/openUF](https://github.com/yesrab/openUF) and, before it,
[jonasevcik/openUF](https://github.com/jonasevcik/openUF)) reported the results below on
their own hardware. This fork has changed a lot since ([what this fork changed](FORK-CHANGES.md)), and **has not
re-run these tests on its current code**. They are probably still true, but they are not
verified. If you can run any of them, please send a [field report](../field-reports/README.md):
a pull request with one TOML file, or the **Field report** issue form. A confirmed result
moves up into our own results with your name on it.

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
| **Multicast Suppression** from jonasevcik/openUF: both modes captured on the wire and the nft rules accepted by a real nft. This fork has since run all three modes over simulated WiFi in its VM lab (see [PROTOCOL-VALIDATION](../PROTOCOL-VALIDATION.md#multicast-suppression-jonasevcik-f46cf36-2026-10-27)); not yet on a real radio | `blocker` |
| **TDLS and the Country IE** from jonasevcik/openUF: written into UCI and hostapd on two APs by a real push; the **pairwise cipher** probe read on two boards (one 5 GHz radio reports CCMP only) | `radio-settings` |
| **Hotspot 2.0 / Passpoint** from jonasevcik/openUF: wire captured and the generated config parsed by a real hostapd; no Passpoint client has associated | `passpoint` |
| **WPA-Enterprise** from jonasevcik/openUF: their lab push replayed end to end; this fork's VM lab has had a client log in with PEAP against FreeRADIUS. Not yet on a real radio | `wpa-enterprise` |
| **DFS radar event** from jonasevcik/openUF: the controller's handler accepted it and refused a copy without its channel; no live radar hit captured | `dfs` |
| **MAC-based VLANs** from jonasevcik/openUF: the push captured on a live controller with a UCG Ultra, and the accept file, VLAN section and live hostapd confirmed on two APs; no real client has been moved to a VLAN by MAC | `mac-vlan` |
| The feature-by-feature status in [REFERENCE.md](../REFERENCE.md) and the evidence in [PROTOCOL-VALIDATION.md](../PROTOCOL-VALIDATION.md), except where the results above cover it | any |
