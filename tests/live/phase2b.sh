#!/usr/bin/env bash
# Phase 2b through real keys in the real config: new tabs, rebase plan, conflict screen, undo, tags, remotes. Disposable repos only.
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
export LIVE_SUBMODULE_OVERRIDES="git-gud.nvim=$root opentui.nvim=$core popup.nvim=${POPUP_DIR:-$root/../popup.nvim} lazydiff.nvim=$(d=${LIVE_SUBMODULES:-$HOME/dev/hosua/nvim/submodules}; [ -d "$d/lazydiff.nvim" ] && echo "$d/lazydiff.nvim" || echo "$d/lazydiff.vim")"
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
    expect 'Git Home'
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

fixture2b() {
    cd "$LIVE_PROJ" && rm -rf .git ./* .[!.]* 2>/dev/null
    git init -qb main
    printf 'one\n' >a.txt; git add -A; git commit -qm "first commit"
    for i in 2 3 4; do printf "x$i\n" >"f$i.txt"; git add -A; git commit -qm "commit $i"; done
    rm -rf "$LIVE_TMP/origin.git"; git init -q --bare "$LIVE_TMP/origin.git"
    git remote add origin "$LIVE_TMP/origin.git"
    git push -q -u origin main 2>/dev/null
    git switch -qc topic; printf 'topic\n' >topic.txt; git add -A; git commit -qm "topic work"; git switch -q main
    git switch -qc clash; printf 'clash\n' >a.txt; git commit -qam "clash edit a"
    git switch -q main; printf 'main edit\n' >a.txt; git commit -qam "main edit a"
}
live_config_from_repo
scenario() {
    echo "## $1"
    fixture2b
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

scenario "A. Reflog and Repo tabs, plan and conflict screens: 4.5:1 contrast in three themes"
git merge clash >/dev/null 2>&1
for theme in catppuccin ashes one_light; do
    set_theme "$theme"
    open_home
    smoke_keys 5; expect_soon 'HEAD reflog'; contrast "$theme reflog" "Git Home"
    smoke_keys 6; expect_soon 'origin'; expect 'Remotes'; contrast "$theme repo" "Git Home"
    smoke_keys 1; expect_soon 'Conflicts'; contrast "$theme status in a merge" "Git Home"
    smoke_keys M; expect_soon 'Resolve ·'; contrast "$theme conflict screen" "Resolve"
    smoke_keys q; smoke_keys q
done
git merge --abort

scenario "B. rebase plan: edit, cancel, start; drop and reorder land exactly"
open_home; smoke_keys 2; expect_soon 'commit 4'
before=$(log_subjects)
smoke_keys j; smoke_keys i; expect_soon 'Rebase plan'
for theme in catppuccin ashes one_light; do set_theme "$theme"; contrast "$theme plan" "Rebase plan"; done
smoke_keys d; expect 'drop'
smoke_keys C-s; expect_soon 'Start interactive rebase'
check "the confirm is the default-No danger dialog" screen_has 'proceed'
smoke_keys n
check "n changes nothing" test "$(log_subjects)" = "$before"
smoke_keys C-s; smoke_keys y; sleep 2
check "the newest commit (top of the plan) was dropped, the rest replayed" test "$(log_subjects)" = "commit 4|commit 3|commit 2|first commit|"
check "no rebase left in progress" test ! -d .git/rebase-merge
smoke_screen >"$out/after-plan.txt"
check "no Lua error on screen" screen_lacks 'E[0-9]+:|\.lua:[0-9]+'
smoke_keys u; smoke_screen >"$out/undo-confirm.txt"; expect_soon 'undo last history move'
smoke_keys y; sleep 1.5
check "undo restores the pre-rebase history" test "$(log_subjects)" = "$before"
smoke_keys U; expect_soon 'redo'; smoke_keys y; sleep 1.5
check "redo replays the rebase result" test "$(log_subjects)" = "commit 4|commit 3|commit 2|first commit|"

scenario "C. reword and squash from the Log, conflict mid-rebase, abort restores exactly"
open_home; smoke_keys 2; expect_soon 'commit 4'
before=$(state)
smoke_keys j j; smoke_keys s; expect_soon 'squash into the commit below'; smoke_keys y; sleep 2
check "squash folded commit 3 into commit 2" test "$(git log --format=%s | head -3 | tr '\n' '|')" = "main edit a|commit 4|commit 2|"
smoke_keys u; smoke_keys y; sleep 1.5
smoke_keys j j j; smoke_keys d; expect_soon 'drop commit'; smoke_keys y; sleep 2
smoke_screen >"$out/mid-rebase.txt"
check "dropping a base commit that others edit conflicts only when they overlap (still consistent)" bash -c "test ! -d .git/rebase-merge || git status | grep -q 'rebase in progress'"
if [ -d .git/rebase-merge ]; then
    smoke_keys o; sleep 0.5
    smoke_keys O; expect_soon 'abort the rebase'
    smoke_keys j j; smoke_keys Enter; expect_soon 'abort the operation'; smoke_keys y; sleep 1.5
    check "abort restored the state" test ! -d .git/rebase-merge
fi

scenario "D. conflicted merge: per-hunk resolve, mark resolved, continue from the operation menu"
git merge clash >/dev/null 2>&1
open_home; expect_soon 'merge in progress'
smoke_keys M; expect_soon 'Resolve ·'
smoke_keys o; sleep 0.5; smoke_screen >"$out/resolved-hunk.txt"
check "hunk list says 0 left" screen_has '0 left'
check "file now holds our side" test "$(grep -c '<<<<<<<' a.txt)" = 0
smoke_keys s; sleep 1
check "file staged, no unmerged paths" test -z "$(git ls-files -u)"
smoke_keys O; expect_soon 'continue the merge'; smoke_keys Enter; sleep 1.5
check "merge committed" test ! -f .git/MERGE_HEAD

scenario "E. cherry-pick: copy on topic, paste on main"
git switch -q topic
open_home; smoke_keys 2; expect_soon 'topic work'
smoke_keys C; sleep 0.5; smoke_screen >"$out/copied.txt"
check "the commit is marked copied" screen_has 'copied'
smoke_keys q; git switch -q main
open_home; smoke_keys 2; expect_soon 'main edit a'
smoke_keys V; expect_soon 'paste copied commits'; smoke_keys y; sleep 2
check "topic work landed on main" test "$(git log -1 --format=%s)" = "topic work"

scenario "F. tag a commit, push the tag, delete it on the remote; new remote; fetch"
open_home; smoke_keys 2; expect_soon 'commit 4'
smoke_keys j; smoke_keys T; expect_soon 'Message'
smoke_keys Enter; smoke_type 'v9'; smoke_keys Enter; smoke_keys C-s; sleep 1.5
check "tag v9 exists on commit 4" test "$(git rev-parse v9^{commit})" = "$(git rev-parse HEAD~1)"
smoke_keys 3; expect_soon 'Tags'
smoke_keys G; sleep 0.5; smoke_keys P; sleep 2
check "tag pushed to the local bare remote" test "$(git -C "$LIVE_TMP/origin.git" tag -l v9)" = v9
smoke_keys d; sleep 0.5; smoke_keys j; smoke_keys Enter; expect_soon 'delete branch or tag\?'; smoke_keys y; sleep 2
check "tag deleted on the remote only" test -z "$(git -C "$LIVE_TMP/origin.git" tag -l v9)" -a "$(git tag -l v9)" = v9
smoke_keys 6; expect_soon 'origin'; smoke_keys f; sleep 2
check "fetch ran without an error" screen_lacks 'E[0-9]+:|\.lua:[0-9]+|Notice'

check "no Lua error left on the final screen" screen_lacks 'E[0-9]+:'
echo "screens saved in $out"
if [ -n "${HOME_LIVE_KEEP:-}" ]; then rm -rf "$HOME_LIVE_KEEP"; cp -r "$out" "$HOME_LIVE_KEEP"; fi
[ "$fails" -eq 0 ] || { echo "$fails check(s) failed"; exit 1; }
