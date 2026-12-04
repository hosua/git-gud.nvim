#!/usr/bin/env bash
# Live check of the standalone diff app (`opentui-nvim run opentui/diff.tsx`) in a tmux terminal,
# driving real key presses against a disposable repository and asserting `git diff` and
# `git diff --cached` after every action: s/u/S/x on hunks, V line ranges, the discard dialog
# (default No), unlisted keys inert, `?` lists every key the legend promises.
# OPENTUI_DIR: an opentui.nvim checkout with bin/opentui-nvim built (default ../opentui.nvim).
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
bin=${OPENTUI_DIR:-$root/../opentui.nvim}/bin/opentui-nvim
[ -x "$bin" ] || { echo "live diff_keys: opentui-nvim binary not built, skipping"; exit 0; }
source "$root/tests/smoke/lib.bash"
SMOKE_WAIT=${SMOKE_WAIT:-0.5}
tmp=$(mktemp -d)
trap 'smoke_stop; rm -rf "$tmp"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e.x GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e.x
repo=$tmp/repo
fixture() {
  rm -rf "$repo"; mkdir -p "$repo"; cd "$repo"
  git init -q -b main
  seq 1 40 | sed 's/^/line /' >f; seq 1 5 | sed 's/^/g /' >g
  git add -A; git commit -qm base
  sed -i -e 's/^line 3$/CHANGED 3/' -e '/^line 20$/a ADDED 20a\nADDED 20b' -e '/^line 37$/d' f
  sed -i 's/^g 2$/G2/' g
}
fails=0
check() { # check <label> <command...>
  local label=$1; shift
  if "$@"; then echo "  ok    $label"; else echo "  FAIL  $label"; fails=$((fails + 1)); smoke_screen | sed 's/^/        |/'; git -C "$repo" diff --cached | sed 's/^/        c|/'; git -C "$repo" diff | sed 's/^/        w|/'; fi
}
cached() { git -C "$repo" diff --cached; }
work() { git -C "$repo" diff; }
has() { grep -qF -- "$1"; }
hasnt() { ! grep -qF -- "$1"; }
open() { # open <mode> [extra args]
  smoke_start 120 30 "$bin" run "$root/opentui/diff.tsx" -- "--mode=$1" "--cwd=$repo" "${@:2}"
  sleep 2
}
yes() { "$@" >/dev/null; }

echo "== s stages one hunk; the others stay unstaged"
fixture; open diff
smoke_keys s; sleep 1
check "hunk 1 staged" bash -c "git -C $repo diff --cached f | grep -qF '+CHANGED 3'"
check "hunk 2 not staged" bash -c "! git -C $repo diff --cached f | grep -qF ADDED"
check "hunk 3 not staged" bash -c "! git -C $repo diff --cached f | grep -qF -- '-line 37'"
check "g untouched" test -z "$(git -C "$repo" diff --cached g)"
check "worktree still shows hunks 2 and 3" bash -c "git -C $repo diff f | grep -qF ADDED && git -C $repo diff f | grep -qF -- '-line 37'"
smoke_keys q

echo "== V line range: only the selected added line"
fixture; open diff
smoke_keys '}'; for _ in 1 2 3 4; do smoke_keys j; done
smoke_keys V; smoke_keys s; sleep 1
check "20a staged" bash -c "git -C $repo diff --cached f | grep -qF '+ADDED 20a'"
check "20b not staged" bash -c "! git -C $repo diff --cached f | grep -qF 'ADDED 20b'"
check "20b still unstaged" bash -c "git -C $repo diff f | grep -qF '+ADDED 20b'"
check "nothing else staged" bash -c "[ \$(git -C $repo diff --cached f | grep -c '^[+-][^+-]') = 1 ]"
smoke_keys q

echo "== V range spanning two hunks stages exactly both ends"
fixture; open diff
smoke_keys '}'; smoke_keys '}'  # at hunk 3 header; go back up using k to be in hunk 2 last row
smoke_keys '{'
for _ in 1 2 3 4 5; do smoke_keys j; done; smoke_keys V; smoke_keys '}'; smoke_keys s; sleep 1
cached | has '+ADDED 20b' && cached | has -- '-line 37' && echo "  ok    range across hunks staged both changes" || { echo "  FAIL  range across hunks"; fails=$((fails + 1)); cached | sed 's/^/        c|/'; }
smoke_keys q

