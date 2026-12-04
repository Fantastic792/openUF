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
	f:write(contents)
	f:close()
	return true
end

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
-- shortcut: in memory only, so a restart while off restores them as off;
-- persist like Locate's snapshot if that matters.
M._siblings = {}

local function siblings(led_path, enabled)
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
				end
				M._write_file(p .. "/trigger", "none")
				M._write_file(p .. "/brightness", "0")
			elseif saved then
				M._write_file(p .. "/trigger", saved.trigger)
				if saved.trigger == "none" then M._write_file(p .. "/brightness", saved.brightness) end
				M._siblings[p] = nil
			end
		end
	end
end

function M.set_enabled(led, enabled)
	local led_path = _resolve(led)
	if not led_path then return false end
	siblings(led_path, enabled)
	local cur = active_trigger(led_path)
	if cur and cur ~= "none" and cur ~= "timer" and not M._default_trigger[led_path] then
		M._default_trigger[led_path] = cur
	end
	M._write_file(led_path .. "/trigger",
		enabled and M._default_trigger[led_path] or "none")
	M._write_file(led_path .. "/brightness", enabled and full_brightness(led_path) or "0")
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

-- The look last written. In memory: a restart writes it again.
M._shown = nil

-- Puts the look on the LED: its colour's parts lit (steady, or the timer
-- blink), every other part dark. Writes nothing while the look is unchanged,
-- since rewriting a timer trigger restarts the blink. Takes the parts over
-- from OpenWrt's own triggers (the JioRouter's red "running" light) until
-- the next boot.
function M.show(colors, look)
	local L = M.LOOKS[look]
	if type(colors) ~= "table" or not L then return false end
	local parts, seen = {}, {}
	for _, list in pairs(colors) do
		if type(list) ~= "table" then return false end
		for _, n in ipairs(list) do
			if not seen[n] then seen[n] = true; parts[#parts + 1] = n end
		end
	end
	if M._shown == look then return true end
	table.sort(parts)
	local lit = {}
	for _, n in ipairs(L.color and colors[L.color] or {}) do lit[n] = true end
	for _, n in ipairs(parts) do
		local p = _resolve(n)
		if p and lit[n] and L.on then
			M._write_file(p .. "/trigger", "timer")
			M._write_file(p .. "/delay_on", L.on)
			M._write_file(p .. "/delay_off", L.off)
		elseif p then
			M._write_file(p .. "/trigger", "none")
			M._write_file(p .. "/brightness", lit[n] and full_brightness(p) or "0")
		end
	end
	M._shown = look
	return true
end

return M
