.PHONY: test integration smoke fmt check

test:
	nvim --headless -u NONE -l tests/run.lua spec

OPENTUI_DIR ?= ../opentui.nvim
TUI_DIR := opentui
ifneq ($(wildcard $(OPENTUI_DIR)/scripts/tui-test.mk),)
include $(OPENTUI_DIR)/scripts/tui-test.mk
test: tui-test
else
test: tui-unavailable
.PHONY: tui-unavailable
tui-unavailable:
	@if command -v bun >/dev/null; then echo "Set OPENTUI_DIR to an opentui.nvim checkout"; exit 1; else echo "bun missing, skipping terminal UI tests"; fi
endif

# Runs against a throwaway XDG tree so a bug can never touch real user data.
integration:
	@tmp=$$(mktemp -d) && \
	  XDG_DATA_HOME=$$tmp/data XDG_STATE_HOME=$$tmp/state XDG_CACHE_HOME=$$tmp/cache \
	  nvim --headless -u NONE -l tests/run.lua integration && \
	  nvim --headless -u NONE -l tests/run.lua adversarial; rc=$$?; rm -rf $$tmp; exit $$rc

smoke:
	@for t in tests/smoke/*.sh; do [ -e "$$t" ] || continue; echo "== $$t"; bash "$$t" || exit 1; done

fmt:
	stylua .

check:
	stylua --check .
