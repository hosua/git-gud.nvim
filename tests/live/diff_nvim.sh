#!/usr/bin/env bash
# Live check in the real config: <leader>gd opens the OpenTUI diff viewer, s stages the hunk under
# the cursor (asserted on `git diff --cached`), the legend and `?` agree, text and the add/remove/
# hunk colours read at 4.5:1 or better and differ from each other on catppuccin, ashes and
# one_light, the viewer follows `require("git-gud.diff").open` for every source, a target that
# starts with '-' is refused, and with opentui.nvim absent the lazydiff fallback opens.
# NVIM_CONFIG_REPO: the nvim config checkout that has scripts/live_lib.sh (default ~/.config/nvim).
# OPENTUI_DIR: an opentui.nvim checkout with bin/opentui-nvim built.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
S=${NVIM_CONFIG_REPO:-$HOME/.config/nvim}/scripts
# shellcheck disable=SC2034
LIVE_ISOLATE="base46"
# shellcheck source=/dev/null
source "$S/live_lib.sh"
core=${OPENTUI_DIR:-$root/../opentui.nvim}
[ -x "$core/bin/opentui-nvim" ] || { echo "live diff_nvim: opentui-nvim not built in $core, skipping"; exit 0; }
subs=${LIVE_SUBMODULES:-$HOME/dev/hosua/nvim/submodules}
export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e.x GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e.x
fails=0
note() { echo "  FAIL  $*"; fails=$((fails + 1)); }
live_setup
cp -r "$LIVE_REAL_DATA/base46" "$LIVE_TMP/data/nvim/base46"
git init -q -b main
seq 1 40 | sed 's/^/line /' >f; git add -A; git commit -qm base
sed -i -e 's/^line 3$/CHANGED 3/' -e '/^line 20$/a ADDED 20a\nADDED 20b' -e '/^line 37$/d' f
export LIVE_SUBMODULE_OVERRIDES="git-gud.nvim=$root opentui.nvim=$core lazydiff.nvim=$(d=$subs; [ -d "$d/lazydiff.nvim" ] && echo "$d/lazydiff.nvim" || echo "$d/lazydiff.vim")"
live_config_from_repo
live_nvim 160 44 f
srv="$LIVE_TMP/server"
smoke_keys ":call writefile([v:servername], '$srv')" Enter
rx() { nvim --server "$(cat "$srv")" --remote-expr "$1"; }
colors() { tmux -L "$SMOKE_SOCK" capture-pane -p -e; }
switch_theme() {
  rx "luaeval('(function() require(\"nvconfig\").base46.theme=\"$1\"; require(\"base46\").load_all_highlights() return 1 end)()')" >/dev/null
  sleep 1.5
}
cached() { git -C "$LIVE_PROJ" diff --cached; }

echo "== <leader>gd opens the OpenTUI viewer; s stages the hunk under the cursor"
smoke_type ' gd'
sleep 2
smoke_expect 'Git diff'
smoke_expect 'CHANGED 3'
smoke_reject 'E[0-9]+:'
smoke_keys s
sleep 1
cached | grep -qF '+CHANGED 3' && ! cached | grep -qF ADDED && echo "  ok    only hunk 1 staged" || note "s staged the wrong thing"
smoke_keys '?'; smoke_expect 'Keys \('; smoke_keys '?'
smoke_keys q
sleep 1
smoke_reject 'Git diff'
smoke_reject 'E[0-9]+:'
git -C "$LIVE_PROJ" reset -q

