#!/usr/bin/env bash
# <leader>gp raw diff, <leader>gL on a blame panel line, on a hash under the
# cursor, on a plain line and on an uncommitted line, gx in a gitsigns blame
# panel, and :checkhealth git-gud. The origin is a fake github URL, so every
# `git fetch origin` fails; the failure message is dismissed with Enter.
set -uo pipefail
source "$(dirname "$(readlink -f "$0")")/lib/gg_lib.sh"
fail=0
ok() { "$@" || fail=1; }
reg() { # reg <file>: dump the unnamed and + registers
    smoke_type ":call writefile([getreg('\"'), getreg('+')], '$1')"; smoke_keys Enter
}
gg_setup
git remote set-url origin git@github.com:o/r.git
head=$(git rev-parse HEAD)
add_b=$(git rev-parse HEAD~1)
add_a=$(git rev-parse HEAD~3)
gg_nvim 150 40 b.txt

echo "== gp raw diff"
smoke_type ' gp'; sleep 2.5; smoke_keys Enter; sleep 1
ok smoke_expect 'git diff [0-9a-f]{7}'
ok smoke_expect '^\+four'
ok smoke_expect 'b\.txt'
ok smoke_reject 'E[0-9]+:'
smoke_type ':tabclose'; smoke_keys Enter

echo "== gL plain line (line 1 of b.txt, commit add b.txt)"
smoke_type 'gg'; smoke_type ' gL'; sleep 1; smoke_keys Enter
reg "${GG_TMP}/r1"
ok grep -qF "https://github.com/o/r/commit/${add_b}" "${GG_TMP}/r1" && echo "  ok    yank ${add_b:0:7}"
echo "== gL on a hash under the cursor"
smoke_type "o${add_a}"; smoke_keys Escape; smoke_type 'b'; smoke_type ' gL'; sleep 1; smoke_keys Enter
reg "${GG_TMP}/r2"
ok grep -qF "https://github.com/o/r/commit/${add_a}" "${GG_TMP}/r2" && echo "  ok    yank hash under cursor ${add_a:0:7}"
echo "== gL on an uncommitted line"
smoke_type 'u'; smoke_type ':e a.txt'; smoke_keys Enter; smoke_type 'G'; smoke_type ' gL'; sleep 1
ok smoke_expect 'not committed yet'
ok smoke_reject 'E[0-9]+:'
smoke_keys Enter
smoke_type ':e! b.txt'; smoke_keys Enter

echo "== blame panel: gL and gx"
smoke_type 'gg'
smoke_type ':Gitsigns blame'; smoke_keys Enter; sleep 2.5
ok smoke_expect 'feature: add b.txt'
smoke_keys C-w h; sleep 0.3
smoke_type 'j'; smoke_type ' gL'; sleep 1; smoke_keys Enter
reg "${GG_TMP}/r3"
ok grep -qF "https://github.com/o/r/commit/${head}" "${GG_TMP}/r3" && echo "  ok    blame panel yank ${head:0:7}"
: >"${LIVE_OPEN_LOG}"
smoke_type 'gx'; sleep 1; smoke_keys Enter
ok grep -qF "https://github.com/o/r/commit/${head}" "${LIVE_OPEN_LOG}" && echo "  ok    gx opened ${head:0:7}"
ok smoke_reject 'E[0-9]+:'

echo "== checkhealth"
smoke_type ':only'; smoke_keys Enter; smoke_type ':checkhealth git-gud'; smoke_keys Enter; sleep 2
ok smoke_expect 'git-gud.nvim'
ok smoke_expect 'origin web page https://github.com/o/r \(provider github\)'
ok smoke_expect 'trunk is origin/main'
ok smoke_expect 'lazydiff is on PATH'
ok smoke_reject 'ERROR'
gg_teardown
exit "${fail}"
