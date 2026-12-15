#!/usr/bin/env bash
# Fixture for phase2c.tape: a throwaway repository at /tmp/git-gud-2c-demo/repo with a bug that appears at
# "introduce bug", a local submodule, a linked worktree and a local bare origin. Nothing leaves /tmp.
# Usage: phase2c-demo.sh
set -euo pipefail
d=/tmp/git-gud-2c-demo
rm -rf "$d"; mkdir -p "$d/repo"
cd "$d/repo"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=demo GIT_AUTHOR_EMAIL=demo@example.com GIT_COMMITTER_NAME=demo GIT_COMMITTER_EMAIL=demo@example.com
git init -q -b main
printf 'one\n' >a.txt; git add -A; git commit -qm "Add a.txt"
printf 'l1\nl2\nl3\nl4\n' >b.txt; git add -A; git commit -qm "Add b.txt"
printf 'l1\nL2\nl3\nl4\n' >b.txt; printf 'extra\n' >e.txt; git add -A; git commit -qm "Edit b, add e"
printf 'bug\n' >bug.txt; git add -A; git commit -qm "Introduce the bug"
printf 'after\n' >z.txt; git add -A; git commit -qm "Later work"
git init -q -b main "$d/lib"; git -C "$d/lib" commit -q --allow-empty -m "lib first"
git -c protocol.file.allow=always submodule add -q "$d/lib" libs/lib >/dev/null 2>&1
git commit -qm "Add the lib submodule"
git config protocol.file.allow always
git worktree add -q "$d/wt-feature" -b feature/login
git init -q --bare "$d/origin.git"
git remote add origin "$d/origin.git"
git push -q -u origin main 2>/dev/null
printf 'edited\n' >>a.txt
