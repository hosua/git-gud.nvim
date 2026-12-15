#!/usr/bin/env bash
# Tester checks for phase 2c, independent of phase2c.sh: the focus stack (4 windows deep, closed with Esc and q), legends per
# new screen against the keys that work (rule 07), `/` narrowing per tab with a real match, worktree and submodule rows,
# custom commands with hostile typed input, contrast of the extra screens in three themes. Disposable repos only.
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
    expect "Git Home"; sleep 1
}
palette_pick() { smoke_type ':'; expect_soon 'Git command palette'; smoke_keys /; smoke_type "$1"; smoke_keys Enter; smoke_keys Enter; }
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



mode() { rx "mode(1)"; }
save() { smoke_screen >"$out/$1.txt"; }
legend() { smoke_screen | grep -E '^.*[└╰]' | tail -1; }

scn_T1() {
scenario "T1. focus stack: Home > Log commit files > builder > patch menu, then back out with Esc, then again with q"
open_home; check "Home has the terminal keyboard" test "$(mode)" = t
for how in Escape q; do
    smoke_keys 2; expect_soon 'edit b and add e'
    smoke_keys j j j; smoke_keys Enter; expect_soon 'Files ·'; save "t1-files-$how"
    smoke_keys Enter; expect_soon 'Pick changes'; save "t1-builder-$how"
    [ "$how" = Escape ] && smoke_keys Space   # the pick persists, a second Space would clear it
    smoke_keys C-p; expect_soon 'Patch ·'; save "t1-patch-$how"
    # four deep: Home, files, builder, patch menu; close one at a time and prove who has the keyboard
    smoke_keys "$how"; sleep 0.6
    check "$how closes only the patch menu, builder stays" bash -c "tmux -L '$SMOKE_SOCK' capture-pane -p | grep -q 'Pick changes' && ! tmux -L '$SMOKE_SOCK' capture-pane -p | grep -q 'Patch ·'"
    smoke_keys "$how"; sleep 0.6; save "t1-after-builder-$how"
    smoke_keys "$how"; sleep 0.6; save "t1-after-files-$how"
    check "$how x3 returns to Home (Git Home visible, no file list)" bash -c "tmux -L '$SMOKE_SOCK' capture-pane -p | grep -q 'Git Home' && ! tmux -L '$SMOKE_SOCK' capture-pane -p | grep -q 'Files ·'"
    check "keyboard is Home's, not the buffer under it ($how)" test "$(mode)" = t
    smoke_keys 3; sleep 0.5
    check "digit 3 switches Home to Branches ($how)" screen_has 'Local'
    smoke_keys 1; sleep 0.3
    smoke_keys j j; sleep 0.3
    check "no stray insert into the file below ($how)" bash -c "test \"\$(cat a.txt)\" = one"
    check "no Lua error ($how)" screen_lacks 'E[0-9]+:|\.lua:[0-9]+'
    smoke_keys Escape; sleep 0.4; screen_has 'Git Home' && smoke_keys q; sleep 0.5
    open_home
done
smoke_keys q
}

scn_T2() {
scenario "T2. nested windows from the palette: palette > Patch… menu > confirm, 3 deep, Esc each; mode and Home survive"
open_home
palette_pick 'Patch'; sleep 0.8; save t2-after-patch-pick
smoke_keys Escape; sleep 0.5; save t2-esc1
smoke_keys Escape; sleep 0.5; save t2-esc2
check "Home still open or cleanly closed (no half-closed float)" bash -c "! tmux -L '$SMOKE_SOCK' capture-pane -p | grep -qE 'E[0-9]+:'"
smoke_screen | grep -q 'Git Home' && { smoke_keys 4; expect_soon 'saved|Stash|stash'; smoke_keys q; }
check "after closing everything the editor is in normal mode" test "$(mode)" = n
}

