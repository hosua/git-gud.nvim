#!/bin/bash
export POPUP_DIR=/tmp/opencode/popup-tip PLENARY_DIR=$HOME/dev/hosua/nvim/submodules/plenary.nvim SMOKE_PLENARY_DIR=$HOME/dev/hosua/nvim/submodules/plenary.nvim SMOKE_POPUP_DIR=/tmp/opencode/popup-tip NVIM_CONFIG_REPO=$HOME/.claude/worktrees/nvim/nvim-opentui-rewrite-08f588 OPENTUI_DIR=$HOME/dev/hosua/nvim/submodules/opentui.nvim HOME_LIVE_KEEP=/tmp/opencode/gg-2c-live
cd /tmp/opencode/gg-2c
LIVE_ONLY="$1" timeout 700 bash tests/live/phase2c.sh > build/logs/live2c.log 2>&1
grep -v "no server" build/logs/live2c.log | cut -c1-230 | head -${2:-60}
