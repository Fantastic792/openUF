-- Tests for openuf/staip.lua: wireless client addresses from their ARP.
-- Run from project root: lua tests/run_tests.lua

local staip = dofile("openuf/staip.lua")

local A, B = "00:00:5e:00:53:a1", "00:00:5e:00:53:b2"

local function with_nft(listing, fn)
	local o = {staip._exec, staip._popen}
	local exec, ran = fake_nft()
	staip._exec, staip._popen = exec, function() return listing end
	staip._ips, staip._ifs, staip._next = {}, {}, 0
	local ok, err = pcall(fn, ran)
	staip._exec, staip._popen = o[1], o[2]
	staip._ips, staip._ifs, staip._next = {}, {}, 0
	if not ok then error(err, 0) end
end

return {
	{
		name = "staip: learns only from a client VAP's ARP, and never drops",
		fn = function()
			local s = staip.nft_script()
			assert_contains(s, "ether type arp iifname @ifs arp saddr ip != 0.0.0.0 update @sta_ips { ether saddr . arp saddr ip }", "the one rule")
			assert_contains(s, "policy accept", "it never drops")
			assert_contains(s, "size " .. staip.SET_SIZE, "a bounded set")
		end
	},
	{
		name = "staip: parse keeps the address used last and skips link-local",
		fn = function()
			local t = staip.parse("elements = { " .. A .. " . 192.0.2.19 timeout 1h expires 59m58s980ms,\n"
				.. "\t" .. A .. " . 192.0.2.7 timeout 1h expires 2m1s,\n"
				.. "\t" .. B:upper() .. " . 169.254.3.4 timeout 1h expires 9m }")
			assert_eq(t[A], "192.0.2.19", "the freshest of two")
			assert_nil(t[B], "a link-local address is not reported")
			-- 900 ms is less than 1 s: "ms" must not read as minutes.
			t = staip.parse(A .. " . 192.0.2.9 timeout 1h expires 900ms, " .. A .. " . 192.0.2.10 timeout 1h expires 1s")
			assert_eq(t[A], "192.0.2.10", "ms is not minutes")
			t = staip.parse(A .. " . 192.0.2.9 timeout 1h expires 5m, " .. A .. " . 192.0.2.10 timeout 1h expires 5m")
			assert_eq(t[A], "192.0.2.10", "a tie gives the same answer every time")
			assert_nil(next(staip.parse("")), "nothing listed")
		end
	},
	{
		name = "staip: tick installs once, adds each VAP once, reads once a minute",
		fn = function()
			with_nft("", function(ran)
				staip.tick(100, {})
				assert_eq(ran.runs, 0, "no VAP: no command")
				staip.tick(100, {["phy1-ap0"] = true, ["phy1-ap2-20"] = true})
				assert_eq(ran.runs, 2, "the table, then the VAPs")
				assert_contains(ran.cmds[#ran.cmds], '"phy1-ap0", "phy1-ap2-20"', "both VAPs")
				staip.tick(100 + staip.READ_EVERY - 1, {["phy1-ap9"] = true})
				assert_eq(ran.runs, 2, "not within the minute")
			end)
			with_nft("elements = { " .. A .. " . 192.0.2.19 timeout 1h expires 9m }", function(ran)
				staip._ifs = {["phy1-ap0"] = true}
				staip.tick(100, {["phy1-ap0"] = true, ["bad;name"] = true})
				assert_eq(ran.runs, 0, "table there, VAP known, a bad name goes nowhere")
				assert_eq(staip.ip(A:upper()), "192.0.2.19", "looked up in any case")
				assert_nil(staip.ip(B), "unknown client")
				staip.teardown()
				assert_nil(staip.ip(A), "a Forget drops the addresses")
			end)
		end
	},
}
