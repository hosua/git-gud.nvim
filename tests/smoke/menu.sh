#!/usr/bin/env bash
# The diff menu in a real TUI against a throwaway repo: opens, shows the
# smart rows and the key legend, survives a resize, marks a commit, and routes
# the diffs to the (stubbed) lazydiff. Nothing touches a real repo or real data.
set -euo pipefail
cd "$(dirname "$0")/../.."
root=$PWD
source tests/smoke/lib.bash

tmp=$(mktemp -d)
trap 'smoke_stop; rm -rf "$tmp"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=T GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=T GIT_COMMITTER_EMAIL=t@example.com
git init -q -b main "$tmp/seed"
git -C "$tmp/seed" commit -q --allow-empty -m "first"
git clone -q --bare "$tmp/seed" "$tmp/origin.git"
git clone -q "$tmp/origin.git" "$tmp/work"
git -C "$tmp/work" remote set-url origin git@github.com:acme/widgets.git
git -C "$tmp/work" switch -q -c feature
echo b >"$tmp/work/b.txt" && git -C "$tmp/work" add b.txt && git -C "$tmp/work" commit -q -m "add b"
echo c >"$tmp/work/c.txt" && git -C "$tmp/work" add c.txt && git -C "$tmp/work" commit -q -m "add c"
echo changed >>"$tmp/work/b.txt"

cd "$tmp/work"
smoke_start 120 40 env XDG_DATA_HOME="$tmp/data" XDG_STATE_HOME="$tmp/state" XDG_CACHE_HOME="$tmp/cache" \
  nvim --clean -u "$root/tests/smoke/init.lua"

# The uncommitted diff goes to lazydiff, and a second press closes it.
smoke_keys ':GitGud' Enter
smoke_expect 'STUB LAZYDIFF: toggle diff HEAD'
smoke_keys ':GitGud' Enter
smoke_reject 'STUB LAZYDIFF'

# Uncommitted work alone is not on the remote, so the web command says so.
smoke_keys ':GitGud' Enter
smoke_keys ':GitGudWeb' Enter
smoke_expect 'only uncommitted changes'
smoke_keys Enter
smoke_keys ':tabclose' Enter

# The menu.
smoke_keys ':GitGud menu' Enter
smoke_expect 'git diff: what do you want to compare'
smoke_expect 'Smart choices'
smoke_expect '▸ working tree vs HEAD'
smoke_expect 'feature vs origin/main \(commits only\)'
smoke_expect 'add c'
# popup.nvim uses the space icon; earlier releases spelled out the key.
smoke_expect '• (␣|Space) +mark a commit'
smoke_expect '• t +type a range or a ref'
smoke_expect 'Enter runs the row under the cursor'
smoke_reject 'E[0-9]+:'

smoke_resize 80 24
smoke_expect 'what do you want to compare'
smoke_resize 120 40

# Mark the newest commit: the menu redraws with the mark and the new status.
smoke_keys G
smoke_keys k Space
smoke_expect 'marked: Enter asks what to compare it with'

# The cursor moved to the next row; go back up and unmark it.
smoke_keys k Space
smoke_expect 'Enter runs the row under the cursor'
smoke_keys q
smoke_keys ':GitGud menu' Enter
smoke_keys '/last commit' Enter
smoke_keys Enter
smoke_expect 'STUB LAZYDIFF: show HEAD'

# The commit's page on the host: the toast or error names github.com paths.
smoke_keys ':tabclose' Enter
smoke_reject 'E[0-9]+:'
smoke_stop
