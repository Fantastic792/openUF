--[[
	AES-128-CBC and AES-128-GCM wrappers.

	Backend selection (in priority order):
	  1. lua-openssl (require "openssl") — preferred. apk package "lua-openssl"
	     on OpenWrt 25.12+. In-process, supports both CBC and GCM.
	  2. luacrypto  (require "crypto")   — legacy. Only on older OpenWrt where the
	     "luacrypto" package still exists (dropped from the 25.12 feeds).
	Neither binding: an error. No openssl(1) CLI fallback (see below).

	All keys and IVs are passed as 32-char hex strings (16 raw bytes).
	Plaintext and ciphertext are Lua binary strings.
]]--

local M = {}

M.DEFAULT_KEY = "ba86f2bbe107c7c57eb5f2690775c712"

-- Injectable for tests: override to return deterministic IVs
M._random_bytes = nil

-- Convert 32-char hex string → 16-byte binary string
function M.hex_to_bin(hex)
	return (hex:gsub("..", function(h) return string.char(tonumber(h, 16)) end))
end

-- Convert binary string → hex string
function M.bin_to_hex(bin)
	return (bin:gsub(".", function(c) return string.format("%02x", string.byte(c)) end))
end

-- Generate a random binary string of `len` bytes (default 16)
function M.random_iv(len)
	len = len or 16
	if M._random_bytes then
		return M._random_bytes(len)
	end
	-- Try /dev/urandom (available on Linux and macOS)
	local f = io.open("/dev/urandom", "rb")
	if f then
		local bytes = f:read(len)
		f:close()
		if bytes and #bytes == len then return bytes end
	end
	-- No fallback to math.random seeded from os.time(): an IV anyone can
	-- guess from the clock is worse than an inform that is not sent.
	error("crypto: /dev/urandom unreadable -- no IV")
end

