--[[
	State persistence for openuf.

	Reads and writes /etc/openuf/state.json (configurable via M._state_file,
	which the entry points set from conf.lua's config.state_file).

	Typed fields, each with a default that a wrong-typed value on disk falls
	back to: authkey (32-char hex), adopted (bool), cfgversion (string),
	inform_url (string), use_gcm (bool), upgrade_requested_version (string),
	upgrade_requested_url (string), blocked_stas (array of MAC strings).

	Everything else save() was handed comes back from load() as-is. That is
	not an accident of cjson.encode -- it is load-bearing: inform.lua keeps
	the switch reversibility ledger (swvlan_backup), the IP Settings mode
	(ip_mode, static_*), the last identity MAC (mac), the Locate and LED
	state here too, and USAGE.md documents them as persisted. load() used to
	read back only the typed fields above, so all of those were written on
	every save and silently discarded on every start: the identity-change
	warning never had a previous MAC to compare against, and a daemon
	restart made the switch ledger re-snapshot already-mutated sections as
	the board's originals.

	Security invariant: if adopted == false, authkey is always reset to the
	default key on load, regardless of what the file contains. This prevents a
	stale key from blocking adoption after a reset.
]]--

local cjson = require("cjson")
-- util.lua sits next to this file: found by our own path, never the working
-- directory (syswrapper loads this by absolute path, as root, from any cwd).
local util = package.loaded["openuf.util"]
	or assert(loadfile(((debug.getinfo(1, "S").source or ""):match("^@(.*/)") or "") .. "util.lua"))()

local M = {}

-- Default adoption key (pre-shared, well-known across all UniFi firmware)
M.DEFAULT_KEY = "ba86f2bbe107c7c57eb5f2690775c712"

-- Override this in tests to point at a temp file
M._state_file = "/etc/openuf/state.json"

-- The inform URL a device uses until a controller (or `syswrapper.sh
-- set-inform`) gives it one. inform.lua's entry point sets this from
-- conf.lua's inform_url; it only ever fills a state.json that has no URL of
-- its own, so an adopted device keeps whatever it was assigned and a factory
-- reset goes back to conf.lua.
M.DEFAULT_INFORM_URL = "http://unifi:8080/inform"

local function defaults()
	return {
		authkey                  = M.DEFAULT_KEY,
		adopted                  = false,
		cfgversion               = "",
		inform_url               = M.DEFAULT_INFORM_URL,
		use_gcm                  = false,
		upgrade_requested_version = "",
		upgrade_requested_url     = "",
		-- /proc/uptime when the controller's upgrade was accepted; 0 = none.
		upgrade_accepted_uptime   = 0,
		-- /proc/sys/kernel/random/boot_id at that moment ("" = unknown).
		upgrade_accepted_boot     = "",
		blocked_stas             = {},
	}
end

-- The fields with a fixed type. Anything else in the file is carried through
-- untouched (see the header), but these are DROPPED when the on-disk value
-- has the wrong type -- the eight with a default fall back to it, the rest
-- come back absent. A corrupted `adopted: "yes"` must not become truthy, and
-- a `locating: "no"` must not read as "still locating" at startup. The list
-- is documentation as much as protection: every field openUF persists is
-- named here with its type, without making the name a registration step a
-- new field can forget (upstream's whitelist approach reintroduced exactly
-- that hazard). state.json is not a trusted input -- an operator edits it,
-- syswrapper writes it.
local TYPED = {
	authkey                   = "string",
	adopted                   = "boolean",
	cfgversion                = "string",
	-- plugins.fingerprint() of the plugins the last push was built with.
	plugins_fp                = "string",
	-- The openUF version that last started here (inform._reconcile_plugins).
	written_by                = "string",
	inform_url                = "string",
	inform_addr               = "string",
	-- The configured controller address (UCI openuf.main.inform_url or
	-- conf.lua) as last seen at startup; see apply_conf_url.
	conf_inform_url           = "string",
	-- The controller's web UI link (mgmt_cfg mgmt_url), for the device page.
	mgmt_url                  = "string",
	use_gcm                   = "boolean",
	upgrade_requested_version = "string",
	upgrade_requested_url     = "string",
	upgrade_accepted_uptime   = "number",
	upgrade_accepted_boot     = "string",
	-- The version to report again once no openUF update is waiting (selfupdate.lua).
	version_held              = "string",
	blocked_stas              = "table",
	-- Identity, re-derived at startup by inform's _populate_net_info. Kept
	-- so the PREVIOUS run's values are readable at that moment: M.run
	-- compares the loaded mac against the live one to catch a modelmap
	-- change that silently re-identifies an adopted device.
	mac                       = "string",
	ip                        = "string",
	hostname                  = "string",
	-- Controller-pushed IP settings. ip_mode is the "was I static before?"
	-- guard on the DHCP path, which must not flush a working lease just
	-- because a steady-state push reaffirmed DHCP.
	ip_mode                   = "string",
	static_ip                 = "string",
	static_netmask            = "string",
	static_gateway            = "string",
	static_dns                = "table",
	-- Commit-confirm for a management address change: the old mode and
	-- static_* values plus a kernel snapshot, until a controller reply
	-- confirms the new address (inform.lua _ip_rollback).
	ip_rollback               = "table",
	-- Live kernel state, not UCI, so it is reapplied from here at startup the
	-- way the blocked-client rules are. locate_prev_trigger is the LED
	-- trigger a Locate displaced, for the unset-locate that may arrive after
	-- a restart.
	led_enabled               = "boolean",
	resetbtn_locked           = "boolean",
	led_color                 = "string",
	-- mgmt_cfg's capability list asked for STA_ASSOC_TRACKER notifs. Only
	-- carried by setparam, so it has to outlive a restart.
	notif_assoc_stat          = "boolean",
	-- mgmt_cfg's stun_url, the controller's STUN server (stun.lua). Only
	-- carried by setparam, likewise.
	stun_url                  = "string",
	-- The VAP ifnames a WiFi Blackout Schedule took down (wlansched.lua),
	-- until they are brought back up (also after a restart in between).
	sched_vaps_down           = "table",
	-- Uplink Connectivity Monitor (uplinkmon.lua): the controller's switch and
	-- custom host from the last push, and the BSS netdevs it took down.
	uplinkmon_enabled         = "boolean",
	uplinkmon_host            = "string",
	uplinkmon_down            = "table",
	-- Per-client WiFi Speed Limits from rate-update ({mac = {up=, down=}}
	-- kbps, -1 = none), one association each (inform._shaper_resync).
	sta_rates                 = "table",
	locating                  = "boolean",
	locate_prev_trigger       = "string",
	-- The per-port VLAN reversibility ledgers: the stock switch_vlan `ports`
	-- strings openUF overwrote (swconfig), and br-lan's port list exactly as
	-- the board shipped it (DSA). Without them restore() has nothing to put
	-- back and the board keeps openUF's VLAN config forever.
	swvlan_backup             = "table",
	swvlan_added              = "table",  -- what openUF put into stock sections
	dsa_brlan_ports           = "table",
	dsa_brvlan_ports          = "table",  -- and out of the user's bridge-vlan sections
	-- Commit-confirm for a switch VLAN push ({at, fails}), until a controller
	-- reply confirms it (mainloop.lua _swvlan_rollback).
	swvlan_rollback           = "table",
	-- A push the controller has on trial ({at, window, version}), and after it
	-- was undone the version that runs again (mainloop.lua _trial_check).
	trial                     = "table",
	cfgversion_effective      = "string",
	-- The controller's ebtables.* intent ({bpdu, tagdrop, ifnames}), so the
	-- nft rules l2guard builds from it come back after a reboot like the
	-- blocklist does.
	l2guard                   = "table",
	-- Airtime Fairness (atf.mode): a debugfs flag, back on after a reboot.
	atf_enabled               = "boolean",
	-- Mesh backhaul (backhaul.lua): "wired" | "wireless", the wired socket the
	-- gateway was last seen behind -- a netdev (DSA, or a swconfig board's
	-- own-PHY socket) or, on swconfig, a physical switch port number -- and
	-- the controller's priority-1 parent.
	backhaul_mode             = "string",
	backhaul_wired_port       = "string",
	-- The gateway's address when last known: a boot onto a cable with nothing
	-- behind it gets no route to read it from.
	backhaul_gw               = "string",
	backhaul_wired_phys       = "number",
	backhaul_parent           = "string",
	-- Multi-hop (backhaul.lua): the mesh downlinks heard, {bssid = {id, sta,
	-- desc, t}} -- desc when it is this device's own descendant, which its
	-- station must never join -- the version 2 element this device's own
	-- downlink beacons, and the parent pin and blacklist (space-separated
	-- BSSIDs) last written to the uplink station.
	backhaul_seen             = "table",
	backhaul_ie               = "string",
	backhaul_pin              = "string",
	backhaul_blacklist        = "string",
	-- The parent (BSSID) this device moved to because it is faster, while the
	-- controller names none.
	backhaul_auto             = "string",
	-- The last pushed mesh uplink ({radio, vport, devname}): a push that
	-- leaves the uplink out while the AP is on the mesh keeps the station.
	backhaul_ul               = "table",
	-- The stages of the last config push that failed ("switch,l2guard") and
	-- when (inform._note_push): kept so a restart does not hide a drift the
	-- controller will not repair by itself. Gone with a Forget.
	push_fail_stages          = "string",
	push_fail                 = "number",
	-- The tagged SSIDs' VLANs carried over the mesh hop on a swconfig board
	-- ({bridge, vids}, meshvlan.lua): kernel state, rebuilt at startup.
	meshvlan                  = "table",
	-- Guest portal: the WLANs that need it ({wlanconf_id = true}, from the
	-- last system_cfg) and the guests the controller authorized
	-- ({mac = epoch s}, from authorize-guest). Only carried by pushes and
	-- one-shot cmds, so both have to outlive a restart.
	guest_wlans               = "table",
	-- Every guest WLAN, portal or not: where the guest restrictions apply.
	guest_wlans_all           = "table",
	guest_authorized          = "table",
	-- The RADIUS DAS relay's plan (inform._das_plan): {port, wlans}.
	das                       = "table",
	-- SNMP Monitoring (snmp.lua): openUF owns /etc/config/snmpd (the device's
	-- file kept in /etc/openuf/snmpd.orig), and whether snmpd was enabled before.
	snmp_owned                = "boolean",
	snmp_was_enabled          = "boolean",
	-- The portal's enforcement facts (guestportal.parse) while it is on;
	-- the nft tables are rebuilt from it at startup.
	guest_portal              = "table",
	-- mgmt_cfg selfrun_guest_mode: "pass" lets guests through while the
	-- controller is unreachable, "off" takes the guest WLANs down.
	guest_selfrun             = "string",
	-- The guest VAP ifnames selfrun_guest_mode=off took down, until they
	-- are brought back up (also after a restart in between).
	guest_vaps_down           = "table",
	-- Reported as guest_token while the portal is on (32 hex).
	guest_token               = "string",
	-- The walled garden's domain half, resolved: {allowed = {name = {ip, ...}},
	-- restricted = {...}}. Kept so a reboot rebuilds the chains from the last
	-- good answers instead of waiting on DNS, and so a name that stops
	-- resolving keeps the addresses it had (guestportal.resolve_garden).
	guest_wg_ips              = "table",
}
-- Exported for tests and tooling that check what survives a restart (upstream
-- names the same table FIELDS).
M.FIELDS = TYPED

