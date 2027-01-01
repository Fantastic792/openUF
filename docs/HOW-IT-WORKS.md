# How openUF works

What it does on the router, step by step.

[Back to the README](../README.md)

openUF runs beside OpenWrt's own services and drives them; it does not replace them.

1. **Announce.** It sends the discovery packets a UniFi AP sends, presenting a U6 In-Wall
   identity, so the controller and the UniFi app see a device waiting to be adopted.
2. **Inform.** Like a real AP it reports to the controller every few seconds over the inform
   protocol (HTTP, AES-encrypted with the device's key after adoption) and carries out the
   commands in each reply.
3. **Translate.** The controller's configuration (WLANs, radios, VLANs, guest rules, mesh)
   becomes OpenWrt UCI, hostapd and nftables settings, applied with the least disruption it
   can manage. A per-board hardware profile maps the controller's ports and radios onto the
   router's.
4. **Report.** Clients, radios, neighbours and the uplink are read from hostapd, `iw` and the
   kernel and sent back in the controller's own format.
