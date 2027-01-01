-- The controller's reset-button lock (system.resetbtn), resetbtn.lua.
-- Run from project root: lua tests/run_tests.lua

OPENUF_TEST_MODE = true
local inform = dofile("openuf/inform.lua")
local resetbtn = inform._resetbtn

-- A router with a mount table of its own.
local function with_router(has_button, fn)
	local e, r, x = resetbtn._exec, resetbtn._read_file, resetbtn._exists
	local h = {cmds = {}, mounted = false}
	resetbtn._exists = function() return has_button end
	resetbtn._read_file = function()
		return "overlayfs:/overlay / overlay rw 0 0\n"
			.. (h.mounted and "tmpfs /etc/rc.button/reset tmpfs rw 0 0\n" or "")
	end
	resetbtn._exec = function(cmd)
		h.cmds[#h.cmds + 1] = cmd
		if cmd:find("mount %-%-bind") then h.mounted = true end
		if cmd:find("^umount") then h.mounted = false end
		return 0
	end
	local ok, err = pcall(fn, h)
	resetbtn._exec, resetbtn._read_file, resetbtn._exists = e, r, x
	if not ok then error(err, 0) end
end

local FULL = "ebtables.status=enabled\n"

return {
	{
		name = "reset button: locked and unlocked once, only where there is a button",
		fn = function()
			with_router(true, function(h)
				resetbtn.set(false)
				assert_eq(#h.cmds, 0, "an unlocked button is left alone")
				resetbtn.set(true)
				resetbtn.set(true)
				assert_eq(#h.cmds, 1, "locked once, not one mount on top of another")
				assert_true(h.mounted, "the handler is covered")
				resetbtn.set(false)
				assert_false(h.mounted, "and back")
			end)
			with_router(false, function(h)
				resetbtn.set(true)
				assert_eq(#h.cmds, 0, "no handler, nothing to lock")
			end)
		end
	},
	{
		name = "reset button: only 'disabled' in a whole push locks; a push without it unlocks",
		fn = function()
			assert_eq(resetbtn.parse(FULL .. "system.resetbtn=disabled\n"), true)
			assert_eq(resetbtn.parse(FULL .. "system.resetbtn=enabled\n"), false)
			assert_eq(resetbtn.parse(FULL), false, "the default, not sent")
			assert_nil(resetbtn.parse("resolv.host.1.name=ap\n"), "part of a push says nothing")
			assert_nil(resetbtn.parse(nil))
		end
	},
	{
		name = "reset button: a reboot locks it again and a Forget unlocks it",
		fn = function()
			with_router(true, function(h)
				inform._FEATURES.resetbtn.boot({})
				assert_false(h.mounted, "never asked for")
				inform._FEATURES.resetbtn.boot({resetbtn_locked = true})
				assert_true(h.mounted, "after a reboot")
				inform._FEATURES.resetbtn.forget({resetbtn_locked = true})
				assert_false(h.mounted, "nobody is locked out of a forgotten AP")
			end)
		end
	},
	{
		name = "reset button: the push reaches the button and the state",
		fn = function()
			with_router(true, function(h)
				local st = {adopted = true, cfgversion = "v1"}
				inform._apply_resetbtn(st, FULL .. "system.resetbtn=disabled\n")
				assert_true(st.resetbtn_locked); assert_true(h.mounted)
				inform._apply_resetbtn(st, "resolv.host.1.name=ap\n")
				assert_true(st.resetbtn_locked, "a part push changes nothing")
				inform._apply_resetbtn(st, FULL)
				assert_nil(st.resetbtn_locked); assert_false(h.mounted)
			end)
		end
	},
}
