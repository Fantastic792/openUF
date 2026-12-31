#!/bin/sh
# Tests for the packaging and installer shell code: the openuf package's
# maintainer scripts, install.sh, setup.sh, update.sh and the tools.
# usage: sh tools/test-packaging.sh      (from the repo root; exit 0 = all pass)
#
# Each case runs the SHIPPED code, extracted from its file, not a copy: a
# Makefile define has its $$ turned back into $, and absolute paths under
# /etc/ and /opt/ are rewritten into a scratch root, so nothing on the host is
# touched. uci, init scripts and package managers are stubs.

cd "$(dirname "$0")/.." || exit 2
PASS=0; FAIL=0
T=$(mktemp -d) || exit 2
trap 'rm -rf "$T"' EXIT

ok()   { PASS=$((PASS + 1)); }
bad()  { FAIL=$((FAIL + 1)); echo "FAIL: $*"; }
check() { # description, command...
	_d=$1; shift
	if "$@"; then ok; else bad "$_d"; fi
}

# A Makefile define block as the shell script the package carries.
mkdefine() { # makefile, define name
	awk -v d="define $2" '$0 == d { f = 1; next } f && $0 == "endef" { exit } f' "$1" \
		| sed 's/\$\$/$/g'
}
# Paths into the scratch root R.
reroot() {
	sed "s#/etc/#$R/etc/#g; s#/opt/#$R/opt/#g; s#/usr/bin/#$R/usr/bin/#g;
		s#/usr/sbin/#$R/usr/sbin/#g; s#/usr/lib/openuf#$R/usr/lib/openuf#g"
}

# A fresh scratch root with stub uci (a flat key=value file) and init scripts.
newroot() {
	R=$T/root.$1
	rm -rf "$R"; mkdir -p "$R/etc/init.d" "$R/etc/crontabs" "$R/bin" "$R/opt" \
		"$R/usr/bin" "$R/usr/sbin"
	: > "$R/uci"
	cat > "$R/bin/uci" <<EOF
#!/bin/sh
[ "\$1" = -q ] && shift
case "\$1" in
	get) grep -F "\$2=" "$R/uci" | head -1 | cut -d= -f2- | grep . ;;
	delete) grep -vF "\$2" "$R/uci" > "$R/uci.n"; mv "$R/uci.n" "$R/uci" ;;
	commit) echo "commit \$2" >> "$R/uci.log" ;;
	*) exit 0 ;;
esac
EOF
	for s in cron network; do
		printf '#!/bin/sh\necho "%s $1" >> "%s/init.log"\n' "$s" "$R" > "$R/etc/init.d/$s"
	done
	chmod +x "$R/bin/uci" "$R/etc/init.d/"*
	cat > "$R/etc/passwd" <<'EOF'
root:x:0:0:root:/root:/bin/ash
EOF
	echo 'root:::0:99999:7:::' > "$R/etc/shadow"
	echo 'root:x:0:' > "$R/etc/group"
	printf '/bin/ash\n' > "$R/etc/shells"
}
add_ubnt() { # gecos, shell
	echo "ubnt:x:900:900:$1:/etc/openuf:$2" >> "$R/etc/passwd"
	echo 'ubnt:!:::::::' >> "$R/etc/shadow"
	echo 'openuf:x:900:' >> "$R/etc/group"
	echo "$2" >> "$R/etc/shells"
}
has()   { grep -q "$1" "$2"; }
hasnt() { ! grep -q "$1" "$2"; }

# ── B0: script defines the build knows ──────────────────────────────────────
# OpenWrt packs Package/<p>/postinst and /prerm as the postinst-pkg / prerm-pkg
# files itself; a define named "postinst-pkg" is silently dropped (1.0.4 on the
# 6401: no restart on upgrade).
check "openuf-deps enables wpad after the swap" has "init.d/wpad enable" openuf/hook/openuf-deps.sh

# openuf channel: flips only openUF's feed line, both ways, and says where it is.
CH=$(mktemp -d); mkdir -p "$CH/repositories.d"
echo "https://downloads.openwrt.org/x/packages.adb" > "$CH/repositories.d/distfeeds.list"
echo "https://fantastic792.github.io/openUF/apk/packages.adb" > "$CH/repositories.d/openuf.list"
ch() { OPENUF_APK_ETC="$CH" sh openuf/hook/openuf-channel.sh "$@"; }
check "channel: a fresh install is on stable" test "$(ch)" = stable
check "channel: beta switches the feed" test "$(ch beta)" = beta
check "channel: beta feed line" has "/openUF/apk-beta/packages.adb" "$CH/repositories.d/openuf.list"
check "channel: reads back beta" test "$(ch)" = beta
check "channel: other feeds untouched" has "downloads.openwrt.org/x/packages.adb" "$CH/repositories.d/distfeeds.list"
check "channel: back to stable" test "$(ch stable)" = stable
check "channel: alpha switches the feed" test "$(ch alpha)" = alpha
check "channel: alpha feed line" has "/openUF/apk-alpha/packages.adb" "$CH/repositories.d/openuf.list"
check "channel: reads back alpha" test "$(ch)" = alpha
check "channel: alpha to beta" test "$(ch beta)" = beta
check "channel: beta line after alpha" has "/openUF/apk-beta/packages.adb" "$CH/repositories.d/openuf.list"
check "channel: alpha to stable" sh -c 'OPENUF_APK_ETC="$1" sh openuf/hook/openuf-channel.sh alpha >/dev/null && test "$(OPENUF_APK_ETC="$1" sh openuf/hook/openuf-channel.sh stable)" = stable' _ "$CH"
check "channel: ACL allows alpha" has '"/usr/bin/openuf channel alpha"' package/luci-app-openuf/root/usr/share/rpcd/acl.d/luci-app-openuf.json
check "channel: page offers alpha" has "value: 'alpha'" package/luci-app-openuf/htdocs/openuf/portal.js
check "channel: backend reads alpha" has "l == 'alpha'" package/luci-app-openuf/root/usr/share/rpcd/ucode/luci.openuf
# install-update: only openUF's own installed packages, never the whole system.
FB=$(mktemp -d)
printf '#!/bin/sh
case "$1 $2" in "list -I") [ "$3" = openuf ] && echo "openuf-1.0.0-r1 x86_64 {openuf} (GPL-2.0) [installed]" ;; esac
exit 0
' > "$FB/apk"; chmod +x "$FB/apk"
check "install-update: names only installed openUF packages" test "$(PATH="$FB:$PATH" ch install)" = "Installing: openuf"
check "install-update: the exact, dry-run-first way" has 'openuf-autoupdate.sh" own' openuf/hook/openuf-channel.sh
check "check-update: only our own feed counts" has 'openuf-autoupdate.sh" refresh' openuf/hook/openuf-channel.sh
check "check-update: waits for a list refresh still running" has "apk --wait 60 update" openuf/hook/openuf-autoupdate.sh
# Moved in: the detached install above may be running the old one ("Text file busy").
printf '#!/bin/sh
exit 0
' > "$FB/apk.new"; chmod +x "$FB/apk.new"; mv "$FB/apk.new" "$FB/apk"
check "install-update: nothing installed is an error" sh -c '! PATH="$1:$PATH" OPENUF_APK_ETC="$2" sh openuf/hook/openuf-channel.sh install >/dev/null' _ "$FB" "$CH"
rm -rf "$FB"
check "channel: stable feed line" has "/openUF/apk/packages.adb" "$CH/repositories.d/openuf.list"
check "channel: a bad word is refused" sh -c '! OPENUF_APK_ETC="$1" sh openuf/hook/openuf-channel.sh nightly 2>/dev/null' _ "$CH"
rm -f "$CH/repositories.d/openuf.list"
check "channel: no openUF feed is an error" sh -c '! OPENUF_APK_ETC="$1" sh openuf/hook/openuf-channel.sh 2>/dev/null' _ "$CH"
rm -rf "$CH"

# The controller's Update button (option controller_updates).
AU=$(sh tools/test-autoupdate.sh); echo "$AU"
check "autoupdate: every case passes" sh -c 'echo "$1" | grep -q ^PASS && ! echo "$1" | grep -q ^FAIL' _ "$AU"

# Which gh-pages feeds a release tag fills (the Release workflow's feed job).
# The alpha test comes first: 1.0.9_beta8_alpha1 contains "_beta" too.
fd() { sh tools/feed-dirs.sh "$1"; }
check "feeds: final goes to all three"       test "$(fd v1.0.9)" = "apk apk-beta apk-alpha"
check "feeds: beta goes to beta and alpha"   test "$(fd v1.0.9_beta8)" = "apk-beta apk-alpha"
check "feeds: rc goes to beta and alpha"     test "$(fd v1.0.9_rc1)" = "apk-beta apk-alpha"
check "feeds: alpha goes to alpha only"      test "$(fd v1.0.9_beta8_alpha1)" = "apk-alpha"
check "feeds: next-version alpha only alpha" test "$(fd v1.0.10_alpha1)" = "apk-alpha"
check "feeds: workflow uses the script"      has "tools/feed-dirs.sh" .github/workflows/release.yml
check "setup.sh enables wpad after the swap" has "init.d/wpad enable" setup.sh
check "no define named postinst-pkg or prerm-pkg" 	sh -c '! grep -nE "^define Package/[^/]+/(postinst|prerm)-pkg" package/*/Makefile'

