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
STAGE         := $(LIB).new
MANIFEST      := /var/lib/archminimal-browser/installed-files
WRAPPER       := /usr/local/bin/firefox
DESKTOP       := /usr/local/share/applications/firefox.desktop
DESKTOP_GEN    = sed 's|^Exec=[^ ]*firefox|Exec=$(WRAPPER)|' /usr/share/applications/firefox.desktop
AUTOCONFIG_JS := $(FIREFOX_DIR)/defaults/pref/archminimal-autoconfig.js
AUTOCONFIG_CFG:= $(FIREFOX_DIR)/archminimal.cfg
# Files outside $(LIB) that install writes, each 'DST=SRC' (bin/claim): an existing one that isn't
# a version of SRC stops the install; uninstall removes only these. Quoted: a path may have spaces.
# $(LIB) itself, $(STAGE) and $(LIB).old are this project's own names and always replaced.
CLAIMS         = '$(POLICY)=$(CURDIR)/$(POLICY_SRC)' \
                 '$(AUTOCONFIG_JS)=$(CURDIR)/autoconfig/archminimal-autoconfig.js' \
                 '$(AUTOCONFIG_CFG)=$(CURDIR)/autoconfig/archminimal.cfg' \
                 '$(WRAPPER)=$(CURDIR)/sandbox/archminimal-browser' '$(DESKTOP)=$(DESKTOP_SRC)'
SCRIPTS       := bin/claim check.sh sandbox/archminimal-browser sandbox/inside sandbox/selftest test/run.sh
PYTHON        := bin/lint-policies bin/lint-autoconfig test/jit-probe sandbox/wl-sandbox-socket sandbox/gen-seccomp sandbox/gen-wayland-bindings

.PHONY: help deps install uninstall check lint test-container

SUDO_TARGETS := deps
# Root runs code only from a root-owned checkout (archminimal-setup ADR-0013). As root every
# target (lint and help run this checkout's code too), and as the user the ones that call sudo,
# however make reaches them, stop before anything runs unless this checkout and each folder above
# it are root's alone, and every makefile read comes from it. Fails closed: only an exact "ok"
# passes (a make error, so `make -i` can't skip it), only a valid non-root `id` skips the check as
# root, a failed `find` counts as a match. The path comes from
# `pwd -P`, never from make's text, and keeps a trailing newline ("x" guards it). No symlinks:
# none are committed, and one could lead root to a file a user owns.
CHECKOUT_SH = d=$$(pwd -P && echo x) && d=$${d%?x} && [ -n "$$d" ] && [ -z "$${d%%/*}" ] || { echo "(no-path)"; exit 0; }; \
	bad=$$({ find "$$d" \( -type l -o ! -user root -o -perm /022 \) -print -quit || echo "(find-failed)"; \
	while [ "$$d" != / ]; do d=$$(dirname -- "$$d" && echo x) && d=$${d%?x} && [ -n "$$d" ] && [ -z "$${d%%/*}" ] || { echo "(no-parent)"; break; }; \
	find "$$d" -maxdepth 0 \( ! -user root -o -perm /022 \) -print || echo "(find-failed)"; done; } 2>&1); \
	if [ -z "$$bad" ]; then echo ok; else echo "$$bad"; fi
CHECKOUT_MSG = is not root-owned, is writable by others or is a link, or a makefile from outside it was read: root runs code only from a root-owned checkout (archminimal-setup ADR-0013). Use the one in /opt/archminimal, or make -C /opt/archminimal/archminimal-setup try REPO=<repo> BRANCH=<branch> for a branch
# a makefile from outside this tree (make -f, MAKEFILES) is one more "bad" word; make splits a
# path with a space into words, so a word that doesn't resolve counts as outside too
CHECKOUT_MK = $(if $(or $(filter-out $(realpath $(CURDIR))/%,$(realpath $(MAKEFILE_LIST)) $(abspath $(MAKEFILE_LIST))),$(filter-out $(words $(MAKEFILE_LIST)),$(words $(realpath $(MAKEFILE_LIST))))),(outside-makefile))
# ok only if the check printed exactly "ok"
checkout_ok = $(and $(filter ok,$(1)),$(if $(filter-out ok,$(1)),,y))
ifneq ($(shell u=$$(id -u 2>/dev/null) && [ "$$u" -gt 0 ] 2>/dev/null && echo user),user)
CHECKOUT := $(shell $(CHECKOUT_SH)) $(CHECKOUT_MK)
ifeq ($(call checkout_ok,$(CHECKOUT)),)
$(error $(or $(firstword $(CHECKOUT)),this checkout) $(CHECKOUT_MSG))
endif
endif
ifneq ($(strip $(SUDO_TARGETS)),)
.PHONY: checkout-guard
$(SUDO_TARGETS): checkout-guard
checkout-guard:
	$(eval CHECKOUT := $(shell $(CHECKOUT_SH)) $(CHECKOUT_MK))$(if $(call checkout_ok,$(CHECKOUT)),@:,$(error $(or $(firstword $(CHECKOUT)),this checkout) $(CHECKOUT_MSG)))
