-- Tests for openuf/lldp.lua (lldpctl JSON parsing).
-- Run from project root: lua tests/run_tests.lua

local lldp = dofile("openuf/lldp.lua")

local function fixture(name)
	local f = io.open("tests/fixtures/" .. name, "r")
	if not f then error("fixture not found: " .. name) end
	local s = f:read("*a"); f:close()
	return s
end

local function with_cmd(output_or_fn, fn)
	local orig = lldp._run_cmd
	lldp._run_cmd = type(output_or_fn) == "function"
		and output_or_fn
		or function() return output_or_fn end
	-- neighbors() is TTL-cached (lldpd advertises on a 30s interval; forking
	-- lldpctl every 10s bought nothing) and _local_port_idx is memoized per
	-- read. Both must be dropped on the way in AND out, or one test's
	-- fixture answers the next one's question.
	lldp._neighbours_cache = nil
	lldp._port_idx_cache   = {}
	local ok, err = pcall(fn)
	lldp._run_cmd = orig
	lldp._neighbours_cache = nil
	lldp._port_idx_cache   = {}
	if not ok then error(err, 2) end
end

return {
	{
		name = "lldp: a neighbour carrying openUF's uplink tag is marked",
		fn = function()
			local j = '{"lldp":{"interface":['
				.. '{"wan":{"chassis":{"ap2":{"id":{"type":"mac","value":"aa:bb:cc:00:00:02"}}},'
				.. '"port":{"id":{"type":"mac","value":"aa:bb:cc:00:00:03"},"descr":"wan"},'
				.. '"unknown-tlvs":{"unknown-tlv":{"oui":"6F,75,66","subtype":"1","len":"1","value":"01"}}}},'
				.. '{"wan":{"chassis":{"sw":{"id":{"type":"mac","value":"aa:bb:cc:00:00:09"}}},'
				.. '"port":{"id":{"type":"local","value":"Port 3"}},'
				.. '"unknown-tlvs":{"unknown-tlv":[{"oui":"00,27,22","subtype":"1","len":"1","value":"01"}]}}}]}}'
			with_cmd(j, function()
				local n = lldp.neighbors()
				assert_eq(n[1].openuf_uplink, true, "tagged: another openUF AP's uplink")
				assert_eq(n[2].openuf_uplink, false, "another vendor's TLV is not the tag")
			end)
		end
	},
	{
		name = "lldp: tag_uplink tags the ports once, again on a change or after 10 min",
		fn = function()
			local calls, now = {}, 1000
			local orig_time = lldp._time
			lldp._time = function() return now end
			lldp._tagged = nil
			with_cmd(function(c) calls[#calls + 1] = c return "" end, function()
				lldp.tag_uplink({"wan", "br-lan"})
				assert_eq(#calls, 2, "clear, then tag")
				assert_eq(calls[1], "lldpcli unconfigure lldp custom-tlv", "old tag cleared")
				assert_eq(calls[2], "lldpcli configure ports wan,br-lan lldp custom-tlv oui 6f,75,66 subtype 1 oui-info 01", "tagged")
				now = now + 10
				lldp.tag_uplink({"wan", "br-lan"})
				assert_eq(#calls, 2, "same ports: no fork")
				lldp.tag_uplink({"lan2", "br-lan"})
				assert_eq(#calls, 4, "uplink moved: retagged")
				now = now + 600
				lldp.tag_uplink({"lan2", "br-lan"})
				assert_eq(#calls, 6, "re-applied after an lldpd restart could have dropped it")
				lldp.tag_uplink({})
				assert_eq(#calls, 7, "nothing to tag: only cleared")
			end)
			lldp._time = orig_time
			lldp._tagged = nil
		end
	},
	{
		name = "lldp: neighbors() parses fixture JSON and returns one neighbor",
		fn = function()
			with_cmd(fixture("lldpctl_output.json"), function()
				local nbrs = lldp.neighbors()
				assert_eq(#nbrs, 1, "one neighbor")
				assert_eq(nbrs[1].chassis_id,  "aa:bb:cc:dd:ee:01",             "chassis_id")
				assert_eq(nbrs[1].system_name, "switch01",                       "system_name")
				assert_eq(nbrs[1].port_id,     "GigabitEthernet0/1",             "port_id")
				assert_eq(nbrs[1].port,        "eth0",                           "local port")
				assert_contains(nbrs[1].system_desc, "UniFi Switch",             "system_desc")
				assert_eq(nbrs[1].port_descr,  "Uplink port",                    "port_descr")
			end)
		end
	},
	{
		name = "lldp: neighbors() reads local_port_idx from /sys/class/net/<port>/ifindex",
		fn = function()
			local orig_read = lldp._read_file
			lldp._read_file = function(path)
				if path == "/sys/class/net/eth0/ifindex" then return "3\n" end
				return nil
			end
			with_cmd(fixture("lldpctl_output.json"), function()
				local nbrs = lldp.neighbors()
				assert_eq(nbrs[1].local_port_idx, 3, "local_port_idx from sysfs")
			end)
			lldp._read_file = orig_read
		end
	},
	{
		name = "lldp: neighbors() local_port_idx is nil when sysfs is unavailable",
		fn = function()
			-- Explicitly mock sysfs as absent rather than relying on the
			-- ambient environment actually lacking it: real Linux CI
			-- runners/containers always have a genuine eth0 with a real
			-- /sys/class/net/eth0/ifindex, so this only ever passed by
			-- accident on a /sys-less macOS dev machine.
			local orig_read = lldp._read_file
			lldp._read_file = function() return nil end
			with_cmd(fixture("lldpctl_output.json"), function()
				local nbrs = lldp.neighbors()
				assert_true(nbrs[1].local_port_idx == nil, "nil without /sys access")
			end)
			lldp._read_file = orig_read
		end
	},
	{
		name = "lldp: neighbors() returns {} for empty output",
		fn = function()
			with_cmd("", function()
				assert_eq(#lldp.neighbors(), 0, "empty result")
			end)
		end
	},
	{
		name = "lldp: neighbors() returns {} for malformed JSON",
		fn = function()
			with_cmd("{this is not valid json!!!}", function()
				assert_eq(#lldp.neighbors(), 0, "empty on bad JSON")
			end)
		end
	},
	{
		name = "lldp: neighbors() returns {} when lldp key is absent",
		fn = function()
			with_cmd('{"something_else": {}}', function()
				assert_eq(#lldp.neighbors(), 0, "empty when no lldp key")
			end)
		end
	},
	{
		name = "lldp: neighbor capabilities list is parsed",
		fn = function()
			with_cmd(fixture("lldpctl_output.json"), function()
				local nbrs = lldp.neighbors()
				assert_true(#nbrs[1].capabilities >= 1, "at least one capability")
				-- The fixture has Bridge enabled and Router disabled -- the
				-- `if cap.enabled` filter must include one and EXCLUDE the
				-- other, or a regression emitting disabled caps passes.
				local has_bridge, has_router = false, false
				for _, cap in ipairs(nbrs[1].capabilities) do
					if cap == "Bridge" then has_bridge = true end
					if cap == "Router" then has_router = true end
				end
				assert_true(has_bridge, "enabled Bridge capability present")
				assert_false(has_router, "disabled Router capability excluded")
			end)
		end
	},
	{
		name = "lldp: every heartbeat re-reads lldpctl, so a topology change is never a minute late",
		fn = function()
			-- By decision: what the controller shows follows reality on the
			-- next inform. Upstream reuses the list for a minute to save a
			-- fork; this tree does not (see lldp.neighbors).
			local orig_cmd = lldp._run_cmd
			local forks, answer = 0, fixture("lldpctl_output.json")
			lldp._neighbours_cache = nil
			lldp._run_cmd = function()
				forks = forks + 1
				return answer
			end

			assert_eq(#lldp.neighbors(), 1, "the neighbour is found")
			lldp.neighbors(); lldp.neighbors()
			assert_eq(forks, 3, "one lldpctl read per call, nothing reused")
			answer = '{\n  "lldp": {\n    \n  }\n}\n'
			assert_eq(#lldp.neighbors(), 0, "the cable came out: gone on the very next read")
			answer = fixture("lldpctl_output.json")
			assert_eq(#lldp.neighbors(), 1, "and back the moment lldpd hears it again")

			lldp._run_cmd = orig_cmd
			lldp._neighbours_cache = nil
		end
	},
	{
		name = "lldp: an empty answer is not cached",
		fn = function()
			-- No lldpd, a failed fork and a truncated reply all come back
			-- empty. Pinning that for a minute would blank the controller's
			-- topology on a transient the very next heartbeat would have
			-- fixed -- and would keep a device that starts before lldpd
			-- reporting no neighbours long after lldpd is up.
			local orig_cmd, orig_time = lldp._run_cmd, lldp._time
			local clock = 9000
			lldp._time = function() return clock end
			lldp._neighbours_cache = nil
			local up = false
			lldp._run_cmd = function()
				return up and fixture("lldpctl_output.json") or ""
			end

			assert_eq(#lldp.neighbors(), 0, "nothing yet")
			up = true
			assert_eq(#lldp.neighbors(), 1, "and the neighbour lands immediately, not in a minute")

			for _, junk in ipairs({'{"lldp":{"interf', '{"other":1}', "[1]"}) do
				lldp._neighbours_cache = nil
				up = false
				local reply = junk
				lldp._run_cmd = function() return up and fixture("lldpctl_output.json") or reply end
				assert_eq(#lldp.neighbors(), 0, "garbage reads as nothing: " .. junk)
				up = true
				assert_eq(#lldp.neighbors(), 1, "and is not pinned: " .. junk)
			end

			lldp._run_cmd, lldp._time = orig_cmd, orig_time
			lldp._neighbours_cache = nil
		end
	},
	{
		name = "lldp: a recreated or late netdev gets its new ifindex on the next read",
		fn = function()
			-- The memo lasts one neighbour read: a port recreated by a
			-- reload has a new ifindex, and a port absent at the first
			-- heartbeat appears later.
			local orig_rf = lldp._read_file
			local idx = {}
			lldp._read_file = function(path)
				local n = path:match("^/sys/class/net/(.-)/ifindex$")
				return n and idx[n] and (idx[n] .. "\n") or nil
			end
			local ok, err = pcall(with_cmd, fixture("lldpctl_output.json"), function()
				assert_nil(lldp.neighbors()[1].local_port_idx, "eth0 not there yet")
				idx.eth0 = 3
				assert_eq(lldp.neighbors()[1].local_port_idx, 3, "found once it exists")
				idx.eth0 = 12
				assert_eq(lldp.neighbors()[1].local_port_idx, 12, "recreated: the new ifindex")
			end)
			lldp._read_file = orig_rf
			if not ok then error(err, 0) end
		end
	},
	{
		name = "lldp: a port's ifindex is read once, not once per neighbour on it",
		fn = function()
			-- _local_port_idx is called from the per-NEIGHBOUR record builder,
			-- so a port with two neighbours opened the same sysfs file twice.
			-- An ifindex is fixed for the life of the netdev.
			local orig_rf = lldp._read_file
			local reads = 0
			lldp._port_idx_cache = {}
			lldp._read_file = function(path)
				reads = reads + 1
				return path:find("eth0") and "7\n" or nil
			end
			assert_eq(lldp._local_port_idx("eth0"), 7, "the ifindex")
			lldp._local_port_idx("eth0")
			assert_eq(reads, 1, "read once for the port, not once per neighbour")
			-- A port that does not exist is "asked and absent", not "unasked".
			assert_nil(lldp._local_port_idx("lan9"), "no such netdev")
			lldp._local_port_idx("lan9")
			assert_eq(reads, 2, "and it is not re-opened per neighbour either")

			lldp._read_file = orig_rf
			lldp._port_idx_cache = {}
		end
	},
	{
		-- lldpd 1.x `lldpctl -f json` keys each interface by its name and each
		-- chassis by its system name ({"wan": {"chassis": {"ap": {...}}}}); a
		-- chassis without a name has its id directly under chassis. The older
		-- {"name": ..., "neighbor": ...} shape above dropped every neighbour.
		name = "lldp: lldpd 1.x keyed JSON -> one neighbour per interface",
		fn = function()
			with_cmd(fixture("lldpctl_keyed.json"), function()
				local nbrs = lldp.neighbors()
				assert_eq(#nbrs, 2, "two neighbours")
				local by = {}
				for _, n in ipairs(nbrs) do by[n.port] = n end
				assert_eq(by.wan.chassis_id,  "aa:bb:cc:00:00:01",             "wan chassis_id")
				assert_eq(by.wan.system_name, "ap-upstream",                   "wan system_name")
				assert_eq(by.wan.port_id,     "aa:bb:cc:00:00:01",             "wan port_id")
				assert_eq(by.wan.system_desc, "OpenWrt 25.12.6 @ ap-upstream", "wan descr as a string")
				assert_eq(by.wan.port_descr,  "br-lan",                        "wan port descr as a string")
				assert_eq(by.lan1.chassis_id,  "DESKTOP",                      "unnamed chassis id")
				assert_eq(by.lan1.system_name, "",                             "unnamed chassis has no name")
				assert_eq(by.lan1.port_id,     "aa:bb:cc:00:00:02",            "lan1 port_id")
			end)
		end
	},
	{
		name = "lldp: lldpd 1.x keyed JSON with a single interface object",
		fn = function()
			local one = '{"lldp":{"interface":{"lan2":{"via":"LLDP","chassis":{"sw":{"id":{"type":"mac","value":"aa:bb:cc:00:00:03"}}},"port":{"id":{"type":"ifname","value":"port7"}}}}}}'
			with_cmd(one, function()
				local nbrs = lldp.neighbors()
				assert_eq(#nbrs, 1, "one neighbour")
				assert_eq(nbrs[1].port,        "lan2",              "local port from the key")
				assert_eq(nbrs[1].system_name, "sw",                "name from the chassis key")
				assert_eq(nbrs[1].chassis_id,  "aa:bb:cc:00:00:03", "chassis_id")
				assert_eq(nbrs[1].port_id,     "port7",             "port_id")
			end)
		end
	},
}
