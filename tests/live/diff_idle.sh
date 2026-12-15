#!/usr/bin/env bash
# Live check in the real config: (1) keys written to the viewer's terminal in one chansend (a macro)
# act in order, (2) the discard confirm's title (drawn by Neovim, set through the title file the app
# writes and a 60 ms poll) is in the danger colour and reads at 4.5:1 or better on catppuccin, ashes
# and one_light, and the plain title is not danger, (3) idle CPU of nvim and of the viewer's own
# processes with the viewer open for IDLE_SECS (default 60) vs the same time without it.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
S=${NVIM_CONFIG_REPO:-$HOME/.config/nvim}/scripts
# shellcheck disable=SC2034
LIVE_ISOLATE="base46"
# shellcheck source=/dev/null
source "$S/live_lib.sh"
core=${OPENTUI_DIR:-$root/../opentui.nvim}
[ -x "$core/bin/opentui-nvim" ] || { echo "live diff_idle: opentui-nvim not built, skipping"; exit 0; }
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
# ticks (utime+stime) of a pid and of all its descendants
ticks() {
  local total=0 p t
  for p in "$1" $(pstree -p "$1" 2>/dev/null | grep -o '([0-9]*)' | tr -d '()' | grep -vx "$1" || true); do
    t=$(awk '{print $14+$15}' "/proc/$p/stat" 2>/dev/null || echo 0)
    total=$((total + t))
  done
  echo "$total"
}
own() { awk '{print $14+$15}' "/proc/$npid/stat"; }
cpu() { # cpu <label> <secs>: percent of one core over the interval, nvim alone and with its children
  local a b hz oa ob
  hz=$(getconf CLK_TCK); a=$(ticks "$npid"); oa=$(own); sleep "$2"; b=$(ticks "$npid"); ob=$(own)
  awk -v d=$((b - a)) -v o=$((ob - oa)) -v hz="$hz" -v s="$2" -v l="$1" 'BEGIN { printf "  cpu    %-22s nvim alone %.2f%%, nvim + children %.2f%% of one core (%d ticks in %ss)\n", l, 100 * o / hz / s, 100 * d / hz / s, d, s }'
}
npid=$(rx 'getpid()')

echo "== a macro: keys written to the viewer terminal in one chansend"
smoke_type ' gd'
sleep 2
smoke_expect 'Git diff'
rx "luaeval('(function() vim.api.nvim_chan_send(vim.bo.channel, \"}jjjjVs\") return 1 end)()')" >/dev/null
sleep 2
n=$(cached | grep -c '^[+-][^+-]' || true)
[ "$n" = 1 ] && cached | grep -qF '+ADDED 20a' && echo "  ok    chansend macro staged exactly +ADDED 20a" || { note "chansend macro staged $n rows"; cached | sed 's/^/        c|/'; }
smoke_keys q
sleep 1
git -C "$LIVE_PROJ" reset -q

echo "== the danger title, three themes"
for theme in catppuccin ashes one_light; do
  switch_theme "$theme"
  bg=$(rx "luaeval('require(\"opentui.theme\").resolve().tokens.bg')")
  rgb=$(printf '%d,%d,%d' "0x${bg:1:2}" "0x${bg:3:2}" "0x${bg:5:2}")
  smoke_type ' gd'; sleep 2
  smoke_expect 'Git diff'
  colors | python3 -I "$root/tests/live/title_probe.py" "$core" "$rgb" plain >"$LIVE_TMP/t0.txt" && sed "s/^/  [$theme] /" "$LIVE_TMP/t0.txt" || { note "plain title on $theme"; sed 's/^/        /' "$LIVE_TMP/t0.txt"; }
  smoke_keys x; sleep 1
  smoke_expect 'Default: No'
  colors | python3 -I "$root/tests/live/title_probe.py" "$core" "$rgb" danger >"$LIVE_TMP/t1.txt" && sed "s/^/  [$theme, confirm] /" "$LIVE_TMP/t1.txt" || { note "danger title on $theme"; sed 's/^/        /' "$LIVE_TMP/t1.txt"; }
  smoke_keys n; sleep 1
  colors | python3 -I "$root/tests/live/title_probe.py" "$core" "$rgb" plain >"$LIVE_TMP/t2.txt" && echo "  ok    [$theme] title returns to normal after n" || note "title stayed danger after n on $theme"
  smoke_keys q; sleep 1
done
switch_theme catppuccin

echo "== idle CPU"
cpu "no viewer" "${IDLE_SECS:-60}"
smoke_type ' gd'; sleep 3
smoke_expect 'Git diff'
cpu "viewer open, idle" "${IDLE_SECS:-60}"
smoke_keys q; sleep 1
smoke_reject 'Git diff'
smoke_reject 'E[0-9]+:'
live_teardown
echo
[ "$fails" = 0 ] && echo "live diff_idle: ok" || { echo "live diff_idle: $fails failure(s)"; exit 1; }
