#!/usr/bin/env bash
# The uncommitted diff in the real lazydiff.nvim modal. Skipped when the
# lazydiff binary or ../lazydiff.nvim is missing, so CI and fresh boxes stay green.
set -euo pipefail
cd "$(dirname "$0")/../.."
root=$PWD
if ! command -v lazydiff >/dev/null || [[ ! -d ${root}/../lazydiff.nvim && ! -d ${root}/../lazydiff.vim ]]; then
  echo "  skip  lazydiff binary or ../lazydiff.nvim not found"
  exit 0
fi
source tests/smoke/lib.bash

tmp=$(mktemp -d)
trap 'smoke_stop; rm -rf "$tmp"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=T GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=T GIT_COMMITTER_EMAIL=t@example.com
git init -q -b main "$tmp/w"
cd "$tmp/w"
echo one >a.txt && git add a.txt && git commit -q -m first
echo two >>a.txt

smoke_start 120 40 env LAZYDIFF_REAL=1 XDG_DATA_HOME="$tmp/d" XDG_STATE_HOME="$tmp/s" XDG_CACHE_HOME="$tmp/c" \
  nvim --clean -u "$root/tests/smoke/init.lua"
smoke_keys ':GitGud' Enter
sleep 1.5
smoke_expect 'lazydiff: diff HEAD'
smoke_expect 'a\.txt'
smoke_reject 'E[0-9]+:'
