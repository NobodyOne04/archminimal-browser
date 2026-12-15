#!/usr/bin/env bash
# Verifies the live system against the repo (ADR 0001). Exit 1 on any FAIL.
set -uo pipefail
cd "$(dirname "$0")" || exit 1

installed=/etc/firefox/policies/policies.json
fails=0
ok()   { printf '  ok    %s\n' "$1"; }
fail() { printf '  FAIL  %s\n' "$1"; fails=$((fails + 1)); }

if pacman -Q firefox >/dev/null 2>&1; then ok "firefox $(pacman -Q firefox | cut -d' ' -f2) from pacman"
else fail "firefox not installed (make deps)"; fi

if [ ! -f "$installed" ]; then fail "$installed missing (sudo make install)"
elif cmp -s etc/firefox/policies/policies.json "$installed"; then ok "$installed matches the repo"
else fail "$installed differs from the repo (sudo make install)"; fi

# Anyone who can write the file or a folder above it can rewrite the policy.
for p in /etc /etc/firefox /etc/firefox/policies "$installed"; do
	[ -e "$p" ] || continue
	read -r owner mode < <(stat -c '%U:%G %a' "$p")
	if [ "$owner" = root:root ] && [ $((8#$mode & 8#022)) -eq 0 ]; then ok "$p $owner $mode"
	else fail "$p is $owner $mode (want root:root, not group/other writable)"; fi
done

# A policies.json in Firefox's own folder would be read instead of ours.
dist=/usr/lib/firefox/distribution/policies.json
if [ -e "$dist" ]; then fail "$dist exists and overrides $installed"; else ok "no $dist"; fi

# JavaScript without the JIT (ADR 0003): autoconfig in Firefox's own folder.
ff=${FIREFOX_DIR:-/usr/lib/firefox}
for pair in "autoconfig/archminimal-autoconfig.js:$ff/defaults/pref/archminimal-autoconfig.js" \
	"autoconfig/archminimal.cfg:$ff/archminimal.cfg"; do
	src=${pair%%:*} dst=${pair#*:}
	if ! cmp -s "$src" "$dst"; then fail "$dst missing or differs (sudo make install)"; continue; fi
	read -r owner mode < <(stat -c '%U:%G %a' "$dst")
	if [ "$owner" = root:root ] && [ $((8#$mode & 8#022)) -eq 0 ]; then ok "$dst matches the repo, $owner $mode"
	else fail "$dst is $owner $mode (want root:root, not group/other writable)"; fi
done

# Sandbox (ADR 0002).
lib=/usr/local/lib/archminimal-browser
wrapper=/usr/local/bin/firefox
missing=()
for c in bwrap pasta nft dbus-daemon dbus-send ip; do command -v "$c" >/dev/null || missing+=("$c"); done
python3 -I -c 'import seccomp, pywayland' 2>/dev/null || missing+=(python-libseccomp/python-pywayland)
if ((${#missing[@]})); then fail "sandbox tools missing: ${missing[*]} (make deps)"; else ok "sandbox tools installed"; fi

for pair in "sandbox/archminimal-browser:$wrapper" "sandbox/inside:$lib/inside" "sandbox/selftest:$lib/selftest" \
	"sandbox/wl-sandbox-socket:$lib/wl-sandbox-socket" "sandbox/net.nft:$lib/net.nft" "sandbox/bus.conf:$lib/bus.conf"; do
	src=${pair%%:*} dst=${pair#*:}
	if cmp -s "$src" "$dst"; then ok "$dst matches the repo"; else fail "$dst missing or differs (sudo make install)"; fi
done
if [ -s "$lib/seccomp.bpf" ] && [ -f "$lib/protocols/security_context_v1/__init__.py" ]; then ok "seccomp filter and Wayland bindings generated"
else fail "seccomp filter or Wayland bindings missing (sudo make install)"; fi
# The wrapper decides what the browser sees: nobody but root may change it or its helpers.
if [ -e "$lib" ]; then
	loose=$(find "$wrapper" "$lib" \( ! -user root -o -perm /022 \) -printf '%p ' 2>/dev/null)
	if [ -n "$loose" ]; then fail "not root-owned or writable by others: $loose"; else ok "wrapper and $lib root-owned, not writable by others"; fi
fi

desktop=/usr/local/share/applications/firefox.desktop
if [ -f "$desktop" ] && ! grep '^Exec=' "$desktop" | grep -qv "^Exec=$wrapper"; then ok "$desktop starts the sandbox"
else fail "$desktop missing or an Exec line skips the sandbox (sudo make install)"; fi
found=$(env -i HOME="$HOME" bash -lc 'command -v firefox' 2>/dev/null)
if [ "$found" = "$wrapper" ]; then ok "\`firefox\` in a login shell is the sandbox wrapper"
else fail "\`firefox\` in a login shell is ${found:-not found}, not $wrapper (PATH order)"; fi

# The walls themselves: needs the desktop session (Wayland), so not under sudo.
if [ "$(id -u)" -ne 0 ] && [ -n "${WAYLAND_DISPLAY:-}" ] && [ -x "$wrapper" ]; then
	if "$wrapper" --selftest; then ok "sandbox selftest"; else fail "sandbox selftest (see above)"; fi
else
	printf '  skip  %s\n' "sandbox selftest: run \`make check\` (no sudo) from the desktop"
fi

if [ "$fails" -eq 0 ]; then echo "check: ok"; else echo "check: $fails FAIL"; exit 1; fi
