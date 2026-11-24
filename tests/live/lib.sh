#!/usr/bin/env bash
# Shared setup for the git-gud live checks. Source it. Builds a throwaway XDG
# tree and a fixture clone, then starts nvim in a private tmux server with
# git-gud.vim, lazydiff.vim, popup.nvim, plenary and gitsigns on the rtp (no
# user config). The browser is a recorder: $LIVE_OPEN_LOG lists every URL.
# shellcheck source=SCRIPTDIR/../../../../.claude/skills/nvim-create-and-integrate-plugin/scripts/tmux_smoke.sh
LIVE_HERE=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
source "${LIVE_SCRIPTS:-${HOME}/.config/nvim/.claude/skills/nvim-create-and-integrate-plugin/scripts}/tmux_smoke.sh"
LIVE_SUBMODULES=${LIVE_SUBMODULES:-$(readlink -f "${LIVE_HERE}/../../..")}

gg_setup() {
    GG_TMP=$(mktemp -d)
    mkdir -p "${GG_TMP}"/{data,state,config,cache}
    "${LIVE_HERE}/fixture.sh" "${GG_TMP}"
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
        LIVE_SUBMODULES="${LIVE_SUBMODULES}" LIVE_OPEN_LOG="${LIVE_OPEN_LOG}" \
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
