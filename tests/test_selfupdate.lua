-- Tests for openuf/selfupdate.lua: openUF updates from the controller's Update
-- button. No device access: files and commands are replaced.

local inform = dofile("openuf/inform.lua")

-- files: path -> content. Returns the commands run and what was logged.
local function with(files, fn)
	local su = dofile("openuf/selfupdate.lua")
	su.running = "1.0.10"
	local cmds, log = {}, {}
	su._read_file = function(p) return files[p] end
	su._execute = function(c) cmds[#cmds + 1] = c return 0 end
	local orig = io.stderr
	io.stderr = {write = function(_, ...) for _, s in ipairs({...}) do log[#log + 1] = s end end}
	local ok, err = pcall(fn, su, cmds)
	io.stderr = orig
	if not ok then error(err, 0) end
	return cmds, table.concat(log)
end
local OFFER, FAILED = "/tmp/openuf-offer", "/etc/openuf/update-failed"
local ON = {config = {controller_updates = true}}

return {
	{
		name = "selfupdate: off by default: no look, no other version, the command stays virtual",
		fn = function()
			with({[OFFER] = "1.0.11\n"}, function(su, cmds)
				local st = {}
				for _, cfg in ipairs({{config = {}}, {config = {controller_updates = false}},
						{config = {controller_updates = true, report_upgraded_version = false}}}) do
					assert_false(su.tick(st, cfg, "8.8.14.20179", 1000), "nothing changes")
					assert_nil(su.accept(st, cfg, "8.8.16.20189"), "not ours")
				end
				assert_nil(su.accept(st, nil, "8.8.16.20189"), "no cfg")
				assert_nil(st.version_held, "nothing held")
				assert_eq(#cmds, 0, "nothing run")
			end)
		end
	},
	{
		name = "selfupdate: a newer openUF in the feed lowers the reported version one build, once",
		fn = function()
			with({[OFFER] = "1.0.11_alpha2\n"}, function(su)
				local st = {upgrade_requested_version = "8.8.16.20189"}
				assert_true(su.tick(st, ON, "8.8.16.20189", 1000), "changed")
				assert_eq(st.upgrade_requested_version, "8.8.16.20188", "one lower")
				assert_eq(st.version_held, "8.8.16.20189", "the real one is kept")
				assert_false(su.tick(st, ON, "8.8.16.20188", 1010), "not again")
				assert_eq(st.upgrade_requested_version, "8.8.16.20188", "still one lower")
			end)
		end
	},
	{
		name = "selfupdate: the held version comes back when the new openUF runs, or the option goes off",
		fn = function()
			for _, how in ipairs({"running", "empty", "off"}) do
				with({[OFFER] = how == "empty" and "\n" or "1.0.11\n"}, function(su)
					if how == "running" then su.running = "1.0.11" end
					local st = {upgrade_requested_version = "8.8.16.20188", version_held = "8.8.16.20189"}
					assert_true(su.tick(st, how == "off" and {config = {}} or ON, "8.8.16.20188", 1000), how)
					assert_eq(st.upgrade_requested_version, "8.8.16.20189", how)
					assert_nil(st.version_held, how)
				end)
			end
		end
	},
	{
		name = "selfupdate: right after a reboot (no look yet) the reported version does not move",
		fn = function()
			with({}, function(su)
				local st = {upgrade_requested_version = "8.8.16.20188", version_held = "8.8.16.20189"}
				assert_false(su.tick(st, ON, "8.8.16.20188", 1000), "unknown is not none")
				assert_eq(st.version_held, "8.8.16.20189", "kept")
			end)
		end
	},
	{
		name = "selfupdate: looks at the feed at once, then hourly",
		fn = function()
			with({}, function(su, cmds)
				for _, t in ipairs({1000, 1010, 4599, 4600}) do su.tick({}, ON, "8.8.16.20189", t) end
				assert_eq(#cmds, 2, "two looks")
				assert_true(cmds[1]:find("openuf-autoupdate.sh look ", 1, true), "the look")
				assert_true(cmds[1]:match("&$"), "in the background")
			end)
		end
	},
	{
		name = "selfupdate: the command installs openUF and holds the version the controller asked for",
		fn = function()
			with({[OFFER] = "1.0.11\n"}, function(su, cmds)
				local st = {upgrade_requested_version = "8.8.16.20188", version_held = "8.8.16.20189"}
				assert_true(su.accept(st, ON, "8.8.17.20200"), "started")
				assert_eq(st.version_held, "8.8.17.20200", "reported once the new openUF runs")
				assert_eq(st.upgrade_requested_version, "8.8.16.20188", "not before")
				assert_eq(#cmds, 1, "one command")
				assert_true(cmds[1]:find("openuf-autoupdate.sh start 1.0.11 ", 1, true), "that version")
			end)
		end
	},
	{
		name = "selfupdate: a version that failed once is not tried again, a newer one is",
		fn = function()
			with({[OFFER] = "1.0.11\n", [FAILED] = "1.0.11 the new daemon did not run\n"}, function(su, cmds)
				assert_eq(su.accept({}, ON, "8.8.16.20189"), false, "refused")
				assert_eq(#cmds, 0, "nothing run")
			end)
			with({[OFFER] = "1.0.12\n", [FAILED] = "1.0.11 the new daemon did not run\n"}, function(su, cmds)
				assert_true(su.accept({}, ON, "8.8.16.20189"), "the next release")
				assert_eq(#cmds, 1, "run")
			end)
			with({[OFFER] = "1.0.11\n", [FAILED] = "again 1.0.11 did not finish\n"}, function(su, cmds)
				assert_true(su.accept({}, ON, "8.8.16.20189"), "cut off by the power, or no room: again")
				assert_eq(#cmds, 1, "run")
			end)
		end
	},
	{
		name = "selfupdate: a version that is no version never reaches a command line",
		fn = function()
			for _, bad in ipairs({"1.0.11; reboot", "$(reboot)", "1.0.11 1.0.12", "-x"}) do
				with({[OFFER] = bad}, function(su, cmds)
					assert_nil(su.accept({}, ON, "8.8.16.20189"), bad)
					assert_eq(#cmds, 0, bad)
				end)
			end
		end
	},
	{
		name = "selfupdate: a file install has no package version and never offers",
		fn = function()
			with({[OFFER] = "1.0.11\n"}, function(su)
				su.running = nil
				local st = {}
				assert_false(su.tick(st, ON, "8.8.16.20189", 1000), "no change")
				assert_nil(su.accept(st, ON, "8.8.16.20189"), "virtual")
			end)
		end
	},
	{
		name = "selfupdate: handle_response starts the update instead of accepting virtually",
		fn = function()
			local o_su, o_save, o_err = inform._selfupdate, inform._state.save, io.stderr
			local cmds, saved = {}, 0
			local su = dofile("openuf/selfupdate.lua")
			local files = {[OFFER] = "1.0.11\n"}
			su.running, su._read_file = "1.0.10", function(p) return files[p] end
			su._execute = function(c) cmds[#cmds + 1] = c return 0 end
			inform._selfupdate, inform._state.save, inform._event_queue = su, function() saved = saved + 1 end, {}
			io.stderr = {write = function() end}
			local st = {upgrade_requested_version = "8.8.16.20188", version_held = "8.8.16.20189"}
			local resp = '{"_type":"upgrade","version":"8.8.16.20189","url":"http://unifi/fw.bin"}'
			local ok, err = pcall(function()
				assert_false(inform.handle_response(resp, st, ON), "no version to report yet")
				assert_eq(st.upgrade_requested_version, "8.8.16.20188", "the old version stays until it is done")
				assert_eq(#cmds, 1, "the update runs")
				assert_nil(cmds[1]:find("unifi/fw.bin", 1, true), "never the controller's address")
				assert_eq(#inform._event_queue, 2, "the controller's progress steps")
				assert_eq(saved, 1, "saved before the restart")
				files[FAILED] = "1.0.11 x\n"
				inform._event_queue = {}
				assert_false(inform.handle_response(resp, st, ON), "refused")
				assert_eq(#cmds, 1, "not again")
				assert_eq(#inform._event_queue, 0, "no steps for a refusal")
				assert_eq(st.upgrade_requested_version, "8.8.16.20188", "still not updated")
				-- Nothing newer in the feed: as ever.
				files[OFFER] = "\n"
				assert_true(inform.handle_response(resp, st, ON), "virtual")
				assert_eq(st.upgrade_requested_version, "8.8.16.20189", "reported")
			end)
			inform._selfupdate, inform._state.save, inform._event_queue, io.stderr = o_su, o_save, {}, o_err
			if not ok then error(err, 0) end
		end
	},
}
