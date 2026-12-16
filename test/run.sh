#!/usr/bin/env bash
# Runs in the test container as root (see test/Dockerfile): lint, install, check from a headless
# Sway session, real Firefox in the sandbox, then the selftest must catch real holes.
set -uo pipefail
fails=0
step() { printf '\n=== %s\n' "$1"; }
bad()  { echo "TEST FAIL: $1"; fails=$((fails + 1)); }

# root-owned, like setup's checkouts (archminimal-setup ADR-0013): install refuses anything else
repo=/opt/archminimal/archminimal-browser
mkdir -p /opt/archminimal && cp -r /src "$repo" && chown -R root:root "$repo" && chmod -R u=rwX,go=rX "$repo" && cd "$repo" || exit 1
export FIREFOX_DIR=/usr/lib/firefox-esr # Debian's Firefox folder (Arch: /usr/lib/firefox)
# Debian's entry is firefox-esr.desktop; install expects Arch's name.
sed 's|firefox-esr|firefox|g' /usr/share/applications/firefox-esr.desktop >/usr/share/applications/firefox.desktop

step "install refuses a checkout a user can change, before anything runs"
cp -r /src /home/tester/repo && chown -R tester /home/tester/repo
out=$(make -C /home/tester/repo install 2>&1)
if grep -q '/home/tester/repo is not root-owned' <<<"$out" && [ ! -e /usr/local/bin/firefox ]; then echo "ok: refused"
else echo "$out"; bad "install ran from a user-owned checkout"; fi
chown -R root:root /home/tester/repo && chmod -R go-w /home/tester/repo
out=$(make -C /home/tester/repo install 2>&1)
if grep -q '/home/tester is not root-owned' <<<"$out"; then echo "ok: a user-owned folder above it is refused too"
else echo "$out"; bad "install ran below a user-owned folder"; fi

step "lint rejects broken files"
t=$(mktemp -d)
python3 -I - "$t" <<'PY'
import json, sys
t = sys.argv[1]
p = json.load(open("etc/firefox/policies/policies.json"))
for name, value in (("toolbar", {"DisplayBookmarksToolbar": "bogus"}), ("menubar", {"DisplayMenuBar": []})):
    json.dump({"policies": {**p["policies"], **value}}, open(f"{t}/{name}.json", "w"))
cfg = open("autoconfig/archminimal.cfg").read()
open(f"{t}/ls.cfg", "w").write(cfg + "// ok\u2028Services.prefs.setBoolPref('javascript.options.ion', true);\n")
open(f"{t}/on.cfg", "w").write(cfg.replace("false);", "true);"))
PY
for c in toolbar menubar; do
	if python3 -I bin/lint-policies "$t/$c.json" schema/policies-schema-162.json >/dev/null; then bad "lint-policies accepted $c"; else echo "ok: lint-policies rejects $c"; fi
done
for c in ls on; do
	if python3 -I bin/lint-autoconfig autoconfig/archminimal-autoconfig.js "$t/$c.cfg" >/dev/null; then bad "lint-autoconfig accepted $c.cfg"; else echo "ok: lint-autoconfig rejects $c.cfg"; fi
done

step "install refuses files it didn't install, and changes nothing"
# An administrator's own policy, firefox wrapper and desktop entry (it even names the wrapper).
mkdir -p /etc/firefox/policies /usr/local/share/applications && chmod 700 /etc/firefox/policies
echo '{"policies": {"admin": true}}' >/etc/firefox/policies/policies.json
printf '#!/bin/sh\necho mine\n' >/usr/local/bin/firefox && chmod 755 /usr/local/bin/firefox
printf '[Desktop Entry]\nName=Mine\nExec=/usr/local/bin/firefox %%u\n' >/usr/local/share/applications/firefox.desktop
for f in /etc/firefox/policies/policies.json /usr/local/bin/firefox /usr/local/share/applications/firefox.desktop; do cp "$f" "/tmp/admin-${f##*/}"; done
if make install >/tmp/refused.log 2>&1; then bad "install overwrote the administrator's files"
elif grep -q 'not installed by archminimal-browser, so not overwritten' /tmp/refused.log &&
	cmp -s /tmp/admin-policies.json /etc/firefox/policies/policies.json && cmp -s /tmp/admin-firefox /usr/local/bin/firefox &&
	cmp -s /tmp/admin-firefox.desktop /usr/local/share/applications/firefox.desktop &&
	[ "$(stat -c %a /etc/firefox/policies)" = 700 ] && [ ! -e /var/lib/archminimal-browser ] &&
	[ ! -e /usr/local/lib/archminimal-browser ]; then
	echo "ok: refused; files, the policy folder's mode 700 and the live install untouched"
