# archminimal-browser

Hardened Firefox for the archminimal Arch Linux ARM desktop: the signed Arch package, configured only
through one root-owned, locked policy file. Your profile is never edited. Decision: [ADR 0001](docs/adr/0001-hardened-firefox-through-locked-policies.adr).

## Use

```
make deps            # firefox from the official repos
sudo make install    # lint, copy the policy, check
make check           # installed, identical, root-owned
sudo make uninstall  # remove it; Firefox defaults return on next start
```

Then restart Firefox and open `about:policies`: every policy should be Active, with no Errors tab.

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
