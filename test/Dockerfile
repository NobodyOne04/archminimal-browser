# Linux test bed for the sandbox (ADR 0002): `make test-container` on the Mac (Docker or OrbStack).
# Debian, not Arch: there is no official Arch Linux ARM image. Same tools, slightly older versions;
# firefox-esr stands in for Arch's firefox.
FROM debian:trixie
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    bubblewrap passt nftables python3 python3-seccomp python3-pywayland python3-cffi-backend \
    wayland-protocols sway wayland-utils xdg-dbus-proxy dbus dbus-daemon firefox-esr \
    fonts-dejavu-core ca-certificates iproute2 shellcheck make procps util-linux \
    && rm -rf /var/lib/apt/lists/*
RUN useradd -m -u 1000 tester && install -d -o tester -m 0700 /run/user/1000