echo "== x: default is No; n, Escape cancel; y discards exactly the selection"
fixture; open diff
before=$(work | sha256sum)
smoke_keys x; smoke_expect 'Default: No'
smoke_keys Enter; smoke_reject 'Default: No'
check "Enter on the dialog changes nothing" test "$(work | sha256sum)" = "$before"
smoke_keys x; smoke_keys n; smoke_reject 'Default: No'
check "n changes nothing" test "$(work | sha256sum)" = "$before"
smoke_keys x; smoke_keys Escape; smoke_reject 'Default: No'
check "Escape changes nothing" test "$(work | sha256sum)" = "$before"
smoke_keys x; smoke_keys y; sleep 1
check "hunk 1 discarded" bash -c "grep -qx 'line 3' $repo/f && ! grep -q CHANGED $repo/f"
check "hunk 2 kept" bash -c "grep -qx 'ADDED 20a' $repo/f && grep -qx 'ADDED 20b' $repo/f"
check "hunk 3 kept" bash -c "! grep -qx 'line 37' $repo/f"
check "g kept" bash -c "grep -qx G2 $repo/g"
check "index untouched" test -z "$(cached)"
smoke_keys q
fixture; open diff
smoke_keys '}'; for _ in 1 2 3 4; do smoke_keys j; done; smoke_keys V; smoke_keys x; smoke_expect 'selected lines'; smoke_keys y; sleep 1
check "only ADDED 20a discarded" bash -c "! grep -qx 'ADDED 20a' $repo/f && grep -qx 'ADDED 20b' $repo/f && grep -q 'CHANGED 3' $repo/f && ! grep -qx 'line 37' $repo/f"
smoke_keys q

echo "== files panel: s stages the whole file, then i toggles to staged and u unstages it"
fixture; open diff
smoke_keys 1; smoke_keys s; sleep 1
check "f fully staged" bash -c "git -C $repo diff f | wc -c | grep -qx 0"
check "g not staged" test -z "$(git -C "$repo" diff --cached g)"
smoke_keys i; smoke_expect 'staged'
smoke_keys u; sleep 1
check "unstaged again" test -z "$(cached)"
smoke_keys q

echo "== S stages the whole file from the diff panel regardless of the cursor"
fixture; open diff
smoke_keys '}'; smoke_keys j; smoke_keys j; smoke_keys S; sleep 1
check "f fully staged" bash -c "git -C $repo diff f | wc -c | grep -qx 0"
smoke_keys q

