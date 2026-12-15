#!/bin/bash
# usage: build/t.sh <dir> <filter>
cd /tmp/opencode/gg-2c
export POPUP_DIR=/tmp/opencode/popup-tip PLENARY_DIR=$HOME/dev/hosua/nvim/submodules/plenary.nvim OPENTUI_DIR=$HOME/dev/hosua/nvim/submodules/opentui.nvim
tmp=$(mktemp -d)
XDG_DATA_HOME=$tmp/data XDG_STATE_HOME=$tmp/state XDG_CACHE_HOME=$tmp/cache nvim --headless -u NONE -l tests/run.lua "$1" "$2" > build/logs/t.log 2>&1
rc=$?; rm -rf $tmp; tail -${3:-40} build/logs/t.log; exit $rc
