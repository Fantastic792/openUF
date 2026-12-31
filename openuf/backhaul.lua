--[[
	backhaul.lua -- the mesh backhaul (UniFi "wireless uplink"): plan, policy, report.

	What the controller sends (captured live 2026-10-03, PROTOCOL-VALIDATION.md
	§ Wireless uplink): a `mesh` block with the site's backhaul SSID and PSK and
	the preferred parent (`mesh.serial1`), plus two entries on the 5 GHz radio --
	a DOWNLINK (`mode=master usage=downlink wds=enabled`, the hidden WPA2 AP a
	child joins) and an UPLINK (`mode=managed usage=uplink wds=enabled`, the
	4-address station that joins a parent). Both are classic 4-address WDS, which
	OpenWrt does with `option wds 1` on an AP and on a station; VLAN-tagged
	frames ride the link as payload, exactly as UniFi's own `ath4.10` layout.

	MULTI-HOP. Every mesh AP is a parent too: the push gives a wireless child
	its own downlink, so chains form by themselves. What keeps them loop-free
	-- UniFi runs with STP off, so two APs joined to each other would storm
	until one is unplugged -- is the version 2 sibling element each downlink
	beacons (sysinfo.peer_path_ie_hex): its identity, its ancestors up to the
	wired AP, and its own station's MAC. From it:
	  * a downlink whose ancestors include this device is a DESCENDANT, kept
	    in st.backhaul_seen and handed to the station as bssid_blacklist, so
	    it is never joined. Stale ancestor lists only ever over-include, so a
	    descendant cannot look eligible; a downlink not yet heard can, which
	    is why tick() also breaks a loop it finds itself in at once;
	  * the controller's chosen parent (mesh.serial1, the "uplink" picked in
	    the UI) is pinned with `bssid` when its downlink is known and is not a
	    descendant, and the pin is dropped when it has not been joined for
	    PIN_GIVEUP heartbeats, so an unreachable choice cannot strand a child;
	  * when the controller names no parent, a joined child moves to one that
	    is clearly faster all the way to the wire (faster_parent()); each AP
	    on the mesh beacons its own speed (sysinfo.peer_speed_ie_hex);
	  * a parent names each child by the station MAC in the child's element
	    (child_serialno), which the bridge cannot do once a grandchild sits
	    behind the same WDS link.

	This module owns three things:
	  plan()           turn the parsed entries into the sections ucihelper writes
	  tick()/decide()  the uplink policy the controller's `connectivity` block
	                   describes and leaves to the device: wired first, the
	                   station only while the wired uplink has no carrier --
	                   never both, because that is a bridge loop and UniFi runs
	                   with STP off. On a DSA board a cable with link but no
	                   gateway behind it is no uplink either (cable_leads()).
	                   On a swconfig board the carrier is the
	                   switch port's, not the CPU trunk's (see tick())
	  uplink_report()  the `uplink` object a wireless child must report itself
	                   (a wired one is synthesised by the gateway's LLDP)

	Everything is best-effort and pcall-wrapped by the caller; nothing here may
	cost a heartbeat.
]]--

local M = {}
local util = package.loaded["openuf.util"]
	or assert(loadfile("util.lua") or loadfile("openuf/util.lua"))()

-- Injectable seams (tests replace them).
M._popen = function(cmd)
	local h = io.popen(cmd .. " 2>/dev/null")
	if not h then return "" end
	local s = h:read("*a") or ""
	h:close()
	return s
end
M._read_file = function(path)
	local f = io.open(path, "r")
	if not f then return nil end
	local s = f:read("*a")
	f:close()
	return s
end
M._log = function(msg) io.stderr:write("backhaul: " .. msg .. "\n") end
M._exec = os.execute
M._write_file = function(path, value)
	local f = io.open(path, "w")
	if not f then return false end
	local ok = f:write(value)
	f:close()
	return ok ~= nil
end

-- Seconds without wired carrier before the station is enabled. Rides out a
-- cable being re-seated without taking the user SSIDs on that radio down for
-- nothing; carrier coming back disables the station once it has held UP_SECS.
-- Counted in seconds, not heartbeats: it was two heartbeats once, meant as
-- ~20 s, but a heartbeat whose inform cannot reach the controller waits out
-- a 10 s connect timeout and then a doubling backoff, so on a JIDU6401 the
-- station came up 39 s to 98 s after the cable was pulled (2026-10-28).
M.DOWN_SECS = 10
-- Seconds the wired carrier must stay up before the station is disabled
-- again. Every failback is a wireless commit and a `wifi reload`; without a
-- hold, a cable flapping (a loose plug, a switch port renegotiating) took the
-- radio's SSIDs down and up on every flap.
M.UP_SECS = 10
-- Seconds with no wired socket learnt at all before that counts as no
-- carrier. Longer than DOWN_SECS: right after boot the bridge may not have
-- seen the gateway yet, and enabling the station on a wired AP loops it.
M.NO_SOCKET_SECS = 60
M._no_socket_since = nil
-- While a switch is pending or has just happened, the inform loop waits at
-- most this long between heartbeats (wait_cap()), for SWITCH_FAST_S after
-- the switch: the station needs a few seconds to join, and the inform that
-- tells the controller has to follow at once, not after a 60 s backoff.
M.FAST_RETRY_S = 3
M.SWITCH_FAST_S = 30

-- When the carrier was first seen disagreeing with the mode (gone while
-- wired, back while wireless); nil when nothing is pending.
M._down_since = nil
M._switched_at = nil
-- The wired socket the idle loop watches between heartbeats (carrier_changed):
-- {port = netdev, carrier = last seen}. nil when there is nothing to watch.
M._watch = nil
M._dirty = false
-- swconfig: heartbeats left in which a stale switch address table is flushed
-- after the uplink came back to the wire (see the end of tick()).
M.ARL_HEAL_TICKS = 3
M._arl_heal = 0

local function is_mac(s)
	return type(s) == "string" and s:match("^%x%x:%x%x:%x%x:%x%x:%x%x:%x%x$") ~= nil
end

-- Multi-hop state (see the header).
M.PIN_GIVEUP = 6               -- heartbeats unjoined before the pin is dropped
M.SEEN_TTL = 7 * 86400         -- a downlink not heard for a week is forgotten
M.SEEN_REFRESH = 86400         -- how stale a persisted `t` may get before it is saved again
M._unjoined = 0
M._time = os.time
-- Heartbeats between re-handing an unchanged downlink element to hostapd
-- (multihop_tick): a mesh child once beaconed stale ancestors for 6+ min,
-- and hostapd cannot be asked what it beacons (`get vendor_elements` FAIL),
-- so the element is re-asserted about once a minute at the 10 s heartbeat.
M.IE_REASSERT_TICKS = 6
M._ie_ticks = 0

local function lower(s) return type(s) == "string" and s:lower() or nil end

-- Learn the mesh downlinks in one scan (sysinfo.scan_table entries; those with
-- peer_mesh carry the version 2 element). below (optional): identity MACs of
-- sibling APs cabled below this one (M.wired_below), descendants whatever
-- their element says. Changes st.backhaul_seen and marks the state dirty when
-- something worth saving changed. Returns the entries learnt, by BSSID.
function M.learn(st, nets, below)
	local me = st and lower(st.mac)
	if not (me and is_mac(me)) then return {} end
	local seen = type(st.backhaul_seen) == "table" and st.backhaul_seen or {}
	local now = M._time()
	local got = {}
	for _, n in ipairs(nets or {}) do
		local m = type(n) == "table" and n.peer_mesh
		local bssid, id = lower(n.bssid), lower(n.peer_mac)
		if type(m) == "table" and is_mac(bssid) and is_mac(id) then
			local desc = (id == me) or (type(below) == "table" and below[id] == true)
			for _, a in ipairs(m.ancestors or {}) do
				if lower(a) == me then desc = true end
			end
			local rec = {path = m.path, id = id, sta = is_mac(m.sta) and m.sta:lower() or nil, desc = desc,
				rooted = m.rooted == true, ancestors = m.ancestors or {}}
			got[bssid] = rec
			local old = seen[bssid]
			if type(old) ~= "table" or old.id ~= rec.id or old.sta ~= rec.sta
					or (old.desc == true) ~= desc
					or now - (tonumber(old.t) or 0) > M.SEEN_REFRESH then
				seen[bssid] = {id = rec.id, sta = rec.sta, desc = desc or nil, t = now}
				M._dirty = true
			end
		end
	end
	for bssid, old in pairs(seen) do
		if type(old) ~= "table" or now - (tonumber(old.t) or 0) > M.SEEN_TTL then
			seen[bssid] = nil
			M._dirty = true
		end
	end
	st.backhaul_seen = next(seen) and seen or nil
	return got
end

