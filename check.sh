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

if [ "$fails" -eq 0 ]; then echo "check: ok"; else echo "check: $fails FAIL"; exit 1; fi