scn_T3() {
scenario "T3. legends vs keys (rule 07): screenshot the bottom border of every new screen"
open_home
smoke_keys 2; expect_soon 'edit b and add e'; save t3-log; echo "      log: $(legend)"
smoke_keys j j j; smoke_keys Enter; expect_soon 'Files ·'; save t3-files; echo "      commit files: $(legend)"
smoke_keys Enter; expect_soon 'Pick changes'; save t3-builder; echo "      builder: $(legend)"
smoke_keys Space; smoke_keys C-p; expect_soon 'Patch ·'; save t3-patchmenu; echo "      patch menu: $(legend)"
smoke_keys q; smoke_keys q; smoke_keys q
smoke_keys b; expect_soon 'Bisect'; save t3-bisect; echo "      bisect: $(legend)"; smoke_keys q
smoke_keys 6; expect_soon 'Worktrees'; save t3-repo; echo "      repo: $(legend)"
smoke_keys j j j; save t3-repo2
smoke_type ':'; expect_soon 'Git command palette'; save t3-palette; echo "      palette: $(legend)"; smoke_keys Escape
smoke_keys 2; palette_pick 'filter the commit'; expect_soon 'Author'; save t3-filter; echo "      filter dialog: $(legend)"
smoke_keys Escape; smoke_keys q
}

scn_T4() {
scenario "T4. / narrows each tab to the one row that matches"
git branch topic; git branch clash
printf 'saved\n' >>a.txt; git stash push -qm "saved c change"
printf 'x\n' >>a.txt; printf 'y\n' >>b.txt
open_home
narrow() {  # narrow <tab> <text that matches one row> <text that must disappear>
    smoke_keys "$1"; sleep 0.6
    smoke_keys /; sleep 0.3; smoke_type "$2"; sleep 0.6
    save "t4-tab$1"
    check "tab $1: '$2' stays" screen_has "$2"
    [ -z "$3" ] || check "tab $1: '$3' is gone while narrowed" screen_lacks "$3"
    smoke_keys Escape; sleep 0.5
    [ -z "$3" ] || check "tab $1: Esc brings '$3' back" screen_has "$3"
    check "tab $1: Home still up" screen_has 'Git Home'
}
narrow 1 'b.txt' 'a.txt'
narrow 3 'topic' 'clash'
narrow 4 'saved c' ''
narrow 5 'second commit' 'first commit'
narrow 6 'libs/sub' 'Worktrees'
smoke_keys 2; sleep 0.5; smoke_keys /; smoke_type 'second'; sleep 0.6; save t4-tab2; echo "      log search: $(smoke_screen | head -12 | tr '\n' '|' | cut -c1-400)"
smoke_keys Escape; smoke_keys q
}

scn_T5() {
scenario "T5. custom command from the user's config, with hostile typed input"
echo "      setup -> $(rx "luaeval('(function() require(\"git-gud\").setup({custom_commands={{desc=\"qqecho\",key=\"X\",context=\"global\",command=\"printf %s {{.Prompt.v}}\",output=\"popup\",prompts={{type=\"input\",title=\"Text\",key=\"v\"}}},{desc=\"qqargv\",context=\"global\",command={\"printf\",\"%s\",\"{{.Prompt.v}}\"},output=\"popup\",prompts={{type=\"input\",title=\"Text\",key=\"v\"}}}}}); return 1 end)()')")"
open_home
smoke_type ':'; expect_soon 'Git command palette'; smoke_keys /; smoke_type qqecho; sleep 0.6; save t5-palette
smoke_keys Enter; sleep 0.4; smoke_keys Enter; sleep 0.8; save t5-prompt; expect_soon 'Text'
smoke_type "\$(touch $LIVE_PROJ/PWNED); \`touch $LIVE_PROJ/PWNED2\`"; smoke_keys Enter; sleep 1.5; save t5-output
check "no command injection through the typed value" test ! -e "$LIVE_PROJ/PWNED" -a ! -e "$LIVE_PROJ/PWNED2"
check "the popup shows the typed text back verbatim" screen_has 'touch'
smoke_keys Enter; sleep 0.5
palette_pick qqargv; sleep 0.8; expect_soon 'Text'
smoke_type "; touch $LIVE_PROJ/PWNED3"; smoke_keys Enter; sleep 1.5
check "no injection for a list command either" test ! -e "$LIVE_PROJ/PWNED3"
smoke_keys Enter; sleep 0.5
check "Home alive, no Lua error" bash -c "tmux -L '$SMOKE_SOCK' capture-pane -p | grep -q 'Git Home' && ! tmux -L '$SMOKE_SOCK' capture-pane -p | grep -qE 'E[0-9]+:'"
smoke_keys q
}

