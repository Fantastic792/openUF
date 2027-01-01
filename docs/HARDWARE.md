# Hardware

Which routers have a profile, and who has run them.

[Back to the README](../README.md)

Any dual-band OpenWrt device with **16 MB of flash or more** and about 5 MB free on
`/overlay` (the AES-GCM crypto the controller insists on needs `libopenssl3`). A **full
`wpad` build** is required and the installer swaps it in.

| Board | Profile | Tested here |
|---|---|---|
| JioRouter AX6000 JIDU6J01 family (JIDU6J01, 6201, 6401, 6601, 6701) | `jiorouter-ax6000-jidu6j01` | ✅ JIDU6401, see [the results](TESTING.md). DFS channels are left out on purpose: the radar check failed when tested, under country India, where no Linux AP can run one (see Known issues) |
| JioRouter AX6000 JIDU6101 | `jiorouter-ax6000-jidu6101` | Not here; [inherited](TESTING.md#inherited-results-not-verified-here) |
| TP-Link Archer C5 v1 | `archer-c5-v1` | Not here; inherited |
| TP-Link TL-WDR3500 v1 | `tl-wdr3500-v1` | Not here; inherited (8 MB flash, needs an image with the crypto built in) |
| TP-Link Deco M4R v1 / v2 | `deco-m4r-v1` | Not here; inherited |
| Xiaomi Mi Router AX3000T | `xiaomi-ax3000t` | Not here; inherited |
| BT Home Hub 5 Type A | `bt-homehub-v5a` | Not here; [inherited](TESTING.md#inherited-results-not-verified-here) (adopted on 25.12.6 by a jonasevcik/openUF contributor) |
| TP-Link Archer A7 v5 / C7 v4 / C7 v5, Deco M5 v1-v3, Deco M4R v4, Dynalink DL-WRX36 | from the OpenWrt sources | Never run on the board |
| JioRouter AX6000 JIDU6J11 family (Qualcomm, JIDU6J11, 6111, 6411, 6611, 6711, 6811, 6911) | `jiorouter-ax6000-jidu6j11` | Not tested here; ported from yesrab/openUF, whose author checked the layout on a JIDU6J11 snapshot. Controller provisioning unverified |
| Linksys WRT3200ACM | `linksys-wrt3200acm` | Not tested here; ported from yesrab/openUF, from the OpenWrt sources, never run on the board |
| OpenWrt One | `openwrt-one` | Not tested here; ported from yesrab/openUF, from the OpenWrt sources, never run on the board. Presents as a U6 Mesh Pro, not adopted by any controller yet |
| Cudy AP3000 Outdoor v1 | `cudy-ap3000outdoor-v1` | Not here; sent by [Danixu](https://github.com/Danixu), who runs three of them. Its LED is confirmed by them; its port entry is changed from that profile and not confirmed yet |
| TP-Link WR1043ND v2 | `tl-wr1043ndv2` | Single band; profile only |

Anything else runs on a generic dual-band or single-band profile, or on one the installer
generates from the running device. Each profile's details are in
[REFERENCE.md § Supported hardware](../REFERENCE.md#supported-hardware). A board you have
tested belongs in a [field report](../field-reports/README.md).
