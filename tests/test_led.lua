-- Tests for openuf/led.lua (locate LED sysfs control).
-- Run from project root: lua tests/run_tests.lua

local led = dofile("openuf/led.lua")

local function with_capture(fn, trigger, max)
	local writes = {}
	local orig_w, orig_r = led._write_file, led._read_file
	led._write_file = function(path, contents)
		writes[#writes + 1] = {path = path, contents = contents}
		return true
	end
	-- What sysfs really returns: every available trigger, the active one in
	-- brackets, and the LED's max_brightness. nil means the file could not
	-- be read at all.
	led._read_file = function(path)
		if trigger and path:find("/trigger", 1, true) then return trigger end
		if max and path:find("/max_brightness", 1, true) then return max end
		return nil
	end
	led._saved_trigger, led._default_trigger = {}, {}
	local ok, err = pcall(fn, writes)
	led._write_file, led._read_file = orig_w, orig_r
	led._saved_trigger, led._default_trigger = {}, {}
	if not ok then error(err, 2) end
end

return {
	{
		name = "led: LED off also darkens the other colours of the same LED, on puts them back",
		fn = function()
			-- JioRouter AX6000: one LED, three colours. openUF owns green;
			-- OpenWrt's running LED is red, so "LED off" left it lit.
			local fs = {
				["green:status"] = {t = "none", b = "1"},
				["red:status"] = {t = "none", b = "1"},
				["blue:status"] = {t = "none", b = "0"},
				["mt76-phy0"] = {t = "phy0tpt", b = "0"},
			}
			local orig_w, orig_r, orig_l = led._write_file, led._read_file, led._list_leds
			led._list_leds = function() return {"blue:status", "green:status", "mt76-phy0", "red:status"} end
			led._write_file = function(path, v)
				local n, f = path:match("/sys/class/leds/([^/]+)/(%a+)$")
				if f == "trigger" then fs[n].t = v elseif f == "brightness" then fs[n].b = v end
				return true
			end
			led._read_file = function(path)
				local n, f = path:match("/sys/class/leds/([^/]+)/([%a_]+)$")
				if f == "trigger" then return "none timer [" .. fs[n].t .. "]\n" end
				if f == "brightness" then return fs[n].b .. "\n" end
				if f == "max_brightness" then return "1\n" end
			end
			led._saved_trigger, led._default_trigger, led._siblings = {}, {}, {}
			local ok, err = pcall(function()
				led.set_enabled("green:status", false)
				led.set_enabled("green:status", false)   -- every push repeats it
				assert_eq(fs["red:status"].b, "0", "red off with green")
				assert_eq(fs["blue:status"].b, "0", "blue stays off")
				assert_eq(fs["mt76-phy0"].t, "phy0tpt", "a radio LED is not a sibling")
				led.set_enabled("green:status", true)
				assert_eq(fs["red:status"].b, "1", "red back on")
				assert_eq(fs["blue:status"].b, "0", "blue back to off, not lit")
				assert_eq(fs["green:status"].b, "1", "green on")
			end)
			led._write_file, led._read_file, led._list_leds = orig_w, orig_r, orig_l
			led._saved_trigger, led._default_trigger, led._siblings = {}, {}, {}
			if not ok then error(err, 0) end
		end
	},
	{
		name = "led: locate_start returns false with nil led_path (no-op)",
		fn = function()
			assert_false(led.locate_start(nil), "no-op without led_path")
		end
	},
	{
		name = "led: locate_stop returns false with nil led_path (no-op)",
		fn = function()
			assert_false(led.locate_stop(nil), "no-op without led_path")
		end
	},
	{
		name = "led: locate_start writes timer trigger and blink delays",
		fn = function()
			with_capture(function(writes)
				local ok = led.locate_start("/sys/class/leds/test")
				assert_true(ok, "locate_start returns true")
				assert_eq(#writes, 3, "three sysfs writes")
				assert_eq(writes[1].path, "/sys/class/leds/test/trigger", "trigger path")
				assert_eq(writes[1].contents, "timer", "trigger set to timer")
				assert_eq(writes[2].path, "/sys/class/leds/test/delay_on", "delay_on path")
				assert_eq(writes[2].contents, "250", "blink on-phase is 250ms")
				assert_eq(writes[3].path, "/sys/class/leds/test/delay_off", "delay_off path")
				assert_eq(writes[3].contents, "250", "blink off-phase is 250ms")
			end)
		end
	},
	{
		name = "led: locate_stop writes trigger=none",
		fn = function()
			with_capture(function(writes)
				local ok = led.locate_stop("/sys/class/leds/test")
				assert_true(ok, "locate_stop returns true")
				assert_eq(#writes, 1, "one sysfs write")
				assert_eq(writes[1].path, "/sys/class/leds/test/trigger", "trigger path")
				assert_eq(writes[1].contents, "none", "trigger cleared")
			end)
		end
	},
	{
		name = "led: set_enabled returns false with nil led_path (no-op)",
		fn = function()
			assert_false(led.set_enabled(nil, true), "no-op without led_path")
		end
	},
	{
		name = "led: set_enabled(true) writes trigger=none and the LED's own max_brightness",
		fn = function()
			-- "1" used to be hardcoded, which is full scale on a GPIO LED and
			-- 0.4 % on the Deco M5's lp5521 (max_brightness 255): the case
			-- light went dark the moment openUF took the LED over, and Locate
			-- blinked at the same level since the timer trigger blinks at the
			-- current brightness. The ceiling is read from sysfs.
			with_capture(function(writes)
				local ok = led.set_enabled("/sys/class/leds/test", true)
				assert_true(ok, "set_enabled returns true")
				assert_eq(#writes, 2, "two sysfs writes")
				assert_eq(writes[1].path, "/sys/class/leds/test/trigger", "trigger path")
				assert_eq(writes[1].contents, "none", "trigger cleared")
				assert_eq(writes[2].path, "/sys/class/leds/test/brightness", "brightness path")
				assert_eq(writes[2].contents, "255", "brightness is the LED's full scale")
			end, nil, "255\n")
		end
	},
	{
		name = "led: set_enabled(true) falls back to brightness=1 when max_brightness is unreadable",
		fn = function()
			-- A GPIO LED answers 1 and gets 1; a sysfs with no readable
			-- ceiling, or a garbage one, keeps the old GPIO full-scale value
			-- rather than writing nothing.
			with_capture(function(writes)
				led.set_enabled("/sys/class/leds/test", true)
				assert_eq(writes[2].contents, "1", "brightness on, GPIO scale")
			end)
			with_capture(function(writes)
				led.set_enabled("/sys/class/leds/test", true)
				assert_eq(writes[2].contents, "1", "a non-numeric ceiling is ignored")
			end, nil, "lots\n")
			with_capture(function(writes)
				led.set_enabled("/sys/class/leds/test", true)
				assert_eq(writes[2].contents, "1", "a GPIO LED's own 1 is 1")
			end, nil, "1\n")
		end
	},
	{
		name = "led: set_enabled off then on restores the board's own trigger",
		fn = function()
			-- AX3000T: the only LED is mt76-phy0 on phy0tpt. A fake sysfs
			-- whose trigger file reflects what was last written to it.
			local active = "phy0tpt"
			local writes = {}
			local orig_w, orig_r = led._write_file, led._read_file
			led._write_file = function(path, contents)
				writes[#writes + 1] = {path = path, contents = contents}
				if path:find("/trigger", 1, true) then active = contents end
				return true
			end
			led._read_file = function(path)
				if path:find("/trigger", 1, true) then
					return "none timer [" .. active .. "] phy1tpt"
				end
				if path:find("/max_brightness", 1, true) then return "255" end
			end
			led._default_trigger = {}
			local ok, err = pcall(function()
				local p = "/sys/class/leds/mt76-phy0"
				led.set_enabled(p, false)
				assert_eq(active, "none", "off clears the trigger")
				assert_eq(writes[2].contents, "0", "off is brightness 0")
				led.set_enabled(p, true)
				assert_eq(active, "phy0tpt", "on restores the board's trigger, not none")
				assert_eq(writes[4].contents, "255", "at full scale")
				-- Locate's blink is never taken for the default.
				led._default_trigger = {}
				active = "timer"
				led.set_enabled(p, true)
				assert_eq(active, "none", "timer is not a default; unknown stays none")
			end)
			led._write_file, led._read_file = orig_w, orig_r
			led._default_trigger = {}
			if not ok then error(err, 0) end
		end
	},
	{
		name = "led: set_enabled(false) writes brightness=0",
		fn = function()
			with_capture(function(writes)
				led.set_enabled("/sys/class/leds/test", false)
				assert_eq(writes[2].contents, "0", "brightness off")
			end)
		end
	},

	-- dev.conf.led shapes. The modelmaps disagreed historically (one nil, one
	-- a {name, desc, sysfs} table) while led.lua concatenated the value
	-- directly, so a Locate click threw "attempt to concatenate a table
	-- value" out of handle_response -- which inform.lua does not pcall, so it
	-- killed the daemon. All shapes now resolve, and an unusable one no-ops.
	{
		name = "led: bare LED name resolves under /sys/class/leds",
		fn = function()
			with_capture(function(writes)
				assert_true(led.locate_start("tp-link:green:system"), "resolves")
				assert_eq(writes[1].path,
					"/sys/class/leds/tp-link:green:system/trigger",
					"bare name gets the sysfs root prefix")
			end)
		end
	},
	{
		name = "led: full sysfs path is used as-is",
		fn = function()
			with_capture(function(writes)
				led.locate_start("/sys/class/leds/x:green:y")
				assert_eq(writes[1].path, "/sys/class/leds/x:green:y/trigger",
					"path passed through unchanged")
			end)
		end
	},
	{
		name = "led: legacy {sysfs=...} modelmap table is accepted",
		fn = function()
			with_capture(function(writes)
				local t = {name = "uf_status", desc = "UF Status LED",
					sysfs = "tp-link:green:system"}
				assert_true(led.set_enabled(t, true), "table resolves")
				assert_eq(writes[1].path,
					"/sys/class/leds/tp-link:green:system/trigger",
					"sysfs field extracted and prefixed")
			end)
		end
	},
	{
		name = "led: unusable led config no-ops instead of throwing",
		fn = function()
			for _, bad in ipairs({42, true, "", {}, {sysfs = 7}}) do
				assert_false(led.locate_start(bad), "locate_start no-op")
				assert_false(led.locate_stop(bad), "locate_stop no-op")
				assert_false(led.set_enabled(bad, true), "set_enabled no-op")
			end
		end
	},
	{
		name = "led: locate restores the trigger the LED was already driving",
		fn = function()
			-- On a board whose only driveable LED belongs to a radio -- the
			-- AX3000T has nothing but mt76-phy0/mt76-phy1 -- ending Locate
			-- with a blanket "none" permanently kills the throughput blink.
			-- A transient identify action must not make a one-way change.
			with_capture(function(writes)
				led.locate_start("/sys/class/leds/mt76-phy0")
				assert_eq(writes[1].contents, "timer", "Locate still blinks")
				led.locate_stop("/sys/class/leds/mt76-phy0")
				assert_eq(writes[#writes].path,
					"/sys/class/leds/mt76-phy0/trigger", "trigger written back")
				assert_eq(writes[#writes].contents, "phy0tpt",
					"and it is the trigger the LED had, not none")
			end, "none timer heartbeat netdev [phy0tpt] phy1tpt\n")
		end
	},
	{
		name = "led: a second locate_start keeps the first snapshot, not the blink",
		fn = function()
			-- A sysfs that follows the writes: after the first start the LED
			-- really is on "timer".
			local cur = "phy0tpt"
			local orig_w, orig_r = led._write_file, led._read_file
			led._write_file = function(path, v)
				if path:find("/trigger$") then cur = v end
				return true
			end
			led._read_file = function(path)
				if path:find("/trigger$") then return "none [" .. cur .. "] timer phy0tpt\n" end
				return nil
			end
			led._saved_trigger = {}
			local ok, err = pcall(function()
				local _, p1 = led.locate_start("mt76-phy0")
				local _, p2 = led.locate_start("mt76-phy0")
				assert_eq(p1, "phy0tpt", "first start: the trigger it took over")
				assert_eq(p2, "phy0tpt", "second start hands back the same, not timer")
				led.locate_stop("mt76-phy0")
				assert_eq(cur, "phy0tpt", "one stop restores the original trigger")
			end)
			led._write_file, led._read_file = orig_w, orig_r
			led._saved_trigger = {}
			if not ok then error(err, 0) end
		end
	},
	{
		name = "led: locate_stop falls back to none when the trigger is unreadable",
		fn = function()
			-- Unknown previous state is the one case where the old blanket
			-- write is still the right answer: leaving the LED on the timer
			-- would blink forever.
			with_capture(function(writes)
				led.locate_start("/sys/class/leds/test")
				led.locate_stop("/sys/class/leds/test")
				assert_eq(writes[#writes].contents, "none", "falls back to none")
			end)   -- no trigger file
			-- Present but with nothing bracketed: same fallback.
			with_capture(function(writes)
				led.locate_start("/sys/class/leds/test")
				led.locate_stop("/sys/class/leds/test")
				assert_eq(writes[#writes].contents, "none", "no active trigger -> none")
			end, "none timer heartbeat\n")
		end
	},
	{
		name = "led: a second locate_stop does not re-restore a stale trigger",
		fn = function()
			-- The snapshot is consumed by the stop that uses it. A stop with
			-- no preceding start (a restart mid-Locate, a duplicate response)
			-- must not write back whatever the last Locate happened to see.
			with_capture(function(writes)
				led.locate_start("/sys/class/leds/mt76-phy0")
				led.locate_stop("/sys/class/leds/mt76-phy0")
				led.set_enabled("/sys/class/leds/mt76-phy0", false)
				local before = #writes
				led.locate_stop("/sys/class/leds/mt76-phy0")
				assert_eq(#writes, before + 1, "one write")
				assert_eq(writes[#writes].contents, "none",
					"and it is none, not the trigger from the earlier Locate")
			end, "none timer [phy0tpt]\n")
		end
	},
	{
		name = "led: the snapshot is handed back to the caller to persist",
		fn = function()
			-- set-locate and unset-locate are two independent commands with
			-- nothing bounding the gap, so a restart lands between them
			-- easily. The process that stops the blink is then not the one
			-- that started it and has nothing remembered -- only the caller's
			-- persisted copy knows what the LED was on.
			with_capture(function(writes)
				local ok, prev = led.locate_start("/sys/class/leds/mt76-phy0")
				assert_true(ok, "locate_start still reports success")
				assert_eq(prev, "phy0tpt", "and hands back what it snapshotted")

				-- A fresh process: no in-memory snapshot at all.
				led._saved_trigger = {}
				led.locate_stop("/sys/class/leds/mt76-phy0", prev)
				assert_eq(writes[#writes].contents, "phy0tpt",
					"the persisted trigger restores it across the gap")
			end, "none timer [phy0tpt] phy1tpt\n")
		end
	},
	{
		name = "led: a snapshot of the blink itself is refused, from either source",
		fn = function()
			-- What a second locate_start records when an earlier Locate is
			-- still running: "timer" is the blink, not a thing to restore.
			-- Observed on real hardware -- an AX3000T's radio LED stayed on
			-- the identify blink across three Locate cycles, each one
			-- faithfully restoring what the last had left behind.
			with_capture(function(writes)
				local _, prev = led.locate_start("/sys/class/leds/mt76-phy0")
				assert_eq(prev, "timer", "it does snapshot what it found")
				led.locate_stop("/sys/class/leds/mt76-phy0")
				assert_eq(writes[#writes].contents, "none",
					"but stopping falls back to none rather than re-blinking")
			end, "none [timer] phy0tpt\n")

			-- Same refusal for a persisted one, which is where a stale
			-- snapshot actually survives long enough to do damage.
			with_capture(function(writes)
				led.locate_stop("/sys/class/leds/mt76-phy0", "timer")
				assert_eq(writes[#writes].contents, "none", "persisted 'timer' refused too")
			end, "none timer [phy0tpt]\n")
		end
	},
	{
		name = "led: locate_active tells a caller whether there is a blink to undo",
		fn = function()
			-- The question a restarting daemon has to answer before touching
			-- anything: state says "locating", but did the DEVICE reboot (the
			-- kernel already restored the LED's own trigger) or only the
			-- daemon (the blink is still running)? Writing none in the first
			-- case destroys a perfectly good activity light.
			with_capture(function()
				assert_true(led.locate_active("/sys/class/leds/mt76-phy0"),
					"still blinking -> there is something to undo")
			end, "none [timer] phy0tpt\n")
			with_capture(function()
				assert_false(led.locate_active("/sys/class/leds/mt76-phy0"),
					"back on its own trigger -> leave it alone")
			end, "none timer [phy0tpt]\n")
			-- Unreadable, and no LED configured at all.
			with_capture(function()
				assert_false(led.locate_active("/sys/class/leds/mt76-phy0"),
					"unreadable trigger -> do not touch")
			end)
			assert_false(led.locate_active(nil), "no LED configured -> false, not a crash")
		end
	},
	{
		name = "led: look follows UniFi's status table (help.ui.com 204910134)",
		fn = function()
			-- steady white = ready for adoption, steady blue = adopted,
			-- blue flashing off every 5 s = lost connection, rapid blue = Locate.
			assert_eq(led.look({adopted = false}, {}), "white", "not adopted")
			assert_eq(led.look({adopted = true}, {last_ok = 20, last_fail = 10}), "blue", "adopted, last inform ok")
			assert_eq(led.look({adopted = true}, {}), "blue", "adopted, no inform yet")
			assert_eq(led.look({adopted = true}, {last_ok = 10, last_fail = 20}), "blue_lost", "last inform failed")
			assert_eq(led.look({adopted = false}, {last_ok = 0, last_fail = 20}), "white",
				"not adopted: the controller's 404 is not a lost connection")
			assert_eq(led.look({adopted = true, locating = true}, {}), "locate", "Locate")
			assert_eq(led.look({adopted = true, led_enabled = false}, {}), "off", "the controller's LED off")
			assert_eq(led.look({adopted = true, led_enabled = false, locating = true}, {}), "locate",
				"Locate blinks even with the LED off, as it did before")
			assert_eq(led.look(nil, nil), "white", "no state yet")
		end
	},
	{
		name = "led: show lights the look's colour parts and darkens the rest",
		fn = function()
			local colors = {white = {"red:status", "green:status", "blue:status"}, blue = {"blue:status"}}
			local function shown(look)
				local out
				led._shown = nil
				with_capture(function(writes)
					assert_true(led.show(colors, look), look .. " shown")
					local t = {}
					for _, w in ipairs(writes) do
						t[#t + 1] = w.path:match("([^/]+/[^/]+)$") .. "=" .. w.contents
					end
					out = table.concat(t, " ")
				end, nil, "1")
				return out
			end
			assert_eq(shown("white"), "blue:status/trigger=none blue:status/brightness=1 "
				.. "green:status/trigger=none green:status/brightness=1 red:status/trigger=none red:status/brightness=1")
			assert_eq(shown("blue"), "blue:status/trigger=none blue:status/brightness=1 "
				.. "green:status/trigger=none green:status/brightness=0 red:status/trigger=none red:status/brightness=0")
			assert_eq(shown("locate"), "blue:status/trigger=timer blue:status/delay_on=250 blue:status/delay_off=250 "
				.. "green:status/trigger=none green:status/brightness=0 red:status/trigger=none red:status/brightness=0")
			assert_eq(shown("blue_lost"), "blue:status/trigger=timer blue:status/delay_on=4800 blue:status/delay_off=200 "
				.. "green:status/trigger=none green:status/brightness=0 red:status/trigger=none red:status/brightness=0")
			assert_eq(shown("off"), "blue:status/trigger=none blue:status/brightness=0 "
				.. "green:status/trigger=none green:status/brightness=0 red:status/trigger=none red:status/brightness=0")
			led._shown = nil
		end
	},
	{
		name = "led: show writes nothing while the look stays the same",
		fn = function()
			-- Every heartbeat asks; rewriting a timer trigger restarts the blink.
			local colors = {white = {"red:status", "green:status", "blue:status"}, blue = {"blue:status"}}
			led._shown = nil
			with_capture(function(writes)
				led.show(colors, "blue_lost")
				local n = #writes
				assert_true(led.show(colors, "blue_lost"), "same look")
				assert_eq(#writes, n, "no second write")
				led.show(colors, "blue")
				assert_true(#writes > n, "a new look is written")
			end, nil, "1")
			led._shown = nil
		end
	},
	{
		name = "led: show refuses a missing or broken colour table and an unknown look",
		fn = function()
			led._shown = nil
			with_capture(function(writes)
				assert_false(led.show(nil, "blue"), "no table")
				assert_false(led.show({blue = "blue:status"}, "blue"), "a part list must be a list")
				assert_false(led.show({blue = {"blue:status"}}, "purple"), "unknown look")
				assert_eq(#writes, 0, "nothing written")
			end)
			led._shown = nil
		end
	},
}
