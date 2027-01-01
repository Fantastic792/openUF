-- support-scrub.lua -- the filter `openuf support` pipes everything through.
--
-- Reads text on stdin, writes it to stdout with every IPv4/IPv6 address, MAC,
-- URL host, email, SSID, hostname, username, serial and GPS value replaced by
-- a stable token (the same address is IP-3 on every line, so the log still
-- reads), and every secret (unhandled.is_secret_name's names: psk, key,
-- password, authkey, secret ...) replaced by <redacted>. Before reading stdin
-- it learns this device's own SSIDs, keys, hostname and authkey from UCI and
-- state.json, so those values are caught anywhere, not only after a "name=".
-- The raw text only ever lives in the pipe; nothing unscrubbed hits disk.
--
-- shortcut: bridge ids (8000.<mac without colons>) and DNS names outside URLs,
-- uci values and dnsmasq DHCP lines are not caught; add a rule when a support
-- log shows one.

local src = debug.getinfo(1, "S").source
local unhandled = dofile((src:match("^@(.*)hook/[^/]*$") or "") .. "unhandled.lua")

local M = {}

-- Field names whose value identifies the site or a person: token, not drop.
local IDENT = {
	ssid = "SSID", essid = "SSID", hostname = "HOST", serial = "SERIAL",
	username = "USER", user = "USER", identity = "USER", email = "EMAIL",
	lat = "GEO", lng = "GEO", lon = "GEO", latitude = "GEO", longitude = "GEO",
	gps = "GEO", description = "TEXT", nasid = "ID", duid = "ID", dhcp_default_duid = "ID",
	-- openUF's own vendor IEs carry the AP's MAC as bare hex
	backhaul_ie = "IE", vendor_elements = "IE",
}
-- FT key holders: "<mac>,<mac>,<128-bit key>".
local SECRET_EXTRA = { r0kh = true, r1kh = true }
-- Defaults that identify nobody; tokenising them would only hurt reading.
local KEEP = { [""] = true, OpenWrt = true, LEDE = true, unifi = true, root = true,
	["<redacted>"] = true }
local KEEP_HOST = { "^unifi$", "^localhost$", "openwrt%.org$", "github%.com$",
	"githubusercontent%.com$" }

function M.new()
	return { map = {}, n = {}, lits = {}, seen = {} }
end

local function token(st, kind, v)
	local k = kind .. "\0" .. v
	local t = st.map[k]
	if not t then
		st.n[kind] = (st.n[kind] or 0) + 1
		t = kind .. "-" .. st.n[kind]
		st.map[k] = t
	end
	return t
end

