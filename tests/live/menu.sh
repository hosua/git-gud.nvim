#!/usr/bin/env bash
# <leader>gD against a throwaway remote and clone, with the real lazydiff:
# smart rows, two marks (oldest..newest), one mark and compare choices, `t`
# input (a..b, a...b, a ref, a bad ref), q and Esc, fetch failure, detached
# HEAD, no trunk, and the merge conflict warning.
set -uo pipefail
source "$(dirname "$(readlink -f "$0")")/lib/gg_lib.sh"
fail=0
ok() { "$@" || fail=1; }
menu() { smoke_type ' gD'; sleep 3; }
mark() { smoke_type "/$1"; smoke_keys Enter; smoke_type ' '; }

gg_setup; gg_nvim 150 40 a.txt
echo "== smart rows"
menu
ok smoke_expect 'what do you want to compare'
ok smoke_expect 'feature/x \+ uncommitted vs origin/main'
ok smoke_expect 'HEAD vs another branch'
ok smoke_expect 'Recent commits'
smoke_keys Enter; sleep 2.5
ok smoke_expect 'lazydiff: diff [0-9a-f]{7}'
ok smoke_reject 'E[0-9]+:'
gg_teardown

gg_setup; gg_nvim 150 40 a.txt
echo "== two marks, oldest..newest regardless of mark order"
oldest=$(git rev-parse --short HEAD~3); newest=$(git rev-parse --short HEAD~2)
menu; mark 'add four'; mark 'add a.txt'
ok smoke_expect "git diff ${oldest}\.\.${newest}"
smoke_keys Enter; sleep 1
ok smoke_expect 'Diff this range'
smoke_keys Escape; sleep 0.5
ok smoke_expect 'what do you want to compare'
smoke_keys Enter; sleep 1; smoke_type y; sleep 2.5
ok smoke_expect "lazydiff: diff ${oldest}\.\.${newest}"
gg_teardown

gg_setup; gg_nvim 150 40 a.txt
echo "== one mark: compare choices"
menu; mark 'add b.txt'; smoke_keys Enter; sleep 1
ok smoke_expect 'compare [0-9a-f]{7} with'
ok smoke_expect 'origin/main \(trunk\)'
smoke_type j; smoke_type j; smoke_keys Enter; sleep 2.5
ok smoke_expect 'lazydiff: diff [0-9a-f]{7}\.\.origin/main'
gg_teardown

gg_setup; gg_nvim 150 40 a.txt
echo "== t input"
menu; smoke_type t; smoke_type 'HEAD~2..HEAD'; smoke_keys Enter; sleep 2.5
ok smoke_expect 'lazydiff: diff HEAD~2\.\.HEAD'
smoke_keys C-\\ C-n; smoke_type ':LazydiffClose'; smoke_keys Enter; sleep 1
menu; smoke_type t; smoke_type 'HEAD~2...HEAD'; smoke_keys Enter; sleep 2.5
ok smoke_expect 'lazydiff: diff HEAD~2\.\.\.HEAD'
smoke_keys C-\\ C-n; smoke_type ':LazydiffClose'; smoke_keys Enter; sleep 1
menu; smoke_type t; smoke_type 'HEAD~1'; smoke_keys Enter; sleep 2.5
ok smoke_expect 'lazydiff: show HEAD~1'
smoke_keys C-\\ C-n; smoke_type ':LazydiffClose'; smoke_keys Enter; sleep 1
menu; smoke_type t; smoke_type 'zzz'; smoke_keys Enter; sleep 2
ok smoke_expect 'Unknown revision: zzz'
gg_teardown

gg_setup; gg_nvim 150 40 a.txt
echo "== q and Esc dismiss"
menu; smoke_type q
ok smoke_reject 'what do you want to compare'
menu; smoke_keys Escape; sleep 0.5
ok smoke_reject 'what do you want to compare'
ok smoke_reject 'E[0-9]+:'
gg_teardown

gg_setup; mv "${GG_TMP}/remote.git" "${GG_TMP}/gone.git"; gg_nvim 150 40 a.txt
echo "== fetch failure: says so, then the menu still opens"
menu
ok smoke_expect 'git fetch origin failed; diffing against possibly stale refs'
smoke_keys Enter; sleep 1
ok smoke_expect 'what do you want to compare'
gg_teardown

gg_setup; git checkout -q --detach; gg_nvim 150 40 a.txt
echo "== detached HEAD"
menu
ok smoke_expect 'HEAD is detached'
ok smoke_expect 'HEAD \+ uncommitted vs origin/main'
gg_teardown

gg_setup; git remote remove origin; gg_nvim 150 40 a.txt
echo "== no trunk"
menu
ok smoke_expect 'Could not find an upstream default branch'
gg_teardown

gg_setup; git reset -q --hard; git checkout -q -B feature/c origin/main~1
printf 'one\nFEATURE\nthree\n' >a.txt; git commit -qam "feature edits line 2"
gg_nvim 150 40 a.txt
echo "== merge conflict warning"
menu
ok smoke_expect 'check before diffing'
ok smoke_expect 'a\.txt \(1 conflict\)'
smoke_keys Enter; sleep 1
ok smoke_expect 'what do you want to compare'
gg_teardown

echo "== missing lazydiff.nvim: setup() raises"
gg_setup; LIVE_NO_LAZYDIFF=1 gg_nvim 150 40 a.txt
smoke_type ':echo g:live_setup_error'; smoke_keys Enter
ok smoke_expect 'git-gud.nvim needs plugins that are not installed'
ok smoke_expect 'hosua/lazydiff.nvim'
gg_teardown
exit "${fail}"
