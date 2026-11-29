--[[
	LLDP topology data reader.

	Queries lldpd (the lldpd OpenWrt package) for neighbor information to
	include in the inform payload. The actual LLDP frame transmission is
	handled by lldpd itself; this module only reads its output.

	If lldpd / lldpctl is unavailable, all functions return empty tables —
	LLDP data is optional and its absence does not affect adoption or
	WiFi provisioning.

	Injectable: override M._run_cmd in tests to supply fixture output.
]]--

local cjson = require("cjson")

local M = {}
local util = package.loaded["openuf.util"]
	or assert(loadfile("util.lua") or loadfile("openuf/util.lua"))()

-- Injectable: override in tests to return fixture lldpctl output
M._run_cmd = util.capture

-- Injectable: override in tests to return fixture file contents
M._read_file = util.read_file

-- Injectable: override in tests to control elapsed time deterministically.
M._time = os.time

-- Returns the local port's kernel ifindex (an integer), or nil if the
-- interface doesn't exist / /sys is unavailable (e.g. off-target tests).
--
-- Memoized for one neighbour read (_neighbors_uncached empties the cache):
-- this is called from the per-NEIGHBOUR record builder, not the
-- per-interface loop, so a port with two neighbours on it was opening the
-- same file twice for the same answer. Not for the life of the process: a
-- netdev that is recreated (a wifi or network reload, a DSA port coming
-- back) gets a new ifindex, and a port that did not exist yet has to be
-- found once it does.
M._port_idx_cache = {}
function M._local_port_idx(port_name)
	local hit = M._port_idx_cache[port_name]
	if hit ~= nil then return hit or nil end
	local s = M._read_file("/sys/class/net/" .. port_name .. "/ifindex")
	local idx = s and tonumber(s:match("%d+")) or nil
	-- `false` is "asked, and there is no such netdev" -- distinct from "not
	-- asked yet", so a port that does not exist is not re-opened per neighbour
	-- either.
	M._port_idx_cache[port_name] = idx or false
	return idx
end

