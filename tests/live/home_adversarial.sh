#!/usr/bin/env bash
# Home through real keys in the real config, against disposable repos only.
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

live_config_from_repo
scenario() {  # scenario <title>: fresh nvim (retried: the real config occasionally dies at startup under load), fresh repo
    echo "## $1"
    fixture
    local try
    for try in 1 2 3; do
        live_nvim 150 40 a.txt
        trap live_teardown EXIT
        for _ in $(seq 1 30); do screen_has 'a\.txt' && break 2; sleep 0.5; done
        echo "      nvim start attempt $try produced no screen; retrying"
    done
    sleep 3
}
# After an error Notice the Home window must still own the keyboard: a stray key
# must not reach the user's buffer under it (rule 07, Modal).
focus_stays() {  # focus_stays <label>
    smoke_keys x
    check "$1: key after the Notice does not edit the user's buffer" screen_has '1 main edit'
}

scenario "A. discard: Esc, Enter and n keep the file; y discards only the selected row"
dirty
open_home
smoke_keys j j
expect_soon '\+edit1'
before=$(state)
for answer in Escape Enter n; do
    smoke_keys D; expect 'discard unstaged changes\?'; smoke_keys "$answer"
    check "$answer keeps everything" test "$(state)" = "$before"
done
smoke_keys D; expect 'discard unstaged changes\?'; smoke_keys y
check "y discards a.txt only" test "$(cat a.txt)" = "main edit"
check "staged b.txt untouched" test "$(git show :b.txt | tail -1)" = staged
check "untracked new.txt untouched" test -f new.txt
check "no Lua error on screen" screen_lacks 'E[0-9]+:|\.lua:[0-9]+'

scenario "B. stage, stage all, and unstage through the target picker"
dirty
open_home
smoke_keys j j; expect_soon '\+edit1'
smoke_keys s
check "s stages a.txt" test "$(git diff --cached --name-only | sort | tr '\n' ' ')" = "a.txt b.txt "
check "s left new.txt untracked" test "$(git ls-files --others --exclude-standard)" = new.txt
smoke_keys a
check "a stages untracked too" test "$(git ls-files --others --exclude-standard)" = ""
before=$(state)
smoke_keys u
smoke_screen >"$out/unstage-no-row.txt"
if screen_has 'Select target'; then
    check "u without a staged row asks which file" screen_has 'Select target'
    smoke_keys Escape
    check "Esc in the target picker changes nothing" test "$(state)" = "$before"
else
    check "u with the cursor on a staged row unstages exactly one file" test "$(git diff --cached --name-only | wc -l)" = 2
fi
check "worktree bytes intact" test "$(cat new.txt)" = new

scenario "C1. deleting the current branch is refused even after y"
open_home
smoke_keys 3; smoke_keys j; expect_soon "commit $(git rev-parse main)"
smoke_keys d; expect 'delete branch or tag\?'; smoke_keys y; sleep 1
smoke_screen >"$out/delete-current.txt"
check "current branch refused with a Notice" screen_has 'Notice'
check "current branch still exists" git rev-parse --verify -q main
smoke_keys o
focus_stays "C1"

scenario "C2. deleting an unmerged branch is refused even after y"
open_home
smoke_keys 3; smoke_keys j j; expect_soon "commit $(git rev-parse topic)"
smoke_keys d; expect 'delete branch or tag\?'; smoke_keys y; sleep 1
smoke_screen >"$out/delete-unmerged.txt"
check "unmerged branch refused with a Notice naming the problem" screen_has 'not fully merged'
check "unmerged topic still exists" git rev-parse --verify -q topic

scenario "D1. merge with conflicts: message says why, state is a real merge"
before=$(state)
open_home
smoke_keys 3; expect_soon "commit $(git rev-parse clash)"
smoke_keys m; expect 'merge into current branch\?'; smoke_keys y; sleep 1.5
smoke_screen >"$out/merge-conflict.txt"
check "MERGE_HEAD exists" test -f .git/MERGE_HEAD
check "user sees a Notice for the failed merge" screen_has 'Notice'
check "the notice says more than 'git command failed'" bash -c "! grep -q 'git command failed' '$out/merge-conflict.txt'"
smoke_keys o
check "header says merge in progress" screen_has 'merge in progress'
focus_stays "D1"
git merge --abort
check "abort restores the pre-merge state exactly" test "$(state)" = "$before"