-- What the uplink station may join: {bssid = pin or nil, blacklist = {...}},
-- from what has been learnt and the controller's chosen parent. below
-- (optional, M.wired_below): siblings cabled below this AP, blacklisted from
-- what is already known of them -- at the switch to the air too, before any
-- scan has marked them.
function M.station_lists(st, drop_pin, below)
	local seen = (st and type(st.backhaul_seen) == "table") and st.backhaul_seen or {}
	local bl, pin = {}, nil
	local want = st and lower(st.backhaul_parent)
	for bssid, rec in pairs(seen) do
		if type(rec) == "table" then
			if rec.desc or (type(below) == "table" and below[rec.id] == true) then
				bl[#bl + 1] = bssid
			elseif not drop_pin and is_mac(want) and rec.id == want then
				-- One parent can have a downlink per radio: the first by BSSID.
				if not pin or bssid < pin then pin = bssid end
			elseif not drop_pin and not is_mac(want) and bssid == st.backhaul_auto then
				pin = bssid
			end
		end
	end
	table.sort(bl)
	return {bssid = pin, blacklist = bl}
end

local function lists_key(l)
	return tostring(l and l.bssid or "") .. "|" .. table.concat((l and l.blacklist) or {}, " ")
end

-- Hand the lists to the station sections when they differ from what was
-- last written, remembering them in st (so a push's rewrite keeps them).
-- Returns true when they were written.
local function write_lists(st, ufuci, lists, enable)
	local same = lists_key(lists) == (tostring(st.backhaul_pin or "") .. "|" .. tostring(st.backhaul_blacklist or ""))
	if same and enable == nil then return false end
	local fn = enable ~= nil and ufuci.backhaul_set_uplink_enabled or ufuci.backhaul_set_uplink_lists
	if not fn then return false end
	local ok, err
	if enable ~= nil then
		ok, err = pcall(fn, enable, lists)
	else
		ok, err = pcall(fn, lists)
	end
	if not ok then
		M._log("could not write the station's parent lists: " .. tostring(err))
		return false
	end
	st.backhaul_pin = lists.bssid
	st.backhaul_blacklist = #lists.blacklist > 0 and table.concat(lists.blacklist, " ") or nil
	M._dirty = true
	return true
end

-- The version 2 element this device's downlink beacons: rooted and with no
-- ancestors on the wire; on the air, the joined parent's chain with the
-- parent in front, rooted as the parent says it is; unrooted while the
-- station has not joined. sysinfo builds the bytes.
function M.own_ie(st, sysinfo, mode, joined, parent_rec, sta_mac, parent_id)
	if not (sysinfo and sysinfo.peer_path_ie_hex and st) then return nil end
	if mode ~= "wireless" then
		return sysinfo.peer_path_ie_hex(st.mac, true, nil, {})
	end
	if not joined then return sysinfo.peer_path_ie_hex(st.mac, false, sta_mac, {}) end
	if not parent_rec then
		-- Joined something that beacons no version 2 element (an older openUF,
		-- a real UniFi AP): rooted by its word that it is a parent, ancestors
		-- unknown beyond it.
		return sysinfo.peer_path_ie_hex(st.mac, true, sta_mac, is_mac(parent_id) and {parent_id} or {})
	end
	local anc = {parent_rec.id}
	for _, a in ipairs(parent_rec.ancestors or {}) do anc[#anc + 1] = a end
	return sysinfo.peer_path_ie_hex(st.mac, parent_rec.rooted, sta_mac, anc)
end

function M.split_macs(s)
	local out = {}
	for m in tostring(s or ""):gmatch("%S+") do
		if is_mac(m) then out[#out + 1] = m:lower() end
	end
	return out
end

-- plan(mesh, entries, cfg, st) -> opts.backhaul for ucihelper.apply_config, or nil.
--   mesh:    _parse_mesh_system_cfg's table (status, essid, psk, serial1 ...)
--   entries: _parse_wifi_system_cfg's third return (role, radio, ssid, psk ...)
-- The uplink station is written ENABLED only while the device is already on
-- its wireless uplink (st.backhaul_mode == "wireless"); otherwise disabled,
-- and tick() flips it when the wire goes away.
-- The 5 GHz radio's UCI name (the band a backhaul runs on), or nil. Read from
-- the radios' own `band`/`hwmode`, as everything else here does.
function M.mesh_radio()
	local band = {}
	for name, opt, val in (M._popen("uci -q show wireless") or ""):gmatch("wireless%.([%w_]+)%.(%w+)='?([^'\n]*)'?") do
		if opt == "band" and (val == "5g") then band[#band + 1] = name
		elseif opt == "hwmode" and val == "11a" then band[#band + 1] = name end
	end
	table.sort(band)
	return band[1]
end

-- The uplink a push leaves out. The station entry is the device's "Allow
-- meshing to another access point" switch on the wire: a wired AP with the
-- switch on gets it (lab, 2026-11-13), one with it off gets the site's mesh
-- block (status, essid, psk) and no entry, and nothing else in the push tells
-- the two apart. So no entry means no standby station: building one anyway
-- (2026-10-29 to 2026-11-14) made an AP with the switch off join the mesh
-- when its cable went. The one exception is an AP on its mesh uplink right
-- now -- removing the station would cut the only link it has -- which keeps
-- it, on the radio and under the names the last pushed uplink used
-- (st.backhaul_ul), until it is wired again and a push arrives.
-- shortcut: between the cable coming back and that push the kept station is
-- only disabled, so a second cable loss in that gap joins the mesh again;
-- remove it in tick() if that ever matters.
local function implied_uplink(dl_radio, st)
	local last = st and type(st.backhaul_ul) == "table" and st.backhaul_ul or {}
	local radio = last.radio or dl_radio or M.mesh_radio()
	if type(radio) ~= "string" or radio == "" then return nil end
	return {role = "uplink", radio = radio, ssid = last.vport, devname = last.devname}
end

function M.plan(mesh, entries, cfg, st)
	if type(mesh) ~= "table" or not mesh.status then return nil end
	if type(mesh.essid) ~= "string" or mesh.essid == "" then return nil end
	if type(mesh.psk) ~= "string" or #mesh.psk < 8 or #mesh.psk > 64 then return nil end
	local plan = {}
	local list, ul_entry, dl_radio = {}, nil, nil
	for _, e in ipairs(entries or {}) do
		list[#list + 1] = e
		if type(e) == "table" and e.radio then
			if e.role == "uplink" then ul_entry = e
			elseif e.role == "downlink" then dl_radio = e.radio end
		end
	end
	if ul_entry then
		-- Remembered for the pushes that leave it out (implied_uplink).
		if st then st.backhaul_ul = {radio = ul_entry.radio, vport = ul_entry.ssid, devname = ul_entry.devname} end
		M._no_uplink_logged = nil
	elseif st and st.backhaul_mode == "wireless" then
		local implied = implied_uplink(dl_radio, st)
		if implied then
			list[#list + 1] = implied
			M._log(("no mesh uplink in the push while on the mesh -- the station on %s is kept, "
				.. "it is this AP's only link"):format(implied.radio))
		end
	elseif not M._no_uplink_logged then
		-- Once per run, not once per push: a wired AP with the switch off
		-- is always in this state.
		M._no_uplink_logged = true
		M._log("no mesh uplink in the push (\"Allow meshing to another access point\" is off "
			.. "for this AP) -- no standby station, this AP will not fail over to the mesh")
	end
	entries = list
	for _, e in ipairs(entries) do
		if type(e) == "table" and e.radio then
			if e.role == "downlink" then
				plan.downlink = {
					radio   = e.radio,
					ssid    = (e.ssid and e.ssid ~= "") and e.ssid or mesh.essid,
					key     = (type(e.psk) == "string" and #e.psk >= 8) and e.psk or mesh.psk,
					devname = e.devname,  -- the controller's own name for it (vwire3), reported back as `name`
					-- The push's hide_ssid; only an explicit false beacons the
					-- SSID (a push without it keeps the hidden default).
					hidden  = e.hidden ~= false,
					path_ie = st and type(st.backhaul_ie) == "string" and st.backhaul_ie or nil,
				}
			elseif e.role == "uplink" then
				plan.uplink = {
					radio   = e.radio,
					ssid    = mesh.essid,
					key     = mesh.psk,
					vport   = e.ssid,  -- the station's own vport-<mac> name, reported as its essid
					devname = e.devname,  -- the controller's name for it (ath4), also connectivity.uplink_wds
					-- The parent pin and the descendants' blacklist tick() last
					-- wrote: a push rewrites the section and must keep them.
					bssid   = is_mac(st and st.backhaul_pin) and st.backhaul_pin or nil,
					blacklist = st and type(st.backhaul_blacklist) == "string"
						and M.split_macs(st.backhaul_blacklist) or nil,
					enabled = (st ~= nil and st.backhaul_mode == "wireless") or false,
				}
			end
		end
	end
	if not plan.downlink and not plan.uplink then return nil end
	return plan
end

-- Pure policy step. carrier: true/false, or nil when it cannot be read;
-- since: when the carrier was first seen disagreeing with the mode (gone
-- while wired, back while wireless), nil while it agrees. A loss switches
-- after DOWN_SECS, a return after UP_SECS; a flap in between starts over.
-- Returns the new mode and the updated since.
function M.decide(carrier, mode, since, now)
	mode = (mode == "wireless") and "wireless" or "wired"
	if carrier == nil then return mode, nil end  -- unknown: hold, count afresh
	if carrier == (mode == "wired") then return mode, nil end  -- agrees
	since = tonumber(since) or now
	local hold = (mode == "wired") and M.DOWN_SECS or M.UP_SECS
	if now - since >= hold then
		return (mode == "wired") and "wireless" or "wired", nil
	end
	return mode, since
end

-- For the inform loop. The longest it should wait before the next heartbeat,
-- or nil for no limit: until the pending switch is due (the wired carrier
-- gone and the station not yet up, or back and the station not yet down),
-- and FAST_RETRY_S for SWITCH_FAST_S after a switch.
function M.wait_cap(st)
	local now = M._time()
	local mode = st and st.backhaul_mode
	if M._down_since then
		local hold = (mode == "wireless") and M.UP_SECS or M.DOWN_SECS
		return math.max(1, hold - (now - M._down_since))
	end
	if M._switched_at and now - M._switched_at < M.SWITCH_FAST_S then
		return M.FAST_RETRY_S
	end
	-- The gateway silent behind the cable, or the cable held; on the mesh, no
	-- parent, or one that is cut off itself.
	if M._gw_since or M._held then return M.GW_POLL_S end
	if mode == "wireless" and (M._lost_since or M._unrooted) then return M.GW_POLL_S end
	return nil
end

-- Seconds until a pulled cable makes the station come up, or nil when none is
-- pulled: a post the controller cannot get must not wait past that.
function M.switch_due_in()
	if not (M._down_since and M._watch and M._watch.carrier == false) then return nil end
	return math.max(1, M.DOWN_SECS - (M._time() - M._down_since))
end

function M.watching()
	return M._watch ~= nil
end

-- True when the watched socket's link is no longer what the last heartbeat
-- saw: time for a heartbeat now. A read that fails says nothing.
function M.carrier_changed()
	local w = M._watch
	if not w then return false end
	local c = M._carrier_of(w.port)
	return c ~= nil and c ~= w.carrier
end

-- Link state of a wired socket. operstate first: a pulled cable reads
-- "lowerlayerdown" (carrier 0), an administratively downed port reads "down"
-- and has NO readable carrier file, and both mean "no wired uplink". Falls
-- back to the carrier file for drivers that leave operstate at "unknown".
local function carrier_of(ifname)
	if type(ifname) ~= "string" or not ifname:match("^[%w%-%._]+$") then return nil end
	local op = M._read_file("/sys/class/net/" .. ifname .. "/operstate")
	op = op and op:match("%S+") or nil
	if op == "up" then return true end
	if op == "down" or op == "lowerlayerdown" or op == "notpresent" or op == "dormant" then
		return false
	end
	local v = M._read_file("/sys/class/net/" .. ifname .. "/carrier")
	if not v then return nil end
	v = v:match("%d")
	if v == "1" then return true elseif v == "0" then return false end
	return nil
end
M._carrier_of = carrier_of

local function looks_wireless(ifname)
	return type(ifname) == "string"
		and (ifname:match("^phy%d+%-") or ifname:match("^wlan") or ifname:match("^ath")) ~= nil
end

local function valid_ifname(s)
	return type(s) == "string" and #s <= 15 and s:match("^[%w%-%._]+$") ~= nil
end

-- The LAN (management) bridge, whatever the modelmap names as lan_cpueth:
-- the bridge itself (br-lan on the DSA maps), a socket in it (the AX3000T
-- map), or -- on swconfig -- the CPU trunk, whose VLAN sub-device
-- (<trunk>.<lan_vlanid>, eth0.1) is what sits in the bridge. sysinfo.lan_bridge
-- answers the first two; the trunk has no master of its own, so the third is
-- one hop further. nil when none of them is a bridge port.
function M.lan_bridge(cfg, sysinfo)
	if not sysinfo then return nil end
	local net = cfg and cfg.net
	local cpueth = net and net.lan_cpueth
	if sysinfo.lan_bridge then
		local ok, br = pcall(sysinfo.lan_bridge, cpueth)
		if ok and br then return br end
	end
	if type(cpueth) == "string" and sysinfo.bridge_of then
		local ok, br = pcall(sysinfo.bridge_of, cpueth .. "." .. tostring((net and net.lan_vlanid) or 1))
		if ok and br then return br end
	end
	return nil
end

-- swconfig: the switch's physical port numbers that are sockets on the case
-- (dev.conf.net.ports[].swport resolved through dev.conf.vlan.ports), and the
-- set of CPU ports, which never are.
local function switch_sockets(cfg)
	local sockets, cpu = {}, {}
	local vlan = cfg and cfg.vlan
	if not (vlan and vlan.ports) then return sockets, cpu end
	if tonumber(vlan.cpu_lan) then cpu[tonumber(vlan.cpu_lan)] = true end
	if tonumber(vlan.cpu_wan) then cpu[tonumber(vlan.cpu_wan)] = true end
	for _, p in ipairs((cfg.net and cfg.net.ports) or {}) do
		local phys = p.swport and tonumber(vlan.ports[p.swport] or p.swport)
		if phys and not cpu[phys] then sockets[phys] = true end
	end
	return sockets, cpu
end

-- swconfig: the sockets that are netdevs of their own, outside the switch
-- (the TL-WDR3500's WAN PHY, eth1). On such a board those are the only LAN
-- bridge ports whose carrier is a socket's; every other wired port there is a
-- sub-device of the CPU trunk.
local function netdev_sockets(cfg)
	local out = {}
	for _, p in ipairs((cfg and cfg.net and cfg.net.ports) or {}) do
		if type(p.ifname) == "string" and not p.swport then out[p.ifname] = true end
	end
	return out
end

local function is_wireless_port(ifname)
	return looks_wireless(ifname)
		or M._read_file("/sys/class/net/" .. ifname .. "/phy80211/name") ~= nil
end

-- Make the bridges forget every address they learnt on a WIRED port: the LAN
-- bridge and openUF's VLAN bridges (br-openuf<vid>). For a swconfig board
-- switching between its two uplinks. DSA does not need it -- the uplink
-- socket loses carrier, and the kernel flushes a port that goes down -- but a
-- swconfig board's wired bridge port is the CPU trunk's sub-device, whose
-- carrier is the SoC<->switch link and never drops. Without the flush, every
-- host beyond the pulled cable, the gateway first, stays learnt behind eth0.1,
-- and the device's own traffic to it goes into the switch and dies there until
-- the entry ages out (300 s) or the gateway happens to broadcast. Wireless
-- ports keep theirs. Returns the number of ports flushed.
function M.forget_wired(cfg, sysinfo)
	local bridges = {}
	local br = M.lan_bridge(cfg, sysinfo)
	if valid_ifname(br) then bridges[#bridges + 1] = br end
	for name in (M._popen("ls /sys/class/net") or ""):gmatch("%S+") do
		if name:match("^br%-openuf%d+$") then bridges[#bridges + 1] = name end
	end
	local n = 0
	for _, b in ipairs(bridges) do
		for port in (M._popen("ls /sys/class/net/" .. b .. "/brif") or ""):gmatch("%S+") do
			if valid_ifname(port) and not is_wireless_port(port)
					and M._write_file("/sys/class/net/" .. port .. "/brport/flush", "1") then
				n = n + 1
			end
		end
	end
	return n
end

-- DSA: a host the bridge learns behind a WDS port -- a mesh child's station
-- on the parent (phy1-ap1.sta1), the station itself on the child -- is also
-- written into the switch chip, against its CPU port, so the switch hands the
-- host's frames to the CPU for the wireless side. When the mesh link ends and
-- the host turns up behind a socket, the bridge's own entry moves to the
-- socket but the switch's stays on the CPU port: a frame for the host that
-- enters another socket goes to the CPU, which takes it as already forwarded
-- by the switch and drops it. Neither a link flap nor a bridge flush clears
-- it; a reboot did (two JIDU6401s, 2026-10-28: after failback the PC behind
-- the child reached both APs but not the gateway, and a capture on the parent
-- showed the gateway's frames for it arriving on wan and never leaving on the
-- PC's socket). Rewriting the bridge entry does -- a static entry on the
-- socket, then deleting it -- and the switch relearns from the next frame.
-- So every heartbeat remembers the hosts behind a WDS port, and once one of
-- them turns up behind a wired port its entry is rewritten, once. A host not
-- seen behind a WDS port for WDS_HEAL_TTL is forgotten.
--
-- A heartbeat only sees what sits behind the WDS port at that moment, and the
-- second run showed hosts that crossed it for an instant -- the controller's
-- MAC, while the child's cable was back and its station not yet down -- stuck
-- the same way. Those are found by the switch itself: a switch port's healthy
-- host has its own `self` line on the port the bridge names, and a stuck one
-- has none. So for WDS_HEAL_WINDOW heartbeats after a WDS port goes away, a
-- wired entry on a switch port (one with `self` lines at all) without its
-- `self` twin is rewritten too, once per window. Returns the number rewritten.
M.WDS_HEAL_TTL = 600
M.WDS_HEAL_WINDOW = 6
M._wds_hosts = {}
M._wds_ports = {}
M._heal_window = 0
M._window_healed = {}

local function is_wds_port(port, sta_if)
	return port == sta_if or port:match("%.sta%d+$") ~= nil
end

-- Hosts cabled below this AP: every MAC its LAN bridge learnt behind a wired
-- port that is not the wired uplink (the socket the gateway is behind). A
-- sibling AP among them hangs off this one's LAN, and its downlink beacons
-- as a wired root -- its own cable has carrier -- with no ancestors at all,
-- so the element cannot tell this AP that joining it closes a loop (main
-- LAN -> A -> B by cable, A's cable pulled: A joined B's downlink and both
-- forwarded 40-55k frames/s for 68 s, JIDU6401, 2026-11-02). {mac = true},
-- or nil when it cannot be told: a swconfig board (every socket is the one
-- CPU trunk to the bridge), no uplink socket learnt yet, no bridge. Only as
-- good as backhaul_wired_port: a cable moved to another socket while the AP
-- is on the air leaves the old socket named until the gateway is seen again,
-- and siblings behind the new one count as below until then (a parent
-- refused, never a loop).
function M.wired_below(cfg, sysinfo, st, sta_if)
	if cfg and cfg.vlan and cfg.vlan.ports then return nil end
	local up = st and st.backhaul_wired_port
	if type(up) ~= "string" or up == "" then return nil end
	if not (sysinfo and sysinfo.bridge_fdb_ports) then return nil end
	local bridge = M.lan_bridge(cfg, sysinfo)
	if not bridge then return nil end
	local ok, fdb = pcall(sysinfo.bridge_fdb_ports, bridge)
	if not (ok and type(fdb) == "table") then return nil end
	local below = {}
	for mac, port in pairs(fdb) do
		if type(port) == "string" and port ~= up
				and not looks_wireless(port) and not is_wds_port(port, sta_if) and is_mac(mac) then
			below[mac:lower()] = true
		end
	end
	return below
end

function M.heal_wds_moves(cfg, sysinfo, sta_if)
	local br = M.lan_bridge(cfg, sysinfo)
	local now = M._time()
	local healed = {}
	local hosts, self_on, switch_port, wds_now = {}, {}, {}, {}
	for line in (M._popen("bridge fdb show") or ""):gmatch("[^\n]+") do
		local mac, port = line:match("^(%x%x:%x%x:%x%x:%x%x:%x%x:%x%x)%s+dev%s+(%S+)")
		local master = line:match("%smaster%s+(%S+)")
		local vlan = line:match("%svlan%s+(%d+)")
		if mac and valid_ifname(port) then
			mac = mac:lower()
			if not master and line:find("%sself") then
				-- The switch's own table: this port is a switch port, and
				-- the switch has this host on it.
				self_on[mac .. " " .. port] = true
				switch_port[port] = true
			-- Unicast hosts the bridge learnt itself: a permanent or static
			-- entry is someone's configuration.
			elseif tonumber(mac:sub(1, 2), 16) % 2 == 0
					and master and (master == br or master:match("^br%-openuf%d+$"))
					and not line:find("permanent") and not line:find("static") then
				local key = master .. " " .. mac .. " " .. (vlan or "")
				if is_wds_port(port, sta_if) then
					M._wds_hosts[key] = now
					wds_now[port] = true
				else
					hosts[#hosts + 1] = {key = key, mac = mac, port = port, vlan = vlan}
				end
			end
		end
	end
	for port in pairs(M._wds_ports) do
		if not wds_now[port] then
			M._heal_window = M.WDS_HEAL_WINDOW
			M._window_healed = {}
		end
	end
	M._wds_ports = wds_now
	for _, h in ipairs(hosts) do
		local moved = M._wds_hosts[h.key] ~= nil
		local stuck = M._heal_window > 0 and switch_port[h.port]
			and not self_on[h.mac .. " " .. h.port] and not M._window_healed[h.key]
		if (moved or stuck) and not is_wireless_port(h.port) then
			M._wds_hosts[h.key] = nil
			M._window_healed[h.key] = true
			local spec = h.mac .. " dev " .. h.port .. (h.vlan and (" vlan " .. h.vlan) or "") .. " master"
			M._exec("bridge fdb replace " .. spec .. " static >/dev/null 2>&1")
			M._exec("bridge fdb del " .. spec .. " >/dev/null 2>&1")
			healed[#healed + 1] = h.mac .. " on " .. h.port
		end
	end
	if M._heal_window > 0 then M._heal_window = M._heal_window - 1 end
	for key, t in pairs(M._wds_hosts) do
		if now - t > M.WDS_HEAL_TTL then M._wds_hosts[key] = nil end
	end
	if #healed > 0 then
		M._log("hosts the mesh link carried are wired now -- rewrote their switch entries: "
			.. table.concat(healed, ", "))
	end
	return #healed
end

-- A mesh child's APs on the station's radio, silent after a Wi-Fi reload
-- (JIDU6401, OpenWrt 25.12, mt76, 2026-10-29). At boot such an AP starts
-- when the station has joined; a reload while the station stays joined
-- (a config push) re-reads its config, hostapd reports it ENABLED, and it
-- never beacons again: netdev UP, carrier 0, nothing sent, and every probe
-- answer fails ("handle_probe_req: send failed"). The 5 GHz SSID of the
-- child was off the air for good after each push. `hostapd_cli disable` +
-- `enable` does not bring it back; STOP_AP + UPDATE_BEACON does, the
-- restart wlansched uses after it raises a BSS (wlansched.lua
-- restart_beacon). Only while the station is joined, and only an AP whose
-- netdev is UP: one taken down on purpose (a schedule, the uplink monitor,
-- guest selfrun) is down, not silent. SILENT_TICKS heartbeats in a row
-- first, so an AP still starting up after a reload is left to finish. A
-- refused update_beacon (hostapd still mid-reload: seen once on the
-- hardware, 19 s after the push) is tried again on the next heartbeat.
M.SILENT_TICKS = 2
M._silent = {}

local function sysfs_num(ifname, attr)
	return tonumber((M._read_file("/sys/class/net/" .. ifname .. "/" .. attr) or ""):match("%S+") or "")
end

function M.revive_silent_aps(sta_if)
	local phy = type(sta_if) == "string" and sta_if:match("^(phy%d+)%-") or nil
	if not phy or carrier_of(sta_if) ~= true then
		M._silent = {}
		return 0
	end
	local seen, revived = {}, 0
	for name in tostring(M._popen("ls /sys/class/net") or ""):gmatch("%S+") do
		if name:match("^" .. phy .. "%-ap%d+$") then
			local flags, carrier = sysfs_num(name, "flags"), sysfs_num(name, "carrier")
			if flags and flags % 2 == 1 and carrier == 0 then
				seen[name] = (M._silent[name] or 0) + 1
				if seen[name] >= M.SILENT_TICKS then
					local cli = "hostapd_cli -i " .. name .. " "
					M._popen(cli .. "raw STOP_AP")
					local ok = tostring(M._popen(cli .. "update_beacon") or ""):match("^OK") ~= nil
					M._log(("%s is up with no carrier while the station is joined -- restarted its beacon%s"):format(
						name, ok and "" or " (update_beacon refused)"))
					seen[name] = ok and 0 or M.SILENT_TICKS - 1
					revived = revived + 1
				end
			end
		end
	end
	M._silent = seen
	return revived
end

-- ─── A cable with link and nothing behind it ────────────────────────────────
--
-- Link alone is not an uplink: a switch that lost its own uplink, or a socket
-- in an empty VLAN, kept the AP off the network for as long as that lasted
-- (lab, 2026-12-28). So the gateway is asked. DSA only: a swconfig board's
-- sockets are one netdev, and holding it would cut every one of them.
--
-- The loop hazard: a silent gateway can also be one that is down while the
-- LAN and the parent AP on it still run, and then cable and mesh lead to the
-- same network with STP off. So before the station comes up the cable is
-- HELD: nft table `bridge openuf_cable` drops everything between the bridges
-- and that socket, both ways, its VLAN sub-devices too. What crosses only the
-- switch chip is not touched. The price: hosts behind such a cable are not
-- served over the mesh.
--
-- While held, `ping -I <socket>` makes the kernel ARP for the gateway out of
-- the cable alone (the frame does not pass the bridge), and the table counts
-- the replies before dropping them. A counted reply opens the cable; the
-- forwarding database cannot answer this, it keeps the gateway on whichever
-- port spoke last.
--
-- Found, with the loop case, by rbferreira (antoniocosta/unifi-openwrt PR #23);
-- written fresh.
M.CABLE_TABLE  = "bridge openuf_cable"
M.NO_GW_SECS   = 60    -- gateway silent this long: the cable is dead
M.SIBLING_SECS = 600   -- ... but a sibling AP is heard on it: more likely a router rebooting
M.MESH_GIVEUP  = 120   -- the mesh brought no gateway either: give the cable back
M.RETRY_SECS   = 600   -- then wait this long, doubling up to RETRY_MAX
M.RETRY_MAX    = 3600
M.GW_POLL_S    = 15    -- the longest wait between looks while the gateway is silent
M.informed   = nil     -- did the last inform get an answer (hostwatch._backhaul_tick); nil: not known
M._held      = nil     -- the cable is held; nil after a start: an earlier run may have left the table
M._gw_since  = nil     -- the gateway silent since
M._retry_at, M._retry_wait = 0, nil

local function hold_cable(port, gw)
	local base = port:match("^[^%.]+")
	local pre, post = "add rule " .. M.CABLE_TABLE .. " pre ", "add rule " .. M.CABLE_TABLE .. " post "
	local ok = util.nft_run(table.concat({
		"add table " .. M.CABLE_TABLE, "delete table " .. M.CABLE_TABLE, "add table " .. M.CABLE_TABLE,
		"add chain " .. M.CABLE_TABLE .. " pre { type filter hook prerouting priority -350; }",
		"add chain " .. M.CABLE_TABLE .. " post { type filter hook postrouting priority -350; }",
		pre .. ('iifname "%s" arp operation reply arp saddr ip %s counter drop'):format(port, gw),
		pre .. ('iifname "%s" drop'):format(base), pre .. ('iifname "%s.*" drop'):format(base),
		post .. ('oifname "%s" drop'):format(base), post .. ('oifname "%s.*" drop'):format(base),
	}, "\n") .. "\n", M._exec, true)
	if ok then
		M._held = true
		-- What was learnt behind it would keep unicast on the dead path.
		M._write_file("/sys/class/net/" .. port .. "/brport/flush", "1")
	elseif not M._hold_warned then
		M._hold_warned = true
		M._log("nft refused to hold the cable (kmod-nft-bridge?) -- its link alone decides")
	end
	return ok
end

function M.release_cable()
	if M._held == false then return end
	util.nft_apply(M.CABLE_TABLE, nil, M._exec)
	M._held = false
end

-- Does the gateway answer over the uplink in use? One that drops pings still
-- answers ARP: its neighbour entry then keeps an address.
local function gateway_answers(gw, br)
	if util.exec_ok(M._exec("ping -c 1 -W 1 " .. gw .. " >/dev/null 2>&1")) then return true end
	return (M._popen("ip neigh show " .. gw .. " dev " .. br) or ""):find("lladdr", 1, true) ~= nil
end

local function gateway_answers_on(port, gw)
	M._exec("ping -c 1 -W 1 -I " .. port .. " " .. gw .. " >/dev/null 2>&1")
	local n = (M._popen("nft list table " .. M.CABLE_TABLE) or ""):match("arp operation reply.-packets (%d+)")
	return (tonumber(n) or 0) > 0
end

local function sibling_heard(st, sysinfo, br, port)
	local ok, fdb = pcall(sysinfo.bridge_fdb_ports, br)
	for _, rec in pairs((ok and type(fdb) == "table" and type(st.backhaul_seen) == "table") and st.backhaul_seen or {}) do
		if type(rec) == "table" and rec.id and fdb[rec.id] == port then return true end
	end
	return false
end

-- Whether a socket with link is the uplink. Called only while it has link;
-- holds the cable itself, and leaves releasing it to tick(), which must shut
-- the station first.
function M.cable_leads(st, cfg, sysinfo, port, mode, now)
	local br = M.lan_bridge(cfg, sysinfo)
	if not (valid_ifname(br) and valid_ifname(port)) then return true end
	if mode == "wireless" or not M.informed or not st.backhaul_gw then
		local gw = (M._popen("ip -4 route show default") or ""):match("default via (%d+%.%d+%.%d+%.%d+) dev " .. br:gsub("%p", "%%%0"))
		if gw and gw ~= st.backhaul_gw then
			st.backhaul_gw = gw
			M._dirty = true
		end
	end
	local gw = st.backhaul_gw
	if type(gw) ~= "string" or not gw:match("^%d+%.%d+%.%d+%.%d+$") then return true end

	if M._held then
		if gateway_answers_on(port, gw) then
			M._log("the gateway answers through the cable on " .. port .. " again")
			M._gw_since = nil
			return true
		end
		if mode == "wireless" and (M.informed or gateway_answers(gw, br)) then
			M._gw_since, M._retry_wait = nil, nil
			return false
		end
		M._gw_since = M._gw_since or now
		if now - M._gw_since < M.MESH_GIVEUP then return false end
		M._retry_wait = math.min((M._retry_wait or M.RETRY_SECS / 2) * 2, M.RETRY_MAX)
		M._retry_at, M._gw_since = now + M._retry_wait, nil
		M._log(("no gateway over the mesh either -- back to the cable on %s, next try in %d s"):format(
			port, M._retry_wait))
		return true
	end

	if mode == "wireless" then
		-- A cable just got link next to the station: it proves itself held.
		if now < M._retry_at or not hold_cable(port, gw) then return true end
		M._gw_since = nil
		if gateway_answers_on(port, gw) then return true end
		M._log("the cable on " .. port .. " has link but no gateway behind it -- staying on the mesh")
		return false
	end

	if M.informed ~= false or gateway_answers(gw, br) then
		M._gw_since = nil
		if M.informed then M._retry_at, M._retry_wait = 0, nil end
		return true
	end
	if not M._gw_since then
		M._gw_since = now
		-- Forgotten now, so a sibling found there later is alive.
		M._write_file("/sys/class/net/" .. port .. "/brport/flush", "1")
		return true
	end
	local need = sibling_heard(st, sysinfo, br, port) and M.SIBLING_SECS or M.NO_GW_SECS
	if now - M._gw_since < need or now < M._retry_at then return true end
	if not hold_cable(port, gw) then return true end
	M._log(("no gateway behind the cable on %s for %d s -- holding it, trying the mesh"):format(port, now - M._gw_since))
	M._gw_since = now
	return false
end

-- One heartbeat of the policy. Needs ucihelper for the station sections and
-- sysinfo for "which socket is the gateway behind". Persists the mode and the
-- remembered wired socket in state so a restart does not flap the radio.
-- Returns the mode in effect, or nil when the device has no uplink station.
--
-- Which socket, and whether its cable is in, is asked of what can tell:
--   DSA      the LAN bridge's FDB names the socket netdev the gateway is
--            behind (st.backhaul_wired_port), and its operstate the carrier.
--   swconfig the bridge only ever sees the CPU trunk's sub-device, eth0.1,
--            whose carrier is the SoC<->switch link and is always up -- the
--            policy would never have let go of the wire. The switch's ARL
--            table names the physical port instead (st.backhaul_wired_phys),
--            and the switch's own port status its link. A socket that is a
--            netdev of its own (a WAN PHY outside the switch) is still asked
--            of the bridge, as on DSA.
function M.tick(st, cfg, ufuci, sysinfo, state_mod)
	if not (st and ufuci and ufuci.backhaul_uplink_sections) then return nil end
	local secs = ufuci.backhaul_uplink_sections()
	if #secs == 0 then
		-- No uplink station (the device's Wireless Meshing is off): nothing to
		-- switch, but a pushed downlink still beacons this device's version 2
		-- element, rooted and with no ancestors. Returning before multihop_tick
		-- left a wired root's downlink with the version 1 element alone (found
		-- on a QEMU test VM, 2026-10-26), so a child below it never learnt the
		-- first link of the chain.
		-- No station to be on, so not "wireless" either: a persisted
		-- wireless mode would have the next push's plan() write the station
		-- enabled on a wired AP the moment meshing is switched back on.
		if st.backhaul_mode == "wireless" then
			st.backhaul_mode = "wired"
			M._dirty = true
		end
		M._down_since, M._watch = nil, nil
		M.release_cable()
		if ufuci.backhaul_downlink_sections and #ufuci.backhaul_downlink_sections() > 0 then
			pcall(M.multihop_tick, st, ufuci, sysinfo, "wired", nil)
			if not (cfg and cfg.vlan and cfg.vlan.ports) then
				pcall(M.heal_wds_moves, cfg, sysinfo, nil)
			end
		end
		if M._dirty and state_mod and state_mod.save then
			pcall(state_mod.save, st)
			M._dirty = false
		end
		return nil
	end
	local sta_if = ufuci.ifname_for_section and ufuci.ifname_for_section(secs[1].name) or nil
	local swconfig = (cfg and cfg.vlan and cfg.vlan.ports) and true or false
	local sockets, cpu = switch_sockets(cfg)

	-- swconfig: one `swconfig dev <sw> show` answers both questions.
	local sw, gw_phys = nil, nil
	if swconfig and sysinfo and sysinfo.switch_status then
		local ok, s = pcall(sysinfo.switch_status, cfg.vlan.device)
		if ok and type(s) == "table" and type(s.ports) == "table" and next(s.ports) ~= nil then
			sw = s
			if sysinfo.uplink_phys_port then
				local ok2, phys = pcall(sysinfo.uplink_phys_port, s.arl)
				if ok2 then gw_phys = tonumber(phys) end
			end
		end
	end

	-- Remember the wired socket the gateway is behind while there is one. A
	-- CPU port in the ARL is not one: that is the gateway seen through the
	-- station, its frames flooded from br-lan into the switch.
	if gw_phys and sockets[gw_phys] then
		if st.backhaul_wired_phys ~= gw_phys or st.backhaul_wired_port ~= nil then
			st.backhaul_wired_phys = gw_phys
			st.backhaul_wired_port = nil
			M._dirty = true
		end
	elseif sysinfo and sysinfo.uplink_bridge_port
			and (not swconfig or next(netdev_sockets(cfg)) ~= nil) then
		local br = M.lan_bridge(cfg, sysinfo)
		if br then
			local ok2, p = pcall(sysinfo.uplink_bridge_port, br)
			if ok2 and type(p) == "string" and p ~= sta_if and not looks_wireless(p)
					and (not swconfig or netdev_sockets(cfg)[p]) then
				if st.backhaul_wired_port ~= p or st.backhaul_wired_phys ~= nil then
					st.backhaul_wired_port = p
					st.backhaul_wired_phys = nil
					M._dirty = true
				end
			end
		end
	end

	-- Not `wired_port and carrier_of(...) or nil`: a false carrier would turn
	-- into nil (unknown) and the station would never come up.
	local carrier, wired_desc = nil, nil
	local phys = swconfig and tonumber(st.backhaul_wired_phys) or nil
	local wired_port = st.backhaul_wired_port
	if type(wired_port) ~= "string" or wired_port == "" then wired_port = nil end
	local now = M._time()
	if phys then
		wired_desc = "switch port " .. phys
		if sw and type(sw.ports[phys]) == "table" then carrier = (sw.ports[phys].up == true) end
	elseif wired_port then
		wired_desc = wired_port
		carrier = carrier_of(wired_port)
	else
		-- No wired socket learnt at all (a boot without the cable): no
		-- carrier to read, and holding "wired" on that stranded the AP.
		-- Once this board's lookup has found no socket for NO_SOCKET_SECS,
		-- that is the answer. An unreadable switch says nothing.
		local looked = swconfig and sw ~= nil
			or (not swconfig and sysinfo ~= nil and sysinfo.uplink_bridge_port ~= nil)
		if looked then
			M._no_socket_since = M._no_socket_since or now
			if now - M._no_socket_since >= M.NO_SOCKET_SECS then
				carrier, wired_desc = false, "no wired socket"
			end
		end
	end
	if phys or wired_port then M._no_socket_since = nil end
	local mode = (st.backhaul_mode == "wireless") and "wireless" or "wired"
	local link = carrier
	if wired_port and not phys and not swconfig and link == true then
		local ok_c, leads = pcall(M.cable_leads, st, cfg, sysinfo, wired_port, mode, now)
		if ok_c then carrier = leads else M._log("could not check the cable: " .. tostring(leads)) end
	elseif link == false then
		M._gw_since = nil
	end
	local pending = M._down_since
	local new_mode, since = M.decide(carrier, mode, pending, now)
	M._down_since = since
	-- The cable back while the station is still joined: both uplinks reach
	-- the same LAN and UniFi runs with STP off, so for the whole UP_SECS hold
	-- frames went round (JIDU6401, 2026-11-02: "received packet on wan with
	-- own address as source" on both APs for 10 s after every failback). The
	-- hold stays -- a flapping plug must not cost a reload per flap -- but
	-- the station's bridge port stops forwarding at once and forwards again
	-- only once the cable is seen gone. Decided from the port's state in
	-- sysfs, not from memory, so a daemon restart or a reload that re-adds
	-- the port forwarding mid-hold is caught on the next tick; an unreadable
	-- carrier changes nothing.
	if mode == "wireless" and valid_ifname(sta_if) and carrier ~= nil then
		local cur = (M._read_file("/sys/class/net/" .. sta_if .. "/brport/state") or ""):match("%d+")
		if cur then
			local want = carrier and "0" or "3"
			if (want == "0") ~= (cur == "0") then
				M._popen("bridge link set dev " .. sta_if .. " state " .. want)
				if want == "0" then
					M._log(("wired uplink back on %s -- %s stops forwarding while the cable proves itself"):format(
						tostring(wired_desc or "?"), sta_if))
				end
			end
		end
	end
	-- After the station's port is shut, never before: both open is the loop.
	-- A pulled cable stays held while on the mesh, for when it comes back.
	if carrier == true or (link == false and mode == "wired" and not M._held) then M.release_cable() end
	-- The idle loop reads a DSA socket's link between heartbeats; a swconfig
	-- port's needs `swconfig dev <sw> show`, too heavy for once a second.
	if not swconfig and wired_port and link ~= nil then
		M._watch = {port = wired_port, carrier = link}
	else
		M._watch = nil
	end
	local below = nil
	if mode == "wireless" or new_mode == "wireless" then
		local ok_b, b = pcall(M.wired_below, cfg, sysinfo, st, sta_if)
		below = ok_b and b or nil
	end
	if new_mode ~= mode then
		M._log(("wired uplink %s on %s -- %s the WDS station"):format(
			new_mode == "wireless" and "lost" or "back", tostring(wired_desc or "?"),
			new_mode == "wireless" and "enabling" or "disabling"))
		local switched
		if new_mode == "wireless" then
			-- Enabled with the parent pin and the descendants' blacklist in
			-- the same reload: unpinned, its first pick could be one of its
			-- own children, still beaconing for a few seconds.
			switched = write_lists(st, ufuci, M.station_lists(st, false, below), true)
		else
			local ok, err = pcall(ufuci.backhaul_set_uplink_enabled, false)
			if not ok then M._log("could not switch the station: " .. tostring(err)) end
			switched = ok
		end
		if not switched then
			-- The station is as it was, so the mode must be too: recorded
			-- anyway, the next push's plan() wrote the station from a mode
			-- that never happened. Still due, so the next tick retries.
			M._down_since = pending
			new_mode = mode
		end
	end
	if new_mode ~= mode then
		M._switched_at = now
		M._unjoined = 0
		st.backhaul_mode = new_mode
		M._dirty = true
		M._arl_heal = (new_mode == "wired") and M.ARL_HEAL_TICKS or 0
		if swconfig then
			local ok_f, n = pcall(M.forget_wired, cfg, sysinfo)
			if not ok_f then M._log("could not flush the bridges: " .. tostring(n)) end
		end
	end

	-- swconfig, back on the wire: hosts beyond the cable that the switch
	-- learnt on the CPU port while their frames came in over the air stay
	-- there, and the switch drops anything the CPU sends them -- a frame is
	-- never forwarded back out of the port it came in on. The kernel only
	-- flushes a port that goes DOWN, and the CPU port never does. So while
	-- the gateway still sits on a CPU port with the uplink a socket again,
	-- the table is stale: flush it, and let the next frames teach it.
	-- For a few heartbeats rather than once, because the station goes down
	-- asynchronously after the switch (`wifi reload`) and keeps teaching the
	-- old answer until it has. Not for ever: on a board with two CPU ports
	-- and its WAN socket bridged into the LAN, the switch lists the gateway
	-- on the LAN CPU port as well, legitimately, in the LAN's VLAN.
	if M._arl_heal > 0 and new_mode == "wired" then
		M._arl_heal = M._arl_heal - 1
		if swconfig and phys and gw_phys and cpu[gw_phys] then
			local dev = tostring(cfg.vlan.device or "switch0")
			if dev:match("^[%w_%-]+$") then
				M._exec("swconfig dev " .. dev .. " set flush_arl_table >/dev/null 2>&1")
				M._log("the switch still had the gateway on its CPU port -- flushed its address table")
			end
		end
	end

	pcall(M.multihop_tick, st, ufuci, sysinfo, new_mode, sta_if, below)
	if not swconfig then pcall(M.heal_wds_moves, cfg, sysinfo, sta_if) end
	if new_mode == "wireless" then
		pcall(M.revive_silent_aps, sta_if)
	else
		M._silent = {}
	end

	if M._dirty and state_mod and state_mod.save then
		pcall(state_mod.save, st)
		M._dirty = false
	end
	return new_mode
end

-- ─── The faster parent ──────────────────────────────────────────────────────
--
-- wpa_supplicant joins the loudest downlink. A child close by whose own link is
-- weak is louder than the wired AP further away, and slower: every hop shares
-- one channel, so the times add up. Rule and numbers follow
-- ipankajkumar93/flux backhaul-rules.uc (GPL-3.0-or-later). Speeds are estimates from the signal,
-- and the same estimate is used for the parent in use, so only their ratio counts.
-- shortcut: how busy a channel is does not count; it matters once parents on
-- different channels are common, and then needs a byte in the speed element.
M.LOOK_SECS   = 60      -- between looks: one short scan of the channel in use
M.POOR        = 150     -- Mbit/s; below it every fifth look takes the other known mesh channels in
M.BETTER      = 1.3     -- how much faster a parent must be
M.LOOKS       = 3       -- ... in how many looks in a row
M.SETTLE_SECS = 300     -- after a move, before the next one
M.AUTO_GIVEUP_SECS = 15  -- unjoined this long, a parent chosen here is dropped
M.BAD_SECS    = 600     -- and left alone
-- A joined parent without a way to the wire: its child is cut off with it, and
-- the parent cannot join the child, its own descendant. Two APs held each
-- other so while the child still heard the wired one (lab, 2026-12-29).
M.UNROOTED_SECS = 20

function M.speed_reset()
	M._look = {n = 0, freqs = {}, bad = {}}
	M._path, M._said, M._path_sent = nil, nil, nil
	M._lost_since, M._unrooted = nil, nil
end
M.speed_reset()

-- {SNR, Mbit/s per stream at 20 MHz}: 802.11ac/ax MCS steps, two streams.
local MCS = {{2, 6.5}, {5, 13}, {9, 19.5}, {11, 26}, {15, 39}, {18, 52}, {20, 58.5}, {25, 65}, {29, 78}, {31, 86.7}}
function M.link_rate(signal, bw)
	bw = tonumber(bw) or 20
	local need, times = 0, 1
	if bw >= 160 then need, times = 9, 9 elseif bw >= 80 then need, times = 6, 4.5 elseif bw >= 40 then need, times = 3, 2.1 end
	local snr, rate = (tonumber(signal) or -100) + 92 - need, 0
	for _, m in ipairs(MCS) do if snr >= m[1] then rate = m[2] end end
	return rate * times * 2
end

-- Mbit/s to the wire through a parent heard at signal: rec is its record from learn().
function M.path_speed(signal, bw, rec)
	local link, hops = M.link_rate(signal, bw), #(rec.ancestors or {})
	if link <= 0 or not rec.rooted then return 0 end
	if hops == 0 then return link end
	if not rec.path then return link / (hops + 1) end   -- an older openUF does not say
	return rec.path > 0 and 1 / (1 / link + 1 / rec.path) or 0
end

-- Before the scan table is read: is a look due, and on which channels. The
-- directed scan makes a hidden downlink answer with its name, which tells this
-- site's mesh from a neighbour's.
local function look(sta_if, link, now)
	local L = M._look
	local ssid, freq = link:match("SSID: ([%w%-_%.]+)\n"), link:match("freq: (%d+)")
	if not (ssid and freq) or (L.at and now >= L.at and now - L.at < (M._unrooted and 10 or M.LOOK_SECS)) then return nil end
	if not L.at and not M._unrooted then L.at = now; return nil end   -- just joined, or just started
	L.at, L.n = now, L.n + 1
	local list, seen = {freq}, {[freq] = true}
	if L.better or M._unrooted or (L.n % 5 == 0 and (M._path or 0) < M.POOR) then
		for _, f in pairs(L.freqs) do
			if not seen[f] and #list < 4 then seen[f] = true; list[#list + 1] = f end
		end
	end
	M._popen("iw dev " .. sta_if .. " scan freq " .. table.concat(list, " ") .. " ap-force ssid " .. ssid .. " >/dev/null 2>&1")
	return ssid
end

-- After it: the BSSID to move to, or nil.
local function faster_parent(nets, got, joined, ssid, now)
	local L, top, best = M._look, nil, 0
	for _, n in ipairs(nets) do
		local bssid = lower(n.bssid)
		local rec = got[bssid]
		if rec and n.essid == ssid and bssid ~= joined and not rec.desc and (n.age or 0) < 10
				and (M._unrooted or not (L.bad[bssid] and now < L.bad[bssid])) then
			local s = M.path_speed(n.signal, n.bw, rec)
			if s > best then top, best = bssid, s end
		end
	end
	if not (top and M._path and best > M._path * M.BETTER) then L.better = nil; return nil end
	L.better = {bssid = top, looks = (L.better and L.better.bssid == top and L.better.looks or 0) + 1}
	if M._unrooted then
		if now - M._unrooted < M.UNROOTED_SECS then return nil end
	elseif L.better.looks < M.LOOKS or (L.moved and now >= L.moved and now - L.moved < M.SETTLE_SECS) then return nil end
	L.better, L.moved, M._unrooted = nil, now, nil
	M._log(("moving to parent %s: about %.0f Mbit/s to the wire instead of %.0f"):format(top, best, M._path))
	return top
end

-- The multi-hop half of a heartbeat (see the header): on the air, learn the
-- downlinks the station hears, leave a descendant's downlink the moment it
-- finds itself joined to one, and drop an unreachable parent pin; in either
-- mode, keep this device's own downlink element current.
local MAC = "%x%x:%x%x:%x%x:%x%x:%x%x:%x%x"
function M.multihop_tick(st, ufuci, sysinfo, mode, sta_if, below)
	local sta_mac, joined, parent_rec, parent_id = nil, nil, nil, nil
	if mode == "wireless" and valid_ifname(sta_if) then
		sta_mac = lower((M._popen("iw dev " .. sta_if .. " info") or ""):match("addr (" .. MAC .. ")"))
		local link, now = M._popen("iw dev " .. sta_if .. " link") or "", M._time()
		joined = lower(link:match("Connected to (" .. MAC .. ")"))
		local auto = not is_mac(st.backhaul_parent)
		if not auto then st.backhaul_auto = nil end
		local looked = joined and auto and look(sta_if, link, now) or nil
		if sysinfo and sysinfo.scan_table then
			local ok_s, nets = pcall(sysinfo.scan_table, sta_if)
			nets = (ok_s and type(nets) == "table") and nets or {}
			local got = M.learn(st, nets, below)
			if joined then
				parent_rec = got[joined]
				for _, n in ipairs(nets) do
					if type(n) == "table" and lower(n.bssid) == joined then
						parent_id = lower(n.peer_mac)
						local s = parent_rec and M.path_speed(n.signal, n.bw, parent_rec) or nil
						M._path = s or M._path
						-- A quarter up or down is the signal breathing: not worth a new beacon.
						if s and not (M._said and s > M._said * 0.75 and s < M._said * 1.25) then M._said = s end
					end
				end
				if not parent_rec then M._path, M._said = nil, nil end   -- not an openUF: nothing to compare with
				M._unrooted = parent_rec and not parent_rec.rooted and (M._unrooted or now) or nil
				if looked and not (parent_rec and parent_rec.desc) then
					st.backhaul_auto = faster_parent(nets, got, joined, looked, now) or st.backhaul_auto
				end
			end
			for _, n in ipairs(nets) do
				if got[lower(n.bssid) or ""] and tonumber(n.freq) then
					M._look.freqs[lower(n.bssid)] = ("%.0f"):format(n.freq)
				end
			end
		end
		if joined then
			M._unjoined, M._lost_since = 0, nil
			local rec = parent_rec or (type(st.backhaul_seen) == "table" and st.backhaul_seen[joined])
			if type(rec) == "table" and rec.desc then
				M._log(("joined %s, a downlink of this AP's own descendant -- a loop; leaving it"):format(joined))
				-- Lists that did not change move nothing (a live update leaves
				-- the BSS only when it is newly ignored), so leave it outright.
				if not write_lists(st, ufuci, M.station_lists(st, true, below)) and ufuci.backhaul_station_leave then
					pcall(ufuci.backhaul_station_leave)
				end
				parent_rec = nil
				joined = nil
			else
				-- Joined and no loop, but the lists may still be stale: the
				-- controller can name a new parent (mesh.serial1), or a new
				-- descendant can show up. Written only when they differ.
				write_lists(st, ufuci, M.station_lists(st, false, below))
			end
		else
			M._unjoined = M._unjoined + 1
			M._path, M._said, M._look.at, M._look.better, M._unrooted = nil, nil, nil, nil, nil
			M._lost_since = M._lost_since or now
			if st.backhaul_auto and now - M._lost_since >= M.AUTO_GIVEUP_SECS then
				M._log(("parent %s is gone -- any other one will do"):format(st.backhaul_auto))
				M._look.bad[st.backhaul_auto] = now + M.BAD_SECS
				st.backhaul_auto = nil
				M._dirty = true
			end
			local drop = M._unjoined >= M.PIN_GIVEUP
			if drop and M._unjoined == M.PIN_GIVEUP and st.backhaul_pin then
				M._log(("parent %s not joined in %d heartbeats -- unpinning"):format(
					tostring(st.backhaul_pin), M.PIN_GIVEUP))
			end
			write_lists(st, ufuci, M.station_lists(st, drop, below))
		end
	end
	if ufuci.backhaul_set_downlink_ie and sysinfo and sysinfo.peer_ie_hex then
		local ie = M.own_ie(st, sysinfo, mode, joined ~= nil, parent_rec, sta_mac, parent_id)
		-- Handed to the running hostapd only: it changes with the signal, and
		-- UCI is flash. A wired AP sends none, its hop count of 0 says it.
		local speed = joined and M._said and sysinfo.peer_speed_ie_hex and sysinfo.peer_speed_ie_hex(st.mac, M._said) or ""
		if ie and ie ~= st.backhaul_ie then
			-- Recorded only once the write went through: recorded first, a
			-- raising write was never retried (ie == st.backhaul_ie from then
			-- on). No downlink section (false) is fine: plan() hands the
			-- recorded element to the next push's downlink.
			local ok, err = pcall(ufuci.backhaul_set_downlink_ie, (sysinfo.peer_ie_hex(st.mac) or "") .. ie)
			if ok then
				st.backhaul_ie = ie
				M._dirty = true
			else
				M._log("could not update the downlink's element: " .. tostring(err))
			end
			M._ie_ticks, M._path_sent = 0, ""
		elseif ie and ufuci.backhaul_push_downlink_ie then
			-- Unchanged, and handed to the running hostapd again all the same,
			-- every IE_REASSERT_TICKS heartbeats: a mesh child beaconed its old
			-- ancestors for 6+ min while state and UCI held the new ones
			-- (JIDU6401, 2026-11-02), and a parent that cannot see it is an
			-- ancestor may join it -- a loop.
			M._ie_ticks = M._ie_ticks + 1
			if M._ie_ticks >= M.IE_REASSERT_TICKS or speed ~= (M._path_sent or "") then
				M._ie_ticks, M._path_sent = 0, speed
				pcall(ufuci.backhaul_push_downlink_ie, (sysinfo.peer_ie_hex(st.mac) or "") .. ie .. speed)
			end
		end
	end
end

local function channel_of(freq)
	if not freq then return nil end
	if freq == 2484 then return 14 end
	if freq >= 5000 then return math.floor((freq - 5000) / 5) end
	if freq >= 2407 then return math.floor((freq - 2407) / 5) end
	return nil
end

-- The parent device behind a downlink BSSID: the controller's priority-1
-- choice (mesh.serial1, persisted) when it named one, else the sibling
-- element of that BSS in the scan table (sysinfo.scan_table tags a sibling
-- openUF AP's BSSes with its identity MAC as serialno). nil when unknown --
-- never a guess, the controller would attribute the link to a wrong device.
function M.parent_for_bssid(st, bssid, ifname, sysinfo)
	-- The BSS actually joined decides. sysinfo.scan_table hands back RAW
	-- entries: the sibling element is `peer_mac` there, and is_unifi/serialno
	-- are only stamped on later, when inform.lua builds scan_radio_table --
	-- the first version tested for those and so found nothing after a cold
	-- boot (AP2, 2026-10-03: station up, informs fine, serialno nil, and the
	-- controller fell back to the gateway's MAC table: "wired via port 2").
	-- It had passed its live test only because the controller's push had
	-- named the parent (mesh.serial1 -> st.backhaul_parent) -- which a boot
	-- straight onto the air, with cfgversion matching, never receives.
	if is_mac(bssid) and sysinfo and sysinfo.scan_table and type(ifname) == "string" then
		local ok_s, entries = pcall(sysinfo.scan_table, ifname)
		for _, e in ipairs((ok_s and type(entries) == "table") and entries or {}) do
			if type(e) == "table" and type(e.bssid) == "string"
					and e.bssid:lower() == bssid:lower() then
				local sn = e.serialno or e.peer_mac
				if (e.is_unifi or e.peer_mac) and is_mac(sn) then return sn:lower() end
			end
		end
	end
	-- Fallback: the parent the controller's last push named. Second, not
	-- first: it describes the push's topology, and a station that has since
	-- joined another parent's downlink must not be filed under the old one.
	if st and is_mac(st.backhaul_parent) then return st.backhaul_parent:lower() end
	return nil
end

-- The device behind a downlink's station: the sibling AP whose identity MAC the
-- bridge learnt behind that station's WDS netdev. `siblings` are the identity
-- MACs the sibling element tagged in this AP's scans (scan_radio_table from the
-- same payload, entries with is_unifi/serialno). nil when none or more than one
-- sibling is behind the netdev -- a grandchild on a multi-hop path would be
-- learnt behind the same netdev, and a wrong attribution is worse than none.
function M.child_serialno(sta_dev, scan_radio_table, cfg, sysinfo, sta_mac, st)
	-- The child's own downlink element names its station: exact, at any depth.
	local want = lower(sta_mac)
	if is_mac(want) and st and type(st.backhaul_seen) == "table" then
		for _, rec in pairs(st.backhaul_seen) do
			if type(rec) == "table" and rec.sta == want and is_mac(rec.id) then return rec.id end
		end
	end
	if type(sta_dev) ~= "string" or sta_dev == "" then return nil end
	if not (sysinfo and sysinfo.bridge_fdb_ports) then return nil end
	local siblings = {}
	for _, r in ipairs(scan_radio_table or {}) do
		for _, e in ipairs(type(r) == "table" and r.scan_table or {}) do
			if type(e) == "table" and e.is_unifi and is_mac(e.serialno) then
				siblings[e.serialno:lower()] = true
			end
		end
	end
	if next(siblings) == nil then return nil end
	-- M.lan_bridge, not sysinfo.lan_bridge: on a swconfig board lan_cpueth is
	-- the CPU trunk, which is not itself in the bridge.
	local bridge = M.lan_bridge(cfg, sysinfo)
	if not bridge then return nil end
	local ok_f, fdb = pcall(sysinfo.bridge_fdb_ports, bridge)
	if not (ok_f and type(fdb) == "table") then return nil end
	local found = nil
	for mac, port in pairs(fdb) do
		if port == sta_dev and siblings[mac:lower()] then
			if found and found ~= mac:lower() then return nil end  -- ambiguous
			found = mac:lower()
		end
	end
	return found
end

-- The `uplink` object while the device is on its wireless uplink and the
-- station is associated; nil otherwise (the gateway's LLDP then describes the
-- wired uplink, as today). Shape: the fields the controller's frontend reads
-- (`type`, `uplink_mac`, `name`, counters) plus the obvious radio facts; the
-- real wireless shape has never been captured, so this is iterated against the
-- UI (REVERSE-ENGINEERING.md Investigation 1, step 3).
function M.uplink_report(st, cfg, ufuci, sysinfo)
	if not (st and st.backhaul_mode == "wireless" and ufuci and ufuci.backhaul_uplink_sections) then
		return nil
	end
	local secs = ufuci.backhaul_uplink_sections()
	if #secs == 0 then return nil end
	local ifname = ufuci.ifname_for_section and ufuci.ifname_for_section(secs[1].name) or nil
	if not ifname or not ifname:match("^[%w%-%._]+$") then return nil end
	local link = M._popen("iw dev " .. ifname .. " link") or ""
	-- The station's own MAC: the wired `uplink` object the controller shows
	-- carries the uplink interface's `mac`, and it is the only handle that ties
	-- this device to the station the parent sees on its downlink.
	local own = (M._popen("iw dev " .. ifname .. " info") or ""):match("addr (%x%x:%x%x:%x%x:%x%x:%x%x:%x%x)")
	-- `name` is the controller's own devname for the station (ath4, the one
	-- its push put in connectivity.uplink_wds) when known, so the uplink can be
	-- tied to the uplink VAP entry carrying the same name. Without one, the
	-- section name, which is what ucihelper.get_vap_table names that entry
	-- then: the netdev name matched no entry, and the controller showed a
	-- meshed AP as wired (lab, a push without a mesh uplink).
	local report_name = secs[1].devname or secs[1].name
	local bssid = link:match("Connected to (%x%x:%x%x:%x%x:%x%x:%x%x:%x%x)")
	if not bssid then return nil end
	local signal = tonumber(link:match("signal:%s*(-?%d+)"))
	local freq   = tonumber(link:match("freq:%s*(%d+)"))
	local tx     = tonumber(link:match("tx bitrate:%s*([%d%.]+)"))
	local rx     = tonumber(link:match("rx bitrate:%s*([%d%.]+)"))
	local function stat(n)
		local v = M._read_file("/sys/class/net/" .. ifname .. "/statistics/" .. n)
		return tonumber(v and v:match("%d+")) or 0
	end
	local parent = M.parent_for_bssid(st, bssid, ifname, sysinfo)
	return {
		type          = "wireless",
		up            = true,
		name          = report_name,
		mac           = own,
		essid         = secs[1].ssid,
		bssid         = bssid,
		uplink_mac    = parent,
		ap_mac        = parent,
		radio         = (freq and freq >= 5000) and "na" or "ng",
		channel       = channel_of(freq),
		signal        = signal,
		rssi          = signal and (signal + 95) or nil,
		tx_rate       = tx and math.floor(tx * 1000) or nil,
		rx_rate       = rx and math.floor(rx * 1000) or nil,
		tx_bytes      = stat("tx_bytes"),
		rx_bytes      = stat("rx_bytes"),
		tx_packets    = stat("tx_packets"),
		rx_packets    = stat("rx_packets"),
		uplink_source = "wds",
	}
end


return M
