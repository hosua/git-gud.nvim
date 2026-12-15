#!/usr/bin/env bash
# Fixture for diff-viewer.tape: a throwaway repository at /tmp/git-gud-diff-demo/repo with three
# hunks in one file and a second changed file, plus an ELF-free launcher that runs the standalone
# app. Usage: diff-demo.sh <git-gud-repo> <opentui.nvim-checkout>
set -euo pipefail
repo=$1 core=$2
d=/tmp/git-gud-diff-demo
rm -rf "$d"; mkdir -p "$d/repo"
printf '#!/bin/sh\nexec %s run %s/opentui/diff.tsx -- "$@"\n' "$core/bin/opentui-nvim" "$repo" >"$d/gd"
chmod +x "$d/gd"
cd "$d/repo"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=demo GIT_AUTHOR_EMAIL=demo@example.com GIT_COMMITTER_NAME=demo GIT_COMMITTER_EMAIL=demo@example.com
git init -q -b main
seq 1 40 | sed 's/^/line /' >notes.txt
seq 1 6 | sed 's/^/item /' >todo.txt
git add -A; git commit -qm base
sed -i -e 's/^line 3$/CHANGED 3/' -e '/^line 20$/a ADDED 20a\nADDED 20b' -e '/^line 37$/d' notes.txt
sed -i 's/^item 2$/item two/' todo.txt
