--[[
	LED control for the controller-triggered "locate" identify action.

	Drives a Linux LED-class sysfs directory, configured as dev.conf.led in the
	modelmap. All operations are safe no-ops when that is unset (hardware whose
	LED name we don't know) or the sysfs path doesn't exist -- callers don't
	need to check availability themselves.

	Accepted dev.conf.led shapes, normalised by _resolve below:
	  "/sys/class/leds/tp-link:green:system"  full sysfs path
	  "tp-link:green:system"                  bare LED name
	  {sysfs = "tp-link:green:system", ...}   legacy modelmap table
	  nil                                     no LED (no-op)

	Anything else is treated as absent rather than raising: these functions are
	called from inform.lua's response dispatch, which is not wrapped in pcall,
	so throwing here would take down the inform daemon over a cosmetic setting.

	The LED named here need not be a dedicated status light. Some boards expose
	none -- a Xiaomi AX3000T has only its two mt76 radio LEDs -- so Locate
	snapshots whatever trigger the LED was driving and puts it back on stop
	rather than leaving it on a blanket "none". set_enabled deliberately does
	not: the controller's Manage > LED toggle means steady on/off, and on a
	board like that it does turn the radio LED into a plain indicator until the
	next Locate.
]]--

local M = {}
local util = package.loaded["openuf.util"]
	or assert(loadfile("util.lua") or loadfile("openuf/util.lua"))()

local LED_ROOT = "/sys/class/leds/"

-- Injectable: file writer, for sysfs LED control.
M._write_file = function(path, contents)
	local f = io.open(path, "w")
	if not f then return false end
	local ok = f:write(contents)
	return (f:close() and ok) and true or false   -- sysfs refuses a value at the flush
end
M._exec = os.execute
M._popen = util.popen

-- Injectable: file reader, for reading back an LED's current trigger.
M._read_file = util.read_file

-- The trigger each LED was driving before locate_start took it over, keyed by
-- sysfs path. In-memory only: a Locate that outlives the daemon leaves the LED
-- blinking, which is the same thing a Locate that outlives the daemon did
-- before, and far better than persisting a snapshot that may be stale.
M._saved_trigger = {}

-- The active trigger from a sysfs `trigger` file, which lists every available
-- trigger and brackets the current one:
--   "none timer heartbeat netdev [phy0tpt] phy1tpt"
local function active_trigger(path)
	local s = M._read_file(path .. "/trigger")
	return type(s) == "string" and s:match("%[(%S-)%]") or nil
end

-- An LED with a rule in /etc/config/system (a port light: trigger netdev on
-- lan1): the kernel drops the port's name with the trigger, so writing
-- "netdev" back alone leaves it dark for good. OpenWrt's led service writes
-- the whole rule. (Seen in ipankajkumar93/flux net-led.uc.)
local function apply_rule(led_path)
	local name = led_path:match("([^/]+)$")
	if not (name and name:match("^[%w:_%.%-]+$")) then return end
	if (M._popen("uci -q show system") or ""):find(".sysfs='" .. name .. "'", 1, true) then
		M._exec("/etc/init.d/led start '" .. name .. "' >/dev/null 2>&1")
	end
end

-- Normalise dev.conf.led into a sysfs directory path, or nil if unusable.
local function _resolve(led)
	if type(led) == "table" then led = led.sysfs end
	if type(led) ~= "string" or led == "" then return nil end
	-- A bare LED name (no path separator) is relative to /sys/class/leds.
	if not led:find("/", 1, true) then return LED_ROOT .. led end
	return led
end

-- Is this LED currently running the identify blink? Lets a caller undo a
-- Locate it did not start without clobbering an LED that is already fine: a
-- device that REBOOTED mid-Locate comes back with state saying "locating" and
-- an LED the kernel has already put back on its own default trigger, and
-- "stopping" that would write none over a perfectly good activity light.
function M.locate_active(led)
	local led_path = _resolve(led)
	return led_path ~= nil and active_trigger(led_path) == "timer"
end

-- Start the "locate" identify blink pattern (fast timer blink), remembering
-- whatever trigger the LED was already driving so locate_stop can put it back.
--
-- Returns that remembered trigger (nil if it could not be read), so a caller
-- that outlives this process -- inform.lua persists it in state.json -- can
-- hand it back to locate_stop after a restart. Without that the snapshot is
-- lost with the process and the LED stays on the blink forever, which on a
-- board whose only LED belongs to a radio means its activity light is gone
-- until someone notices.
function M.locate_start(led)
	local led_path = _resolve(led)
	if not led_path then return false end
	local prev = active_trigger(led_path)
	if prev == "timer" and M._saved_trigger[led_path] ~= nil then
		-- A second set-locate while the first still blinks: "timer" is the
		-- blink itself. Keep (and hand back) the first snapshot.
		prev = M._saved_trigger[led_path]
	else
		M._saved_trigger[led_path] = prev
	end
	M._write_file(led_path .. "/trigger", "timer")
	M._write_file(led_path .. "/delay_on", "250")
	M._write_file(led_path .. "/delay_off", "250")
	return true, prev
end

-- Stop the "locate" identify blink pattern, restoring the trigger the LED was
-- driving when Locate started -- not a blanket "none".
--
-- The difference is not cosmetic on a board whose only driveable LED is a
-- radio's own: the AX3000T exposes nothing but mt76-phy0/mt76-phy1, whose
-- trigger is phy0tpt (the throughput blink). Writing "none" there ends Locate
-- by permanently killing the activity light -- a one-way change, made by a
-- transient identify action, that no later Locate undoes. Falls back to
-- "none" when the trigger could not be read, which is the old behaviour and
-- the only safe answer when the previous state is unknown.
--
-- `prev` overrides the in-process snapshot and is how a Locate that spanned a
-- restart is undone: this process never saw the start, so it has nothing
-- remembered, and only the caller's persisted copy knows what the LED was on.
-- A snapshot of "timer" is refused from either source -- that is the blink
-- itself, recorded by a locate_start that ran while an earlier Locate was
-- still going, and writing it back would restore nothing.
function M.locate_stop(led, prev)
	local led_path = _resolve(led)
	if not led_path then return false end
	local restore = prev or M._saved_trigger[led_path]
	if restore == "timer" then restore = nil end
	M._write_file(led_path .. "/trigger", restore or "none")
	if restore and restore ~= "none" then apply_rule(led_path) end
	M._saved_trigger[led_path] = nil
	return true
end

-- The LED's full-scale value, from its own sysfs `max_brightness`.
--
-- "1" was hardcoded here, and it was right on every board that had an LED:
-- a GPIO LED's max_brightness IS 1. The Deco M5 (v1/v2) drives its case
-- light through an lp5521, an 8-bit current driver with max_brightness 255,
-- on which "1" is 0.4 % -- the light went DARK the moment openUF took the
-- LED over at startup, and Locate blinked at the same level, because the
-- timer trigger blinks at whatever brightness the LED had. The kernel would
-- clamp an over-range value, but a PWM LED's ceiling can exceed 255 as well,
-- so the file is the only right answer. Unreadable or not a number (a
-- harness, a sysfs without the file) keeps the old "1" rather than writing
-- nothing.
local function full_brightness(led_path)
	local s = M._read_file(led_path .. "/max_brightness")
	local d = type(s) == "string" and s:match("^%s*(%d+)") or nil
	if d and tonumber(d) > 0 then return d end
	return "1"
end

-- Set the steady-state LED on/off, per the controller's "Manage > LED"
-- toggle (mgmt_cfg's led_enabled key). Distinct from the locate blink above
-- -- this is the device's normal/idle LED state, not a transient identify
-- pattern.
--
-- Off is trigger "none", brightness 0. On puts back the trigger the board
-- itself drove the LED with, remembered the first time set_enabled sees one
-- (not "none", and not Locate's "timer"): forcing "none" here left a board
-- whose only LED is a radio's (AX3000T, phy0tpt) with a plain lamp instead
-- of its activity light after one off/on. Unknown -- the daemon started
-- with the LED already off -- keeps the old steady "none" at full scale.
M._default_trigger = {}

-- Injectable: the names in /sys/class/leds.
M._list_leds = function()
	local out = {}
	for n in (util.popen("ls " .. LED_ROOT) or ""):gmatch("%S+") do out[#out + 1] = n end
	return out
end

-- The other colours of the same LED ("red:status" for "green:status", same
-- vendor prefix and function), each with the state it had before LED off.
-- A board whose running LED is another colour of the one lamp (JioRouter
-- AX6000: red) otherwise stays lit through the controller's LED off.
-- Also kept in M._file, under /tmp: a restart while off would else remember
-- them as off. A reboot loses it, and then the kernel has relit them.
M._siblings = {}
M._file = nil   -- set by mainloop.run; nil keeps them in memory only

local function siblings_read()
	if M._siblings_read or not M._file then return end
	M._siblings_read = true
	local f = io.open(M._file)
	if not f then return end
	for line in f:lines() do
		local p, trigger, brightness = line:match("^(%S+) (%S+) (%d+)$")
		if p and not M._siblings[p] then M._siblings[p] = {trigger = trigger, brightness = brightness} end
	end
	f:close()
end

local function siblings_write()
	if not M._file then return end
	if not next(M._siblings) then os.remove(M._file); return end
	local f = io.open(M._file, "w")
	if not f then return end
	for p, s in pairs(M._siblings) do f:write(p, " ", s.trigger, " ", s.brightness, "\n") end
	f:close()
end

local function siblings(led_path, enabled)
	siblings_read()
	local changed = false
	local name = led_path:match("([^/]+)$")
	local head, fn = name:match("^(.-)[^:]+:([^:]+)$")
	if not fn then return end
	for _, n in ipairs(M._list_leds()) do
		local p = LED_ROOT .. n
		if n ~= name and n:match("^(.-)[^:]+:([^:]+)$") == head and n:match(":([^:]+)$") == fn then
			local saved = M._siblings[p]
			if not enabled then
				if not saved then
					local b = M._read_file(p .. "/brightness")
					M._siblings[p] = {trigger = active_trigger(p) or "none",
						brightness = type(b) == "string" and b:match("%d+") or "0"}
					changed = true
				end
				M._write_file(p .. "/trigger", "none")
				M._write_file(p .. "/brightness", "0")
			elseif saved then
				M._write_file(p .. "/trigger", saved.trigger)
				if saved.trigger == "none" then M._write_file(p .. "/brightness", saved.brightness) else apply_rule(p) end
				M._siblings[p] = nil
				changed = true
			end
		end
	end
	if changed then siblings_write() end
end

function M.set_enabled(led, enabled)
	local led_path = _resolve(led)
	if not led_path then return false end
	siblings(led_path, enabled)
	local cur = active_trigger(led_path)
	if cur and cur ~= "none" and cur ~= "timer" and not M._default_trigger[led_path] then
		M._default_trigger[led_path] = cur
	end
	local want = enabled and M._default_trigger[led_path] or "none"
	-- On, and already doing the board's own thing: writing the trigger again
	-- would only make it forget its settings.
	if want ~= "none" and cur == want then return true end
	M._write_file(led_path .. "/trigger", want)
	M._write_file(led_path .. "/brightness", enabled and full_brightness(led_path) or "0")
	if want ~= "none" then apply_rule(led_path) end
	return true
end


-- UniFi's status look, on a board whose one LED has its colours wired apart
-- (dev.conf.led_colors: a look's colour -> the LED parts that make it). From
-- help.ui.com 204910134: steady white = ready for adoption, steady blue =
-- adopted, blue flashing off every 5 s = lost its network, rapid flashing
-- blue = Locate, off = the controller's LED off. Not shown: booting and a
-- firmware upgrade.
M.LOOKS = {
	white     = {color = "white"},
	blue      = {color = "blue"},
	blue_lost = {color = "blue", on = "4800", off = "200"},
	locate    = {color = "blue", on = "250", off = "250"},
	off       = {},
}

-- The look for this state. `status` is mainloop's M._status: last_ok and
-- last_fail, the times of the last good and failed inform.
function M.look(st, status)
	st, status = st or {}, status or {}
	if st.locating then return "locate" end
	if st.led_enabled == false then return "off" end
	if not st.adopted then return "white" end
	if (status.last_fail or 0) > (status.last_ok or 0) then return "blue_lost" end
	return "blue"
end

local function reads(path, want)
	return tostring(M._read_file(path) or ""):match("%d+") == want
end

-- One LED steady at a brightness, or blinking; writes only what sysfs does not
-- already say. True when every write went through.
local function steady(p, brightness)
	local ok = true
	if active_trigger(p) ~= "none" then ok = M._write_file(p .. "/trigger", "none") end
	if not reads(p .. "/brightness", brightness) then
		ok = M._write_file(p .. "/brightness", brightness) and ok
	end
	return ok
end

local function blink(p, on, off)
	local ok = true
	if active_trigger(p) ~= "timer" then ok = M._write_file(p .. "/trigger", "timer") end
	if not reads(p .. "/delay_on", on) then ok = M._write_file(p .. "/delay_on", on) and ok end
	if not reads(p .. "/delay_off", off) then ok = M._write_file(p .. "/delay_off", off) and ok end
	return ok
end

-- Every LED part a colour table names, sorted; nil when it is not one.
local function parts_of(colors)
	if type(colors) ~= "table" then return nil end
	local parts, seen = {}, {}
	for _, list in pairs(colors) do
		if type(list) ~= "table" then return nil end
		for _, n in ipairs(list) do
			if not seen[n] then seen[n] = true; parts[#parts + 1] = n end
		end
	end
	table.sort(parts)
	return parts
end

-- The colour the controller picked ("r,g,b", 0-255 each), sent only to a device
-- that reports a colour LED (hw_caps 0x2); nil when the push carries none.
function M.parse_color(sys_raw)
	local s = "\n" .. tostring(sys_raw or "") .. "\n"
	if not s:find("\nledbar%.status=enabled\r?\n") then return nil end
	local v = {}
	for _, k in ipairs({"r", "g", "b"}) do
		v[#v + 1] = s:match("\nledbar%.color%.1%." .. k .. "=(%d+)\r?\n")
	end
	return #v == 3 and table.concat(v, ",") or nil
end

-- Can this board's LED mix a colour? Only with each part named on its own.
function M.has_color(colors)
	return type(colors) == "table" and colors.red and colors.green and colors.blue and true or false
end

-- shortcut: a part is on or off (7 colours), right for LEDs on plain pins;
-- scale by ledbar.brightness and max_brightness for a board that can dim.
local function mix(colors, color)
	local r, g, b = color:match("^(%d+),(%d+),(%d+)$")
	if not r then return nil end
	local v = {red = tonumber(r), green = tonumber(g), blue = tonumber(b)}
	local top, out = math.max(v.red, v.green, v.blue), {}
	for part, n in pairs(v) do
		if n > 0 and n * 2 >= top then
			for _, led in ipairs(colors[part]) do out[#out + 1] = led end
		end
	end
	return out
end

-- Puts the look on the LED: its colour's parts lit (steady, or the timer
-- blink), every other part dark. Compared with sysfs on every heartbeat, not
-- with what was last written: a light something else changed, or a write that
-- failed, is put right on the next one (after ipankajkumar93/flux net-led.uc).
-- What already fits is not written, since rewriting a timer restarts the
-- blink. Takes the parts over from OpenWrt's own triggers (the JioRouter's red
-- "running" light) until give_back or the next boot.
-- color: the controller's own (parse_color), in place of the adopted blue.
function M.show(colors, look, color)
	local L, parts = M.LOOKS[look], parts_of(colors)
	if not (L and parts) then return false end
	local lit, ok = {}, true
	local picked = color and L.color == "blue" and look ~= "locate" and M.has_color(colors) and mix(colors, color)
	for _, n in ipairs(picked or L.color and colors[L.color] or {}) do lit[n] = true end
	for _, n in ipairs(parts) do
		local p = _resolve(n)
		if p and lit[n] and L.on then
			ok = blink(p, L.on, L.off) and ok
		elseif p then
			ok = steady(p, lit[n] and full_brightness(p) or "0") and ok
		end
	end
	return ok
end

-- openUF stops: its look would go on saying "adopted". The parts go dark and
-- OpenWrt lights its own running LED, as at the end of a boot; an LED with a
-- rule in /etc/config/system gets that back. False on a board without status
-- colours, whose LED openUF does not hold.
function M.give_back(colors)
	local parts = parts_of(colors)
	if not parts then return false end
	for _, n in ipairs(parts) do steady(_resolve(n), "0") end
	M._exec("sh -c '. /etc/diag.sh; set_state done' >/dev/null 2>&1")
	for _, n in ipairs(parts) do apply_rule(_resolve(n)) end
	return true
end

return M
