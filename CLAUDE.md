# archminimal-browser

Hardened Firefox for the archminimal Arch Linux ARM (aarch64) VM. Decisions: `docs/adr/`.

## Commands
- `make lint`: `policies.json` against Firefox's own schema (`bin/lint-policies`), shellcheck. No root,
  runs on the Mac; CI runs it.
- `make check`: `check.sh` against the live system (Arch). Exit 1 on any FAIL. From the desktop
  without sudo it also runs `firefox --selftest`; under sudo that part is skipped.
- `make deps`, `sudo make install`, `sudo make uninstall`.
- `make test-container` (Mac, Docker/OrbStack): the whole sandbox in a Linux container.
- Real test only on the VM: restart Firefox, `about:policies` shows every policy Active and no Errors tab.

## Layout
- `etc/firefox/policies/policies.json`: the only config, installed root:root 0644 to the same path.
- `schema/policies-schema-<version>.json`: Firefox's policy schema, copied from the source tree at the
  release tag (`browser/components/enterprisepolicies/schemas/policies-schema.json`); lint reads it.
- `bin/lint-policies`: schema check (unknown policies or keys, types, enum values).
- `autoconfig/`: JIT and WebAssembly locked off (ADR 0003), installed into `$(FIREFOX_DIR)` (default
  `/usr/lib/firefox`); `bin/lint-autoconfig` allows only `lockPref("javascript.options.*", false)` there;
  `test/jit-probe` asks a real Firefox over Marionette.
- `bin/claim`: install stops if a file it would write outside `$(LIB)` exists and isn't ours (not in
  `/var/lib/archminimal-browser/installed-files`, root 600, and not identical to any git version of its
  source), or is a folder or link; paths must be absolute. Each file is recorded right after it is
  installed (`install -T`); uninstall removes those and any other verifiably ours. Nothing is ever
  moved aside. Order: policy and autoconfig first, then the wrapper, so no browser starts unlocked.
  As root, `bin/claim` runs git locked to this repo (no global config, nothing that runs a program).
  A new installed file outside `$(LIB)` goes into `CLAIMS` in the Makefile as a quoted `'DST=SRC'`,
  plus its own `install -T … && bin/claim record`. The new sandbox is built in
  `$(LIB).new` and swapped in with its wrapper only after the claim check; `$(LIB)`, `.new` and
  `.old` are this project's own names. Existing folders keep their mode (only missing ones are made).
- `check.sh`: policy and sandbox installed, identical, root-owned; users can reach the launcher and
  wrapper; `firefox` resolves to the wrapper.
- `sandbox/`: the strict sandbox (ADR 0002). `archminimal-browser` (→ `/usr/local/bin/firefox`) starts
  the browsers' private D-Bus (`bus.conf`) and pasta; `inside` loads `net.nft`, then `wl-sandbox-socket` gets a security-context
  Wayland socket and execs bwrap; `selftest` probes the walls from inside; `gen-seccomp` and
  `gen-wayland-bindings` run at install (→ `/usr/local/lib/archminimal-browser/`).
- `docs/adr/`: decision records (`NNNN-*.adr`, index `README.md`).

## Conventions
- Root runs code only from a root-owned checkout (archminimal-setup ADR-0013): as root every target stops
  on a checkout (or a folder above it) anyone else could change, or that has a symlink; a target that calls
  `sudo` as the user goes into `SUDO_TARGETS`. CI runs as a normal user, so it isn't affected.
- Firefox comes from the official, signed Arch Linux ARM package only; nothing installed from outside pacman
  without an ADR.
- Pairs with `archminimal-security` (system DNS over TLS, firewall, user namespaces kept on for Firefox's
  sandbox) and `archminimal-hypr` (Super + B opens the browser).
- Sandbox changes: `make test-container` on the Mac before the VM (`test/Dockerfile`, Debian trixie
  arm64, headless Sway, firefox-esr; `test/run.sh`): lint, install, check with the selftest, Firefox
  loading a page, and the selftest must catch holes (outside the sandbox, allow-all filter, broken
  firewall rules must stop the start). Only pacman's `firefox not installed` line fails there.
- The profile root is bound at both `~/.mozilla` and `~/.config/mozilla`: Firefox picks the XDG one
  when the legacy one has no `firefox/`; bind only one and the profile silently lives in the tmpfs.
- Inside the sandbox `PATH` is `/usr/bin` and `/etc` is a short list: a tool that is a symlink into
  `/etc` (Debian's `awk`) is missing there.
- Never edit a Firefox profile (`prefs.js`, `user.js`): everything goes through the locked policy (ADR 0001),
  or autoconfig for what the policy can't set (ADR 0003: its `Preferences` allow-list has no `javascript.`).
- A new policy must pass `make lint`; when Arch ships a new Firefox major, refresh the schema copy and
  `SCHEMA` in the Makefile, then lint again.
- Changes go through `github-flow` (squash only). The repo is private on the free plan, so `main` has no
  ruleset: nothing enforces PR-only, only the workflow does.