else cat /tmp/refused.log; bad "install did not refuse cleanly"; fi
# the administrator moves them away, as the message says, and opens the folder up again
mkdir -p /root/kept && mv /etc/firefox/policies/policies.json /usr/local/bin/firefox /usr/local/share/applications/firefox.desktop /root/kept/
chmod 755 /etc/firefox/policies

step "check.sh: an indented Exec that skips the wrapper is caught"
d=$(mktemp -d) && printf '[Desktop Entry]\n  Exec=/usr/lib/firefox/firefox %%u\n[Desktop Action new]\nExec=/usr/local/bin/firefox\n' >"$d/fx.desktop"
sed "s|^desktop=.*|desktop=$d/fx.desktop|" check.sh >"$d/check.sh"
out=$(bash "$d/check.sh" 2>/dev/null) # exits 1 (FAILs expected): output first, then grep (pipefail)
if grep -qF "FAIL  $d/fx.desktop missing or an Exec line skips the sandbox: /usr/lib/firefox/firefox" <<<"$out"; then
	echo "ok: caught"
else bad "an indented Exec skipping the wrapper passed check.sh"; fi

step "make lint"
make lint || bad "make lint"

step "make install (pacman's firefox line fails on Debian: expected)"
make install >/tmp/install.log 2>&1
if ! cmp -s sandbox/archminimal-browser /usr/local/bin/firefox; then
	cat /tmp/install.log; echo "TEST FAIL: make install did not install the wrapper; stopping"; exit 1
fi
# install ends with check.sh: its summary must be there (only the pacman line fails on Debian)
if ! grep -qx 'check: 1 FAIL' /tmp/install.log || grep FAIL /tmp/install.log | grep -v 'firefox not installed\|check: 1 FAIL'; then
	cat /tmp/install.log; bad "make install did not finish with only the pacman line failing"
fi

cat >/home/tester/session.sh <<'EOF'
export XDG_RUNTIME_DIR=/run/user/1000 ARCHMINIMAL_BROWSER_BIN=/usr/lib/firefox-esr/firefox-esr FIREFOX_DIR=/usr/lib/firefox-esr
mkdir -p ~/.ssh && echo secret >~/.ssh/id_test && export SECRET_API_KEY=leak
WLR_BACKENDS=headless WLR_LIBINPUT_NO_DEVICES=1 WLR_RENDERER=pixman sway -c /dev/null >/tmp/sway.log 2>&1 &
for _ in $(seq 50); do [ -S "$XDG_RUNTIME_DIR/wayland-1" ] && break; sleep 0.1; done
export WAYLAND_DISPLAY=wayland-1
case $1 in
check) cd /opt/archminimal/archminimal-browser && make check ;;
firefox) timeout 90 firefox --headless --screenshot "$HOME/Downloads/shot.png" https://example.org >/tmp/ff.log 2>&1
	[ -s "$HOME/Downloads/shot.png" ] ;;
outside) bash /usr/local/lib/archminimal-browser/selftest ;;
selftest) firefox --selftest ${PEER:+"$PEER"} ;;
downloads-home) mv ~/Downloads ~/Downloads.real && ln -s ~ ~/Downloads
	firefox --selftest; rc=$?; rm ~/Downloads && mv ~/Downloads.real ~/Downloads; exit $rc ;;
