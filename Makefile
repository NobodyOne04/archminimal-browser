# archminimal-browser — run `make help`.
#
# Hardened Firefox: the signed Arch package, one root-owned, locked policy file (ADR 0001)
# a strict sandbox around all of it (ADR 0002), and JavaScript without the JIT (ADR 0003). Nothing in your Firefox profile is touched.
#
#   make deps            # firefox and the sandbox tools, from the official repos
#   sudo make install    # policy, sandbox, `firefox` → the sandboxed wrapper
#   make check           # installed, identical, root-owned; runs the sandbox selftest
#   sudo make uninstall  # remove all of it (plain Firefox defaults on next start)

SHELL         := /bin/bash
.DEFAULT_GOAL := help

POLICY_SRC    := etc/firefox/policies/policies.json
POLICY_DIR    := /etc/firefox/policies
POLICY        := /etc/firefox/policies/policies.json
SCHEMA        := schema/policies-schema-162.json
LIB           := /usr/local/lib/archminimal-browser
FIREFOX_DIR   ?= /usr/lib/firefox
WRAPPER       := /usr/local/bin/firefox
DESKTOP       := /usr/local/share/applications/firefox.desktop
SCRIPTS       := check.sh sandbox/archminimal-browser sandbox/inside sandbox/selftest test/run.sh
PYTHON        := bin/lint-policies bin/lint-autoconfig test/jit-probe sandbox/wl-sandbox-socket sandbox/gen-seccomp sandbox/gen-wayland-bindings

.PHONY: help deps install uninstall check lint test-container

help: ## Show this help
	@awk 'BEGIN {FS = ":.*##"} /^[a-zA-Z_-]+:.*##/ {printf "  \033[36m%-10s\033[0m %s\n", $$1, $$2}' $(MAKEFILE_LIST)

define need_root
	@if [ "$$(id -u)" -ne 0 ]; then echo "error: run with sudo: sudo make $@"; exit 1; fi
endef

deps: ## Install Firefox and the sandbox tools (official, signed Arch packages)
	sudo pacman -S --needed firefox bubblewrap passt nftables dbus iproute2 \
		python-libseccomp python-pywayland wayland-protocols wayland-utils

install: lint ## Install policy and sandbox (root)
	$(need_root)
	install -d -o root -g root -m 0755 /etc/firefox $(POLICY_DIR)
	install -o root -g root -m 0644 $(POLICY_SRC) $(POLICY)
	install -o root -g root -m 0644 autoconfig/archminimal-autoconfig.js $(FIREFOX_DIR)/defaults/pref/
	install -o root -g root -m 0644 autoconfig/archminimal.cfg $(FIREFOX_DIR)/
	install -d -o root -g root -m 0755 $(LIB) $(dir $(DESKTOP))
	install -o root -g root -m 0755 sandbox/inside sandbox/selftest sandbox/wl-sandbox-socket $(LIB)/
	install -o root -g root -m 0644 sandbox/net.nft sandbox/bus.conf $(LIB)/
	python3 -I sandbox/gen-seccomp $(LIB)/seccomp.bpf
	python3 -I sandbox/gen-wayland-bindings $(LIB)/protocols
	chown -R root:root $(LIB) && chmod -R go-w $(LIB)
	install -o root -g root -m 0755 sandbox/archminimal-browser $(WRAPPER)
	sed 's|^Exec=[^ ]*firefox|Exec=$(WRAPPER)|' /usr/share/applications/firefox.desktop > $(DESKTOP)
	chmod 0644 $(DESKTOP)
	@FIREFOX_DIR=$(FIREFOX_DIR) ./check.sh
	@echo "Restart Firefox (quit it fully first), then: about:policies all Active; firefox --selftest all ok."

uninstall: ## Remove policy and sandbox (root)
	$(need_root)
	rm -f /etc/firefox/policies/policies.json /usr/local/bin/firefox /usr/local/share/applications/firefox.desktop
	rm -rf /usr/local/lib/archminimal-browser
	rm -f $(FIREFOX_DIR)/defaults/pref/archminimal-autoconfig.js $(FIREFOX_DIR)/archminimal.cfg
	-rmdir /etc/firefox/policies /etc/firefox 2>/dev/null
	@echo "Removed. \`firefox\` is plain /usr/bin/firefox again, with its defaults, from the next start."

check: ## Verify the installed policy, JIT lock and sandbox, run the selftest
	@FIREFOX_DIR=$(FIREFOX_DIR) ./check.sh

lint: ## Policy against Firefox's schema, shellcheck, Python syntax
	@python3 -I bin/lint-policies $(POLICY_SRC) $(SCHEMA)
	@python3 -I bin/lint-autoconfig autoconfig/archminimal-autoconfig.js autoconfig/archminimal.cfg
	@for f in $(SCRIPTS); do bash -n "$$f" || exit 1; done && echo "bash -n: ok"
	@if command -v shellcheck >/dev/null; then shellcheck $(SCRIPTS) && echo "shellcheck: ok"; else echo "shellcheck: not installed, skipped"; fi
	@python3 -I -c 'import ast,sys; [ast.parse(open(f).read(), f) for f in sys.argv[1:]]' $(PYTHON) && echo "python syntax: ok"

# A LAN on a public-looking subnet (TEST-NET-3), with a neighbour serving HTTP: only the
# host-subnet blocking in `inside` stops the sandbox from reaching it, not the fixed ranges.
test-container: ## On the Mac: build test/Dockerfile and run the sandbox tests in it (Docker/OrbStack)
	docker build -q -t archminimal-browser-test test
	docker network inspect archminimal-browser-test >/dev/null 2>&1 || \
		docker network create --subnet 203.0.113.0/24 archminimal-browser-test >/dev/null
	docker rm -f archminimal-browser-peer >/dev/null 2>&1 || true
	docker run -d --rm --name archminimal-browser-peer --network archminimal-browser-test --ip 203.0.113.50 \
		archminimal-browser-test python3 -m http.server 8000 >/dev/null
	docker run --rm --privileged --network archminimal-browser-test -e PEER=203.0.113.50:8000 \
		-v "$(CURDIR)":/src:ro archminimal-browser-test /src/test/run.sh; \
		rc=$$?; docker rm -f archminimal-browser-peer >/dev/null; exit $$rc
