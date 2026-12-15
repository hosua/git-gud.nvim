#!/usr/bin/env bash
# Home's sub-windows (command palette, discard confirm) are drawn inside Home's own opentui-nvim
# process: one process while they are open, not one per window. Real config, real binary, all
# writes confined to a throwaway fixture repo.
set -euo pipefail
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
git init -qb main
echo old >review.txt
git add -- review.txt
git commit -qm "Initial fixture"
echo new >review.txt
export LIVE_SUBMODULE_OVERRIDES="git-gud.nvim=$root opentui.nvim=$core popup.nvim=${POPUP_DIR:-$root/../popup.nvim} lazydiff.nvim=$(d=${LIVE_SUBMODULES:-$HOME/dev/hosua/nvim/submodules}; [ -d "$d/lazydiff.nvim" ] && echo "$d/lazydiff.nvim" || echo "$d/lazydiff.vim")"
live_config_from_repo
live_nvim 150 40 review.txt
trap live_teardown EXIT

# How many opentui-nvim processes live under this test's tmux pane (the pane's whole tree).
hosts() {
    local pane
    pane=$(tmux -L "$SMOKE_SOCK" list-panes -a -F '#{pane_pid}' | head -n1)
    ps -eo pid=,ppid=,args= | awk -v root="$pane" '
        { ppid[$1] = $2; args[$1] = $0 }
        END {
            n = 0
            for (p in ppid) {
                for (q = p; q != "" && q != 1; q = ppid[q]) {
                    if (q == root) { if (args[p] ~ /opentui-nvim/ && args[p] !~ /awk/) n++; break }
                }
            }
            print n
        }'
}
expect_hosts() {
    local want=$1 got
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        got=$(hosts)
        [ "$got" = "$want" ] && { echo "  ok    $want opentui-nvim process(es): $2"; return 0; }
        sleep 0.5
    done
    echo "  FAIL  expected $want opentui-nvim process(es) ($2), found $got"
    ps -eo pid,ppid,args | grep opentui-nvim | grep -v grep || true
    return 1
}

smoke_keys ':GitGud home' Enter
smoke_expect 'Git Home'
smoke_expect 'review.txt'
expect_hosts 1 "Home alone"

# The command palette over Home: same process, nothing new started.
smoke_type ':'
smoke_expect 'Git command palette'
expect_hosts 1 "palette over Home"
smoke_keys Escape
smoke_reject 'Git command palette'
smoke_expect 'Git Home'

# The discard confirm over Home, then its answer closes it and leaves Home open.
smoke_keys D
smoke_expect 'discard unstaged changes\?'
expect_hosts 1 "confirm over Home"
smoke_keys n
smoke_reject 'discard unstaged changes\?'
smoke_expect 'Git Home'
test "$(cat review.txt)" = new

# A whole screen over Home (the files of a commit, with its preview): still one process, and Esc
# gives Home back.
smoke_keys 2
smoke_expect 'Initial fixture'
smoke_keys Enter
smoke_expect 'Files · '
expect_hosts 1 "commit files over Home"
smoke_screen
smoke_keys Escape
smoke_reject 'Files · '
smoke_expect 'Git Home'
expect_hosts 1 "back on Home"

# Closing Home closes everything.
smoke_keys q
smoke_reject 'Git Home'
expect_hosts 0 "after q"
smoke_reject 'E[0-9]+:'