# ── B1: the openuf package's preinst and prerm ─────────────────────────────
MK=package/openuf/Makefile
run_prerm() { # env assignments...
	mkdefine "$MK" Package/openuf/prerm | reroot > "$R/prerm-pkg"
	# default_prerm sources it in a subshell and fails the removal on non-zero
	( PATH=$R/bin:$PATH; IPKG_INSTROOT=; PKG_UPGRADE=; for a in "$@"; do eval "$a"; done
	  . "$R/prerm-pkg" ) >/dev/null 2>&1
}
seed_shared() {
	add_ubnt "openuf bootstrap adoption" /usr/lib/openuf/hook/adopt-shell.sh
	printf '0 3 * * * mine\n# openuf-cron-begin -- x\n0 4 * * * syswrapper.sh\n# openuf-cron-end\n' \
		> "$R/etc/crontabs/root"
	printf 'network.openuf_ftveth=device\nnetwork.openuf_ftlink=interface\nnetwork.lan=interface\n' > "$R/uci"
}

newroot prerm; seed_shared
check "prerm-pkg returns 0" run_prerm
check "prerm removes the marked ubnt account" hasnt '^ubnt:' "$R/etc/passwd"
check "prerm removes ubnt from shadow" hasnt '^ubnt:' "$R/etc/shadow"
check "prerm removes the openuf group" hasnt '^openuf:' "$R/etc/group"
check "prerm removes the package's adoption shell" hasnt adopt-shell "$R/etc/shells"
check "prerm keeps /bin/ash in /etc/shells" has '^/bin/ash$' "$R/etc/shells"
check "prerm removes the cron block" hasnt syswrapper "$R/etc/crontabs/root"
check "prerm keeps the user's cron line" has mine "$R/etc/crontabs/root"
check "prerm restarts cron" has 'cron restart' "$R/init.log"
check "prerm removes the veth pair" hasnt openuf_ft "$R/uci"
check "prerm keeps other network sections" has network.lan "$R/uci"

newroot prerm-foreign
add_ubnt "a real admin" /bin/ash
check "prerm-pkg returns 0 (foreign ubnt)" run_prerm
check "prerm keeps a ubnt account openUF did not make" has '^ubnt:' "$R/etc/passwd"
check "prerm keeps its group" has '^openuf:' "$R/etc/group"

newroot prerm-upgrade; seed_shared
check "prerm-pkg returns 0 (upgrade)" run_prerm PKG_UPGRADE=1
check "an opkg upgrade keeps the account" has '^ubnt:' "$R/etc/passwd"
check "an opkg upgrade keeps the cron block" has syswrapper "$R/etc/crontabs/root"

newroot prerm-files; seed_shared
mkdir -p "$R/opt/openuf"; : > "$R/opt/openuf/inform.lua"
check "prerm-pkg returns 0 (file install present)" run_prerm
check "a file install keeps what it shares" has '^ubnt:' "$R/etc/passwd"

run_preinst() {
	mkdefine "$MK" Package/openuf/preinst | reroot > "$R/preinst"
	( IPKG_INSTROOT= sh "$R/preinst" ) >/dev/null 2>&1
}
newroot preinst
check "preinst passes on a clean device" run_preinst
mkdir -p "$R/opt/openuf"; : > "$R/opt/openuf/inform.lua"
check "preinst refuses beside a file install" eval '! run_preinst'
: > "$R/opt/openuf/.package-replaces"
check "preinst passes when setup.sh replaces the file install" run_preinst

# ── B20: install.sh uninstall removes only the ubnt account openUF made ────
run_install() { # args...
	reroot < install.sh > "$R/install.sh"
	( PATH=$R/bin:$PATH; sh "$R/install.sh" "$@" ) > "$R/out" 2>&1
}
fileinstall() {
	mkdir -p "$R/opt/openuf/hook"; : > "$R/opt/openuf/inform.lua"
}
newroot un-marked; fileinstall
add_ubnt "openuf bootstrap adoption" /opt/openuf/hook/adopt-shell.sh
check "uninstall runs" run_install uninstall
check "uninstall removes the marked ubnt account" hasnt '^ubnt:' "$R/etc/passwd"
check "uninstall removes its group" hasnt '^openuf:' "$R/etc/group"
check "uninstall removes its shell line" hasnt adopt-shell "$R/etc/shells"
check "uninstall removes /opt/openuf" test ! -e "$R/opt/openuf"

newroot un-foreign; fileinstall
add_ubnt "the admin" /bin/ash
echo 'openuf:x:901:' >> "$R/etc/group"
check "uninstall runs (foreign ubnt)" run_install uninstall
check "uninstall keeps a ubnt account openUF did not make" has '^ubnt:x:900' "$R/etc/passwd"
check "uninstall keeps its shadow line" has '^ubnt:' "$R/etc/shadow"
check "uninstall says why it kept it" has 'did not create it' "$R/out"
check "uninstall keeps a group openUF did not make" has '^openuf:x:901' "$R/etc/group"

# ── B7: setup.sh replaces a file install with install.sh uninstall ─────────
# With the package in, uninstall removes only /opt/openuf's own files.
newroot un-pkg; fileinstall
mkdir -p "$R/usr/lib/openuf/hook"; : > "$R/usr/lib/openuf/inform.lua"
printf '#!/bin/sh\necho "openuf $1" >> "%s/init.log"\n' "$R" > "$R/etc/init.d/openuf"
chmod +x "$R/etc/init.d/openuf"
ln -s ../lib/openuf/hook/syswrapper.sh "$R/usr/bin/syswrapper.sh"
: > "$R/usr/bin/openuf-update"
seed_shared
sed -i 's#:/usr/lib/openuf/hook/adopt-shell.sh$#:/opt/openuf/hook/adopt-shell.sh#' "$R/etc/passwd"
sed -i 's#^/usr/lib/openuf/hook/adopt-shell.sh$#/opt/openuf/hook/adopt-shell.sh#' "$R/etc/shells"
sed -i "s#/opt/#$R/opt/#" "$R/etc/passwd" "$R/etc/shells"
printf '/etc/openuf/\n%s/opt/openuf/conf.lua\n' "$R" > "$R/etc/sysupgrade.conf"
# setup.sh's own block, run with install.sh (rerooted) as $SRC/install.sh
mkdir -p "$R/src"; reroot < install.sh > "$R/src/install.sh"
awk '/install.sh.s uninstall, not a bare rm -rf/ { f = 1 } f { print } f && /^\tfi$/ { exit }' setup.sh \
	> "$R/block.sh"
check "setup.sh's block is found" grep -q 'install.sh uninstall' "$R/block.sh"
( ok() { echo "ok: $*"; }; warn() { echo "warn: $*"; }
  PATH=$R/bin:$PATH; SRC=$R/src; INSTALL_DIR=$R/opt/openuf; STATE_DIR=/etc/openuf; FILES_INSTALLED=1
  . "$R/block.sh" ) > "$R/out" 2>&1
check "setup.sh reports the removal" has '^ok: removed the file install' "$R/out"
check "the file install is gone" test ! -e "$R/opt/openuf"
check "its updater is gone" test ! -e "$R/usr/bin/openuf-update"
check "its sysupgrade line is gone" hasnt conf.lua "$R/etc/sysupgrade.conf"
check "the package's init script stays" test -x "$R/etc/init.d/openuf"
check "the package's service is not stopped" test ! -e "$R/init.log"
check "the package's link stays" test -L "$R/usr/bin/syswrapper.sh"
check "the cron block stays" has syswrapper "$R/etc/crontabs/root"
check "the veth pair stays" has openuf_ftveth "$R/uci"
check "the bootstrap account stays" has '^ubnt:' "$R/etc/passwd"
check "it moves onto the package's shell" has ":$R/usr/lib/openuf/hook/adopt-shell.sh$" "$R/etc/passwd"
check "the package's shell is registered" has "^$R/usr/lib/openuf/hook/adopt-shell.sh$" "$R/etc/shells"
check "the old shell line is gone" hasnt "/opt/openuf/hook" "$R/etc/shells"

# ── B4: install.sh's strip keeps the same files' comments as dist.sh ───────
newroot strip
D=$R/opt/openuf
mkdir -p "$D/lib" "$D/modelmap" "$D/ufmodel"
for f in conf.lua lib/x.lua modelmap/m.lua ufmodel/u.lua; do
	printf -- '-- title %s\nreturn 1\n' "$f" > "$D/$f"
done
awk '/^\t\tif \[ -f tools\/strip.lua \]/ { f = 1 } f { print } f && /^\t\tfi$/ { exit }' install.sh \
	> "$R/strip.sh"
