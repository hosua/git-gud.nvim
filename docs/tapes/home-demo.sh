#!/usr/bin/env bash
# Fixture for home.tape: a throwaway repository at /tmp/git-gud-home-demo/repo with a staged, an
# unstaged and an untracked file, an unmerged branch, a tag and one stash. Usage: home-demo.sh
set -euo pipefail
d=/tmp/git-gud-home-demo
rm -rf "$d"; mkdir -p "$d/repo"
cd "$d/repo"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=demo GIT_AUTHOR_EMAIL=demo@example.com GIT_COMMITTER_NAME=demo GIT_COMMITTER_EMAIL=demo@example.com
git init -q -b main
printf 'alpha\n' >notes.txt; printf 'beta\n' >todo.txt; printf 'gamma\n' >config.txt
git add -A; git commit -qm "Add notes, todo and config"
printf 'delta\n' >>notes.txt; git commit -qam "Extend notes"
git switch -qc feature/login; printf 'login\n' >login.txt; git add login.txt; git commit -qm "Add login page"
git switch -q main
git tag v0.1
printf 'epsilon\n' >>config.txt; git stash push -qm "WIP config tweak"
printf 'more\n' >>notes.txt
printf 'staged change\n' >>todo.txt; git add todo.txt
printf 'scratch\n' >scratch.txt