profile-alias) p=~/.local/share/archminimal-browser/mozilla; mv "$p" "$p.real" && mkdir -p ~/.config/mozilla && ln -s ~/.config/mozilla "$p"
	firefox --selftest; rc=$?; rm "$p" && mv "$p.real" "$p" && rmdir ~/.config/mozilla; exit $rc ;;
firefox-alias) mkdir -p ~/.mozilla && ln -s ~/.local/share/archminimal-browser/mozilla ~/.mozilla/firefox
	firefox --selftest; rc=$?; rm ~/.mozilla/firefox && rmdir ~/.mozilla; exit $rc ;;
remote) firefox https://example.org >/tmp/ff1.log 2>&1 &
	for _ in $(seq 60); do [ -S /run/user/1000/archminimal-browser-bus/bus ] && pgrep -f -- '-contentproc' >/dev/null && break; sleep 0.5; done
	sleep 5
	timeout 30 firefox --new-tab https://example.com >/tmp/ff2.log 2>&1; rc=$?
	parents=$(pgrep -af '^/usr/lib/firefox-esr/firefox-esr' | grep -vc -- '-contentproc' || true)
	echo "second start exit $rc, browser main processes: $parents"
	[ "$rc" -eq 0 ] && [ "$parents" -eq 1 ] ;;
esac
EOF
chown tester /home/tester/session.sh
# every step has a time limit: a hang is a failure, not a stuck test
as_tester() { timeout 150 su tester -c "dbus-run-session bash /home/tester/session.sh $1"; }

# shellcheck disable=SC2016 # ${0%:*} expands in the inner bash, on purpose
[ -n "${PEER:-}" ] && { step "the LAN neighbour $PEER is reachable from outside the sandbox (control)"
	if timeout 3 bash -c 'exec 3<>"/dev/tcp/${0%:*}/${0##*:}"' "$PEER"; then echo "ok: reachable outside"; else bad "control: $PEER not reachable even outside"; fi; }
sed -i "1i export PEER=${PEER:-}" /home/tester/session.sh

step "the install record is root's alone"
if [ "$(stat -c '%U %a' /var/lib/archminimal-browser/installed-files)" = "root 600" ]; then echo "ok: root 600"
else bad "installed-files is $(stat -c '%U %a' /var/lib/archminimal-browser/installed-files)"; fi

step "make check from the desktop session (only pacman's firefox line may fail)"
as_tester check | tee /tmp/check.log
grep FAIL /tmp/check.log | grep -v 'firefox not installed\|check: 1 FAIL' && bad "make check"
grep -q 'ok    sandbox selftest' /tmp/check.log || bad "selftest did not pass inside make check"

step "real Firefox loads a page inside the sandbox"
if as_tester firefox; then echo "ok: screenshot saved to ~/Downloads"; else bad "firefox in the sandbox"; fi

step "the selftest blocks the LAN neighbour (public subnet, so only the host-subnet rule stops it)"
out=$(as_tester selftest 2>&1)
if grep -q "ok    local network.*$PEER blocked" <<<"$out" && grep -q 'selftest: ok' <<<"$out"; then echo "ok: $PEER blocked inside"
else echo "$out"; bad "LAN neighbour not blocked"; fi

step "a second start hands its URL to the running browser over the private bus"
if as_tester remote; then echo "ok: one browser, URL handed over"; else bad "second start did not hand over"; fi

step "the selftest must FAIL outside the sandbox"
as_tester outside >/tmp/outside.log; rc=$?
n=$(sed -n 's/^selftest: \([0-9]*\) FAIL$/\1/p' /tmp/outside.log)
if [ "$rc" -eq 1 ] && [ "${n:-0}" -gt 0 ]; then echo "ok: $n holes found outside"
else cat /tmp/outside.log; bad "outside control: exit $rc, ${n:-no} summary (want exit 1 and holes found)"; fi

