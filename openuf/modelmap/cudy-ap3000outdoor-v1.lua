--[[
	Cudy AP3000 Outdoor v1 hardware profile.

	Sent by Danixu, who runs it on three units (Fantastic792/openUF issue 2):
	OpenWrt 25.12.7, three VLANs, adopted by a UniFi gateway, both radios right.
	Never run by this repository's maintainers.

	Checked against the OpenWrt 25.12 sources:
	  - target/linux/mediatek/dts/mt7981b-cudy-ap3000outdoor-v1.dts: one ethernet
	    MAC (gmac1, the SoC's own GbE PHY), no switch, two status LEDs
	  - .../filogic/base-files/etc/board.d/02_network: the socket is the LAN,
	    there is no WAN

	Changed from the profile Danixu sent, so NOT yet run on the board:
	  - the one socket is listed as Port 1 (the list was empty)
	  - the LED (see dev.conf.led)
	  - no radio policy: width limits and "Auto avoids DFS channels" were
	    settings of that site, and Danixu was not sure the second suits others
]]--

local dev = {}
dev.conf = {}

dev.openwrt_boards = {"cudy,ap3000outdoor-v1"}

-- lan_cpueth is the board's only ethernet netdev: the identity MAC and the
-- parent of the tagged sub-devices (eth0.<vid>). Not br-lan as on the DSA maps:
-- eth0 is what the three units were adopted and tested with.
dev.conf.net = {
	lan_name	= "lan",
	lan_cpueth	= "eth0",
	lan_vlanid	= 1,
	ports = {
		{idx = 1, ifname = "eth0"},
	},
	uplink_detect = "fdb",
}

-- The DTS has green:status (led-boot, led-running) and red:power (led-failsafe,
-- led-upgrade). No LED is free, so this takes the running one, as openwrt-one
-- does: steady green is what "adopted" should look like. Danixu's profile said
-- red:power, not tried out either.
-- ⚠️ Confirm with `ls /sys/class/leds`.
dev.conf.led = "green:status"

dev.openuf = {}

dev.openuf.uap = {
	ufmodel		= "u6iw",
	hwassign	= {"radio0", "radio1"},	-- radio0 = 2.4 GHz, radio1 = 5 GHz
}

return dev