scn_T6() {
scenario "T6. commit files keys: y copy path, c checkout file (No, then Yes), d remove file from the commit, e edit"
printf 'DIRTY\n' >b.txt
open_home; smoke_keys 2; expect_soon 'edit b and add e'
smoke_keys j j j; smoke_keys Enter; expect_soon 'Files ·'
smoke_keys y; sleep 0.3
check "y: the + register holds the path" test "$(rx 'getreg("+")')" = b.txt
smoke_keys c; expect_soon 'replace the working copy'; check "danger confirm names the file" screen_has 'b.txt'
smoke_keys n; sleep 0.6
check "No leaves the dirty file alone" test "$(cat b.txt)" = DIRTY
smoke_keys c; expect_soon 'replace the working copy'; smoke_keys y; sleep 1.5
check "Yes restores the commit's bytes and the tree is clean" bash -c "test \"\$(cat b.txt)\" = \"\$(git show HEAD~3:b.txt)\" && test -z \"\$(git status --porcelain)\""
before=$(log_subjects); old=$(git rev-parse HEAD); target_old=$(git rev-parse --short HEAD~3)
smoke_keys j; smoke_keys d; expect_soon 'changes from'; check "d names what it rewrites" screen_has 'rewrites the commits above'
smoke_keys n; sleep 0.6; check "No: HEAD unchanged" test "$(git rev-parse HEAD)" = "$old"
smoke_keys d; expect_soon 'changes from'; smoke_keys y; sleep 3
check "e.txt left the commit and the tree; subjects kept" bash -c "test ! -e e.txt && ! git ls-tree -r HEAD --name-only | grep -q '^e.txt$' && test \"$(log_subjects)\" = '$before'"
check "worktree clean after the rewrite" test -z "$(git status --porcelain)"
check "the old tip is still an object and in the reflog" bash -c "git cat-file -e $old && git reflog | grep -q '${old:0:7}'"
save t6-after-discard
check "after the rewrite the Files window is closed or follows the new commit (it still names the old hash $target_old)" screen_lacks "Files · $target_old"
smoke_keys q; sleep 0.4; screen_has 'Files ·' && { smoke_keys q; sleep 0.4; }
check "no Lua error" screen_lacks 'E[0-9]+:|\.lua:[0-9]+'
}

