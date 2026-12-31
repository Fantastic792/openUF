-- Tests for openuf/hook/syswrapper.lua (set-adopt, set-inform, reset-inform, 11k-scan, dfs-reset).
-- Run from project root: lua tests/run_tests.lua

SYSWRAPPER_TEST_MODE = true

-- syswrapper.lua needs to find state.lua; load state first and inject it
local state = dofile("openuf/state.lua")

-- Redirect state to a temp file so tests don't touch /etc/openuf
state._state_file = "/tmp/openuf_test_sysw.json"

local sw = dofile("openuf/hook/syswrapper.lua")

-- Inject state module into syswrapper
sw._set_state(state)

-- Helper: reset the state file before each test
local function reset_state()
	os.remove("/tmp/openuf_test_sysw.json")
end

return {
	-- ── is_hex32 ──────────────────────────────────────────────────────────
	{
		name = "syswrapper: is_hex32 accepts valid 32-char hex",
		fn = function()
			assert_true(sw.is_hex32("ba86f2bbe107c7c57eb5f2690775c712"), "valid key")
			assert_true(sw.is_hex32("AABBCCDDEEFF00112233445566778899"), "uppercase")
		end
	},
	{
		name = "syswrapper: is_hex32 rejects wrong length",
		fn = function()
			assert_false(sw.is_hex32("ba86f2"),                              "too short")
			assert_false(sw.is_hex32("ba86f2bbe107c7c57eb5f2690775c712aa"), "too long")
			assert_false(sw.is_hex32(""),                                    "empty")
		end
	},
	{
		name = "syswrapper: is_hex32 rejects non-hex characters",
		fn = function()
			assert_false(sw.is_hex32("zz86f2bbe107c7c57eb5f2690775c712"), "non-hex z")
			assert_false(sw.is_hex32("ba86f2bbe107c7c57eb5f26907_5c712"), "underscore")
		end
	},
	{
		name = "syswrapper: state.lua is looked for next to the script and in the install prefixes, never in the cwd",
		fn = function()
			assert_not_nil(sw._state_paths, "the search list is inspectable")
			local paths = sw._state_paths()
			assert_eq(paths[1], "openuf/state.lua", "this script's own tree first (loaded as openuf/hook/syswrapper.lua)")
			assert_eq(paths[2], "/usr/lib/openuf/state.lua", "then the package prefix")
			assert_eq(paths[3], "/opt/openuf/state.lua", "then install.sh's")
			assert_nil(paths[4], "and nothing else -- no bare state.lua in the working directory")
		end
	},
	-- ── is_url ────────────────────────────────────────────────────────────
	{
		name = "syswrapper: is_url accepts http and https",
		fn = function()
			assert_true(sw.is_url("http://192.168.1.1:8080/inform"),  "http")
			assert_true(sw.is_url("https://unifi.example.com/inform"), "https")
		end
	},
	{
		name = "syswrapper: is_url rejects bare hostname and other schemes",
		fn = function()
			assert_false(sw.is_url("192.168.1.1:8080/inform"), "no scheme")
			assert_false(sw.is_url("ftp://host/path"),         "ftp scheme")
			assert_false(sw.is_url(""),                        "empty")
		end
	},
	-- ── set-adopt ─────────────────────────────────────────────────────────
	{
		name = "syswrapper: set-adopt stores authkey and sets adopted=true",
		fn = function()
			reset_state()
			local key = "deadbeefdeadbeefdeadbeefdeadbeef"
			local url = "http://10.0.0.1:8080/inform"
			assert_true(sw.cmd_set_adopt(url, key), "set-adopt succeeds")
			local st = state.load()
			assert_true(st.adopted,          "adopted is true")
			assert_eq(st.authkey, key,       "authkey stored")
			assert_eq(st.inform_url, url,    "inform_url stored")
		end
	},
	{
		name = "syswrapper: set-adopt to a name keeps the SSH peer as the controller's address",
		fn = function()
			local real = os.getenv
			local ok, err = pcall(function()
				local key = ("ab"):rep(16)
				os.getenv = function(k) return k == "SSH_CLIENT" and "192.0.2.4 50000 22" or real(k) end
				reset_state()
				sw.cmd_set_adopt("http://ctl.example:8080/inform", key)
				assert_eq(state.load().inform_addr, "ctl.example 192.0.2.4", "for when the name does not resolve")
				reset_state()
				sw.cmd_set_adopt("http://192.0.2.7:8080/inform", key)
				assert_nil(state.load().inform_addr, "an address needs none")
			end)
			os.getenv = real
			if not ok then error(err, 0) end
		end
	},
	{
		name = "syswrapper: set-adopt normalises authkey to lowercase",
		fn = function()
			reset_state()
			local key_upper = "DEADBEEFDEADBEEFDEADBEEFDEADBEEF"
			sw.cmd_set_adopt("http://10.0.0.1:8080/inform", key_upper)
			local st = state.load()
			assert_eq(st.authkey, key_upper:lower(), "authkey lowercased")
		end
	},
	{
		name = "syswrapper: set-adopt rejects invalid authkey",
		fn = function()
			reset_state()
			assert_false(sw.cmd_set_adopt("http://10.0.0.1:8080/inform", "tooshort"), "short key rejected")
			assert_false(sw.cmd_set_adopt("http://10.0.0.1:8080/inform", "zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz"), "non-hex rejected")
		end
	},
	{
		name = "syswrapper: set-adopt rejects invalid URL",
		fn = function()
			reset_state()
			local key = "deadbeefdeadbeefdeadbeefdeadbeef"
			assert_false(sw.cmd_set_adopt("10.0.0.1:8080/inform", key), "no scheme rejected")
		end
	},
	{
		name = "syswrapper: set-adopt takes this device's MAC in any case and refuses another",
		fn = function()
			reset_state()
			local s = state.load()
			s.mac = "00:00:5e:00:53:01"
			state.save(s)
			local key = "deadbeefdeadbeefdeadbeefdeadbeef"
			local url = "http://192.0.2.1:8080/inform"
			local real = io.stderr
			io.stderr = {write = function() end}
			local other = sw.cmd_set_adopt(url, key, "00:00:5e:00:53:02")
			local bad = sw.cmd_set_adopt(url, key, "not-a-mac")
			io.stderr = real
			assert_false(other, "another device's MAC is refused")
			assert_false(bad, "a malformed MAC is refused")
			assert_false(state.load().adopted, "neither adopted the device")
			assert_true(sw.cmd_set_adopt(url, key, "00:00:5E:00:53:01"), "own MAC, upper case")
			assert_true(state.load().adopted, "adopted")
		end
	},
	{
		name = "adopt-shell: accepts the 10.6 form with the absolute path and an optional MAC",
		fn = function()
			-- A copy of the shell that execs a stub instead of /usr/bin/syswrapper.sh.
			local dir = "/tmp/openuf_test_adoptshell_" .. tostring(os.time())
			os.execute("mkdir -p '" .. dir .. "'")
			local f = io.open("openuf/hook/adopt-shell.sh", "r")
			local src = f:read("*a")
			f:close()
			local n
			src, n = src:gsub("\nSYSWRAPPER=/usr/bin/syswrapper.sh\n",
				"\nSYSWRAPPER=" .. dir .. "/sw\n")
			assert_eq(n, 1, "the shell names its syswrapper in one assignment")
			f = io.open(dir .. "/adopt-shell.sh", "w")
			f:write(src)
			f:close()
			f = io.open(dir .. "/sw", "w")
			f:write('#!/bin/sh\necho "RAN $*"\n')
			f:close()
			os.execute("chmod +x '" .. dir .. "/sw'")
			local function run(cmd)
				local h = io.popen("sh '" .. dir .. "/adopt-shell.sh' -c '" .. cmd .. "' 2>&1")
				local out = h:read("*a")
				h:close()
				return out
			end
			local url = "http://192.0.2.1:8080/inform"
			local key = string.rep("ab", 16)
			local mac = "00:00:5e:00:53:01"
			local sw_path = dir .. "/sw"

			assert_contains(run("syswrapper.sh set-adopt " .. url .. " " .. key),
				"RAN set-adopt " .. url .. " " .. key, "the bare form")
			assert_contains(run(sw_path .. " set-adopt " .. url .. " " .. key),
				"RAN set-adopt " .. url .. " " .. key, "the absolute path 10.6 sends")
			assert_contains(run(sw_path .. " set-adopt " .. url .. " " .. key .. " " .. mac),
				"RAN set-adopt " .. url .. " " .. key .. " " .. mac, "the MAC is passed on")
			assert_contains(run(sw_path .. " set-adopt " .. url .. " " .. key .. " 00:00:5e:00:53"),
				"invalid mac", "a short MAC is refused")
			assert_contains(run(sw_path .. " set-adopt " .. url .. " " .. key .. " " .. mac .. " x"),
				"malformed command", "a sixth word is refused")
			assert_contains(run("/bin/sh -c id"), "not permitted", "other commands are refused")
			assert_true(run(sw_path .. " set-adopt " .. url .. " " .. key .. "; id")
				:find("RAN", 1, true) == nil, "no command chaining")
			os.execute("rm -rf '" .. dir .. "'")
		end
	},
	{
		-- Ours: the boundary stays as tight as before around the new forms.
		name = "adopt-shell: still refuses another binary path, a 16-char MAC, a MAC with other characters",
		fn = function()
			local dir = "/tmp/openuf_test_adoptshell2_" .. tostring(os.time())
			os.execute("mkdir -p '" .. dir .. "'")
			local f = io.open("openuf/hook/adopt-shell.sh", "r")
			local src = f:read("*a")
			f:close()
			local n
			src, n = src:gsub("\nSYSWRAPPER=/usr/bin/syswrapper.sh\n", "\nSYSWRAPPER=" .. dir .. "/sw\n")
			assert_eq(n, 1, "the shell names its syswrapper in one assignment")
			f = io.open(dir .. "/adopt-shell.sh", "w"); f:write(src); f:close()
			f = io.open(dir .. "/sw", "w"); f:write('#!/bin/sh\necho "RAN $*"\n'); f:close()
			os.execute("chmod +x '" .. dir .. "/sw'")
			local function run(cmd)
				local h = io.popen("sh '" .. dir .. "/adopt-shell.sh' -c '" .. cmd .. "' 2>&1")
				local out = h:read("*a")
				h:close()
				return out
			end
			local url, key = "http://192.0.2.1:8080/inform", string.rep("ab", 16)
			local sw = dir .. "/sw"
			local out = run("/tmp/evil/syswrapper.sh set-adopt " .. url .. " " .. key)
			assert_contains(out, "not permitted", "another directory's syswrapper.sh")
			assert_true(out:find("RAN", 1, true) == nil, "and nothing ran")
			assert_contains(run(sw .. " set-adopt " .. url .. " " .. key .. " 00:00:5e:00:53:0"),
				"invalid mac", "16 characters")
			assert_contains(run(sw .. " set-adopt " .. url .. " " .. key .. " 00:00:5e:00:53:0g"),
				"invalid mac", "a non-hex character")
			assert_contains(run(sw .. " set-inform " .. url .. " " .. key),
				"not permitted", "another subcommand under the absolute path")
			os.execute("rm -rf '" .. dir .. "'")
		end
	},
	-- ── set-inform ────────────────────────────────────────────────────────
	{
		name = "syswrapper: set-inform updates inform_url without touching authkey",
		fn = function()
			reset_state()
			-- Pre-set a custom authkey via adopt
			sw.cmd_set_adopt("http://old:8080/inform", "deadbeefdeadbeefdeadbeefdeadbeef")
			local key_before = state.load().authkey

			sw.cmd_set_inform("http://new-controller:8080/inform")
			local st = state.load()
			assert_eq(st.inform_url, "http://new-controller:8080/inform", "url updated")
			assert_eq(st.authkey, key_before, "authkey unchanged by set-inform")
		end
	},
	{
		name = "syswrapper: set-inform rejects invalid URL",
		fn = function()
			assert_false(sw.cmd_set_inform("not-a-url"), "rejected")
		end
	},
	-- ── reset-inform ──────────────────────────────────────────────────────
	{
		name = "syswrapper: reset-inform sets adopted=false and clears authkey",
		fn = function()
			reset_state()
			-- First adopt
			sw.cmd_set_adopt("http://10.0.0.1:8080/inform", "deadbeefdeadbeefdeadbeefdeadbeef")
			assert_true(state.load().adopted, "sanity: adopted before reset")

			sw.cmd_reset_inform()
			local st = state.load()
			assert_false(st.adopted,                        "adopted is false after reset")
			assert_eq(st.authkey, state.DEFAULT_KEY,        "authkey reset to default")
		end
	},
	{
		name = "syswrapper: reset-inform goes to the configured address, else the one in use, never back to unifi",
		fn = function()
			local function run(conf, inuse)
				reset_state()
				sw.cmd_set_adopt(inuse, "deadbeefdeadbeefdeadbeefdeadbeef")
				sw._set_conf_url(function() return conf end)
				local ok = sw.cmd_reset_inform()
				sw._set_conf_url(nil)
				return ok, state.load()
			end
			local ok, st = run("http://192.0.2.1:8080/inform", "http://192.0.2.9:8080/inform")
			assert_true(ok, "reset ok")
			assert_false(st.adopted, "still forgets the controller")
			assert_eq(st.authkey, state.DEFAULT_KEY, "key reset")
			assert_eq(st.inform_url, "http://192.0.2.1:8080/inform", "configured address wins")
			-- Forget, then a new address in Local Settings: the next start applies it (lab vm1, 12-06).
			assert_eq(st.conf_inform_url, "http://192.0.2.1:8080/inform", "configured address kept as seen")
			assert_true(state.apply_conf_url(st, "http://192.0.2.2:8080/inform"), "change after reset counts")
			assert_eq(st.inform_url, "http://192.0.2.2:8080/inform", "change after reset applied")
			_, st = run(state.DEFAULT_INFORM_URL, "http://192.0.2.9:8080/inform")
			assert_eq(st.inform_url, "http://192.0.2.9:8080/inform", "stock config: the address in use")
			_, st = run(nil, "http://192.0.2.9:8080/inform")
			assert_eq(st.inform_url, "http://192.0.2.9:8080/inform", "no config: the address in use")
		end
	},
	{
		name = "syswrapper: a refused or failed save is reported, never printed as success",
		fn = function()
			reset_state()
			local orig_save, orig_err, orig_out = state.save, io.stderr, io.stdout
			local err, out = {}, {}
			local ok, e = pcall(function()
				io.stderr = {write = function(_, t) err[#err + 1] = t end}
				io.stdout = {write = function(_, t) out[#out + 1] = t end}
				-- The daemon wrote the file between this process's load and save.
				state.save = function() return false end
				assert_false(sw.cmd_set_adopt("http://192.0.2.1:8080/inform",
					"deadbeefdeadbeefdeadbeefdeadbeef"), "set-adopt fails")
				assert_false(sw.cmd_set_inform("http://192.0.2.1:8080/inform"), "set-inform fails")
				assert_false(sw.cmd_reset_inform(), "reset-inform fails")
				-- No space / no directory: save raises.
				state.save = function() error("state.save: cannot write") end
				assert_false(sw.cmd_set_inform("http://192.0.2.1:8080/inform"), "a raise fails it too")
			end)
			state.save, io.stderr, io.stdout = orig_save, orig_err, orig_out
			if not ok then error(e, 0) end
			assert_eq(#out, 0, "no success line printed")
			assert_contains(table.concat(err), "state not saved", "the failure is said")
			assert_contains(table.concat(err), "cannot write", "with the reason")
		end
	},
	{
		name = "syswrapper: reads conf.lua's state_file as text, ignoring comments",
		fn = function()
			-- conf.lua cannot be dofile()d from the hook (its modelmap path is
			-- relative to /opt/openuf and the SSH session's cwd is anything),
			-- so the one assignment is read out of the file's text.
			local dir = "/tmp/openuf_test_sw_conf/"
			os.execute("mkdir -p " .. dir)
			local f = io.open(dir .. "conf.lua", "w")
			f:write('config = {\n'
				.. '\t-- state_file = "/etc/openuf/commented-out.json",\n'
				.. '\tinform_url = "http://unifi:8080/inform",\n'
				.. '\tstate_file = "/mnt/data/state.json",\n'
				.. '}\n')
			f:close()
			local got = sw._conf_opt(dir, "state_file")
			os.remove(dir .. "conf.lua")
			assert_eq(got, "/mnt/data/state.json", "the live assignment, not the comment")
			assert_nil(sw._conf_opt("/tmp/openuf_test_sw_nowhere/", "state_file"), "nil without a conf.lua")
		end
	},
	{
		name = "syswrapper: 11k-scan leaves two due times inside the hour, spread as UniFi firmware does",
		fn = function()
			local FILE = "/tmp/openuf_test_sysw_scan"
			os.remove(FILE)
			sw._set_scan_request_file(FILE)
			sw._set_clock(function() return 1000000 end)
			local asked = {}
			local function run(pick)
				asked = {}
				sw._set_rand(function(n) asked[#asked + 1] = n; return pick(n) end)
				local real = io.stdout
				io.stdout = {write = function() end}
				local ok = sw.cmd_11k_scan()
				io.stdout = real
				local f = io.open(FILE, "r")
				local body = f and f:read("*a")
				if f then f:close() end
				local due = {}
				for d in (body or ""):gmatch("%d+") do due[#due + 1] = tonumber(d) end
				return ok, due
			end

			local ok, low = run(function() return 0 end)
			local asked_low = asked
			local _, high = run(function(n) return n - 1 end)
			local asked_high = asked
			local _, mid = run(function() return 1000 end)

			-- The real source: in range, and not constant.
			local seen, inrange = {}, true
			for _ = 1, 50 do
				local v = sw._urandom_below(3590)
				if v < 0 or v >= 3590 or v ~= math.floor(v) then inrange = false end
				seen[v] = true
			end
			local distinct = 0
			for _ in pairs(seen) do distinct = distinct + 1 end

			os.remove(FILE)
			sw._set_rand(nil)
			sw._set_clock(nil)

			assert_true(ok, "succeeds")
			assert_eq(#low, 2, "two scans")
			assert_eq(low[1], 1000010, "the earliest is 10 s out")
			assert_eq(low[2], 1000020, "the second 10 s after the first")
			assert_eq(asked_low[1], 3590, "the first delay is drawn from the hour less 10 s")
			assert_eq(asked_low[2], 3580, "the second from what is left, less 10 s")
			assert_eq(high[1], 1000000 + 10 + 3589, "the latest first scan is just inside the hour")
			assert_eq(asked_high[2], 1, "which leaves the second no room to wander")
			assert_true(high[2] <= 1000000 + sw.SCAN_WINDOW + 10, "but it still lands at the window's end")
			assert_eq(mid[1], 1001010, "10 s + the random delay")
			assert_eq(mid[2], 1002020, "then 10 s + another")
			assert_true(inrange, "/dev/urandom gives integers in [0, n)")
			assert_true(distinct > 10, "that vary")

			-- An unwritable path fails loudly rather than pretending.
			sw._set_scan_request_file("/nonexistent-dir/x")
			local err = ""
			local rs = io.stderr
			io.stderr = {write = function(_, s) err = err .. s end}
			assert_false(sw.cmd_11k_scan(), "fails")
			io.stderr = rs
			assert_contains(err, "cannot write", "says so")
			sw._set_scan_request_file("/tmp/openuf-scan-request")
		end
	},
	{
		name = "syswrapper: dfs-reset leaves a stamped request for the daemon",
		fn = function()
			local FILE = "/tmp/openuf_test_sysw_dfs"
			os.remove(FILE)
			sw._set_dfs_request_file(FILE)
			sw._set_clock(function() return 1000000 end)
			local real = io.stdout
			io.stdout = {write = function() end}
			local ok = sw.cmd_dfs_reset()
			io.stdout = real
			local f = io.open(FILE, "r")
			local body = f and f:read("*a")
			if f then f:close() end
			os.remove(FILE)
			sw._set_clock(nil)
			assert_true(ok, "succeeds")
			-- One timestamp and nothing else: the hook does no radio work and
			-- holds no policy, so there is nothing else to pass on.
			assert_eq(body, "1000000\n", "the request is the time it was made")

			sw._set_dfs_request_file("/nonexistent-dir/x")
			local err = ""
			local rs = io.stderr
			io.stderr = {write = function(_, s) err = err .. s end}
			assert_false(sw.cmd_dfs_reset(), "an unwritable path fails")
			io.stderr = rs
			assert_contains(err, "cannot write", "and says so")
			sw._set_dfs_request_file("/tmp/openuf-dfs-reset-request")
		end
	},
}