-- PKCS#7 pad to block boundary
local function pkcs7_pad(data, blocksize)
	blocksize = blocksize or 16
	local pad = blocksize - (#data % blocksize)
	return data .. string.rep(string.char(pad), pad)
end

-- Strip PKCS#7 padding; raises error on invalid padding
local function pkcs7_unpad(data)
	if #data == 0 then error("pkcs7_unpad: empty input") end
	local pad = string.byte(data, #data)
	if pad < 1 or pad > 16 then
		error("pkcs7_unpad: invalid padding byte " .. tostring(pad))
	end
	for i = #data - pad + 1, #data do
		if string.byte(data, i) ~= pad then
			error("pkcs7_unpad: padding mismatch at byte " .. i)
		end
	end
	return data:sub(1, #data - pad)
end

-- Backend detection. lua-openssl is preferred; luacrypto is a legacy fallback.
--
-- luacrypto is only looked for without lua-openssl, and only as the C module
-- it is: Lua's default package.path includes "./?.lua", and the daemons run
-- from /opt/openuf, so require("crypto") resolved right back to this file and
-- loaded a second copy of it into package.loaded for the life of the process.
-- package.path is emptied for that one require. The shape check stays as a
-- belt: this module's own table has no `encrypt`.
local _ossl_ok,   _ossl    = pcall(require, "openssl")
local _crypto_ok, _lcrypto = false, nil
if not _ossl_ok then
	local path = package.path
	package.path = ""
	_crypto_ok, _lcrypto = pcall(require, "crypto")
	package.path = path
	_crypto_ok = _crypto_ok and type(_lcrypto) == "table" and type(_lcrypto.encrypt) == "function"
end

-- No AES binding at all. There used to be an openssl(1) CLI fallback here; it
-- put the authkey on a command line (readable in /proc by any local user) and
-- the plaintext inform in /tmp. lua-openssl is a hard dependency (Makefile
-- DEPENDS, install.sh), so its absence is a broken install and is said so.
local function _no_binding()
	error("crypto: no AES binding (install lua-openssl) -- refusing the openssl CLI, "
		.. "which would expose the key on a command line")
end

-- AES-128-CBC encrypt
-- key_hex: 32-char hex string
-- iv: 16-byte binary string (from M.random_iv())
-- plaintext: binary string
-- returns: ciphertext binary string (PKCS#7 padded)
function M.aes_cbc_encrypt(key_hex, iv, plaintext)
	local padded = pkcs7_pad(plaintext, 16)
	local key = M.hex_to_bin(key_hex)
	if _ossl_ok then
		-- lua-openssl: pad ourselves (padding(false)) so the wire format matches
		-- the controller, which PKCS#7-pads then encrypts with no extra padding.
		local ctx = _ossl.cipher.get("aes-128-cbc"):new(true, key, iv)
		ctx:padding(false)
		return ctx:update(padded) .. ctx:final()
	elseif _crypto_ok then
		-- luacrypto: encrypt(algo, data, key, iv[, raw])
		-- Pass raw=true (or omit for raw binary output depending on version)
		local ok, result = pcall(_lcrypto.encrypt, "aes-128-cbc", padded, key, iv, true)
		if not ok then
			-- Some versions don't take the raw flag; try without
			result = _lcrypto.encrypt("aes-128-cbc", padded, key, iv)
			-- Raw or base64, decided by length, not by guessing from the
			-- bytes: with no padding added, raw ciphertext is exactly as long
			-- as the padded input, and its bytes can by chance all be
			-- base64 letters. Anything else must decode to that length.
			if type(result) == "string" and #result ~= #padded then
				local ok2, dec = pcall(function() return require("mime").unb64(result) end)
				if not (ok2 and type(dec) == "string" and #dec == #padded) then
					error("crypto: luacrypto returned neither raw nor base64 ciphertext")
				end
				result = dec
			end
		end
		return result
	else
		_no_binding()
	end
end

-- AES-128-CBC decrypt
-- key_hex: 32-char hex string
-- iv: 16-byte binary string
-- ciphertext: binary string
-- returns: plaintext binary string (PKCS#7 stripped)
function M.aes_cbc_decrypt(key_hex, iv, ciphertext)
	local key = M.hex_to_bin(key_hex)
	if _ossl_ok then
		local ctx = _ossl.cipher.get("aes-128-cbc"):new(false, key, iv)
		ctx:padding(false)
		return pkcs7_unpad(ctx:update(ciphertext) .. ctx:final())
	elseif _crypto_ok then
		local ok, result = pcall(_lcrypto.decrypt, "aes-128-cbc", ciphertext, key, iv, true)
		if not ok then
			result = _lcrypto.decrypt("aes-128-cbc", ciphertext, key, iv)
		end
		return pkcs7_unpad(result)
	else
		_no_binding()
	end
end

-- lua-openssl learnt ctx:update(data, true) = AAD after 0.8.5, the version
-- OpenWrt 24.10 ships. 0.8.5 encrypts the AAD as plaintext instead: every
-- ciphertext and tag after it is wrong, the controller answers HTTP 400 and the
-- AP stays at "Adopting" (found by yesrab/openUF 6702c4e and finneu/openUF
-- 2ac9e00). Asked once: only a binding with the flag returns "" for AAD.
local _aad_flag
local function _has_aad_flag()
	if _aad_flag == nil then
		local ctx = _ossl.cipher.get("aes-128-gcm"):encrypt_new()
		ctx:init(string.rep("\0", 16), string.rep("\0", 12))
		_aad_flag = ctx:update("probe", true) == ""
	end
	return _aad_flag
end

-- One AES-128-GCM pass without AAD: the context and its output.
local function _gcm_pass(new, key, iv, data)
	local C   = _ossl.cipher
	local c   = C.get("aes-128-gcm")
	local ctx = c[new](c)
	ctx:ctrl(C.EVP_CTRL_GCM_SET_IVLEN, #iv)
	ctx:init(key, iv)
	ctx:padding(false)
	return ctx, #data > 0 and ctx:update(data) or ""
end

-- The tag over (aad, ct) from a binding that cannot take AAD. OpenSSL first tags
-- the ciphertext aad .. zero padding .. ct with no AAD. GCM hashes the same
-- blocks for that and for the real pair; only the last one, the two lengths,
-- differs. So the real tag is that tag XOR (difference of the lengths) * H, one
-- multiplication in GF(2^128) (NIST SP 800-38D, section 6.3).
local function _gcm_tag_no_flag(key, iv, aad, ct)
	local C   = _ossl.cipher
	local all = aad .. string.rep("\0", -#aad % 16) .. ct
	local _, pt = _gcm_pass("decrypt_new", key, iv, all)
	local ctx = _gcm_pass("encrypt_new", key, iv, pt)
	ctx:final()
	local tag = ctx:ctrl(C.EVP_CTRL_GCM_GET_TAG, 16)

	local ecb = C.get("aes-128-ecb"):encrypt_new()
	ecb:init(key)
	ecb:padding(false)
	local h = ecb:update(string.rep("\0", 16)) .. ecb:final()

	local bit = (package.loaded["openuf.util"]
		or assert(loadfile("util.lua") or loadfile("openuf/util.lua"))()).bit()
	local band, bxor, rshift, lshift = bit.band, bit.bxor, bit.rshift, bit.lshift
	local v, z = {}, {0, 0, 0, 0}
	for w = 1, 4 do
		local a, b, c, d = h:byte(4 * w - 3, 4 * w)
		v[w] = ((a * 256 + b) * 256 + c) * 256 + d
	end
	local x = {0, #aad * 8, 0, bxor(#ct * 8, #all * 8)}
	for i = 0, 127 do
		if band(rshift(x[math.floor(i / 32) + 1], 31 - i % 32), 1) == 1 then
			for w = 1, 4 do z[w] = bxor(z[w], v[w]) end
		end
		local low = band(v[4], 1)
		for w = 4, 2, -1 do v[w] = bxor(rshift(v[w], 1), lshift(band(v[w - 1], 1), 31)) end
		v[1] = bxor(rshift(v[1], 1), low == 1 and 0xe1000000 or 0)
	end
	local out = {}
	for i = 0, 15 do
		out[i + 1] = string.char(bxor(tag:byte(i + 1), band(rshift(z[math.floor(i / 4) + 1], 24 - 8 * (i % 4)), 255)))
	end
	return table.concat(out)
end

-- AES-128-GCM encrypt (requires luacrypto with AEAD/GCM support)
-- aad: optional binary string for authenticated additional data (the 40-byte
--      TNBU header per amd989/unifi-gateway; nil = no AAD)
-- Returns: ciphertext (binary string), auth_tag (16-byte binary string)
function M.aes_gcm_encrypt(key_hex, iv, plaintext, aad)
	local key = M.hex_to_bin(key_hex)
	if _ossl_ok then
		-- The TNBU IV field is 16 bytes; OpenSSL GCM defaults to a 12-byte
		-- nonce, so SET_IVLEN must precede init to accept the full IV.
		if aad and #aad > 0 and not _has_aad_flag() then
			local _, ct = _gcm_pass("encrypt_new", key, iv, plaintext)
			return ct, _gcm_tag_no_flag(key, iv, aad, ct)
		end
		local C   = _ossl.cipher
		local ctx = C.get("aes-128-gcm"):encrypt_new()
		ctx:ctrl(C.EVP_CTRL_GCM_SET_IVLEN, #iv)
		ctx:init(key, iv)
		ctx:padding(false)
		if aad and #aad > 0 then ctx:update(aad, true) end  -- true = AAD, not plaintext
		local ct  = ctx:update(plaintext) .. ctx:final()
		local tag = ctx:ctrl(C.EVP_CTRL_GCM_GET_TAG, 16)
		return ct, tag
	elseif _crypto_ok and _lcrypto.aead then
		local ctx = _lcrypto.aead("aes-128-gcm", key, iv, true)
		-- Feed AAD if the luacrypto binding exposes updateAAD (version-dependent)
		if aad and #aad > 0 and type(ctx.updateAAD) == "function" then
			ctx:updateAAD(aad)
		end
		local ct = ctx:update(plaintext)
		ct = ct .. ctx:final()
		local tag = ctx:getTag(16)
		return ct, tag
	end
	error("aes_gcm_encrypt: no GCM backend (install lua-openssl); use CBC instead")
end

-- AES-128-GCM decrypt
-- aad: optional binary string for AAD verification (must match what was used to encrypt)
-- Raises an error if authentication tag verification fails
function M.aes_gcm_decrypt(key_hex, iv, ciphertext, tag, aad)
	-- OpenSSL checks a shorter tag on only its own length (audit F-9)
	if type(tag) ~= "string" or #tag ~= 16 then error("aes_gcm_decrypt: tag is not 16 bytes") end
	local key = M.hex_to_bin(key_hex)
	if _ossl_ok then
		if aad and #aad > 0 and not _has_aad_flag() then
			if _gcm_tag_no_flag(key, iv, aad, ciphertext) ~= tag then
				error("aes_gcm_decrypt: authentication tag verification failed")
			end
			local _, pt = _gcm_pass("decrypt_new", key, iv, ciphertext)
			return pt
		end
		local C   = _ossl.cipher
		local ctx = C.get("aes-128-gcm"):decrypt_new()
		ctx:ctrl(C.EVP_CTRL_GCM_SET_IVLEN, #iv)
		ctx:init(key, iv)
		ctx:padding(false)
		if aad and #aad > 0 then ctx:update(aad, true) end
		local pt = ctx:update(ciphertext)
		ctx:ctrl(C.EVP_CTRL_GCM_SET_TAG, tag)
		local final = ctx:final()  -- verifies the tag; falsy on mismatch
		if not final then error("aes_gcm_decrypt: authentication tag verification failed") end
		return pt .. final
	elseif _crypto_ok and _lcrypto.aead then
		local ctx = _lcrypto.aead("aes-128-gcm", key, iv, false)
		if aad and #aad > 0 and type(ctx.updateAAD) == "function" then
			ctx:updateAAD(aad)
		end
		ctx:setTag(tag)
		local pt = ctx:update(ciphertext)
		pt = pt .. ctx:final()  -- final() verifies the tag; throws on mismatch
		return pt
	end
	error("aes_gcm_decrypt: no GCM backend (install lua-openssl)")
end

-- Returns true if GCM is supported by the available backend
function M.gcm_available()
	return (_ossl_ok and _ossl.cipher ~= nil)
		or (_crypto_ok and _lcrypto.aead ~= nil)
end

return M
