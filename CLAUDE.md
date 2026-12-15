# archminimal-browser

Hardened Firefox for the archminimal Arch Linux ARM (aarch64) VM. Decisions: `docs/adr/`.

## Commands
- `make lint`: `policies.json` against Firefox's own schema (`bin/lint-policies`), shellcheck. No root,
  runs on the Mac; CI runs it.
- `make check`: `check.sh` against the live system (Arch). Exit 1 on any FAIL.
- `make deps`, `sudo make install`, `sudo make uninstall`.
- Real test only on the VM: restart Firefox, `about:policies` shows every policy Active and no Errors tab.

## Layout
- `etc/firefox/policies/policies.json`: the only config, installed root:root 0644 to the same path.
- `schema/policies-schema-<version>.json`: Firefox's policy schema, copied from the source tree at the
  release tag (`browser/components/enterprisepolicies/schemas/policies-schema.json`); lint reads it.
- `bin/lint-policies`: schema check (unknown policies or keys, types, enum values).
- `check.sh`: installed, identical, root-owned, no `distribution/policies.json` overriding it.
- `docs/adr/`: decision records (`NNNN-*.adr`, index `README.md`).

## Conventions
- Firefox comes from the official, signed Arch Linux ARM package only; nothing installed from outside pacman
  without an ADR.
- Pairs with `archminimal-security` (system DNS over TLS, firewall, user namespaces kept on for Firefox's
  sandbox) and `archminimal-hypr` (Super + B opens the browser).
- Never edit a Firefox profile (`prefs.js`, `user.js`): everything goes through the locked policy (ADR 0001).
- A new policy must pass `make lint`; when Arch ships a new Firefox major, refresh the schema copy and
  `SCHEMA` in the Makefile, then lint again.
- Changes go through `github-flow` (squash only). The repo is private on the free plan, so `main` has no
  ruleset: nothing enforces PR-only, only the workflow does.