-- The bytes this process last read from or wrote to each state file (false
-- for a file that was missing), so save() can tell when another process --
-- syswrapper's set-inform, set-adopt or reset-inform -- wrote it in between.
M._seen = {}

local function read_raw(path)
	local f = io.open(path, "r")
	if not f then return nil end
	local raw = f:read("*a")
	f:close()
	return raw
end

-- Load state from disk. Missing file returns defaults. Applies security
-- invariant: resets authkey if adopted == false.
-- Second result: true when the file was damaged (not JSON, or adopted without
-- a usable key), which is not the controller forgetting the AP.
function M.load()
	local raw = read_raw(M._state_file)
	M._seen[M._state_file] = raw or false
	if not raw then
		return defaults()
	end

	local ok, tbl = pcall(cjson.decode, raw)
	if not ok or type(tbl) ~= "table" then
		-- Falling back to defaults here means the device comes up UNADOPTED
		-- with the well-known key -- the right call for a garbage file, but
		-- it must not be silent, because from the controller's side it is
		-- indistinguishable from a factory reset. An EMPTY file is normal
		-- (install.sh --bootstrap-adopt pre-creates one) and says nothing.
		local damaged = type(raw) == "string" and raw:match("%S") ~= nil or nil
		if damaged then
			io.stderr:write("state: " .. M._state_file .. " is not valid JSON -- "
				.. "starting from defaults; the device will appear unadopted\n")
		end
		return defaults(), damaged
	end

	local st = defaults()
	for k, v in pairs(tbl) do
		local want = TYPED[k]
		if want then
			if type(v) == want then st[k] = v end
		else
			-- cjson decodes JSON null to a userdata sentinel, which is the
			-- one value type that has no business in the state table.
			local t = type(v)
			if t == "string" or t == "boolean" or t == "number" or t == "table" then
				st[k] = v
			end
		end
	end

	-- blocked_stas is a list, but a cjson build that tags decoded objects
	-- (the lab image's) saves `{}` plus an append as {"1":mac}, which
	-- reloads with a string key that ipairs never sees -- every block gone
	-- after a restart. Rebuild it as a plain array, in key order.
	local entries = {}
	for k, v in pairs(st.blocked_stas) do
		if type(v) == "string" and tonumber(k) then
			entries[#entries + 1] = {tonumber(k), v}
		end
	end
	table.sort(entries, function(a, b) return a[1] < b[1] end)
	st.blocked_stas = {}
	for i, e in ipairs(entries) do st.blocked_stas[i] = e[2] end

	-- Security invariant: never use a custom key when not adopted
	local damaged
	if not st.adopted then
		st.authkey = M.DEFAULT_KEY
	elseif type(tbl.authkey) ~= "string" or not st.authkey:match("^%x+$") or #st.authkey ~= 32 then
		-- An AES-128 key is 32 hex digits; anything else cannot encrypt an
		-- inform. Said out loud: the controller will see a key it never gave.
		io.stderr:write("state: " .. M._state_file .. " authkey is missing or not 32 hex digits -- "
			.. "using the default key; the device will need adopting again\n")
		st.authkey = M.DEFAULT_KEY
		-- And unadopted with it. "Adopted, on the default key" is a state
		-- nothing leaves: handle_response takes the controller's authkey only
		-- while adopted is false, so the device informed on the default key
		-- for good and every re-adoption was ignored.
		st.adopted = false
		damaged = true
	end

	return st, damaged
end

-- Save state to disk. Creates the parent directory only if the first write
-- fails (avoids shelling out to `mkdir -p` on every heartbeat, since the
-- directory almost always already exists).
--
-- Written to a sibling temp file and renamed into place. rename(2) is atomic
-- within a filesystem, so a power cut or a full overlay mid-write leaves
-- either the old file or the new one and never a truncated one. That matters
-- more here than for most files: load() reads unparseable JSON as "start from
-- defaults", which resets the authkey and clears `adopted` -- so an in-place
-- write interrupted at the wrong moment cost the adoption outright.
-- A side effect worth knowing: the bootstrap account now needs write
-- permission on the DIRECTORY, not on the previous file.
--
-- M.last_written keeps the exact bytes, so inform's change detection can tell
-- this process's own write from syswrapper's: without it every save was read
-- back on the next heartbeat as an out-of-process change, and the full reload
-- rebuilt the firewall's nft table each time.
--
-- A file another process wrote since this one last read or wrote it is left
-- alone, and save returns false. The daemon saves its in-memory table many
-- times a heartbeat, and that table predates such a write until the next
-- heartbeat reloads it: a `set-inform` just after a `reset-inform` was
-- overwritten with the default URL the daemon had reloaded a moment before
-- (two JIDU6401s, 2026-10-29). Skipping the save loses nothing the daemon
-- cannot rebuild, and the next reload takes the newer file.
-- The saved file's mode. state.json holds the authkey, and a save makes a
-- new file (temp + rename) that would otherwise take the writer's umask --
-- 0644 under procd, world-readable. share_gid is the SSH bootstrap
-- account's group while that account exists (openuf-bootstrap.sh makes
-- the file root:<gid> 0660 so the account can adopt): inform sets it from
-- /etc/passwd, and a save keeps it; false = no account, owner-only. nil =
-- this process does not know (syswrapper set-inform / reset-inform, run as
-- root): keep the group of the state.json in place, when it is
-- group-readable, or a root save would lock the account out of the file
-- until the daemon next saves (yesrab review of PR 5, 2026-11-17).
-- Set on the temp file, before the rename,
-- so state.json never exists with another mode. Not a umask on the daemon:
-- hostapd runs as user network and reads files the daemon writes.
--
-- The same command then flushes the temp file to the flash, still before the
-- rename. rename(2) orders the NAMES, not the data: on UBIFS (every NAND
-- board) a power cut soon after an unflushed write-and-rename leaves
-- state.json present and EMPTY, which load() reads as defaults -- the device
-- comes back unadopted on the well-known key. busybox has `fsync FILE`;
-- where it is missing, `sync FILE` (a whole-filesystem sync on a busybox
-- without the per-file form) does the job. Best effort: a failed flush is
-- no worse than no flush.
M.share_gid = nil
M._execute  = os.execute
M._popen    = io.popen
-- `ls -ln`: GNU, BusyBox and BSD all print mode, links, uid, gid first.
-- gid 0 is not the account's: an old 0644 root:root file stays owner-only.
local function current_gid(path)
	local h = M._popen("ls -ln " .. util.shq(path, true) .. " 2>/dev/null")
	if not h then return nil end
	local line = h:read("*l")
	h:close()
	local gid = tonumber(line and line:match("^%-...r%S*%s+%d+%s+%d+%s+(%d+)%s"))
	return gid ~= 0 and gid or nil
end
local function protect(path)
	local q = util.shq(path, true)
	local gid = M.share_gid
	if gid == nil then gid = current_gid(M._state_file) end
	gid = tonumber(gid)
	local mode
	if gid then
		-- A gone group (the account removed since /etc/passwd was read) falls
		-- back to owner-only, never to the writer's umask.
		mode = "chgrp " .. math.floor(gid) .. " " .. q .. " && chmod 660 " .. q
			.. " || chmod 600 " .. q
	else
		mode = "chmod 600 " .. q
	end
	M._execute(mode)
end
local function flush(path)
	local q = util.shq(path, true)
	M._execute("fsync " .. q .. " 2>/dev/null || sync " .. q .. " 2>/dev/null")
end

M.last_written = nil
-- body into path through a temp file, never leaving a short or readable one
-- behind. lock sets the temp file's mode. Raises when it cannot.
local function replace_file(path, body, lock)
	local tmp = path .. ".tmp"
	local f = io.open(tmp, "w")
	if not f then
		local dir = path:match("^(.*)/[^/]+$")
		if dir then os.execute("mkdir -p " .. util.shq(dir, true)) end
		f = io.open(tmp, "w")
		if not f then
			error("state.save: cannot write to " .. tmp)
		end
	end
	-- The mode goes on the EMPTY file: the body holds the authkey, and a file
	-- made with the writer's umask (0644) must never hold it, even briefly.
	lock(tmp)
	-- A full overlay fails the write or the close, not the open. Renaming that
	-- short file over the good one cost the adoption on the next start (the
	-- load falls back to defaults), so the old file stays until a write lands.
	local wrote, werr = f:write(body)
	local closed, cerr = f:close()
	if not (wrote and closed) then
		os.remove(tmp)
		error("state.save: cannot write " .. tmp .. ": " .. tostring(werr or cerr)
			.. " -- keeping the previous state file")
	end
	flush(tmp)
	local ok, err = os.rename(tmp, path)
	if not ok then
		os.remove(tmp)
		error("state.save: cannot replace " .. path .. ": " .. tostring(err))
	end
end

function M.save(st)
	local seen = M._seen[M._state_file]
	if seen ~= nil then
		local now = read_raw(M._state_file)
		if now and now ~= seen then
			io.stderr:write("state: " .. M._state_file .. " was changed by another "
				.. "process -- not overwriting it\n")
			return false
		end
	end
	local body = cjson.encode(st)
	replace_file(M._state_file, body, protect)
	M.last_written = body
	M._seen[M._state_file] = body
	return true
end

-- The controller's last configuration (system_cfg), next to the state file,
-- with the cfgversion it was applied under in the first line. The controller
-- does not send it again while the AP is connected, so what has to be built
-- anew from it (inform._ask_again) takes it from here. Owner-only: it holds
-- the WiFi keys, as /etc/config/wireless does.
-- before: the one a push on trial replaced (mainloop._arm_trial).
function M.push_file(before)
	return (M._state_file:match("^.*/") or "") .. "last-push" .. (before and "-before" or "")
end

function M.keep_push(version, sys, before)
	local body = tostring(version) .. "\n" .. sys
	if read_raw(M.push_file(before)) == body then return end
	replace_file(M.push_file(before), body, function(p) M._execute("chmod 600 " .. util.shq(p, true)) end)
end

-- The kept system_cfg when it is the one of this version, else nil.
function M.kept_push(version, before)
	local v, sys = (read_raw(M.push_file(before)) or ""):match("^([^\n]*)\n(.*)$")
	return v == version and sys or nil
end

function M.drop_push()
	os.remove(M.push_file())
	os.remove(M.push_file(true))
end

-- Reset state to defaults and persist immediately. Returns the fresh table
-- and whether it reached the disk: the in-memory defaults are right either
-- way, but a caller that reports success needs to know (a refused save is
-- said by save itself, a raise here). url, when given, replaces the default
-- address (syswrapper's reset-inform keeps the user's controller).
-- seen: the configured address at reset time, kept as conf_inform_url so a
-- change made after a Forget still counts as a change (apply_conf_url).
function M.reset(url, seen)
	local st = defaults()
	if type(url) == "string" and url:match("^https?://") then st.inform_url = url end
	if type(seen) == "string" and seen:match("^https?://") then st.conf_inform_url = seen end
	local ok, res = pcall(M.save, st)
	if not ok then
		io.stderr:write("state: reset not saved: " .. tostring(res) .. "\n")
	end
	return st, ok and res == true
end

-- The configured controller address takes effect when the user CHANGES it
-- (Local Settings, LuCI Settings, `uci set` + reload): a JIDU6J01 user on
-- beta7 saved one and nothing happened, because it only ever filled a
-- state.json with no URL. An unchanged one never overrides what the
-- controller assigned. The first run with no record only notes it, so an old
-- UCI value nobody looked at cannot move an adopted AP on upgrade.
-- Returns true when st changed and needs saving.
function M.apply_conf_url(st, url)
	if type(url) ~= "string" or not url:match("^https?://") then return false end
	local seen = st.conf_inform_url
	if seen == url then return false end
	st.conf_inform_url = url
	if seen ~= nil and st.inform_url ~= url then st.inform_url = url end
	return true
end

return M
