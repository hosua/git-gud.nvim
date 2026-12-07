#!/usr/bin/env bash
# Home in the real config, with all writes confined to the fixture repo.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
core=$(realpath "${OPENTUI_DIR:-$root/../opentui.nvim}")
s=${NVIM_CONFIG_REPO:-$HOME/.config/nvim}/scripts
# shellcheck disable=SC2034
LIVE_ISOLATE="base46"
# shellcheck source=/dev/null
source "$s/live_lib.sh"
live_setup
trap live_teardown EXIT
cp -r "$LIVE_REAL_DATA/base46" "$LIVE_TMP/data/nvim/base46"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=t@example.com
git init -qb main
echo old >review.txt
git add -- review.txt
git commit -qm "Initial fixture"
echo new >review.txt
export LIVE_SUBMODULE_OVERRIDES="git-gud.nvim=$root opentui.nvim=$core popup.nvim=${POPUP_DIR:-$root/../popup.nvim} lazydiff.nvim=$(d=${LIVE_SUBMODULES:-$HOME/dev/hosua/nvim/submodules}; [ -d "$d/lazydiff.nvim" ] && echo "$d/lazydiff.nvim" || echo "$d/lazydiff.vim")"
live_config_from_repo
live_nvim 150 40 review.txt
trap live_teardown EXIT
smoke_keys ":call writefile([v:servername], '$LIVE_TMP/rpc')" Enter
rx() { nvim --server "$(cat "$LIVE_TMP/rpc")" --remote-expr "$1"; }
for theme in catppuccin ashes one_light; do
    rx "luaeval('(function() require(\"nvconfig\").base46.theme=\"$theme\"; require(\"base46\").load_all_highlights(); return 1 end)()')" >/dev/null
    smoke_keys ':GitGud home' Enter
    smoke_expect 'Git Home'
    smoke_expect 'review.txt'
    smoke_expect 'q close'
    bg=$(rx "luaeval('require(\"opentui.theme\").resolve().tokens.bg')")
    rgb=$(printf '%d,%d,%d' "0x${bg:1:2}" "0x${bg:3:2}" "0x${bg:5:2}")
    echo "$theme"
    tmux -L "$SMOKE_SOCK" capture-pane -p -e | python3 -I "$root/tests/live/home_contrast.py" "$core" "$rgb"
    smoke_keys q
done
smoke_type ' gs'
smoke_expect 'review.txt'
smoke_keys D
smoke_expect 'discard unstaged changes'
smoke_keys n
test "$(cat review.txt)" = new
smoke_keys s
test "$(git show :review.txt)" = new
smoke_keys 2
smoke_expect 'Initial fixture'
smoke_keys 3
smoke_expect 'Local'
smoke_keys 4
smoke_expect 'No items'
smoke_type ':'
smoke_expect 'Git command palette'
smoke_keys Escape
smoke_reject 'Git command palette'
smoke_keys q
smoke_reject 'Git Home'
smoke_type ' gc'
smoke_expect 'Amend HEAD'
smoke_keys Escape
smoke_type ' g?'
smoke_expect 'Git command palette'
smoke_keys Escape
smoke_reject 'E[0-9]+:'
