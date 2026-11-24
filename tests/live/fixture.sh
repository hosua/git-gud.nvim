#!/usr/bin/env bash
# Build a throwaway bare remote plus a clone with a feature branch, a branch that
# conflicts with main, and a dirty tree. Usage: fixture.sh <root>. Prints nothing.
# Layout: <root>/remote.git, <root>/proj (clone, on feature/x, origin/HEAD set).
set -euo pipefail
root=$1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
git init -q --bare -b main "${root}/remote.git"
git clone -q "${root}/remote.git" "${root}/seed" 2>/dev/null
cd "${root}/seed"
git checkout -q -b main
printf 'one\ntwo\nthree\n' >a.txt
git add a.txt && git commit -qm "add a.txt" && git push -q origin main
git checkout -q -b conflict
printf 'one\nCONFLICT\nthree\n' >a.txt
git commit -qam "conflicting edit" && git push -q origin conflict
git checkout -q main
printf 'one\nMAIN\nthree\n' >a.txt
git commit -qam "main moves on" && git push -q origin main
cd "${root}"
git clone -q "${root}/remote.git" proj
cd proj
git remote set-head origin -a >/dev/null
git checkout -q -b feature/x origin/main~1
printf 'one\ntwo\nthree\nfour\n' >a.txt
git commit -qam "feature: add four"
printf 'five\n' >b.txt && git add b.txt && git commit -qm "feature: add b.txt"
printf 'six\n' >>b.txt && git commit -qam "feature: more b"
printf 'one\ntwo\nthree\nfour\nDIRTY\n' >a.txt
