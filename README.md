# git-gud.nvim

Git helpers for Neovim that are not tied to one buffer: a diff viewer with line and hunk staging, a diff menu that knows your trunk, and web links that work on any git host. Diffs use git-gud's OpenTUI viewer when available or [lazydiff.nvim](https://github.com/hosua/lazydiff.nvim) as a fallback.

- `<leader>gd` toggles your uncommitted work against HEAD.
- `<leader>gD` fetches origin, then offers the branch against trunk, another branch, one commit, or a range.
- `<leader>gL` yanks the web URL of a commit. `<leader>go` opens the repo's web page.

It replaces the `git*.lua` modules that used to live in the config and the diffview setup around them.

<div align="center" markdown="1">

![The lazydiff modal opened by leader gd, titled "lazydiff: diff HEAD", showing a.txt with an added line](docs/media/gd-modal.png)

*`<leader>gd` showing uncommitted work against HEAD with the lazydiff fallback*

</div>

`<leader>gd` toggles the modal closed only when focus is outside it. With focus inside the lazydiff terminal the keys go to lazydiff, so press `<C-\><C-n>` first, then `<leader>gd`.

With a built `opentui.nvim`, `<leader>gd` opens git-gud's viewer, including untracked files.
Use `⇥` to switch Files/Diff, `{` / `}` to move by hunk, and `V` to select lines.
`s` stages the file, hunk or selection; `S` stages the whole file. `i` switches to staged changes for `u` (unstage).
`x` asks before discarding unstaged changes; on staged changes it only unstages. `?` lists the keys.
If OpenTUI or its binary is missing the plugin uses lazydiff, which only shows tracked changes.

To launch the viewer directly from a repo:

```sh
opentui-nvim run /path/to/git-gud.nvim/opentui/diff.tsx -- --mode=diff --target=HEAD -- src
```

`diff` without a target shows unstaged work. Use `staged`, `worktree` (against HEAD), `branch` (against upstream/base), `show` (one commit), or `patch` for other sources. In patch mode use `--target=changes.patch`, `--text=...`, or pipe in a unified diff. Historical comparisons and patch files are read-only. `y` sends a patch to the terminal clipboard (OSC 52); `e` opens the worktree file in `$EDITOR`.
From Lua, `require("git-gud.diff").open { mode = "show", target = "HEAD", cwd = dir }` accepts the same request fields as `lazydiff.open`, including `paths` and patch `stdin`.

## Requirements

- Neovim 0.11 or newer, and git 2.38 or newer (the merge conflict check uses `git merge-tree --write-tree`).
- A built `hosua/opentui.nvim`, or `hosua/lazydiff.nvim` for the fallback viewer.
- `hosua/popup.nvim` and `nvim-lua/plenary.nvim`.
- Optional: gitsigns.nvim. Only the blame panel link (`gx`) reads its blame cache.

## Install

Private repos: lazy.nvim loads the local checkout, and only clones from GitHub (which needs `gh auth setup-git`) when the checkout is missing.

```lua
-- lua/configs/lazy.lua
dev = { path = "~/dev", fallback = true },

-- lua/plugins/git-gud.lua
return {
  {
    "hosua/git-gud.nvim",
    dev = true,
    dependencies = { "hosua/lazydiff.nvim", "hosua/popup.nvim", "nvim-lua/plenary.nvim" },
    keys = { "<leader>gd", "<leader>gD", "<leader>gp", "<leader>gL", "<leader>go" },
    cmd = { "GitGud", "GitGudPick", "GitGudRaw", "GitGudYankLink", "GitGudOpenRepo", "GitGudWeb" },
    opts = {},
  },
}
```

The plugin sets its keys in `setup()`, so list them in `keys` as well: lazy.nvim then loads the plugin the first time you press one. The blame panel `gx` needs no trigger, because that panel only exists after gitsigns has loaded.

## Commands

| Command | What it does |
|---|---|
| `:GitGud` | Toggle the viewer on uncommitted work (staged and unstaged) against HEAD. Same as `<leader>gd`. |
| `:GitGud smart` | Worktree diff when the tree is dirty, otherwise the diff menu. |
| `:GitGud menu` | The diff menu, without fetching. |
| `:GitGud pick` | Same as `:GitGudPick`. |
| `:GitGudPick` | Fetch origin, then the diff menu. Same as `<leader>gD`. |
| `:GitGudPick!` | Fetch origin, then show the trunk diff directly, with no menu. |
| `:GitGudRaw` | The branch against origin main or master as plain unified text in a scratch buffer. `q` closes the tab. Same as `<leader>gp`. |
| `:GitGudYankLink` | Yank the web URL of the commit under the cursor. Same as `<leader>gL`. |
| `:GitGudOpenRepo` | Open the repo's web page. Same as `<leader>go`. |
| `:GitGudWeb` | Open the last diff shown on the host's web page. |