( INSTALL_DIR=$D; . "$R/strip.sh" ) >/dev/null 2>&1
check "install.sh strips an ordinary module" hasnt title "$D/lib/x.lua"
check "install.sh keeps conf.lua's comments" has title "$D/conf.lua"
check "install.sh keeps a modelmap's comments" has title "$D/modelmap/m.lua"
check "install.sh keeps an identity's title (probe.lua reads it)" has title "$D/ufmodel/u.lua"
# Every file dist.sh keeps, install.sh keeps: same three patterns.
check "dist.sh keep_comments still lists ufmodel" grep -q 'openuf/ufmodel/\*' tools/dist.sh

# ── B2: downloads are verified, never insecure ─────────────────────────────
# A shell function, as the file defines it.
mkfunc() { # file, function name
	awk -v s="$2() {" '$0 == s { f = 1 } f { print } f && $0 == "}" { exit }' "$1"
}
for f in setup.sh update.sh; do
	check "$f has no --no-check-certificate fetch" eval "! grep -q -- '--no-check-certificate' $f"
	check "$f's verify helpers match setup.sh's" eval '[ "$(mkfunc '$f' check_sha256; mkfunc '$f' release_asset; mkfunc '$f' verify_sums_sig; mkfunc '$f' feed_pem; mkfunc '$f' fetch_asset)" = "$(mkfunc setup.sh check_sha256; mkfunc setup.sh release_asset; mkfunc setup.sh verify_sums_sig; mkfunc setup.sh feed_pem; mkfunc setup.sh fetch_asset)" ]'
done
check "setup.sh never defaults to a moving branch" eval "! grep -q 'OPENUF_REF:-main' setup.sh"
check "update.sh never defaults to a moving branch" eval "! grep -q 'OPENUF_REF:-main' update.sh"
check "the documented install is a release, checked" grep -q "grep ' setup.sh\$' SHA256SUMS | sha256sum -c -" setup.sh

newroot sha
{ echo 'warn() { echo "warn: $*"; }'; mkfunc setup.sh sha256_of; mkfunc setup.sh check_sha256
  mkfunc setup.sh release_asset; mkfunc setup.sh verify_sums_sig; mkfunc setup.sh fetch_asset; } > "$R/f.sh"
mkdir -p "$R/rel"; echo good > "$R/rel/openuf-1.2.3.tar.gz"; echo pkg > "$R/rel/openuf_1.2.3-r1_all.ipk"
( cd "$R/rel" && sha256sum openuf-1.2.3.tar.gz openuf_1.2.3-r1_all.ipk > SHA256SUMS )
sumcheck() { ( . "$R/f.sh"; check_sha256 "$@" ) >/dev/null 2>&1; }
check "check_sha256 accepts a listed, matching file" sumcheck "$R/rel/openuf-1.2.3.tar.gz" "$R/rel/SHA256SUMS"
echo evil > "$R/rel/openuf_1.2.3-r1_all.ipk"
check "check_sha256 refuses a changed file" eval '! sumcheck "$R/rel/openuf_1.2.3-r1_all.ipk" "$R/rel/SHA256SUMS"'
echo x > "$R/rel/luci-app-openuf_1.ipk"
check "check_sha256 refuses an unlisted file" eval '! sumcheck "$R/rel/luci-app-openuf_1.ipk" "$R/rel/SHA256SUMS"'
check "check_sha256 refuses a missing list" eval '! sumcheck "$R/rel/openuf-1.2.3.tar.gz" "$R/rel/nope"'
printf '{"tag_name":"v1.2.3","assets":[{"browser_download_url":"https://x/d/v1.2.3/openuf-1.2.3.tar.gz"},{"browser_download_url":"https://x/d/v1.2.3/openuf-1.2.3.tar.gz.sha256"},{"browser_download_url":"https://x/d/v1.2.3/SHA256SUMS"},{"browser_download_url":"https://x/d/v1.2.3/SHA256SUMS.sig"}]}' \
	> "$R/rel.json"
# The signature: the key is built into the script, so a list signed by any other key is refused.
check "the key built into setup.sh is keys/openuf-feed.pem" eval '[ "$(mkfunc setup.sh feed_pem | sed -n "/^-----BEGIN/,/^-----END/p")" = "$(cat keys/openuf-feed.pem)" ]'
openssl ecparam -name prime256v1 -genkey -noout -out "$R/other.pem" 2>/dev/null
openssl dgst -sha256 -sign "$R/other.pem" -out "$R/rel/SHA256SUMS.sig" "$R/rel/SHA256SUMS" 2>/dev/null
check "verify_sums_sig refuses a list signed by another key" eval '! ( . "$R/f.sh"; verify_sums_sig "$R/rel/SHA256SUMS" "$R/rel/SHA256SUMS.sig" ) >/dev/null 2>&1'
check "verify_sums_sig refuses a missing signature" eval '! ( . "$R/f.sh"; verify_sums_sig "$R/rel/SHA256SUMS" "$R/rel/nope" ) >/dev/null 2>&1'
# No openssl command (stock 25.12): openssl-util comes from the system feed first.
mkdir -p "$R/nossl"; for c in cat chmod; do ln -s "$(command -v $c)" "$R/nossl/$c"; done
printf '#!/bin/sh\necho "$*" >> "$R/apk.log"\n[ "$1" = add ] && printf "#!/bin/sh\\nexit 0\\n" > "$R/nossl/openssl" && chmod +x "$R/nossl/openssl"\nexit 0\n' > "$R/nossl/apk"
chmod +x "$R/nossl/apk"
check "verify_sums_sig installs openssl-util when there is no openssl" eval '( R="$R"; export R; PATH="$R/nossl"; info() { :; }; . "$R/f.sh"; verify_sums_sig "$R/rel/SHA256SUMS" "$R/rel/SHA256SUMS.sig" ) >/dev/null 2>&1 && grep -qx "add openssl-util" "$R/apk.log"'
check "release_asset finds the archive, not its .sha256" \
	eval '[ "$( . "$R/f.sh"; release_asset "$R/rel.json" "openuf-[0-9][-.0-9A-Za-z_]*\.tar\.gz" | head -1)" = https://x/d/v1.2.3/openuf-1.2.3.tar.gz ]'
check "release_asset finds SHA256SUMS" \
	eval '[ "$( . "$R/f.sh"; release_asset "$R/rel.json" SHA256SUMS)" = https://x/d/v1.2.3/SHA256SUMS ]'

# fetch_asset: stock OpenWrt 25.12's uclient-fetch cannot take github.com's
# release redirects (a header line over 4 KB), so a release file falls back to
# the API's asset URL.
mkfunc setup.sh fetch_asset > "$R/fa.sh"
printf '{"url":"https://api.github.com/repos/o/r/releases/1","assets":[{"url":"https://api.github.com/repos/o/r/releases/assets/7","uploader":{"url":"https://api.github.com/users/u"},"name":"openuf-1.2.3.tar.gz","browser_download_url":"https://x/d/v1.2.3/openuf-1.2.3.tar.gz"},{"url":"https://api.github.com/repos/o/r/releases/assets/9","name":"SHA256SUMS","browser_download_url":"https://x/d/v1.2.3/SHA256SUMS"}]}' \
	> "$R/api.json"
mkdir -p "$R/bin"
printf '#!/bin/sh\necho "$*" > "$UF_LOG"\nwhile [ $# -gt 1 ]; do [ "$1" = -O ] && echo api > "$2"; shift; done\nexit 0\n' > "$R/bin/uclient-fetch"
chmod +x "$R/bin/uclient-fetch"
fa() { ( PATH="$R/bin:$PATH"; UF_LOG="$R/uf.log"; export UF_LOG; info() { :; }
	fetch() { [ "$FETCH_OK" = 1 ] && echo direct > "$2"; }; . "$R/fa.sh"; fetch_asset "$@" ) >/dev/null 2>&1; }
