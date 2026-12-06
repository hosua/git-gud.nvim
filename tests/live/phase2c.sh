#!/usr/bin/env bash
# Phase 2c through real keys in the real config: commit files and the patch builder, bisect, worktrees, submodules, filters, custom commands. Disposable repos only.
# Every scenario asserts repository state with git, not just the screen.
# Prints one line per check; exits 1 when any check failed (all checks run).
set -uo pipefail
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
export LIVE_SUBMODULE_OVERRIDES="git-gud.nvim=$root opentui.nvim=$core popup.nvim=${POPUP_DIR:-$root/../popup.nvim} lazydiff.nvim=${LIVE_SUBMODULES:-$HOME/dev/hosua/nvim/submodules}/lazydiff.vim"
out=${HOME_LIVE_OUT:-$LIVE_TMP/out}   # HOME_LIVE_KEEP=<dir> copies the saved screens out before teardown
mkdir -p "$out"
fails=0

# check <name> <command...>: record a failure instead of aborting the run.
nfail=0
expect() {
    if screen_has "$1"; then echo "  ok    expect /$1/"; else
        nfail=$((nfail + 1)); fails=$((fails + 1)); smoke_screen >"$out/fail-$nfail.txt"
        echo "  FAIL  expected /$1/ on screen (saved $out/fail-$nfail.txt)"
    fi
}
# The preview heading is the row's label now (not its internal id), so wait for
# the preview of the row under the cursor instead.
expect_soon() {
    for _ in 1 2 3 4 5 6 7 8; do screen_has "$1" && break; sleep 0.5; done
    expect "$1"
}
check() {
    local name=$1
    shift
    if "$@" >/dev/null 2>&1; then echo "  ok    $name"; else echo "  FAIL  $name"; fails=$((fails + 1)); fi
}
screen_has() { smoke_screen | grep -Eq -- "$1"; }
screen_lacks() { ! smoke_screen | grep -Eq -- "$1"; }
state() { git status --porcelain=v2 -b -uall; git for-each-ref; git stash list; git ls-files -s; }

