# Changelog

## Unreleased

### Changed
- The repo is public, and `main` is protected (PR-only, squash-only)

### Fixed
- The root-owned checkout guard no longer lets through a makefile from outside the checkout whose path has a space (`make -f`)
- Codex review: bind sources resolved first, VPN peers and gateways blocked, overlaps merged, install refuses files it didn't install, explicit modes, speculative connections off, stricter checks and lint
- Sandbox: the machine's own subnets are read on the host (all interfaces) and checked; no list or a bad one stops the start
- Sandbox: a private D-Bus instead of the filtered session bus, its own profile root (bound where Firefox looks, so it persists), IPv4 only and the host's own subnets blocked

### Added
- JavaScript without the JIT compilers and WebAssembly, locked through autoconfig, with lint and a probe of the real browser
- Strict sandbox around Firefox: only profile and Downloads, internet without the LAN, sandboxed Wayland, no sound, seccomp, and a selftest
- Hardened Firefox through one locked policy file, with schema lint and a live check

### Changed
- Every target run as root, and `make deps`, stop on a checkout anyone but root could change (archminimal-setup ADR-0013); the container test installs from a root-owned copy
