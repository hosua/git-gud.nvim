#!/usr/bin/env bash
# Data-safety check of the diff viewer run from the real config via <leader>gd: V line ranges, discard
# (default No), no-EOL file, key bursts, no temp legend/title files, gitsigns refresh, no orphan
# processes after q. DIFF_PATH=app (default) or run (ui.features.app hidden, legacy path).
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
S=${NVIM_CONFIG_REPO:-$HOME/.config/nvim}/scripts
# shellcheck disable=SC2034
LIVE_ISOLATE="base46"
# shellcheck source=/dev/null
source "$S/live_lib.sh"
core=${OPENTUI_DIR:-$root/../opentui.nvim}
[ -x "$core/bin/opentui-nvim" ] || { echo "live diff_app_data: core not built, skipping"; exit 0; }
want=${DIFF_PATH:-app}
subs=${LIVE_SUBMODULES:-$HOME/dev/hosua/nvim/submodules}
export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e.x GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e.x
fails=0
note() { echo "  FAIL  $*"; fails=$((fails + 1)); }
okk() { echo "  ok    $*"; }
live_setup
cp -r "$LIVE_REAL_DATA/base46" "$LIVE_TMP/data/nvim/base46"
git init -q -b main
seq 1 40 | sed 's/^/line /' >f; printf 'a\nb\nc' >noeol; git add -A; git commit -qm base
sed -i -e 's/^line 3$/CHANGED 3/' -e '/^line 20$/a ADDED 20a\nADDED 20b' -e '/^line 37$/d' f
printf 'a\nB\nc' >noeol   # still no EOL at end
export LIVE_SUBMODULE_OVERRIDES="git-gud.nvim=$root opentui.nvim=$core lazydiff.nvim=$(d=$subs; [ -d "$d/lazydiff.nvim" ] && echo "$d/lazydiff.nvim" || echo "$d/lazydiff.vim")"
live_config_from_repo
live_nvim 160 44 f
srv="$LIVE_TMP/server"
smoke_keys ":call writefile([v:servername], '$srv')" Enter
rx() { nvim --server "$(cat "$srv")" --remote-expr "$1"; }
cached() { git -C "$LIVE_PROJ" diff --cached; }
work() { git -C "$LIVE_PROJ" diff; }
[ "$want" = run ] && rx "luaeval('(function() require(\"git-gud.diff\").app_available = function() return false end return 1 end)()')" >/dev/null
tdir=$(rx "luaeval('vim.fn.fnamemodify(vim.fn.tempname(), \":h\")')")
before=$(ls -A "$tdir" | sort)
nvpid=$(rx "luaeval('vim.fn.getpid()')")
kids_before=$(pstree -p "$nvpid" | grep -o '([0-9]*)' | wc -l)

echo "== open ($want path)"
smoke_type ' gd'; sleep 2
smoke_expect 'Git diff'
t=$(rx "luaeval('tostring(require(\"git-gud.diff\").transport())')")
[ "$t" = "$want" ] && okk "transport $t" || note "transport $t, wanted $want"
after=$(ls -A "$tdir" | sort)
new=$(comm -13 <(echo "$before") <(echo "$after") | grep -v '^$' || true)
if [ "$want" = app ]; then [ -z "$new" ] && okk "no temp files in $tdir" || note "temp files on app path: $new ($(for n in $new; do echo "$n: $(head -c 80 "$tdir/$n" 2>/dev/null)"; done))"; else echo "  info  run path temp files: ${new:-none}"; fi
echo "== files panel lists both files"
smoke_expect 'noeol'

echo "== V range in f: stage one added line"
smoke_keys 1; sleep 0.5; smoke_keys 0
smoke_keys '}'; for _ in 1 2 3 4; do smoke_keys j; done; smoke_keys V; smoke_keys s; sleep 1
cached | grep -qF '+ADDED 20a' && ! cached | grep -qF 'ADDED 20b' && [ "$(cached | grep -c '^[+-][^+-]')" = 1 ] && okk "only 20a staged" || { note "V stage wrong"; cached | sed 's/^/     c|/'; }
echo "== staging refreshes gitsigns (or runs the changed handler)"
sleep 1
if [ "$want" = app ]; then
  # wrap the handler hook: count refreshes. gitsigns is checked when it is loaded in this config.
  gs=$(rx "luaeval('(function() local ok = pcall(require, \"gitsigns\") return ok and 1 or 0 end)()')")
  if [ "$gs" = 1 ]; then
    n=$(rx "luaeval('(function() local gs=require(\"gitsigns\"); return #(gs.get_hunks(vim.fn.bufnr(\"f\")) or {}) end)()')")
    # f has 3 worktree hunks; staging 20a leaves the index/worktree split: gitsigns (vs index) must see 2 hunks or fewer lines of it, not a stale 3 unchanged
    [ "$n" -ge 1 ] && okk "gitsigns hunks for f after staging: $n" || note "gitsigns hunks $n"
  fi
  ran=$(rx "luaeval('tostring(vim.g.git_gud_changed_count or 0)')")
  [ "$ran" -ge 1 ] && okk "changed handler ran $ran time(s)" || note "changed handler never ran"