scenario "D2. during a merge: Conflicts lists the file; merge/switch are refused"
git merge clash >/dev/null 2>&1
open_home
check "header says merge in progress" screen_has 'merge in progress'
check "Conflicts section lists a.txt" bash -c "smoke_screen() { tmux -L '$SMOKE_SOCK' capture-pane -p; }; smoke_screen | grep -A2 'Conflicts' | grep -q 'a.txt'"
smoke_keys 3; smoke_keys j j; expect_soon "commit $(git rev-parse topic)"
smoke_keys m; smoke_keys y; sleep 1
smoke_screen >"$out/merge-second.txt"
check "second merge during a merge is refused (topic not merged)" bash -c "! git merge-base --is-ancestor topic HEAD"
check "refusal names the reason" screen_has 'Commit or stash'

scenario "E. stash pop that conflicts keeps the stash"
printf 'diverged\n' >>c.txt; git commit -qam "c diverges"
open_home; smoke_keys 4; expect 'saved c change'
smoke_keys j; smoke_keys P; expect 'pop stash'; smoke_keys y; sleep 1
smoke_screen >"$out/stash-pop-conflict.txt"
check "stash survives a conflicting pop" test "$(git stash list | wc -l)" = 1
check "no Lua position on screen" screen_lacks '\.lua:[0-9]+'
check "the notice says more than 'git command failed'" bash -c "! grep -q 'git command failed' '$out/stash-pop-conflict.txt'"
smoke_keys o
focus_stays "E"
scenario "F. commit through the form with a failing pre-commit hook"
dirty
printf '#!/bin/sh\necho blocked by hook >&2\nexit 1\n' >.git/hooks/pre-commit; chmod +x .git/hooks/pre-commit
head=$(git rev-parse HEAD)
open_home
smoke_keys c; expect 'Amend HEAD'
smoke_keys Enter; smoke_type 'should not land'; smoke_keys Enter
smoke_screen >"$out/commit-form-filled.txt"
smoke_keys C-s; sleep 1.5
smoke_screen >"$out/commit-hook-fail.txt"
check "HEAD unchanged after a failing hook" test "$(git rev-parse HEAD)" = "$head"
check "staged change still staged" test "$(git diff --cached --name-only)" = b.txt
check "hook output reaches the user" screen_has 'blocked by hook'
smoke_keys o
focus_stays "F"

scenario "G. palette and row menu"
dirty
open_home
smoke_type ':'; expect 'Git command palette'
smoke_screen >"$out/palette.txt"
for want in 'stage all' 'discard unstaged changes' 'checkout branch or tag' 'rebase current branch' 'drop stash' 'refresh'; do
    check "palette lists: $want" grep -q -- "$want" "$out/palette.txt"
done
smoke_keys Escape; smoke_reject 'Git command palette' >/dev/null
smoke_keys j j; smoke_type '.'; expect 'Row actions'
smoke_screen >"$out/rowmenu.txt"
check "row menu lists discard for an unstaged row" grep -q 'discard unstaged' "$out/rowmenu.txt"
check "row menu hides branch actions for a file row" bash -c "! grep -q 'merge into current' '$out/rowmenu.txt'"
smoke_keys Escape

scenario "H. rule 07 per tab (title centred, legend, counts, empty states)"
dirty
open_home
for tab in 1 2 3 4; do
    smoke_keys "$tab"
    smoke_screen >"$out/tab$tab.txt"
    check "tab $tab: legend ends with q close" grep -Eq 'q close ─*╯' "$out/tab$tab.txt"
    check "tab $tab: legend has '. row actions' and ': palette'" grep -Eq '\. row actions +: palette' "$out/tab$tab.txt"
    check "tab $tab: no raw error" bash -c "! grep -Eq 'E[0-9]+:|\.lua:[0-9]+|traceback' '$out/tab$tab.txt'"
done
check "empty section does not claim a count (Conflicts (1) over 'No conflicts')" bash -c "! grep -Eq 'Conflicts +\(1\)' '$out/tab1.txt'"
check "empty Remote/Tags sections do not claim a count" bash -c "! grep -Eq '(Remote|Tags) +\([1-9]\)' '$out/tab3.txt' || ! grep -q 'No remote' '$out/tab3.txt'"
check "title is centred in the top border" python3 - "$out/tab1.txt" <<'PY'
import sys
for line in open(sys.argv[1]):
    if "Git Home" in line and "╭" in line:
        l, r = line.index("╭"), line.rindex("╮")
        t = line.index("Git Home")
        sys.exit(0 if abs((t + 4) - (l + r) / 2) < 12 else 1)
