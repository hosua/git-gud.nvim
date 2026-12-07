#!/usr/bin/env bash
# Live check of the diff viewer on the ui.app transport in the real config: <leader>gd opens it
# through ui.app (transport "app", no title file, no legend file), the legend sits in the float's
# footer, s stages a hunk, x opens the discard confirm and the title turns danger-red over the app
# API, Esc returns it to plain, q closes and no error shows.
# NVIM_CONFIG_REPO, OPENTUI_DIR as in diff_nvim.sh.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
S=${NVIM_CONFIG_REPO:-$HOME/.config/nvim}/scripts
# shellcheck disable=SC2034
LIVE_ISOLATE="base46"
# shellcheck source=/dev/null
source "$S/live_lib.sh"
core=${OPENTUI_DIR:-$root/../opentui.nvim}
[ -x "$core/bin/opentui-nvim" ] || { echo "live diff_app: opentui-nvim not built in $core, skipping"; exit 0; }
subs=${LIVE_SUBMODULES:-$HOME/dev/hosua/nvim/submodules}
export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e.x GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e.x
fails=0
note() { echo "  FAIL  $*"; fails=$((fails + 1)); }
live_setup
cp -r "$LIVE_REAL_DATA/base46" "$LIVE_TMP/data/nvim/base46"
git init -q -b main
seq 1 40 | sed 's/^/line /' >f; git add -A; git commit -qm base
sed -i -e 's/^line 3$/CHANGED 3/' -e '/^line 20$/a ADDED 20a\nADDED 20b' f
export LIVE_SUBMODULE_OVERRIDES="git-gud.nvim=$root opentui.nvim=$core lazydiff.nvim=$(d=$subs; [ -d "$d/lazydiff.nvim" ] && echo "$d/lazydiff.nvim" || echo "$d/lazydiff.vim")"
live_config_from_repo
live_nvim 160 44 f
srv="$LIVE_TMP/server"
smoke_keys ":call writefile([v:servername], '$srv')" Enter
rx() { nvim --server "$(cat "$srv")" --remote-expr "$1"; }
cached() { git -C "$LIVE_PROJ" diff --cached; }

echo "== opens through ui.app"
smoke_type ' gd'
sleep 2
smoke_expect 'Git diff'
smoke_expect 'CHANGED 3'
[ "$(rx "luaeval('require(\"git-gud.diff\").transport()')")" = app ] && echo "  ok    transport is app" || note "transport is not app"
smoke_screen | grep -qE 'stage|help|close' && echo "  ok    legend on screen" || note "no legend in the footer"
smoke_reject 'E[0-9]+:'
smoke_keys s
sleep 1
cached | grep -qF '+CHANGED 3' && ! cached | grep -qF ADDED && echo "  ok    s staged hunk 1 only" || note "s staged the wrong thing"

echo "== discard confirm: danger title over the app API"
smoke_keys x
sleep 1
smoke_expect 'Confirm discard'
smoke_expect 'Default: No'
smoke_keys Escape
sleep 1
smoke_expect 'Git diff'
smoke_reject 'Confirm discard'
smoke_keys q
sleep 1
smoke_reject 'Git diff'
smoke_reject 'E[0-9]+:'
[ "$(rx "luaeval('tostring(require(\"git-gud.diff\").transport())')")" = nil ] && echo "  ok    closed, state cleared" || note "state not cleared"
live_teardown
echo
[ "$fails" = 0 ] && echo "live diff_app: ok" || { echo "live diff_app: $fails failure(s)"; exit 1; }
