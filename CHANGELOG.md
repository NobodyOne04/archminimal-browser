# Changelog

## Unreleased

### Fixed
- Sandbox: a private D-Bus instead of the filtered session bus, its own profile root (bound where Firefox looks, so it persists), IPv4 only and the host's own subnets blocked

### Added
- Strict sandbox around Firefox: only profile and Downloads, internet without the LAN, sandboxed Wayland, no sound, seccomp, and a selftest
- Hardened Firefox through one locked policy file, with schema lint and a live check
