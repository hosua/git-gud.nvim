# Memory

What git-gud costs in Neovim and in its window processes, measured with the config repo's `scripts/memprobe.py`
(whole process tree RSS over the baseline, 3 runs x 5 iterations unless noted, 2026-12-08, bun 1.4.5, Neovim 0.12).

## What was changed

- Home previews keep the first `preview_lines` (400) lines of a diff. Before, a 6000-line diff of one rewritten file
  was held whole by the Home window process: host peak 113.6M, 102.6M clipped (100 lines: the same). `⏎` still opens
  the whole diff.
- Git calls use `vim.system`, not `plenary.job`. A plenary job left ~1 KB in the Lua heap and ~4 KB in Neovim's
  process per call (300 calls: Lua +330 KB, RSS +1.3 MB); `repo_state` is 14 calls. Now 300 calls leave +10 KB.
- Home's sub-windows are stacked windows: every `list`, `input`, `form` and `confirm` that opens over a git-gud window
  passes `parent = true`, so the core draws it inside that window's own process (opentui.nvim `parent`, see its
  `docs/api/stacked-windows.md`) instead of starting a second `opentui-nvim`. The row-actions menu, the command
  palette, a commit's file picker and line picker, the sub-commit list, the rebase plan, the conflict resolver, the
  Patch menu and every dialog (confirms, branch, reword, tag, stash, remote, worktree, submodule, log filter, custom
  command prompts) are such windows. With no OpenTUI window under the cursor (`:GitGud palette`, the commit form
  after the editor) the core opens them on their own as before. Home tour (`git-gud-home`, 3 runs x 5 iterations),
  peak of the whole tree over the baseline: 211.6M -> 133.4M; the Home process itself peaks at 129.2M (113.9M
  alone, the overlays add ~15M); after close +4.0M -> +3.3M. `tests/live/stacked.sh` counts the processes: one with
  the palette, a confirm or a commit's files open over Home (two before).
- The palette module no longer keeps the last Home context (rows, handle, closures) after Home closes.
- `:GitGudRaw` waits for `git diff` in the background.
- The diff app builds each file's raw patch from one slice and collects garbage 250 ms after the last change.

## What is left, and why

- Every top-level OpenTUI window is its own `opentui-nvim` process: ~87M for the smallest (a hello app), of which ~60M
  is the shared executable. Home with its sub-windows is one process at ~129M peak, still over the 100M target: the
  floor of one window with a preview pane is ~114M. The diff app is a second top-level window (~103M) and is never
  stacked (`ui.app`).
- The `git-gud` tour (diff, Home, menu, commit form, raw diff, one after the other; 2 runs x 5 iterations, a third hit
  the probe's 15 minute limit both before and after) peaks at +141.9M (was +220.8M) and leaves +16.9M in Neovim after
  close (+17.3M before): no window process is left, so this stays Neovim's own, unchanged by stacking.
- A scratch buffer with `filetype=diff` leaves ~5.8M in Neovim in the real config (it is the filetype, not git-gud):
  `:GitGudRaw` keeps that.
