-- Replay of a partly failed config push from RAM (audit #4 option B):
-- inform._push_replay_arm / _push_replay_tick in openuf/mainloop.lua.
-- Run from project root: lua tests/run_tests.lua

OPENUF_TEST_MODE = true
dofile("openuf/lib/lib.lua")

local STATE_FILE = "/tmp/openuf_test_push_replay.json"
local CFG = {net = {lan_cpueth = "eth0"}}
local SYS = "aaa.1.ssid=openuf-test\naaa.1.wpa=2\nwireless.1.ssid=openuf-test\nwireless.1.parent=radio0\n"

-- A fresh inform module (a daemon start) with every side effect stubbed.
-- h.reloads counts apply_config runs: the real one ends in an unconditional
-- `wifi reload`, so a replay that calls it reloads the radios.
local function fresh()
	local inform = dofile("openuf/inform.lua")
	inform._state._state_file = STATE_FILE
	inform._firewall = {reconcile = function() end, deauth = function() end,
		hostapd_sockets = function() return "" end, deny_sync = function() return false end}
	inform._shaper = {sync = function() return true end}
	inform._meshvlan = {record = function() return nil end, reconcile = function() return true end,
		resync = function() return true end}
	inform._guestportal._exec = function() return 0 end
	inform._guestportal.listen = function() return {close = function() end} end
	inform._netconfig._exec = function() return true end
	inform._netconfig._read = function() return "" end
	inform._usteer.set_enabled = function() end
	inform._sysinfo.lan_bridge = function() return nil end
	inform._switchvlan = {apply = function() end, restore = function() end}
	inform._sysconf = {parse = function() return nil end, apply = function() return {} end,
		apply_cron = function() return false end}
	inform.STATUS_FILE = os.tmpname()
	local h = {inform = inform, reloads = 0, l2 = 0, l2_boom = false, wifi_boom = false, l2_seen = nil,
		now = 0}
	inform._time = function() return h.now end
	inform._ucihelper = {apply_config = function()
		h.reloads = h.reloads + 1
		if h.wifi_boom then error("uci: boom") end
	end}
	inform._l2guard_apply_push = function(sys_raw)
		h.l2, h.l2_seen = h.l2 + 1, sys_raw
		if h.l2_boom then error("nft: boom") end
	end
	return h
end

local function push(ver, sys)
	return ('{"_type":"setparam","mgmt_cfg":"cfgversion=%s\\n","system_cfg":"%s"}')
		:format(ver, ((sys or SYS):gsub("\n", "\\n")))
end

-- A _tick whose controller answers with reply (or a noop) and records the
-- state the tick ran on; _push_replay_tick runs only after such an answer.
local function tick_env(h, st)
	local inform = h.inform
	inform.build_json = function() return '{"_type":"state"}' end
	inform._announce = {get_ip = function() return nil end}
	inform._state_mtime = function() return 1 end
	inform._rrmscan = nil
	st.authkey = inform._state.DEFAULT_KEY
	st.inform_url = "http://192.0.2.1:8080/inform"
	st.mac = "00:00:5e:00:53:01"
	local ctx = {interval = 10, backoff = 10, last_mtime = 1}
	return function(reply)
		inform._http_post = function()
			return inform.build_packet(reply or '{"_type":"noop"}', st)
		end
		inform._tick(st, CFG, nil, ctx)
	end
end

-- Runs fn with stderr silenced and the module's status file cleaned up.
local function quiet(h, fn)
	local err = io.stderr
	io.stderr = {write = function() end}
	local ok, e = pcall(fn)
	io.stderr = err
	os.remove(h.inform.STATUS_FILE); os.remove(h.inform.STATUS_FILE .. ".tmp")
	os.remove(STATE_FILE)
	if not ok then error(e, 0) end
end

return {
	{
		name = "push replay: the last push is kept on disk, owner-only, and only for its version",
		fn = function()
			local h = fresh()
			local inform, state = h.inform, h.inform._state
			quiet(h, function()
				local st = {adopted = true, cfgversion = ""}
				inform.handle_response(push("v1"), st, CFG)
				assert_eq(state.kept_push("v1"), SYS, "the push, unchanged")
				assert_nil(state.kept_push("v0"), "another version's copy is not this configuration")
				assert_eq(state.push_file(), "/tmp/last-push", "next to the state file")
				local f = io.popen("ls -l " .. state.push_file()); local ls = f:read("*l"); f:close()
				assert_contains(ls, "-rw-------", "it holds the WiFi keys")
				inform.handle_response('{"_type":"setparam","mgmt_cfg":"cfgversion=v2\\n"}', st, CFG)
				assert_eq(state.kept_push("v2"), SYS, "a version sent alone moves the copy along")
				h.wifi_boom = true
				inform.handle_response(push("v3", SYS .. "aaa.2.ssid=b\n"), st, CFG)
				assert_nil(state.kept_push(st.cfgversion), "a failed push is not offered as applied")
				inform._forget_controller({}, CFG, {})
				assert_nil(io.open(state.push_file()), "a Forget removes it")
			end)
		end
	},
	{
		-- The controller's Test and Commit: a push with cfgtimeout that cuts the
		-- AP off is the AP's to undo, nobody else can reach it.
		name = "test and commit: a tested push that loses the controller is undone after its time",
		fn = function()
			local h = fresh()
			local inform, state = h.inform, h.inform._state
			local seen
			inform._l2guard_apply_push = function(sys_raw) seen = sys_raw end
			local NEW = SYS .. "aaa.2.ssid=b\n"
			local function test_push(ver, timeout)
				return (push(ver, NEW):gsub("^{", '{"cfgtimeout":' .. timeout .. ","))
			end
			quiet(h, function()
				local st = {adopted = true, cfgversion = ""}
				inform.handle_response(push("v1"), st, CFG)
				assert_nil(st.trial, "an ordinary push is not on trial")
				h.now = 1000
				inform.handle_response(test_push("v2", 300), st, CFG)
				assert_eq(seen, NEW, "applied")
				assert_eq(state.load().trial.window, 300, "on disk: a power cut does not end it")
				assert_nil(inform._trial_check(st, CFG, true, 1010), "the reload may not have hit yet")
				assert_nil(inform._trial_check(st, CFG, false, 1299), "its time is not over")
				assert_eq(inform._trial_check(st, CFG, false, 1300), "rolled_back", "over")
				assert_eq(seen, SYS, "the configuration before it, through the ordinary path")
				assert_eq(st.cfgversion, "v2", "not asked for again by the controller")
				assert_eq(st.cfgversion_effective, "v1", "and what really runs is said")
				assert_eq(state.kept_push("v2"), SYS, "a plugin change builds on what runs")
				assert_nil(st.trial, "once")
				assert_nil(inform._trial_check(st, CFG, false, 9999), "nothing left to do")
				inform.handle_response(push("v3"), st, CFG)
				assert_nil(st.cfgversion_effective, "the next push is the truth again")
				-- reached after it settled: kept
				h.now = 2000
				inform.handle_response(test_push("v4", 300), st, CFG)
				assert_eq(inform._trial_check(st, CFG, true, 2030), "confirmed", "the controller answers")
				assert_nil(inform._trial_check(st, CFG, false, 9999), "kept")
				assert_eq(seen, NEW, "still v4")
				-- two tested pushes in a row go back to the last one that held
				inform.handle_response(push("v5"), st, CFG)
				h.now = 3000
				inform.handle_response(test_push("v6", 300), st, CFG)
				inform.handle_response(test_push("v7", 1), st, CFG)
				assert_eq(st.trial.window, 60, "never at once")
				-- a restart counts the time from its own start
				h.now = 50
				inform._trial_boot(st)
				assert_nil(inform._trial_check(st, CFG, false, 100), "the clock was reset")
				assert_eq(inform._trial_check(st, CFG, false, 110), "rolled_back")
				assert_eq(st.cfgversion_effective, "v5", "not v6, which never held")
				inform.handle_response(test_push("v8", 300), st, CFG)
				inform._forget_controller({}, CFG, st)
				assert_nil(io.open(state.push_file(true)), "a Forget removes that copy too")
				-- nothing to go back to: no promise
				local first = {adopted = true, cfgversion = ""}
				inform.handle_response(test_push("v1", 300), first, CFG)
				assert_nil(first.trial, "no push before it")
				for _, bad in ipairs({"0", "-5", '"soon"'}) do
					inform.handle_response(push("w1"), first, CFG)
					inform.handle_response(test_push("w2", bad), first, CFG)
					assert_nil(first.trial, "no time: " .. bad)
				end
			end)
			os.remove(state.push_file()); os.remove(state.push_file(true))
		end
	},
	{
		-- An openUF update, a plugin change or LuCI's undo writes the tested
		-- push again: that is not the controller's word on it.
		name = "test and commit: applying our own copy again does not end the trial",
		fn = function()
			local h = fresh()
			local inform, state = h.inform, h.inform._state
			quiet(h, function()
				local st = {adopted = true, cfgversion = ""}
				inform.handle_response(push("v1"), st, CFG)
				h.now = 1000
				inform.handle_response((push("v2", SYS .. "aaa.2.ssid=b\n"):gsub("^{", '{"cfgtimeout":300,')), st, CFG)
				inform._ask_again(st)
				inform._run_apply_again(st, CFG)
				assert_true(type(st.trial) == "table", "still on trial")
				assert_eq(state.load().trial.version, "v1", "on disk too")
				assert_eq(inform._trial_check(st, CFG, false, 1300), "rolled_back", "a cut-off AP still goes back")
				inform._ask_again(st)
				inform._run_apply_again(st, CFG)
				assert_eq(st.cfgversion_effective, "v1", "and still says what really runs")
			end)
			os.remove(state.push_file()); os.remove(state.push_file(true))
		end
	},
	{
		name = "push replay: M.run applies a queued copy once, without the controller",
		fn = function()
			local h = fresh()
			local inform = h.inform
			quiet(h, function()
				local st = {adopted = true, cfgversion = "v1"}
				inform._apply_again = SYS
				inform._run_apply_again(st, CFG)
				assert_eq(h.reloads, 1, "the WLANs are written again")
				assert_eq(st.cfgversion, "v1", "under the same version")
				inform._run_apply_again(st, CFG)
				assert_eq(h.reloads, 1, "once")
			end)
			os.remove(inform._state.push_file())
		end
	},
	{
		name = "test_replay_schedule",
		fn = function()
			local h = fresh()
			quiet(h, function()
				local st = {cfgversion = "v1", adopted = true}
				h.l2_boom = true
				h.inform.handle_response(push("v2"), st, CFG)
				assert_eq(st.push_fail_stages, "l2guard", "push record names the stage")
				local tick = h.inform._push_replay_tick
				assert_false(tick(st, CFG, 29), "not before 30 s")
				assert_true(tick(st, CFG, 30), "first replay at 30 s")
				assert_false(tick(st, CFG, 149), "not before 2 min after that")
				assert_true(tick(st, CFG, 150), "second replay 2 min later")
				assert_true(tick(st, CFG, 750), "third replay 10 min later")
				assert_false(tick(st, CFG, 2000), "then it gives up")
				assert_eq(h.l2, 4, "the push plus three replays ran l2guard")
				assert_eq(st.push_fail_stages, "l2guard", "given up: the #4 A record stays")
			end)
		end
	},
	{
		name = "test_replay_success_disarms",
		fn = function()
			local h = fresh()
			quiet(h, function()
				local st = {cfgversion = "v1", adopted = true}
				h.wifi_boom = true
				h.inform.handle_response(push("v2"), st, CFG)
				assert_eq(st.cfgversion, "v1", "a failed WiFi pass holds the cfgversion back")
				assert_eq(st.push_fail_stages, "wifi", "push record names wifi")
				h.wifi_boom = false
				assert_true(h.inform._push_replay_tick(st, CFG, 30), "replayed at 30 s")
				assert_nil(st.push_fail_stages, "failed record cleared")
				assert_eq(st.cfgversion, "v2", "the replayed WiFi pass records the cfgversion")
				local runs = h.reloads
				assert_false(h.inform._push_replay_tick(st, CFG, 150), "no second replay")
				assert_false(h.inform._push_replay_tick(st, CFG, 750), "nor a third")
				assert_eq(h.reloads, runs, "nothing ran after the good replay")
			end)
		end
	},
	{
		name = "test_replay_noop_no_reload",
		fn = function()
			local h = fresh()
			quiet(h, function()
				local st = {cfgversion = "v1", adopted = true}
				h.l2_boom = true
				h.inform.handle_response(push("v2"), st, CFG)
				h.reloads, h.l2_boom = 0, false
				assert_true(h.inform._push_replay_tick(st, CFG, 30), "replayed")
				assert_eq(h.l2, 2, "the failed stage ran again")
				assert_eq(h.reloads, 0, "the WiFi pass went through, so no wifi reload")
				assert_nil(st.push_fail_stages, "record cleared")
			end)
		end
	},
	{
		name = "test_replay_lost_on_restart",
		fn = function()
			local h = fresh()
			quiet(h, function()
				local st = {cfgversion = "v1", adopted = true}
				h.l2_boom = true
				h.inform.handle_response(push("v2"), st, CFG)
				assert_eq(h.l2, 1, "the push ran l2guard once")
				h.l2_boom = false
				-- The daemon restarts: a fresh module, the same state file/st.
				local h2 = fresh()
				local tick2 = tick_env(h2, st)
				h2.now = 1000
				tick2(); tick2()
				assert_eq(h2.l2, 0, "the restarted module replays nothing through _tick")
				assert_eq(st.push_fail_stages, "l2guard", "the failed-stage record stays")
				-- Control: the module that armed it does replay at that time.
				h.now = 1000
				tick_env(h, st)()
				assert_eq(h.l2, 2, "the old module would have replayed")
			end)
		end
	},
	{
		name = "test_replay_runs_through_tick",
		fn = function()
			local h = fresh()
			quiet(h, function()
				local st = {cfgversion = "v1", adopted = true}
				local tick = tick_env(h, st)
				h.l2_boom, h.now = true, 100
				tick(push("v2"))
				assert_eq(st.push_fail_stages, "l2guard", "the pushed stage failed")
				h.l2_boom, h.now = false, 120
				tick()
				assert_eq(h.l2, 1, "not due at 20 s")
				h.now = 131
				tick()
				assert_eq(h.l2, 2, "replayed once the delay is up, after a good reply")
				assert_nil(st.push_fail_stages, "record cleared")
			end)
		end
	},
	{
		name = "test_cfgversion_push_updates_replay",
		fn = function()
			local h = fresh()
			quiet(h, function()
				local st = {cfgversion = "v1", adopted = true}
				h.wifi_boom = true
				h.inform.handle_response(push("v2"), st, CFG)
				assert_eq(st.cfgversion, "v1", "failed WiFi holds the cfgversion back")
				-- A newer cfgversion with no system_cfg.
				h.inform.handle_response('{"_type":"setparam","mgmt_cfg":"cfgversion=v3\n"}', st, CFG)
				assert_eq(st.cfgversion, "v3", "recorded")
				h.wifi_boom = false
				assert_true(h.inform._push_replay_tick(st, CFG, 30), "replayed")
				assert_eq(st.cfgversion, "v3", "the replay does not write the older cfgversion back")
			end)
		end
	},
	{
		name = "test_new_push_replaces_replay",
		fn = function()
			local h = fresh()
			quiet(h, function()
				local st = {cfgversion = "v1", adopted = true}
				h.l2_boom = true
				h.inform.handle_response(push("v2"), st, CFG)
				-- A newer push that fails too, with other content: its copy wins.
				local sys3 = SYS .. "system.timezone=UTC\n"
				h.now = 10
				h.inform.handle_response(push("v3", sys3), st, CFG)
				h.l2_boom = false
				assert_false(h.inform._push_replay_tick(st, CFG, 30), "schedule restarted at the new push")
				assert_true(h.inform._push_replay_tick(st, CFG, 40), "replays 30 s after it")
				assert_eq(h.l2_seen, sys3, "the replay carried the newer push")
				-- A newer push that applies drops the copy.
				h.l2_boom, h.now = true, 100
				h.inform.handle_response(push("v4"), st, CFG)
				h.l2_boom, h.now = false, 110
				h.inform.handle_response(push("v5"), st, CFG)
				local n = h.l2
				assert_false(h.inform._push_replay_tick(st, CFG, 130), "old copy dropped")
				assert_false(h.inform._push_replay_tick(st, CFG, 1000), "for good")
				assert_eq(h.l2, n, "nothing replayed")
			end)
		end
	},
	{
		name = "test_forget_controller_drops_replay",
		fn = function()
			local h = fresh()
			quiet(h, function()
				local st = {cfgversion = "v1", adopted = true}
				h.l2_boom = true
				h.inform.handle_response(push("v2"), st, CFG)
				pcall(h.inform._forget_controller, st, CFG)
				local n = h.l2
				assert_false(h.inform._push_replay_tick(st, CFG, 30), "no replay after a reset/unadopt")
				assert_eq(h.l2, n, "the old site's push is not put back")
			end)
		end
	},
	{
		name = "test_raising_push_drops_old_replay",
		fn = function()
			local h = fresh()
			quiet(h, function()
				local st = {cfgversion = "v1", adopted = true}
				h.l2_boom = true
				h.inform.handle_response(push("v2"), st, CFG)
				local parse = h.inform._parse_net_system_cfg
				h.inform._parse_net_system_cfg = function() error("boom") end
				pcall(h.inform.handle_response, push("v3"), st, CFG)
				h.inform._parse_net_system_cfg = parse
				local n = h.l2
				assert_false(h.inform._push_replay_tick(st, CFG, 30), "the older copy is not replayed over the newer push")
				assert_eq(h.l2, n, "nothing replayed")
			end)
		end
	},
	{
		name = "test_wifi_replay_reruns_meshvlan",
		fn = function()
			local h = fresh()
			quiet(h, function()
				local mv = 0
				h.inform._meshvlan_push = function() mv = mv + 1 end
				local st = {cfgversion = "v1", adopted = true}
				h.wifi_boom = true
				h.inform.handle_response(push("v2"), st, CFG)
				local before = mv
				h.wifi_boom = false
				assert_true(h.inform._push_replay_tick(st, CFG, 30), "replayed")
				assert_eq(mv, before + 1, "meshvlan re-runs after the replayed WiFi pass builds the bridges")
			end)
		end
	},
	{
		name = "push replay: a push undone by LuCI's unconfirmed apply is applied again, once",
		fn = function()
			local M = dofile("openuf/inform.lua")
			local files, sent = {}, {}
			local C, S = "/etc/config/wireless", "/var/run/rpcd/snapshot-files/wireless"
			M._read_file = function(p) return files[p] end
			M.handle_response = function(raw) sent[#sent + 1] = require("cjson").decode(raw); return true end
			local real = io.stderr
			io.stderr = {write = function() end}
			local st = {adopted = true, cfgversion = "v2"}
			local ok, err = pcall(function()
				local tick = M._push_replay_tick
				files = {[C] = "pushed"}
				M._push_replay_arm("sys1", {}, 0); files[C] = "before"
				tick(st, CFG, 10); assert_eq(#sent, 0, "no apply was open: somebody's own change")
				files = {[C] = "pushed", [S] = "before"}
				M._push_replay_arm("sys2", {}, 20); tick(st, CFG, 30)
				assert_eq(#sent, 0, "waiting for the confirm")
				files = {[C] = "before"}
				assert_true(tick(st, CFG, 40), "undone")
				assert_eq(#sent, 1); assert_eq(sent[1].system_cfg, "sys2"); assert_eq(sent[1].cfgversion, "v2")
				tick(st, CFG, 50); assert_eq(#sent, 1, "once")
				-- Two pushes in one wait: the undo goes back to the same file.
				files = {[C] = "pushed", [S] = "before"}
				M._push_replay_arm("sys3", {}, 60); files[C] = "twice"; M._push_replay_arm("sys4", {}, 70)
				files[C] = "before"; tick(st, CFG, 80)
				assert_eq(sent[2].system_cfg, "sys4", "the newer push")
				-- Confirmed: rpcd may leave its copy behind, and nothing comes back.
				files = {[C] = "pushed", [S] = "before"}
				M._push_replay_arm("sys5", {}, 100); tick(st, CFG, 701)
				files[C] = "before"; tick(st, CFG, 702)
				assert_eq(#sent, 2, "ten minutes later it is somebody's own change")
				files[C] = "pushed"; M._push_replay_arm("sys6", {}, 710); M._push_replay_arm(nil)
				files[C] = "before"; tick(st, CFG, 720)
				assert_eq(#sent, 2, "forgotten with the controller")
			end)
			io.stderr = real
			if not ok then error(err, 0) end
		end
	},
}