-- Remember a value so it is replaced wherever it shows up later.
-- Under 4 characters it would eat ordinary words, so those stay name-bound.
local function literal(st, v, tok)
	if #v < 4 or st.seen[v] then return end
	st.seen[v] = true
	st.lits[#st.lits + 1] = { pat = v:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0"), tok = tok }
	table.sort(st.lits, function(a, b) return #a.pat > #b.pat end)
end

-- What the value under `name` becomes, or nil to keep it.
local function verdict(st, name, v)
	if KEEP[v] or v:match("^%u+%d*%-%d+$") then return nil end -- already a token
	name =name:match("([^%.]+)$"):gsub("%[%d*%]$", ""):lower()
	local r
	if unhandled.is_secret_name(name) or name:find("^key%d$") or SECRET_EXTRA[name] then
		r = "<redacted>"
	elseif IDENT[name] then
		r = token(st, IDENT[name], v)
	else
		return nil
	end
	literal(st, v, r)
	return r
end

local function keep_host(h)
	for _, p in ipairs(KEEP_HOST) do if h:find(p) then return true end end
	return h:match("^[%d%.]+$") ~= nil
end

local function keep_v4(a)
	return a == 0 or a == 127 or a == 255 or (a >= 224 and a <= 239)
end

function M.line(st, s)
	for _, l in ipairs(st.lits) do s = s:gsub(l.pat, l.tok) end
	-- uci show:  wireless.default_radio0.ssid='x'
	s = s:gsub("([%w_%-%.@%[%]]+)(%s*=%s*)'([^']*)'", function(n, eq, v)
		local r = verdict(st, n, v); if r then return n .. eq .. "'" .. r .. "'" end
	end)
	-- uci export / config files:  option ssid 'x'
	s = s:gsub("(%a+%s+)([%w_]+)(%s+)'([^']*)'", function(o, n, sp, v)
		if o:match("^option") or o:match("^list") then
			local r = verdict(st, n, v); if r then return o .. n .. sp .. "'" .. r .. "'" end
		end
	end)
	-- JSON:  "ssid": "x"
	s = s:gsub('"([%w_%-]+)"(%s*:%s*)"([^"]*)"', function(n, c, v)
		local r = verdict(st, n, v); if r then return '"' .. n .. '"' .. c .. '"' .. r .. '"' end
	end)
	-- key=value (hostapd status, mgmt_cfg, /tmp/openuf-status)
	s = s:gsub("([%w_%-%.%[%]]+)=([^%s'\",;&]+)", function(n, v)
		local r = verdict(st, n, v); if r then return n .. "=" .. r end
	end)
	-- iw dev "ssid My Net", iwinfo 'ESSID: "My Net"'
	s = s:gsub("^(%s*ssid%s+)(.-)%s*$", function(p, v)
		local r = verdict(st, "ssid", v); if r then return p .. r end
	end)
	s = s:gsub('(ESSID:%s*")([^"]*)"', function(p, v)
		local r = verdict(st, "ssid", v); if r then return p .. r .. '"' end
	end)
	-- URL hosts that are names (addresses are caught below)
	-- (JSON writes "http:\/\/host")
	s = s:gsub("(%a+:[\\/]+)([%w%-%.]+)", function(p, h)
		if h:match("^%u+%d*%-%d+$") then return nil end
		h = h:lower()
		if keep_host(h) then return nil end
		local t = token(st, "HOST", h); literal(st, h, t)
		return p .. t
	end)
	s = s:gsub("[%w%.%_%%%+%-]+@[%w%-]+%.[%w%-%.]*%a", function(e)
		return token(st, "EMAIL", e:lower())
	end)
	-- MACs, any case, : or - separated; then 12 bare hex digits (UniFi's
	-- serial is the MAC) into the same token.
	local subj = s
	s = subj:gsub("()(%x%x([:%-])%x%x%3%x%x%3%x%x%3%x%x%3%x%x)()", function(p, m, _, q)
		-- Part of something longer (IPv6): a hex group next to it, not the
		-- plain colon of "addr:<mac>" or "<mac>: text".
		local before, after = subj:sub(1, p - 1):match("(%w*)[:%-]$"), subj:sub(q):match("^[:%-](%w*)")
		if subj:sub(p - 1, p - 1):match("%x") or subj:sub(q, q):match("%x")
			or (before and before:find("^%x%x?%x?%x?$")) or (after and after:find("^%x%x?%x?%x?$")) then return nil end
		m = m:lower():gsub("%-", ":")
		if m == "ff:ff:ff:ff:ff:ff" or m == "00:00:00:00:00:00" then return nil end
		return token(st, "MAC", m)
	end)
	subj = s
	s = subj:gsub("()(%x%x%x%x%x%x%x%x%x%x%x%x)()", function(p, m, q)
		if subj:sub(p - 1, p - 1):match("%w") or subj:sub(q, q):match("%w") then return nil end
		m = m:lower():gsub("(%x%x)", "%1:"):sub(1, 17)
		return token(st, "MAC", m)
	end)
	-- IPv6: "::" in it, or 5+ colons (times like 12:34:56 have two)
	subj = s
	s = subj:gsub("()([%x:]+)()", function(p, m, q)
		if m == "::" or m == "::1" or not m:find("%x") or m:find("^%x%x:%x%x:%x%x:%x%x:%x%x:%x%x$") then
			return nil -- the kept all-zero / broadcast MACs
		end
		if not m:find("::", 1, true) and select(2, m:gsub(":", "")) < 5 then return nil end
		if subj:sub(p - 1, p - 1):match("%w") or subj:sub(q, q):match("%w") then return nil end
		return token(st, "IP6", m:lower())
	end)
	subj = s
	s = subj:gsub("()(%d+)%.(%d+)%.(%d+)%.(%d+)()", function(p, a, b, c, d, q)
		-- a letter before it is a version string (v1.0.9.1), not an address
		if subj:sub(p - 1, p - 1):match("[%w%.]") or subj:sub(q, q):match("%d")
			or subj:sub(q, q + 1):match("^%.%d") then return nil end
		a, b, c, d = tonumber(a), tonumber(b), tonumber(c), tonumber(d)
		if a > 255 or b > 255 or c > 255 or d > 255 or keep_v4(a) then return nil end
		return token(st, "IP", ("%d.%d.%d.%d"):format(a, b, c, d))
	end)
	-- dnsmasq: "DHCPACK(br-lan) IP-3 MAC-2 phone-of-sam" -> the client's name
	s = s:gsub("(DHCP%u+%([^)]*%) %S+ MAC%-%d+ )(%S+)", function(p, h)
		return p .. token(st, "HOST", h)
	end)
	return s
end

-- Learn this device's own names and secrets (output thrown away).
function M.learn(st, text)
	for l in text:gmatch("[^\n]+") do M.line(st, l) end
end

local function main()
	local st = M.new()
	for _, cmd in ipairs({ "uci -q show wireless", "uci -q show system", "uci -q show openuf",
		"cat /etc/openuf/state.json" }) do
		local f = io.popen(cmd .. " 2>/dev/null")
		if f then M.learn(st, f:read("*a") or ""); f:close() end
	end
	for l in io.lines() do io.write(M.line(st, l), "\n") end
end

if arg and arg[0] and arg[0]:match("support%-scrub%.lua$") then main() end

return M
