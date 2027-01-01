-- Tests for openuf/hook/support-scrub.lua (the filter behind `openuf support`).
-- Run from project root: lua tests/run_tests.lua

OPENUF_TEST_MODE = true
local scrub = dofile("openuf/hook/support-scrub.lua")

-- Addresses built at run time so the commit's secret scan stays quiet.
local function mac(sep, ...) return table.concat({ ... }, sep) end
local MAC1 = mac(":", "02", "1a", "2b", "3c", "4d", "5e")
local MAC1_UP = mac("-", "02", "1A", "2B", "3C", "4D", "5E")
local MAC1_BARE = mac("", "02", "1a", "2b", "3c", "4d", "5e")
local ZERO = mac(":", "00", "00", "00", "00", "00", "00")
local MAC2 = mac(":", "0a", "bb", "cc", "dd", "ee", "01")
local GW, SELF, V6 = "198.51.100.1", "198.51.100.23", "2001:db8:5::17"
local SSID, PSK, HOST = "Smith Family", "hunter2-secret", "attic-ap"
local AUTHKEY = "0123456789abcdef0123456789abcdef"

local function fresh()
	local st = scrub.new()
	scrub.learn(st, table.concat({
		"wireless.default_radio0.ssid='" .. SSID .. "'",
		"wireless.default_radio0.key='" .. PSK .. "'",
		"system.cfg01e48a.hostname='" .. HOST .. "'",
		'{"authkey":"' .. AUTHKEY .. '","inform_url":"http://ctrl.example.net:8080/inform"}',
	}, "\n"))
	return st
end

local DUMP = {
	"gateway " .. GW,
	"self    br-lan " .. SELF .. "/24",
	"inform  http://ctrl.example.net:8080/inform",
	"wireless.default_radio0.ssid='" .. SSID .. "'",
	"wireless.default_radio0.key='" .. PSK .. "'",
	"wireless.radius.auth_secret='rad-pass-9'",
	"	option sae_password 'wpa3pass99'",
	'{"authkey":"' .. AUTHKEY .. '","ssid":"' .. SSID .. '","bssid":"' .. MAC1 .. '"}',
	"ssid[0]=" .. SSID .. " wpa_passphrase=" .. PSK,
	"	ssid " .. SSID,
	'wlan0     ESSID: "' .. SSID .. '"',
	"Mon Nov 30 12:34:56 2026 daemon.info hostapd: wlan0: STA " .. MAC1_UP .. " associated",
	"serial " .. MAC1_BARE .. " from " .. SELF,
	"inet6 " .. V6 .. "/64 scope global",
	"dnsmasq-dhcp[1]: DHCPACK(br-lan) 198.51.100.50 " .. MAC2 .. " sams-phone",
	"root@" .. HOST .. ":~# logread",
	"mail admin@example.org about it",
	"mask 255.255.255.0 lo 127.0.0.1 any ::",
	"wireless.x.r1kh='" .. ZERO .. "," .. ZERO .. ",ac217c17f050607c0cd7260f3cefd8fb'",
	'{"inform_url":"http:\\/\\/ctrl2.example.net:8080\\/inform"}',
	"wireless.bh.vendor_elements='dd0d026f" .. MAC1_BARE .. "01'",
	"network.globals.dhcp_default_duid='0004f8adfef131384ceebf71'",
}

local function run_all(st)
	local out = {}
	for i, l in ipairs(DUMP) do out[i] = scrub.line(st, l) end
	return table.concat(out, "\n"), out
end

local function test_mac_beside_colon()
	local st = fresh()
	local out = scrub.line(st, "own address as source address (addr:" .. MAC2 .. ", vlan:0)")
	assert_true(not out:find(MAC2, 1, true) and out:find("addr:MAC%-%d+, vlan:0") ~= nil, out)
	out = scrub.line(st, "phy0-ap0: " .. MAC2 .. ": did not answer")
	assert_true(not out:find(MAC2, 1, true) and out:find("MAC%-%d+: did not") ~= nil, out)
	-- Six pairs inside a longer IPv6 address are not a MAC: the whole address goes.
	out = scrub.line(st, "via 2001:db8:11:22:33:44:55:66 dev x")
	assert_true(out:find("^via IP6%-%d+ dev x$") ~= nil, out)
end

local function test_nothing_leaks()
	local text = run_all(fresh())
	for _, bad in ipairs({ GW, SELF, V6, SSID, PSK, HOST, AUTHKEY, MAC1, MAC1_UP:lower(),
		MAC1_BARE, MAC2, "ctrl.example.net", "rad-pass-9", "wpa3pass99", "sams-phone",
		"admin@example.org", "ac217c17", "ctrl2.example.net", "0004f8adfef1" }) do
		assert_true(not text:lower():find(bad:lower(), 1, true), "leaked: " .. bad)
	end
	-- The gate sweep: no IPv4 (bar the kept ones), no MAC, no 32-hex key.
	for v4 in text:gmatch("%d+%.%d+%.%d+%.%d+") do
		assert_true(v4 == "255.255.255.0" or v4 == "127.0.0.1", "IPv4 left: " .. v4)
	end
	assert_true(not text:find("%x%x[:%-]%x%x[:%-]%x%x[:%-]%x%x[:%-]%x%x[:%-]%x%x"), "MAC left")
	assert_true(not text:find(("%x"):rep(32)), "key left")
	assert_true(text:find("12:34:56", 1, true) ~= nil, "a log time is not an address")
end

local function test_tokens_stable()
	local _, out = run_all(fresh())
	local gw = out[1]:match("gateway (%S+)")
	assert_eq(gw, "IP-1", "first address seen")
	-- The same MAC in three spellings is one token.
	local m1 = out[8]:match('"bssid":"(MAC%-%d+)"')
	assert_true(m1 ~= nil, "bssid tokenised")
	assert_true(out[12]:find(m1, 1, true) ~= nil, "upper-case dashed MAC, same token")
	assert_true(out[13]:find("serial " .. m1, 1, true) ~= nil, "bare-hex serial, same token")
	-- The SSID is one token everywhere, learned or name-bound.
	local s1 = out[4]:match("ssid='(SSID%-%d+)'")
	assert_eq(s1, "SSID-1", "ssid token")
	for _, i in ipairs({ 8, 9, 10, 11 }) do
		assert_true(out[i]:find(s1, 1, true) ~= nil, "ssid token on line " .. i)
	end
	assert_true(out[5]:find("<redacted>", 1, true) ~= nil, "psk redacted")
	assert_true(out[18]:find("255.255.255.0 lo 127.0.0.1 any ::", 1, true) ~= nil, "masks, loopback kept")
end

return {
	{ name = "support-scrub: no address, MAC, name or secret survives", fn = test_nothing_leaks },
	{ name = "support-scrub: a MAC right after or before a colon", fn = test_mac_beside_colon },
	{ name = "support-scrub: tokens are stable across lines and spellings", fn = test_tokens_stable },
}
