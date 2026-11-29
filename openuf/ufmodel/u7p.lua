--[[
	UAP-Pro device identity.

	The first-generation dual-band UniFi AP: 802.11n on both bands, no
	802.11ac, two GbE sockets (the controller's model list, dl/uidb/uidb.json:
	model U7P, sysid e507, radios ng and na, numberOfPorts 2). Ubiquiti's
	model code is U7P.

	Why it exists: a board with 802.11n on both bands (TL-WDR3500 class) shown
	as the WiFi 6 U6IW gets WiFi 6 and WiFi 5 modes from the controller that
	openUF has to clamp on every push. The UAP-Pro is the one real dual-band
	WiFi 4 UniFi AP, so the controller's menus stay inside what the board can
	do. Its socket count (2) is not the board's: the port list is always the
	board's own (docs/UAP-PARITY.md, row 15).

	Sourced:
	  • model / platform "U7P": the controller's model list and its firmware
	    catalog --
	      fw-update.ubnt.com/api/firmware-latest?filter=eq~~product~~unifi-firmware
	        &filter=eq~~platform~~U7P&filter=eq~~channel~~release
	  • fw.ver: that catalog's release entry, v4.3.28+11361, published
	    2021-02-10 (read 2026-11-29; the line is end of life, so it should not
	    move). The controller compares the inform's `version` to it with a
	    strict string equality, so it MUST be the bare M.m.p.build form (see
	    uhdiw.lua's header).
	  • fw.buildtime: the catalog's publish timestamp; fw.pre, fw.factoryver:
	    cosmetic, they reach only the L2 discovery TLVs (announce.lua). fw.pre
	    follows the model code, factoryver is the 4.0 line from the model
	    list's minimum firmware; neither is read off a unit.
	  • required_version and the empty bootver: copied from u6iw, unverified.
]]--

local uap = {}

uap = {
	platform		= "U7P",
	model			= "U7P",
	fw				= {
		pre			= "U7P.",
		ver			= "4.3.28.11361",	-- format M.m.p.build -- bare, see header
		buildtime	= "210210.0903",	-- format YYMMDD.HHMM (catalog publish time)
		factoryver	= "4.0.6"
	},
	bootver			= "",
	required_version = "6.0.0",			-- minimum controller version (as u6iw)
}

return uap