for theme in catppuccin ashes one_light; do
  switch_theme "$theme"
  bg=$(rx "luaeval('require(\"opentui.theme\").resolve().tokens.bg')")
  rgb=$(printf '%d,%d,%d' "0x${bg:1:2}" "0x${bg:3:2}" "0x${bg:5:2}")
  echo "== $theme (bg $bg)"
  smoke_type ' gd'
  sleep 2
  smoke_expect 'Git diff'
  # the confirm title: OpenTUITitleDanger is PopupError after the core's contrast guard
  dg=$(rx "luaeval('string.format(\"#%06x\", vim.api.nvim_get_hl(0, { name = \"OpenTUITitleDanger\", link = false }).fg)')")
  danger=$(printf '%d,%d,%d' "0x${dg:1:2}" "0x${dg:3:2}" "0x${dg:5:2}")
  colors | python3 -I "$root/tests/live/diff_cells.py" "$core" "$rgb" --danger "$danger" >"$LIVE_TMP/c.txt" && sed "s/^/  [$theme] /" "$LIVE_TMP/c.txt" || { note "colours on $theme"; sed 's/^/        /' "$LIVE_TMP/c.txt"; }
  smoke_keys x
  sleep 1
  smoke_expect 'Default: No'
  colors | python3 -I "$root/tests/live/diff_cells.py" "$core" "$rgb" --dialog --danger "$danger" >"$LIVE_TMP/c2.txt" && sed "s/^/  [$theme, discard dialog] /" "$LIVE_TMP/c2.txt" || { note "discard dialog colours on $theme"; sed 's/^/        /' "$LIVE_TMP/c2.txt"; }
  smoke_keys Escape
  smoke_keys q
  sleep 1
  smoke_reject 'Git diff'
done

echo "== the Lua entry for every source; a target starting with '-' is refused"
git -C "$LIVE_PROJ" commit -qam second
git -C "$LIVE_PROJ" branch other HEAD~1
lua() { rx "luaeval('(function() $1 end)()')" >/dev/null; sleep 2; }
for call in 'require("git-gud.diff").open{mode="show",cwd=vim.fn.getcwd()}' \
  'require("git-gud.diff").open{mode="diff",target="HEAD~1",cwd=vim.fn.getcwd()}' \
  'require("git-gud.diff").open{mode="branch",target="other",cwd=vim.fn.getcwd()}' \
  'require("git-gud.diff").open{mode="patch",stdin="--- a/f\n+++ b/f\n@@ -1 +1 @@\n-line 1\n+LINE 1\n",cwd=vim.fn.getcwd()}'; do
  lua "$call return 1"
  smoke_expect 'Git diff' || note "$call"
  smoke_keys q
  sleep 1
done
out=$(rx "luaeval('(function() return tostring(require(\"git-gud.diff\").open{mode=\"show\",target=\"--output=/tmp/gg-pwn\",cwd=vim.fn.getcwd()}) end)()')" 2>&1 || true)
echo "$out" | grep -qE "false|must not start with" && echo "  ok    '-' target refused" || note "'-' target was not refused: $out"
[ -e /tmp/gg-pwn ] && note "--output wrote /tmp/gg-pwn"
smoke_reject 'Git diff'
smoke_reject 'E[0-9]+:'
live_teardown

echo "== opentui.nvim absent: the lazydiff fallback opens"
LIVE_ISOLATE="base46"
live_setup
cp -r "$LIVE_REAL_DATA/base46" "$LIVE_TMP/data/nvim/base46"
git init -q -b main
seq 1 5 >f; git add -A; git commit -qm base; sed -i 's/^3$/three/' f
mkdir -p "$LIVE_TMP/none"
export LIVE_SUBMODULE_OVERRIDES="git-gud.nvim=$root opentui.nvim=$LIVE_TMP/none lazydiff.nvim=$(d=$subs; [ -d "$d/lazydiff.nvim" ] && echo "$d/lazydiff.nvim" || echo "$d/lazydiff.vim")"
live_config_from_repo
live_nvim 160 44 f
smoke_type ' gd'
sleep 3
smoke_reject 'Git diff'
smoke_reject 'E[0-9]+:'
smoke_screen | grep -qE 'three' && echo "  ok    lazydiff opened and shows the change" || { note "nothing opened"; smoke_screen | sed 's/^/        |/'; }
live_teardown
echo
[ "$fails" = 0 ] && echo "live diff_nvim: ok" || { echo "live diff_nvim: $fails failure(s)"; exit 1; }
