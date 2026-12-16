# archminimal-browser

Hardened Firefox for the archminimal Arch Linux ARM desktop: the signed Arch package, configured only
through one root-owned, locked policy file ([ADR 0001](docs/adr/0001-hardened-firefox-through-locked-policies.adr)),
and run in a strict sandbox ([ADR 0002](docs/adr/0002-firefox-runs-in-a-strict-sandbox.adr)). Your profile
is never edited.

## Use

```
make deps            # firefox and the sandbox tools from the official repos
sudo make install    # lint, policy, sandbox; `firefox` becomes the sandboxed wrapper
make check           # from the desktop, no sudo: files, ownership, and the sandbox selftest
firefox --selftest   # probe every wall of the sandbox
sudo make uninstall  # remove it all; plain Firefox with its defaults from the next start
```

Quit Firefox fully, start it again, then open `about:policies`: every policy should be Active, with no
Errors tab.

## What the policy does

| Area | Setting |
|---|---|
| Mozilla data | no telemetry, studies, Pocket, sponsored or "what's new" content, no Firefox Suggest |
| Connections | HTTPS-only (locked); Firefox's own DNS over HTTPS off, so the system's DNS over TLS applies; no prefetch or speculative connections; no search suggestions |
| Tracking | strict tracking protection (locked); third-party cookies partitioned, trackers rejected |
| On close | cookies, site data, cache, sessions and form data cleared; history and downloads kept; cookie exceptions (Settings → Privacy → Manage Exceptions → Allow) stay logged in |
| Saved data | no password manager, form history or address/card autofill |
| WebRTC | no local IP addresses exposed |
| Extensions | only uBlock Origin, force-installed from addons.mozilla.org; everything else blocked |
| Kept on | Safe Browsing (malware and phishing lists, hashed lookups) |

A site without HTTPS asks once and can be allowed for the session. To add an extension, add its id to
`ExtensionSettings` in `etc/firefox/policies/policies.json`, then `make lint` and `sudo make install`.

`sudo make install` never overwrites a policy, `firefox` wrapper, desktop entry or autoconfig file it
didn't install: it names the file and stops before changing anything; move it away and run it again.
`sudo make uninstall` removes only what install put there.

## JavaScript without the JIT

[ADR 0003](docs/adr/0003-javascript-without-jit-and-webassembly.adr): the JIT compilers and
WebAssembly are off and locked (Firefox's autoconfig: `archminimal.cfg` and
`defaults/pref/archminimal-autoconfig.js` in `/usr/lib/firefox`, root-owned; the policy can't set these).
Most browser exploits start there. JavaScript still runs, in the interpreters: heavy web apps are 2-5x
slower, and WebAssembly sites (Figma, browser games, some editors) don't work. It applies to the
unsandboxed escape hatch too.

## The sandbox

`/usr/local/bin/firefox` (so `firefox`, `Super + B` and links) starts Firefox inside bubblewrap. A page
that takes over the whole browser still finds:

| Wall | Inside the sandbox |
|---|---|
| Files | only its own profile (`~/.local/share/archminimal-browser/mozilla`, seen inside as `~/.mozilla` and `~/.config/mozilla`) and `~/Downloads` (if either is a link to home, above it or to the normal profile, the browser refuses to start); the rest of home is an empty, throwaway folder; system files read-only; no `/opt`, `/var`, `/boot` |
| Environment | no variables from your shell (API keys stay out), a one-user `/etc/passwd`, a random machine id |
| Network | internet only, IPv4, through pasta; the local network (private ranges and the host's own subnets), the gateway, the host and link-local addresses are rejected; DNS goes to the system resolver |
| Display | a sandboxed Wayland socket: no screen capture, clipboard managers, virtual keyboard or mouse, window lists |
| Sound, camera, GPU | none |
| D-Bus | a private bus shared only by sandboxed browsers (a second start hands the link to the running one); nothing on it can be started |
| Kernel | a seccomp filter: no ptrace, bpf, io_uring, keyrings, mounting, module loading, terminal injection, …; Firefox's own sandbox still runs inside |

What doesn't work in it: sound, video calls, screen sharing, printing, USB security keys, password-manager
browser links, uploads from outside `~/Downloads`, LAN or `localhost` sites. For those, one-off and
unsandboxed: `/usr/lib/firefox/firefox`. That one uses the normal `~/.mozilla`, a separate profile: the
sandbox's logins and cookies aren't there, and nothing the sandbox wrote can reach it.

`firefox --selftest 192.168.64.1:22` also checks that the given services (the Mac host, a router) are
unreachable from inside.
