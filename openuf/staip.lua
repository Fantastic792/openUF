--[[
	The IPv4 address of each wireless client, learned from its ARP.

	A UniFi AP reports `ip` for every station. /proc/net/arp is the AP's own
	view, and a client on a tagged SSID sits on a VLAN this AP has no address
	on, so that table never names it.

	A bridge-family nft set records (source MAC . sender IP) from the ARP
	frames that enter on a client VAP. ARP only: learning from IP traffic would
	be a set write per packet. A client that has not sent one yet is reported
	without an address, never with a guessed one.

	Idea, rule and parser from vulturm/openUF 7b4c669 (Mihai Vultur).
]]--

local M = {}
local util = package.loaded["openuf.util"]
	or assert(loadfile("util.lua") or loadfile("openuf/util.lua"))()

M._exec = os.execute
M._popen = util.popen

M.NFT_TABLE  = "bridge openuf_staip"
M.SET_SIZE   = 1024
M.TIMEOUT    = "1h"   -- since the client's last ARP
M.READ_EVERY = 60

-- _ips: {[mac] = ip}. _ifs: the netdevs already in the table's set.
M._ips, M._ifs, M._next = {}, {}, 0

function M.nft_script()
	return table.concat({
		"table " .. M.NFT_TABLE .. " {",
		"  set ifs { type ifname; size 64; }",
		"  set sta_ips { type ether_addr . ipv4_addr; size " .. M.SET_SIZE
			.. "; flags dynamic,timeout; timeout " .. M.TIMEOUT .. "; }",
		"  chain learn {",
		"    type filter hook prerouting priority filter + 10; policy accept;",
		"    ether type arp iifname @ifs arp saddr ip != 0.0.0.0 update @sta_ips { ether saddr . arp saddr ip }",
		"  }",
		"}",
		"",
	}, "\n")
end

local UNIT = {ms = 0.001, s = 1, m = 60, h = 3600, d = 86400}
-- "9m58s980ms" -> 598.98
local function secs(t)
	local n = 0
	for v, unit in t:gmatch("(%d+)(%a+)") do n = n + tonumber(v) * (UNIT[unit] or 0) end
	return n
end

-- {[mac] = ip} from `nft list set`. A client with two addresses inside the
-- timeout gets the one it used last (on a tie the lower string, so the report
-- cannot flip between heartbeats). 169.254.x is a failed DHCP, not an address.
function M.parse(text)
	local out, age = {}, {}
	local pat = "(%x%x:%x%x:%x%x:%x%x:%x%x:%x%x)%s*%.%s*(%d+%.%d+%.%d+%.%d+)([^,\n}]*)"
	for mac, ip, rest in tostring(text or ""):gmatch(pat) do
		if not ip:match("^169%.254%.") then
			mac = mac:lower()
			local left = secs(rest:match("expires%s+(%S+)") or "")
			if not age[mac] or left > age[mac] or (left == age[mac] and ip < out[mac]) then
				out[mac], age[mac] = ip, left
			end
		end
	end
	return out
end

-- Once a minute. devs: {[netdev] = true}, the client VAPs of the last payload.
-- The table is made only when it is gone: a rebuild forgets every address.
function M.tick(now, devs)
	if type(devs) ~= "table" or next(devs) == nil or now < M._next then return end
	M._next = now + M.READ_EVERY
	local text = M._popen("nft list set " .. M.NFT_TABLE .. " sta_ips 2>/dev/null") or ""
	if text == "" then
		M._ips, M._ifs = {}, {}
		if not util.nft_run(M.nft_script(), M._exec, true) then
			if not M._warned then
				M._warned = true
				io.stderr:write("openuf: staip: could not install nft table " .. M.NFT_TABLE
					.. " -- clients on a tagged SSID are reported without an IP\n")
			end
			return
		end
	else
		M._ips = M.parse(text)
	end
	local add = {}
	for dev in pairs(devs) do
		if not M._ifs[dev] and util.valid_ifname(dev) then add[#add + 1] = dev end
	end
	if #add == 0 then return end
	table.sort(add)
	if util.nft_run("add element " .. M.NFT_TABLE .. ' ifs { "' .. table.concat(add, '", "')
			.. '" }\n', M._exec, true) then
		for _, dev in ipairs(add) do M._ifs[dev] = true end
	end
end

function M.ip(mac)
	return type(mac) == "string" and M._ips[mac:lower()] or nil
end

function M.teardown()
	util.nft_apply(M.NFT_TABLE, nil, M._exec)
	M._ips, M._ifs, M._next = {}, {}, 0
end

return M
