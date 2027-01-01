-- Tests for openuf/supportfile.lua (the controller's "support file" button).
-- Run from project root: lua tests/run_tests.lua

OPENUF_TEST_MODE = true
local cjson = require("cjson")
local sf = dofile("openuf/supportfile.lua")

-- As a 10.6 controller sends it (lab, 2027-01-01), values made up.
local function cmd(over)
	local c = {_type = "cmd", cmd = "get-support-file", token = "dG9r+ZW4/w==", pinned_pubkey = "sha256//cGlu",
		upload_url = "https://192.0.2.9:28082/v2/upload/api/site/default/support/upload?mac=x&ts=1"}
	for k, v in pairs(over or {}) do c[k] = v end
	return c
end

local function conn(pin, answer)
	local c = {pin = pin, sent = "", closed = false}
	c.write = function(s) c.sent = c.sent .. s; return #s end
	c.read = function() return answer end
	c.close = function() c.closed = true end
	return c
end

return {
	{
		name = "supportfile: the command is taken apart, and anything odd is refused",
		fn = function()
			local j = sf.parse(cmd())
			assert_eq(j.host, "192.0.2.9"); assert_eq(j.port, 28082)
			assert_eq(j.path, "/v2/upload/api/site/default/support/upload?mac=x&ts=1")
			assert_eq(j.pin, "cGlu"); assert_eq(j.token, "dG9r+ZW4/w==")
			assert_eq(sf.parse(cmd({upload_url = "https://unifi.example/up"})).port, 443)
			assert_eq(sf.parse(cmd({upload_url = "https://[2001:db8::1]:28082/up"})).host, "2001:db8::1")
			for name, over in pairs({
				["plain http"] = {upload_url = "http://192.0.2.9:28082/up"},
				["no pin"]     = {pinned_pubkey = ""},
				["other pin"]  = {pinned_pubkey = "md5//cGlu"},
				["line break in the token"] = {token = "a\r\nX: y"},
				["line break in the url"]   = {upload_url = "https://h/up\r\nX: y"},
				["token is a table"]        = {token = {}},
			}) do
				assert_nil(sf.parse(cmd(over)), name)
			end
			assert_nil(sf.parse({}), "empty command")
		end
	},
	{
		name = "supportfile: nothing is sent to a server with another key",
		fn = function()
			local o, c = sf._connect, conn("b3RoZXI=", "HTTP/1.1 200 \r\n")
			sf._connect = function() return c end
			local ok = sf.upload(sf.parse(cmd()), "log")
			sf._connect = o
			assert_false(ok); assert_eq(c.sent, ""); assert_true(c.closed)
		end
	},
	{
		name = "supportfile: the log goes up as form field `file` with the token, and the answer counts",
		fn = function()
			local o, c = sf._connect, conn("cGlu", "HTTP/1.1 200 \r\n")
			sf._connect = function() return c end
			local ok = sf.upload(sf.parse(cmd()), "the log")
			local c2 = conn("cGlu", "HTTP/1.1 404 \r\n")
			sf._connect = function() return c2 end
			local ok2, why = sf.upload(sf.parse(cmd()), "the log")
			sf._connect = function() return nil, "refused" end
			local ok3, why3 = sf.upload(sf.parse(cmd()), "the log")
			sf._connect = o
			assert_true(ok)
			local head, body = c.sent:match("^(.-\r\n)\r\n(.*)$")
			assert_eq(head:match("^[^\r]+"), "POST /v2/upload/api/site/default/support/upload?mac=x&ts=1 HTTP/1.1")
			assert_true(head:find("\r\nHost: 192.0.2.9:28082\r\n", 1, true) ~= nil, "host")
			assert_true(head:find("\r\nAuthorization: Bearer dG9r+ZW4/w==\r\n", 1, true) ~= nil, "token")
			assert_eq(tonumber(head:match("Content%-Length: (%d+)")), #body, "length")
			local b = head:match("boundary=(%S+)")
			assert_eq(body, "--" .. b .. '\r\nContent-Disposition: form-data; name="file"; filename="openuf-support.txt"\r\n'
				.. "Content-Type: text/plain\r\n\r\nthe log\r\n--" .. b .. "--\r\n")
			assert_false(ok2); assert_true(why:find("404", 1, true) ~= nil, "says what came back")
			assert_false(ok3); assert_eq(why3, "refused")
		end
	},
	{
		name = "supportfile: the daemon hands over the job and the token is on no command line",
		fn = function()
			local o, line, job = sf._popen, nil, nil
			sf._popen = function(l) line = l
				return {write = function(_, s) job = s end, close = function() end} end
			local ok, bad = sf.start(cmd()), nil
			local first = line; line = nil
			bad = sf.start(cmd({pinned_pubkey = ""}))
			sf._popen = o
			assert_true(ok); assert_false(bad); assert_nil(line, "a refused command starts nothing")
			assert_nil(first:find("dG9r", 1, true), "token")
			assert_true(first:find("umask 077", 1, true) ~= nil); assert_true(first:find("&%s*$") ~= nil, "detached")
			assert_eq(sf.parse(cjson.decode(job)).token, "dG9r+ZW4/w==", "the job is read back the same way")
		end
	},
}
