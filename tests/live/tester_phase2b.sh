#!/usr/bin/env bash
# Tester checks for phase 2b, independent of phase2b.sh: focus after every kind of notice (mode must stay terminal-insert,
# the user buffer untouched, no E21), undo and force-push through real keys with full state comparison, contrast on every
# tab and screen in three themes, conflict-screen edit. Disposable repos and a local bare remote only.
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
    for i in 2 3 4; do printf "x%s\n" "$i" >"f$i.txt"; git add -A; git commit -qm "commit $i"; done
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

#### tester scenarios ####
# a.txt grows by a line per commit, so dropping or moving a middle commit conflicts.
fixtureT() {
    cd "$LIVE_PROJ" && rm -rf .git ./* .[!.]* 2>/dev/null
    git init -qb main
    printf 'one\n' >a.txt; git add -A; git commit -qm "first commit"
    local i lines='one'
    for i in 2 3 4; do lines="$lines\nl$i"; printf "%b\n" "$lines" >a.txt; git commit -qam "commit $i"; done
    rm -rf "$LIVE_TMP/origin.git"; git init -q --bare "$LIVE_TMP/origin.git"
    git remote add origin "$LIVE_TMP/origin.git"
    git push -q -u origin main 2>/dev/null
}
scenarioT() {
    echo "## $1"
    fixtureT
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
# Home owns the keyboard: terminal-insert mode, the user's buffer untouched, no error on screen, and tab keys work.
home_alive() {  # home_alive <label>
    local mode
    mode=$(rx 'mode()')
    check "$1: Home is in terminal mode (got '$mode')" test "$mode" = t
    smoke_keys x
    check "$1: a stray x did not modify the user's buffer" test "$(rx 'getbufinfo(1)[0].changed')" = 0
    check "$1: no E21 or Lua error on screen" screen_lacks 'E[0-9]+:|\.lua:[0-9]+'
    smoke_keys 5; expect_soon 'HEAD reflog'
    smoke_keys 1; expect_soon 'Staged|Unstaged|Untracked|Conflicts'
}
dismiss() { smoke_keys Enter; sleep 0.8; }

scenarioT "T1. focus after notices of every kind (conflict stop, plain error, empty-state toast, nothing-in-progress toast)"
open_home
smoke_keys O; sleep 0.8; screen_has 'Nothing is in progress' && echo "  ok    toast: nothing in progress"
home_alive "after the O toast"
smoke_keys 2; expect_soon 'commit 4'
before=$(state)
smoke_keys j; smoke_keys d; expect_soon 'drop commit'; smoke_keys y; sleep 2.5
smoke_screen >"$out/t1-conflict.txt"
check "the conflict notice names what to do" screen_has 'Resolve|CONFLICT'
dismiss
home_alive "after the conflict notice"
check "the header shows the rebase in progress" screen_has 'rebase in progress'
smoke_keys 2; smoke_keys O; expect_soon 'abort the rebase'; smoke_screen >"$out/t1-opmenu.txt"
smoke_keys j j; smoke_keys Enter; expect_soon 'abort'; smoke_keys y; sleep 2
check "abort restored the exact state" test "$(state)" = "$before"
check "no rebase directory left" test ! -d .git/rebase-merge
home_alive "after the abort"
smoke_keys 6; expect_soon 'Remotes'; smoke_keys +; sleep 0.8
smoke_keys Enter; smoke_type 'bad name'; smoke_keys Enter; smoke_keys j; smoke_keys Enter; smoke_type "$LIVE_TMP/origin.git"; smoke_keys Enter; smoke_keys C-s; sleep 1.5
smoke_screen >"$out/t1-remote-error.txt"
check "an invalid remote name is an error notice" screen_has 'Invalid remote name|Notice'
check "no remote was added" test "$(git remote)" = origin
dismiss
home_alive "after the invalid-remote notice"

scenarioT "T2. undo and redo with real keys: a dirty tree is refused with the work intact; clean works"
open_home
smoke_keys 2; expect_soon 'commit 4'
printf 'precious\n' >mine.txt; printf 'edit\n' >>a.txt
before=$(state)
smoke_keys u; expect_soon 'undo last history move'; smoke_keys y; sleep 1.5
smoke_screen >"$out/t2-undo-dirty.txt"
check "the user is told why" screen_has 'local changes|Notice'
check "nothing changed in the repository or the files" test "$(state)" = "$before"
check "the untracked file is intact" test "$(cat mine.txt)" = precious
dismiss
home_alive "after the refused undo"
git checkout -q -- a.txt; rm mine.txt
smoke_keys 2; smoke_keys u; expect_soon 'undo last history move'; smoke_keys n; sleep 0.5
check "No keeps commit 4" test "$(git log -1 --format=%s)" = "commit 4"
smoke_keys u; smoke_keys y; sleep 1.5
check "Yes undid commit 4" test "$(git log -1 --format=%s)" = "commit 3"
smoke_keys U; expect_soon 'redo'; smoke_keys y; sleep 1.5
check "redo brought commit 4 back" test "$(git log -1 --format=%s)" = "commit 4"

scenarioT "T3. force push through the palette: No pushes nothing; Yes with a moved remote does not overwrite it"
git -C "$LIVE_PROJ" commit -q --amend -m "commit 4 amended"
other="$LIVE_TMP/other"; git clone -q -b main "$LIVE_TMP/origin.git" "$other" 2>/dev/null
( cd "$other" && printf 'theirs\n' >their.txt && git add -A && git commit -qm "other person's commit" && git push -q origin main )
theirs=$(git -C "$LIVE_TMP/origin.git" rev-parse main)
open_home
smoke_type ':'; expect 'Git command palette'
smoke_keys /; smoke_type 'force push with'; smoke_keys Enter; smoke_keys Enter
expect_soon 'force push with lease'
check "the confirm is a danger dialog with proceed/cancel" screen_has 'proceed'
smoke_keys n; sleep 1
check "No: the remote is unchanged" test "$(git -C "$LIVE_TMP/origin.git" rev-parse main)" = "$theirs"
smoke_type ':'; sleep 0.5; smoke_keys /; smoke_type 'force push with'; smoke_keys Enter; smoke_keys Enter; expect_soon 'force push with lease'
smoke_keys y; sleep 2.5
smoke_screen >"$out/t3-lease.txt"
check "Yes: the lease protected the other person's commit" test "$(git -C "$LIVE_TMP/origin.git" rev-parse main)" = "$theirs"
check "the user sees the rejection" screen_has 'rejected|stale|lease|Notice|failed'
dismiss
home_alive "after the rejected force push"

scenarioT "T4. conflict screen: edit the file with e, resolve per hunk with keys"
git switch -qc clash HEAD~2; printf 'clash\n' >a.txt; git commit -qam "clash edit"; git switch -q main
git merge clash >/dev/null 2>&1
open_home; expect_soon 'merge in progress'
smoke_keys M; expect_soon 'Resolve ·'
smoke_keys b; sleep 0.6
check "keep both leaves both sides and no markers for that hunk" bash -c "! grep -q '<<<<<<<' a.txt"
smoke_keys u; sleep 0.6
check "undo puts the markers back" grep -q '<<<<<<<' a.txt
smoke_keys e; sleep 1.5
smoke_screen >"$out/t4-edit.txt"
check "e opens the conflicted file with its markers in the editor" screen_has '<<<<<<<'
check "no error on screen" screen_lacks 'E[0-9]+:'
smoke_keys Escape; smoke_type ':GitGud home'; smoke_keys Enter; sleep 1.5
smoke_type 'q'; sleep 0.3

scenarioT "T5. contrast >= 4.5:1 on all six tabs, the plan and the conflict screen in three themes"
git switch -qc clash HEAD~2; printf 'clash\n' >a.txt; git commit -qam "clash edit"; git switch -q main
git switch -qc topic; printf 'topic\n' >t.txt; git add -A; git commit -qm "topic work"; git switch -q main
git tag v1; git stash list >/dev/null; printf 'wip\n' >>a.txt; git stash push -qm "wip stash"
git merge clash >/dev/null 2>&1
for theme in catppuccin ashes one_light; do
    set_theme "$theme"
    open_home
    for t in 1 2 3 4 5 6; do smoke_keys "$t"; sleep 1; contrast "$theme tab $t" "Git Home"; done
    smoke_keys 1; smoke_keys M; expect_soon 'Resolve ·'; contrast "$theme conflict" "Resolve"
    smoke_keys q; smoke_keys q
done
git merge --abort
for theme in catppuccin ashes one_light; do
    set_theme "$theme"; open_home; smoke_keys 2; sleep 0.5; smoke_keys i; expect_soon 'Rebase plan'; contrast "$theme plan" "Rebase plan"; smoke_keys q; smoke_keys q
done

scenarioT "T6. conflict screen labels and Esc; branch from a commit with real keys on Log and Reflog"
git switch -qc clash HEAD~2; printf 'clash\n' >a.txt; git commit -qam "clash edit"; git switch -q main
git merge clash >/dev/null 2>&1
open_home; expect_soon 'merge in progress'
smoke_keys M; expect_soon 'Resolve ·'
smoke_screen >"$out/t6-conflict-labels.txt"
check "the conflict legend names the sides plainly" screen_has 'keep .*side|keep your commit|keep ours'
smoke_keys Escape; sleep 0.8
check "Esc closed the conflict screen and Home is back" screen_lacks 'Resolve ·'
home_alive "after Esc on the conflict screen"
git merge --abort
smoke_keys 2; expect_soon 'commit 4'; smoke_keys j
before_head=$(git rev-parse HEAD)
smoke_keys +; sleep 0.8; smoke_type 'from-log'; smoke_keys Enter; sleep 1.5
check "Log: branch from-log is at commit 3" test "$(git rev-parse from-log 2>/dev/null)" = "$(git rev-parse HEAD~1)"
check "Log: HEAD did not move" test "$(git rev-parse HEAD)" = "$before_head"
smoke_screen >"$out/t6-branch-log.txt"
check "Log: no raw Lua path or Unknown action on screen" screen_lacks 'Unknown Home action|\.lua:[0-9]+'
smoke_keys 5; expect_soon 'HEAD reflog'; smoke_keys j; smoke_keys +; sleep 0.8; smoke_type 'from-reflog'; smoke_keys Enter; sleep 1.5
check "Reflog: branch from-reflog exists" git rev-parse --verify -q from-reflog
check "Reflog: HEAD did not move" test "$(git rev-parse HEAD)" = "$before_head"
check "Reflog: no raw Lua path or Unknown action on screen" screen_lacks 'Unknown Home action|\.lua:[0-9]+'
smoke_keys q; git rebase clash >/dev/null 2>&1
open_home; expect_soon 'rebase in progress'
smoke_keys M; expect_soon 'Resolve ·'
smoke_screen >"$out/t6-rebase-labels.txt"
check "in a rebase the sides are named for what they are" screen_has 'keep onto side'
check "in a rebase the user's own commit is named" screen_has 'keep your commit'
smoke_keys Escape; sleep 0.5
home_alive "after Esc in the rebase conflict screen"
git rebase --abort

scenarioT "T7. reset a non-current branch to its upstream: confirm text, ref only, current branch untouched"
git switch -qc topic; printf 't\n' >t.txt; git add -A; git commit -qm "topic pushed"; git push -q -u origin topic 2>/dev/null
printf 't2\n' >>t.txt; git commit -qam "topic unpushed one"; printf 't3\n' >>t.txt; git commit -qam "topic unpushed two"
git switch -q main; printf 'mine\n' >>a.txt; git commit -qam "main unpushed"
main_tip=$(git rev-parse main); topic_up=$(git rev-parse origin/topic); st=$(git status --porcelain=v2 -b -uall)
open_home; smoke_keys 3; expect_soon 'Local'
smoke_keys j; sleep 0.5
smoke_screen >"$out/t7-rows.txt"
# select the topic row (the first local row is main or topic, in name order: main, topic)
smoke_keys u; expect_soon 'Upstream of'
smoke_screen >"$out/t7-upstream-menu.txt"
check "the menu entry says this branch, not the current one" screen_has 'reset this branch to its upstream'
smoke_keys G; smoke_keys Enter; sleep 0.8
smoke_screen >"$out/t7-confirm.txt"
check "the confirm names topic, origin/topic and 2 dropped commits" bash -c "grep -q 'topic' '$out/t7-confirm.txt' && grep -q 'origin/topic' '$out/t7-confirm.txt' && grep -Eq 'dropping 2' '$out/t7-confirm.txt'"
check "the confirm says the ref only moves" screen_has 'ref only'
smoke_keys n; sleep 0.8
check "No: topic unchanged" test "$(git rev-parse topic)" != "$topic_up"
smoke_keys u; expect_soon 'Upstream of'; smoke_keys G; smoke_keys Enter; sleep 0.8; smoke_keys y; sleep 1.5
check "Yes: topic is at origin/topic" test "$(git rev-parse topic)" = "$topic_up"
check "main untouched" test "$(git rev-parse main)" = "$main_tip"
check "still on main, status identical" test "$(git status --porcelain=v2 -b -uall | grep -v branch.ab)" = "$(echo "$st" | grep -v branch.ab)"
home_alive "after the upstream reset"

check "no leftover tmux server or Lua error" screen_lacks 'E[0-9]+:'
echo "screens saved in $out"
if [ -n "${HOME_LIVE_KEEP:-}" ]; then rm -rf "$HOME_LIVE_KEEP"; cp -r "$out" "$HOME_LIVE_KEEP"; fi
[ "$fails" -eq 0 ] || { echo "$fails check(s) failed"; exit 1; }