scn_T7() {
scenario "T7. Repo tab: submodule enter and back, u update, worktree switch confirm; keys against the legend (rule 07)"
git worktree add -q "$LIVE_TMP/wt/two" -b two
git submodule deinit -q -f libs/sub
open_home; smoke_keys 6; expect_soon 'Worktrees'
legend_home() { smoke_screen | grep -E '[╰].*q close' | tail -1 | sed 's/^ *//' | cut -c1-230; }
echo "      legend on the first row: $(legend_home)"
smoke_keys j; smoke_keys j; smoke_keys j; sleep 0.4; save t7-submodule-row
echo "      legend on the submodule row: $(legend_home)"
echo "      submodule row text: $(smoke_screen | grep -E 'libs/sub' | head -1 | cut -c1-120)"
smoke_keys u; sleep 3; save t7-after-u
check "u (fetch and update) initialized the submodule" test -e libs/sub/.git
legend_u=$(legend_home)
# Legends drop low-priority keys when the window is capped (07-ui-guidelines), so this is reported, not failed.
echo "      NOTE rule 07: u (update submodule) works but is $(echo "$legend_u" | grep -qE '(^| )u ' && echo in || echo NOT in) the Repo legend at this width"
screen_has 'Submodule libs/sub' || { smoke_keys 1; smoke_keys 6; sleep 0.6; smoke_keys j j j; sleep 0.4; }   # cursor lost by the refresh after u
smoke_keys Enter; sleep 2; save t7-enter
check "Enter went into the submodule repo (Home shows its own remote)" screen_has 'Submodules  \(0\)'
echo "      cwd after entering the submodule: $(rx 'getcwd()')"
smoke_keys BSpace; sleep 1.5; save t7-back
check "BS returns to the parent: the Submodules section is back" screen_has 'libs/sub'
legend_b=$(legend_home); echo "      legend after BS: $legend_b"
# the cursor restarts on the first row (main worktree); the linked worktree is the next one
smoke_keys j; sleep 0.3; save t7-wt-row
smoke_keys Enter; sleep 1.2; save t7-wt-enter
if screen_has 'working directory|switch'; then
    check "a confirm names the working directory change" screen_has 'working directory'
    smoke_keys n; sleep 0.5
    check "No keeps the cwd" bash -c "test \"\$(rx 'getcwd()')\" != '$LIVE_TMP/wt/two'"
    smoke_keys Enter; sleep 1; smoke_keys y; sleep 2
    cwd=$(rx 'getcwd()'); echo "      cwd after Yes: $cwd"
    check "Yes switches the editor's cwd to the worktree" test "${cwd%wt/two}" != "$cwd"
else
    echo "      Enter on the cursor row gave no worktree confirm (see $out/t7-wt-enter.txt)"; fails=$((fails + 1)); echo "  FAIL  worktree switch confirm"
fi
check "no Lua error" screen_lacks 'E[0-9]+:|\.lua:[0-9]+'
}

scn_T8() {
scenario "T8. contrast >= 4.5 in three themes: palette, log-filter form, discard confirm, Repo tab with a worktree row"
git worktree add -q "$LIVE_TMP/wt/two" -b two
printf 'edit\n' >>a.txt
for theme in catppuccin ashes one_light; do
    set_theme "$theme"
    open_home
    smoke_type ':'; expect_soon 'Git command palette'; contrast "$theme palette" "Git command palette"; smoke_keys Escape; sleep 0.4
    smoke_keys 2; palette_pick 'filter the commit'; expect_soon 'Author'; save "t8-filter-$theme"
    contrast "$theme filter form" "filter the commit log"; smoke_keys Escape; sleep 0.4
    smoke_keys 1; sleep 0.4; smoke_keys D; sleep 0.8; save "t8-confirm-$theme"; contrast "$theme discard confirm" "discard"; smoke_keys n; sleep 0.4
    smoke_keys 6; expect_soon 'Worktrees'; contrast "$theme repo tab" "Git Home"
    smoke_keys q; sleep 0.5
done
}

scn_T9() {
scenario "T9. e in the commit files list opens the file (minimal path: Home, Log, ⏎, e)"
open_home; smoke_keys 2; expect_soon 'edit b and add e'
smoke_keys j j j; smoke_keys Enter; expect_soon 'Files ·'
smoke_keys e; sleep 2; save t9-after-e
echo "      buffer after e: $(rx 'expand("%:t")') mode=$(mode) cwd=$(rx 'getcwd()')"
check "e opened the file under the cursor (b.txt) and closed Home" test "$(rx 'expand("%:t")')" = b.txt
smoke_keys Escape; sleep 0.3
open_home; smoke_keys 2; expect_soon 'edit b and add e'
smoke_keys j j j; smoke_keys Enter; expect_soon 'Files ·'
smoke_keys j; smoke_keys e; sleep 2
echo "      buffer after j e: $(rx 'expand("%:t")')"
check "e on the second row opened e.txt" test "$(rx 'expand("%:t")')" = e.txt
}

for s in ${LIVE_ONLY:-T1 T2 T3 T4 T5 T6 T7 T8 T9}; do "scn_$s"; done
echo "screens saved in $out"
if [ -n "${HOME_LIVE_KEEP:-}" ]; then rm -rf "$HOME_LIVE_KEEP"; cp -r "$out" "$HOME_LIVE_KEEP"; fi
[ "$fails" -eq 0 ] || { echo "$fails check(s) failed"; exit 1; }
