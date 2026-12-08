# Memory

What git-gud costs in Neovim and in its window processes, measured with the config repo's `scripts/memprobe.py`
(whole process tree RSS over the baseline, 3 runs x 5 iterations unless noted, 2026-12-08, bun 1.4.5, Neovim 0.12).

## What was changed

- Home previews keep the first `preview_lines` (400) lines of a diff. Before, a 6000-line diff of one rewritten file
  was held whole by the Home window process: host peak 113.6M, 102.6M clipped (100 lines: the same). `⏎` still opens
  the whole diff.
- Git calls use `vim.system`, not `plenary.job`. A plenary job left ~1 KB in the Lua heap and ~4 KB in Neovim's
  process per call (300 calls: Lua +330 KB, RSS +1.3 MB); `repo_state` is 14 calls. Now 300 calls leave +10 KB.
- The palette module no longer keeps the last Home context (rows, handle, closures) after Home closes.
- `:GitGudRaw` waits for `git diff` in the background.
- The diff app builds each file's raw patch from one slice and collects garbage 250 ms after the last change.

## What is left, and why

- Every OpenTUI window is its own `opentui-nvim` process: ~87M for the smallest (a hello app), of which ~60M is the
  shared executable. Home alone is ~100M, the diff app ~103M, Home with a palette or a menu over it is ~2 windows.
  Stacked sub-windows can only share a process if the core mounts a child window inside its parent's process.
- A scratch buffer with `filetype=diff` leaves ~5.8M in Neovim in the real config (it is the filetype, not git-gud):
  `:GitGudRaw` keeps that.
