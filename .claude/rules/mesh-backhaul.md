---
paths:
  - "openuf/backhaul.lua"
  - "openuf/meshvlan.lua"
  - "openuf/inform.lua"
  - "openuf/wlansched.lua"
---

# The mesh (wireless uplink)

Landmines moved from CLAUDE.md; they load when a matching file is touched.

- **No mesh uplink entry in the push = no standby station.** The entry (`usage=uplink`) is
  the device's "Allow meshing to another access point" switch on the wire: a wired AP with
  it on gets the entry (lab, 2026-11-13), one with it off gets `mesh.status/essid/psk` and
  no entry. `backhaul.plan` builds no station then, so "off" means off. Only an AP on its
  mesh uplink right now (`st.backhaul_mode == "wireless"`) keeps the station, rebuilt from
  `st.backhaul_ul`. From 2026-10-29 to 2026-11-14 the station was built anyway (a cabled
  6401 child had been stranded); that made an AP with the switch off join the mesh. Not
  re-checked on the 6401s: whether that child's switch was on (PROTOCOL-VALIDATION).
- **On swconfig, mesh is two problems DSA does not have** (since 2026-10-18; first run on a
  Deco M4R v1 on 2026-10-19: untagged, online over the air with the cable pulled). (1)
  `br-lan`'s wired port is the CPU trunk's sub-device, whose carrier never
  drops: the uplink policy must read the socket's link from the switch
  (`st.backhaul_wired_phys`, `backhaul.tick`), and on a switch between wire and air the
  bridges are flushed by hand. (2) The VLAN bridges ride `eth0.<vid>`, so a tagged SSID
  needs `br-lan.<vid>` as a second uplink over the hop -- and that port next to `eth0.1` is
  a loop (`br-lan` -> `eth0.1` double-tags, the switch strips the outer tag onto the
  uplink). `meshvlan.lua` therefore keeps it runtime-only and strictly behind nft `bridge
  openuf_meshvlan` (802.1Q in or out of `br-lan` through wireless ports only): guard in
  before the port, port out before the guard, one atomic `nft -f` (not `util.nft_apply`,
  whose fallback deletes the table first). Never move that port into UCI: netifd would
  bring it up at boot, before any guard exists.
- **On DSA, a host the mesh link carried stays stuck on the switch's CPU port** (found on
  two JIDU6401s, 2026-10-28). A MAC the bridge learns behind a WDS port is also written
  into the switch chip against the CPU; when the link ends and the host turns up behind a
  socket, the bridge's entry moves but the chip's does not, and frames for the host from
  any other socket die at the CPU (taken as already switched). A link flap and a bridge
  flush both leave it; a reboot cleared it. `backhaul.heal_wds_moves` remembers the hosts
  behind WDS ports each heartbeat and rewrites a moved one's entry (static on the socket,
  then deleted). A host that crossed the link between two heartbeats (the controller, at
  failback) is caught by the switch's own dump instead: for a few heartbeats after a WDS
  port goes, a switch-port entry with no `self` twin is rewritten too. Symptom if it
  regresses: after failback, a wired host reaches the APs but nothing beyond the uplink.
- **A mesh child's AP on the station's radio goes silent after a Wi-Fi reload** (JIDU6401,
  mt76, 2026-10-29). At boot it starts when the station joins; a reload (any config push)
  while the station stays joined leaves it ENABLED in hostapd, netdev UP, carrier 0,
  nothing sent, and `handle_probe_req: send failed` in the log: the child's 5 GHz SSID
  was off the air until the next reboot. `backhaul.revive_silent_aps` (every heartbeat
  in wireless mode, station joined, `SILENT_TICKS` = 2 in a row) restarts such a BSS with
  `raw STOP_AP` + `update_beacon`, wlansched's recipe; `disable`/`enable` does not work.
  A netdev that is DOWN (schedule, uplink monitor, guest selfrun) is not silent and is
  left alone.
- **The mesh uplink policy must not run at the inform's pace.** It once counted heartbeats
  (two without carrier), but a heartbeat whose inform cannot reach the controller waits a
  10 s connect timeout and then a doubling backoff, and a pulled cable is exactly when that
  happens: the station came up 39 s to 98 s after the pull on a JIDU6401 (2026-10-28), and
  the controller heard of it up to 60 s later still. So the loss is timed in seconds
  (`backhaul.DOWN_SECS`; a return must hold `backhaul.UP_SECS` before failback, since each
  failback is a commit + `wifi reload`), `inform._idle` reads a DSA socket's link every
  `CARRIER_POLL_S` and wakes the loop when it changes, and `inform._cycle` caps the wait
  (`backhaul.wait_cap`) while a switch is due or has just been made, starting the backoff
  over. swconfig boards still read the switch port once per heartbeat.
- **The cable is held before the station comes up beside it** (`backhaul.cable_leads`, since
  1.0.10 alpha 4). A silent gateway can be a dead router on a live LAN, and then cable and mesh
  are one network: a loop. Order: nft `bridge openuf_cable` in, then the station; on the way
  back the station's bridge port shut, then the table out. The gateway's MAC in the bridge FDB
  cannot tell which path works: the probe is `ping -I <socket>` (ARP out of that socket alone)
  and the table's own reply counter. Lab trap: a Linux host with several bridges answers ARP
  for its address on all of them; set `arp_ignore=1` on a "dead" bridge.
- **The child picks its own parent only when the controller names none** (`st.backhaul_auto`,
  `backhaul.faster_parent`). Speed is estimated from the signal; each AP on the mesh beacons
  its own in a separate version 03 element: the version 02 one is read at its exact length by
  older openUFs, so never append to it. Scans in the tick refresh the dump that follows; the
  parent chosen is a BSSID pin, so a vanished one must be dropped by time, not by heartbeats
  (a failed inform's backoff stretched three of them past two minutes, `wait_cap` now caps
  it). A joined parent that is itself cut off: `M.UNROOTED_SECS`. OpenWrt's Lua raises on
  `%d` with a fraction, the PC's truncates: use `%.0f`.