rm -f "$R/uf.log"; FETCH_OK=0 fa "$R/api.json" https://x/d/v1.2.3/SHA256SUMS "$R/o1"
check "fetch_asset falls back to the API asset URL of that file" grep -q 'releases/assets/9$' "$R/uf.log"
check "fetch_asset asks the API for the file, not its JSON" grep -q 'Accept: application/octet-stream' "$R/uf.log"
check "fetch_asset writes the fallback download" grep -qx api "$R/o1"
rm -f "$R/uf.log"; FETCH_OK=1 fa "$R/api.json" https://x/d/v1.2.3/openuf-1.2.3.tar.gz "$R/o2"
check "fetch_asset uses the plain URL when it works" eval 'grep -qx direct "$R/o2" && [ ! -e "$R/uf.log" ]'
check "fetch_asset gives up on a file the release does not list" eval '! FETCH_OK=0 fa "$R/api.json" https://x/d/v1.2.3/nope "$R/o3"'
# After one github.com failure the next file skips it (30 s each where it never answers).
rm -f "$R/uf.log" "$R/direct.n"; ( PATH="$R/bin:$PATH"; UF_LOG="$R/uf.log"; export UF_LOG; info() { :; }
	fetch() { echo x >> "$R/direct.n"; return 1; }; . "$R/fa.sh"
	fetch_asset "$R/api.json" https://x/d/v1.2.3/SHA256SUMS "$R/o4"
	fetch_asset "$R/api.json" https://x/d/v1.2.3/openuf-1.2.3.tar.gz "$R/o5" ) >/dev/null 2>&1
check "fetch_asset tries github.com once, then only the API" eval '[ "$(wc -l < "$R/direct.n")" -eq 1 ] && grep -qx api "$R/o5"'
# use_feed: files installed by path are pinned in /etc/apk/world, so `apk upgrade` never
# moved openUF; the signed feed plus the packages by name unpin them.
{ mkfunc setup.sh feed_pem; mkfunc setup.sh use_feed; } > "$R/uf.sh"
uf() { ( APK_ETC="$R/etc"; OPENUF_FEED_URL=https://feed.example/apk/packages.adb
	apk() { echo "$*" >> "$R/apk.log"; }; . "$R/uf.sh"; use_feed "$@" ) >/dev/null 2>&1; }
rm -rf "$R/etc" "$R/apk.log"; uf openuf luci-app-openuf
check "use_feed installs the built-in key" cmp -s "$R/etc/keys/openuf-feed.pem" keys/openuf-feed.pem
check "use_feed adds the feed" grep -qx https://feed.example/apk/packages.adb "$R/etc/repositories.d/openuf.list"
check "use_feed names the packages after an update" eval '[ "$(cat "$R/apk.log")" = "update
add openuf luci-app-openuf" ]'
rm -rf "$R/etc" "$R/apk.log"; mkdir -p "$R/etc/repositories.d"
echo https://feed.example/apk/packages.adb > "$R/etc/repositories.d/customfeeds.list"; uf openuf
check "use_feed leaves a feed LuCI already added alone" eval '[ ! -e "$R/etc/repositories.d/openuf.list" ]'
check "setup.sh uses the feed only for its own latest release" eval 'grep -B3 "use_feed openuf" setup.sh | grep -q "OPENUF_PKG_DIR" && grep -B3 "use_feed openuf" setup.sh | grep -q "OPENUF_FEED_RELEASE"'
# self_fetch: the re-exec (wget ... | sh) fetches its own copy the same way.
mkfunc setup.sh self_fetch > "$R/sf.sh"
sf() { ( PATH="$R/bin:$PATH"; UF_LOG="$R/uf.log"; export UF_LOG; info() { :; }
	RELEASE_DL=https://x/latest; OPENUF_RELEASE_URL=https://api/rel; _selfdir="$R/sd"; mkdir -p "$_selfdir"
	fetch() { [ "$1" = https://api/rel ] && cp "$R/api.json" "$2"; }
	. "$R/f.sh"; . "$R/fa.sh"; . "$R/sf.sh"; self_fetch "$@" ) >/dev/null 2>&1; }
rm -rf "$R/uf.log" "$R/sd"; sf SHA256SUMS SHA256SUMS
check "setup.sh's re-exec fetches through the API when github.com fails" 	eval 'grep -qx api "$R/sd/SHA256SUMS" && grep -q "releases/assets/9$" "$R/uf.log"'

# setup.sh's source download, its fetch a stub that serves $R/rel by name.
srcdl() { # 0 or 1: whether the archive is tampered with; 2: the sums are not signed by the release key
	_r=$R/dl; rm -rf "$_r"; mkdir -p "$_r/rel/openuf-1.2.3/openuf"
	: > "$_r/rel/openuf-1.2.3/openuf/conf.lua"
	( cd "$_r/rel" && tar czf openuf-1.2.3.tar.gz openuf-1.2.3 && sha256sum openuf-1.2.3.tar.gz > SHA256SUMS )
	[ "$1" = 1 ] && echo tampered >> "$_r/rel/openuf-1.2.3.tar.gz"
	# the real signature check is tested above (no private key here): a stub that reads "good"
	if [ "$1" = 2 ]; then echo bad > "$_r/rel/SHA256SUMS.sig"; else echo good > "$_r/rel/SHA256SUMS.sig"; fi
	cp "$R/rel.json" "$_r/rel/release.json"
	awk '/^if \[ -n "\$SRC" \]; then$/ { f = 1 } f { print } f && /^fi$/ { exit }' setup.sh > "$_r/block.sh"
	( . "$R/f.sh"
	  die() { echo "die: $*"; exit 1; }; ok() { echo "ok: $*"; }; info() { :; }; head1() { :; }
	  fetch() { case "$1" in *api*) cp "$_r/rel/release.json" "$2" ;; *) cp "$_r/rel/$(basename "$1")" "$2" ;; esac; }
	  verify_sums_sig() { [ "$(cat "$2")" = good ]; }
	  SRC=""; WORK=$_r/work; OPENUF_TARBALL_URL=""; OPENUF_BRANCH=""; OPENUF_TARBALL_SHA256=""
	  OPENUF_REPO=o/r; OPENUF_RELEASE_URL=https://api.github.com/repos/o/r/releases/latest
	  . "$_r/block.sh"; echo "SRC=$SRC" ) > "$_r/out" 2>&1
	# the block makes its own WORK, /tmp/openuf-setup-$$ (a subshell's $$ is ours)
	rm -rf "/tmp/openuf-setup-$$"
}
srcdl 0
check "setup.sh unpacks a release archive that matches" grep -q '^SRC=/tmp/openuf-setup-[0-9]*/openuf-1.2.3$' "$R/dl/out"
srcdl 1
check "setup.sh refuses an archive that does not match" grep -q '^die: the source archive does not match' "$R/dl/out"
check "and unpacks nothing" eval '! grep -q ^SRC= "$R/dl/out"'
srcdl 2
check "setup.sh refuses sums the release key did not sign" grep -q '^die: SHA256SUMS is not signed' "$R/dl/out"
check "and unpacks nothing from them" eval '! grep -q ^SRC= "$R/dl/out"'

# ── B3: update.sh's backup and rollback cover the init scripts and links ───
newroot rollback
mkdir -p "$R/opt/openuf" "$R/etc/openuf" "$R/etc/rc.d" "$R/tmp"
echo old > "$R/opt/openuf/inform.lua"; echo state > "$R/etc/openuf/state.json"
printf '#!/bin/sh\necho old-init "$1" >> "%s/init.log"\n' "$R" > "$R/etc/init.d/openuf"
chmod +x "$R/etc/init.d/openuf"
ln -s ../init.d/openuf "$R/etc/rc.d/S95openuf"
ln -s /opt/openuf/hook/syswrapper.sh "$R/usr/bin/syswrapper.sh"
awk '/^BACKUP=/ { f = 1 } f { print } f && /^}$/ { exit }' update.sh | reroot \
	| sed "s#-C / #-C $R/ #g; s#-C /\$#-C $R/#; s#\"/\\\$_p\"#\"$R/\$_p\"#g; s#cd / #cd $R/ #; s#/tmp/openuf-backup#$R/tmp/openuf-backup#" \
	> "$R/backup.sh"
if grep -qE '(-C /( |$)|"/\$_p"|cd / )' "$R/backup.sh"; then
	# never run a block that would back up or restore into the host's /
	bad "the rerooted backup block still names a host path"; : > "$R/backup.sh"
fi
( die() { echo "die: $*"; exit 1; }; ok() { :; }; warn() { :; }
  INSTALL_DIR=$R/opt/openuf
  . "$R/backup.sh"
  # the new version's install: a changed tree and init script, a new service
  echo new > "$R/opt/openuf/inform.lua"; echo new-only > "$R/opt/openuf/new.lua"
  printf '#!/bin/sh\necho new-init "$1" >> "%s/init.log"\n' "$R" > "$R/etc/init.d/openuf"
  printf '#!/bin/sh\n' > "$R/etc/init.d/openuf-rrb"; ln -s ../init.d/openuf-rrb "$R/etc/rc.d/S96openuf-rrb"
  restore_backup ) > "$R/out" 2>&1
check "the backup holds the init script" eval 'tar tzf "$R"/tmp/openuf-backup-*.tgz | grep -qx etc/init.d/openuf'
check "the backup holds the rc.d link" eval 'tar tzf "$R"/tmp/openuf-backup-*.tgz | grep -qx etc/rc.d/S95openuf'
check "the backup holds the command link" eval 'tar tzf "$R"/tmp/openuf-backup-*.tgz | grep -qx usr/bin/syswrapper.sh'
check "rollback restores the old tree" grep -qx old "$R/opt/openuf/inform.lua"
check "rollback drops the new version's files" test ! -e "$R/opt/openuf/new.lua"
check "rollback restores the old init script" grep -q old-init "$R/etc/init.d/openuf"
check "rollback restarts with the old init script" grep -q 'old-init restart' "$R/init.log"
check "rollback removes a service the new version added" test ! -e "$R/etc/init.d/openuf-rrb"
check "rollback removes its rc.d link" test ! -L "$R/etc/rc.d/S96openuf-rrb"
check "rollback keeps the old rc.d link" test -L "$R/etc/rc.d/S95openuf"
check "rollback keeps the command link" test -L "$R/usr/bin/syswrapper.sh"
check "rollback keeps the state" grep -qx state "$R/etc/openuf/state.json"

# ── B14: setup.sh's conf_set writes values with & | \ intact ───────────────
newroot confset
CONF=$R/conf.lua
printf 'config = {\n\tinform_url = "http://unifi:8080/inform",\n\tl2_announce = true,\n}\n' > "$CONF"
awk '/^\tconf_set\(\) \{/ { f = 1 } f { print } f && /^\t\}$/ { exit }' setup.sh > "$R/cs.sh"
cset() { ( die() { echo "die: $*"; exit 1; }; . "$R/cs.sh"; conf_set "$@" ) > "$R/out" 2>&1; }
for v in 'http://a/inform?x=1&y=2' 'http://a|b/inform' 'http://a/in\form' 'http://a/&&|\\'; do
	check "conf_set keeps $v" cset inform_url "\"$v\""
	check "conf_set wrote $v exactly" grep -qxF "	inform_url = \"$v\"," "$CONF"
done
check "conf_set leaves the other keys" grep -qxF '	l2_announce = true,' "$CONF"

# ── B6: hotpatch.sh also ships /etc/init.d/openuf when it differs ──────────
# The "device" is a scratch root; OPENUF_SSH is a stub that runs the remote
# script locally with its paths rerooted and the service calls logged.
newroot hotpatch
D=$R/usr/lib/openuf
mkdir -p "$D/etc/init.d" "$R/tmp"
: > "$D/inform.lua"
# what hotpatch ships is dist.sh's stripped tree; the device's script is older
sh tools/dist.sh >/dev/null 2>&1
echo old-openuf > "$R/etc/init.d/openuf"; cp "$R/etc/init.d/openuf" "$D/etc/init.d/openuf"
echo "last_ok=$(( $(date +%s) + 100 ))" > "$R/tmp/openuf-status"
cat > "$R/bin/ssh-stub" <<EOF
#!/bin/sh
shift
s=\$(printf '%s' "\$1" | sed \
	-e 's#/etc/init.d/openuf restart#echo openuf-restart >> $R/svc.log#' \
	-e 's#\([ "(]\)/etc/#\1$R/etc/#g; s#\([ "(]\)/usr/lib/openuf#\1$R/usr/lib/openuf#g' \
	-e 's#\([ "(]\)/opt/#\1$R/opt/#g' \
	-e 's#/tmp/openuf-status#$R/tmp/openuf-status#g; s#sleep 3#:#')
exec sh -c "\$s"
EOF
chmod +x "$R/bin/ssh-stub"
( OPENUF_SSH=$R/bin/ssh-stub sh tools/hotpatch.sh testhost ) > "$R/out" 2>&1
check "hotpatch runs against the stub" grep -q 'testhost: done' "$R/out"
check "hotpatch ships the changed openuf script" cmp -s "$R/etc/init.d/openuf" build/openuf/etc/init.d/openuf
check "hotpatch keeps the old one inside the tree" grep -qx old-openuf "$D/etc/init.d/openuf.pre-hotpatch"
check "hotpatch says so" grep -q 'updated .*/etc/init.d/openuf$' "$R/out"
check "no stray backup in /etc/init.d" test ! -e "$R/etc/init.d/openuf.pre-hotpatch"

# ── B13: dist.sh keeps every executable bit ────────────────────────────────
sh tools/dist.sh >/dev/null 2>&1
_lost=""
for f in $(git ls-files -s openuf | awk '$1 == "100755" { print $4 }'); do
	[ -x "build/${f}" ] || _lost="$_lost $f"
done
check "dist.sh keeps every executable bit git records (lost:${_lost:- none})" test -z "$_lost"

# ── B9: PACKAGING.md's hard-deps row names the Makefile's DEPENDS ──────────
for _d in $(sed -n '/^  DEPENDS:=/,/^  PKGARCH/p' package/openuf/Makefile | sed 's/\\//g' | tr ' \t' '\n\n' | grep '^+'); do
	check "PACKAGING.md names $_d" grep -qF -- "$_d" PACKAGING.md
done

# ── B18: check.sh never prints the authkey ─────────────────────────────────
newroot b18
mkdir -p "$R/etc/openuf"
printf '{\n  "authkey": "0123456789abcdef0123456789abcdef",\n  "adopted": true\n}\n' > "$R/etc/openuf/state.json"
{ echo 'info() { echo "$*"; }'; grep 'state.json present' tools/check.sh | reroot; } > "$R/f.sh"
sh "$R/f.sh" > "$R/out" 2>&1
check "check.sh shows state.json" grep -q adopted "$R/out"
check "check.sh hides the authkey" eval '! grep -q 0123456789abcdef "$R/out"'

# ── B12: release-archive.sh stamps a fixed mtime, not "now" ────────────────
_line=$(grep '^MTIME=' tools/release-archive.sh)
check "release-archive.sh sets MTIME" test -n "$_line"
check "release-archive.sh passes MTIME to tar" grep -q -- '--mtime="@\$MTIME"' tools/release-archive.sh
check "MTIME honours SOURCE_DATE_EPOCH" eval '[ "$(SOURCE_DATE_EPOCH=12345; eval "$_line"; echo $MTIME)" = 12345 ]'
check "MTIME without it is the commit time, stable" eval '[ "$(unset SOURCE_DATE_EPOCH; eval "$_line"; echo $MTIME)" = "$(git log -1 --format=%ct)" ]'
# A beta tag (v0.14.0_beta1) must reach the archive: the first beta run died
# here on "digits and dots". apk takes _alpha/_beta/_rc + a number, not -beta1.
_re=$(grep '^VER_RE=' tools/release-archive.sh)
check "release-archive.sh has its version pattern" test -n "$_re"
# An alpha during a beta series is X.Y.Z_betaN_alphaM (v1.0.9_beta8_alpha1 died here).
for _v in 0.14.0 0.14.0_beta1 0.14.0_rc2 0.14.0_alpha1 0.14.0_beta8_alpha1 0.14.0_rc1_alpha2; do
	check "release-archive.sh takes version $_v" eval 'eval "$_re"; printf "%s\n" "$_v" | grep -Eq "$VER_RE"'
done
for _v in 0.14.0-beta1 v0.14.0 0.14.0_beta 0.14.0_pre1 0.14..0 0.14.0_alpha1_beta2 0.14.0_beta8_alpha 0.14.0_beta8_rc1; do
	check "release-archive.sh refuses version $_v before building" eval '_o=$(sh tools/release-archive.sh "$_v" 2>&1); [ $? = 2 ] && case "$_o" in *"version must be"*) true ;; *) false ;; esac'
done

# ── B15: verify.py's router.txt has its secret values redacted ─────────────
cat > "$T/rt.py" <<'PYEOF'
import sys
sys.path.insert(0, "tools")
import verify
raw = ("wireless.a.key='hunter2hunter2'\nwireless.a.ssid='Home'\n"
       "\toption psk 'abcdefgh1234'\n{\"authkey\": \"0123456789abcdef\", \"adopted\": true}\n"
       "x_passphrase=letmein99 ok\nadopted=1\n")
out = verify.redact_text(raw)
for leak in ("hunter2hunter2", "abcdefgh1234", "0123456789abcdef", "letmein99"):
    assert leak not in out, leak
for keep in ("ssid='Home'", "adopted=1", '"adopted": true'):
    assert keep in out, keep
PYEOF
check "verify.py redact_text hides secret values, keeps the rest" python3 "$T/rt.py"
check "verify.py writes router.txt through redact_text" grep -q 'f.write(redact_text(raw))' tools/verify.py

# ── B15b: verify.py logs in to a self-hosted Network application ─────────────
# Network 10.x answers /api/auth/login with 401 api.err.LoginRequired (not a 404), which
# was read as a wrong password: verify.py never tried /api/login (JIDU6401, 2026-11-24).
cat > "$T/login.py" <<'PYEOF'
import io, sys, urllib.error
sys.path.insert(0, "tools")
import verify
def ctl(answers):
    c = verify.Controller("https://ctl:8443", "default", None, "u", "p", False)
    def req(path, body=None):
        code, msg = answers[path]
        if code != 200:
            raise urllib.error.HTTPError(path, code, "x", {}, io.BytesIO(msg.encode()))
        return {}
    c._req = req
    return c
c = ctl({"/api/auth/login": (401, '{"meta":{"rc":"error","msg":"api.err.LoginRequired"},"data":[]}'),
         "/api/login": (200, "")})
c.login(); assert c.prefix == "", c.prefix
c = ctl({"/api/auth/login": (200, "")}); c.login(); assert c.prefix == "/proxy/network"
for answers in ({"/api/auth/login": (401, '{"code":"AUTHENTICATION_FAILED_INVALID_CREDENTIALS"}')},
                {"/api/auth/login": (401, '{"meta":{"msg":"api.err.LoginRequired"}}'),
                 "/api/login": (400, '{"meta":{"rc":"error","msg":"api.err.Invalid"}}')}):
    try:
        ctl(answers).login(); raise SystemExit("a wrong password logged in")
    except RuntimeError as e:
        assert "refused the login" in str(e), e
PYEOF
check "verify.py: self-hosted 401 LoginRequired falls through to /api/login; a wrong password still refuses" python3 "$T/login.py"

# ── B16: field_report.py also refuses MACs, LAN IPs, SSIDs and hostnames ───
_fr() { # a report whose first result's evidence is $1 -> checker exit status
	sed "s|^evidence = .*|evidence = \"$1\"|;" "$T/fr-base.toml" > "$T/fr.toml"
	python3 tools/field_report.py check "$T/fr.toml" >/dev/null
}
cat > "$T/fr-base.toml" <<'TOMLEOF'
format = 1
date = 2026-10-29
reporter = "x"
board = "b"
openwrt = "24.10"
openuf = "0.1"
controller = "c"
[[result]]
feature = "install"
outcome = "pass"
how = "installed"
evidence = "ok"
TOMLEOF
check "field_report accepts plain evidence" _fr "installed, joined"
check "field_report accepts the documentation masks" _fr "AP 192.0.2.7 00:00:5e:00:53:1a"
check "field_report refuses a LAN address" eval '! _fr "AP at 192.168.1.20"'
check "field_report refuses a 10/8 address" eval '! _fr "AP at 10.4.5.6"'
check "field_report refuses a MAC" eval '! _fr "client 3c:22:fb:12:34:56"'
check "field_report refuses a dashed MAC" eval '! _fr "client 3C-22-FB-12-34-56"'
check "field_report refuses an SSID" eval '! _fr "joined SSID = HomeNet"'
check "field_report refuses a quoted SSID" eval '! _fr "on SSID '"'"'HomeNet'"'"'"'
check "field_report refuses a hostname" eval '! _fr "hostname: myrouter"'
check "field_report refuses a .lan name" eval '! _fr "ssh to ap1.lan"'
check "the shipped field reports still validate" python3 tools/field_report.py check field-reports/*.toml

# ── B11: release.yml pins the SDK action and limits contents: write ────────
_rel=.github/workflows/release.yml
check "release.yml pins gh-action-sdk to a commit" grep -qE 'uses: openwrt/gh-action-sdk@[0-9a-f]{40}$' $_rel
check "release.yml: workflow permissions are read-only" eval "awk '/^permissions:/ { getline; print; exit }' $_rel | grep -q 'contents: read'"
check "release.yml: contents: write only inside jobs (3 upload jobs + feed)" eval '[ "$(grep -c "contents: write" '$_rel')" = 4 ] && ! grep -q "^  contents: write" '$_rel
check "release.yml: the feed job skips without OPENUF_FEED_KEY" eval "awk '/^  feed:/,0' $_rel | grep -q 'OPENUF_FEED_KEY is not set'"
check "release.yml: the feed job deletes its key file and verifies the index" eval "awk '/^  feed:/,0' $_rel | grep -qF \"trap 'rm -f\" && awk '/^  feed:/,0' $_rel | grep -qF 'verify packages.adb'"
check "release.yml: one feed push at a time across tags" eval "awk '/^  feed:/,0' $_rel | grep -q 'group: apk-feed'"
check "release.yml: a feed run with nothing new still passes" eval "awk '/^  feed:/,0' $_rel | grep -qF 'git diff --cached --quiet ||'"
check "release.yml: the version job asks for no write" eval "! awk '/^  version:/,/^  verify:/' $_rel | grep -q 'contents: write'"
check "release.yml: verify installs the AES backend (openssl rock), as test.yml does" eval "awk '/^  verify:/,/^  packages:/' $_rel | grep -q 'luarocks --lua-version 5.1 install openssl' && awk '/^  verify:/,/^  packages:/' $_rel | grep -q 'libssl-dev'"
check "release.yml: verify's suite run requires GCM, so a missing backend fails loudly" eval "awk '/^  verify:/,/^  packages:/' $_rel | grep -q 'OPENUF_REQUIRE_GCM: \"1\"'"
check "release.yml: an _alpha/_beta/_rc tag is created as a prerelease, not Latest" eval "awk '/^  verify:/,/^  packages:/' $_rel | grep -qF '*_alpha*|*_beta*|*_rc*) pre=--prerelease' && awk '/^  verify:/,/^  packages:/' $_rel | grep -q 'gh release create .*\$pre'"
check "release.yml: a push to main releases (branch trigger)" eval "awk '/^  push:/,/^  release:/' $_rel | grep -qF 'branches: [\"main\"]'"
check "release.yml: a main push asks tools/release-version.sh what to release" eval "awk '/^  version:/,/^  verify:/' $_rel | grep -qF 'sh tools/release-version.sh'"
check "release.yml: a main push with nothing to release says so as a warning, and odd picker output fails" eval "awk '/^  version:/,/^  verify:/' $_rel | grep -qF 'skip=*) echo \"::warning::' && awk '/^  version:/,/^  verify:/' $_rel | grep -qF 'unexpected output from tools/release-version.sh'"
check "release.yml: verify (and so every later job) skips when there is nothing to release" eval "awk '/^  verify:/,/^  packages:/' $_rel | grep -qF \"if: needs.version.outputs.tag != ''\""
check "release version picker: branch flow, 13 cases" sh tools/test-release-version.sh
check "test.yml runs on beta pushes too" grep -qF 'branches: ["main", "beta"]' .github/workflows/test.yml
check "board-profile PRs go to beta, from beta" eval "grep -qF 'gh pr create --base beta' .github/workflows/board-profile.yml && [ \"\$(grep -c 'ref: beta' .github/workflows/board-profile.yml)\" = 2 ]"

# ── B10: the workflows syntax-check every shell script, with no `|| true` ──
for _w in .github/workflows/test.yml .github/workflows/release.yml; do
	check "$_w lists scripts with git ls-files" grep -q "git ls-files '\*.sh' 'openuf/etc/init.d/\*'" $_w
	check "$_w has no '-n ... || true'" eval "! grep -E '(bash|dash|sh) -n .*\|\| true' $_w"
done
_bad=""
for f in $(git ls-files '*.sh' 'openuf/etc/init.d/*' 'package/*/root/etc/uci-defaults/*'); do
	bash -n "$f" 2>/dev/null && dash -n "$f" 2>/dev/null || _bad="$_bad $f"
done
check "every script the workflows check parses in bash and dash (bad:${_bad:- none})" test -z "$_bad"

# ── B8: the Makefile's PKG_HASH is never "skip"; the release checks its own ─
check "Makefile PKG_HASH is a 64-hex placeholder, not skip" grep -qE '^PKG_HASH:=[0-9a-f]{64}$' package/openuf/Makefile
check "no Makefile in the tree has PKG_HASH:=skip" eval '! grep -rq "^PKG_HASH:=skip" package'
cp package/openuf/Makefile "$T/mk"
_h=$(printf x | sha256sum | cut -d' ' -f1)
sed -i "s/^PKG_HASH:=.*/PKG_HASH:=$_h/" "$T/mk"
check "the workflow's PKG_HASH substitution lands in the Makefile" grep -qx "PKG_HASH:=$_h" "$T/mk"
check "release.yml refuses a missing or malformed sha256" grep -q 'sha256 is not 64 hex digits' .github/workflows/release.yml
check "release.yml re-reads the substituted PKG_HASH" grep -q 'grep -qx "PKG_HASH:=\$SHA256"' .github/workflows/release.yml

# ── /opt/openuf link (plugin installers look there) ────────────────────────
check "postinst links /opt/openuf to /usr/lib/openuf when the path is free" \
	grep -q 'ln -s /usr/lib/openuf /opt/openuf' package/openuf/Makefile
check "the postrm removes only a link that points at the package" \
	grep -q 'readlink /opt/openuf.*= /usr/lib/openuf' package/openuf/Makefile
check "preinst does not take the link for a file install" \
	grep -q '\[ ! -L /opt/openuf \] && \[ -f /opt/openuf/inform.lua \] && \[ ! -f /opt/openuf/.package-replaces \]' package/openuf/Makefile
check "update.sh refuses to run on a package install" grep -q 'openUF is installed as the openuf package' update.sh
check "setup.sh does not count the link as a file install" \
	grep -q '! -L "\$INSTALL_DIR" \] && FILES_INSTALLED=1' setup.sh
# fetch_asset under the scripts' own `set -u`, github.com failing: _gh_down was read
# before it was ever set, and every README install died there (8e6fb11, 2026-11-30).
gh_down_runs() { # script
	{ echo 'set -u; fetch() { return 1; }; info() { :; }; command() { return 1; }'
	  sed -n '/^fetch_asset() {/,/^}/p' "$1"
	  echo 'fetch_asset /dev/null https://x/f /dev/null; echo "gh_down=$_gh_down"'
	} | sh 2>&1 | grep -qx 'gh_down=1'
}
check "setup.sh fetch_asset survives set -u with github.com down" gh_down_runs setup.sh
check "update.sh fetch_asset survives set -u with github.com down" gh_down_runs update.sh
# A --no-reboot AP conversion leaves the device a router until the boot: DHCP, NAT
# and openUF must not be stopped before it (JIDU6401, 2026-11-30: clients got no
# address and the controller could not adopt until a restart).
convert_calls_are() { # DO_REBOOT, expected init.d calls (sorted, space-separated)
	_t=$(mktemp -d); mkdir "$_t/init.d"; : > "$_t/calls"
	for _s in firewall dnsmasq odhcpd openuf; do
		printf '#!/bin/sh\necho "%s $1" >> %s/calls\n' "$_s" "$_t" > "$_t/init.d/$_s"; chmod +x "$_t/init.d/$_s"
	done
	{ echo "DO_REBOOT=$1; ok() { :; }"
	  sed -n '/^	for svc in firewall dnsmasq odhcpd; do/,/^	done/p' setup.sh
	  sed -n '/^	if \[ "\$DO_REBOOT" = 0 \]; then/,/^	fi/p' setup.sh
	} | sed "s#/etc/init.d#$_t/init.d#g" | sh
	_got=$(sort "$_t/calls" | tr '\n' ' '); rm -rf "$_t"
	[ "$_got" = "$2" ] || { echo "    got: $_got" >&2; return 1; }
}
check "setup.sh --no-reboot only disables DHCP/NAT and stops openUF until the boot" \
	convert_calls_are 0 "dnsmasq disable firewall disable odhcpd disable openuf stop "
check "setup.sh with the reboot disables and stops DHCP/NAT, leaves openUF" \
	convert_calls_are 1 "dnsmasq disable dnsmasq stop firewall disable firewall stop odhcpd disable odhcpd stop "
check "setup.sh stops when both the package and a file install are present" \
	sh -c 'sed -n "/if \[ \"\$PKG_INSTALLED\" = 1 \] && \[ \"\$FILES_INSTALLED\" = 1 \]; then/,/^\tfi/p" setup.sh | grep -q "die \"remove one copy first"'

# ── F7: uninstall drops the empty UCI file it made and names what stays ────
newroot un-uci; fileinstall; mkdir -p "$R/etc/config"; : > "$R/etc/config/openuf"
check "uninstall runs (empty UCI file)" run_install uninstall
check "uninstall removes the empty /etc/config/openuf install made" test ! -e "$R/etc/config/openuf"
check "uninstall says the packages stay" grep -qi 'packages' "$R/out"
check "uninstall names the state dir it keeps" has 'etc/openuf' "$R/out"
newroot un-uci-set; fileinstall; mkdir -p "$R/etc/config"
echo "config openuf 'main'" > "$R/etc/config/openuf"
check "uninstall runs (UCI file with settings)" run_install uninstall
check "uninstall keeps an /etc/config/openuf that has settings" test -s "$R/etc/config/openuf"
check "uninstall names the settings file it keeps" has 'etc/config/openuf' "$R/out"

# ── F16 + F5: install drops what the tree no longer ships, keeps itself ────
# The block is run from a scratch source tree, as install.sh runs it from the
# release directory.
prune_block() {
	awk '/^\t\t_new="\$INSTALL_DIR\/\.files\.new"$/ { f = 1 } f { print } f && /^\t\tfi$/ { exit }' install.sh \
		| sed "s#/etc/config/#$R/etc/config/#g" > "$R/prune.sh"   # not reroot: it would rewrite the block's own etc filter
	( cd "$R/src" && PATH=$R/bin:$PATH && INSTALL_DIR=$D && . "$R/prune.sh" ) > "$R/out" 2>&1
}
prune_root() { # name: a source tree and an install of it
	newroot "$1"; D=$R/opt/openuf
	mkdir -p "$R/src/openuf/modelmap" "$R/src/openuf/etc/init.d" "$R/etc/config"
	for f in inform.lua conf.lua modelmap/new.lua etc/init.d/openuf; do echo "-- $f" > "$R/src/openuf/$f"; done
	mkdir -p "$D"; cp -r "$R/src/openuf/"* "$D/"; rm -rf "$D/etc"
	echo 'dev = dofile("modelmap/new.lua")' > "$D/conf.lua"
}
prune_root prune-old; mkdir -p "$D/rrb" "$D/ufmodel"
for f in ftinterop.lua rrb/LICENSE ufmodel/us8.lua mine.lua; do : > "$D/$f"; done
prune_block
check "install block is found in install.sh" test -s "$R/prune.sh"
check "an install from before the list drops a known old file" test ! -e "$D/ftinterop.lua"
check "an emptied directory goes with its files" test ! -e "$D/rrb"
check "a file the user added stays" test -e "$D/mine.lua"
check "the list is written, without etc/" sh -c "grep -qxF ./inform.lua '$D/.files' && ! grep -q '^\./etc/' '$D/.files'"
prune_root prune-list; mkdir -p "$D/modelmap"
for f in gone.lua modelmap/old.lua modelmap/used.lua; do : > "$D/$f"; done
printf '%s\n' ./inform.lua ./conf.lua ./gone.lua ./modelmap/old.lua ./modelmap/used.lua > "$D/.files"
echo 'dev = dofile("modelmap/used.lua")' > "$D/conf.lua"
prune_block
check "a file the last install listed and the tree dropped is removed" test ! -e "$D/gone.lua"
check "a dropped profile nothing names is removed" test ! -e "$D/modelmap/old.lua"
check "a dropped profile conf.lua names stays" test -e "$D/modelmap/used.lua"
check "conf.lua is never removed" has 'used.lua' "$D/conf.lua"
check "the shipped files stay" test -e "$D/inform.lua" -a -e "$D/modelmap/new.lua"
prune_root prune-empty; : > "$D/gone.lua"; printf '%s\n' ./inform.lua ./gone.lua > "$D/.files"
rm "$R/src/openuf/inform.lua"
prune_block
check "a source tree without inform.lua removes nothing" test -e "$D/gone.lua"
check "install.sh copies itself beside the install (uninstall after a reboot)" \
	grep -q 'cp "\$0" "\$INSTALL_DIR/install.sh"' install.sh

# ── F1: service start removes the uci temp files a power cut left ──────────
newroot uci-tmp; mkdir -p "$R/etc/config"
for f in .wireless.uci-AbCdEf wireless; do
	: > "$R/etc/config/$f"; touch -d '10 minutes ago' "$R/etc/config/$f"
done
: > "$R/etc/config/.network.uci-QwErTy"   # a commit running right now
grep 'find /etc/config .*uci-' openuf/etc/init.d/openuf | reroot > "$R/clean.sh"
sh "$R/clean.sh"
check "the init script has the cleanup line" test -s "$R/clean.sh"
check "a stale uci temp file is removed at start" test ! -e "$R/etc/config/.wireless.uci-AbCdEf"
check "a fresh one (a commit in progress) is left" test -e "$R/etc/config/.network.uci-QwErTy"
check "the config file itself is untouched" test -e "$R/etc/config/wireless"

# ── luci-app-openuf: the gate goes in only where uhttpd can load it ────────
# uhttpd-mod-ucode newer than the image's uhttpd: uhttpd exits at start with
# "Unable to open ucode handler" and the whole web interface is gone (stock
# 25.12.6, 2026-11-24). The stub uhttpd exits at once (cannot load) or stays up.
portal_run() { # loads | fails
	newroot "portal-$1"; mkdir -p "$R/etc/config" "$R/usr/share/ucode/openuf" "$R/etc/uci-defaults"
	: > "$R/etc/config/uhttpd"; : > "$R/usr/share/ucode/openuf/gate.uc"
	if [ "$1" = loads ]; then printf '#!/bin/sh\nexec sleep 5\n' > "$R/usr/sbin/uhttpd"
	else printf '#!/bin/sh\necho "Error: Unable to open ucode handler" >&2\nexit 1\n' > "$R/usr/sbin/uhttpd"; fi
	cat > "$R/bin/uci" <<EOF
#!/bin/sh
[ "\$1" = -q ] && shift
echo "\$*" >> "$R/uci.log"
case "\$1" in
	show) [ "\$2" = uhttpd ] && echo "uhttpd.main=uhttpd" ;;
esac
exit 0
EOF
	chmod +x "$R/bin/uci" "$R/usr/sbin/uhttpd"
	reroot < package/luci-app-openuf/root/etc/uci-defaults/80_openuf-portal \
		| sed "s#/usr/share/ucode/#$R/usr/share/ucode/#g" > "$R/portal.sh"
	( PATH="$R/bin:$PATH" sh "$R/portal.sh" ) 2> "$R/portal.err"
}
# The scratch-root rewrite also moves the gate's path inside the prefix string.
G='ucode_prefix=/cgi-bin/luci=.*/usr/share/ucode/openuf/gate\.uc$'
portal_run loads
check "portal: a loadable gate exits 0" test $? = 0
check "portal: a loadable gate is added" grep -q "^add_list uhttpd\.main\.$G" "$R/uci.log"
portal_run fails
check "portal: a gate uhttpd cannot load exits non-zero (kept for the next boot)" test $? != 0
check "portal: a gate uhttpd cannot load is not added" eval "! grep -qF 'add_list' '$R/uci.log'"
check "portal: LuCI's own line is left alone then" eval "! grep -q 'ucode/luci/uhttpd.uc' '$R/uci.log'"
check "portal: it says how to fix it" grep -q 'upgrade uhttpd' "$R/portal.err"
portal_run fails
check "portal: a gate already in place that cannot load is taken out" grep -q "^del_list uhttpd\.main\.$G" "$R/uci.log"
check "portal: and committed" grep -qx 'commit uhttpd' "$R/uci.log"

