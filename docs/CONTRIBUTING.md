# Contributing

How to report, test and change things.

[Back to the README](../README.md)

Issues and pull requests are welcome at [github.com/Fantastic792/openUF](https://github.com/Fantastic792/openUF).

**Reporting a problem.** Make a support log and send it with a few words on what happened:
LuCI > openUF > Log > **Download support log**, or over SSH `openuf support` (it prints the
file's path in `/tmp`). It is one text file with everything needed to look into the problem
(versions, openUF's state and log, the system log, network, WiFi, DNS and firewall setup,
services, packages). Every IP and MAC address, SSID, hostname, key and password in it is
replaced on the router by a token like `IP-3` or `MAC-7` (the same address is the same token
throughout) before the file is written. Read it before you send it if you like; it is plain text.

**Send a field report.** The most useful contribution: test a feature on your hardware and
send the result in the [field-report format](../field-reports/README.md), as a pull request
with one TOML file or through the **Field report** issue form. A failure is as useful as a
pass. `python3 tools/field_report.py check <file>` validates it before you send it.

**Your router has no profile?** (Experimental: not yet run end to end.) On the router, LuCI > openUF > Settings: choose *Custom
profile* (filled in from what the board reports), check the sockets, radios and LED, save,
then *Share this profile* > **Send to openUF on GitHub**. That opens the **Board profile**
issue form already filled in; press Submit. A bot checks the file (exported by openUF, no
addresses, passes openUF's profile checks and the full test suite, and no shipped profile has
the board) and opens the pull request, or says on the issue what is wrong. A board that
already has a profile gets no share button and nothing is sent. Without LuCI,
`openuf probe export` prints the file and its `share_url`.

**Report a problem** with the board and OpenWrt version, the controller version, and the
output of `openuf status` and `logread -e openuf` on the device. Say what the controller
showed. Leave out passwords, WiFi keys and public addresses.

**Add a hardware profile.** On a DSA board the installer can generate one (`setup.sh`, or
*Export* on the LuCI settings page); otherwise write `openuf/modelmap/<vendor>-<model>.lua`
from the board's OpenWrt DTS and `board.d` entry, following
[the device-map guide](../.claude/skills/add-device-map/SKILL.md), and say in its
header what was and was not confirmed on the hardware.

**Change the code.** The daemon is Lua 5.1 as OpenWrt ships it, the installers are POSIX
shell for busybox; the constraints are listed in [CLAUDE.md](../CLAUDE.md). Before a pull
request:

```sh
eval $(luarocks path --local) && lua tests/run_tests.lua   # the suite, pure Lua, no hardware
bash -n setup.sh && dash -n setup.sh                         # both shells, for every script touched
sh tools/dist.sh --verify                                    # the stripped tree is bytecode-identical and still passes
```

A new test file is registered in `tests/run_tests.lua`. Comments explain *why*, naming the
failure that motivated the code. Where a fact cannot be determined, report nothing rather
than a plausible guess. Protocol changes start from PROTOCOL-VALIDATION.md. No device
addresses, passwords or controller keys go into the tree. CI runs the suite, the release
verification and the field-report check on every push.

**Test without hardware.** `sh tools/simulate.sh --adopt` runs an adoption round-trip against
the Python controller stub; `tools/validation/` has a Docker UniFi controller for the real
thing.