`:GitGud yank-link`, `:GitGud open-repo`, `:GitGud raw` and `:GitGud web` are the same actions as the matching commands.

## Keymaps

With a built `opentui.nvim`, `<leader>gs` (`:GitGud home`) opens Status, Log,
Branches and Stash. Jump directly with `:GitGud log`, `:GitGud branches` or
`:GitGud stash`. `.` lists actions for the row; `:` opens all commands (`/`
filters them). `<leader>g?` opens the command palette outside Home.
`<leader>gc` opens the commit form directly. Toggle “Edit full message in
Neovim” and submit for a gitcommit buffer; `:write` returns to the form.
Amend, discard, checkout, reset, revert, merge, rebase, branch deletion,
stash pop and drop ask before acting. Reset is soft; branch deletion is
merged-only. `<leader>gg` remains available for lazygit.

On Status, with an opentui.nvim that has range marks, `V` starts a range of files
(`␣` marks one). `s` stages, `u` unstages and `D` discards every marked file. Discard
lists each file, deletes untracked ones and defaults to No. `/` filters every tab
except Log as you type.

`setup()` installs these unless `keymaps = false`.

| Key | Mode | What it does |
|---|---|---|
| `<leader>gd` | n | Toggle the viewer on uncommitted work against HEAD. |
| `<leader>gD` | n | Fetch, then the diff menu. |
| `<leader>gp` | n | Plain-text diff of the branch against origin main or master. |
| `<leader>gL` | n | Yank the web URL of the commit under the cursor: the blame panel line, a hash under the cursor, or else the commit that last touched the line. |
| `<leader>go` | n | Open the repo's web page. |
| `gx` | n | In `gitsigns-blame` buffers only: open the blamed commit's web page. |

Each one can be moved or turned off on its own:

```lua
opts = {
  keymaps = { diff = "<leader>gu", raw = false, web = "<leader>gw" },
}
```

`web` has no default key. `keymaps = false` installs nothing, and the commands still work.

## The diff menu

`<leader>gD` (or `:GitGud menu`) opens a list with smart rows first and recent commits below.

<div align="center" markdown="1">

![The diff menu with smart choices marked by an arrow, recent commits with hash, subject and age, and a key legend](docs/media/diff-menu.png)

*The diff menu on a feature branch with uncommitted work*

</div>

- Enter on a smart row (marked with `▸`) shows that diff. The pick menu puts the trunk rows first: your branch plus uncommitted work against trunk, the branch's commits against trunk, and another branch.
- Space (or Tab) on a commit marks it. Mark two and Enter asks first, then shows the range oldest..newest whatever order you marked them in. In that question `y` shows the diff, `n` or Esc goes back, and `q` opens the compare page in the browser.
- Mark one commit and Enter asks what to compare it with: the working tree, HEAD, origin/<branch>, the trunk, or another branch.
- Enter on a commit with no marks shows that commit alone.
- `t` asks for a range or a ref: `a..b`, `a...b`, `HEAD~3`, a hash, a branch.
- `q` or Esc closes the menu.

A mark redraws the menu, so the cursor moves to the next row. Press `k` and Space to take a mark back.

<div align="center" markdown="1">

![The "Diff this range?" popup after marking two commits, with the git diff command and the No, Yes and compare page choices](docs/media/diff-menu-marks.png)

*Two marked commits and Enter ask before the range opens*

</div>

<div align="center" markdown="1">

![The lazydiff modal showing the oldest..newest range, with a.txt in the file list and one added line](docs/media/diff-menu-range-lazydiff.png)

*Answering `y` shows the range in lazydiff*

</div>

When the branch is behind trunk and merging would conflict, a popup lists the conflicting files before the diff opens. Enter goes on, `q` stops. It shows once per HEAD and trunk pair, and after that a red note says the same. Behind without conflicts is a yellow note.

The trunk is `origin/HEAD` when git has it, otherwise the first of `base_refs` that exists. Run `git remote set-head origin -a` when a repo you cloned by hand has none.

## Web links

The repo page comes from the `origin` remote, or the first remote when there is no origin. ssh, scp-style, git and http(s) remotes all become a web URL. An http(s) remote keeps its scheme and port, so a Gitea on `:3030` works. An ssh Host alias is resolved with `ssh -G`.

| Host | Commit page | Compare page |
|---|---|---|
| github.com | `/commit/<sha>` | `/compare/a...b`, scrolled to the file |
| gitlab (name contains `gitlab`) | `/-/commit/<sha>` | `/-/compare/a...b` |
| bitbucket.org | `/commits/<sha>` | `/branches/compare/b%0Da` |
| codeberg.org, gitea, forgejo, any other host | `/commit/<sha>` | `/compare/a...b` |
| git.sr.ht | `/commit/<sha>` | none |