-- Returns a table of LLDP neighbors, one entry per port/neighbor pair.
-- Each entry: {port, local_port_idx, chassis_id, port_id, port_descr,
--              system_name, system_desc, capabilities}
-- Returns {} if lldpctl is not available or has no neighbors.
--
-- Read fresh on EVERY heartbeat, by decision (2026-10-18): a topology change
-- -- a new neighbour, a moved cable, lldpd coming up after openUF -- reaches
-- the controller on the next inform, never a minute late. Upstream caches the
-- list (and since 2026-10-16 lldpd's own "no neighbours" answer) for 60 s to
-- save one lldpctl fork per heartbeat on their small boards; this tree's rule
-- is that what the controller shows follows reality as soon as it can, and
-- one fork per 10 s is the price. _neighbours_cache stays as a field the
-- test harnesses reset, and is never filled.
M._neighbours_cache = nil

function M.neighbors()
	return (M._neighbors_uncached())
end

-- Returns the neighbour list and whether lldpd actually answered.
function M._neighbors_uncached()
	M._port_idx_cache = {}
	local output = M._run_cmd("lldpctl -f json")
	if not output or output == "" then return {}, false end

	local ok, data = pcall(cjson.decode, output)
	if not ok or type(data) ~= "table" then return {}, false end

	local result = {}

	-- lldpctl -f json structure: {"lldp": {"interface": {...}}}
	local lldp = data.lldp
	if type(lldp) ~= "table" then return {}, false end

	local ifaces = lldp.interface
	if type(ifaces) ~= "table" then return {}, true end

	-- ifaces can be a single object or array depending on lldpd version
	local iface_list = {}
	if ifaces[1] ~= nil then
		iface_list = ifaces
	else
		iface_list = {ifaces}
	end

	for _, iface in ipairs(iface_list) do
		-- Each interface may have one or more neighbors
		local port_name = iface.name or ""
		local neighbors = iface.neighbor
		-- lldpd 1.x keys the interface by its name instead:
		-- {"wan": {"chassis": ..., "port": ...}}, one neighbour per entry.
		if iface.name == nil and neighbors == nil then
			local key, body = next(iface)
			if type(key) == "string" and type(body) == "table" and next(iface, key) == nil then
				port_name, neighbors = key, body
			end
		end
		if type(neighbors) ~= "table" then
			-- no neighbors on this port
		elseif neighbors[1] ~= nil then
			-- array of neighbors
			for _, nbr in ipairs(neighbors) do
				result[#result + 1] = M._parse_neighbor(port_name, nbr)
			end
		else
			-- single neighbor
			result[#result + 1] = M._parse_neighbor(port_name, neighbors)
		end
	end

	return result, true
end

-- The uplink tag: a private TLV on the frames this AP sends from its uplink
-- socket and its bridge. Neither is ever another device's parent link, but a
-- switch that floods LLDP (most unmanaged ones, and ISP routers) carries them
-- to every AP beside this one, and the controller then hung each AP below the
-- other. OUI is "ouf" in ASCII, a locally administered value.
local TAG_OUI = "6F,75,66"
M._tagged, M._tagged_at = nil, 0

-- Tags the frames lldpd sends on `ifnames`, through lldpcli. Forks only when
-- the list changes, and every 10 min in case lldpd restarted and lost it
-- (shortcut: runtime config only, gone for up to 10 min after an lldpd restart).
function M.tag_uplink(ifnames)
	local key = table.concat(ifnames, ",")
	local now = M._time()
	if key == M._tagged and now - M._tagged_at < 600 then return end
	M._tagged, M._tagged_at = key, now
	M._run_cmd("lldpcli unconfigure lldp custom-tlv")
	if key ~= "" then
		M._run_cmd("lldpcli configure ports " .. key
			.. " lldp custom-tlv oui 6f,75,66 subtype 1 oui-info 01")
	end
end

-- Parse a single neighbor table from lldpctl JSON output.
function M._parse_neighbor(port_name, nbr)
	local chassis = type(nbr.chassis) == "table" and nbr.chassis or {}
	local port    = type(nbr.port)    == "table" and nbr.port    or {}

	-- lldpd 1.x keys a named chassis by its system name:
	-- {"ap1": {"id": ..., "descr": ...}}. Unwrap it; the key is the name.
	if chassis.id == nil and chassis.name == nil then
		local key, body = next(chassis)
		if type(key) == "string" and type(body) == "table" and next(chassis, key) == nil then
			chassis = {}
			for k, v in pairs(body) do chassis[k] = v end
			if chassis.name == nil then chassis.name = key end
		end
	end

	-- chassis.id.value can be a MAC, IP or string
	local chassis_id = ""
	if type(chassis.id) == "table" then
		chassis_id = chassis.id.value or ""
	elseif type(chassis.id) == "string" then
		chassis_id = chassis.id
	end

	local port_id = ""
	if type(port.id) == "table" then
		port_id = port.id.value or ""
	elseif type(port.id) == "string" then
		port_id = port.id
	end

	local sys_name = ""
	if type(chassis.name) == "table" then
		sys_name = chassis.name.value or ""
	elseif type(chassis.name) == "string" then
		sys_name = chassis.name
	end

	local sys_desc = ""
	if type(chassis.descr) == "table" then
		sys_desc = chassis.descr.value or ""
	elseif type(chassis.descr) == "string" then
		sys_desc = chassis.descr
	end

	local port_descr = ""
	if type(port.descr) == "table" then
		port_descr = port.descr.value or ""
	elseif type(port.descr) == "string" then
		port_descr = port.descr
	end

	-- Collect capability strings
	local caps = {}
	if type(chassis.capability) == "table" then
		local cap_list = chassis.capability[1] ~= nil
			and chassis.capability or {chassis.capability}
		for _, cap in ipairs(cap_list) do
			if cap.enabled and cap.type then
				caps[#caps + 1] = cap.type
			end
		end
	end

	-- openUF's own uplink tag (tag_uplink below): lldpd lists a custom TLV
	-- under unknown-tlvs, one object or an array of them.
	local tagged = false
	local u = type(nbr["unknown-tlvs"]) == "table" and nbr["unknown-tlvs"]["unknown-tlv"]
	if type(u) == "table" then
		for _, t in ipairs(u[1] ~= nil and u or {u}) do
			if type(t) == "table" and tostring(t.oui):upper() == TAG_OUI
				and tostring(t.subtype) == "1" then tagged = true end
		end
	end

	return {
		port          = port_name,
		openuf_uplink = tagged,
		local_port_idx = M._local_port_idx(port_name),
		chassis_id    = chassis_id,
		port_id       = port_id,
		port_descr    = port_descr,
		system_name   = sys_name,
		system_desc   = sys_desc,
		capabilities  = caps,
	}
end

return M
