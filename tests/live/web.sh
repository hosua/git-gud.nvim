#!/usr/bin/env bash
# Web URL builders against real origins: repo page (<leader>go), commit page
# (<leader>gL yank, gx in a blame panel) and compare page (:GitGudWeb after a
# lazydiff view) for Gitea with a port, github scp, gitlab, bitbucket, sourcehut,
# a pinned git-gud.provider and the nvim.provider fallback. The browser is a
# recorder (vim.ui.open), so nothing opens on the real display.
set -uo pipefail
source "$(dirname "$(readlink -f "$0")")/lib/gg_lib.sh"
fail=0
check() { # check <label> <expected-substring> <file>
    if grep -qF -- "$2" "$3"; then echo "  ok    $1: $2"; else
        echo "  FAIL  $1: wanted $2, got:"; sed 's/^/        |/' "$3"; fail=1
    fi
}
# case <name> <remote-url> <pin-key|-> <pin-val|-> <repo-expect> <commit-expect> <compare-expect>
run_case() {
    local name=$1 remote=$2 pk=$3 pv=$4 repo=$5 commit=$6 cmp=$7
    echo "== ${name}"
    gg_setup
    git remote set-url origin "${remote}"
    [ "${pk}" != - ] && git config "${pk}" "${pv}"
    git branch -q -f merged origin/main 2>/dev/null
    gg_nvim 150 40 a.txt
    smoke_type ' go'; sleep 0.8
    check repo "${repo}" "${LIVE_OPEN_LOG}"
    # gL: yank the commit that last touched line 1, then dump the registers
    smoke_type ' gL'; sleep 1.2
    smoke_reject 'E[0-9]+:'
    smoke_type ":call writefile([getreg('\"'), getreg('+')], '${GG_TMP}/reg.txt')"; smoke_keys Enter
    check "gL yank" "${commit}" "${GG_TMP}/reg.txt"
    if [ -n "${cmp}" ]; then
        smoke_type ' gD'; sleep 3; smoke_type t; smoke_type 'HEAD~2...HEAD'; smoke_keys Enter; sleep 2.5
        smoke_keys C-\\ C-n; smoke_type ':LazydiffClose'; smoke_keys Enter; sleep 0.8
        : >"${LIVE_OPEN_LOG}"
        smoke_type ':GitGudWeb'; smoke_keys Enter; sleep 1
        if [ "${cmp}" = none ]; then smoke_expect 'no compare page|has no compare'; else check compare "${cmp}" "${LIVE_OPEN_LOG}"; fi
        smoke_reject 'E[0-9]+:'
    fi
    gg_teardown
}
run_case gitea-port 'https://host.example:3030/o/r.git' - - \
    'https://host.example:3030/o/r' 'https://host.example:3030/o/r/commit/' 'https://host.example:3030/o/r/compare/'
run_case github-scp 'git@github.com:o/r.git' - - \
    'https://github.com/o/r' 'https://github.com/o/r/commit/' 'https://github.com/o/r/compare/'
run_case gitlab 'git@gitlab.com:o/r.git' - - \
    'https://gitlab.com/o/r' 'https://gitlab.com/o/r/-/commit/' 'https://gitlab.com/o/r/-/compare/'
run_case bitbucket 'git@bitbucket.org:o/r.git' - - \
    'https://bitbucket.org/o/r' 'https://bitbucket.org/o/r/commits/' 'https://bitbucket.org/o/r/branches/compare/'
run_case sourcehut 'git@git.sr.ht:~o/r' - - \
    'https://git.sr.ht/~o/r' 'https://git.sr.ht/~o/r/commit/' none
run_case pinned-gitlab 'https://git.corp.example/o/r.git' git-gud.provider gitlab \
    'https://git.corp.example/o/r' 'https://git.corp.example/o/r/-/commit/' 'https://git.corp.example/o/r/-/compare/'
run_case nvim-provider-fallback 'https://git.corp.example/o/r.git' nvim.provider bitbucket \
    'https://git.corp.example/o/r' 'https://git.corp.example/o/r/commits/' 'https://git.corp.example/o/r/branches/compare/'
exit "${fail}"