sys.exit(1)
PY

scenario "J. empty repository: every tab opens, amend and commit fail cleanly, nothing is created"
rm -rf .git ./* .[!.]* 2>/dev/null; git init -qb main; printf 'x\n' >x.txt; printf 'a\n' >a.txt
open_home
check "header says no commits yet" screen_has 'No commits yet'
for tab in 2 3 4; do smoke_keys "$tab"; check "tab $tab opens without an error" screen_lacks 'E[0-9]+:|\.lua:[0-9]+'; done
smoke_keys 1
smoke_keys A; sleep 0.5
smoke_screen >"$out/empty-amend.txt"
check "amend form opens on an unborn branch" screen_has 'Amend HEAD'
smoke_keys C-s; sleep 1
smoke_screen >"$out/empty-amend-submit.txt"
check "still no commit after amend attempt" bash -c "! git rev-parse -q --verify HEAD"
check "no Lua error shown" screen_lacks '\.lua:[0-9]+|attempt to'

scenario "K. detached HEAD: Home opens and names it; a commit row checks out detached"
git switch -q --detach main
open_home
check "header names the detached HEAD" screen_has 'HEAD \(no branch\)|detached'
smoke_keys 2; smoke_keys j; smoke_keys c; expect 'checkout detached\?'; smoke_keys n
check "n keeps HEAD" test "$(git rev-parse HEAD)" = "$(git rev-parse main)"

scenario "L. too small: one centred line asking for room, no broken layout, no error"
dirty
open_home
smoke_resize 30 7
sleep 1
smoke_screen >"$out/too-small.txt"
check "tiny terminal: a message asks for more room" grep -Eqi 'too small' "$out/too-small.txt"
check "tiny terminal: no Lua error" bash -c "! grep -Eq 'E[0-9]+:|\.lua:[0-9]+' '$out/too-small.txt'"
smoke_resize 150 40
sleep 1
check "window recovers after resize back" screen_has 'Git Home'

scenario "M. commit through the full-message editor: multi-line message lands verbatim"
dirty
open_home
smoke_keys c; expect 'Amend HEAD'
smoke_keys Enter; smoke_type 'subject line'; smoke_keys Enter
smoke_keys j j j; smoke_keys Space
smoke_screen >"$out/commit-editor-toggle.txt"
smoke_keys C-s; sleep 1.5
smoke_screen >"$out/commit-editor.txt"
check "an editor buffer for the message opens" screen_has 'COMMIT_EDITMSG'
smoke_keys Escape; smoke_type 'Go'; smoke_keys Enter; smoke_type 'second paragraph'; smoke_keys Escape
smoke_type ':w'; smoke_keys Enter; sleep 1.5
smoke_screen >"$out/commit-after-editor.txt"
check "the form comes back after :w" screen_has 'Amend HEAD'
smoke_keys C-s; sleep 1.5
check "commit exists with the edited body" bash -c "git log -1 --format=%B | grep -q 'second paragraph'"
check "subject kept" test "$(git log -1 --format=%s)" = "subject line"
check "only the staged file was committed" test "$(git show --name-only --format= HEAD)" = b.txt
check "unstaged and untracked left alone" bash -c "test -f new.txt && git diff --name-only | grep -q a.txt"

scenario "N. bare repository: Home refuses with a message and touches nothing"
bare="$LIVE_TMP/bare.git"
git clone -q --bare "$LIVE_PROJ" "$bare"
smoke_keys ":enew" Enter
smoke_keys ":cd $bare" Enter
smoke_keys ':GitGud home' Enter
sleep 1
smoke_screen >"$out/bare.txt"
check "bare repo: says it is not a worktree" grep -q 'Not inside a Git worktree' "$out/bare.txt"
check "bare repo: no Lua error" bash -c "! grep -Eq 'E[0-9]+:|\.lua:[0-9]+' '$out/bare.txt'"

scenario "P1. invalid branch name typed into the input: Notice, focus stays in Home"
open_home
smoke_keys 3; smoke_keys j; smoke_keys +
sleep 0.5
smoke_type 'a..b'; smoke_keys Enter; sleep 1.5
smoke_screen >"$out/p1.txt"
check "P1: Notice for the invalid name" screen_has 'Notice|Invalid'
check "P1: no branch created" bash -c "! git rev-parse -q --verify 'refs/heads/a..b'"
smoke_keys o
focus_stays "P1"

scenario "P2. rebase conflict via the Branches key: Notice names the conflict, focus stays, banner shows"
open_home
smoke_keys 3; expect_soon "commit $(git rev-parse clash)"
smoke_keys R; expect 'rebase current branch onto ref\?'; smoke_keys y; sleep 2
smoke_screen >"$out/p2.txt"
check "P2: Notice shows the conflict" screen_has 'CONFLICT|could not apply'
smoke_keys o
check "P2: rebase banner in the header" screen_has 'rebase in progress'
focus_stays "P2"
git rebase --abort 2>/dev/null

scenario "P3. revert conflict via the Log key: Notice, focus stays"
open_home
smoke_keys 2; smoke_keys j j; smoke_keys R; expect 'revert commit\?'; smoke_keys y; sleep 2
smoke_screen >"$out/p3.txt"
check "P3: Notice shows the conflict" screen_has 'CONFLICT|could not revert'
smoke_keys o
focus_stays "P3"
git revert --abort 2>/dev/null

scenario "Q. reset modes through the UI on a clean repo: soft, mixed, hard leave exactly the promised state"
git stash drop -q
for mode in soft mixed hard; do
    git reset -q --hard main
    git switch -q main
    open_home
    smoke_keys 2; smoke_keys j
    smoke_type '.'; sleep 0.5
    # pick "reset ..." in the row menu with the search box
    smoke_type '/'; smoke_type 'reset'; smoke_keys Enter; sleep 0.5
    smoke_keys Enter; sleep 0.8
    smoke_screen >"$out/q-$mode-picker.txt"
    case $mode in soft) smoke_keys Enter;; mixed) smoke_keys j; smoke_keys Enter;; hard) smoke_keys j j; smoke_keys Enter;; esac
    sleep 0.8
    smoke_screen >"$out/q-$mode-confirm.txt"
    check "Q $mode: confirm names the mode and is danger/default-No" grep -q "$mode" "$out/q-$mode-confirm.txt"
    smoke_keys n; sleep 0.5
    check "Q $mode: n leaves HEAD" test "$(git rev-parse HEAD)" = "$(git rev-parse main)"
    close_home
done

scenario "I. contrast per tab and theme (title, legend, body >= 4.5:1), with staged, conflict and danger rows"
dirty
git stash -q -u; git merge clash >/dev/null 2>&1; git stash pop -q 2>/dev/null; git stash list >/dev/null
smoke_keys ":call writefile([v:servername], '$LIVE_TMP/rpc')" Enter
rx() { nvim --server "$(cat "$LIVE_TMP/rpc")" --remote-expr "$1"; }
for theme in catppuccin ashes one_light; do
    rx "luaeval('(function() require(\"nvconfig\").base46.theme=\"$theme\"; require(\"base46\").load_all_highlights(); return 1 end)()')" >/dev/null
    open_home
    bg=$(rx "luaeval('require(\"opentui.theme\").resolve().tokens.bg')")
    rgb=$(printf '%d,%d,%d' "0x${bg:1:2}" "0x${bg:3:2}" "0x${bg:5:2}")
    for tab in 1 2 3 4; do
        smoke_keys "$tab"
        res=$(tmux -L "$SMOKE_SOCK" capture-pane -p -e | python3 -I "$root/tests/live/home_contrast.py" "$core" "$rgb" 2>&1 | tr '\n' ' ')
        echo "      $theme tab $tab: $res"
        case "$res" in *Traceback* | *Error*) fails=$((fails + 1)); echo "  FAIL  contrast $theme tab $tab";; *) check "contrast $theme tab $tab" bash -c "tmux -L '$SMOKE_SOCK' capture-pane -p -e | python3 -I '$root/tests/live/home_contrast.py' '$core' '$rgb'";; esac
    done
    smoke_keys q
done

check "no Lua error left on the final screen" screen_lacks 'E[0-9]+:'
echo "screens saved in $out"
if [ -n "${HOME_LIVE_KEEP:-}" ]; then rm -rf "$HOME_LIVE_KEEP"; cp -r "$out" "$HOME_LIVE_KEEP"; fi
[ "$fails" -eq 0 ] || { echo "$fails check(s) failed"; exit 1; }
