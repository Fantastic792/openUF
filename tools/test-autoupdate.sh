#!/bin/sh
# Tests for openuf/hook/openuf-autoupdate.sh with a fake root and a fake apk.
# Run by tools/test-packaging.sh; the cases run side by side.
SRC=$(cd "$(dirname "$0")/.." && pwd)/openuf/hook/openuf-autoupdate.sh
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT

mk() { # case: a root with openUF 1.0.0 and a feed that holds 1.0.1
	r=$T/$1; mkdir -p "$r/bin" "$r/tmp" "$r/usr/lib/openuf" "$r/etc/init.d" "$r/etc/config" "$r/etc/openuf" \
		"$r/etc/apk/repositories.d" "$r/lib/apk/db" "$r/lib/apk/packages"
	echo "https://x/openUF/apk/packages.adb" > "$r/etc/apk/repositories.d/openuf.list"
	echo 1.0.0 > "$r/usr/lib/openuf/VERSION"; echo old > "$r/usr/lib/openuf/inform.lua"; echo mine > "$r/etc/config/openuf"
	printf '/usr/lib/openuf/VERSION\n/usr/lib/openuf/inform.lua\n/etc/config/openuf\n' > "$r/lib/apk/packages/openuf.list"
	echo db-old > "$r/lib/apk/db/installed"; printf 'luci\nopenuf\n' > "$r/etc/apk/world"
	cat > "$r/bin/apk" <<'A'
#!/bin/sh
R=$OPENUF_ROOT; [ "$1" = --wait ] && shift 2
echo "$*" >> "$R/calls"
case "$*" in
	update) # What apk prints when a list fails: its URL, then a summary; it exits with their number.
		[ -f "$R/offline" ] && exit 1
		[ -f "$R/stale" ] && echo "WARNING: updating $(cat "$R/stale"): unexpected end of file"
		echo "0 unavailable, 1 stale; 11252 distinct packages available"
		[ ! -f "$R/stale" ] ;;
	"list -u openuf") [ -f "$R/refreshing" ] && ! grep -q '^update$' "$R/calls" && exit 0
		[ -f "$R/current" ] || echo "openuf-1.0.1-r1 noarch {feed/openuf} (GPL) [upgradable from: openuf-1.0.0-r1]" ;;
	"add --simulate "*) echo "(1/1) Upgrading openuf (1.0.0-r1 -> 1.0.1-r1)"; cat "$R/plan" 2>/dev/null; echo "OK: 40 MiB in 200 packages" ;;
	"add "*) [ -f "$R/noinstall" ] && exit 1
		[ -f "$R/cut" ] && { echo half > "$R/usr/lib/openuf/inform.lua"; : > "$R/lib/apk/db/installed"; kill -9 $PPID; exit 1; }
		echo 1.0.1 > "$R/usr/lib/openuf/VERSION"; echo new > "$R/usr/lib/openuf/inform.lua"; echo x > "$R/usr/lib/openuf/extra.lua"
		echo /usr/lib/openuf/extra.lua >> "$R/lib/apk/packages/openuf.list"
		echo db-new > "$R/lib/apk/db/installed"; [ -f "$R/meddle" ] && (sleep 1; echo db-other > "$R/lib/apk/db/installed") >/dev/null 2>&1 & printf 'luci\nopenuf=1.0.1-r1\n' > "$R/etc/apk/world" ;;
esac
A
	# The daemon: a status file whose last_ok moves on, unless this case breaks it.
	cat > "$r/etc/init.d/openuf" <<'A'