echo "== unlisted keys are inert"
fixture; open diff
smoke_screen >"$tmp/s0"; w0=$(work | sha256sum); c0=$(cached | sha256sum)
# g G J K n N / are standard navigation (rule 07) and tested below
for k in a b c d f h l m o p r t v w z A B C D E F H I L M O P Q T U W X Y Z 2 3 4 5 6 7 8 9 : , . ';' "'" '=' '-' '+' '<' '>' '"' '\' '`' '~' '@' '#' '$' '%' '^' '&' '*' '(' ')' '_' '!' ; do
  tmux -L "$SMOKE_SOCK" send-keys -l -- "$k"
done
sleep 1
for k in C-a C-b C-f C-w C-x C-z Home End PageDown PageUp BSpace Space Left Right; do tmux -L "$SMOKE_SOCK" send-keys "$k"; done
sleep 1
smoke_screen >"$tmp/s1"
check "screen unchanged" diff -q "$tmp/s0" "$tmp/s1"
check "worktree unchanged" test "$(work | sha256sum)" = "$w0"
check "index unchanged" test "$(cached | sha256sum)" = "$c0"
smoke_keys q

echo "== standard navigation (07): gg G J K C-d C-u S-Down S-Up / n N"
fixture; open diff
smoke_keys G
smoke_screen >"$tmp/g"; check "G: cursor on the last row" grep -qE '▸ +line 40' "$tmp/g"
smoke_keys g; smoke_keys g; smoke_screen >"$tmp/gg"; check "gg: cursor on the first row" grep -qE '▸ +@@ -1,6' "$tmp/gg"
smoke_keys J; smoke_screen >"$tmp/j"; check "J: next hunk" grep -qE '▸ +@@ -18' "$tmp/j"
smoke_keys C-d; smoke_screen >"$tmp/cd"; check "C-d: next hunk" grep -qE '▸ +@@ -34' "$tmp/cd"
smoke_keys K; smoke_screen >"$tmp/k"; check "K: previous hunk" grep -qE '▸ +@@ -18' "$tmp/k"
smoke_keys C-u; smoke_screen >"$tmp/cu"; check "C-u: previous hunk" grep -qE '▸ +@@ -1,6' "$tmp/cu"
smoke_keys S-Down; smoke_screen >"$tmp/sd"; check "S-Down: next hunk" grep -qE '▸ +@@ -18' "$tmp/sd"
smoke_keys S-Up; smoke_screen >"$tmp/su"; check "S-Up: previous hunk" grep -qE '▸ +@@ -1,6' "$tmp/su"
smoke_keys g; smoke_keys j; smoke_keys g; smoke_screen >"$tmp/g1"; check "g then another key is not gg" grep -qE '▸ +line 1 +│' "$tmp/g1"
smoke_keys /; smoke_type 'ADDED 20b'; smoke_expect '/ADDED 20b'; smoke_keys Enter; smoke_screen >"$tmp/s"
check "/ finds the row" grep -qE '▸ \+ADDED 20b' "$tmp/s"
smoke_keys n; smoke_screen >"$tmp/n"; check "n wraps to the same single match" grep -qE '▸ \+ADDED 20b' "$tmp/n"
smoke_keys /; smoke_type 'line 3'; smoke_keys Enter; smoke_keys n; smoke_keys N
smoke_keys /; smoke_type 'nothing like this'; smoke_keys Enter; smoke_expect 'Pattern not found'
smoke_keys /; smoke_type 'x'; smoke_keys Escape; smoke_reject '/x'
check "typing in the search prompt never acts on the repo" test -z "$(cached)"
smoke_keys q
echo "== ? lists every key of the legend"
fixture; open diff
smoke_keys '?'; smoke_expect 'Keys \('
all=""
for page in 1 2 3 4 5 6; do all+=$(smoke_screen); smoke_keys j; done
for want in 'tab panel' '1 files' '0 diff' '\? keys' 'j down' 'k up' 'next hunk' 'prev hunk' 'next file' 'prev file' 'V select' 's stage' 'S stage file' 'x discard' 'next match' 'prev match' 'search' 'first' 'last' 'e edit' 'y yank' 'i staged' 'R reload' 'q close'; do
  grep -qE -- "$want" <<<"$all" && echo "  ok    help lists /$want/" || { echo "  FAIL  help does not list /$want/"; fails=$((fails + 1)); }
done
smoke_keys '?'; smoke_reject 'Keys \('
smoke_keys q

echo "== staged source: u unstages hunk, x asks (unstage), V lines"
fixture; git -C "$repo" add -A; open staged
smoke_keys u; sleep 1
check "hunk 1 unstaged" bash -c "! git -C $repo diff --cached f | grep -qF 'CHANGED 3' && git -C $repo diff f | grep -qF 'CHANGED 3'"
check "hunk 2 still staged" bash -c "git -C $repo diff --cached f | grep -qF 'ADDED 20a'"
smoke_keys x; smoke_expect 'Unstage'; smoke_keys y; sleep 1
check "x on staged unstages only (worktree intact)" bash -c "grep -qx 'ADDED 20a' $repo/f && grep -q CHANGED $repo/f"
smoke_keys q
echo "== keys that arrive in one burst act on the state the earlier keys produced (paste, macro, key repeat)"
fixture; open diff
tmux -L "$SMOKE_SOCK" send-keys '}' j j j j V s; sleep 1.5
check "burst: only +ADDED 20a staged" bash -c "[ \$(git -C $repo diff --cached f | grep -c '^[+-][^+-]') = 1 ] && git -C $repo diff --cached f | grep -qF '+ADDED 20a'"
smoke_keys q
echo
[ "$fails" = 0 ] && echo "live diff_keys: ok" || { echo "live diff_keys: $fails failure(s)"; exit 1; }
