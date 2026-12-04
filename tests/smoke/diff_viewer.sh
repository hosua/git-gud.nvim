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
git init -q "$tmp"
printf 'fixture line\n' >"$tmp/fixture.txt"
smoke_start 110 24 "$bin" run "$entry" -- --mode=diff "--cwd=$tmp"
trap 'smoke_stop; rm -rf "$tmp"' EXIT
smoke_expect 'Git diff'
smoke_expect 'fixture.txt'
smoke_expect '[+]fixture line'
smoke_keys x
smoke_expect 'Default: No'
smoke_keys Enter
smoke_expect '[+]fixture line'
smoke_keys S
git -C "$tmp" diff --cached | grep -q '^+fixture line'
smoke_keys i
smoke_expect 'fixture.txt'
smoke_keys u
test -z "$(git -C "$tmp" diff --cached)"
smoke_keys q
