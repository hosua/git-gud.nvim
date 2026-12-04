#!/usr/bin/env bash
# Open the compiled run host on a scratch repository, and drive real key events.
set -euo pipefail
cd "$(dirname "$0")/../.."
entry=$PWD/opentui/diff.tsx
bin=${OPENTUI_DIR:-../opentui.nvim}/bin/opentui-nvim
if [[ ! -x $bin ]]; then
  echo "  skip  build opentui.nvim to smoke-test the diff viewer"
  exit 0
fi
bin=$(realpath "$bin")
source tests/smoke/lib.bash
tmp=$(mktemp -d)
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
git init -q "$tmp/repo"
printf 'fixture line\n' >"$tmp/repo/fixture.txt"
cat >"$tmp/editor" <<'EDITOR'
#!/bin/sh
printf '%s\n' "$@" >"$EDITOR_LOG"
EDITOR
chmod +x "$tmp/editor"
smoke_start 110 24 env EDITOR="$tmp/editor" EDITOR_LOG="$tmp/edit.log" "$bin" run "$entry" -- --mode=diff "--cwd=$tmp/repo"
trap 'smoke_stop; rm -rf "$tmp"' EXIT
smoke_expect 'Git diff'
smoke_expect 'fixture.txt'
smoke_expect '[+]fixture line'
smoke_keys e
grep -Fxq '+1' "$tmp/edit.log"
grep -Fxq "$tmp/repo/fixture.txt" "$tmp/edit.log"
smoke_keys x
smoke_expect 'Default: No'
smoke_keys Enter
smoke_expect '[+]fixture line'
smoke_keys S
git -C "$tmp/repo" diff --cached | grep -q '^+fixture line'
smoke_keys i
smoke_expect 'fixture.txt'
smoke_keys u
test -z "$(git -C "$tmp/repo" diff --cached)"
smoke_keys q

# Run the same app through the actual Neovim term bridge. Load only the
# fixture init and this core checkout, not the user's configuration.
root=$PWD
export OPENTUI_TEST_ROOT
OPENTUI_TEST_ROOT=$(dirname "$(dirname "$bin")")
cd "$tmp/repo"
smoke_start 110 24 env XDG_DATA_HOME="$tmp/data" XDG_STATE_HOME="$tmp/state" XDG_CACHE_HOME="$tmp/cache" \
  nvim --clean -u "$root/tests/smoke/init.lua" -c 'lua vim.opt.rtp:prepend(vim.env.OPENTUI_TEST_ROOT)'
trap 'smoke_stop; rm -rf "$tmp"' EXIT
smoke_keys ':GitGud' Enter
smoke_expect 'Git diff'
smoke_expect '[+]fixture line'
smoke_keys '?'
smoke_expect 'Keys \('
smoke_keys q
smoke_reject 'Git diff'