# setup.sh brings uhttpd (and an installed uhttpd-mod-ucode) up to the feed
# before luci-app-openuf pulls the module in.
uh_run() { # installed packages...
	{ echo "INST='$*'; pkg_installed() { case \" \$INST \" in *\" \$1 \"*) return 0 ;; esac; return 1; }"
	  echo "PKG=pkgstub; pkgstub() { echo \"\$*\" >> '$T/uh.log'; }"
	  sed -n '/^upgrade_uhttpd() {$/,/^}$/p' setup.sh
	  echo upgrade_uhttpd; } > "$T/uh.sh"
	: > "$T/uh.log"; sh "$T/uh.sh"
}
check "setup: upgrade_uhttpd is in setup.sh" grep -q '^upgrade_uhttpd() {$' setup.sh
check "setup: upgrade_uhttpd runs before the package install" \
	test "$(grep -n 'upgrade_uhttpd ||' setup.sh | cut -d: -f1)" -lt "$(grep -n 'pkg_add_v --allow-untrusted "\$P_OPENUF"' setup.sh | cut -d: -f1)"
uh_run uhttpd
check "setup: uhttpd alone is upgraded" grep -qx 'upgrade uhttpd' "$T/uh.log"
uh_run uhttpd uhttpd-mod-ucode
check "setup: an installed module is upgraded with it" grep -qx 'upgrade uhttpd uhttpd-mod-ucode' "$T/uh.log"
# An old uhttpd-mod-ubus under the new uhttpd segfaults on every /ubus call,
# and the login with it (stock 25.12.6, 2026-11-24).
uh_run uhttpd uhttpd-mod-ubus uhttpd-mod-ucode
check "setup: uhttpd-mod-ubus is upgraded with it too" grep -qx 'upgrade uhttpd uhttpd-mod-ubus uhttpd-mod-ucode' "$T/uh.log"
uh_run
check "setup: no uhttpd, nothing upgraded" test ! -s "$T/uh.log"

