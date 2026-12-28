-- Tests for openuf/backhaul.lua: the mesh backhaul plan, the wired-first
-- uplink policy and the wireless `uplink` report. No device access: every seam
-- is replaced.

local backhaul = dofile("openuf/backhaul.lua")

local MESH = {status = true, version = 3, essid = "vwire-5f3369181f7fbab5",
	psk = "0123456789abcdef0123456789abcdef", serial1 = "00:00:5e:00:53:01",
	connectivity = {status = true, uplink_eth = "eth0", uplink_wds = "ath4", uplink_bridge = "br0"}}
local ENTRIES = {
	{role = "downlink", radio = "radio1", ssid = "vwire-5f3369181f7fbab5",
		psk = "0123456789abcdef0123456789abcdef", devname = "vwire3", hidden = true},
	{role = "uplink", radio = "radio1", ssid = "vport-00005e005320", devname = "ath4", hidden = true},
}

-- A fake ucihelper: the two functions tick()/uplink_report() call.
local function fake_ufuci(sections, ifname, dl_sections)
	local f = {calls = {}}
	function f.backhaul_uplink_sections() return sections end
	function f.backhaul_downlink_sections() return dl_sections or {} end
	function f.ifname_for_section(name) return ifname end
	function f.backhaul_set_uplink_enabled(enabled)
		f.calls[#f.calls + 1] = enabled
		for _, s in ipairs(sections) do s.disabled = not enabled end
		return true
	end
	return f
end

-- The clock the seams give backhaul._time; a test moves it on.
local now = 1000

local function reset_policy()
	backhaul._down_since, backhaul._switched_at, backhaul._watch = nil, nil, nil
	backhaul._no_socket_since = nil
	backhaul._held, backhaul._gw_since, backhaul._retry_at, backhaul._retry_wait = false, nil, 0, nil
	backhaul._dirty = false
end

local function fake_sysinfo(port)
	return {
		lan_bridge = function() return "br-lan" end,
		uplink_bridge_port = function() return port end,
	}
end

-- A Deco M4R v1-shaped swconfig board: one CPU trunk (eth0, its LAN as
-- eth0.1 in br-lan), two sockets on physical switch ports 3 and 5.
local SWCFG = {
	net  = {lan_cpueth = "eth0", lan_vlanid = 1,
		ports = {{idx = 1, swport = "lan1"}, {idx = 2, swport = "lan2"}}},
	vlan = {device = "switch0", cpu_lan = 0, cpu_wan = 0, ports = {lan1 = 3, lan2 = 5}},
}

-- sysinfo for a swconfig board. sw.gw is the physical port the ARL has the
-- gateway on (nil: not learnt), sw.up the switch's per-port link, sw.fdb_port
-- the LAN bridge port the gateway is learnt behind.
local function fake_swsysinfo(sw)
	return {
		lan_bridge = function() return nil end,   -- the trunk is in no bridge itself
		bridge_of = function(ifname) if ifname == "eth0.1" then return "br-lan" end end,
		switch_status = function(dev)
			sw.status_calls = (sw.status_calls or 0) + 1
			local ports = {}
			for n, up in pairs(sw.up) do ports[n] = {up = up} end
			return {ports = ports, arl = {gw = sw.gw}}
		end,
		uplink_phys_port = function(arl) return arl.gw end,
		uplink_bridge_port = function()
			sw.fdb_calls = (sw.fdb_calls or 0) + 1
			return sw.fdb_port
		end,
	}
end

-- Seams for the swconfig tests: sysfs reads from `files`, `ls` from `dirs`,
-- every write and command recorded.
local function with_sw_seams(files, dirs, fn)
	local o = {backhaul._read_file, backhaul._popen, backhaul._log, backhaul._write_file, backhaul._exec, backhaul._time}
	local rec = {writes = {}, cmds = {}, logs = {}}
	now = 1000
	backhaul._time = function() return now end
	backhaul._read_file = function(path) return files[path] end
	backhaul._popen = function(cmd)
		local dir = cmd:match("^ls (%S+)$")
		return dir and dirs[dir] or ""
	end
	backhaul._log = function(msg) rec.logs[#rec.logs + 1] = msg end
	backhaul._write_file = function(path, v) rec.writes[#rec.writes + 1] = path .. "=" .. v; return true end
	backhaul._exec = function(cmd) rec.cmds[#rec.cmds + 1] = cmd; return 0 end
	reset_policy()
	backhaul._arl_heal = 0
	local ok, err = pcall(fn, rec)
	backhaul._read_file, backhaul._popen, backhaul._log, backhaul._write_file, backhaul._exec, backhaul._time =
		o[1], o[2], o[3], o[4], o[5], o[6]
	reset_policy()
	if not ok then error(err, 0) end
end

local function count(list, pattern)
	local n = 0
	for _, v in ipairs(list) do if v:find(pattern) then n = n + 1 end end
	return n
end

local function with_seams(carrier_by_port, popen_out, fn)
	local orig_read, orig_popen, orig_log, orig_time = backhaul._read_file, backhaul._popen, backhaul._log, backhaul._time
	now = 1000
	backhaul._time = function() return now end
	backhaul._read_file = function(path)
		local port, what = path:match("^/sys/class/net/([^/]+)/(%w+)$")
		if port and (what == "carrier" or what == "operstate") then
			local c = carrier_by_port[port]
			if c == nil then return nil end
			if what == "operstate" then return c and "up\n" or "lowerlayerdown\n" end
			return c and "1\n" or "0\n"
		end
		local stat = path:match("/statistics/([a-z_]+)$")
		if stat then return ({tx_bytes = "1000", rx_bytes = "2000", tx_packets = "10", rx_packets = "20"})[stat] end
		return nil
	end
	backhaul._popen = function() return popen_out or "" end
	backhaul._log = function() end
	reset_policy()
	local ok, err = pcall(fn)
	backhaul._read_file, backhaul._popen, backhaul._log, backhaul._time = orig_read, orig_popen, orig_log, orig_time
	reset_policy()
	if not ok then error(err, 0) end
end

-- A DSA board on socket wan for the "cable without a gateway" tests. net is
-- the world: link (the socket's carrier), wire / air (the gateway answers over
-- the cable / the mesh), neigh (it answers ARP only), held (the nft table).
local function with_cable(net, fn)
	local o = {}
	for _, k in ipairs({"_read_file", "_popen", "_log", "_exec", "_write_file", "_time", "informed", "multihop_tick"}) do
		o[k] = backhaul[k]
	end
	now = 1000
	if net.link == nil then net.link = true end
	if net.wire == nil then net.wire = true end
	net.sta_state, net.held, net.answers = "3", false, 0
	net.flushed, net.pings, net.nft, net.order, net.logs, net.fdb = 0, 0, 0, {}, {}, net.fdb or {}
	local st = {backhaul_mode = net.mode or "wired", backhaul_wired_port = "wan", backhaul_gw = net.mode and net.gw or nil}
	local secs = {{name = "openuf_bh_ul_radio1", radio = "radio1", ssid = MESH.essid, disabled = net.mode ~= "wireless"}}
	backhaul._time = function() return now end
	backhaul.multihop_tick = function() end
	backhaul._log = function(m) if m:find("cable", 1, true) then net.logs[#net.logs + 1] = m end end
	backhaul._read_file = function(p)
		if p == "/sys/class/net/wan/operstate" then return net.link and "up\n" or "lowerlayerdown\n" end
		if p == "/sys/class/net/phy1-sta0/brport/state" then return net.sta_state end
	end
	backhaul._write_file = function(p)
		if p == "/sys/class/net/wan/brport/flush" then net.flushed = net.flushed + 1 end
		return true
	end
	backhaul._popen = function(cmd)
		local s = cmd:match("^bridge link set dev phy1%-sta0 state (%d)$")
		if s then
			net.sta_state = s
			net.order[#net.order + 1] = s == "0" and "station shut" or "station open"
		elseif cmd == "ip -4 route show default" then return "default via " .. net.gw .. " dev br-lan\n"
		elseif cmd:match("^ip neigh show ") then
			return net.gw .. " dev br-lan " .. (net.neigh and "lladdr 00:00:5e:00:53:02 REACHABLE" or "FAILED") .. "\n"
		elseif cmd == "nft list table bridge openuf_cable" then
			return ('iifname "wan" arp operation reply arp saddr ip %s counter packets %d bytes 0 drop\n'):format(net.gw, net.answers)
		end
		return ""
	end
	backhaul._exec = function(cmd)
		local file = cmd:match("^nft %-f (%S+)")
		if file then
			local f = assert(io.open(file)); local t = f:read("*a"); f:close()
			net.nft = net.nft + 1
			if not t:find("add rule", 1, true) then
				if net.held then net.order[#net.order + 1] = "cable open" end
				net.held = false
				return 0
			end
			if net.nft_fails then return 1 end
			net.held, net.rules, net.answers = true, t, 0
			return 0
		end
		if cmd:find("^ping .*%-I wan ") then
			if net.link and net.wire then net.answers = net.answers + 1 end
			return 1   -- the answer is dropped by the hold: ping itself never hears it
		end
		if cmd:find("^ping ") then
			net.pings = net.pings + 1
			local over_wire = net.link and net.wire and not net.held
			return (over_wire or (net.air and not secs[1].disabled)) and 0 or 1
		end
		return 0
	end
	reset_policy()
	backhaul.informed = true
	local si = {
		lan_bridge = function() return "br-lan" end,
		uplink_bridge_port = function() return st.backhaul_mode == "wired" and net.wire and "wan" or nil end,
		bridge_fdb_ports = function() return net.fdb end,
	}
	local ok, err = pcall(fn, net, st, function()
		return backhaul.tick(st, {}, fake_ufuci(secs, "phy1-sta0"), si, nil)
	end)
	for k, v in pairs(o) do backhaul[k] = v end
	backhaul.informed = o.informed
	reset_policy()
	if not ok then error(err, 0) end
end

-- Seams for heal_wds_moves(): `bridge fdb show` answers from fdb.out, the
-- clock from fdb.now, every command and log line recorded.
local function with_fdb_seams(fdb, fn)
	local o = {backhaul._popen, backhaul._exec, backhaul._log, backhaul._time, backhaul._read_file}
	local rec = {cmds = {}, logs = {}}
	backhaul._popen = function(cmd)
		if cmd == "bridge fdb show" then return fdb.out or "" end
		return ""
	end
	backhaul._exec = function(cmd) rec.cmds[#rec.cmds + 1] = cmd; return 0 end
	backhaul._log = function(msg) rec.logs[#rec.logs + 1] = msg end
	backhaul._time = function() return fdb.now or 1000 end
	backhaul._read_file = function() return nil end
	local function reset()
		backhaul._wds_hosts, backhaul._wds_ports, backhaul._window_healed = {}, {}, {}
		backhaul._heal_window = 0
	end
	reset()
	local ok, err = pcall(fn, rec)
	backhaul._popen, backhaul._exec, backhaul._log, backhaul._time, backhaul._read_file =
		o[1], o[2], o[3], o[4], o[5]
	reset()
	if not ok then error(err, 0) end
end

return {
	{
		name = "backhaul: heal_wds_moves() rewrites the switch entry of a host the mesh link carried, once it is wired",
		fn = function()
			local fdb = {}
			with_fdb_seams(fdb, function(rec)
				local si = fake_sysinfo("wan")
				-- On the parent, mid-mesh: the PC behind the child's WDS station,
				-- a VLAN host behind it too, a phone on the parent's own AP.
				fdb.out = table.concat({
					"00:00:5e:00:53:10 dev phy1-ap1.sta1 master br-lan ",
					"02:00:00:00:00:20 dev phy1-ap1.sta1 vlan 20 master br-openuf20 ",
					"02:00:00:00:00:99 dev phy1-ap0 master br-lan ",
					"00:00:5e:00:53:11 dev wan master br-lan ",
					"00:00:5e:00:53:11 dev wan self ",
					"33:33:00:00:00:01 dev phy1-ap1.sta1 master br-lan permanent",
				}, "\n")
				assert_eq(backhaul.heal_wds_moves({}, si, nil), 0, "nothing moved yet")
				assert_eq(#rec.cmds, 0, "no commands mid-mesh")

				-- The child's cable is back: the WDS port is gone, the PC turns up
				-- behind the parent's wan, the phone roams onto a cable too.
				fdb.out = table.concat({
					"00:00:5e:00:53:10 dev wan master br-lan ",
					"02:00:00:00:00:20 dev lan2 vlan 20 master br-openuf20 ",
					"02:00:00:00:00:99 dev lan1 master br-lan ",
				}, "\n")
				assert_eq(backhaul.heal_wds_moves({}, si, nil), 2, "the two hosts the mesh link carried")
				assert_eq(rec.cmds[1], "bridge fdb replace 00:00:5e:00:53:10 dev wan master static >/dev/null 2>&1", "pin")
				assert_eq(rec.cmds[2], "bridge fdb del 00:00:5e:00:53:10 dev wan master >/dev/null 2>&1", "unpin")
				assert_eq(rec.cmds[3], "bridge fdb replace 02:00:00:00:00:20 dev lan2 vlan 20 master static >/dev/null 2>&1",
					"the VLAN bridge's host keeps its VLAN")
				assert_eq(#rec.cmds, 4, "the phone was never behind a WDS port: untouched")
				assert_true(rec.logs[1]:find("00:00:5e:00:53:10 on wan", 1, true) ~= nil, "logged")

				-- Once only: the next heartbeat leaves the relearnt entries alone.
				assert_eq(backhaul.heal_wds_moves({}, si, nil), 0, "healed once")
				assert_eq(#rec.cmds, 4, "no further commands")
			end)
		end
	},
	{
		name = "backhaul: heal_wds_moves() rewrites a switch port's host with no switch entry, in the window after the WDS port goes",
		fn = function()
			local fdb = {}
			with_fdb_seams(fdb, function(rec)
				local si = fake_sysinfo("wan")
				fdb.out = table.concat({
					"02:00:5e:00:53:12 dev phy1-ap5.sta1 master br-lan ",
					"00:00:5e:00:53:11 dev wan master br-lan ",
					"00:00:5e:00:53:11 dev wan self ",
				}, "\n")
				backhaul.heal_wds_moves({}, si, nil)
				-- Mid-mesh, a wired host without its switch entry is left alone.
				fdb.out = table.concat({
					"02:00:5e:00:53:12 dev phy1-ap5.sta1 master br-lan ",
					"00:00:5e:00:53:11 dev wan master br-lan ",
				}, "\n")
				assert_eq(backhaul.heal_wds_moves({}, si, nil), 0, "no window while the WDS port is up")

				-- The link ends. The controller crossed it between two heartbeats:
				-- the bridge has it on wan, the switch does not. The gateway has its
				-- switch entry; eth1 is no switch port at all.
				local after = table.concat({
					"00:00:5e:00:53:11 dev wan master br-lan ",
					"00:00:5e:00:53:13 dev wan master br-lan ",
					"00:00:5e:00:53:13 dev wan self ",
					"02:00:00:00:00:e1 dev eth1 master br-lan ",
				}, "\n")
				fdb.out = after
				assert_eq(backhaul.heal_wds_moves({}, si, nil), 1, "the stuck controller")
				assert_eq(rec.cmds[1], "bridge fdb replace 00:00:5e:00:53:11 dev wan master static >/dev/null 2>&1", "rewritten")
				assert_eq(backhaul.heal_wds_moves({}, si, nil), 0, "once per window, even before the switch relearns")
				for _ = 1, backhaul.WDS_HEAL_WINDOW do backhaul.heal_wds_moves({}, si, nil) end
				assert_eq(#rec.cmds, 2, "nothing more, and the window has closed")
				assert_eq(backhaul._heal_window, 0, "closed")
			end)
		end
	},
	{
		name = "backhaul: heal_wds_moves() covers the child's station port, skips static entries, forgets after the TTL",
		fn = function()
			local fdb = {now = 1000}
			with_fdb_seams(fdb, function(rec)
				local si = fake_sysinfo("wan")
				fdb.out = table.concat({
					"00:00:5e:00:53:13 dev phy1-sta0 master br-lan ",
					"02:00:00:00:00:51 dev phy1-sta0 master br-lan ",
					"02:00:00:00:00:52 dev phy1-sta0 master br-lan ",
				}, "\n")
				backhaul.heal_wds_moves({}, si, "phy1-sta0")
				fdb.now = 1000 + backhaul.WDS_HEAL_TTL + 1
				fdb.out = table.concat({
					"00:00:5e:00:53:13 dev phy1-sta0 master br-lan ",   -- still on the air: refreshed
					"02:00:00:00:00:51 dev lan3 master br-lan static", -- someone's static entry
				}, "\n")
				assert_eq(backhaul.heal_wds_moves({}, si, "phy1-sta0"), 0, "static entries are left alone")
				fdb.out = table.concat({
					"00:00:5e:00:53:13 dev wan master br-lan ",
					"02:00:00:00:00:52 dev lan3 master br-lan ",       -- moved after the TTL ran out
				}, "\n")
				assert_eq(backhaul.heal_wds_moves({}, si, "phy1-sta0"), 1, "only the gateway, still remembered")
				assert_eq(rec.cmds[1], "bridge fdb replace 00:00:5e:00:53:13 dev wan master static >/dev/null 2>&1", "gateway")
			end)
		end
	},
	{
		name = "backhaul: tick() runs the WDS heal on a wired root with only a downlink, and not on swconfig",
		fn = function()
			local fdb = {}
			with_fdb_seams(fdb, function(rec)
				local ufuci = fake_ufuci({}, nil, {{name = "openuf_bh_dl_radio1"}})
				fdb.out = "00:00:5e:00:53:10 dev phy1-ap1.sta1 master br-lan "
				backhaul.tick({}, {}, ufuci, fake_sysinfo("wan"), nil)
				fdb.out = "00:00:5e:00:53:10 dev lan3 master br-lan "
				backhaul.tick({}, {}, ufuci, fake_sysinfo("wan"), nil)
				assert_eq(count(rec.cmds, "^bridge fdb replace 00:00:5e:00:53:10 dev lan3 master static"), 1, "healed through tick()")
				backhaul._wds_hosts = {}
				fdb.out = "00:00:5e:00:53:10 dev phy1-ap1.sta1 master br-lan "
				backhaul.tick({}, SWCFG, ufuci, fake_sysinfo("wan"), nil)
				fdb.out = "00:00:5e:00:53:10 dev eth0.1 master br-lan "
				backhaul.tick({}, SWCFG, ufuci, fake_sysinfo("wan"), nil)
				assert_eq(count(rec.cmds, "^bridge fdb"), 2, "swconfig: no FDB rewrite (its ARL heal covers it)")
			end)
		end
	},
	{
		name = "backhaul: plan() turns the captured entries into a downlink AP and a disabled uplink station",
		fn = function()
			local plan = backhaul.plan(MESH, ENTRIES, {}, {backhaul_mode = ""})
			assert_true(plan ~= nil, "a plan")
			assert_eq(plan.downlink.radio, "radio1", "downlink radio")
			assert_eq(plan.downlink.ssid, MESH.essid, "downlink ssid is the mesh essid")
			assert_eq(plan.downlink.key, MESH.psk, "downlink key is the site PSK")
			assert_eq(plan.uplink.radio, "radio1", "uplink radio")
			assert_eq(plan.uplink.ssid, MESH.essid, "the station joins the mesh essid, not its own vport name")
			assert_eq(plan.uplink.key, MESH.psk, "same PSK")
			assert_false(plan.uplink.enabled, "wired by default: the station is written disabled")
			assert_nil(plan.uplink.bssid, "no BSSID pin from the push")
			assert_eq(plan.uplink.vport, "vport-00005e005320", "the station's own name is kept for reporting")
			assert_eq(plan.uplink.devname, "ath4", "the controller's devname for the station")
			assert_eq(plan.downlink.devname, "vwire3", "and for the downlink")
		end
	},
	{
		name = "backhaul: plan() carries the push's hide_ssid to the downlink (hidden unless it says false)",
		fn = function()
			assert_true(backhaul.plan(MESH, ENTRIES, {}, {backhaul_mode = ""}).downlink.hidden,
				"hide_ssid=true stays hidden")
			local shown = {{role = "downlink", radio = "radio1", ssid = ENTRIES[1].ssid,
				psk = ENTRIES[1].psk, devname = "vwire3", hidden = false}}
			assert_false(backhaul.plan(MESH, shown, {}, {backhaul_mode = ""}).downlink.hidden,
				"hide_ssid=false beacons the SSID")
			local bare = {{role = "downlink", radio = "radio1", ssid = ENTRIES[1].ssid,
				psk = ENTRIES[1].psk, devname = "vwire3"}}
			assert_true(backhaul.plan(MESH, bare, {}, {backhaul_mode = ""}).downlink.hidden,
				"no hide_ssid in the push keeps the hidden default")
		end
	},
	{
		name = "backhaul: plan() keeps the station enabled while the device is already on its wireless uplink",
		fn = function()
			local plan = backhaul.plan(MESH, ENTRIES, {}, {backhaul_mode = "wireless"})
			assert_true(plan.uplink.enabled, "stays enabled across a push")
		end
	},
	{
		name = "backhaul: plan() is nil without an enabled mesh block, a usable PSK, or a radio for the station",
		fn = function()
			local real_popen, real_log = backhaul._popen, backhaul._log
			backhaul._popen = function() return "" end
			backhaul._log = function() end
			assert_nil(backhaul.plan(nil, ENTRIES), "no mesh block")
			local off = {status = false, essid = MESH.essid, psk = MESH.psk}
			assert_nil(backhaul.plan(off, ENTRIES), "mesh.status=disabled")
			local short = {status = true, essid = MESH.essid, psk = "short"}
			assert_nil(backhaul.plan(short, ENTRIES), "a PSK under 8 chars is not WPA2")
			assert_nil(backhaul.plan(MESH, {}), "no entries and no 5 GHz radio")
			backhaul._popen, backhaul._log = real_popen, real_log
		end
	},
	{
		name = "backhaul: a push with no mesh uplink entry builds no standby station (Allow meshing is off)",
		fn = function()
			local real_popen, real_log = backhaul._popen, backhaul._log
			backhaul._log = function() end
			backhaul._popen = function() return "wireless.radio1.band='5g'\n" end
			backhaul._no_uplink_logged = nil
			-- A wired AP: the site's mesh block, no station entry.
			assert_nil(backhaul.plan(MESH, {}, {}, {backhaul_mode = "wired"}), "nothing to write")
			-- A parent-only push (the wired root): the downlink and no station beside it.
			local only_dl = backhaul.plan(MESH, {ENTRIES[1]}, {}, {})
			assert_true(only_dl.downlink ~= nil, "the downlink")
			assert_nil(only_dl.uplink, "no station")
			-- A station the controller did send earlier does not come back
			-- once the push leaves it out.
			local st = {backhaul_mode = "wired"}
			assert_true(backhaul.plan(MESH, ENTRIES, {}, st).uplink ~= nil, "pushed: built")
			assert_eq(st.backhaul_ul.radio, "radio1", "radio remembered")
			assert_eq(st.backhaul_ul.vport, "vport-00005e005320", "vport remembered")
			assert_eq(st.backhaul_ul.devname, "ath4", "devname remembered")
			assert_nil(backhaul.plan(MESH, {}, {}, st), "left out: gone")
			-- hwmode-only radios (older OpenWrt) count as 5 GHz too.
			backhaul._popen = function() return "wireless.wifi1.hwmode='11a'\nwireless.wifi0.hwmode='11g'\n" end
			assert_eq(backhaul.mesh_radio(), "wifi1", "11a is 5 GHz")
			backhaul._popen, backhaul._log = real_popen, real_log
			backhaul._no_uplink_logged = nil
		end
	},
	{
		name = "backhaul: an AP on its mesh uplink keeps the station when a push leaves the entry out",
		fn = function()
			local real_popen, real_log = backhaul._popen, backhaul._log
			local logs = {}
			backhaul._log = function(m) logs[#logs + 1] = m end
			backhaul._popen = function() error("not needed: the radio is remembered") end
			-- Removing it would cut the only link this AP has.
			local st = {backhaul_mode = "wireless"}
			backhaul.plan(MESH, ENTRIES, {}, st)
			local plan = backhaul.plan(MESH, {}, {}, st)
			backhaul._popen, backhaul._log = real_popen, real_log
			assert_true(plan ~= nil and plan.uplink ~= nil, "the station stays")
			assert_true(plan.uplink.enabled, "and stays enabled")
			assert_eq(plan.uplink.radio, "radio1", "remembered radio")
			assert_eq(plan.uplink.ssid, MESH.essid, "joining the mesh essid")
			assert_eq(plan.uplink.key, MESH.psk, "with the mesh PSK")
			assert_eq(plan.uplink.vport, "vport-00005e005320", "remembered vport for the report")
			assert_eq(plan.uplink.devname, "ath4", "remembered devname")
			assert_true(logs[#logs]:find("kept", 1, true) ~= nil, "said so")
		end
	},
	{
		name = "backhaul: decide() is wired-first, waits DOWN_SECS on loss and UP_SECS on return",
		fn = function()
			assert_eq(backhaul.DOWN_SECS, 10, "10 s")
			assert_eq(backhaul.UP_SECS, 10, "10 s")
			local mode, since = backhaul.decide(true, "wired", nil, 100)
			assert_eq(mode, "wired", "carrier: wired")
			assert_nil(since, "nothing counted")
			mode, since = backhaul.decide(false, "wired", nil, 100)
			assert_eq(mode, "wired", "carrier just gone: still wired")
			assert_eq(since, 100, "the loss is timed from now")
			mode, since = backhaul.decide(false, "wired", since, 109)
			assert_eq(mode, "wired", "9 s: still wired")
			assert_eq(since, 100, "and still timed from the loss")
			mode, since = backhaul.decide(false, "wired", since, 110)
			assert_eq(mode, "wireless", "10 s: wireless, however many heartbeats that was")
			assert_nil(since, "nothing pending once switched")
			mode, since = backhaul.decide(false, "wireless", since, 115)
			assert_nil(since, "still no carrier while wireless: nothing pending")
			-- A flap: back for 5 s, gone again. Each failback is a commit and
			-- a wifi reload, so this must not cause one.
			mode, since = backhaul.decide(true, "wireless", since, 120)
			assert_eq(mode, "wireless", "carrier back: not yet")
			assert_eq(since, 120, "the return is timed from now")
			mode, since = backhaul.decide(true, "wireless", since, 125)
			assert_eq(mode, "wireless", "5 s up: still wireless")
			mode, since = backhaul.decide(false, "wireless", since, 126)
			assert_eq(mode, "wireless", "gone again: wireless")
			assert_nil(since, "and the hold starts over")
			mode, since = backhaul.decide(true, "wireless", since, 130)
			assert_eq(since, 130, "back again, timed afresh")
			mode, since = backhaul.decide(true, "wireless", since, 139)
			assert_eq(mode, "wireless", "9 s up: still wireless")
			mode, since = backhaul.decide(true, "wireless", since, 140)
			assert_eq(mode, "wired", "up UP_SECS: wired")
			assert_nil(since, "timer reset")
			mode, since = backhaul.decide(nil, "wireless", 100, 200)
			assert_eq(mode, "wireless", "unknown carrier: hold")
			assert_nil(since, "and do not keep counting")
			mode = backhaul.decide(nil, nil, nil, 0)
			assert_eq(mode, "wired", "nothing known: wired")
		end
	},
	{
		name = "backhaul: tick() learns the wired socket, enables the station DOWN_SECS after the carrier went and disables it when the wire is back",
		fn = function()
			local carrier = {wan = true}
			with_seams(carrier, "", function()
				local st = {backhaul_mode = "", backhaul_wired_port = ""}
				local secs = {{name = "openuf_bh_ul_radio1", radio = "radio1", ssid = MESH.essid, disabled = true}}
				local uf = fake_ufuci(secs, "phy1-sta0")
				local saves = 0
				local state_mod = {save = function() saves = saves + 1 end}
				assert_eq(backhaul.tick(st, {}, uf, fake_sysinfo("wan"), state_mod), "wired", "wired with carrier")
				assert_eq(st.backhaul_wired_port, "wan", "remembered the socket the gateway is behind")
				assert_eq(saves, 1, "persisted once")
				-- the cable goes: the gateway is no longer behind any port, carrier 0
				carrier.wan = false
				local si = fake_sysinfo(nil)
				assert_eq(backhaul.tick(st, {}, uf, si, state_mod), "wired", "first tick: patience")
				now = now + backhaul.DOWN_SECS - 1
				assert_eq(backhaul.tick(st, {}, uf, si, state_mod), "wired", "9 s on: still patience")
				assert_eq(#uf.calls, 0, "station untouched")
				now = now + 1
				assert_eq(backhaul.tick(st, {}, uf, si, state_mod), "wireless", "10 s on: wireless")
				assert_eq(uf.calls[1], true, "station enabled")
				assert_eq(st.backhaul_mode, "wireless", "mode persisted")
				-- the gateway is now behind the station netdev: that must not be taken as a wired socket
				assert_eq(backhaul.tick(st, {}, uf, fake_sysinfo("phy1-sta0"), state_mod), "wireless", "stays wireless")
				assert_eq(st.backhaul_wired_port, "wan", "the station is not a wired socket")
				-- cable back
				local seam_popen, seam_read, br = backhaul._popen, backhaul._read_file, {}
				local port = "3"   -- the station's bridge port state, as sysfs has it
				backhaul._popen = function(cmd)
					local st8 = cmd:match("^bridge link set dev phy1%-sta0 state (%d)$")
					if st8 then br[#br + 1] = st8; port = st8; return "" end
					return seam_popen(cmd)
				end
				backhaul._read_file = function(path)
					if path == "/sys/class/net/phy1-sta0/brport/state" then return port .. "\n" end
					return seam_read(path)
				end
				carrier.wan = true
				local n = #uf.calls
				assert_eq(backhaul.tick(st, {}, uf, fake_sysinfo("wan"), state_mod), "wireless",
					"cable back: held UP_SECS first")
				assert_eq(#uf.calls, n, "station untouched while the cable proves itself")
				-- Both uplinks on the same LAN with STP off loop for the whole
				-- hold (JIDU6401, 2026-11-02): the station stops forwarding now.
				assert_eq(table.concat(br, ","), "0", "station port blocked at once")
				assert_eq(backhaul.tick(st, {}, uf, fake_sysinfo("wan"), state_mod), "wireless", "still held")
				assert_eq(#br, 1, "already blocked: nothing more")
				-- a reload re-adds the port forwarding mid-hold: blocked again
				port = "3"
				backhaul.tick(st, {}, uf, fake_sysinfo("wan"), state_mod)
				assert_eq(table.concat(br, ","), "0,0", "re-blocked from what sysfs says")
				-- an unreadable carrier changes nothing
				carrier.wan = nil
				backhaul.tick(st, {}, uf, fake_sysinfo("wan"), state_mod)
				assert_eq(#br, 2, "unknown: held as it is")
				-- the plug flaps before the hold is over: the air is the uplink again
				carrier.wan = false
				assert_eq(backhaul.tick(st, {}, uf, fake_sysinfo("phy1-sta0"), state_mod), "wireless", "still wireless")
				assert_eq(br[#br], "3", "forwarding again")
				carrier.wan = true
				assert_eq(backhaul.tick(st, {}, uf, fake_sysinfo("wan"), state_mod), "wireless", "held afresh")
				assert_eq(br[#br], "0", "blocked again")
				local blocked = #br
				now = now + backhaul.UP_SECS
				assert_eq(backhaul.tick(st, {}, uf, fake_sysinfo("wan"), state_mod), "wired", "then wired")
				assert_eq(uf.calls[#uf.calls], false, "station disabled")
				assert_eq(#br, blocked, "never forwarding again on its way down")
				assert_eq(backhaul.tick(st, {}, uf, fake_sysinfo("wan"), state_mod), "wired", "stays wired")
				assert_eq(#br, blocked, "and not touched once wired")
				backhaul._popen, backhaul._read_file = seam_popen, seam_read
			end)
		end
	},
	{
		-- JIDU6401, 2026-10-28: the station came up 39 s to 98 s after the
		-- cable was pulled, because the policy only ran when an inform was
		-- due and failed informs back off. The idle loop now watches the
		-- socket, and the loop's wait is capped while a switch is under way.
		name = "backhaul: a DSA socket is watched between heartbeats and the loop's wait is capped around a switch",
		fn = function()
			local carrier = {wan = true}
			with_seams(carrier, "", function()
				local st = {backhaul_mode = "", backhaul_wired_port = ""}
				local secs = {{name = "openuf_bh_ul_radio1", radio = "radio1", ssid = MESH.essid, disabled = true}}
				local uf = fake_ufuci(secs, "phy1-sta0")
				assert_false(backhaul.watching(), "nothing to watch before a heartbeat")
				assert_false(backhaul.carrier_changed(), "and nothing changed")
				backhaul.tick(st, {}, uf, fake_sysinfo("wan"), nil)
				assert_true(backhaul.watching(), "the wired socket is watched")
				assert_nil(backhaul.wait_cap(st), "wired and steady: no cap")
				assert_false(backhaul.carrier_changed(), "link as the heartbeat saw it")
				carrier.wan = false
				assert_true(backhaul.carrier_changed(), "the cable went: wake the loop")
				local si = fake_sysinfo(nil)
				backhaul.tick(st, {}, uf, si, nil)
				assert_false(backhaul.carrier_changed(), "the heartbeat has seen it")
				assert_eq(backhaul.wait_cap(st), backhaul.DOWN_SECS, "wait no longer than the switch is due")
				now = now + 7
				assert_eq(backhaul.wait_cap(st), 3, "3 s left")
				now = now + 3
				assert_eq(backhaul.wait_cap(st), 1, "due: at least a second")
				assert_eq(backhaul.tick(st, {}, uf, si, nil), "wireless", "switched")
				assert_eq(backhaul.wait_cap(st), backhaul.FAST_RETRY_S, "just switched: retry fast")
				now = now + backhaul.SWITCH_FAST_S - 1
				assert_eq(backhaul.wait_cap(st), backhaul.FAST_RETRY_S, "still within the fast window")
				now = now + 1
				backhaul.tick(st, {}, uf, si, nil)
				assert_eq(backhaul.wait_cap(st), backhaul.GW_POLL_S, "the window is over, but no parent was found yet")
				assert_true(backhaul.watching(), "still watched while wireless")
				carrier.wan = true
				assert_true(backhaul.carrier_changed(), "the cable is back: wake the loop")
				assert_eq(backhaul.tick(st, {}, uf, fake_sysinfo("wan"), nil), "wireless", "held first")
				assert_eq(backhaul.wait_cap(st), backhaul.UP_SECS, "wait no longer than the failback is due")
				now = now + backhaul.UP_SECS
				assert_eq(backhaul.tick(st, {}, uf, fake_sysinfo("wan"), nil), "wired", "back on the wire")
				assert_eq(backhaul.wait_cap(st), backhaul.FAST_RETRY_S, "fast again after failback")
				carrier.wan = nil
				assert_false(backhaul.carrier_changed(), "an unreadable link says nothing")
			end)
		end
	},
	{
		name = "backhaul: a carrier that comes back before DOWN_SECS cancels the switch",
		fn = function()
			local carrier = {wan = true}
			with_seams(carrier, "", function()
				local st = {backhaul_mode = "", backhaul_wired_port = ""}
				local secs = {{name = "openuf_bh_ul_radio1", radio = "radio1", ssid = MESH.essid, disabled = true}}
				local uf = fake_ufuci(secs, "phy1-sta0")
				backhaul.tick(st, {}, uf, fake_sysinfo("wan"), nil)
				carrier.wan = false
				backhaul.tick(st, {}, uf, fake_sysinfo(nil), nil)
				now = now + 5
				carrier.wan = true
				assert_eq(backhaul.tick(st, {}, uf, fake_sysinfo("wan"), nil), "wired", "re-seated in 5 s")
				assert_nil(backhaul.wait_cap(st), "nothing pending")
				carrier.wan = false
				backhaul.tick(st, {}, uf, fake_sysinfo(nil), nil)
				now = now + backhaul.DOWN_SECS - 1
				assert_eq(backhaul.tick(st, {}, uf, fake_sysinfo(nil), nil), "wired",
					"the new loss is timed afresh, not from the first")
				assert_eq(#uf.calls, 0, "the station was never touched")
			end)
		end
	},
	{
		-- JIDU6401, 2026-10-29: after a config push the mesh child's 5 GHz AP
		-- (same radio as the station) was UP with carrier 0 and never beaconed.
		name = "backhaul: a silent AP on the joined station's radio gets its beacon restarted, after SILENT_TICKS",
		fn = function()
			local o = {backhaul._read_file, backhaul._popen, backhaul._log}
			local net = {
				["phy1-sta0"] = {op = "up", carrier = "1", flags = "0x1003"},
				["phy1-ap0"] = {op = "down", carrier = "0", flags = "0x1003"},     -- silent
				["phy1-ap1"] = {op = "down", flags = "0x1002"},                    -- taken down on purpose
				["phy1-ap2"] = {op = "up", carrier = "1", flags = "0x1003"},       -- fine
				["phy0-ap0"] = {op = "down", carrier = "0", flags = "0x1003"},     -- other radio
				["phy1-ap0-20"] = {op = "down", carrier = "0", flags = "0x1003"},  -- a VLAN netdev
			}
			local popens, logs = {}, {}
			local refuse = false
			backhaul._read_file = function(path)
				local dev, attr = path:match("^/sys/class/net/([^/]+)/(%w+)$")
				local d = dev and net[dev]
				if not d then return nil end
				if attr == "operstate" then return d.op .. "\n" end
				if attr == "carrier" then return d.carrier and (d.carrier .. "\n") or nil end
				if attr == "flags" then return d.flags .. "\n" end
				return nil
			end
			backhaul._popen = function(cmd)
				if cmd == "ls /sys/class/net" then
					local names = {}
					for n in pairs(net) do names[#names + 1] = n end
					table.sort(names)
					return table.concat(names, "\n") .. "\n"
				end
				popens[#popens + 1] = cmd
				if cmd:find("update_beacon", 1, true) then return refuse and "FAIL\n" or "OK\n" end
				return "OK\n"
			end
			backhaul._log = function(m) logs[#logs + 1] = m end
			backhaul._silent = {}
			local ok, err = pcall(function()
				assert_eq(backhaul.revive_silent_aps("phy1-sta0"), 0, "first silent heartbeat: wait")
				assert_eq(#popens, 0, "nothing run yet")
				assert_eq(backhaul.revive_silent_aps("phy1-sta0"), 1, "second: revived")
				assert_eq(table.concat(popens, " | "),
					"hostapd_cli -i phy1-ap0 raw STOP_AP | hostapd_cli -i phy1-ap0 update_beacon",
					"STOP_AP then update_beacon, on the silent AP alone")
				assert_true(logs[1]:find("phy1-ap0 is up with no carrier", 1, true) ~= nil, "said so: " .. logs[1])
				popens = {}
				assert_eq(backhaul.revive_silent_aps("phy1-sta0"), 0, "still silent: counted afresh")
				-- hostapd still mid-reload refuses update_beacon: try again next heartbeat.
				refuse = true
				assert_eq(backhaul.revive_silent_aps("phy1-sta0"), 1, "due again: tried")
				assert_true(logs[#logs]:find("update_beacon refused", 1, true) ~= nil, "said it was refused")
				popens = {}
				refuse = false
				assert_eq(backhaul.revive_silent_aps("phy1-sta0"), 1, "refused: retried on the very next heartbeat")
				assert_eq(#popens, 2, "STOP_AP and update_beacon again")
				net["phy1-ap0"].carrier, net["phy1-ap0"].op = "1", "up"
				assert_eq(backhaul.revive_silent_aps("phy1-sta0"), 0, "beaconing again")
				assert_nil(backhaul._silent["phy1-ap0"], "forgotten")
				-- The station not joined: an AP waiting for it is not silent.
				popens = {}
				net["phy1-ap0"].carrier, net["phy1-ap0"].op = "0", "down"
				net["phy1-sta0"].carrier, net["phy1-sta0"].op = "0", "lowerlayerdown"
				for _ = 1, 3 do backhaul.revive_silent_aps("phy1-sta0") end
				assert_eq(#popens, 0, "never while the station is not joined")
				assert_eq(backhaul.revive_silent_aps(nil), 0, "no station")
				assert_eq(backhaul.revive_silent_aps("wlan0"), 0, "not a phyN- name")
			end)
			backhaul._read_file, backhaul._popen, backhaul._log = o[1], o[2], o[3]
			backhaul._silent = {}
			if not ok then error(err, 0) end
		end
	},
	{
		name = "backhaul: tick() is a no-op on a device with no uplink station section",
		fn = function()
			with_seams({wan = false}, "", function()
				local st = {backhaul_mode = ""}
				assert_nil(backhaul.tick(st, {}, fake_ufuci({}, nil), fake_sysinfo("wan"), nil), "nothing to do")
				assert_true(st.backhaul_mode == "", "state untouched")
			end)
		end
	},
	{
		name = "backhaul: uplink_report() describes the hop only while wireless and associated",
		fn = function()
			local link = "Connected to 00:00:5e:00:53:03 (on phy1-sta0)\n\tSSID: vwire-5f3369181f7fbab5\n"
				.. "\tfreq: 5500\n\tRX: 1000 bytes (10 packets)\n\tTX: 2000 bytes (20 packets)\n"
				.. "\tsignal: -47 dBm\n\trx bitrate: 866.7 MBit/s\n\ttx bitrate: 780.0 MBit/s\n"
			with_seams({}, link, function()
				local secs = {{name = "openuf_bh_ul_radio1", radio = "radio1", ssid = MESH.essid, disabled = false}}
				local uf = fake_ufuci(secs, "phy1-sta0")
				local st = {backhaul_mode = "wireless", backhaul_parent = "00:00:5e:00:53:01"}
				local up = backhaul.uplink_report(st, {}, uf)
				assert_eq(up.type, "wireless", "type")
				-- The name get_vap_table gives the uplink VAP entry, so the
				-- controller can join the two. Lab: the netdev name matched no
				-- entry and a meshed AP was shown as wired.
				assert_eq(up.name, "openuf_bh_ul_radio1", "section name when it has no controller devname")
				secs[1].devname = "ath4"
				assert_eq(backhaul.uplink_report(st, {}, uf).name, "ath4", "the controller's devname when known")
				secs[1].devname = nil
				assert_eq(up.bssid, "00:00:5e:00:53:03", "the BSS it joined")
				assert_eq(up.uplink_mac, "00:00:5e:00:53:01", "the parent the controller named")
				assert_eq(up.channel, 100, "freq 5500 -> channel 100")
				assert_eq(up.radio, "na", "5 GHz")
				assert_eq(up.signal, -47, "signal")
				assert_eq(up.tx_rate, 780000, "kbps")
				assert_eq(up.tx_bytes, 1000, "counters from sysfs")
				assert_eq(up.essid, MESH.essid, "essid")
				assert_nil(backhaul.uplink_report({backhaul_mode = "wired"}, {}, uf), "wired: nothing")
				-- no priority-1 parent from the controller: resolve it from the sibling element
				local si = {scan_table = function() return {
					{bssid = "aa:bb:cc:dd:ee:ff", is_unifi = false},
					{bssid = "00:00:5E:00:53:03", is_unifi = true, serialno = "00:00:5e:00:53:01"},
				} end}
				local up2 = backhaul.uplink_report({backhaul_mode = "wireless", backhaul_parent = ""}, {}, uf, si)
				assert_eq(up2.uplink_mac, "00:00:5e:00:53:01", "parent from the scan table's serialno")
				local up3 = backhaul.uplink_report({backhaul_mode = "wireless", backhaul_parent = ""}, {}, uf,
					{scan_table = function() return {} end})
				assert_nil(up3.uplink_mac, "unknown parent stays absent, never guessed")
			end)
			with_seams({}, "Not connected.\n", function()
				local secs = {{name = "openuf_bh_ul_radio1", radio = "radio1", ssid = MESH.essid, disabled = false}}
				assert_nil(backhaul.uplink_report({backhaul_mode = "wireless"}, {}, fake_ufuci(secs, "phy1-sta0")),
					"not associated: nothing")
			end)
		end
	},
	{
		name = "backhaul: parent_for_bssid() names the sibling behind the BSS joined, from the RAW scan entry, before the push's parent",
		fn = function()
			-- sysinfo.scan_table's entries carry the sibling element as peer_mac;
			-- is_unifi/serialno exist only on the payload's scan_radio_table.
			local si = {scan_table = function() return {
				{bssid = "aa:bb:cc:dd:ee:ff"},
				{bssid = "02:00:5E:00:53:03", peer_mac = "00:00:5E:00:53:01"},
			} end}
			assert_eq(backhaul.parent_for_bssid({backhaul_parent = ""}, "02:00:5e:00:53:03", "phy1-sta0", si),
				"00:00:5e:00:53:01", "the raw entry's peer_mac, case-insensitively on both sides")
			assert_eq(backhaul.parent_for_bssid({backhaul_parent = "11:22:33:44:55:66"}, "02:00:5e:00:53:03", "phy1-sta0", si),
				"00:00:5e:00:53:01", "the BSS actually joined beats the parent the last push named")
			-- Payload-shaped entries still work (is_unifi + serialno).
			local si2 = {scan_table = function() return {
				{bssid = "02:00:5e:00:53:03", is_unifi = true, serialno = "00:00:5e:00:53:01"},
			} end}
			assert_eq(backhaul.parent_for_bssid({}, "02:00:5e:00:53:03", "phy1-sta0", si2), "00:00:5e:00:53:01", "decoded shape too")
			-- The push's parent is the fallback, never the first word.
			assert_eq(backhaul.parent_for_bssid({backhaul_parent = "11:22:33:44:55:66"}, "aa:bb:cc:dd:ee:ff", "phy1-sta0", si),
				"11:22:33:44:55:66", "a BSS with no sibling element: the push's parent")
			assert_eq(backhaul.parent_for_bssid({backhaul_parent = "11:22:33:44:55:66"}, "02:00:5e:00:53:03", nil, si),
				"11:22:33:44:55:66", "no interface to scan from: the push's parent")
			assert_nil(backhaul.parent_for_bssid({backhaul_parent = ""}, "aa:bb:cc:dd:ee:ff", "phy1-sta0", si), "neither: unknown, never a guess")
			assert_nil(backhaul.parent_for_bssid({backhaul_parent = ""}, "02:00:5e:00:53:03", nil, si), "no interface and no push: unknown")
		end
	},
	{
		name = "backhaul: child_serialno() names the one sibling AP learnt behind a downlink station's netdev",
		fn = function()
			local scans = {{name = "radio1", scan_table = {
				{bssid = "aa:bb:cc:dd:ee:01", is_unifi = false},
				{bssid = "00:00:5e:00:53:21", is_unifi = true, serialno = "00:00:5E:00:53:20"},
				{bssid = "11:22:33:44:55:66", is_unifi = true, serialno = "11:22:33:44:55:60"},
			}}}
			local fdb = {["00:00:5e:00:53:20"] = "phy1-ap1.sta1", ["00:00:5e:00:53:15"] = "phy1-ap1.sta1",
				["02:00:5e:00:53:22"] = "phy1-ap1.sta1", ["02:00:5e:00:53:14"] = "phy1-ap0"}
			local si = {lan_bridge = function() return "br-lan" end, bridge_fdb_ports = function() return fdb end}
			assert_eq(backhaul.child_serialno("phy1-ap1.sta1", scans, {}, si), "00:00:5e:00:53:20",
				"the sibling whose identity MAC sits behind the station's netdev, lower-cased")
			assert_nil(backhaul.child_serialno("phy1-ap0", scans, {}, si), "a user VAP netdev: no sibling behind it")
			assert_nil(backhaul.child_serialno("phy1-ap1.sta1", {}, {}, si), "no siblings known: nothing")
			fdb["11:22:33:44:55:60"] = "phy1-ap1.sta1"
			assert_nil(backhaul.child_serialno("phy1-ap1.sta1", scans, {}, si), "two siblings behind one netdev (multi-hop): refuse to guess")
		end
	},
	{
		name = "backhaul: lan_bridge() follows a swconfig trunk to the bridge its LAN sub-device sits in",
		fn = function()
			local si = fake_swsysinfo({up = {}})
			assert_eq(backhaul.lan_bridge(SWCFG, si), "br-lan", "eth0 has no master; eth0.1 does")
			local cfg = {net = {lan_cpueth = "eth0", lan_vlanid = 2}}
			assert_nil(backhaul.lan_bridge(cfg, si), "the LAN's VLAN id decides which sub-device")
			local dsa = {lan_bridge = function(i) return i == "br-lan" and "br-lan" or nil end}
			assert_eq(backhaul.lan_bridge({net = {lan_cpueth = "br-lan"}}, dsa), "br-lan", "DSA: the bridge itself")
			assert_nil(backhaul.lan_bridge({net = {}}, dsa), "nothing named: nothing")
		end
	},
	{
		name = "backhaul: tick() on swconfig follows the socket's switch link, not the CPU trunk's always-up carrier",
		fn = function()
			local files = {}
			local dirs = {
				["/sys/class/net"] = "br-lan\nbr-openuf20\neth0\neth0.1\neth0.20\nbr-lan.20\nphy0-ap0\nphy0-sta0\n",
				["/sys/class/net/br-lan/brif"] = "eth0.1\nphy0-ap0\nphy0-sta0\n",
				["/sys/class/net/br-openuf20/brif"] = "eth0.20\nbr-lan.20\nphy0-ap1\n",
			}
			with_sw_seams(files, dirs, function(rec)
				local sw = {gw = 3, up = {[0] = true, [3] = true, [5] = false}, fdb_port = "eth0.1"}
				local si = fake_swsysinfo(sw)
				local st = {backhaul_mode = ""}
				local secs = {{name = "openuf_bh_ul_radio0", radio = "radio0", ssid = MESH.essid, disabled = true}}
				local uf = fake_ufuci(secs, "phy0-sta0")
				assert_eq(backhaul.tick(st, SWCFG, uf, si, nil), "wired", "socket 3 has link")
				assert_eq(st.backhaul_wired_phys, 3, "remembered the switch port the ARL has the gateway on")
				assert_nil(st.backhaul_wired_port, "not the CPU trunk's sub-device")
				assert_eq(sw.fdb_calls or 0, 0, "no bridge FDB dump: this board has no socket of its own outside the switch")
				-- The cable goes. The driver flushes the port's ARL entries; eth0.1 stays up.
				sw.gw, sw.up[3] = nil, false
				assert_eq(backhaul.tick(st, SWCFG, uf, si, nil), "wired", "first tick: patience")
				assert_eq(#uf.calls, 0, "station untouched")
				assert_false(backhaul.watching(), "a switch port is not watched between heartbeats")
				now = now + backhaul.DOWN_SECS
				assert_eq(backhaul.tick(st, SWCFG, uf, si, nil), "wireless", "10 s on: wireless")
				assert_eq(uf.calls[1], true, "station enabled")
				assert_eq(st.backhaul_wired_phys, 3, "the socket is still remembered")
				-- The switch forgot the gateway by itself; the bridges did not:
				-- every wired port of br-lan and of the VLAN bridge is flushed,
				-- no wireless one.
				assert_eq(count(rec.writes, "^/sys/class/net/eth0%.1/brport/flush=1$"), 1, "eth0.1 flushed")
				assert_eq(count(rec.writes, "^/sys/class/net/eth0%.20/brport/flush=1$"), 1, "eth0.20 flushed")
				assert_eq(count(rec.writes, "^/sys/class/net/br%-lan%.20/brport/flush=1$"), 1, "br-lan.20 flushed")
				assert_eq(count(rec.writes, "phy0%-"), 0, "wireless ports keep theirs")
				-- On the air the ARL has the gateway on the CPU port (flooded in
				-- from br-lan): not a socket, nothing changes.
				sw.gw = 0
				assert_eq(backhaul.tick(st, SWCFG, uf, si, nil), "wireless", "stays wireless")
				assert_eq(st.backhaul_wired_phys, 3, "the CPU port is never taken for the socket")
				assert_eq(count(rec.cmds, "flush_arl_table"), 0, "no ARL flush while wireless")
				-- Cable back in socket 3, the station still up: the ARL still says
				-- CPU port. Wired once the link has held UP_SECS, and that stale
				-- entry is flushed.
				sw.up[3] = true
				assert_eq(backhaul.tick(st, SWCFG, uf, si, nil), "wireless", "held first")
				assert_eq(count(rec.cmds, "flush_arl_table"), 0, "nothing flushed yet")
				now = now + backhaul.UP_SECS
				assert_eq(backhaul.tick(st, SWCFG, uf, si, nil), "wired", "then wired")
				assert_eq(uf.calls[#uf.calls], false, "station disabled")
				assert_eq(count(rec.cmds, "^swconfig dev switch0 set flush_arl_table"), 1,
					"the switch's address table flushed: the gateway sat on the CPU port")
				backhaul.tick(st, SWCFG, uf, si, nil)
				assert_eq(count(rec.cmds, "flush_arl_table"), 2, "and again while it still does")
				sw.gw = 3
				backhaul.tick(st, SWCFG, uf, si, nil)
				assert_eq(count(rec.cmds, "flush_arl_table"), 2, "not once the gateway is behind the socket")
				-- Past the window a CPU-port entry is left alone: a board with two
				-- CPU ports lists the gateway there legitimately.
				sw.gw = 0
				for _ = 1, 4 do backhaul.tick(st, SWCFG, uf, si, nil) end
				assert_eq(count(rec.cmds, "flush_arl_table"), 2, "only in the heartbeats right after the switch")
				sw.gw = 3
				-- A cable moved to the other socket is followed, as on DSA.
				sw.gw, sw.up[5] = 5, true
				backhaul.tick(st, SWCFG, uf, si, nil)
				assert_eq(st.backhaul_wired_phys, 5, "socket 5 now")
			end)
		end
	},
	{
		name = "backhaul: tick() on swconfig holds when the switch cannot be read",
		fn = function()
			with_sw_seams({}, {}, function()
				local si = fake_swsysinfo({up = {}})   -- no ports: swconfig missing
				local st = {backhaul_mode = "wired", backhaul_wired_phys = 3}
				local secs = {{name = "openuf_bh_ul_radio0", radio = "radio0", ssid = MESH.essid, disabled = true}}
				local uf = fake_ufuci(secs, "phy0-sta0")
				for _ = 1, 4 do backhaul.tick(st, SWCFG, uf, si, nil) end
				assert_eq(st.backhaul_mode, "wired", "unknown link is not a lost link")
				assert_eq(#uf.calls, 0, "station untouched")
			end)
		end
	},
	{
		name = "backhaul: tick() on swconfig asks the bridge only about a socket that is a netdev of its own",
		fn = function()
			-- TL-WDR3500 shape: four switch sockets and a WAN PHY outside the switch.
			local cfg = {
				net  = {lan_cpueth = "eth0", ports = {{idx = 1, swport = "lan1"}, {idx = 5, ifname = "eth1"}}},
				vlan = {device = "switch0", cpu_lan = 0, cpu_wan = 0, ports = {lan1 = 1}},
			}
			local files = {["/sys/class/net/eth1/operstate"] = "up\n"}
			with_sw_seams(files, {}, function()
				local sw = {gw = 0, up = {[0] = true, [1] = false}, fdb_port = "eth1"}
				local si = fake_swsysinfo(sw)
				local st = {backhaul_mode = ""}
				local secs = {{name = "openuf_bh_ul_radio0", radio = "radio0", ssid = MESH.essid, disabled = true}}
				local uf = fake_ufuci(secs, "phy0-sta0")
				assert_eq(backhaul.tick(st, cfg, uf, si, nil), "wired", "eth1 has carrier")
				assert_eq(st.backhaul_wired_port, "eth1", "the own-PHY socket, from the bridge")
				assert_nil(st.backhaul_wired_phys, "no switch port")
				-- The CPU trunk's sub-device is never a socket.
				local st2 = {backhaul_mode = ""}
				sw.fdb_port = "eth0.1"
				backhaul.tick(st2, cfg, uf, si, nil)
				assert_nil(st2.backhaul_wired_port, "eth0.1 refused")
				-- Gateway behind switch socket 1 now: the switch wins, the netdev is forgotten.
				sw.gw, sw.up[1] = 1, true
				backhaul.tick(st, cfg, uf, si, nil)
				assert_eq(st.backhaul_wired_phys, 1, "switch socket")
				assert_nil(st.backhaul_wired_port, "one remembered uplink at a time")
			end)
		end
	},
	{
		name = "backhaul: child_serialno() finds a swconfig parent's LAN bridge through the trunk's sub-device",
		fn = function()
			local scans = {{name = "radio0", scan_table = {
				{bssid = "00:00:5e:00:53:21", is_unifi = true, serialno = "00:00:5e:00:53:20"},
			}}}
			local si = fake_swsysinfo({up = {}})
			si.bridge_fdb_ports = function(br)
				assert_eq(br, "br-lan", "asked of the LAN bridge")
				return {["00:00:5e:00:53:20"] = "phy0-ap1.sta1"}
			end
			assert_eq(backhaul.child_serialno("phy0-ap1.sta1", scans, SWCFG, si), "00:00:5e:00:53:20",
				"the child behind the WDS netdev")
		end
	},
	-- ── Multi-hop ────────────────────────────────────────────────────────────
	{
		name = "backhaul: learn() files a downlink whose ancestors include this AP as a descendant",
		fn = function()
			backhaul._dirty = false
			local st = {mac = "AA:00:00:00:00:0B"}
			local got = backhaul.learn(st, {
				-- the wired root A
				{bssid = "02:00:00:00:0a:01", peer_mac = "aa:00:00:00:00:0a",
					peer_mesh = {rooted = true, ancestors = {}}},
				-- C, B's child: its chain runs through B
				{bssid = "02:00:00:00:0c:01", peer_mac = "aa:00:00:00:00:0c",
					peer_mesh = {rooted = true, sta = "02:00:00:00:0c:99", ancestors = {"aa:00:00:00:00:0b", "aa:00:00:00:00:0a"}}},
				-- D, C's child: B two levels up
				{bssid = "02:00:00:00:0d:01", peer_mac = "aa:00:00:00:00:0d",
					peer_mesh = {rooted = true, ancestors = {"aa:00:00:00:00:0c", "aa:00:00:00:00:0b", "aa:00:00:00:00:0a"}}},
				-- an ordinary neighbour with no element
				{bssid = "02:00:00:00:ee:01"},
			})
			assert_eq(got["02:00:00:00:0a:01"].desc, false, "the root is not a descendant")
			assert_eq(st.backhaul_seen["02:00:00:00:0c:01"].desc, true, "a child is")
			assert_eq(st.backhaul_seen["02:00:00:00:0d:01"].desc, true, "and a grandchild")
			assert_eq(st.backhaul_seen["02:00:00:00:0c:01"].sta, "02:00:00:00:0c:99", "the child's station kept")
			assert_eq(st.backhaul_seen["02:00:00:00:ee:01"], nil, "no element, nothing learnt")
			assert_true(backhaul._dirty, "worth saving")
			backhaul._dirty = false
			backhaul.learn(st, {{bssid = "02:00:00:00:0a:01", peer_mac = "aa:00:00:00:00:0a",
				peer_mesh = {rooted = true, ancestors = {}}}})
			assert_false(backhaul._dirty, "the same again is not saved again")
		end
	},
	{
		name = "backhaul: learn() forgets a downlink not heard for a week",
		fn = function()
			local now = 1000000
			local orig = backhaul._time
			backhaul._time = function() return now end
			local st = {mac = "aa:00:00:00:00:0b", backhaul_seen = {
				["02:00:00:00:0c:01"] = {id = "aa:00:00:00:00:0c", desc = true, t = now - 8 * 86400},
				["02:00:00:00:0a:01"] = {id = "aa:00:00:00:00:0a", t = now - 3600},
			}}
			backhaul.learn(st, {})
			backhaul._time = orig
			assert_eq(st.backhaul_seen["02:00:00:00:0c:01"], nil, "a week old: gone")
			assert_true(st.backhaul_seen["02:00:00:00:0a:01"] ~= nil, "an hour old: kept")
		end
	},
	{
		name = "backhaul: station_lists() pins the controller's parent unless it is a descendant, and blacklists descendants",
		fn = function()
			local st = {backhaul_parent = "aa:00:00:00:00:0a", backhaul_seen = {
				["02:00:00:00:0a:02"] = {id = "aa:00:00:00:00:0a"},
				["02:00:00:00:0a:01"] = {id = "aa:00:00:00:00:0a"},
				["02:00:00:00:0c:01"] = {id = "aa:00:00:00:00:0c", desc = true},
				["02:00:00:00:0e:01"] = {id = "aa:00:00:00:00:0e"},
			}}
			local l = backhaul.station_lists(st)
			assert_eq(l.bssid, "02:00:00:00:0a:01", "the parent's first downlink")
			assert_eq(table.concat(l.blacklist, " "), "02:00:00:00:0c:01", "only the descendant")
			assert_eq(backhaul.station_lists(st, true).bssid, nil, "drop_pin")
			st.backhaul_parent = "aa:00:00:00:00:0c"
			assert_eq(backhaul.station_lists(st).bssid, nil, "a descendant is never pinned, even if chosen")
		end
	},
	{
		name = "backhaul: tick() enables the station with the pin and the blacklist in one go",
		fn = function()
			with_seams({wan = false}, "", function()
				local st = {mac = "aa:00:00:00:00:0b", backhaul_mode = "wired", backhaul_wired_port = "wan",
					backhaul_parent = "aa:00:00:00:00:0a", backhaul_seen = {
						["02:00:00:00:0a:01"] = {id = "aa:00:00:00:00:0a"},
						["02:00:00:00:0c:01"] = {id = "aa:00:00:00:00:0c", desc = true}}}
				local secs = {{name = "openuf_bh_ul_radio1", radio = "radio1", ssid = MESH.essid, disabled = true}}
				local uf = fake_ufuci(secs, nil)
				local got
				function uf.backhaul_set_uplink_enabled(enabled, lists)
					got = {enabled = enabled, lists = lists}
					return true
				end
				backhaul.tick(st, {}, uf, fake_sysinfo(nil), nil)
				now = now + backhaul.DOWN_SECS
				assert_eq(backhaul.tick(st, {}, uf, fake_sysinfo(nil), nil), "wireless", "wireless")
				assert_eq(got.enabled, true, "enabled")
				assert_eq(got.lists.bssid, "02:00:00:00:0a:01", "pinned to the chosen parent")
				assert_eq(got.lists.blacklist[1], "02:00:00:00:0c:01", "its child blacklisted")
				assert_eq(st.backhaul_pin, "02:00:00:00:0a:01", "remembered for the next push")
				assert_eq(st.backhaul_blacklist, "02:00:00:00:0c:01", "likewise")
			end)
		end
	},
	{
		name = "backhaul: multihop_tick() leaves a descendant's downlink it finds itself joined to",
		fn = function()
			local orig_popen, orig_log = backhaul._popen, backhaul._log
			local logs = {}
			backhaul._log = function(m) logs[#logs + 1] = m end
			backhaul._popen = function(cmd)
				if cmd:find(" info$") then return "Interface phy1-sta0\n\taddr 02:00:00:00:0b:99\n" end
				if cmd:find(" link$") then return "Connected to 02:00:00:00:0c:01 (on phy1-sta0)\n" end
				return ""
			end
			local st = {mac = "aa:00:00:00:00:0b", backhaul_seen = {}}
			local written
			local uf = {backhaul_set_uplink_lists = function(l) written = l; return true end}
			local si = {scan_table = function() return {
				{bssid = "02:00:00:00:0c:01", peer_mac = "aa:00:00:00:00:0c",
					peer_mesh = {rooted = true, ancestors = {"aa:00:00:00:00:0b"}}}} end}
			local ok, err = pcall(backhaul.multihop_tick, st, uf, si, "wireless", "phy1-sta0")
			backhaul._popen, backhaul._log = orig_popen, orig_log
			assert_true(ok, tostring(err))
			assert_true(written ~= nil, "lists rewritten")
			assert_eq(written.blacklist[1], "02:00:00:00:0c:01", "the descendant's downlink banned")
			assert_true(logs[1]:find("loop", 1, true) ~= nil, "says why")
		end
	},
	{
		name = "backhaul: multihop_tick() drops an unreachable parent pin after PIN_GIVEUP heartbeats",
		fn = function()
			local orig_popen, orig_log = backhaul._popen, backhaul._log
			backhaul._log = function() end
			backhaul._popen = function(cmd)
				if cmd:find(" link$") then return "Not connected.\n" end
				return ""
			end
			backhaul._unjoined = 0
			local st = {mac = "aa:00:00:00:00:0b", backhaul_parent = "aa:00:00:00:00:0a",
				backhaul_pin = "02:00:00:00:0a:01",
				backhaul_seen = {["02:00:00:00:0a:01"] = {id = "aa:00:00:00:00:0a", t = os.time()}}}
			local writes = {}
			local uf = {backhaul_set_uplink_lists = function(l) writes[#writes + 1] = l; return true end}
			for _ = 1, backhaul.PIN_GIVEUP - 1 do backhaul.multihop_tick(st, uf, {}, "wireless", "phy1-sta0") end
			local before = #writes
			backhaul.multihop_tick(st, uf, {}, "wireless", "phy1-sta0")
			backhaul._popen, backhaul._log = orig_popen, orig_log
			assert_eq(before, 0, "the pin is kept while there is still hope")
			assert_eq(#writes, 1, "then rewritten once")
			assert_eq(writes[1].bssid, nil, "without the pin")
			assert_eq(st.backhaul_pin, nil, "and remembered so")
		end
	},
	{
		name = "backhaul: a station switch that fails keeps the mode and is retried on the next tick",
		fn = function()
			local carrier = {wan = true}
			with_seams(carrier, "", function()
				local st = {backhaul_mode = "", backhaul_wired_port = ""}
				local secs = {{name = "openuf_bh_ul_radio1", radio = "radio1", ssid = MESH.essid, disabled = true}}
				local uf = fake_ufuci(secs, "phy1-sta0")
				local tries = 0
				uf.backhaul_set_uplink_enabled = function() tries = tries + 1; error("uci: boom") end
				backhaul.tick(st, {}, uf, fake_sysinfo("wan"), nil)
				carrier.wan = false
				local si = fake_sysinfo(nil)
				backhaul.tick(st, {}, uf, si, nil)
				now = now + backhaul.DOWN_SECS
				assert_eq(backhaul.tick(st, {}, uf, si, nil), "wired", "the switch failed: still wired")
				assert_eq(tries, 1, "it was tried")
				assert_neq(st.backhaul_mode, "wireless", "and no wireless mode recorded for plan() to act on")
				now = now + 1
				backhaul.tick(st, {}, uf, si, nil)
				assert_eq(tries, 2, "retried at once, not after another DOWN_SECS")
			end)
		end
	},
	{
		name = "backhaul: with no wired socket ever learnt, the station still comes up after NO_SOCKET_SECS",
		fn = function()
			with_seams({}, "", function()
				-- Booted without the cable: the bridge has the gateway behind no port.
				local st = {backhaul_mode = ""}
				local secs = {{name = "openuf_bh_ul_radio1", radio = "radio1", ssid = MESH.essid, disabled = true}}
				local uf = fake_ufuci(secs, "phy1-sta0")
				local si = fake_sysinfo(nil)
				assert_eq(backhaul.tick(st, {}, uf, si, nil), "wired", "patience after boot")
				now = now + backhaul.NO_SOCKET_SECS - 1
				assert_eq(backhaul.tick(st, {}, uf, si, nil), "wired", "still nothing concluded")
				assert_eq(#uf.calls, 0, "station untouched")
				now = now + 1
				backhaul.tick(st, {}, uf, si, nil)
				now = now + backhaul.DOWN_SECS
				assert_eq(backhaul.tick(st, {}, uf, si, nil), "wireless", "then the usual DOWN_SECS")
				assert_eq(uf.calls[1], true, "station enabled")
				-- A board whose lookup cannot run says nothing: hold.
				reset_policy()
				local st2 = {backhaul_mode = ""}
				local uf2 = fake_ufuci({{name = "openuf_bh_ul_radio1", radio = "radio1", disabled = true}}, "phy1-sta0")
				backhaul.tick(st2, {}, uf2, {lan_bridge = function() return "br-lan" end}, nil)
				now = now + backhaul.NO_SOCKET_SECS + backhaul.DOWN_SECS
				assert_eq(backhaul.tick(st2, {}, uf2, {lan_bridge = function() return "br-lan" end}, nil),
					"wired", "no lookup: hold")
			end)
		end
	},
	{
		name = "backhaul: a push with no mesh uplink says once that this AP will not fail over, and again after an entry came and went",
		fn = function()
			local orig_popen, orig_log = backhaul._popen, backhaul._log
			local logs = {}
			backhaul._log = function(m) logs[#logs + 1] = m end
			backhaul._popen = function() return "wireless.radio1.band='5g'\n" end
			backhaul._no_uplink_logged = nil
			local function said()
				local n = 0
				for _, m in ipairs(logs) do if m:find("will not fail over", 1, true) then n = n + 1 end end
				return n
			end
			local ok, err = pcall(function()
				local st = {}
				backhaul.plan(MESH, {}, {}, st)
				backhaul.plan(MESH, {}, {}, st)
				assert_eq(said(), 1, "one line for two pushes")
				backhaul.plan(MESH, ENTRIES, {}, st)
				backhaul.plan(MESH, {}, {}, st)
				assert_eq(said(), 2, "said again when the entry went away again")
			end)
			backhaul._popen, backhaul._log = orig_popen, orig_log
			backhaul._no_uplink_logged = nil
			assert_true(ok, tostring(err))
		end
	},
	{
		name = "backhaul: meshing switched off resets a persisted wireless mode",
		fn = function()
			with_seams({}, "", function()
				local st = {backhaul_mode = "wireless"}
				local saved = 0
				backhaul.tick(st, {}, fake_ufuci({}, nil), fake_sysinfo(nil),
					{save = function() saved = saved + 1 end})
				assert_eq(st.backhaul_mode, "wired", "no station: not on it either")
				assert_eq(saved, 1, "and persisted, so the next push's plan() writes it disabled")
				local plan = backhaul.plan(MESH, ENTRIES, {}, st)
				assert_false(plan.uplink.enabled, "plan(): station disabled")
			end)
		end
	},
	{
		name = "backhaul: multihop_tick() re-pins while joined when the controller names a new parent",
		fn = function()
			local orig_popen, orig_log = backhaul._popen, backhaul._log
			backhaul._log = function() end
			backhaul._popen = function(cmd)
				if cmd:find(" info$") then return "\taddr 02:00:00:00:0b:99\n" end
				if cmd:find(" link$") then return "Connected to 02:00:00:00:0a:01 (on phy1-sta0)\n" end
				return ""
			end
			-- Joined to A; the controller's latest push names D as the parent.
			local st = {mac = "aa:00:00:00:00:0b", backhaul_parent = "aa:00:00:00:00:0d",
				backhaul_pin = "02:00:00:00:0a:01",
				backhaul_seen = {
					["02:00:00:00:0a:01"] = {id = "aa:00:00:00:00:0a", t = os.time()},
					["02:00:00:00:0d:01"] = {id = "aa:00:00:00:00:0d", t = os.time()}}}
			local writes = {}
			local uf = {backhaul_set_uplink_lists = function(l) writes[#writes + 1] = l; return true end}
			local si = {scan_table = function() return {
				{bssid = "02:00:00:00:0a:01", peer_mac = "aa:00:00:00:00:0a",
					peer_mesh = {rooted = true, ancestors = {}}},
				{bssid = "02:00:00:00:0d:01", peer_mac = "aa:00:00:00:00:0d",
					peer_mesh = {rooted = true, ancestors = {}}}} end}
			local ok, err = pcall(backhaul.multihop_tick, st, uf, si, "wireless", "phy1-sta0")
			local again = ok and pcall(backhaul.multihop_tick, st, uf, si, "wireless", "phy1-sta0")
			backhaul._popen, backhaul._log = orig_popen, orig_log
			assert_true(ok and again, tostring(err))
			assert_eq(#writes, 1, "the station's lists rewritten once")
			assert_eq(writes[1].bssid, "02:00:00:00:0d:01", "pinned to the controller's parent")
			assert_eq(st.backhaul_pin, "02:00:00:00:0d:01", "and remembered")
		end
	},
	{
		name = "backhaul: multihop_tick() records the downlink's element only once its write went through",
		fn = function()
			local orig_log = backhaul._log
			backhaul._log = function() end
			local sysinfo = dofile("openuf/sysinfo.lua")
			local si = {peer_ie_hex = sysinfo.peer_ie_hex, peer_path_ie_hex = sysinfo.peer_path_ie_hex}
			local tries = 0
			local uf = {backhaul_set_downlink_ie = function()
				tries = tries + 1
				if tries == 1 then error("hostapd_cli: boom") end
				return true
			end}
			local st = {mac = "aa:00:00:00:00:0b"}
			backhaul.multihop_tick(st, uf, si, "wired", nil)
			local after_fail = st.backhaul_ie
			backhaul.multihop_tick(st, uf, si, "wired", nil)
			backhaul._log = orig_log
			assert_nil(after_fail, "not recorded after the failed write")
			assert_eq(tries, 2, "so the next tick tries again")
			assert_not_nil(st.backhaul_ie, "and records it once it went through")
		end
	},
	{
		name = "backhaul: multihop_tick() keeps the downlink's element current without a reload",
		fn = function()
			local orig_popen = backhaul._popen
			backhaul._popen = function(cmd)
				if cmd:find(" info$") then return "\taddr 02:00:00:00:0b:99\n" end
				if cmd:find(" link$") then return "Connected to 02:00:00:00:0a:01 (on phy1-sta0)\n" end
				return ""
			end
			local sysinfo = dofile("openuf/sysinfo.lua")
			local si = {
				peer_ie_hex = sysinfo.peer_ie_hex, peer_path_ie_hex = sysinfo.peer_path_ie_hex,
				scan_table = function() return {
					{bssid = "02:00:00:00:0a:01", peer_mac = "aa:00:00:00:00:0a",
						peer_mesh = {rooted = true, ancestors = {}}}} end,
			}
			local set, pushed = {}, {}
			local uf = {backhaul_set_downlink_ie = function(h) set[#set + 1] = h; return true end,
				backhaul_push_downlink_ie = function(h) pushed[#pushed + 1] = h; return true end,
				backhaul_set_uplink_lists = function() return false end}
			local st = {mac = "aa:00:00:00:00:0b"}
			local orig_ticks = backhaul.IE_REASSERT_TICKS
			backhaul.IE_REASSERT_TICKS = 2
			backhaul._ie_ticks = 0
			backhaul.multihop_tick(st, uf, si, "wired", nil)
			assert_eq(st.backhaul_ie, sysinfo.peer_path_ie_hex("aa:00:00:00:00:0b", true, nil, {}), "wired: rooted, no ancestors")
			assert_eq(set[1], sysinfo.peer_ie_hex("aa:00:00:00:00:0b") .. st.backhaul_ie, "version 1 kept in front")
			assert_eq(#pushed, 0, "just written: no second push in the same heartbeat")
			backhaul.multihop_tick(st, uf, si, "wired", nil)
			assert_eq(#set, 1, "unchanged: not written again")
			assert_eq(#pushed, 0, "not re-handed before IE_REASSERT_TICKS heartbeats")
			-- A mesh child's beacon kept its old ancestors for 6+ min while
			-- state and UCI held the new ones (JIDU6401, 2026-11-02): the
			-- running hostapd gets the element again every few heartbeats.
			backhaul.multihop_tick(st, uf, si, "wired", nil)
			backhaul.IE_REASSERT_TICKS = orig_ticks
			assert_eq(pushed[1], set[1], "unchanged: re-handed to hostapd")
			assert_eq(#pushed, 1, "once")
			backhaul.multihop_tick(st, uf, si, "wireless", "phy1-sta0")
			backhaul._popen = orig_popen
			assert_eq(st.backhaul_ie, sysinfo.peer_path_ie_hex("aa:00:00:00:00:0b", true,
				"02:00:00:00:0b:99", {"aa:00:00:00:00:0a"}), "on the air: the parent in front, own station named")
			assert_eq(#set, 2, "handed over once more")
		end
	},
	{
		name = "backhaul: multihop_tick() leaves a descendant's downlink outright when the lists did not change",
		fn = function()
			-- A live list update leaves the joined BSS only when it is newly
			-- ignored; joined to a descendant already on the blacklist, the
			-- station must be told to leave (it was a `wifi reload` before).
			local orig_popen = backhaul._popen
			backhaul._popen = function(cmd)
				if cmd:find(" info$") then return "addr 02:00:00:00:0b:99\n" end
				if cmd:find(" link$") then return "Connected to 02:00:00:00:0c:01 (on phy1-sta0)\n" end
				return ""
			end
			local sysinfo = dofile("openuf/sysinfo.lua")
			local si = {
				peer_ie_hex = sysinfo.peer_ie_hex, peer_path_ie_hex = sysinfo.peer_path_ie_hex,
				scan_table = function() return {
					{bssid = "02:00:00:00:0c:01", peer_mac = "aa:00:00:00:00:0c",
						peer_mesh = {rooted = true, ancestors = {"aa:00:00:00:00:0b"}}}} end,
			}
			local left, lists = 0, 0
			local uf = {backhaul_set_downlink_ie = function() return true end,
				backhaul_set_uplink_lists = function() lists = lists + 1; return true end,
				backhaul_station_leave = function() left = left + 1; return true end}
			local st = {mac = "aa:00:00:00:00:0b"}
			backhaul.multihop_tick(st, uf, si, "wireless", "phy1-sta0")
			assert_eq(lists, 1, "the descendant blacklisted")
			assert_eq(left, 0, "a changed list does the leaving itself")
			backhaul.multihop_tick(st, uf, si, "wireless", "phy1-sta0")
			backhaul._popen = orig_popen
			assert_eq(lists, 1, "same lists: not written again")
			assert_eq(left, 1, "still on the descendant: told to leave")
		end
	},
	{
		name = "backhaul: wired_below() names the hosts cabled below this AP, never its uplink side or the air",
		fn = function()
			local si = {
				lan_bridge = function() return "br-lan" end,
				bridge_fdb_ports = function() return {
					["aa:00:00:00:00:01"] = "wan",            -- the gateway: the uplink side
					["AA:00:00:00:00:0B"] = "lan2",           -- a sibling AP cabled below
					["aa:00:00:00:00:0c"] = "phy1-ap1.sta1",  -- a mesh child: the air
					["aa:00:00:00:00:0d"] = "phy1-sta0",      -- behind this AP's own station
					["aa:00:00:00:00:0e"] = "phy0-ap0",       -- a WiFi client
				} end,
			}
			local below = backhaul.wired_below({}, si, {backhaul_wired_port = "wan"}, "phy1-sta0")
			assert_true(below["aa:00:00:00:00:0b"], "the AP behind lan2, lowercased")
			local n = 0
			for _ in pairs(below) do n = n + 1 end
			assert_eq(n, 1, "and nothing else")
			assert_nil(backhaul.wired_below({}, si, {}, "phy1-sta0"), "no uplink socket learnt: cannot tell")
			assert_nil(backhaul.wired_below(SWCFG, si, {backhaul_wired_port = "wan"}, nil),
				"swconfig: every socket is the CPU trunk to the bridge")
		end
	},
	{
		name = "backhaul: multihop_tick() treats a downlink of an AP cabled below as a descendant and leaves it",
		fn = function()
			-- main LAN -> A -> B by cable, A's cable pulled: B's downlink is a
			-- wired root with no ancestors, A joined it and both forwarded
			-- 40-55k frames/s until A's cable came back (JIDU6401, 2026-11-02).
			local orig_popen = backhaul._popen
			backhaul._popen = function(cmd)
				if cmd:find(" info$") then return "addr 02:00:00:00:0a:99\n" end
				if cmd:find(" link$") then return "Connected to 02:00:00:00:0b:01 (on phy1-sta0)\n" end
				return ""
			end
			local sysinfo = dofile("openuf/sysinfo.lua")
			local si = {
				peer_ie_hex = sysinfo.peer_ie_hex, peer_path_ie_hex = sysinfo.peer_path_ie_hex,
				scan_table = function() return {
					{bssid = "02:00:00:00:0b:01", peer_mac = "aa:00:00:00:00:0b",
						peer_mesh = {rooted = true, ancestors = {}}}} end,
			}
			local written
			local uf = {backhaul_set_downlink_ie = function() return true end,
				backhaul_set_uplink_lists = function(l) written = l; return true end}
			local st = {mac = "aa:00:00:00:00:0a"}
			backhaul.multihop_tick(st, uf, si, "wireless", "phy1-sta0", {["aa:00:00:00:00:0b"] = true})
			backhaul._popen = orig_popen
			assert_true(st.backhaul_seen["02:00:00:00:0b:01"].desc, "recorded as a descendant")
			assert_eq(table.concat(written and written.blacklist or {}, " "), "02:00:00:00:0b:01",
				"blacklisted: the live update leaves it")
			local st2 = {mac = "aa:00:00:00:00:0a"}
			backhaul.learn(st2, si.scan_table(), nil)
			assert_nil(st2.backhaul_seen["02:00:00:00:0b:01"].desc, "without the cable fact it is just a parent")
			-- and a flag learnt from the cable goes once the sibling is not below any more
			backhaul.learn(st, si.scan_table(), {})
			assert_nil(st.backhaul_seen["02:00:00:00:0b:01"].desc, "cleared on the next scan")
		end
	},
	{
		name = "backhaul: station_lists() blacklists a known downlink of an AP cabled below, before any scan marked it",
		fn = function()
			-- At the switch to the air the station is enabled with these lists:
			-- a downlink seen earlier without the cable fact must not be its
			-- first pick (the same loop, for one tick).
			local st = {mac = "aa:00:00:00:00:0a", backhaul_seen = {
				["02:00:00:00:0b:01"] = {id = "aa:00:00:00:00:0b", t = 1},
				["02:00:00:00:0c:01"] = {id = "aa:00:00:00:00:0c", t = 1}}}
			local l = backhaul.station_lists(st, false, {["aa:00:00:00:00:0b"] = true})
			assert_eq(table.concat(l.blacklist, " "), "02:00:00:00:0b:01", "only the one cabled below")
			assert_eq(#backhaul.station_lists(st, false, nil).blacklist, 0, "no cable fact: none")
		end
	},
	{
		name = "backhaul: tick() with a downlink and no uplink station still beacons the rooted element",
		fn = function()
			-- A wired root whose Wireless Meshing is off: the push carries the
			-- downlink only. tick() returned before multihop_tick, so the
			-- downlink beaconed version 1 alone (QEMU test VM, 2026-10-26).
			local sysinfo = dofile("openuf/sysinfo.lua")
			local si = {peer_ie_hex = sysinfo.peer_ie_hex, peer_path_ie_hex = sysinfo.peer_path_ie_hex}
			local set, saved = {}, 0
			local uf = fake_ufuci({}, nil, {{name = "openuf_bh_dl_radio1"}})
			uf.backhaul_set_downlink_ie = function(h) set[#set + 1] = h; return true end
			local st = {mac = "aa:00:00:00:00:0a"}
			backhaul._dirty = false
			local mode = backhaul.tick(st, {}, uf, si, {save = function() saved = saved + 1 end})
			assert_eq(mode, nil, "still no uplink mode to report")
			assert_eq(st.backhaul_ie, sysinfo.peer_path_ie_hex("aa:00:00:00:00:0a", true, nil, {}),
				"rooted, no ancestors")
			assert_eq(set[1], sysinfo.peer_ie_hex("aa:00:00:00:00:0a") .. st.backhaul_ie, "handed to the downlink")
			assert_eq(saved, 1, "and persisted")
			assert_eq(#uf.calls, 0, "no station switched")

			local none = fake_ufuci({}, nil, {})
			none.backhaul_set_downlink_ie = function() error("no downlink: nothing to write") end
			local st2 = {mac = "aa:00:00:00:00:0a"}
			backhaul.tick(st2, {}, none, si, nil)
			assert_eq(st2.backhaul_ie, nil, "no mesh at all: untouched")
		end
	},
	{
		name = "backhaul: child_serialno() names a child by the station in its own element, grandchildren or not",
		fn = function()
			local st = {backhaul_seen = {
				["02:00:00:00:0b:01"] = {id = "aa:00:00:00:00:0b", sta = "02:00:00:00:0b:99"},
				["02:00:00:00:0c:01"] = {id = "aa:00:00:00:00:0c", sta = "02:00:00:00:0c:99"}}}
			assert_eq(backhaul.child_serialno("phy1-ap1.sta1", {}, {}, nil, "02:00:00:00:0B:99", st),
				"aa:00:00:00:00:0b", "exact, no bridge lookup needed")
			assert_eq(backhaul.child_serialno("phy1-ap1.sta1", {}, {}, nil, "02:00:00:00:ff:99", st),
				nil, "an unknown station falls through (and finds nothing here)")
		end
	},
	{
		name = "backhaul: plan() carries the pin, the blacklist and the downlink element into the push's rewrite",
		fn = function()
			local st = {backhaul_mode = "wireless", backhaul_pin = "02:00:00:00:0a:01",
				backhaul_blacklist = "02:00:00:00:0c:01 02:00:00:00:0d:01", backhaul_ie = "dd15aa"}
			local plan = backhaul.plan(MESH, ENTRIES, {}, st)
			assert_eq(plan.uplink.bssid, "02:00:00:00:0a:01", "pin")
			assert_eq(table.concat(plan.uplink.blacklist, " "), "02:00:00:00:0c:01 02:00:00:00:0d:01", "blacklist")
			assert_eq(plan.downlink.path_ie, "dd15aa", "element")
		end
	},
	{
		-- vm2's cable moved to a switch with nothing behind it (lab,
		-- 2026-12-28): link up, gateway gone, and the AP stayed off the
		-- network for as long as that lasted.
		name = "backhaul: a cable with link but no gateway behind it is held shut and the station takes over",
		fn = function()
			with_cable({gw = "192.0.2.1"}, function(net, st, tick)
				assert_eq(tick(), "wired", "all well")
				assert_eq(st.backhaul_gw, "192.0.2.1", "the gateway is remembered")
				net.wire = false; backhaul.informed = false
				tick()
				assert_eq(net.flushed, 1, "forgets who was behind the socket, so a host found there is alive now")
				now = now + backhaul.NO_GW_SECS - 1
				tick()
				assert_false(net.held, "59 s: patience")
				now = now + 1
				assert_eq(tick(), "wired", "held first, the station after DOWN_SECS")
				assert_true(net.held, "nothing crosses the cable before the station comes up")
				now = now + backhaul.DOWN_SECS
				assert_eq(tick(), "wireless", "on the mesh")
				assert_true(net.held, "and the cable stays shut")
				assert_contains(net.rules, 'iifname "wan" drop', "in")
				assert_contains(net.rules, 'iifname "wan.*" drop', "in, its VLANs")
				assert_contains(net.rules, 'oifname "wan" drop', "out")
				assert_contains(net.rules, 'oifname "wan.*" drop', "out, its VLANs")
				net.air = true
				for _ = 1, 30 do now = now + 10; assert_eq(tick(), "wireless", "stays there") end
				assert_eq(net.sta_state, "3", "the station forwards")
			end)
		end
	},
	{
		name = "backhaul: a working cable is never left: the controller answers, the gateway pings, or only its ARP does",
		fn = function()
			for _, case in ipairs({"informed", "ping", "arp"}) do
				with_cable({gw = "192.0.2.1"}, function(net, st, tick)
					tick()
					backhaul.informed = case == "informed"
					net.wire = case == "ping"
					net.neigh = case == "arp"
					for _ = 1, 100 do now = now + 10; assert_eq(tick(), "wired", case) end
					assert_false(net.held, case .. ": cable never held")
					if case == "informed" then assert_eq(net.pings, 0, "and nothing is asked while informs work") end
				end)
			end
		end
	},
	{
		-- A router reboot silences the gateway for every AP at once; the
		-- would-be parent is then on the same cable network.
		name = "backhaul: a sibling AP heard on the silent cable makes the switch wait SIBLING_SECS",
		fn = function()
			with_cable({gw = "192.0.2.1"}, function(net, st, tick)
				st.backhaul_seen = {["00:00:5e:00:53:99"] = {id = "00:00:5e:00:53:01", t = now}}
				net.fdb = {["00:00:5e:00:53:01"] = "wan"}
				tick()
				net.wire = false; backhaul.informed = false
				tick()
				now = now + backhaul.SIBLING_SECS - 1
				tick()
				assert_false(net.held, "a dead router, not a dead cable")
				now = now + 1
				tick()
				assert_true(net.held, "but not for ever")
			end)
		end
	},
	{
		name = "backhaul: on the mesh, a cable that comes back is the uplink only once the gateway answers through it",
		fn = function()
			with_cable({gw = "192.0.2.1", mode = "wireless", air = true}, function(net, st, tick)
				net.link = false
				tick()
				assert_false(net.held, "cable out: nothing to hold")
				net.link, net.wire = true, false
				for _ = 1, 20 do
					assert_eq(tick(), "wireless", "a dead cable changes nothing")
					now = now + 10
				end
				assert_true(net.held, "held meanwhile")
				assert_eq(net.sta_state, "3", "and the station forwards")
				net.wire = true
				net.order = {}
				assert_eq(tick(), "wireless", "answered: held UP_SECS like any returning cable")
				assert_eq(table.concat(net.order, ","), "station shut,cable open", "never both open")
				now = now + backhaul.UP_SECS
				assert_eq(tick(), "wired", "then wired")
				assert_false(net.held, "cable open")
			end)
		end
	},
	{
		name = "backhaul: a mesh that brings no gateway either gives the cable back, and the next try waits longer",
		fn = function()
			with_cable({gw = "192.0.2.1"}, function(net, st, tick)
				tick()
				net.wire = false; backhaul.informed = false
				local tries, last, was = {}, now, false
				for _ = 1, 1500 do
					now = now + 10
					tick()
					if net.held and not was then tries[#tries + 1] = now - last end
					if was and not net.held then last = now end
					was = net.held
				end
				assert_true(#tries >= 3, "keeps trying")
				assert_true(tries[2] >= backhaul.RETRY_SECS, "waits after a failed try")
				assert_true(tries[3] >= 2 * backhaul.RETRY_SECS, "longer after the next")
			end)
		end
	},
	{
		name = "backhaul: a cable that cannot be held is judged by its link alone, as before",
		fn = function()
			with_cable({gw = "192.0.2.1", nft_fails = true}, function(net, st, tick)
				tick()
				net.wire = false; backhaul.informed = false
				for _ = 1, 30 do now = now + 10; assert_eq(tick(), "wired", "no station next to an open cable") end
				assert_eq(#net.logs, 1, "said once")
			end)
		end
	},
	{
		name = "backhaul: a hold left by an earlier run is removed, once",
		fn = function()
			with_cable({gw = "192.0.2.1"}, function(net, st, tick)
				net.held, backhaul._held = true, nil
				tick()
				assert_false(net.held, "a wired AP's cable is open")
				local n = net.nft
				tick()
				assert_eq(net.nft, n, "not on every heartbeat")
			end)
		end
	},
	{
		name = "backhaul: path_speed() counts every hop, a loud child of a weak link loses to a quieter wired AP",
		fn = function()
			local R = backhaul.link_rate
			assert_true(R(-50, 80) > R(-65, 80) and R(-65, 80) > R(-80, 80), "louder is faster")
			assert_true(R(-50, 80) > R(-50, 20), "wider is faster")
			assert_eq(R(-95, 80), 0, "noise carries nothing")
			local wired = {rooted = true, ancestors = {}}
			assert_eq(backhaul.path_speed(-60, 80, wired), R(-60, 80), "one hop: the link")
			local child = {rooted = true, ancestors = {"aa:00:00:00:00:01"}, path = 100}
			local via = backhaul.path_speed(-50, 80, child)
			assert_true(via < 100 and via > 50, "two hops share the air: " .. via)
			assert_true(via < backhaul.path_speed(-60, 80, wired), "so the wired AP wins")
			child.path = nil
			assert_eq(backhaul.path_speed(-50, 80, child), R(-50, 80) / 2, "an older openUF does not say: half")
			assert_eq(backhaul.path_speed(-50, 80, {rooted = false, ancestors = {}}), 0, "no way to the wire")
		end
	},
	{
		name = "backhaul: a joined station moves to a clearly faster parent, after three looks, and only then",
		fn = function()
			local ME, W, C = "aa:00:00:00:00:0d", "02:00:00:00:0a:01", "02:00:00:00:0c:01"
			local o = {}
			for _, k in ipairs({"_popen", "_log", "_time"}) do o[k] = backhaul[k] end
			local t, joined, scans, nets, writes, pushes = 1000, C, {}, nil, {}, {}
			backhaul._log = function() end
			-- OpenWrt's Lua raises on %d with a fraction, this one truncates.
			local format = string.format
			string.format = function(f, ...)
				local i = 0
				for spec in f:gsub("%%%%", ""):gmatch("%%[%-%+ #0]*%d*%.?%d*(%a)") do
					i = i + 1
					local v = select(i, ...)
					if (spec == "d" or spec == "x") and tonumber(v) % 1 ~= 0 then error("bad argument to 'format' (integer expected)") end
				end
				return format(f, ...)
			end
			backhaul._time = function() return t end
			backhaul._popen = function(cmd)
				if cmd:find(" info$") then return "\taddr 02:00:00:00:0d:02\n\tssid vwire-1\n" end
				if cmd:find(" link$") then return joined and "Connected to " .. joined .. " (on phy1-sta0)\n\tSSID: vwire-1\n\tfreq: 5180\n" or "Not connected.\n" end
				if cmd:find(" scan ", 1, true) then scans[#scans + 1] = cmd end
				return ""
			end
			local sysinfo = dofile("openuf/sysinfo.lua")
			local si = {peer_ie_hex = sysinfo.peer_ie_hex, peer_path_ie_hex = sysinfo.peer_path_ie_hex,
				peer_speed_ie_hex = sysinfo.peer_speed_ie_hex, scan_table = function() return nets end}
			local uf = {backhaul_set_uplink_lists = function(l) writes[#writes + 1] = l.bssid or "none"; if l.bssid then joined = l.bssid end; return true end,
				backhaul_set_downlink_ie = function() return true end,
				backhaul_push_downlink_ie = function(h) pushes[#pushes + 1] = h; return true end}
			local function world(wired_sig, ssid)
				nets = {
					{bssid = C, essid = "vwire-1", signal = -50, bw = 80, freq = 5180, age = 0, peer_mac = "aa:00:00:00:00:0c",
						peer_mesh = {rooted = true, ancestors = {"aa:00:00:00:00:0a"}, path = 60}},
					{bssid = W, essid = ssid or "vwire-1", signal = wired_sig, bw = 80, freq = 5180, age = 0, peer_mac = "aa:00:00:00:00:0a",
						peer_mesh = {rooted = true, ancestors = {}}}}
			end
			local st
			local function fresh(x)
				st = {mac = ME, backhaul_parent = x, backhaul_mode = "wireless"}
				t, joined, scans, writes, pushes = t + 10000, C, {}, {}, {}
				backhaul.speed_reset()
			end
			local function run(secs) for _ = 1, secs / 10 do t = t + 10; backhaul.multihop_tick(st, uf, si, "wireless", "phy1-sta0") end end
			local ok, err = pcall(function()
				world(-60); fresh("")
				run(130); assert_eq(#writes, 0, "two looks are not enough")
				run(70); assert_eq(table.concat(writes, " "), W, "the third moves it")
				assert_eq(st.backhaul_auto, W, "remembered for the next push")
				assert_true(scans[1]:find("freq 5180", 1, true) and scans[1]:find("ssid", 1, true) and true, "own channel, by name: " .. scans[1])
				assert_true(#scans <= 4, "one look a minute, not one a heartbeat: " .. #scans)
				run(600); assert_eq(#writes, 1, "and it stays")
				assert_true(#pushes > 0 and pushes[#pushes]:find("6f554603", 1, true) ~= nil, "tells its own children how fast it is")

				-- Its own link got a little better since: 1.2 times is not enough, though 1.3 times what it was.
				world(-66); nets[1].peer_mesh = {rooted = true, ancestors = {}}; nets[1].signal = -66
				fresh(""); run(20); nets[1].signal, nets[2].signal = -61, -57
				run(600); assert_eq(#writes, 0, "compared with the link as it is now")

				world(-88); fresh(""); run(600); assert_eq(#writes, 0, "not better: stays")
				world(-60, "vwire-2"); fresh(""); run(600); assert_eq(#writes, 0, "another site's mesh is no parent")
				world(-60); nets[2].peer_mesh.ancestors = {ME}; fresh(""); run(600)
				assert_true(st.backhaul_auto == nil, "never a descendant")
				world(-60); fresh("aa:00:00:00:00:0c"); run(600)
				assert_true(st.backhaul_auto == nil, "the controller's choice is not touched")

				-- The one chosen goes away: unpinned within a few heartbeats, not tried again at once.
				world(-60); fresh(""); run(200); assert_eq(joined, W, "moved")
				joined = nil; run(10); assert_eq(writes[#writes], W, "a blink is no loss")
				assert_eq(backhaul.wait_cap(st), backhaul.GW_POLL_S, "cut off: the next heartbeat must not wait out a backoff")
				run(20)
				assert_eq(writes[#writes], "none", "pin dropped"); assert_true(st.backhaul_auto == nil, "forgotten")
				joined = C; local n = #writes; run(500); assert_eq(#writes, n, "left alone for ten minutes")
				run(700); assert_eq(writes[#writes], W, "then it may try again")

				-- A parent that lost its own way out: two APs, each clinging to
				-- the other, while the wired one is still heard (lab, 2026-12-29).
				world(-84); fresh(""); run(70); n = #writes
				nets[1].peer_mesh.rooted = false
				run(10); assert_eq(#writes, n, "it may be back at once")
				assert_eq(backhaul.wait_cap(st), backhaul.GW_POLL_S, "cut off here too")
				run(30); assert_eq(writes[#writes], W, "leaves for the weak one that has a way out")
				world(-60); fresh(""); run(200); assert_eq(joined, W, "moved")
				joined = nil; run(30); assert_true(st.backhaul_auto == nil, "given up")
				joined = C; nets[1].peer_mesh.rooted = false; run(60)
				assert_eq(joined, W, "cut off: the one left alone is the only way out")
				world(-84); nets[2].peer_mesh.rooted = false; fresh(""); nets[1].peer_mesh.rooted = false
				run(300); assert_eq(#writes, 0, "nobody has one: stays")
			end)
			string.format = format
			for k, v in pairs(o) do backhaul[k] = v end
			backhaul.speed_reset()
			if not ok then error(err, 0) end
		end
	},
}
