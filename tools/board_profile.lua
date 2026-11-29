--[[
	Checks a hardware profile sent in through the "Board profile" issue form
	(.github/ISSUE_TEMPLATE/board-profile.yml) before the board-profile workflow
	turns it into a pull request. Run from the repo root:

	    lua tools/board_profile.lua <issue-body-file> <out-dir>

	First line of stdout, and the exit code:
	    ok <name> <board>    0   <out-dir>/<name>.lua written
	    exists <map>         3   a shipped profile already claims the board
	    refused <reason>     1   anything else

	The file is untrusted. It runs with an empty environment and an instruction
	budget, so it can build tables and nothing else. shortcut: string methods
	still reach the string library (("a"):rep(2^30) can exhaust memory); the
	workflow runs this in a job with a read-only token, where that only fails the job.
]]--

local M = {}

M.MAX_BYTES = 16384
M.MARK = "NOT verified by the openUF maintainers"

local function load_profile(text)
	if #text > M.MAX_BYTES then return nil, "the file is larger than 16 KB" end
	if text:byte(1) == 27 then return nil, "compiled Lua is not accepted" end
	local env = {}
	local f, err
	if setfenv then
		f, err = loadstring(text, "=profile")
		if f then setfenv(f, env) end
	else
		f, err = load(text, "=profile", "t", env)
	end
	if not f then return nil, "not valid Lua: " .. tostring(err) end
	debug.sethook(function() error("the file runs too long", 2) end, "", 1000000)
	local ok, dev = pcall(f)
	debug.sethook()
	if not ok then return nil, "the file did not run: " .. tostring(dev) end
	if type(dev) ~= "table" then return nil, "the file does not end in `return dev`" end
	return dev
end

local function exists(path)
	local f = io.open(path, "r")
	if f then f:close() return true end
	return false
end

-- body: the issue body as GitHub sends it. Returns verdict, detail, text.
function M.check(body, modelmap_dir, ufmodel_dir)
	body = (body or ""):gsub("\r", "")
	local text = body:match("### Profile[^\n]*\n+```[%w]*\n(.-\n)```")
	if not text then return "refused", "no ```lua block under the Profile heading" end
	if not text:find(M.MARK, 1, true) then
		return "refused", "paste the file openUF exported (Settings > Share this profile); its header says it is " .. M.MARK
	end
	-- A profile names netdevs, never addresses: anything shaped like one is a leak.
	if text:find("%d+%.%d+%.%d+%.%d+") or text:find("%x%x:%x%x:%x%x:%x%x:%x%x:%x%x") then
		return "refused", "the file contains an IP or MAC address; a profile needs neither"
	end
	local dev, err = load_profile(text)
	if not dev then return "refused", err end

	local boards = dev.openwrt_boards
	if type(boards) ~= "table" or #boards == 0 then return "refused", "dev.openwrt_boards is empty" end
	for _, b in ipairs(boards) do
		if type(b) ~= "string" or #b > 64 or not b:match("^%w[%w,%._%-]*$") then
			return "refused", "dev.openwrt_boards holds something that is not a board name"
		end
	end

	local uciconf = dofile("openuf/uciconf.lua")
	local ok, verr = uciconf.validate(dev)
	if not ok then return "refused", "the profile fails openUF's checks: " .. tostring(verr) end

	local uf = type(dev.openuf) == "table" and type(dev.openuf.uap) == "table" and dev.openuf.uap.ufmodel
	if type(uf) ~= "string" or not uf:match("^[%w%-]+$") or not exists(ufmodel_dir .. "/" .. uf .. ".lua") then
		return "refused", "dev.openuf.uap.ufmodel must name a shipped identity"
	end

	OPENUF_TEST_MODE = true
	local probe = dofile("openuf/hook/probe.lua")
	probe._modelmap_dir = modelmap_dir
	for _, b in ipairs(boards) do
		local have = probe.claimed_by(b)
		if have then return "exists", have end
	end

	local name = boards[1]:gsub("[^%w]+", "-")
	if exists(modelmap_dir .. "/" .. name .. ".lua") then
		return "exists", name
	end
	return "ok", name .. " " .. boards[1], text
end

if arg and arg[0] and arg[0]:match("board_profile%.lua$") then
	local f = io.open(arg[1] or "", "r")
	if not f or not arg[2] then
		io.stderr:write("usage: lua tools/board_profile.lua <issue-body-file> <out-dir>\n")
		os.exit(2)
	end
	local body = f:read("*a")
	f:close()
	local verdict, detail, text = M.check(body, "openuf/modelmap", "openuf/ufmodel")
	print(verdict .. " " .. tostring(detail))
	if verdict == "ok" then
		local name = detail:match("^(%S+)")
		local out = assert(io.open(arg[2] .. "/" .. name .. ".lua", "w"))
		out:write(text)
		out:close()
		os.exit(0)
	end
	os.exit(verdict == "exists" and 3 or 1)
end

return M
