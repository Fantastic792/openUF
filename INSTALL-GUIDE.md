# openUF install and update guide

For people who have never used OpenWrt or SSH. It walks one router from a factory reset to
an access point adopted in UniFi Network, then shows how to update it later.

Every step here was done on two JioRouter AX6000 (JIDU6J01) routers running OpenWrt
25.12, one by each method, then downgraded one release and updated back. Other boards
running OpenWrt 25.12 work the same way. Only the button positions and the board name
differ.

There are two ways to install. Pick one:

- **[Method A: the web page (LuCI)](#method-a-install-from-the-web-page-no-ssh)**. Point and
  click, no typing of commands. Best if you have never used a terminal.
- **[Method B: one command over SSH](#method-b-install-with-one-command-over-ssh)**. Faster.
  It asks a few questions and does everything else.

Both end the same way: [adopt the device](#adopt-the-device-in-unifi-network),
[set a password](#set-a-password), and later [update](#updating-openuf).

---

## What you need

- A router that already runs **OpenWrt 25.12**. openUF is installed on top of OpenWrt. It
  does not replace the firmware.
- A **UniFi Network** controller (the UniFi Network Application, a Cloud Key, a UniFi OS
  console, or UniFi OS Server) on the same home network.
- The controller's **IP address**, for example `10.0.0.5`. Give the controller a fixed
  address in your main router, or the access point loses it after a restart.
- A computer with a network cable, and a second cable for the router's internet port.
- The router must reach the internet during the install. It downloads about 2 MB.

In this guide, `10.0.0.5` stands for your controller's address. Type your own address
wherever you see it.

## Step 1: reset the router and plug it in

Do this even if the router ran openUF before. A reset gives a known starting point.

1. **If this router was adopted before, forget it in UniFi Network first.** Open the
   controller, go to **Devices**, click the device, and choose **Remove/Forget** in its
   settings. A stale entry stays "Offline" and gets in the way of the new adoption.
2. With the router powered on, press and hold the **reset button** for about 10 seconds,
   until the lights flash. Let it go. Wait 2–3 minutes while it restarts.
3. Plug it in like a normal router:
   - the router's **WAN / Internet** socket → a free port on your **main router** (home network)
   - your **computer** → one of the router's **LAN** sockets
4. If your computer was on Wi-Fi from this router, that Wi-Fi is gone now. Rejoin your
   normal home Wi-Fi if you need it. The cable is what matters for the next steps.
5. Open **http://192.168.1.1** in a browser. You should see the OpenWrt login page. After a
   reset there is **no password**: leave the password box empty and click **Log in**.

If 192.168.1.1 does not open, the reset did not take. Hold the button again for a full 10
seconds. A router that still asks for a password is not reset.

---

## Method A: install from the web page (no SSH)

All of this happens in the browser at http://192.168.1.1.

1. If a window says **"Check online for firmware upgrades"**, close it.
2. **Add the openUF signing key.** Go to **System → Administration → Repo Public Keys**.
   Paste this address into the box and add it:

   ```
   https://raw.githubusercontent.com/Fantastic792/openUF/main/keys/openuf-feed.pem
   ```

   It is saved as `openuf-feed.pem`.
3. **Add the openUF package source.** Go to **System → Software → Configure apk**. In the
   `customfeeds.list` box, add this line on its own, then click **Save**:

   ```
   https://fantastic792.github.io/openUF/apk/packages.adb
   ```

4. Still in **System → Software**, click **Update lists...**. Wait for it to finish and
   click **Dismiss**. It must not say `UNTRUSTED signature`. If it does, step 2 is missing.
5. In the **Filter** box type `openuf`. On the **Available** tab:
   - click **Install...** next to `luci-app-openuf`, then **Install**. It brings `openuf` and
     everything else it needs (about 24 packages).
   - optional: also install `luci-theme-halo`, the look used in the screenshots.

   The install may finish with messages under **Errors** like *"hostapd has no 802.11v
   support"* or *"uhttpd cannot load its ucode module"*. These are expected. The next two
   steps fix them.
6. **Update the web server.** Open the **Updates** tab, type `uhttpd` in the filter, and
   click **Upgrade...** on `uhttpd`, then on `uhttpd-mod-ubus`. Leave the other packages alone.
7. Reload the page. The dashboard now shows openUF (as *stopped*, which is fine for now).
8. Go to **Services → openUF → Overview**. If it offers **"Replace hostapd with the full
   build"**, click it and confirm with **Go ahead**. When it says **"openUF has everything
   it needs"**, carry on.
9. Go to **Services → openUF → Setup**:
   - Check that the detected board is right.
   - **Controller address:** the box is pre-filled with `http://unifi:8080/inform`. **Clear
     the box first** (click in it, press Ctrl+A, then type), then type your controller's
     IP, for example `10.0.0.5`. A bare IP is turned into `http://10.0.0.5:8080/inform`.
   - Click **Save & Apply**.
10. Still on **Setup**, click **Convert to an access point and reboot**. Keep the defaults:
    - *Management address:* "Take an address from the network's DHCP server (recommended)"
    - *"Leave the WAN socket out of the LAN"*: unticked, so both sockets work as LAN ports

    Click **Convert and reboot**. It saves a backup of the old router settings in
    `/etc/openuf/convert-backup.tgz` and restarts.

The router no longer lives at 192.168.1.1. Go to
[Find the router's new address](#find-the-routers-new-address).

---

## Method B: install with one command over SSH

SSH is a way to type commands on the router. Windows 10/11, macOS and Linux already have
it.

1. Open a terminal:
   - **Windows:** press Start, type `PowerShell`, open it.
   - **macOS:** open **Terminal** (Applications → Utilities).
2. Connect to the router:

   ```
   ssh root@192.168.1.1
   ```

   - The first time it asks *"Are you sure you want to continue connecting?"*. Type `yes` and
     press Enter.
   - If it asks for a password, just press Enter (there is none after a reset).
   - You are in when you see a line ending in `root@OpenWrt:~#`.
3. Paste this one line and press Enter:

   ```
   wget -qO- https://raw.githubusercontent.com/Fantastic792/openUF/main/setup.sh | sh
   ```

4. It asks eight questions. Press **Enter** to take the default (shown in brackets) for all
   of them except **question 3**:

   | Question | What to answer |
   |---|---|
   | 1/8 Access-point conversion | Enter (yes), Enter (WAN socket joins the LAN), Enter (`dhcp`) |
   | 2/8 Hardware profile | Enter: it detects the board |
   | **3/8 Controller** | **Type your controller's IP, e.g. `10.0.0.5`, then Enter** |
   | 4/8 Adoption account | Enter |
   | 5/8 SSIDs | Enter. Leave the country override blank unless you know you need one |
   | 6/8 Web interface | Enter (no headless), Enter (Halo theme) |
   | 7/8 Fast roaming | Enter |
   | 8/8 Summary | Check the **Controller** line, then Enter for reboot and Enter for *Proceed?* |

   About the controller answer: a plain IP becomes `http://10.0.0.5:8080/inform`.
   `host:port` becomes `http://host:port/inform`, and a full `http://...` address is kept
   as it is. Leaving it blank makes the router look for a controller on the same network
   by itself. That works only when the controller is on the same network segment, so
   typing the IP is safer.

5. It now installs everything by itself: the full hostapd, openUF, the web pages, the
   matching web server, the roaming plugin, and the openUF package source for later
   updates. Then it converts the router to an access point
   and reboots. Your SSH window closes when it reboots. That is normal.

   If it sits on **"Downloading openUF"** for several minutes, leave it. On some networks
   the router cannot reach `github.com` and each try has to time out first. The next
   release gives up on `github.com` after the first miss.

The same in one go, without questions (useful for a second router):

```
wget -qO- https://raw.githubusercontent.com/Fantastic792/openUF/main/setup.sh | sh -s -- --yes --controller 10.0.0.5
```

---

## Find the router's new address

After the conversion the router gets its address from your main router, like any other
device. It takes 1–2 minutes to come back. Find it in either place:

- **UniFi Network → Devices**: it appears as a **U6 IW**, waiting to be adopted, with its
  IP address in the list.
- or your main router's list of connected devices: look for **OpenWrt**.

Opening that address in a browser shows openUF's status page.

## Adopt the device in UniFi Network

1. Open UniFi Network. If it shows **"Upgrade to UniFi OS Server"**, click **Remind Me
   Later**.
2. Go to **Devices**. The router is listed as **U6 IW**, state *Pending* / *Click to Adopt*.
3. Click it and choose **Adopt**. It goes *Adopting* → *Provisioning* → **Online** in about
   two minutes.

From now on the controller manages Wi-Fi networks and radios. Change them in UniFi
Network, not on the router.

## Set a password

After a reset the router has **no password**, and the openUF pages warn about it in
yellow. Set one now:

- **Web:** open the router's address, **Local Settings** → **Open LuCI** → log in (empty
  password) → **System → Administration → Router Password**.
- **SSH:** `ssh root@<router address>`, then type `passwd` and enter the new password
  twice. Nothing appears on screen while you type. That is normal.

---

## The router's web page after adoption

Opening the router's address now shows **"This device is managed by UniFi Network"**, with
the controller, IP, MAC and version.

- **Local Settings** (sign in with the router's password) shows the controller address,
  the hardware profile and a few switches. **Forget controller** drops the adoption.
- **Open LuCI** opens the full OpenWrt interface. Use **Exit LuCI mode** at the top to come
  back.

## Changing the controller address

Do this when the controller moves to a new IP.

**During install:**
- Method A: the **Controller address** box on **Services → openUF → Setup**.
- Method B: question **3/8 Controller**, or `--controller <ip>` in the unattended command.

**After install, not adopted yet:** router address → **Local Settings** → sign in →
**Inform URL**. Enter `http://<new-ip>:8080/inform` and click **Apply** in the bar that
appears.

**After adoption** (this is the tested way):
- **SSH:** `ssh root@<router address>`, then:

  ```
  openuf set-inform http://<new-ip>:8080/inform
  ```

  It answers `inform_url set to ...`. The device shows up again in the controller within
  about a minute. (`syswrapper.sh set-inform ...` is the same command under its UniFi
  name.)

If the device is adopted and the controller moved, also check **Settings → System →
Advanced → Inform Host** in UniFi Network. If an override is set there, it must hold the
new address, because the controller sends that address to every device it manages.

---

## Updating openUF

Updates keep the adoption and all settings. Nothing needs re-adopting, and Wi-Fi clients
stay connected.

### Update from the web page

The device page tells you when there is one: "update available" under **Uptime** (checked
once a day; **Local Settings → Updates → Check now** checks at once). Under **Release
channel** you choose stable releases only (the default) or betas too.

Quickest: **Install update…** on the Overview (sign in when asked) shows what changed in that release,
then asks before installing. Settings and adoption are kept; the page reconnects when the
new version answers. Or through LuCI:

**Betas on 1.0.9 beta 6 or older.** From beta 7 on, betas are only in the beta feed, and
these older versions have no Release channel switch. Switch once in LuCI: **System →
Software → Configure apk**, in the box that holds the openUF line change `/openUF/apk/` to
`/openUF/apk-beta/`, **Save**, then follow the steps below. Over SSH:
`sed -i 's|/openUF/apk/packages.adb|/openUF/apk-beta/packages.adb|' /etc/apk/repositories.d/*.list && apk update && apk upgrade`.
After that the device page switches channels for you.

1. Open the router's address → **Local Settings** → **Open LuCI** → log in.
2. **System → Software** → **Update lists...** → **Dismiss**.
3. Open the **Updates** tab and type `openuf` in the filter.
4. Click **Upgrade...** next to `openuf`, then **Install**. When it finishes, the window
   may show (under **Errors** when the router had 1.0.9 beta2 or older):

   ```
   * openuf: restarted openuf on the new version
   ```

   That is not an error. It means the update worked. Click **Dismiss**.
5. Do the same for `luci-app-openuf`, and `luci-theme-halo` if it is listed.

### Update over SSH

Method A, and Method B from openUF 1.0.9 on, set up the openUF package source during
the install. Then every update is:

```
apk update
apk upgrade
```

Not sure? Run `grep -r fantastic792 /etc/apk/repositories.d/`. If it prints the address
of the package source, the two lines above are all you need.

If it prints nothing (a **Method B** install of 1.0.8 or older), add the
package source once:

```
wget -O /etc/apk/keys/openuf-feed.pem https://raw.githubusercontent.com/Fantastic792/openUF/main/keys/openuf-feed.pem
echo https://fantastic792.github.io/openUF/apk/packages.adb > /etc/apk/repositories.d/openuf.list
apk update
apk add openuf luci-app-openuf
```

The last line looks like it does nothing (`OK: ...`), but it switches openUF over to the
package source. Packages installed from downloaded files are pinned to that exact file, and
`apk upgrade` skips them. From then on, every update is:

```
apk update
apk upgrade
```

`apk upgrade` also updates the OpenWrt packages that have fixes, often a few dozen. That
is normal and safe. To update openUF alone instead:
`apk upgrade openuf luci-app-openuf luci-theme-halo`.

Check the version afterwards with `openuf --version`, on the router's status page, or in
UniFi Network.

---

## When something goes wrong

| What you see | What to do |
|---|---|
| 192.168.1.1 does not open after the reset | Hold the reset button a full 10 s again. Make sure the computer is on a LAN socket, not WAN |
| *Update lists* says `UNTRUSTED signature` | The key from Method A step 2 is missing. Add it again |
| Install warns that uhttpd and its modules do not match | Method A step 6: upgrade `uhttpd` and `uhttpd-mod-ubus` on the Updates tab |
| setup.sh sits on "Downloading openUF" | Wait. It falls back to another download address |
| The device never shows up in UniFi Network | Check the controller address ([Changing the controller address](#changing-the-controller-address)). The controller must be reachable on port 8080 |
| The device was online, then shows *Offline* | Same: check that the controller's IP has not changed, then `openuf set-inform` |
| Downloaded `.apk` files are refused with `UNTRUSTED signature` | Install from the package source (Method A) instead. Only the source's index is signed, not each file |

To undo everything and get a normal router back, reset it with the button (Step 1).
