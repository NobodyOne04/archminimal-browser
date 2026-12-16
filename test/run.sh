#!/usr/bin/env bash
# Runs in the test container as root (see test/Dockerfile): lint, install, check from a headless
# Sway session, real Firefox in the sandbox, then the selftest must catch real holes.
set -uo pipefail
fails=0
step() { printf '\n=== %s\n' "$1"; }
bad()  { echo "TEST FAIL: $1"; fails=$((fails + 1)); }

cp -r /src /home/tester/repo && chown -R tester /home/tester/repo && cd /home/tester/repo || exit 1
export FIREFOX_DIR=/usr/lib/firefox-esr # Debian's Firefox folder (Arch: /usr/lib/firefox)
# Debian's entry is firefox-esr.desktop; install expects Arch's name.
sed 's|firefox-esr|firefox|g' /usr/share/applications/firefox-esr.desktop >/usr/share/applications/firefox.desktop

step "make lint"
make lint || bad "make lint"

step "make install (pacman's firefox line fails on Debian: expected)"
make install >/tmp/install.log 2>&1
if [ ! -x /usr/local/bin/firefox ]; then
	cat /tmp/install.log; echo "TEST FAIL: make install did not install the wrapper; stopping"; exit 1
fi
if grep FAIL /tmp/install.log | grep -v 'firefox not installed\|check: 1 FAIL'; then bad "make install check"; fi

cat >/home/tester/session.sh <<'EOF'
export XDG_RUNTIME_DIR=/run/user/1000 ARCHMINIMAL_BROWSER_BIN=/usr/lib/firefox-esr/firefox-esr FIREFOX_DIR=/usr/lib/firefox-esr
mkdir -p ~/.ssh && echo secret >~/.ssh/id_test && export SECRET_API_KEY=leak
WLR_BACKENDS=headless WLR_LIBINPUT_NO_DEVICES=1 WLR_RENDERER=pixman sway -c /dev/null >/tmp/sway.log 2>&1 &
for _ in $(seq 50); do [ -S "$XDG_RUNTIME_DIR/wayland-1" ] && break; sleep 0.1; done
export WAYLAND_DISPLAY=wayland-1
case $1 in
check) cd ~/repo && make check ;;
firefox) timeout 90 firefox --headless --screenshot "$HOME/Downloads/shot.png" https://example.org >/tmp/ff.log 2>&1
	[ -s "$HOME/Downloads/shot.png" ] ;;
outside) bash /usr/local/lib/archminimal-browser/selftest ;;
selftest) firefox --selftest ${PEER:+"$PEER"} ;;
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
if as_tester outside >/tmp/outside.log; then bad "selftest passed outside the sandbox"
else echo "ok: $(grep -c FAIL /tmp/outside.log) holes found outside"; fi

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

step "the browser must not start without its list of local subnets"
out=$(timeout 60 su tester -c 'ARCHMINIMAL_LOCAL4= pasta --config-net --quiet --ipv4-only -- /usr/local/lib/archminimal-browser/inside' 2>&1)
if grep -q 'no local subnets given; not starting' <<<"$out"; then echo "ok: fails closed"; else echo "$out"; bad "started without local subnets"; fi
out=$(timeout 60 su tester -c 'ARCHMINIMAL_LOCAL4=not-a-subnet pasta --config-net --quiet --ipv4-only -- /usr/local/lib/archminimal-browser/inside' 2>&1)
if grep -q 'could not block the local subnet not-a-subnet; not starting' <<<"$out"; then echo "ok: a bad subnet fails closed"
else echo "$out"; bad "started with a bad subnet"; fi

step "ADR 0003: Firefox itself reports the JIT and WebAssembly off and locked"
if timeout 120 su tester -c 'python3 -I /src/test/jit-probe /usr/lib/firefox-esr/firefox-esr'; then echo "ok: JIT and WebAssembly off, locked"
else bad "JIT or WebAssembly not off and locked"; fi

step "make uninstall leaves nothing behind"
make uninstall >/dev/null 2>&1
left=$(ls -d /usr/local/bin/firefox /usr/local/lib/archminimal-browser /usr/local/share/applications/firefox.desktop /etc/firefox \
	"$FIREFOX_DIR/archminimal.cfg" "$FIREFOX_DIR/defaults/pref/archminimal-autoconfig.js" 2>/dev/null)
if [ -z "$left" ]; then echo "ok: all removed"; else bad "left behind: $left"; fi

if ((fails)); then printf '\ncontainer test: %s FAIL\n' "$fails"; exit 1; fi
printf '\ncontainer test: ok\n'
