#!/usr/bin/env bash
# Shared setup for the git-gud live checks. Source it. Builds a throwaway XDG
# tree and a fixture clone, then starts nvim in a private tmux server with
# git-gud.nvim, lazydiff.nvim, popup.nvim, plenary and gitsigns on the rtp (no
# user config). The browser is a recorder: $LIVE_OPEN_LOG lists every URL.
# shellcheck source=SCRIPTDIR/../../../../.claude/skills/nvim-create-and-integrate-plugin/scripts/tmux_smoke.sh
# Helpers live in tests/live/lib/ so the runner's tests/live/*.sh glob never executes them.
LIVE_LIB=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
LIVE_HERE=$(dirname "${LIVE_LIB}")
# The checkout under test, whatever its directory is called (a worktree, git-gud.nvim, git-gud.nvim).
GG_ROOT=$(readlink -f "${LIVE_HERE}/../..")
export GG_ROOT
source "${LIVE_SCRIPTS:-${HOME}/.config/nvim/.claude/skills/nvim-create-and-integrate-plugin/scripts}/tmux_smoke.sh"
# The sibling plugins: the config's submodules, else the folder that holds this checkout.
if [ -z "${LIVE_SUBMODULES:-}" ]; then
    if [ -d "${HOME}/dev/hosua/nvim/submodules/popup.nvim" ]; then
        LIVE_SUBMODULES=${HOME}/dev/hosua/nvim/submodules
    else
        LIVE_SUBMODULES=$(dirname "${GG_ROOT}")
    fi
fi

# gg_sibling <dir> <name>: <dir>/<name>.nvim, else <dir>/<name>.vim (old checkout name).
gg_sibling() {
    if [ -d "$1/$2.nvim" ] || [ ! -d "$1/$2.vim" ]; then echo "$1/$2.nvim"; else echo "$1/$2.vim"; fi
}

gg_setup() {
    GG_TMP=$(mktemp -d)
    mkdir -p "${GG_TMP}"/{data,state,config,cache}
    "${LIVE_LIB}/fixture.sh" "${GG_TMP}"
    GG_PROJ="${GG_TMP}/proj"
    LIVE_OPEN_LOG="${GG_TMP}/opened.log"
    : >"${LIVE_OPEN_LOG}"
    export GG_TMP GG_PROJ LIVE_OPEN_LOG LIVE_SUBMODULES
    cd "${GG_PROJ}" || return 1
}

# gg_nvim <w> <h> [nvim args]
gg_nvim() {
    local w=$1 h=$2
    shift 2
    smoke_start "${w}" "${h}" env \
        XDG_DATA_HOME="${GG_TMP}/data" XDG_STATE_HOME="${GG_TMP}/state" \
        XDG_CONFIG_HOME="${GG_TMP}/config" XDG_CACHE_HOME="${GG_TMP}/cache" \
        LIVE_SUBMODULES="${LIVE_SUBMODULES}" GG_ROOT="${GG_ROOT}" LIVE_OPEN_LOG="${LIVE_OPEN_LOG}" \
        LIVE_NO_LAZYDIFF="${LIVE_NO_LAZYDIFF:-0}" \
        GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com \
        nvim --clean -u "${LIVE_HERE}/init.lua" "$@"
    sleep 1.5
}

gg_teardown() {
    smoke_stop
    cd / || true
    [ -n "${GG_TMP:-}" ] && rm -rf "${GG_TMP}"
}

# Lazydiff takes a while to start on a busy box, so expectations retry for up
# to GG_EXPECT_SECS (default 8) before they fail.
smoke_expect() {
    local i
    for ((i = 0; i < ${GG_EXPECT_SECS:-8} * 2; i++)); do
        smoke_screen | grep -qE -- "$1" && { echo "  ok    expect /$1/"; return 0; }
        sleep 0.5
    done
    echo "  FAIL  expected /$1/ on screen:"; smoke_screen | sed 's/^/        |/'; return 1
}