Pin the host software with `git config git-gud.provider github|gitlab|bitbucket|gitea|sourcehut`. The older `git config nvim.provider` is still read when `git-gud.provider` is unset.

A commit that is on no remote branch yet still gets its URL, with a warning that the page returns an error until you push it.

`:GitGudWeb` opens the compare page for the last diff you showed. A diff that compares a commit with your working tree opens `commit...HEAD` and says that uncommitted work is left out. A diff of only uncommitted changes has no page, and the command says so.

<div align="center" markdown="1">

![The toast after :GitGudWeb with the opened compare URL and a warning that the commits are not on the remote yet](docs/media/web-link.png)

*`:GitGudWeb` opens the compare page for the last diff*

</div>

<div align="center" markdown="1">

![The toast after leader gL showing the yanked commit URL](docs/media/yank-link.png)

*`<leader>gL` yanks the commit URL*

</div>

## Configuration

Every option, with its default:

```lua
require("git-gud").setup {
  -- Prefer the built-in viewer when available. Set to "lazydiff" to force the fallback.
  viewer = "opentui",
  -- Set to false to install no keys. Each key can be a string, or false to turn that one off.
  keymaps = {
    diff = "<leader>gd",
    pick = "<leader>gD",
    raw = "<leader>gp",
    yank_link = "<leader>gL",
    open_repo = "<leader>go",
    home = "<leader>gs",
    commit = "<leader>gc",
    palette = "<leader>g?",
    -- Only in gitsigns-blame buffers.
    blame_open = "gx",
    -- Open the last diff on the web. No key by default.
    web = false,
  },
  -- How many commits the menu lists.
  log_count = 40,
  -- Lines of a diff a Home preview pane keeps (0 keeps all). Enter opens the whole diff.
  preview_lines = 400,
  -- Give up on `git fetch origin` after this many milliseconds. The diff then shows possibly stale refs.
  fetch_timeout_ms = 10000,
  -- Trunk guesses for repos where origin/HEAD is not set.
  base_refs = { "origin/main", "origin/master" },
  custom_commands = {},
}
```

A typo in an option name is reported as a warning at `setup()`, and a value of the wrong type raises an error that names the option.

## Lua API

| Function | What it does |
|---|---|
| `setup(opts)` | Check the dependencies, resolve the config, install the keys. |
| `diff()` | Toggle uncommitted against HEAD. |
| `smart(opts)` | `{ force_menu = true }` always opens the menu. |
| `pick(opts)` | Fetch, then the menu. `{ menu = false }` shows the trunk diff directly. |
| `raw()` | Plain-text trunk diff. |
| `yank_link()`, `open_repo()`, `open_commit()`, `web()` | The web link actions. |

## Where it keeps data

No persistent plugin data. Staging changes the repo's git index; confirming discard on unstaged changes modifies the worktree. The merge conflict check caches results in memory for the session.

## Highlight groups

git-gud.nvim defines none. Popups use popup.nvim's `PopupError`, `PopupWarn`, `PopupInfo` and the rest, which link to the Diagnostic groups, so a theme restyles them.

## Troubleshooting

Run `:checkhealth git-gud`. It checks git, lazydiff.nvim, popup.nvim and plenary, whether `lazydiff` is on PATH, the origin web page and provider for the repo you are in, and the trunk it found.

<div align="center" markdown="1">

![The :checkhealth git-gud report with every check green](docs/media/checkhealth.png)

*`:checkhealth git-gud` with everything found*

</div>

- `setup()` fails with "needs plugins that are not installed": add the named repo to the lazy.nvim `dependencies`.
- "Could not find an upstream default branch": the repo has no `origin`, or none of `origin/HEAD`, `origin/main`, `origin/master` exists. Add a remote or set `base_refs`.
- A web page shows an error: the commit or branch is not pushed. The toast says so when git knows.
- A new file is missing in the lazydiff fallback: run `git add -N <file>`. The OpenTUI viewer includes untracked files without that step.
- `<leader>gd` does nothing inside the modal: focus is in the lazydiff terminal, so press `<C-\><C-n>` first.

## Development

```bash
make test         # Lua specs; Bun tests, tsc and Biome via ../opentui.nvim (override OPENTUI_DIR for worktrees)
make integration  # against throwaway git repos and a throwaway XDG tree
make smoke        # tmux screen capture of the menu, lazydiff stubbed
make check        # stylua --check
```

The tests find plenary.nvim, popup.nvim and lazydiff.nvim next to this checkout (`../popup.nvim`), in the lazy data dir, or through `PLENARY_DIR`, `POPUP_DIR` and `LAZYDIFF_DIR`. The unit and integration specs stub lazydiff, so lazydiff.nvim is not needed to run them.