step "the selftest must FAIL with an allow-all seccomp filter"
lib=/usr/local/lib/archminimal-browser
cp "$lib/seccomp.bpf" /tmp/keep.bpf
python3 -I -c 'import seccomp,sys; seccomp.SyscallFilter(defaction=seccomp.ALLOW).export_bpf(open(sys.argv[1],"wb"))' "$lib/seccomp.bpf"
# output first, then grep: under pipefail the selftest's own (expected) exit 1 would fail the pipe
out=$(as_tester selftest 2>&1)
if grep -q 'FAIL  mount works' <<<"$out"; then echo "ok: missing filter caught"; else bad "missing filter not caught"; fi
cp /tmp/keep.bpf "$lib/seccomp.bpf"

step "the browser must not start if the network rules fail"
cp "$lib/net.nft" /tmp/keep.nft && echo 'not nftables' >"$lib/net.nft"
out=$(as_tester selftest 2>&1)
if grep -q 'network rules did not load' <<<"$out" && ! grep -q 'selftest: ok' <<<"$out"; then echo "ok: fails closed"; else bad "did not fail closed"; fi
cp /tmp/keep.nft "$lib/net.nft"

step "the profile persists: a second sandbox sees the first one's profile"
if [ -n "$(ls -A /home/tester/.local/share/archminimal-browser/mozilla 2>/dev/null)" ] &&
	ls /home/tester/.local/share/archminimal-browser/mozilla/firefox/*/prefs.js >/dev/null 2>&1; then
	echo "ok: profile in ~/.local/share/archminimal-browser/mozilla"
else bad "no profile was written to the sandbox's profile root"; fi
if [ -e /home/tester/.mozilla/firefox ] || [ -e /home/tester/.config/mozilla/firefox ]; then
	bad "the sandbox wrote to the real ~/.mozilla or ~/.config/mozilla"
else echo "ok: the real ~/.mozilla and ~/.config/mozilla stay untouched"; fi

step "a bind source that resolves to more than its folder stops the start"
out=$(as_tester downloads-home 2>&1)
if grep -q 'which would expose more than that folder; not starting' <<<"$out"; then echo "ok: ~/Downloads -> ~ refused"
else echo "$out"; bad "Downloads linked to home was not refused"; fi
out=$(as_tester profile-alias 2>&1)
if grep -q "overlaps the unsandboxed browser's profile" <<<"$out"; then echo "ok: profile -> ~/.config/mozilla refused"
else echo "$out"; bad "profile -> ~/.config/mozilla was not refused"; fi
out=$(as_tester firefox-alias 2>&1)
if grep -q "overlaps the unsandboxed browser's profile" <<<"$out"; then echo "ok: ~/.mozilla/firefox -> the sandbox's profile refused"
else echo "$out"; bad "the normal profile's firefox folder linked to the sandbox's profile was not refused"; fi

step "VPN peers, other gateways and VPN routes are blocked; the internet and overlaps are fine"
dev=$(ip -4 route show default | awk '{print $5; exit}')
gw=$(ip -4 route show default | awk '{print $3; exit}')
# A point-to-point address whose /26 is the peer's; an overlapping /32; an onlink gateway; an
# interface named "peer" (the text output would mistake it for the keyword) carrying a VPN's
# route to a public network; a full-tunnel VPN's 0.0.0.0/1 and a wide 64.0.0.0/4 in its own
# table, whose default (via 198.18.9.9) is not the one the kernel uses; a route through that
# gateway; a route through the normal gateway, and one to the same gateway address on the VPN's
# device (another way, so blocked); a route through a nexthop object; and 10,000
# separate VPN prefixes, too many for one environment variable.
if ! { ip addr add 198.51.100.1 peer 198.51.100.64/26 dev "$dev" && ip addr add 203.0.113.99/32 dev "$dev" &&
	ip route add 192.0.2.0/24 via 198.18.5.5 dev "$dev" onlink &&
	ip link add peer type dummy && ip addr add 192.0.2.200/32 dev peer && ip link set peer up &&
	ip route add 100.200.0.0/16 dev peer && ip route add 0.0.0.0/1 dev peer table 100 &&
	ip route add 64.0.0.0/4 dev peer table 100 && ip route add default via 198.18.9.9 dev "$dev" onlink table 100 &&
	ip route add 100.203.0.0/16 via 198.18.9.9 dev "$dev" onlink && ip route add 100.201.0.0/16 via "$gw" &&
	ip route add 100.205.0.0/16 via "$gw" dev peer onlink &&
	ip nexthop add id 77 via 198.18.77.7 dev "$dev" onlink && ip route add 100.202.0.0/16 nhid 77 &&
	for i in $(seq 0 9999); do echo "route add 100.204.$((i / 128)).$((i % 128 * 2))/32 dev peer table 101"; done | ip -batch -; }; then
	bad "could not set up the test addresses"
fi
out=$(as_tester selftest 2>&1)
blocked=$(grep '^blocked local subnets:' <<<"$out")
echo "${blocked:0:400} ... ($(wc -w <<<"$blocked") words)"
# Covered, not spelled: neighbours get merged (100.202/16 + 100.203/16 -> 100.202/15).
verified=1
missing=$(python3 -I -c '
import ipaddress, sys
blocked = [ipaddress.ip_network(s) for s in sys.stdin.read().split()[3:]]
want = "198.51.100.1/32 198.51.100.64/26 198.18.5.5/32 192.0.2.0/24 100.200.0.0/16 198.18.77.7/32 100.202.0.0/16 100.203.0.0/16 64.0.0.0/4 100.204.78.30/32 100.205.0.0/16"
opened = "198.51.100.33/32 0.0.0.0/1 100.201.0.0/16 1.1.1.1/32"  # .33: the local /26 would wrongly hold it
out = [w for w in want.split() if not any(ipaddress.ip_network(w).subnet_of(b) for b in blocked)]
# open = not blocked as a whole (0.0.0.0/1 holds blocked networks like 64.0.0.0/4, by design)
out += ["(not %s)" % o for o in opened.split() if any(ipaddress.ip_network(o).subnet_of(b) for b in blocked)]
print(" ".join(out))' <<<"$blocked") || verified=  # a crash would leave missing empty
if [ -n "$verified" ] && [ -z "$missing" ] && grep -q 'selftest: ok' <<<"$out"; then echo "ok: all blocked, the internet and the normal gateway's routes not"
else echo "$out"; bad "local networks wrong: ${missing:-selftest did not pass}"; fi
ip route del 100.202.0.0/16; ip nexthop del id 77; ip route del 100.201.0.0/16; ip route del 192.0.2.0/24
ip route del 100.203.0.0/16; ip route del 100.205.0.0/16; ip route flush table 100; ip route flush table 101
ip addr del 198.51.100.1 peer 198.51.100.64/26 dev "$dev"; ip addr del 203.0.113.99/32 dev "$dev"
ip link del peer

step "the browser must not start without its list of local subnets"
out=$(timeout 60 su tester -c 'ARCHMINIMAL_LOCAL4_FILE=/dev/null pasta --config-net --quiet --ipv4-only -- /usr/local/lib/archminimal-browser/inside' 2>&1)
if grep -q 'no local subnets given; not starting' <<<"$out"; then echo "ok: fails closed"; else echo "$out"; bad "started without local subnets"; fi
printf '203.0.113.0/24\nnot-a-subnet\n' >/tmp/bad-local4 && chmod 644 /tmp/bad-local4
out=$(timeout 60 su tester -c 'ARCHMINIMAL_LOCAL4_FILE=/tmp/bad-local4 pasta --config-net --quiet --ipv4-only -- /usr/local/lib/archminimal-browser/inside' 2>&1)
if grep -q 'could not block the local subnets (2); not starting' <<<"$out"; then echo "ok: a bad subnet fails closed"
else echo "$out"; bad "started with a bad subnet"; fi

step "ADR 0003: Firefox itself reports the JIT and WebAssembly off and locked"
if timeout 120 su tester -c 'python3 -I /src/test/jit-probe /usr/lib/firefox-esr/firefox-esr'; then echo "ok: JIT and WebAssembly off, locked"
else bad "JIT or WebAssembly not off and locked"; fi

installed_ok() { # LOG: install reached its check, and only the pacman line failed
	grep -qx 'check: 1 FAIL' "$1" && ! grep FAIL "$1" | grep -qv 'firefox not installed\|check: 1 FAIL'
}
ours=(/usr/local/bin/firefox /usr/local/lib/archminimal-browser /usr/local/share/applications/firefox.desktop /etc/firefox
	/var/lib/archminimal-browser "$FIREFOX_DIR/archminimal.cfg" "$FIREFOX_DIR/defaults/pref/archminimal-autoconfig.js")

step "a reinstall goes through"
make install >/tmp/reinstall.log 2>&1
if installed_ok /tmp/reinstall.log; then echo "ok: reinstalled"; else cat /tmp/reinstall.log; bad "reinstall did not finish"; fi

step "a folder where a recorded file goes is refused (install would write into it), nothing changed"
mv /usr/local/share/applications/firefox.desktop /tmp/ours.desktop && mkdir /usr/local/share/applications/firefox.desktop
out=$(make install 2>&1)
if grep -q 'not installed by archminimal-browser, so not overwritten: /usr/local/share/applications/firefox.desktop' <<<"$out" &&
	[ -z "$(ls -A /usr/local/share/applications/firefox.desktop)" ]; then echo "ok: refused, the folder is empty"
else echo "$out"; bad "a folder at a recorded file's place was not refused"; fi
rmdir /usr/local/share/applications/firefox.desktop && mv /tmp/ours.desktop /usr/local/share/applications/firefox.desktop

step "make uninstall leaves nothing behind, and nothing of the administrator's was touched"
make uninstall >/dev/null 2>&1
left=$(ls -d "${ours[@]}" 2>/dev/null)
if [ -z "$left" ]; then echo "ok: all removed"; else bad "left behind: $left"; fi
if cmp -s /tmp/admin-firefox /root/kept/firefox && cmp -s /tmp/admin-policies.json /root/kept/policies.json; then echo "ok: the moved files are as they were"
else bad "the administrator's moved files changed"; fi

step "an install from before installed-files (cdde946) is recognised as ours"
g() { git -C "$repo" -c safe.directory='*' "$@"; }
old_install() {
	mkdir -p /etc/firefox/policies /usr/local/share/applications /usr/local/lib/archminimal-browser
	g show cdde946:sandbox/archminimal-browser >/usr/local/bin/firefox && chmod 755 /usr/local/bin/firefox
	g show cdde946:etc/firefox/policies/policies.json >/etc/firefox/policies/policies.json
	g show cdde946:autoconfig/archminimal.cfg >"$FIREFOX_DIR/archminimal.cfg"
	g show cdde946:autoconfig/archminimal-autoconfig.js >"$FIREFOX_DIR/defaults/pref/archminimal-autoconfig.js"
	sed 's|^Exec=[^ ]*firefox|Exec=/usr/local/bin/firefox|' /usr/share/applications/firefox.desktop >/usr/local/share/applications/firefox.desktop
}
g rev-parse -q --verify 'cdde946^{commit}' >/dev/null ||
	bad "no git history for cdde946 in /src (run from a normal clone, not a git worktree)"
old_install
make install >/tmp/legacy.log 2>&1
if installed_ok /tmp/legacy.log; then echo "ok: taken over by install"; else cat /tmp/legacy.log; bad "install refused the older install"; fi
make uninstall >/dev/null 2>&1
old_install
make uninstall >/dev/null 2>&1
left=$(ls -d "${ours[@]}" 2>/dev/null)
if [ -z "$left" ]; then echo "ok: an older install is removed by uninstall too"; else bad "older install left behind: $left"; fi

if ((fails)); then printf '\ncontainer test: %s FAIL\n' "$fails"; exit 1; fi
printf '\ncontainer test: ok\n'
