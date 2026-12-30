-- Tests for openuf/acsguard.lua (a channel for a radio whose ACS gave up)
-- and its heartbeat in inform.lua. No device access: every seam is replaced.

local acsguard = dofile("openuf/acsguard.lua")
local inform = dofile("openuf/inform.lua")

return {
	{
		name = "acsguard: pick() takes the first non-DFS block start the radio may use",
		fn = function()
			assert_eq(acsguard.pick("ng", {1, 6, 13}), 1, "2.4 GHz: channel 1")
			assert_eq(acsguard.pick("ng", {1, 6, 13}, {"6", "13"}), 6, "the site's candidate list rules")
			assert_eq(acsguard.pick("na", {36, 40, 44, 48, 149}), 36, "5 GHz: 36")
			assert_eq(acsguard.pick("na", {149, 153}), 149, "no 36 here: 149")
			assert_nil(acsguard.pick("na", {52, 100}), "only DFS channels: no pick")
			assert_nil(acsguard.pick("na", nil), "unknown channel set: no pick")
			assert_nil(acsguard.pick("ng", {1, 6}, {"13"}), "nothing allowed: no pick")
		end
	},
	{
		name = "acsguard: pick() takes the least busy candidate when it has a scan",
		fn = function()
			local ng, na = {1, 6, 11}, {36, 149}
			local function n(ch, sig, ssid) return {channel = ch, signal = sig, essid = ssid} end
			assert_eq(acsguard.pick("ng", ng, nil, {n(1, -50), n(6, -80)}), 11, "the empty one")
			assert_eq(acsguard.pick("ng", ng, nil, {n(1, -50), n(6, -80), n(11, -60)}), 6, "the weakest neighbour")
			assert_eq(acsguard.pick("ng", ng, nil, {n(3, -50), n(11, -90)}), 11, "channel 3 disturbs 1 and 6")
			assert_eq(acsguard.pick("ng", ng, {"1", "6"}, {n(1, -50)}), 6, "the site's list still rules")
			assert_eq(acsguard.pick("na", na, nil, {n(44, -60)}), 149, "44 is inside 36's 80 MHz block")
			assert_eq(acsguard.pick("na", na, nil, {n(52, -40), n(161, -60)}), 36, "52 is not")
			assert_eq(acsguard.pick("na", na, nil, {n(40, -60, "Mine"), n(149, -50, "Other")}, {Mine = true}), 149,
				"one's own SSID counts double: two of the own APs should not share")
			assert_eq(acsguard.pick("na", na, nil, {n(36, -60), n(149, -60)}), 36, "a tie: the first, as without a scan")
			assert_eq(acsguard.pick("na", na, nil, {{signal = -40}, {channel = 36}}), 149, "no channel, no signal: no crash")
		end
	},
	{
		name = "acsguard: decide() scans only for a radio that is due",
		fn = function()
			local since, scans = {}, 0
			local r = {name = "radio1", band = "na", legal = {36, 149}, ssids = {}}
			local scan = function(x) scans = scans + 1; assert_eq(x.name, "radio1"); return {{channel = 36, signal = -50}} end
			acsguard.decide({r}, since, 1000, scan)
			assert_eq(scans, 0, "still waiting: no scan")
			assert_eq(acsguard.decide({r}, since, 1060, scan)[1].channel, 149, "the free block")
			assert_eq(scans, 1, "one scan")
		end
	},
	{
		name = "acsguard: decide() pins a radio only after WAIT seconds without a channel",
		fn = function()
			local since = {}
			local r = {name = "radio1", band = "na", legal = {36, 149}}
			assert_eq(#acsguard.decide({r}, since, 1000), 0, "first look: wait")
			assert_eq(#acsguard.decide({r}, since, 1059), 0, "59 s: still waiting")
			local out = acsguard.decide({r}, since, 1060)
			assert_eq(#out, 1, "60 s: pinned")
			assert_eq(out[1].name, "radio1"); assert_eq(out[1].channel, 36)
			assert_nil(since.radio1, "the clock starts over")
			acsguard.decide({r}, since, 2000)
			assert_eq(#acsguard.decide({}, since, 2030), 0, "channel back")
			assert_nil(since.radio1, "a radio that got its channel back is forgotten")
		end
	},
	{
		name = "inform: _acsguard_resync looks once a minute and pins what decide() returns",
		fn = function()
			local t, pins, looks = 1000, {}, 0
			local orig = {uci = inform._ucihelper, time = inform._time}
			inform._ucihelper = {
				acs_failing = function()
					looks = looks + 1
					return {{name = "radio0", band = "ng", legal = {1, 6, 11}, ifname = "phy0-ap0", ssids = {}}}
				end,
				acs_pin = function(r, ch) pins[#pins + 1] = r .. "=" .. ch end,
			}
			inform._time = function() return t end
			local scan, table_ = inform._force_scan, inform._sysinfo.scan_table
			local up = false
			inform._ucihelper._popen = function(cmd) if cmd == "ip link set dev phy0-ap0 up 2>/dev/null" then up = true end; return "" end
			inform._force_scan = function(_, i) assert_eq(i, "phy0-ap0"); return up end
			inform._sysinfo.scan_table = function(i) assert_eq(i, "phy0-ap0"); return {{channel = 1, signal = -40}} end
			inform._acs_since, inform._acs_last = {}, nil
			local real, log = io.stderr, {}
			io.stderr = {write = function(_, ...) for _, s in ipairs({...}) do log[#log + 1] = s end end}
			local ok, err = pcall(function()
				inform._acsguard_resync({})
				t = 1030; inform._acsguard_resync({})
				assert_eq(looks, 1, "30 s later: not looked again")
				t = 1060; inform._acsguard_resync({})
			end)
			io.stderr = real
			inform._ucihelper, inform._time = orig.uci, orig.time
			inform._force_scan, inform._sysinfo.scan_table = scan, table_
			inform._acs_since, inform._acs_last = {}, nil
			if not ok then error(err, 0) end
			assert_eq(looks, 2, "looked twice")
			assert_eq(table.concat(pins, ","), "radio0=6", "channel 1 is taken: 6")
			assert_true(table.concat(log):find("acsguard: radio0", 1, true) ~= nil, "logged")
		end
	},
	{
		-- Seen on two 6401s (2026-12-30): a minute after the WiFi schedule
		-- took the SSIDs down, 2.4 GHz was brought up, scanned and pinned.
		name = "inform: _acsguard_resync leaves out the SSIDs openUF itself holds down",
		fn = function()
			local held, orig = nil, inform._ucihelper
			inform._ucihelper = {acs_pin = function() end, acs_failing = function(h) held = h; return {} end}
			inform._acs_last = nil
			local ok, err = pcall(inform._acsguard_resync, {sched_vaps_down = {"phy0-ap0"},
				uplinkmon_down = {"phy1-ap0"}, guest_vaps_down = {"phy1-ap1"}})
			inform._ucihelper, inform._acs_last = orig, nil
			if not ok then error(err, 0) end
			assert_true(held ~= nil, "a set is passed")
			for _, n in ipairs({"phy0-ap0", "phy1-ap0", "phy1-ap1"}) do assert_true(held[n], n) end
		end
	},
	{
		name = "inform: _airwatch names an SSID that did not start, once, and says when it is back",
		fn = function()
			local t, silent, log = 1000, {{ssid = "Home", radio = "radio1", ifname = "phy1-ap0", channel = "52"}}, {}
			local orig = {uci = inform._ucihelper, time = inform._time}
			inform._ucihelper = {silent_vaps = function() return silent end}
			inform._time = function() return t end
			inform._air_since, inform._air_last = {}, nil
			local real = io.stderr
			io.stderr = {write = function(_, ...) for _, s in ipairs({...}) do log[#log + 1] = s end end}
			local ok, err = pcall(function()
				inform._airwatch({}); assert_eq(#log, 0, "a push restarts the radio: wait")
				t = 1060; inform._airwatch({}); assert_eq(#log, 1, "a minute later: said")
				assert_true(log[1]:find("Home", 1, true) and log[1]:find("radio1", 1, true)
					and log[1]:find("channel 52", 1, true) and true, "which, where: " .. log[1])
				t = 1120; inform._airwatch({}); assert_eq(#log, 1, "said once")
				silent = {}
				t = 1180; inform._airwatch({}); assert_eq(#log, 2, "back on the air")
				-- openUF itself holds these down: the schedule, uplink monitor, guest.
				silent = {{ssid = "Night", radio = "radio1", ifname = "phy1-ap1", channel = "36"}}
				for _, k in ipairs({"sched_vaps_down", "uplinkmon_down", "guest_vaps_down"}) do
					for _ = 1, 3 do t = t + 60; inform._airwatch({[k] = {"phy1-ap1"}}) end
				end
				assert_eq(#log, 2, "held down on purpose")
			end)
			io.stderr = real
			inform._ucihelper, inform._time = orig.uci, orig.time
			inform._air_since, inform._air_last = {}, nil
			if not ok then error(err, 0) end
		end
	},
}