#!/bin/sh
R=$OPENUF_ROOT; [ "$1" = running ] && { [ ! -f "$R/stopped" ]; exit; }
echo restart >> "$R/restarts"
[ -f "$R/unadopted" ] && ! { [ -f "$R/broken" ] && grep -q new "$R/usr/lib/openuf/inform.lua"; } && { printf 'last_ok=0\nlast_fail=9\n' > "$R/tmp/openuf-status"; exit 0; }
[ -f "$R/deaf" ] && grep -q new "$R/usr/lib/openuf/inform.lua" && { echo "last_ok=0" > "$R/tmp/openuf-status"; exit 0; }
[ -f "$R/broken" ] && grep -q new "$R/usr/lib/openuf/inform.lua" && exit 0
(for i in 100 102 104 106; do echo "last_ok=$i" > "$R/tmp/openuf-status"; sleep 1; done) >/dev/null 2>&1 &
A
	printf '#!/bin/sh\nexit 0\n' > "$r/bin/logger"
	printf '#!/bin/sh\necho 77\n' > "$r/bin/pgrep"
	printf '#!/bin/sh\necho "Filesystem 1K-blocks Used Available Use%% Mounted on"; echo "x 9000 1 $(cat "$OPENUF_ROOT/free" 2>/dev/null || echo 8000) 1%% /"\n' > "$r/bin/df"
	# As strict as OpenWrt's busybox tar: no long options.
	printf '#!/bin/sh\ncase "$*" in *--*) echo "tar: unrecognized option" >&2; exit 1 ;; esac\nexec %s "$@"\n' "$(command -v tar)" > "$r/bin/tar"
	chmod +x "$r/bin/tar" "$r/bin/apk" "$r/bin/logger" "$r/bin/pgrep" "$r/bin/df" "$r/etc/init.d/openuf"
}
go() { r=$T/$1; shift; PATH="$r/bin:$PATH" OPENUF_ROOT=$r OPENUF_START_SECS=2 OPENUF_ANSWER_SECS=4 OPENUF_STEADY_SECS=2 sh "$SRC" "$@"; }
is() { # case, what, got, expected
	if [ "$3" = "$4" ]; then echo "PASS  autoupdate $1: $2"; else echo "FAIL  autoupdate $1: $2 (got: $3, expected: $4)"; fi; }
ver() { cat "$T/$1/usr/lib/openuf/VERSION"; }
failed() { cat "$T/$1/etc/openuf/update-failed" 2>/dev/null; }

