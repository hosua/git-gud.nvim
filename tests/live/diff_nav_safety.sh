#!/usr/bin/env bash
# Live check: the standard navigation keys and search never change what a later s/x acts on in a way
# the screen does not show. Search prompt swallows s/x/y/q; a confirm dialog ignores navigation and still
# discards what it asked about; V + G/J/gg extends the selection that s stages; a paste is not a command.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
bin=${OPENTUI_DIR:-$root/../opentui.nvim}/bin/opentui-nvim
[ -x "$bin" ] || { echo "live diff_nav_safety: opentui-nvim binary not built, skipping"; exit 0; }
source "$root/tests/smoke/lib.bash"
SMOKE_WAIT=${SMOKE_WAIT:-0.5}
tmp=$(mktemp -d); trap 'smoke_stop; rm -rf "$tmp"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e.x GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e.x
repo=$tmp/repo; fails=0
fixture() {
  rm -rf "$repo"; mkdir -p "$repo"; cd "$repo"; git init -q -b main
  seq 1 40 | sed 's/^/line /' >f; seq 1 5 | sed 's/^/g /' >g; git add -A; git commit -qm base
  sed -i -e 's/^line 3$/CHANGED 3/' -e '/^line 20$/a ADDED 20a\nADDED 20b' -e '/^line 37$/d' f
  sed -i 's/^g 2$/G2/' g
}
open() { smoke_stop; sleep 0.4; smoke_start 120 30 "$bin" run "$root/opentui/diff.tsx" -- --mode=diff "--cwd=$repo"; sleep 2; }
ok() { echo "  ok    $1"; }
bad() { echo "  FAIL  $1"; fails=$((fails + 1)); smoke_screen | sed 's/^/        |/'; }
state() { { git -C "$repo" diff; git -C "$repo" diff --cached; } | sha256sum; }

echo "== search prompt swallows s x y q S u e i R"
fixture; open; s0=$(state)
smoke_keys /; smoke_type 'sxyqSueiR'; smoke_keys Enter
[ "$(state)" = "$s0" ] && ok "repo untouched" || bad "search typing changed the repo"
smoke_screen | grep -q 'Git diff' && ok "viewer still open" || bad "q in the prompt closed the viewer"
smoke_keys q

echo "== a confirm dialog ignores navigation and discards what it asked about"
fixture; open
smoke_keys x; smoke_expect 'Default: No'
for k in G J K g j k /; do smoke_keys "$k"; done
smoke_keys g
smoke_screen | grep -q 'Default: No' && ok "dialog still open after navigation keys" || bad "dialog closed by a navigation key"
smoke_keys y; sleep 1
grep -qx 'line 3' "$repo/f" && grep -qx 'ADDED 20a' "$repo/f" && ! grep -qx 'line 37' "$repo/f" && ok "only the hunk shown in the dialog (hunk 1) was discarded" || { bad "wrong discard"; git -C "$repo" diff | sed 's/^/        w|/'; }
smoke_keys q

echo "== V then G / J / gg extends the selection that s stages"
fixture; open
smoke_keys '}'; smoke_keys V; smoke_keys G; smoke_keys s; sleep 1
c=$(git -C "$repo" diff --cached f)
if grep -qF '+ADDED 20a' <<<"$c" && grep -qF -- '-line 37' <<<"$c" && ! grep -qF 'CHANGED 3' <<<"$c"; then ok "V from hunk 2 to the last row staged hunks 2 and 3 only"; else bad "V + G staged the wrong rows"; echo "$c" | sed 's/^/        c|/'; fi
smoke_keys q
fixture; open
smoke_keys G; smoke_keys V; smoke_keys g; smoke_keys g; smoke_keys s; sleep 1
c=$(git -C "$repo" diff --cached f)
grep -qF 'CHANGED 3' <<<"$c" && grep -qF 'ADDED 20b' <<<"$c" && grep -qF -- '-line 37' <<<"$c" && ok "V from the last row up to gg staged all of f" || { bad "V + gg"; echo "$c" | sed 's/^/        c|/'; }
smoke_keys q

echo "== search moves the cursor; s then stages the hunk under it"
fixture; open
smoke_keys /; smoke_type 'line 37'; smoke_keys Enter; smoke_keys s; sleep 1
c=$(git -C "$repo" diff --cached f)
grep -qF -- '-line 37' <<<"$c" && ! grep -qF 'CHANGED 3' <<<"$c" && ! grep -qF ADDED <<<"$c" && ok "search then s staged only the hunk of the match" || { bad "search then s"; echo "$c" | sed 's/^/        c|/'; }
smoke_keys q

echo "== files panel: J/K/gg/G move between files; s stages that file only"
fixture; open
smoke_keys 1; smoke_keys G; smoke_keys s; sleep 1
[ -z "$(git -C "$repo" diff --cached f)" ] && git -C "$repo" diff --cached g | grep -q G2 && ok "G in the files panel selected g, s staged g only" || bad "files panel G then s"
smoke_keys q

echo "== a bracketed paste is not a command"
fixture; open; s0=$(state)
printf '}jjjjVs' | tmux -L "$SMOKE_SOCK" load-buffer -; tmux -L "$SMOKE_SOCK" paste-buffer -p; sleep 1.5
[ "$(state)" = "$s0" ] && ok "bracketed paste staged nothing" || bad "bracketed paste acted as keys"
smoke_keys q
echo
[ "$fails" = 0 ] && echo "live diff_nav_safety: ok" || { echo "live diff_nav_safety: $fails failure(s)"; exit 1; }