# ── dist.sh: a script's --help header survives the strip ───────────────────
# openuf-convert/-deps/-bootstrap and the openuf CLI print their usage
# with `sed -n 'M,Np' "$0"`; a stripped header made them print code instead
# (JIDU6401, v0.14.0_beta3).
mkdir -p "$T/dist"
cp -r openuf tools install.sh setup.sh update.sh LICENSE NOTICE "$T/dist/"
( cd "$T/dist" && sh tools/dist.sh ) > "$T/dist.log" 2>&1
check "dist.sh builds in a scratch copy" test -f "$T/dist/build/openuf/hook/openuf-convert.sh"
_bad=""; _seen=0
for _src in $(grep -l "sed -n '[0-9]*,[0-9]*p' \"\$0\"" openuf/hook/*.sh); do
	_r=$(grep -o "sed -n '[0-9]*,[0-9]*p' \"\$0\"" "$_src" | head -1 | cut -d"'" -f2)
	case "$_r" in [0-9]*,[0-9]*p) ;; *) _bad="$_bad ${_src##*/}(range?)"; continue ;; esac
	_seen=$((_seen + 1))
	[ "$(sed -n "$_r" "$_src")" = "$(sed -n "$_r" "$T/dist/build/$_src")" ] || _bad="$_bad ${_src##*/}"
