--[[
	openUF updates from the controller's Update button (config.controller_updates,
	off by default). Installs openUF's own packages from the router's own feed;
	the firmware address in the controller's command is never used and nothing is
	flashed.

	The controller offers an update whenever the version an AP reports differs
	from its catalog's (a plain "not equal": live 2026-12-29 on 10.6.106, one
	build lower is offered). So while the feed holds a newer openUF, this AP
	reports its version one build lower, and st.version_held keeps the version to
	go back to. It lives in upgrade_requested_version, which the inform and the
	discovery reply both read. A failed update leaves the feed's openUF newer than
	the running one, so the offer simply stays.

	hook/openuf-autoupdate.sh does the work, detached: it outlives this daemon,
	which the package restarts.
]]
local M = {}

M.OFFER_FILE  = "/tmp/openuf-offer"           -- the script's last look: a version, or empty for none
M.FAILED_FILE = "/etc/openuf/update-failed"   -- "<version> <why>": tried once, not again
M.SCRIPT      = "/usr/lib/openuf/hook/openuf-autoupdate.sh"
M.LOOK_SECS   = 3600   -- the script refreshes the package lists once a day

M._execute = os.execute
M._read_file = function(p)
	local f = io.open(p, "r")
	if not f then return nil end
	local s = f:read("*a")
	f:close()
	return s
end

-- The version of the running code: read when it loads, because an update
-- replaces the file under the old daemon. nil on a file install.
M.running = (M._read_file("VERSION") or ""):match("^%s*(%S+)")
M._next_look = 0

local FW = "^(%d+%.%d+%.%d+%.)(%d+)$"
-- The version goes into a command line.
local PKG = "^%s*(%d[%w%._]*)%s*$"

local function enabled(cfg)
	local c = cfg and cfg.config
	return c ~= nil and c.controller_updates == true and c.report_upgraded_version ~= false
end

-- The newer openUF the feed offers; false for none, nil for "not known yet"
-- (a reboot empties /tmp).
function M.offered()
	local s = M._read_file(M.OFFER_FILE)
	if not s then return nil end
	local v = s:match(PKG)
	return v and M.running and v ~= M.running and v or false
end

function M._one_lower(v)
	local head, build = tostring(v or ""):match(FW)
	if not build or tonumber(build) < 1 then return nil end
	return head .. string.format("%.0f", tonumber(build) - 1)
end

-- Each heartbeat, before the payload is built. current: the version reported
-- now. Returns true when st changed.
function M.tick(st, cfg, current, now)
	local on = enabled(cfg)
	if on and now >= M._next_look then
		M._next_look = now + M.LOOK_SECS
		M._execute("sh " .. M.SCRIPT .. " look </dev/null >/dev/null 2>&1 &")
	end
	local v = on and M.offered()
	if v then
		if st.version_held then return false end
		local lower = M._one_lower(current)
		if not lower then return false end
		st.version_held, st.upgrade_requested_version = current, lower
		io.stderr:write("update: openUF " .. v .. " is in the feed -- reporting " .. lower
			.. " so the controller offers an update\n")
		return true
	end
	if v == false and st.version_held then
		st.upgrade_requested_version, st.version_held = st.version_held, nil
		return true
	end
	return false
end

-- The controller's upgrade command. Returns nil when it is not about openUF
-- (off, or nothing newer in the feed): accepted virtually, as ever. Else true
-- when the update was started, false when it was not.
function M.accept(st, cfg, version)
	local v = enabled(cfg) and M.offered()
	if not v then return nil end
	local tried = (M._read_file(M.FAILED_FILE) or ""):match("^%S+")
	if tried == v then
		io.stderr:write("update: openUF " .. v .. " was tried before and is not tried again;"
			.. " see /tmp/openuf-update.log, or run: openuf install-update\n")
		return false
	end
	if version:match(FW) then st.version_held = version end
	io.stderr:write("update: the controller asked for an update -- installing openUF " .. v .. "\n")
	M._execute("sh " .. M.SCRIPT .. " start " .. v .. " </dev/null >/dev/null 2>&1 &")
	return true
end

return M
