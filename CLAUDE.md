# archminimal-browser

Hardened Firefox for the archminimal Arch Linux ARM (aarch64) VM. Decisions: `docs/adr/` (none accepted yet).

## Commands
None yet: the design (ADR 0001) is awaiting approval.

## Layout
- `docs/adr/`: decision records (`NNNN-*.adr`, index `README.md`).

## Conventions
- Firefox comes from the official, signed Arch Linux ARM package only; nothing installed from outside pacman
  without an ADR.
- Pairs with `archminimal-security` (system DNS over TLS, firewall, user namespaces kept on for Firefox's
  sandbox) and `archminimal-hypr` (Super + B opens the browser).
- Changes go through `github-flow` (squash only).