endif

help: ## Show this help
	@awk 'BEGIN {FS = ":.*##"} /^[a-zA-Z_-]+:.*##/ {printf "  \033[36m%-10s\033[0m %s\n", $$1, $$2}' $(MAKEFILE_LIST)

define need_root
	@if [ "$$(id -u)" -ne 0 ]; then echo "error: run with sudo: sudo make $@"; exit 1; fi
endef

deps: ## Install Firefox and the sandbox tools (official, signed Arch packages)
	sudo pacman -S --needed firefox bubblewrap passt nftables dbus iproute2 \
		python-libseccomp python-pywayland wayland-protocols wayland-utils

# the desktop entry as install would write it (uninstall builds one too, to compare)
DESKTOP_SRC   := $(STAGE)/firefox.desktop

install: lint ## Install policy and sandbox (root)
	$(need_root)
	# 1. Build the new sandbox aside, in $(STAGE): a failure here leaves the running install alone.
	rm -rf $(STAGE) && install -d -o root -g root -m 0755 $(STAGE)
	install -o root -g root -m 0755 sandbox/inside sandbox/selftest sandbox/wl-sandbox-socket $(STAGE)/
	install -o root -g root -m 0644 sandbox/net.nft sandbox/bus.conf $(STAGE)/
	python3 -I sandbox/gen-seccomp $(STAGE)/seccomp.bpf
	python3 -I sandbox/gen-wayland-bindings $(STAGE)/protocols
	$(DESKTOP_GEN) > $(STAGE)/firefox.desktop
	# explicit modes: the generators follow root's umask (077 would lock the user out)
	chown -R root:root $(STAGE) && chmod -R u=rwX,go=rX $(STAGE)
	# 2. Every file outside must be absent or ours; otherwise stop here, nothing changed. Only
	#    missing folders are created (install -d would also reset an existing one's mode).
	for d in /etc/firefox $(POLICY_DIR) $(dir $(DESKTOP)); do [ -d "$$d" ] || install -d -o root -g root -m 0755 "$$d"; done
	bin/claim check '$(MANIFEST)' $(CLAIMS)
	# 3. The lock-down first: policy and JIT-off are in place before any new wrapper can start a
	#    browser. Each file is recorded as ours once it is in place. -T: a file, never into a folder.
	install -T -o root -g root -m 0644 $(POLICY_SRC) '$(POLICY)' && bin/claim record '$(MANIFEST)' '$(POLICY)'
	install -T -o root -g root -m 0644 autoconfig/archminimal-autoconfig.js '$(AUTOCONFIG_JS)' && bin/claim record '$(MANIFEST)' '$(AUTOCONFIG_JS)'
	install -T -o root -g root -m 0644 autoconfig/archminimal.cfg '$(AUTOCONFIG_CFG)' && bin/claim record '$(MANIFEST)' '$(AUTOCONFIG_CFG)'
	# 4. Switch: the new helpers and at once the wrapper that matches them; if any step fails,
	#    the old helpers come back. (One admin, one install at a time: two at once could trip
	#    over $(STAGE).)
	rm -rf $(LIB).old && if [ -d $(LIB) ]; then mv $(LIB) $(LIB).old; fi
	if ! mv $(STAGE) $(LIB) || ! install -T -o root -g root -m 0755 sandbox/archminimal-browser '$(WRAPPER)' || \
		! bin/claim record '$(MANIFEST)' '$(WRAPPER)'; then \
		rm -rf $(LIB) && if [ -d $(LIB).old ]; then mv $(LIB).old $(LIB); fi; exit 1; fi
	install -T -o root -g root -m 0644 $(LIB)/firefox.desktop '$(DESKTOP)' && bin/claim record '$(MANIFEST)' '$(DESKTOP)'
	rm -rf $(LIB).old
	@FIREFOX_DIR=$(FIREFOX_DIR) ./check.sh
	@echo "Restart Firefox (quit it fully first), then: about:policies all Active; firefox --selftest all ok."

uninstall: ## Remove policy and sandbox (root)
	$(need_root)
	# an install from before installed-files: its desktop entry is compared with a fresh one
	# (empty if Firefox itself is gone already: that entry then stays, everything else goes)
	rm -rf $(STAGE) && install -d -o root -g root -m 0700 $(STAGE)
	$(DESKTOP_GEN) > $(DESKTOP_SRC) 2>/dev/null || : > $(DESKTOP_SRC)
	bin/claim release '$(MANIFEST)' $(CLAIMS)
	@# a launcher left behind (not verifiably ours, e.g. after a Firefox update) would start nothing
	@if grep -qsE '^[[:space:]]*Exec[[:space:]]*=[[:space:]]*$(WRAPPER)( |$$)' '$(DESKTOP)'; then \
		echo "warning: $(DESKTOP) still starts $(WRAPPER), which is gone now; it isn't verifiably ours, so it stays: remove it yourself"; fi
	rm -rf $(LIB) $(STAGE) $(LIB).old
	-rmdir $(dir $(MANIFEST)) $(POLICY_DIR) /etc/firefox 2>/dev/null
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
