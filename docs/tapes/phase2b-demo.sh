#!/usr/bin/env bash
# Fixture for phase2b.tape: a throwaway repository at /tmp/git-gud-2b-demo/repo whose a.txt grows by a line per
# commit, a local bare "origin", a tag, a branch `clash` that will conflict with main. Nothing leaves /tmp.
# Usage: phase2b-demo.sh
set -euo pipefail
d=/tmp/git-gud-2b-demo
rm -rf "$d"; mkdir -p "$d/repo"
cd "$d/repo"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=demo GIT_AUTHOR_EMAIL=demo@example.com GIT_COMMITTER_NAME=demo GIT_COMMITTER_EMAIL=demo@example.com
git init -q -b main
printf 'one\n' >a.txt; git add -A; git commit -qm "Add a.txt"
printf 'one\ntwo\n' >a.txt; git commit -qam "Add line two"
printf 'one\ntwo\nthree\n' >a.txt; git commit -qam "Add line three"
printf 'uno\ntwo\nthree\nfour\n' >a.txt; git commit -qam "Add line four"
git init -q --bare "$d/origin.git"
git remote add origin "$d/origin.git"
git push -q -u origin main 2>/dev/null
git tag v0.1
git switch -qc clash HEAD~2; printf 'ein\ntwo\n' >a.txt; git commit -qam "Clashing edit"
git switch -q main
