--[[
	The controller's "support file" button (Devices -> an AP; fw2_caps 0x10000).
	The command brings a one-time token, the address to send the file to and the
	hash of that server's key. What goes up is the text of `openuf support`, names,
	addresses and secrets already swapped for tokens (hook/support-scrub.lua).

	Collecting takes up to half a minute, so the daemon only hands the command to
	this same file run as a program, detached. Captured on a 10.6 controller:
	PROTOCOL-VALIDATION.md, "get-support-file".
]]
local M = {}

local DIR = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
M.JOB     = "/var/run/openuf-support-job"  -- holds the token until the upload has read it
M.TIMEOUT = 60                             -- seconds for the whole upload
M._popen  = io.popen

-- lua-openssl, which the package needs anyway; an older install may lack it.
function M.available()
	return (pcall(require, "openssl"))
end

-- The command's fields, checked: they end up in an HTTP request.
function M.parse(resp)
	local url, token, pin = resp.upload_url, resp.token, resp.pinned_pubkey
	if type(url) ~= "string" or type(token) ~= "string" or type(pin) ~= "string" then
		return nil, "a field is missing"
	end
	local host, rest = url:match("^https://%[([%x:]+)%](.*)$")
	if not host then host, rest = url:match("^https://([%w%.%-]+)(.*)$") end
	local port, path = (rest or ""):match("^:?(%d*)(/[%w%p]*)$")
	if not path then return nil, "upload address not understood" end
	pin = pin:match("^sha256//([%w%+/=]+)$")
	if not pin then return nil, "no key hash for the server" end
	if not token:match("^[%w%+/=_%.~%-]+$") then return nil, "token not understood" end
	return {host = host, port = tonumber(port) or 443, path = path, token = token, pin = pin}
end

-- Daemon side: start the upload and come straight back.
function M.start(resp)
	local job, why = M.parse(resp)
	if not job then
		io.stderr:write("supportfile: not sent: " .. why .. "\n")
		return false
	end
	-- The token goes through a file only root can read, not a command line.
	local p = M._popen("umask 077; rm -f " .. M.JOB .. "; cat >" .. M.JOB .. "; nice lua '" .. DIR
		.. "supportfile.lua' </dev/null 2>&1 | logger -t openuf >/dev/null 2>&1 &", "w")
	if not p then return false end
	p:write(require("cjson").encode({upload_url = resp.upload_url, token = resp.token,
		pinned_pubkey = resp.pinned_pubkey}))
	p:close()
	return true
end

-- TLS to the job's server: {pin, write, read, close}, or nil and why.
function M._connect(job)
	local socket, openssl = require("socket"), require("openssl")
	local tcp, stop = socket.tcp(), socket.gettime() + M.TIMEOUT
	tcp:settimeout(10)
	local ok, err = tcp:connect(job.host, job.port)
	if not ok then tcp:close(); return nil, "connect failed: " .. tostring(err) end
	tcp:settimeout(0)
	local ctx = openssl.ssl.ctx_new("TLS")
	ctx:verify_mode(openssl.ssl.none)  -- self-signed; M.upload checks the key instead
	local tls = ctx:ssl(tcp:getfd())
	local function wait(method, arg)
		while true do
			local r, e = tls[method](tls, arg)
			if r then return r end
			local left = stop - socket.gettime()
			if left <= 0 then return nil, method .. ": timeout" end
			if e == "want_read" then socket.select({tcp}, nil, left)
			elseif e == "want_write" then socket.select(nil, {tcp}, left)
			else return nil, method .. " failed: " .. tostring(e) end
		end
	end
	local function close() tcp:close() end
	ok, err = wait("connect")
	if not ok then close(); return nil, "TLS " .. err end
	local pem = tls:peer():pubkey():export()
	local der = openssl.base64(pem:gsub("%-%-%-%-%-[^\n]*", ""):gsub("%s", ""), false)
	return {
		pin   = openssl.base64(openssl.digest.digest("sha256", der, true), true),
		write = function(s) return wait("write", s) end,
		read  = function() return wait("read", 4096) end,
		close = close,
	}
end

function M.upload(job, text)
	local c, err = M._connect(job)
	if not c then return false, err end
	if c.pin ~= job.pin then
		c.close()
		return false, "the server's key is not the one the controller named"
	end
	local b = "openuf-support-file-boundary"
	local body = "--" .. b .. '\r\nContent-Disposition: form-data; name="file"; filename="openuf-support.txt"\r\n'
		.. "Content-Type: text/plain\r\n\r\n" .. text .. "\r\n--" .. b .. "--\r\n"
	local host = job.host:find(":", 1, true) and "[" .. job.host .. "]" or job.host
	local answer
	local ok, werr = c.write("POST " .. job.path .. " HTTP/1.1\r\nHost: " .. host .. ":" .. job.port
		.. "\r\nAuthorization: Bearer " .. job.token .. "\r\nContent-Type: multipart/form-data; boundary=" .. b
		.. "\r\nContent-Length: " .. #body .. "\r\nConnection: close\r\n\r\n" .. body)
	if ok then answer, werr = c.read() end
	c.close()
	if not answer then return false, werr end
	local status = answer:match("^HTTP/%S+ (%d+)")
	if status ~= "200" then return false, "the controller answered " .. tostring(status) end
	return true
end

local function main()
	local f = assert(io.open(M.JOB, "r"))
	local job = assert(M.parse(require("cjson").decode(f:read("*a"))))
	f:close()
	os.remove(M.JOB)
	local p = assert(io.popen("sh '" .. DIR .. "hook/openuf-support.sh' --stdout 2>/dev/null"))
	local text = p:read("*a")
	p:close()
	if text == "" then print("supportfile: not sent: no support log"); return end
	local ok, err = M.upload(job, text)
	print("supportfile: " .. (ok and "sent to the controller, " .. #text .. " bytes" or "not sent: " .. tostring(err)))
end

if arg and arg[0] and arg[0]:match("supportfile%.lua$") then main() end

return M
