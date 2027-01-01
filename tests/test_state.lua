-- Tests for openuf/state.lua (state persistence).
-- Run from project root: lua tests/run_tests.lua

local state = dofile("openuf/state.lua")
local TMP = "/tmp/openuf_test_state.json"
local DEFKEY = state.DEFAULT_KEY

-- Helper: redirect state file to temp path for isolation
local function with_tmp(fn)
	state._state_file = TMP
	os.remove(TMP)
	local ok, err = pcall(fn)
	os.remove(TMP)
	state._state_file = "/etc/openuf/state.json"  -- restore
	if not ok then error(err, 2) end
end

return {
	{
		name = "state: load from missing file returns defaults",
		fn = function()
			with_tmp(function()
				local st = state.load()
				assert_eq(st.authkey,    DEFKEY,                      "authkey default")
				assert_eq(st.adopted,    false,                       "adopted default")
				assert_eq(st.cfgversion, "",                          "cfgversion default")
				assert_eq(st.inform_url, "http://unifi:8080/inform",  "inform_url default")
			end)
		end
	},
	{
		name = "state: save + load round-trip preserves all fields",
		fn = function()
			with_tmp(function()
				local saved = {
					authkey    = "aabbccddeeff00112233445566778899",
					adopted    = true,
					cfgversion = "abc123",
					inform_url = "http://10.0.0.1:8080/inform",
				}
				state.save(saved)
				local loaded = state.load()
				assert_eq(loaded.authkey,    saved.authkey,    "authkey round-trip")
				assert_eq(loaded.adopted,    saved.adopted,    "adopted round-trip")
				assert_eq(loaded.cfgversion, saved.cfgversion, "cfgversion round-trip")
				assert_eq(loaded.inform_url, saved.inform_url, "inform_url round-trip")
			end)
		end
	},
	{
		name = "state: load resets authkey to default when adopted=false",
		fn = function()
			with_tmp(function()
				-- Save a state that claims not-adopted but has a custom key
				state.save({
					authkey    = "deadbeefdeadbeefdeadbeefdeadbeef",
					adopted    = false,
					cfgversion = "",
					inform_url = "http://unifi:8080/inform",
				})
				local loaded = state.load()
				assert_eq(loaded.authkey, DEFKEY, "authkey reset to default when not adopted")
				assert_eq(loaded.adopted, false,  "adopted still false")
			end)
		end
	},
	{
		name = "state: load preserves custom authkey when adopted=true",
		fn = function()
			with_tmp(function()
				local custom = "aabbccddeeff00112233445566778899"
				state.save({
					authkey    = custom,
					adopted    = true,
					cfgversion = "v1",
					inform_url = "http://unifi:8080/inform",
				})
				local loaded = state.load()
				assert_eq(loaded.authkey, custom, "custom authkey preserved when adopted")
				assert_eq(loaded.adopted, true,   "adopted preserved")
			end)
		end
	},
	{
		name = "state: load refuses an authkey that is not 32 hex digits, and says so",
		fn = function()
			with_tmp(function()
				for _, bad in ipairs({"aabbcc", "zzbbccddeeff00112233445566778899",
				                      "aabbccddeeff00112233445566778899aa"}) do
					state.save({authkey = bad, adopted = true, cfgversion = "v1",
						inform_url = "http://unifi:8080/inform"})
					local real, buf = io.stderr, {}
					io.stderr = {write = function(_, s) buf[#buf + 1] = s end}
					local ok, loaded = pcall(state.load)
					io.stderr = real
					assert_true(ok, tostring(loaded))
					assert_eq(loaded.authkey, state.DEFAULT_KEY, "default key instead of " .. bad)
					assert_eq(loaded.adopted, false, "and unadopted, so a re-adoption's key is taken: " .. bad)
					assert_true(table.concat(buf):find("not 32 hex", 1, true) ~= nil, "logged for " .. bad)
				end
			end)
		end
	},
	{
		-- rename orders the names, not the data: without a flush first, a
		-- power cut on UBIFS leaves an empty state.json (= unadopted).
		name = "state: the temp file is flushed to disk before the rename",
		fn = function()
			with_tmp(function()
				local o_exec, o_rename, order = state._execute, os.rename, {}
				state._execute = function(c)
					if c:find("fsync '" .. TMP .. ".tmp'", 1, true)
						and c:find("|| sync '" .. TMP .. ".tmp'", 1, true) then
						order[#order + 1] = "flush"
					end
					return 0
				end
				os.rename = function(a, b) order[#order + 1] = "rename"; return o_rename(a, b) end
				local ok, err = pcall(state.save, {adopted = false, authkey = "x",
					cfgversion = "", inform_url = "http://x/inform"})
				state._execute, os.rename = o_exec, o_rename
				if not ok then error(err, 0) end
				assert_eq(table.concat(order, ","), "flush,rename", "flush first")
			end)
		end
	},
	{
		name = "state: reset sets adopted=false and clears authkey",
		fn = function()
			with_tmp(function()
				-- First save a custom adopted state
				state.save({
					authkey = "aabbccddeeff00112233445566778899",
					adopted = true,
					cfgversion = "v5",
					inform_url = "http://controller/inform",
				})
				-- Now reset
				local st = state.reset()
				assert_eq(st.authkey,    DEFKEY,                     "authkey reset")
				assert_eq(st.adopted,    false,                      "adopted reset")
				assert_eq(st.cfgversion, "",                         "cfgversion reset")
				assert_eq(st.inform_url, "http://unifi:8080/inform", "inform_url reset")
				-- Verify the file was also written
				local loaded = state.load()
				assert_eq(loaded.authkey, DEFKEY, "persisted authkey after reset")
			end)
		end
	},
	{
		name = "state: reset says whether the defaults reached the disk, and never raises",
		fn = function()
			with_tmp(function()
				local _, ok = state.reset()
				assert_true(ok, "written")
				local orig_save, orig_err = state.save, io.stderr
				local buf = {}
				io.stderr = {write = function(_, t) buf[#buf + 1] = t end}
				local okp, err = pcall(function()
					state.save = function() return false end
					local st, ok2 = state.reset()
					assert_eq(st.adopted, false, "the fresh table either way")
					assert_false(ok2, "a refused save is reported")
					state.save = function() error("state.save: cannot write to x") end
					local st3, ok3 = state.reset()
					assert_eq(st3.authkey, DEFKEY, "a raising save still hands back defaults")
					assert_false(ok3, "and reports it")
				end)
				state.save, io.stderr = orig_save, orig_err
				if not okp then error(err, 0) end
				assert_contains(table.concat(buf), "reset not saved", "the raise is logged")
			end)
		end
	},
	{
		name = "state: use_gcm field defaults to false and round-trips",
		fn = function()
			with_tmp(function()
				local st = state.load()
				assert_false(st.use_gcm, "use_gcm defaults to false")
				st.use_gcm = true
				st.adopted = true  -- need adopted=true to keep custom authkey
				state.save(st)
				local loaded = state.load()
				assert_true(loaded.use_gcm, "use_gcm round-trips as true")
				-- reset() must also clear use_gcm
				local fresh = state.reset()
				assert_false(fresh.use_gcm, "use_gcm cleared by reset")
			end)
		end
	},
	{
		name = "state: load from malformed JSON returns defaults",
		fn = function()
			with_tmp(function()
				local f = io.open(TMP, "w")
				f:write("this is not json {{{")
				f:close()
				-- The warning this emits is tested on its own below; keep
				-- the suite's output clean here.
				local real = io.stderr
				io.stderr = {write = function() end}
				local ok, st = pcall(state.load)
				io.stderr = real
				assert_true(ok, "load survives garbage")
				assert_eq(st.authkey, DEFKEY, "defaults on bad JSON")
				assert_eq(st.adopted, false,  "defaults on bad JSON")
			end)
		end
	},
	{
		name = "state: load says when the file was damaged, which is no Forget",
		fn = function()
			local orig, orig_err = state._state_file, io.stderr
			state._state_file = TMP
			io.stderr = {write = function() end}
			local function damaged(body)
				local f = io.open(TMP, "w"); f:write(body); f:close()
				return (select(2, state.load()))
			end
			local key = string.rep("ab", 16)
			local ok, err = pcall(function()
				assert_true(damaged('{"adopted":true,"auth'), "cut off")
				assert_true(damaged('{"adopted":true,"authkey":"abcd"}'), "a short key")
				assert_true(damaged('{"adopted":true}'), "adopted without a key")
				assert_nil(damaged('{"adopted":true,"authkey":"' .. key .. '"}'), "a good one")
				assert_nil(damaged('{"adopted":false}'), "a real Forget")
				assert_nil(damaged(""), "an empty file is normal (install.sh)")
				os.remove(TMP)
				assert_nil((select(2, state.load())), "no file")
			end)
			os.remove(TMP)
			state._state_file, io.stderr = orig, orig_err
			if not ok then error(err, 0) end
		end
	},
	{
		name = "state: sched_vaps_down (the WiFi Blackout Schedule's ledger) round-trips",
		fn = function()
			with_tmp(function()
				local st = state.load()
				st.adopted = true
				st.sched_vaps_down = {"phy0-ap1", "phy1-ap1"}
				state.save(st)
				local loaded = state.load()
				assert_eq(table.concat(loaded.sched_vaps_down or {}, " "), "phy0-ap1 phy1-ap1",
					"kept for a restart")
			end)
		end
	},
	{
		name = "state: sta_rates (per-client WiFi Speed Limits) round-trips",
		fn = function()
			with_tmp(function()
				local st = state.load()
				st.adopted = true
				st.sta_rates = {["de:ad:be:ef:00:02"] = {up = 2048, down = -1}}
				state.save(st)
				local loaded = state.load()
				local r = (loaded.sta_rates or {})["de:ad:be:ef:00:02"] or {}
				assert_eq(r.up, 2048, "kept for a restart")
				assert_eq(r.down, -1, "-1 too: it lifts the WLAN's cap")
			end)
		end
	},
	{
		name = "state: blocked_stas and upgrade_requested_* round-trip type-checked",
		fn = function()
			-- These load() type-checks existed but were never exercised: a
			-- valid table/string round-trips, a wrong-typed value on disk
			-- falls back to the default instead of poisoning the state.
			with_tmp(function()
				local st = state.load()
				st.adopted = true
				st.blocked_stas = {"aa:bb:cc:dd:ee:ff"}
				st.upgrade_requested_version = "6.8.2"
				st.upgrade_requested_url = "http://x/fw.bin"
				state.save(st)
				local loaded = state.load()
				assert_eq(loaded.blocked_stas[1], "aa:bb:cc:dd:ee:ff", "block list round-trips")
				assert_eq(loaded.upgrade_requested_version, "6.8.2", "version round-trips")
				assert_eq(loaded.upgrade_requested_url, "http://x/fw.bin", "url round-trips")

				local f = io.open(TMP, "w")
				f:write('{"adopted":false,"blocked_stas":"not-a-table",'
					.. '"upgrade_requested_version":42}')
				f:close()
				local bad = state.load()
				assert_eq(type(bad.blocked_stas), "table", "wrong-typed block list -> default table")
				assert_eq(#bad.blocked_stas, 0, "default block list is empty")
				assert_eq(bad.upgrade_requested_version, "", "wrong-typed version -> default")
			end)
		end
	},
	{
		name = "state: every field save() writes comes back from load()",
		fn = function()
			-- save() has always serialized the whole table while load() read
			-- back eight named fields, so everything else was written on
			-- every heartbeat and dropped on every start. The identity MAC
			-- (the previous-run comparison the HTTP 400 warning needs), the
			-- switch reversibility ledger, the IP Settings mode and the
			-- Locate/LED state all live here -- and USAGE.md has documented
			-- swvlan_backup and ip_mode as persisted all along.
			with_tmp(function()
				local st = state.load()
				st.adopted       = true
				st.mac           = "00:00:5e:00:53:1a"
				st.ip_mode       = "static"
				st.static_ip     = "10.0.0.20"
				st.static_dns    = {"10.0.0.1", "10.0.0.2"}
				st.swvlan_backup = {["1"] = "0t 1 2 3 4"}
				st.locating      = true
				st.led_enabled   = false
				st.atf_enabled   = false
				state.save(st)
				local loaded = state.load()
				assert_eq(loaded.mac, "00:00:5e:00:53:1a", "identity MAC round-trips")
				assert_eq(loaded.ip_mode, "static", "ip_mode round-trips")
				assert_eq(loaded.static_ip, "10.0.0.20", "static_ip round-trips")
				assert_eq(loaded.static_dns[2], "10.0.0.2", "static_dns list round-trips")
				assert_eq(loaded.swvlan_backup["1"], "0t 1 2 3 4", "switch ledger round-trips")
				assert_eq(loaded.locating, true, "locating round-trips")
				assert_eq(loaded.led_enabled, false, "an explicit false round-trips")
				assert_eq(loaded.atf_enabled, false, "a pushed Airtime Fairness off round-trips as false, not nil")
			end)
		end
	},
	{
		name = "state: a wrong-typed persisted field is dropped, whether or not it has a default",
		fn = function()
			-- state.json is edited by operators and written by syswrapper. A
			-- `locating: "no"` read as truthy would make the next start tear
			-- down a Locate that never happened; a `dsa_brlan_ports: "lan1"`
			-- would make restore() iterate a string.
			with_tmp(function()
				local f = io.open(TMP, "w")
				f:write('{"adopted":true,"authkey":"aabbccddeeff00112233445566778899",'
					.. '"locating":"no","dsa_brlan_ports":"lan1","led_enabled":true,'
					.. '"mac":42,"some_future_field":"kept"}')
				f:close()
				local st = state.load()
				assert_nil(st.locating, "wrong-typed locating is absent, not truthy")
				assert_nil(st.dsa_brlan_ports, "wrong-typed ledger is absent")
				assert_nil(st.mac, "wrong-typed mac is absent")
				assert_eq(st.led_enabled, true, "a well-typed neighbour survives")
				assert_eq(st.some_future_field, "kept", "an unknown field still passes through")
			end)
		end
	},
	{
		name = "state: a JSON null on disk is dropped rather than carried as a userdata",
		fn = function()
			with_tmp(function()
				local f = io.open(TMP, "w")
				f:write('{"adopted":true,"authkey":"aabbccddeeff00112233445566778899",'
					.. '"ip_mode":null,"static_ip":"10.0.0.20"}')
				f:close()
				local st = state.load()
				assert_nil(st.ip_mode, "null -> absent, not cjson.null")
				assert_eq(st.static_ip, "10.0.0.20", "the string next to it survives")
			end)
		end
	},
	{
		name = "state: save writes through a temp file and leaves none behind",
		fn = function()
			-- A truncated state.json is read as "defaults", i.e. unadopted with
			-- the well-known key -- so the write must be all-or-nothing. The
			-- temp file is a sibling (same filesystem, so rename is atomic)
			-- and must be gone once save() returns.
			with_tmp(function()
				state.save({adopted = true, authkey = "aabbccddeeff00112233445566778899",
					cfgversion = "", inform_url = "http://x/inform"})
				assert_nil(io.open(TMP .. ".tmp", "r"), "no temp file left behind")
				local f = io.open(TMP, "r")
				assert_not_nil(f, "state file written")
				local raw = f:read("*a"); f:close()
				assert_contains(raw, '"adopted":true', "with the new contents")
				-- and a second save replaces, not appends
				state.save({adopted = false, authkey = "x", cfgversion = "", inform_url = "u"})
				f = io.open(TMP, "r"); raw = f:read("*a"); f:close()
				assert_eq(select(2, raw:gsub("adopted", "")), 1, "exactly one document in the file")
			end)
		end
	},
	{
		name = "state: an unreadable non-empty file warns; an empty one is silent",
		fn = function()
			-- Defaults are still the right answer, but from the controller's
			-- side a device that lost its state looks factory-reset, so the
			-- log has to say why. An empty file is the normal pre-adoption
			-- state install.sh --bootstrap-adopt leaves behind and must not
			-- warn on every start.
			local function capture(fn)
				local buf, real = {}, io.stderr
				io.stderr = {write = function(_, s) buf[#buf + 1] = s end}
				local ok, err = pcall(fn)
				io.stderr = real
				if not ok then error(err, 0) end
				return table.concat(buf)
			end
			with_tmp(function()
				local f = io.open(TMP, "w"); f:write("garbage {{"); f:close()
				local out = capture(function() state.load() end)
				assert_contains(out, "not valid JSON", "corrupt file is named")
				assert_contains(out, "unadopted", "and the consequence spelled out")
				f = io.open(TMP, "w"); f:write(""); f:close()
				assert_eq(capture(function() state.load() end), "", "empty file: no warning")
			end)
		end
	},

	{
		-- conf.lua's inform_url was documented as the first-boot URL and read
		-- by nothing -- defaults() carried its own hardcoded copy, so editing
		-- conf.lua moved no traffic, while install.sh parsed that key to
		-- decide whether an https:// controller needed luasec.
		name = "state: DEFAULT_INFORM_URL supplies the first-boot URL and yields to state.json",
		fn = function()
			local orig_default = state.DEFAULT_INFORM_URL
			with_tmp(function()
				local path = TMP
				state.DEFAULT_INFORM_URL = "https://unifi.example.com:8443/inform"

				-- No file at all: the conf.lua-supplied default is what a fresh
				-- device informs to.
				os.remove(path)
				assert_eq(state.load().inform_url,
					"https://unifi.example.com:8443/inform",
					"first boot uses the configured URL")

				-- A file with no inform_url is the same case.
				local f = io.open(path, "w")
				f:write('{"adopted":false}')
				f:close()
				assert_eq(state.load().inform_url,
					"https://unifi.example.com:8443/inform",
					"a state file without a URL still falls back to it")

				-- An adopted device keeps whatever the controller assigned:
				-- the default must never override a stored URL.
				f = io.open(path, "w")
				f:write('{"adopted":true,"authkey":"'
					.. string.rep("a", 32) .. '","inform_url":"http://10.0.0.5:8080/inform"}')
				f:close()
				assert_eq(state.load().inform_url, "http://10.0.0.5:8080/inform",
					"a controller-assigned URL wins over the default")
			end)
			state.DEFAULT_INFORM_URL = orig_default
		end
	},
	{
		name = "state: a block list saved as an object loads back as a list",
		fn = function()
			-- The lab image's cjson keeps decoded {} tagged as an object, so
			-- {} + one append was saved as {"1":mac}. Loaded raw, that is a
			-- string key ipairs never sees: nft came up empty after a restart.
			with_tmp(function()
				local f = io.open(TMP, "w")
				f:write('{"adopted":true,"blocked_stas":{"2":"aa:bb:cc:dd:ee:02",'
					.. '"1":"aa:bb:cc:dd:ee:01","x":"junk","3":7}}')
				f:close()
				local st = state.load()
				local got = {}
				for _, m in ipairs(st.blocked_stas) do got[#got + 1] = m end
				assert_eq(table.concat(got, ","), "aa:bb:cc:dd:ee:01,aa:bb:cc:dd:ee:02",
					"numbered entries come back in order; junk dropped")
				st.blocked_stas[#st.blocked_stas + 1] = "aa:bb:cc:dd:ee:03"
				state.save(st)
				f = io.open(TMP, "r")
				local raw = f:read("*a")
				f:close()
				assert_true(raw:find('"blocked_stas":["aa:bb:cc:dd:ee:01","aa:bb:cc:dd:ee:02","aa:bb:cc:dd:ee:03"]', 1, true) ~= nil,
					"saved back as a JSON array")
			end)
		end
	},
	{
		name = "state: a write or close that fails (full overlay) keeps the previous state file",
		fn = function()
			with_tmp(function()
				local good = { authkey = "aabbccddeeff00112233445566778899", adopted = true,
					cfgversion = "abc123", inform_url = "http://unifi:8080/inform" }
				state.save(good)
				local before = io.open(TMP):read("*a")
				local real_open = io.open
				for _, failing in ipairs({ "write", "close" }) do
					-- A full jffs2/ubifs overlay opens the file fine and fails
					-- the write, or the flush at close.
					io.open = function(path, mode)
						if path == TMP .. ".tmp" then
							return {
								write = function()
									if failing == "write" then return nil, "No space left on device" end
									return true
								end,
								close = function()
									if failing == "close" then return nil, "No space left on device" end
									return true
								end,
							}
						end
						return real_open(path, mode)
					end
					local ok, err = pcall(state.save, { authkey = DEFKEY, adopted = false })
					io.open = real_open
					assert_false(ok, failing .. " failure raises")
					assert_contains(err, "No space left on device", "reason in the error")
					assert_eq(io.open(TMP):read("*a"), before, "old file untouched after a failed " .. failing)
					local st = state.load()
					assert_true(st.adopted, "still adopted after a failed " .. failing)
					assert_eq(st.authkey, good.authkey, "authkey kept")
				end
			end)
		end
	},
	{
		name = "state: save leaves a file another process wrote since the last read alone",
		fn = function()
			-- The daemon's in-memory table, reloaded from a reset-inform's
			-- defaults, must not overwrite the set-inform that followed it.
			with_tmp(function()
				state.save({adopted = false, inform_url = "http://unifi:8080/inform"})
				local daemon = state.load()
				local f = io.open(TMP, "w")
				f:write('{"adopted":false,"inform_url":"http://10.0.0.5:8080/inform"}')
				f:close()
				local real_stderr = io.stderr
				local logged = {}
				io.stderr = {write = function(_, s) logged[#logged + 1] = s end}
				local ok, res = pcall(state.save, daemon)
				io.stderr = real_stderr
				assert_true(ok, "no raise")
				assert_false(res, "save refused")
				assert_contains(table.concat(logged), "another process", "logged once")
				assert_eq(state.load().inform_url, "http://10.0.0.5:8080/inform",
					"the set-inform stands")
				-- Once read back, this process may write again.
				assert_true(state.save(state.load()), "save after the reload")
			end)
		end
	},
	{
		name = "state: a file created by another process after a missing-file load is kept",
		fn = function()
			with_tmp(function()
				local daemon = state.load()
				local f = io.open(TMP, "w")
				f:write('{"adopted":false,"inform_url":"http://10.0.0.5:8080/inform"}')
				f:close()
				local real_stderr = io.stderr
				io.stderr = {write = function() end}
				local res = state.save(daemon)
				io.stderr = real_stderr
				assert_false(res, "save refused")
				assert_eq(state.load().inform_url, "http://10.0.0.5:8080/inform", "kept")
			end)
		end
	},
	{
		-- state.json holds the authkey. A save makes a new file (temp +
		-- rename), which took the daemon's umask: 0644, world-readable.
		name = "state: a saved state.json is 0600",
		fn = function()
			with_tmp(function()
				state.share_gid = nil
				state.save({adopted = true, authkey = "aabbccddeeff00112233445566778899",
					cfgversion = "", inform_url = "http://x/inform"})
				-- ls -l, not stat -c (GNU only); sub(1, 10) drops macOS's @ or +.
				local h = io.popen("ls -l '" .. TMP .. "'")
				local mode = (h:read("*l") or ""):sub(1, 10); h:close()
				assert_eq(mode, "-rw-------", "owner only")
			end)
		end
	},
	{
		-- The body holds the authkey: the mode must be on the file before any
		-- of it is written, or it sits at the umask's 0644 for a moment.
		name = "state: the temp file is made owner-only before the body is written",
		fn = function()
			with_tmp(function()
				local o_exec, size = state._execute, nil
				state._execute = function(c)
					if size == nil and c:find("chmod", 1, true) then
						local f = io.open(TMP .. ".tmp", "rb")
						size = #f:read("*a"); f:close()
					end
					return 0
				end
				local ok, err = pcall(state.save, {adopted = true, authkey = "aabbccddeeff00112233445566778899",
					cfgversion = "", inform_url = "http://x/inform"})
				state._execute = o_exec
				if not ok then error(err, 0) end
				assert_eq(size, 0, "temp file still empty when the mode is set")
			end)
		end
	},
	{
		-- syswrapper loads state.lua by absolute path, as root, from the
		-- caller's cwd: util.lua must come from beside it, not from there.
		name = "state: loads from another working directory and ignores a util.lua planted there",
		fn = function()
			local pwd = io.popen("pwd"); local root = pwd:read("*l"); pwd:close()
			local dir = os.tmpname(); os.remove(dir)
			assert_eq(os.execute("mkdir -p " .. dir), 0, "mkdir")
			local f = io.open(dir .. "/util.lua", "w")
			f:write("PLANTED = true return {}\n"); f:close()
			local lua = (arg and arg[-1]) or "lua"
			local p = io.popen("cd " .. dir .. " && " .. lua .. " -e 'package.loaded[\"openuf.util\"]=nil; "
				.. "local s = dofile(\"" .. root .. "/openuf/state.lua\"); print(PLANTED == nil and type(s.save))' 2>&1")
			local out = p:read("*a"); p:close()
			os.execute("rm -rf " .. dir)
			assert_contains(out, "function", "state.lua loads from a foreign cwd: " .. out)
		end
	},
	{
		-- The SSH bootstrap account reads and writes state.json through its
		-- group (openuf-bootstrap.sh: root:<gid> 0660). A save must keep that.
		name = "state: with a bootstrap group the file is 0660 in that group, before the rename",
		fn = function()
			with_tmp(function()
				local o_exec, cmds = state._execute, {}
				state._execute = function(c) cmds[#cmds + 1] = c; return 0 end
				state.share_gid = 900
				local ok, err = pcall(state.save, {adopted = false, authkey = "aabbccddeeff00112233445566778899",
					cfgversion = "", inform_url = "http://x/inform"})
				state._execute, state.share_gid = o_exec, nil
				if not ok then error(err, 0) end
				assert_eq(#cmds, 2, "mode, then flush")
				local q = "'" .. TMP .. ".tmp'"
				assert_eq(cmds[1], "chgrp 900 " .. q .. " && chmod 660 " .. q .. " || chmod 600 " .. q,
					"on the temp file, owner-only when the group is gone")
				assert_eq(cmds[2], "fsync " .. q .. " 2>/dev/null || sync " .. q .. " 2>/dev/null",
					"then flushed")
			end)
		end
	},
	{
		-- syswrapper set-inform / reset-inform run as root with no share_gid.
		-- A 0600 file there locked the bootstrap account out until the daemon
		-- next saved, and the account's set-adopt then read defaults().
		name = "state: a save that does not know the group keeps the account's group of the file in place",
		fn = function()
			with_tmp(function()
				local o_exec, o_popen, cmds, lines = state._execute, state._popen, {}, {}
				local listing
				-- flush commands are dropped: only the mode commands are checked
				state._execute = function(c)
					if not c:find("^fsync") then cmds[#cmds + 1] = c end
					return 0
				end
				state._popen = function(c)
					lines[#lines + 1] = c
					return {read = function() return listing end, close = function() end}
				end
				local q = "'" .. TMP .. ".tmp'"
				local st = {adopted = false, authkey = "aabbccddeeff00112233445566778899",
					cfgversion = "", inform_url = "http://x/inform"}
				local function save_fresh()
					-- a save of unchanged state may be skipped; force a write
					st.cfgversion = tostring(#cmds)
					state.save(st)
				end
				local ok, err = pcall(function()
					state.share_gid = nil
					listing = "-rw-rw----    1 0        902            10 Jan  1 00:00 " .. TMP
					save_fresh()
					assert_eq(lines[1], "ls -ln '" .. TMP .. "' 2>/dev/null", "looks at state.json")
					assert_eq(cmds[1], "chgrp 902 " .. q .. " && chmod 660 " .. q .. " || chmod 600 " .. q,
						"the account can still read and write it")
					listing = "-rw-------    1 0        902            10 Jan  1 00:00 " .. TMP
					save_fresh()
					assert_eq(cmds[2], "chmod 600 " .. q, "not group-readable before: owner-only")
					listing = "-rw-r--r--    1 0        0              10 Jan  1 00:00 " .. TMP
					save_fresh()
					assert_eq(cmds[3], "chmod 600 " .. q, "an old root:root 0644 file: owner-only")
					listing = nil
					save_fresh()
					assert_eq(cmds[4], "chmod 600 " .. q, "no file yet: owner-only")
					state.share_gid = false
					listing = "-rw-rw----    1 0        902            10 Jan  1 00:00 " .. TMP
					save_fresh()
					assert_eq(#lines, 4, "false (no account) does not look")
					assert_eq(cmds[5], "chmod 600 " .. q, "no account: owner-only again")
				end)
				state._execute, state._popen, state.share_gid = o_exec, o_popen, nil
				if not ok then error(err, 0) end
			end)
		end
	},
	{
		name = "state: upgrade_accepted_uptime defaults to 0 and is a number",
		fn = function()
			with_tmp(function()
				local f = io.open(TMP, "w")
				f:write('{"adopted":true,"authkey":"aabbccddeeff00112233445566778899"}')
				f:close()
				assert_eq(state.load().upgrade_accepted_uptime, 0, "absent: 0")
				f = io.open(TMP, "w")
				f:write('{"adopted":true,"upgrade_accepted_uptime":"soon"}')
				f:close()
				assert_eq(state.load().upgrade_accepted_uptime, 0, "wrong type: the default")
			end)
		end
	},
	{
		name = "state: a changed configured controller address moves the AP; an unchanged or first-seen one does not",
		fn = function()
			local st = {inform_url = "http://192.0.2.9:8080/inform"}
			assert_true(state.apply_conf_url(st, "http://192.0.2.1:8080/inform"), "first run: recorded")
			assert_eq(st.inform_url, "http://192.0.2.9:8080/inform", "first run never moves an adopted AP")
			assert_false(state.apply_conf_url(st, "http://192.0.2.1:8080/inform"), "unchanged: nothing")
			assert_eq(st.inform_url, "http://192.0.2.9:8080/inform", "the controller's address stays")
			assert_true(state.apply_conf_url(st, "http://192.0.2.2:8080/inform"), "changed: applied")
			assert_eq(st.inform_url, "http://192.0.2.2:8080/inform", "the new configured address")
			assert_false(state.apply_conf_url(st, nil), "no configuration: nothing")
			assert_false(state.apply_conf_url(st, "unifi"), "not a URL: nothing")
			assert_eq(st.inform_url, "http://192.0.2.2:8080/inform", "unchanged by junk")
		end
	},
	{
		name = "state: reset(url) keeps the given address, reset() the default",
		fn = function()
			local saved = state._state_file
			state._state_file = "/tmp/openuf_test_state_reset.json"
			local a = state.reset("http://192.0.2.1:8080/inform")
			local b = state.reset("not a url")
			local c = state.reset()
			os.remove(state._state_file)
			state._state_file = saved
			assert_eq(a.inform_url, "http://192.0.2.1:8080/inform", "given URL")
			assert_eq(b.inform_url, state.DEFAULT_INFORM_URL, "junk falls back to the default")
			assert_eq(c.inform_url, state.DEFAULT_INFORM_URL, "default")
			assert_eq(a.authkey, state.DEFAULT_KEY, "still a reset")
		end
	},
}