look() {
	mk look; go look look; is look "names the newer version" "$(cat "$T/look/tmp/openuf-offer")" 1.0.1
	go look look; is look "refreshes the lists once a day" "$(grep -c '^update$' "$T/look/calls")" 1
	touch "$T/look/current"; go look look; is look "nothing newer is an empty answer" "$(cat "$T/look/tmp/openuf-offer"; echo end)" end
	mk offl; echo 1.0.1 > "$T/offl/tmp/openuf-offer"; touch "$T/offl/offline"; go offl look
	is look "offline keeps the last answer" "$(cat "$T/offl/tmp/openuf-offer")" 1.0.1
	mk other; echo https://downloads.openwrt.org/x/packages.adb > "$T/other/stale"; go other look
	is other "another feed's failure does not hide our update" "$(cat "$T/other/tmp/openuf-offer")" 1.0.1
	go other refresh; is other "refresh: our list is fresh" $? 0
	mk ours; echo https://x/openUF/apk-beta/packages.adb > "$T/ours/stale"; go ours refresh; is ours "refresh: our own feed failed" $? 1
	go offl refresh; is offl "refresh: no answer at all" $? 1
	mk nofeed; rm "$T/nofeed/etc/apk/repositories.d/openuf.list"; go nofeed look
	is look "no feed offers nothing" "$(cat "$T/nofeed/tmp/openuf-offer"; ls "$T/nofeed/calls" 2>/dev/null; echo end)" end
}
good() {
	mk good; go good run 1.0.1; is good "exit" $? 0
	is good "version" "$(ver good)" 1.0.1
	is good "no failure mark" "$(failed good)" ""
	is good "not pinned" "$(tr '\n' ' ' < "$T/good/etc/apk/world")" "luci openuf "
	is good "only openUF asked for" "$(grep '^add openuf' "$T/good/calls")" "add openuf=1.0.1-r1"
	is good "never --upgrade" "$(grep -c -e --upgrade "$T/good/calls")" 0
	is good "the copy and the boot hook are gone" "$(ls "$T/good/usr/lib" "$T/good/etc/uci-defaults" | grep -c rollback)" 0
}
back() { # case, flag file, reason
	mk "$1"; touch "$T/$1/$2"; go "$1" run 1.0.1; is "$1" "exit" $? 1
	is "$1" "old version back" "$(ver "$1") $(cat "$T/$1/usr/lib/openuf/inform.lua")" "1.0.0 old"
	is "$1" "new files gone" "$(ls "$T/$1/usr/lib/openuf" | grep -c extra)" 0
	is "$1" "package database back" "$(cat "$T/$1/lib/apk/db/installed") $(tr '\n' ' ' < "$T/$1/etc/apk/world")" "db-old luci openuf "
	is "$1" "settings untouched" "$(cat "$T/$1/etc/config/openuf")" mine
	is "$1" "marked as tried, or free to try again" "$(failed "$1")" "${4}1.0.1 $3"
}
refuse() { # case, plan line
	mk "$1"; echo "$2" > "$T/$1/plan"; go "$1" run 1.0.1
	is "$1" "refused: $2" "$(ver "$1") $(grep -c '^add openuf' "$T/$1/calls") $(failed "$1" | cut -c1-37)" "1.0.0 0 1.0.1 would change more than openUF: "
}
other() {
	mk dep; echo "(2/2) Installing luasec (1.3.2-r1)" > "$T/dep/plan"; go dep run 1.0.1; is dep "a new plain dependency is fine" "$(ver dep)" 1.0.1
	mk stale; go stale run 1.0.2; is stale "another version than the feed's is refused" "$(ver stale) $(failed stale)" "1.0.0 again 1.0.2 is not what the feed offers now"
	mk race; touch "$T/race/refreshing"; go race run 1.0.1; is race "the lists being refreshed just now" "$? $(ver race) $(failed race)" "0 1.0.1 "
	mk med; touch "$T/med/broken" "$T/med/meddle"; go med run 1.0.1
	is med "another install in between keeps its database entry" "$(ver med) $(cat "$T/med/lib/apk/db/installed")" "1.0.0 db-other"
	mk busy; flock "$T/busy/tmp/openuf-update.lock" sleep 3 & sleep 1; go busy run 1.0.1; is busy "one at a time" "$(ver busy) $(failed busy)" "1.0.0 "
}
own() { # `openuf install-update`
	mk own; printf 'luci\nopenuf=1.0.0-r1\n' > "$T/own/etc/apk/world"; go own own
	is own "installs the exact version, lists refreshed first" "$(ver own) $(grep -v '^list' "$T/own/calls" | tr '\n' ',')" "1.0.1 update,add --simulate openuf=1.0.1-r1,add openuf=1.0.1-r1,"
	is own "not pinned, an old pin goes too" "$(tr '\n' ' ' < "$T/own/etc/apk/world")" "luci openuf "
	is own "the log ends with the result" "$(tail -1 "$T/own/tmp/openuf-update.log")" "exit 0"
	mk ownup; echo "(2/2) Upgrading libubox (1-r1 -> 2-r1)" > "$T/ownup/plan"; go ownup own
	is ownup "anything else upgraded: nothing is installed, the log says why" "$(ver ownup) $(grep -c '^add openuf' "$T/ownup/calls") $(grep -c 'would change more than openUF: Upgrading libubox' "$T/ownup/tmp/openuf-update.log") $(tail -1 "$T/ownup/tmp/openuf-update.log")" "1.0.0 0 1 exit 1"
	mk owncur; touch "$T/owncur/current"; go owncur own
	is owncur "nothing newer installs nothing" "$(grep -c '^add' "$T/owncur/calls") $(tail -1 "$T/owncur/tmp/openuf-update.log")" "0 exit 0"
	mk ownbusy; flock "$T/ownbusy/tmp/openuf-update.lock" sleep 3 & sleep 1; go ownbusy own
	is ownbusy "not while the controller's update runs" "$(ver ownbusy) $(grep -c '^add' "$T/ownbusy/calls" 2>/dev/null)" "1.0.0 "
}
boot() { (cd "$T/$1/etc/uci-defaults" && OPENUF_ROOT=$T/$1 PATH="$T/$1/bin:$PATH" && export OPENUF_ROOT PATH && for f in *; do ( . "./$f" ) && rm -f "$f"; done); }
state() { echo "$(ver "$1") $(cat "$T/$1/usr/lib/openuf/inform.lua") $(cat "$T/$1/lib/apk/db/installed")"; }
power() { # the power goes, or the script is killed, while apk writes
	mk cut; touch "$T/cut/cut"; go cut run 1.0.1 2>/dev/null
	is cut "half an update" "$(state cut)" "1.0.0 half "
	boot cut; is cut "the next boot puts the old version back" "$(state cut)" "1.0.0 old db-old"
	is cut "and leaves nothing behind" "$(ls "$T/cut/usr/lib" "$T/cut/etc/uci-defaults" | grep -c rollback)" 0
	is cut "the button may try once more" "$(failed cut)" "again 1.0.1 did not finish"
	go cut run 1.0.1 2>/dev/null; boot cut
	is cut "but not a third time" "$(state cut) $(failed cut)" "1.0.0 old db-old 1.0.1 did not finish twice"
	mk kill; touch "$T/kill/cut"; go kill run 1.0.1 2>/dev/null; rm "$T/kill/cut"; go kill run 1.0.1
	is kill "without a reboot the next try starts clean" "$? $(state kill) $(failed kill)" "0 1.0.1 new db-new "
	mk killown; touch "$T/killown/cut"; go killown own 2>/dev/null; rm "$T/killown/cut"; go killown own
	is killown "by hand as well" "$? $(state killown)" "0 1.0.1 new db-new"
}
room() {
	mk room; head -c 300000 /dev/zero > "$T/room/usr/lib/openuf/inform.lua"; echo 200 > "$T/room/free"; go room run 1.0.1
	is room "a full flash: nothing is installed" "$(ver room) $(grep -c '^add openuf' "$T/room/calls")" "1.0.0 0"
	is room "not held against that version" "$(failed room | cut -c1-29)" "again 1.0.1 not enough room: "
	is room "nothing left behind" "$(ls "$T/room/usr/lib" "$T/room/etc/uci-defaults" 2>/dev/null | grep -c rollback)" 0
	go room own; is room "by hand as well" "$? $(ver room)" "1 1.0.0"
}
ownback() { # by hand: back too when the new version does not run
	mk hbroken; touch "$T/hbroken/broken"; printf 'last_ok=9\nlast_fail=3\n' > "$T/hbroken/tmp/openuf-status"; go hbroken own
	is hbroken "a broken version goes back" "$? $(state hbroken) $(tail -1 "$T/hbroken/tmp/openuf-update.log")" "1 1.0.0 old db-old exit 1"
	mk hdeaf; touch "$T/hdeaf/deaf"; printf 'last_ok=9\nlast_fail=3\n' > "$T/hdeaf/tmp/openuf-status"; go hdeaf own
	is hdeaf "a deaf version goes back" "$? $(state hdeaf)" "1 1.0.0 old db-old"
	mk hnoctl; touch "$T/hnoctl/unadopted"; printf 'last_ok=0\nlast_fail=3\n' > "$T/hnoctl/tmp/openuf-status"; go hnoctl own
	is hnoctl "no controller before: none is asked for" "$? $(state hnoctl)" "0 1.0.1 new db-new"
	mk hnoctlbad; touch "$T/hnoctlbad/unadopted" "$T/hnoctlbad/broken"; printf 'last_ok=0\nlast_fail=3\n' > "$T/hnoctlbad/tmp/openuf-status"; go hnoctlbad own
	is hnoctlbad "no controller before, a broken version" "$? $(state hnoctlbad)" "1 1.0.0 old db-old"
	mk hstopped; touch "$T/hstopped/stopped"; go hstopped own
	is hstopped "a stopped openUF stays stopped" "$? $(ver hstopped) $(cat "$T/hstopped/restarts" 2>/dev/null)" "0 1.0.1 "
}
own > "$T/o7" & power > "$T/o8" & room > "$T/o9" & ownback > "$T/oa" & look > "$T/o1" & good > "$T/o2" &
back broken broken "the new daemon did not run" > "$T/o3" &
back deaf deaf "the controller did not answer the new daemon" > "$T/o4" &
back noinst noinstall "the package was not installed" "again " > "$T/o5" &
{ refuse purge "(2/2) Purging usteer (1.0-r1)"; refuse up "(2/2) Upgrading lua (5.1-r1 -> 5.1-r2)"
  refuse kmod "(2/2) Installing kmod-ifb (6.12-r1)"; refuse down "(2/2) Downgrading iw (6-r1 -> 5-r1)"; other; } > "$T/o6" &
wait
cat "$T"/o?
! cat "$T"/o? | grep -q '^FAIL'
