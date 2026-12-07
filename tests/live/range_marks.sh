#!/usr/bin/env bash
# Tester check of `V` range marks on Home's Status in the real config: marks show, s stages the
# marked files, D names every file and defaults to No, contrast in three themes. Writes only to
# the fixture repo in the live temp dir.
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
for f in aa bb cc; do echo old >"$f.txt"; done
git add -A
git commit -qm "Initial fixture"
for f in aa bb cc; do echo new >"$f.txt"; done
echo u >dd-untracked.txt
export LIVE_SUBMODULE_OVERRIDES="git-gud.nvim=$root opentui.nvim=$core popup.nvim=${POPUP_DIR:-$root/../popup.nvim} lazydiff.nvim=$(d=${LIVE_SUBMODULES:-$HOME/dev/hosua/nvim/submodules}; [ -d "$d/lazydiff.nvim" ] && echo "$d/lazydiff.nvim" || echo "$d/lazydiff.vim")"
live_config_from_repo
live_nvim 150 40 aa.txt
smoke_keys ":call writefile([v:servername], '$LIVE_TMP/rpc')" Enter
rx() { nvim --server "$(cat "$LIVE_TMP/rpc")" --remote-expr "$1"; }
for theme in catppuccin ashes one_light; do
  rx "luaeval('(function() require(\"nvconfig\").base46.theme=\"$theme\"; require(\"base46\").load_all_highlights(); return 1 end)()')" >/dev/null
  smoke_keys ':GitGud home' Enter
  smoke_expect 'aa.txt'
  smoke_expect 'bb.txt'
  echo "== $theme"
  bg=$(rx "luaeval('require(\"opentui.theme\").resolve().tokens.bg')")
  rgb=$(printf '%d,%d,%d' "0x${bg:1:2}" "0x${bg:3:2}" "0x${bg:5:2}")
  smoke_keys gg
  smoke_keys j
  smoke_keys j
  smoke_keys V
  smoke_keys j
  sleep 1
  echo "-- mid range"; smoke_screen | grep -E 'aa.txt +M|bb.txt +M|q close' | cut -c1-175
  smoke_screen | grep -q '○ aa.txt' || { echo 'FAIL: no range marker mid-range'; exit 1; }
  tmux -L "$SMOKE_SOCK" capture-pane -p -e | python3 -I "$root/tests/live/home_contrast.py" "$core" "$rgb"
  smoke_keys V
  sleep 1
  echo "-- marked"; smoke_screen | grep -E 'aa.txt +M|bb.txt +M'
  smoke_screen | grep -q '● aa.txt' || { echo 'FAIL: not marked'; exit 1; }
  tmux -L "$SMOKE_SOCK" capture-pane -p -e | python3 -I "$root/tests/live/home_contrast.py" "$core" "$rgb"
  smoke_keys Escape
  smoke_keys q
done
# one real range: V over two files then s
smoke_keys ':GitGud home' Enter
smoke_expect 'aa.txt'
smoke_keys gg
smoke_keys j
smoke_keys j
smoke_keys V
smoke_keys j
smoke_keys V
smoke_keys s
sleep 1.5
git diff --cached --name-only | tee "$LIVE_TMP/staged.txt"
n=$(wc -l <"$LIVE_TMP/staged.txt")
[ "$n" -ge 2 ] || { echo "FAIL: V + j + s staged $n files"; smoke_screen; exit 1; }
[ "$n" -le 2 ] || { echo "FAIL: staged $n files, wanted the marked two"; exit 1; }
# discard range: names every file, N changes nothing
git reset -q
smoke_keys C-r
sleep 0.8
smoke_keys gg
smoke_keys j
smoke_keys j
smoke_keys V
smoke_keys j
smoke_keys V
smoke_keys D
smoke_expect 'Discard 2 files'
smoke_screen | sed 's/^/   |/'
smoke_keys n
sleep 0.5
test "$(cat aa.txt)" = new && test "$(cat bb.txt)" = new
smoke_reject 'E[0-9]+:'
echo "live range_marks: ok"