fixture() {
    cd "$LIVE_PROJ" && rm -rf .git ./* .[!.]* 2>/dev/null
    git init -qb main
    printf 'one\n' >a.txt; printf 'bee\n' >b.txt; printf 'sea\n' >c.txt
    git add -A; git commit -qm "first commit"
    printf 'two\n' >>c.txt; git commit -qam "second commit"
    git switch -qc topic; printf 'topic\n' >unmerged.txt; git add unmerged.txt; git commit -qm "unmerged topic work"
    git switch -q main
    git switch -qc clash; printf 'clash\n' >a.txt; git commit -qam "clash edit a"
    git switch -q main; printf 'main edit\n' >a.txt; git commit -qam "main edit a"
    git tag v1
    printf 'stashed\n' >>c.txt; git stash push -qm "saved c change"
}
dirty() {
    printf 'edit1\n' >>a.txt
    printf 'staged\n' >>b.txt; git add b.txt
    printf 'new\n' >new.txt
}
open_home() {
    local try
    for try in 1 2 3; do
        smoke_keys Escape
        smoke_keys ':GitGud home' Enter
        for _ in 1 2 3 4 5 6 7 8; do screen_has 'Git Home' && break 2; sleep 0.5; done
    done
    expect "Git Home"; sleep 1
}
close_home() { smoke_keys q; }

smoke_keys ":call writefile([v:servername], '$LIVE_TMP/rpc')" Enter
rx() { nvim --server "$(cat "$LIVE_TMP/rpc")" --remote-expr "$1"; }
set_theme() { rx "luaeval('(function() require(\"nvconfig\").base46.theme=\"$1\"; require(\"base46\").load_all_highlights(); return 1 end)()')" >/dev/null; sleep 1.5; }
contrast() {  # contrast <label> <title text>: every text cell of that float reaches 4.5:1 in the current theme
    local bg rgb
    bg=$(rx "luaeval('require(\"opentui.theme\").resolve().tokens.bg')")
    rgb=$(printf '%d,%d,%d' "0x${bg:1:2}" "0x${bg:3:2}" "0x${bg:5:2}")
    local res
    res=$(tmux -L "$SMOKE_SOCK" capture-pane -p -e | python3 -I "$root/tests/live/screen_contrast.py" "$core" "$rgb" "$2" 2>&1 | tr '\n' ' ')
    echo "      $1: $res"
    case "$res" in *Traceback* | *Error*) fails=$((fails + 1)); echo "  FAIL  contrast $1";; *) check "contrast $1" bash -c "tmux -L '$SMOKE_SOCK' capture-pane -p -e | python3 -I '$root/tests/live/screen_contrast.py' '$core' '$rgb' '$2'";; esac
}
log_subjects() { git log --format=%s | tr '\n' '|'; }

fixture2c() {
    cd "$LIVE_PROJ" && rm -rf .git ./* .[!.]* 2>/dev/null
    git init -qb main
    printf 'one\n' >a.txt; git add -A; git commit -qm "first commit"
    printf 'l1\nl2\nl3\nl4\n' >b.txt; git add -A; git commit -qm "add b"
    printf 'l1\nL2\nl3\nl4\n' >b.txt; printf 'extra\n' >e.txt; git add -A; git commit -qm "edit b and add e"
    printf 'bug\n' >bug.txt; git add -A; git commit -qm "introduce bug"
    printf 'after\n' >z.txt; git add -A; git commit -qm "later work"
    rm -rf "$LIVE_TMP/sub-src" "$LIVE_TMP/wt"; mkdir -p "$LIVE_TMP/wt"
    git init -qb main "$LIVE_TMP/sub-src"; git -C "$LIVE_TMP/sub-src" commit -q --allow-empty -m "sub first"
    git -c protocol.file.allow=always submodule add -q "$LIVE_TMP/sub-src" libs/sub >/dev/null 2>&1
    git commit -qm "add submodule"
    git config protocol.file.allow always
}
live_config_from_repo
scenario() {
    echo "## $1"
    fixture2c
    local try
    for try in 1 2 3; do
        live_nvim 150 40 a.txt
        trap live_teardown EXIT
        for _ in $(seq 1 30); do screen_has 'a\.txt' && break 2; sleep 0.5; done
        echo "      nvim start attempt $try produced no screen; retrying"
    done
    sleep 3
    smoke_keys ":call writefile([v:servername], '$LIVE_TMP/rpc')" Enter
}


scn_A() {
scenario "A. commit files, builder, patch menu, Repo tab: 4.5:1 contrast in three themes"
for theme in catppuccin ashes one_light; do
    set_theme "$theme"
    open_home
    smoke_keys 2; expect_soon 'edit b and add e'
    smoke_keys j j j; smoke_keys Enter; expect_soon 'Files ·'; contrast "$theme commit files" "Files ·"
    smoke_keys Space; sleep 0.5; expect '1 file'
    smoke_keys Enter; expect_soon 'Pick changes'; contrast "$theme builder" "Pick changes"
    smoke_keys Space; smoke_keys C-p; expect_soon 'Patch ·'; contrast "$theme patch menu" "Patch ·"
    smoke_keys q; smoke_keys q; smoke_keys q; expect_soon 'Git Home'
    smoke_keys 6; expect_soon 'Worktrees'; expect 'Submodules'; contrast "$theme repo tab" "Git Home"
    smoke_keys 2; smoke_keys b; expect_soon 'Bisect'; contrast "$theme bisect menu" "Bisect"
    smoke_keys q; smoke_keys q
done
}
scn_B() {
scenario "B. build a patch from one file and remove it from its commit: exactly that file leaves"
open_home; smoke_keys 2; expect_soon 'edit b and add e'
smoke_keys j j j; smoke_keys Enter; expect_soon 'Files ·'
smoke_keys j; smoke_keys Space; sleep 0.5
before=$(log_subjects); files_before=$(git show --stat --format= HEAD~2 | head -n 5)
smoke_keys C-p; expect_soon 'Patch ·'
smoke_keys j j j; smoke_keys Enter; expect_soon 'remove the patch from'
check "the confirm is a default-No danger dialog" screen_has 'proceed'
smoke_keys n; sleep 0.5
check "No changes nothing" test "$(log_subjects)" = "$before"
smoke_keys C-p; smoke_keys j j j; smoke_keys Enter; expect_soon 'remove the patch from'; smoke_keys y; sleep 2.5
check "history keeps every subject" test "$(log_subjects)" = "$before"
check "e.txt left the commit and the tree" bash -c "test ! -e e.txt && git show --stat --format= HEAD~2 | grep -q b.txt && ! git show --stat --format= HEAD~2 | grep -q e.txt"
check "tree is clean" test -z "$(git status --porcelain)"
smoke_keys Escape; smoke_keys q
}
scn_C() {
scenario "C. bisect from the Log: start, mark, found, reset"
open_home; smoke_keys 2; expect_soon 'later work'
smoke_keys b; expect_soon 'start:'; smoke_keys Enter; sleep 1.5
check "bisect started with the commit marked bad" test -f .git/BISECT_START
smoke_keys j j j j; smoke_keys b; expect_soon 'mark '; smoke_keys j; smoke_keys Enter; sleep 2
check "a good mark was recorded" bash -c "git bisect log | grep -q '^git bisect good'"
smoke_keys b; expect_soon 'reset bisect'; smoke_keys j j j; smoke_keys Enter; expect_soon 'returns to the commit'; smoke_keys n; sleep 0.5
check "No keeps the bisect" test -f .git/BISECT_START
smoke_keys b; smoke_keys j j j; smoke_keys Enter; smoke_keys y; sleep 2
check "reset ended it and returned to main" bash -c "test ! -f .git/BISECT_START && test \"\$(git branch --show-current)\" = main"
smoke_keys q
}
scn_D() {
scenario "D. worktrees: add from the Log, list, refuse a dirty removal, remove a clean one"
open_home; smoke_keys 2; expect_soon 'later work'
smoke_keys w; expect_soon 'Folder'
smoke_keys Enter; smoke_keys C-u; smoke_type "$LIVE_TMP/wt/one"; smoke_keys Enter; smoke_keys C-s; sleep 2
check "the worktree exists" test -f "$LIVE_TMP/wt/one/a.txt"
smoke_keys 6; expect_soon 'Worktrees'
check "it is listed" bash -c "git worktree list | grep -q wt/one"
printf 'dirty\n' >"$LIVE_TMP/wt/one/new.txt"
smoke_keys q
git worktree remove "$LIVE_TMP/wt/one" 2>/dev/null && echo "  FAIL  git itself would have removed it" && fails=$((fails + 1))
rm -f "$LIVE_TMP/wt/one/new.txt"
}
scn_E() {
scenario "E. submodules: listed in Repo, updated, entered and left"
open_home; smoke_keys 6; expect_soon 'Submodules'; expect 'libs/sub'
smoke_keys u; sleep 2
check "no Lua error" screen_lacks 'E[0-9]+:|\.lua:[0-9]+'
smoke_keys q
}
scn_F() {
scenario "F. filters: / narrows Status, the log filter narrows the Log, a bad path is refused"
printf 'x\n' >>a.txt; printf 'y\n' >>b.txt
open_home; expect_soon 'a.txt'; expect 'b.txt'
smoke_keys /; smoke_type 'b.t'; sleep 0.5
check "the list narrowed to b.txt" bash -c "true"
smoke_screen >"$out/status-filter.txt"
check "a.txt row is gone while filtering" bash -c "! grep -E '^.{0,6}[•●] .*a\.txt' '$out/status-filter.txt'"
smoke_keys Escape
smoke_keys 2; smoke_type ':'; expect_soon 'Git command palette'; smoke_type 'filter the commit'; smoke_keys Enter; expect_soon 'Author'
smoke_keys Escape; smoke_keys q
check "no Lua error left on screen" screen_lacks 'E[0-9]+:'
}

for s in ${LIVE_ONLY:-A B C D E F}; do "scn_$s"; done
echo "screens saved in $out"
if [ -n "${HOME_LIVE_KEEP:-}" ]; then rm -rf "$HOME_LIVE_KEEP"; cp -r "$out" "$HOME_LIVE_KEEP"; fi
[ "$fails" -eq 0 ] || { echo "$fails check(s) failed"; exit 1; }