done
check "every shipped hook keeps the header its --help prints (bad:${_bad:- none})" test -z "$_bad"
check "the header check saw the four hooks that print one (saw $_seen)" test "$_seen" -ge 4

# ── back after an OpenWrt firmware update ───────────────────────────────────
newroot sysup; mkdir -p "$R/etc/apk/keys" "$R/etc/apk/repositories.d" "$R/etc/uci-defaults" "$R/etc/openuf" "$R/usr/lib/openuf/hook" "$R/tmp"
printf '%s\n' base-files=1718 luci usteer 'openuf' 'luci-app-openuf' '!wpad-basic-mbedtls' wpad-mbedtls 'kmod-leds-gpio' > "$R/etc/apk/world"
echo https://fantastic792.github.io/openUF/apk-alpha/packages.adb > "$R/etc/apk/repositories.d/openuf.list"
echo https://downloads.openwrt.org/x > "$R/etc/apk/repositories.d/distfeeds.list"
echo key > "$R/etc/apk/keys/openuf-feed.pem"
cp openuf/hook/openuf-reinstall.sh "$R/usr/lib/openuf/hook/" 2>/dev/null
reroot < package/openuf/files/openuf-sysupgrade.sh > "$R/hook.sh"
sysup() { # variables...: what sysupgrade does with /lib/upgrade
	: > "$R/keep"; rm -f "$R/etc/openuf/reinstall" "$R/etc/uci-defaults/"*
	( eval "$1"; sysupgrade_init_conffiles=first; . "$R/hook.sh"; first() { :; }
		for h in $sysupgrade_init_conffiles; do $h "$R/keep"; done )
}
sysup 'IMAGE=; CONF_BACKUP=/tmp/b.tgz; CONF_BACKUP_LIST=0'
check "a config backup (sysupgrade -b) carries no reinstall" test ! -s "$R/keep" -a ! -e "$R/etc/openuf/reinstall"
sysup 'IMAGE=/tmp/fw.bin; CONF_BACKUP=; CONF_BACKUP_LIST=0'
check "a firmware update carries feed, key, list and first-boot script" eval \
	'for f in apk/repositories.d/openuf.list apk/keys/openuf-feed.pem openuf/reinstall uci-defaults/99-openuf-reinstall; do grep -qx "$R/etc/$f" "$R/keep" || exit 1; done'
