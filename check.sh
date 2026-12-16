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

# Anyone who can write the file or a folder above it can rewrite the policy. Firefox runs as
# the user: it must still get through the folders (x) and read the file (r), or it has no policy.
for p in /etc /etc/firefox /etc/firefox/policies "$installed"; do
	[ -e "$p" ] || continue
	read -r owner mode < <(stat -c '%U:%G %a' "$p")
	if [ -d "$p" ]; then need=1; else need=4; fi
	if [ "$owner" = root:root ] && [ $((8#$mode & 8#022)) -eq 0 ] && [ $((8#$mode & need)) -ne 0 ]; then ok "$p $owner $mode"
	else fail "$p is $owner $mode (want root:root, not group/other writable, readable by Firefox)"; fi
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
# The filter is generated at install: compare it with a fresh one, so a stale or weakened
# filter fails like any other file that differs from the repo.
fresh=$(mktemp) && trap 'rm -f "$fresh"' EXIT
if python3 -I sandbox/gen-seccomp "$fresh" >/dev/null 2>&1 && cmp -s "$fresh" "$lib/seccomp.bpf"; then ok "$lib/seccomp.bpf matches sandbox/gen-seccomp"
else fail "$lib/seccomp.bpf missing or differs from sandbox/gen-seccomp (sudo make install)"; fi
if [ -f "$lib/protocols/security_context_v1/__init__.py" ]; then ok "Wayland bindings generated"
else fail "Wayland bindings missing (sudo make install)"; fi
# The wrapper decides what the browser sees: nobody but root may change it or its helpers.
if [ -e "$lib" ]; then
	loose=$(find "$wrapper" "$lib" \( ! -user root -o -perm /022 \) -printf '%p ' 2>/dev/null)
	if [ -n "$loose" ]; then fail "not root-owned or writable by others: $loose"; else ok "wrapper and $lib root-owned, not writable by others"; fi
fi

desktop=/usr/local/share/applications/firefox.desktop
# Every Exec's program must be exactly the wrapper, and there must be at least one; desktop
# entries allow spaces around `=`.
nexec=0 badexec=
while IFS= read -r line || [[ -n $line ]]; do # the last line may have no newline
	[[ $line =~ ^[[:space:]]*Exec[[:space:]]*= ]] || continue # parsers allow spaces before the key
	read -r prog _ <<<"${line#*=}"
	nexec=$((nexec + 1))
	[[ $prog == "$wrapper" ]] || badexec+="${prog:-(empty)} "
done < <(cat "$desktop" 2>/dev/null)
if [ "$nexec" -gt 0 ] && [ -z "$badexec" ]; then ok "$desktop starts the sandbox ($nexec Exec lines)"
else fail "$desktop missing or an Exec line skips the sandbox: ${badexec:-no Exec line} (sudo make install)"; fi
# Root reads them either way: a launcher users can't reach leaves them Arch's unsandboxed one.
for f in "$desktop:004" "$wrapper:005"; do # others need read (o+r), the wrapper also run (o+x)
	path=${f%:*} mode=${f##*:} blocked=
	if [ -e "$path" ] && [ -z "$(find "$path" -maxdepth 0 -perm "-$mode")" ]; then blocked=$path; fi
	p=$path
	while [ -z "$blocked" ] && [ "$p" != / ]; do # every folder above it: others need o+x
		p=$(dirname -- "$p")
		if [ -e "$p" ] && [ -z "$(find "$p" -maxdepth 0 -perm -001)" ]; then blocked=$p; fi
	done
	if [ -z "$blocked" ]; then ok "users can reach $path"
	else fail "users can't reach $path: $blocked is closed to others (open it yourself: install keeps existing modes)"; fi
done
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
