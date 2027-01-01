--[[
	U6 Mesh (U6-Mesh) device identity: the outdoor WiFi 6 AP with ONE RJ45
	socket. Meant as a choice for one-socket outdoor boards such as the Cudy
	AP3000 Outdoor v1; no map selects it by itself.

	Sources: model code, one GbE port and sysid a651 from the controller's own
	model list (10.6.109); fw from Ubiquiti's firmware catalog, platform U6M,
	release channel: v8.9.6+21891 of 2026-12-31, tag
	"BZ.ipq50xx_8.9.6+21891.261217.1808"; factoryver is the oldest release
	listed there (v5.71.0). Why fw.ver must be bare: u6mp.lua.

	The model list gives a real unit 4x4 on 5 GHz. openUF reports the streams
	the board's own driver has, per radio, and the controller shows those. It also
	marks this model as one without Airtime Fairness, so that setting is not
	offered under it.
]]--

local uap = {}

uap = {
	platform		= "U6M",
	model			= "U6M",
	fw				= {
		pre			= "U6M.",
		ver			= "8.9.6.21891",	-- format M.m.p.build
		buildtime	= "261217.1808",	-- format YYMMDD.HHMM
		factoryver	= "5.71.0"
	},
	bootver			= "",
	required_version = "6.0.0",			-- minimum controller version (as u6iw)
}

return uap
