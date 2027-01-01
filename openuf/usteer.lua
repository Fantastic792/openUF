--[[
	Band Steering support via OpenWrt's usteer daemon.

	CONFIRMED live 2026-07-15 (toggled "Band Steering" in the controller's
	Behavior Controls panel, diffed system_cfg via debug_dump_file): real UniFi
	sends this as a per-WLAN wire field, wireless.<n>.no2ghz_oui ("enabled"/
	"disabled", only present on the WLAN's 2.4GHz/radio0 wireless.<n> entry --
	see inform.lua's _parse_wifi_system_cfg). It is a plain on/off toggle, not
	the 3-state Device.BandsteeringMode (off/equal/prefer_5g) enum an earlier
	version of this module assumed from paultyng/go-unifi's REST model --
	that enum belongs to the controller's admin API, not this wire protocol,
	and this controller version's UI only ever exposes a single checkbox.

	OpenWrt/hostapd has no band-steering concept at all -- there is no UCI
	wireless option for it (no2ghz_oui is a madwifi/QCA driver-specific
	convention: omitting the AP's own OUI from 2.4GHz beacons/probe responses
	nudges dual-band-capable clients toward 5GHz -- mainline mac80211/hostapd
	on OpenWrt has no equivalent). Real steering on OpenWrt requires the
	separate ubus-based `usteer` daemon (/etc/config/usteer), which itself
	depends on 802.11k (neighbor reports) + BSS Transition being enabled on
	every wifi-iface -- see ucihelper.apply_config's opts.band_steering_active
	handling, which forces those on network-wide whenever steering is enabled.

	The on/off switch is band_steering_interval, read from usteer's source
	(band_steering.c): every interval, usteer sends each 2.4 GHz client that
	has a same-SSID 5 GHz interface to steer to a BSS Transition request, and
	0 disables it. The daemon default is non-zero, so a running usteer steers
	unless openUF writes 0 -- which matters because Roaming Assistant keeps
	the daemon running with Band Steering off. band_steering_threshold, which
	an earlier version toggled 5/0, only biases load balancing (policy.c
	below_assoc_threshold) and is inert while load_balancing_threshold is 0,
	the default: toggling it switched nothing.
]]--

local M = {}
local util = package.loaded["openuf.util"]
	or assert(loadfile("util.lua") or loadfile("openuf/util.lua"))()

-- Injectable: UCI module and command runner, for tests.
M._uci     = nil
M._run_cmd = os.execute

-- Options in usteer.local that openUF owns. Each is written when set_enabled
-- wants a value for it and deleted when it wants none, so the daemon falls
-- back to its own default. band_steering_threshold is listed only so that a
-- value an earlier openUF wrote gets removed.
M.OWNED_OPTIONS = {"band_steering_interval", "aggressiveness", "band_steering_threshold"}

local function get_uci()
	if M._uci then return M._uci end
	return require("uci")
end

-- Enable or disable band steering, and keep the daemon running for Roaming
-- Assistant.
-- enabled:     boolean, Band Steering
-- cfg:         device configuration (from conf.lua); cfg.net.lan_name selects the
--              usteer network to bind to, defaulting to "lan" when absent.
-- roam_assist: boolean, Roaming Assistant (wireless.<n>.btm_disassoc). The
--              steering decision itself is openuf/roamassist.lua's, per WLAN;
--              it needs usteer only for its cross-AP table of which AP hears
--              which client how loudly. So Roaming Assistant alone runs the
--              daemon with band steering off (interval 0), and
--              usteer's own device-wide roam trigger (roam_trigger_snr,
--              signal_diff_threshold) is never set: it cannot be scoped to a
--              WLAN or a band, and its only scoping knob, ssid_list, switches
--              every usteer function off for the other SSIDs.
function M.set_enabled(enabled, cfg, roam_assist)
	local uci = get_uci()
	local cursor = uci.cursor()
	local network = (cfg and cfg.net and cfg.net.lan_name) or "lan"
	local run = (enabled or roam_assist) and "1" or "0"
	-- The defaults of usteer 2022-08-18 (OpenWrt 24.10), which steered a real
	-- client on hardware (PROTOCOL-VALIDATION.md, #25). usteer 2026-12-16 (25.12)
	-- asks every 30 s and adds a disassociation timer (aggressiveness 3): a client
	-- that stays on 2.4 GHz is disconnected, 40 times in 39 h on yesrab/openUF's
	-- AP (c482d16). 1 is a plain request. The older init script skips the option.
	local want = {band_steering_interval = enabled and "120000" or "0",
		aggressiveness = enabled and "1" or nil}

	-- No-op discipline (same hazard class as switchvlan's reload guard):
	-- this runs on EVERY WiFi setparam, and unconditionally committing +
	-- restarting bounced the steering daemon -- dropping its learned station
	-- table -- on every steady-state inform. Skip when UCI already matches.
	--
	-- openuf_active records whether openUF last ran or stopped the daemon.
	-- The options alone can't: they are the same for a daemon kept for Roaming
	-- Assistant and for a stopped one. usteer's init script
	-- reads a fixed list of option names, so this stamp never reaches the
	-- daemon.
	local same = cursor:get("usteer", "local", "network") == network
		and cursor:get("usteer", "local", "openuf_active") == run
	for _, opt in ipairs(M.OWNED_OPTIONS) do
		if cursor:get("usteer", "local", opt) ~= want[opt] then same = false end
	end
	if same then return true end

	cursor:set("usteer", "local", "usteer")
	cursor:set("usteer", "local", "network", network)
	for _, opt in ipairs(M.OWNED_OPTIONS) do
		if want[opt] ~= nil then
			cursor:set("usteer", "local", opt, want[opt])
		elseif cursor:get("usteer", "local", opt) ~= nil then
			cursor:delete("usteer", "local", opt)
		end
	end
	cursor:set("usteer", "local", "openuf_active", run)
	cursor:commit("usteer")

	if run == "1" then
		M._run_cmd("/etc/init.d/usteer enable 2>/dev/null")
		M._run_cmd("/etc/init.d/usteer restart 2>/dev/null")
	else
		M._run_cmd("/etc/init.d/usteer stop 2>/dev/null")
		M._run_cmd("/etc/init.d/usteer disable 2>/dev/null")
	end

	return true
end

-- At daemon start: a usteer that an older openUF set up gets this version's
-- values now, not at the controller's next WiFi push.
function M.refresh(cfg)
	local cursor = get_uci().cursor()
	if cursor:get("usteer", "local", "openuf_active") ~= "1" then return false end
	return M.set_enabled(cursor:get("usteer", "local", "band_steering_interval") ~= "0", cfg, true)
end

-- ─── Keep usteer's AP-to-AP sync off the air ────────────────────────────────
--
-- usteerd tells the other APs what it sees by broadcasting its whole station
-- table every remote_update_interval (1 s) to 255.255.255.255:16720 -- or
-- ff02::4150 with `ipv6` set -- plus a short update for every MAC it has not
-- seen before (usteer remote.c/sta.c). The table holds every device heard in
-- a probe request in the last local_sta_timeout (120 s), so passing phones
-- dominate it: live on 2026-10-07, 119 entries for 16 associated clients,
-- 7024 bytes per message, five IP fragments. The bridge floods each fragment
-- out of every VAP too, where Multicast Enhancement (multicast_to_unicast)
-- turns it into one unicast copy per station: ~16 KB and 10-15 frames a
-- second to every client of both APs, waking dozing phones and costing a weak
-- client ~1.5 % of the radio's airtime, for traffic only the other AP reads.
-- The peer AP is reached over the wired uplink, so dropping the sync where it
-- leaves through a VAP loses nothing.
--
-- Bridge postrouting sees both what this AP's usteerd sends and what the
-- peer's sends in over the uplink. The bridge does not reassemble, so only a
-- datagram's first fragment carries the UDP port; the later fragments are
-- matched as non-first fragments of a UDP broadcast. Nothing else sends a
-- fragmented UDP broadcast to clients (DHCP fits one frame, and a client that
-- missed the first fragment could not reassemble the rest anyway).
--
-- Own table, rebuilt from scratch like l2guard's; oifname, not oif, so a VAP
-- that a `wifi reload` is recreating does not fail the add. iifname/oifname in
-- the bridge family need kmod-nft-bridge.

M.NFT_TABLE = "bridge openuf_usteer"

M._exec = os.execute

local valid_ifname = util.valid_ifname

-- Whether openUF runs usteerd, i.e. whether the filter has anything to do.
function M.filter_wanted()
	local ok, v = pcall(function()
		return get_uci().cursor():get("usteer", "local", "openuf_active")
	end)
	return ok and v == "1"
end

-- usteerd can hang after a few radio restarts: full CPU, no ubus answer, nothing
-- steered, and procd sees a live process (vulturm/openUF 547561e). Called once a
-- minute and after a push; the second miss in a row restarts it. No process at all is procd's job.
-- It also reads an SSID's name once, when hostapd registers it. A BSS that waits
-- then -- every 5 GHz one of a mesh child, for its parent -- stays nameless, so
-- nobody is steered on it and the other APs never hear of it (lab, 2026-12-29;
-- found by ipankajkumar93/flux, roam-names.uc). Two looks in a row, since usteer
-- fills its list a moment after a start; three restarts without a cure at most.
-- Its init script sends the settings over ubus after a restart. An old daemon
-- that is slow to stop takes them instead, and the new one runs on defaults with
-- no interface: it hears no other AP (6401, 2026-12-31). A reload sends them again.
M._popen = util.popen
M._nameless, M._name_tries = 0, 0
local function ubus_json(call)
	local ok, t = pcall(function() return require("cjson").decode(M._popen("ubus -t 3 call " .. call .. " 2>/dev/null")) end)
	return ok and type(t) == "table" and t or {}
end
local function names_missing()
	for path, node in pairs(ubus_json("usteer local_info")) do
		if type(node) == "table" and node.ssid == "" and path:match("^hostapd%.[%w%-%._]+$") then
			local ap = ubus_json(path .. " get_status")
			if ap.status == "ENABLED" and (ap.ssid or "") ~= "" then return true end
		end
	end
	return false
end

M._unanswered = 0
function M.watchdog()
	if not M.filter_wanted() or util.exec_ok(M._run_cmd("! pidof usteerd >/dev/null"
		.. " || ubus -t 3 call usteer get_config >/dev/null 2>&1")) then
		M._unanswered = 0
		if not M.filter_wanted() then return false end
		local ifs = ubus_json("usteer get_config").interfaces
		if type(ifs) == "table" and #ifs == 0 then
			io.stderr:write("openuf: usteer runs without its settings -- giving them again\n")
			M._run_cmd("/etc/init.d/usteer reload 2>/dev/null")
		end
		if not names_missing() then M._nameless, M._name_tries = 0, 0; return false end
		M._nameless = M._nameless + 1
		if M._nameless < 2 or M._name_tries >= 3 then return false end
		M._nameless, M._name_tries = 0, M._name_tries + 1
		io.stderr:write("openuf: usteer has no name for an SSID that started late -- restarting it\n")
		M._run_cmd("/etc/init.d/usteer restart 2>/dev/null")
		return true
	end
	M._unanswered = M._unanswered + 1
	if M._unanswered < 2 then return false end
	M._unanswered = 0
	io.stderr:write("openuf: usteer does not answer ubus -- restarting it\n")
	M._run_cmd("/etc/init.d/usteer restart 2>/dev/null")
	return true
end

-- Rebuild the table to drop usteer's sync on exactly these VAP netdevs; an
-- empty or nil list removes it. Returns the number of rules installed.
function M.reconcile_filter(ifnames)
	local T = M.NFT_TABLE
	local names = {}
	for _, n in ipairs(ifnames or {}) do
		if valid_ifname(n) then names[#names + 1] = '"' .. n .. '"' end
	end
	if #names == 0 then
		util.nft_apply(T, nil, M._exec)
		return 0
	end
	local set = "{ " .. table.concat(names, ", ") .. " }"
	local post = "add rule " .. T .. " post oifname " .. set
	local stmts = {
		"add chain " .. T .. " post { type filter hook postrouting priority 0; policy accept; }",
		post .. " ip daddr 255.255.255.255 udp dport 16720 drop",
		post .. " ip daddr 255.255.255.255 ip protocol udp ip frag-off & 0x1fff != 0 drop",
		-- usteer's own group: every fragment carries it, nothing else uses it.
		post .. " ip6 daddr ff02::4150 drop",
	}
	local _, failed = util.nft_apply(T, stmts, M._exec)
	local n = 0
	for i = 2, #stmts do
		if failed[i] then
			io.stderr:write("openuf: usteer: nft rejected a sync filter rule (needs "
				.. "kmod-nft-bridge); usteer's broadcasts still reach every client.\n")
		else
			n = n + 1
		end
	end
	return n
end

return M
