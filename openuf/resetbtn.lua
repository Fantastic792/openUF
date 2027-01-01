--[[
	The controller's lock for the reset button: `system.resetbtn=disabled`.

	OpenWrt runs /etc/rc.button/reset on a press: short reboots, 5 seconds or
	more wipes the router. Locked, an empty script is mounted over it. That
	lives in RAM: nothing is written to flash, a power cut undoes it until
	openUF is up again, and OpenWrt's failsafe mode (a button press while the
	router starts) never reads this file, so it stays the way back in.

	shortcut: while it is locked `apk upgrade base-files` cannot replace the
	covered file; unlock in the controller first.
]]--

local M = {}
local util = package.loaded["openuf.util"]
	or assert(loadfile("util.lua") or loadfile("openuf/util.lua"))()

local HANDLER = "/etc/rc.button/reset"
local STUB = "/var/run/openuf-resetbtn"

-- Injectable.
M._exec = os.execute
M._read_file = util.read_file
M._exists = function(path)
	local f = io.open(path, "r")
	if f then f:close() end
	return f ~= nil
end

-- true = lock, false = do not, nil = not a whole push, so it says nothing.
function M.parse(sys_raw)
	if type(sys_raw) ~= "string" or not ("\n" .. sys_raw):find("\nebtables%.status=") then return nil end
	return ("\n" .. sys_raw .. "\n"):find("\nsystem%.resetbtn=disabled\r?\n") ~= nil
end

function M.set(locked)
	local covered = (M._read_file("/proc/mounts") or ""):find(" " .. HANDLER .. " ", 1, true) ~= nil
	if locked and not covered and M._exists(HANDLER) then
		M._exec(("printf '#!/bin/sh\\nexit 0\\n' > %s && chmod 755 %s && mount --bind %s %s"):format(
			STUB, STUB, STUB, HANDLER))
	elseif not locked and covered then
		M._exec("umount " .. HANDLER)
	end
end

return M