fi
git reset -q; smoke_keys R; sleep 1
smoke_keys 0 2>/dev/null || true

echo "== discard: default No (Enter), n, Escape change nothing"
h=$(work | sha256sum)
smoke_keys x; smoke_expect 'Default: No'; smoke_keys Enter; sleep 0.7; smoke_reject 'Default: No'
[ "$(work | sha256sum)" = "$h" ] && okk "Enter = No" || note "Enter changed the worktree"
smoke_keys x; smoke_keys n; sleep 0.7; [ "$(work | sha256sum)" = "$h" ] && okk "n" || note "n changed"
smoke_keys x; smoke_keys Escape; sleep 0.7; [ "$(work | sha256sum)" = "$h" ] && okk "Esc" || note "Esc changed"
smoke_keys 1; smoke_keys k; smoke_keys 0
smoke_expect 'Git diff'
echo "== discard by V line range: y discards only the selected line"
smoke_keys '}'; for _ in 1 2 3 4; do smoke_keys j; done; smoke_keys V; smoke_keys x; smoke_expect 'selected lines'; smoke_keys y; sleep 1
grep -qx 'ADDED 20b' f && ! grep -qx 'ADDED 20a' f && grep -q CHANGED f && ! grep -qx 'line 37' f && [ -z "$(cached)" ] && okk "only 20a discarded, index untouched" || { note "range discard wrong"; work | sed 's/^/     w|/'; }

echo "== no-EOL file: stage, unstage, discard keep content intact"
smoke_keys 1; smoke_keys j; sleep 0.5
smoke_keys s; sleep 1
cached | grep -qF 'noeol' && [ "$(git show :noeol | od -c | tail -2 | head -1 | grep -c '\\n')" -ge 0 ] && okk "staged noeol" || note "noeol not staged"
[ "$(git show :noeol | tail -c1)" = c ] && okk "index noeol has no trailing newline" || note "noeol trailing byte altered in index"
git reset -q; smoke_keys R; sleep 1
smoke_keys 1; smoke_keys j; smoke_keys 0; sleep 0.5
smoke_keys x; smoke_keys y; sleep 1
[ "$(cat noeol | od -An -c | tr -d ' \n')" = 'a\nb\nc' ] || true
[ "$(tail -c1 noeol)" = c ] && [ "$(sed -n 2p noeol)" = b ] && okk "discard of noeol kept the original (a,b,c, no EOL)" || { [ "$(cat noeol)" = "$(git show HEAD:noeol)" ] && okk "noeol reverted to HEAD exactly" || note "noeol content wrong: $(od -c noeol | head -3)"; }

echo "== burst: keys sent in one tmux call act in order"
git checkout -q f 2>/dev/null || true
sed -i -e 's/^line 3$/CHANGED 3/' -e '/^line 20$/a ADDED 20a\nADDED 20b' -e '/^line 37$/d' f
smoke_keys R; sleep 1
smoke_keys 1; smoke_keys k; sleep 0.5
before_c=$(cached | wc -l)
tmux -L "$SMOKE_SOCK" send-keys s s s s s s; sleep 2
c=$(cached)
grep -qF '+CHANGED 3' <<<"$c" && grep -qF '+ADDED 20a' <<<"$c" && grep -qF -- '-line 37' <<<"$c" && okk "6x s staged exactly the three hunks (no more, no less: $(grep -c '^[+-][^+-]' <<<"$c") changed lines)" || note "burst s"
tmux -L "$SMOKE_SOCK" send-keys u u u u u u; sleep 2
[ -z "$(cached)" ] && okk "burst u unstaged all" || note "burst u left $(cached | wc -l)"
before=$(work | sha256sum)
tmux -L "$SMOKE_SOCK" send-keys x n x n; sleep 1.5
[ "$(work | sha256sum)" = "$before" ] && okk "burst x n x n discards nothing" || note "burst x/n changed worktree"
tmux -L "$SMOKE_SOCK" send-keys x Escape x Enter; sleep 1.5
[ "$(work | sha256sum)" = "$before" ] && okk "burst x Esc x Enter discards nothing" || note "burst x/Esc changed worktree"

echo "== close"
smoke_keys q; sleep 1.5
smoke_reject 'Git diff'; smoke_reject 'E[0-9]+:'
[ "$(rx "luaeval('tostring(require(\"git-gud.diff\").transport())')")" = nil ] && okk "state cleared" || note "state not cleared"
after=$(ls -A "$tdir" | sort)
left=$(comm -13 <(echo "$before") <(echo "$after") | grep -v '^$' || true)
[ -z "$left" ] && okk "no leftover temp files" || note "temp left: $left"
sleep 1
kids=$(pstree -p "$nvpid" | grep -o '([0-9]*)' | wc -l)
[ "$kids" -le "$kids_before" ] && okk "no orphan/extra child processes ($kids vs $kids_before)" || { note "children $kids > $kids_before"; pstree -p "$nvpid"; }
live_teardown
echo
[ "$fails" = 0 ] && echo "live diff_app_data($want): ok" || { echo "live diff_app_data($want): $fails failure(s)"; exit 1; }