check "the old release's own feeds stay behind" hasnt distfeeds "$R/keep"
check "openUF's packages and the wpad choice, no others" test \
	"$(sort "$R/etc/openuf/reinstall" | tr '\n' ' ')" = "!wpad-basic-mbedtls kmod-leds-gpio luci-app-openuf openuf wpad-mbedtls "
# First boot: the feed answers at the second try, one extra package is gone.
printf '#!/bin/sh\nexit 0\n' > "$R/bin/logger"; cp "$R/bin/logger" "$R/bin/wifi"; cp "$R/bin/logger" "$R/bin/sleep"
for _f in usr/sbin/openuf-deps etc/init.d/openuf; do printf '#!/bin/sh\necho "$1" >> "%s"\n' "$R/deps.log" > "$R/$_f"; chmod +x "$R/$_f"; done
cat > "$R/bin/apk" <<EOF
#!/bin/sh
echo "\$*" >> "$R/apk.log"
case "\$1" in
	update) [ -e "$R/net" ] && : > "$R/index"; [ -e "$R/net" ] || { : > "$R/net"; exit 1; } ;;
	add) [ -e "$R/index" ] && [ "\$2" != kmod-leds-gpio ] ;;
esac
EOF
chmod +x "$R/bin/"*
_trig=$R/etc/uci-defaults/99-openuf-reinstall
reroot < "$_trig" > "$R/trig.sh" 2>/dev/null
( PATH=$R/bin:$PATH; . "$R/trig.sh" ) >/dev/null 2>&1; _rc=$?
check "the first-boot script stays for the next boot until it is done" test "$_rc" -ne 0
for _i in 1 2 3 4 5 6 7 8 9 10; do [ -e "$R/etc/openuf/reinstall" ] || break; sleep 0.3; done
check "openUF and wpad go in as one step, after the feed answered" eval \
	'grep -E "^add .*openuf" "$R/apk.log" | grep -F "!wpad-basic-mbedtls" | grep -qw wpad-mbedtls'
check "a package that is gone does not stop the others" has "^add luci-app-openuf" "$R/apk.log"
check "then wpad is enabled and openUF started: it refused to while the basic wpad was in" eval 'has "^--install" "$R/deps.log" && has "^start" "$R/deps.log"'
check "done: list and script are gone" test ! -e "$R/etc/openuf/reinstall" -a ! -e "$_trig"
( PATH=$R/bin:$PATH; . "$R/trig.sh" ) >/dev/null 2>&1; _rc=$?
check "nothing to do: the script goes" test "$_rc" -eq 0
check "the package ships the sysupgrade hook" has 'openuf-sysupgrade.sh $(1)/lib/upgrade/openuf.sh' package/openuf/Makefile

# ── release notes: full links only ──────────────────────────────────────────
# GitHub copies the notes onto the release page, where a relative link is a 404.
_rel=$(grep -nE '\]\(' docs/release-notes/*.md | grep -vE '\]\((https?://|#)' | cut -d: -f1,2 | tr '\n' ' ')
check "release notes have no relative links (bad: ${_rel:-none})" test -z "$_rel"

echo "test-packaging: $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
