#!/usr/bin/env bash
# Live check: every source of the standalone diff app renders in a tmux terminal and read-only ones
# refuse to change anything: diff [target] [-- paths], staged, show [ref], branch, worktree, patch
# (file, text and piped), and a target starting with '-' is refused.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
bin=${OPENTUI_DIR:-$root/../opentui.nvim}/bin/opentui-nvim
[ -x "$bin" ] || { echo "live diff_sources: opentui-nvim binary not built, skipping"; exit 0; }
source "$root/tests/smoke/lib.bash"
SMOKE_WAIT=${SMOKE_WAIT:-0.5}
tmp=$(mktemp -d)
trap 'smoke_stop; rm -rf "$tmp"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e.x GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e.x
repo=$tmp/repo
mkdir -p "$repo"; cd "$repo"
git init -q -b main
seq 1 10 >a; seq 1 10 >b; git add -A; git commit -qm one
git branch base
sed -i 's/^5$/five/' a; git commit -qam two
sed -i 's/^5$/5b/' b; git add b
sed -i 's/^1$/uno/' a
echo new >c
fails=0
run() { # run <label> <expect-regex> <reject-regex|-> <args...>
  local label=$1 want=$2 nope=$3; shift 3
  smoke_stop; sleep 0.5
  smoke_start 120 24 "$bin" run "$root/opentui/diff.tsx" -- "$@"
  sleep 2
  smoke_screen | grep -qE -- "$want" && echo "  ok    $label: /$want/" || { echo "  FAIL  $label: expected /$want/"; smoke_screen | sed 's/^/        |/'; fails=$((fails + 1)); }
  if [ "$nope" != - ]; then smoke_screen | grep -qE -- "$nope" && { echo "  FAIL  $label: /$nope/ must not appear"; fails=$((fails + 1)); } || echo "  ok    $label: no /$nope/"; fi
}
cwd="--cwd=$repo"
state() { { git -C "$repo" diff; git -C "$repo" diff --cached; cat "$repo"/a "$repo"/b; } | sha256sum; }
s0=$(state)
run "diff"            'M a'  '[?]? ?M b' --mode=diff "$cwd"
run "diff HEAD"       'M b'  - --mode=diff "$cwd" --target=HEAD
run "diff base"       'M a'  - --mode=diff "$cwd" --target=base
run "diff -- paths"   'M b'  'M a' --mode=diff "$cwd" --target=HEAD -- b
run "staged"          'M b'  'M a' --mode=staged "$cwd"
run "show"            '+five' - --mode=show "$cwd"
run "show ref"        'A a'  - --mode=show "$cwd" --target=HEAD~1
run "branch"          'M a'  - --mode=branch "$cwd" --target=base
run "worktree"        'A c'  - --mode=worktree "$cwd"
git -C "$repo" diff HEAD >"$tmp/x.patch"
run "patch file"      'M a'  - --mode=patch "$cwd" "--target=$tmp/x.patch"
run "patch text"      'M b'  - --mode=patch "--text=$(cat "$tmp/x.patch")"
echo "== piped patch"
smoke_stop; sleep 0.5
smoke_start 120 24 sh -c "cd $repo && git diff HEAD | $bin run $root/opentui/diff.tsx -- --mode=patch"
sleep 2
smoke_screen | grep -qE 'M a' && echo "  ok    piped patch shows the file" || { echo "  FAIL  piped patch"; smoke_screen | sed 's/^/        |/'; fails=$((fails + 1)); }
smoke_keys j; smoke_keys '?'; smoke_expect 'Keys \('
smoke_screen | grep -qE 'stage|discard' && { echo "  FAIL  read-only patch lists staging keys"; fails=$((fails + 1)); } || echo "  ok    patch legend has no staging keys"
smoke_keys '?'; smoke_keys q
echo "== read-only sources ignore s S u x"
for src in "--mode=show --target=HEAD" "--mode=branch --target=base" "--mode=diff --target=base" "--mode=patch --target=$tmp/x.patch"; do
  smoke_stop; sleep 0.5
  smoke_start 120 24 "$bin" run "$root/opentui/diff.tsx" -- $src "$cwd"
  sleep 2
  for k in s S u x y; do smoke_keys "$k"; done
  smoke_keys Enter; smoke_keys n
  [ "$(state)" = "$s0" ] && echo "  ok    $src untouched" || { echo "  FAIL  $src changed the repository"; fails=$((fails + 1)); }
  smoke_keys q
done
echo "== a target starting with '-' is refused"
for t in --stat -p --output=$tmp/pwn; do
  smoke_stop; sleep 0.5
  smoke_start 120 24 sh -c "$bin run $root/opentui/diff.tsx -- --mode=show --target=$t $cwd; echo EXIT=\$?; sleep 3"
  sleep 2
  smoke_screen | grep -qE "must not start with|EXIT=[1-9]" && echo "  ok    target $t refused" || { echo "  FAIL  target $t"; smoke_screen | sed 's/^/        |/'; fails=$((fails + 1)); }
  [ -e "$tmp/pwn" ] && { echo "  FAIL  --output wrote a file"; fails=$((fails + 1)); }
done
echo
[ "$fails" = 0 ] && echo "live diff_sources: ok" || { echo "live diff_sources: $fails failure(s)"; exit 1; }
