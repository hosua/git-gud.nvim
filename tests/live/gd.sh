#!/usr/bin/env bash
# <leader>gd with the real lazydiff: opens on uncommitted work, a second press
# while the modal terminal has focus goes to lazydiff (it cannot toggle), and a
# press from normal mode (after <C-\><C-n>) closes it. Untracked files are not
# listed unless intent-to-add.
set -uo pipefail
source "$(dirname "$(readlink -f "$0")")/lib/gg_lib.sh"
fail=0
ok() { "$@" || fail=1; }
gg_setup
echo hi >untracked.txt
gg_nvim 150 40 a.txt
echo "== open"
smoke_type ' gd'; sleep 2.5
ok smoke_expect 'lazydiff: diff HEAD'
ok smoke_expect 'Changes 0/1'
ok smoke_expect 'DIRTY'
ok smoke_reject 'E[0-9]+:'
echo "== second press with terminal focus (expected: modal stays, lazydiff eats the keys)"
smoke_type ' gd'; sleep 1
ok smoke_expect 'lazydiff: diff HEAD'
ok smoke_expect '-- TERMINAL --'
echo "== press from normal mode closes"
smoke_keys C-\\ C-n; smoke_type ' gd'; sleep 1
ok smoke_reject 'lazydiff: diff'
ok smoke_reject 'E[0-9]+:'
echo "== reopen after close"
smoke_type ' gd'; sleep 2.5
ok smoke_expect 'lazydiff: diff HEAD'
gg_teardown
echo "== intent-to-add lists the new file"
gg_setup; echo hi >untracked.txt; git add -N untracked.txt
gg_nvim 150 40 a.txt
smoke_type ' gd'; sleep 2.5
ok smoke_expect 'Changes 0/2'
gg_teardown
exit "${fail}"
