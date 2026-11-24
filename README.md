# git-gud.vim

Git helpers for Neovim: lazydiff-backed diff menu, trunk-aware comparisons, host-aware web links

## Install

Private repo: lazy.nvim loads the local checkout, and only clones from
GitHub (which needs `gh auth setup-git`) when the checkout is missing.

```lua
-- lua/configs/lazy.lua
dev = { path = "~/dev", fallback = true },

-- lua/plugins/git-gud.lua
return { { "hosua/git-gud.vim", dev = true, cmd = { "GitGud" }, opts = {} } }
```

## Commands

| Command | What it does |
|---|---|

## Default keymaps

None are installed unless `keymaps = true`. Suggested:

| Key | Command |
|---|---|

## Configuration

Every option, with its default:

```lua
require("git-gud").setup {
  notify = true,
}
```

## Health

`:checkhealth git-gud`

## Development

```bash
make test         # headless unit tests, no dependencies
make integration  # against a throwaway XDG tree
make check        # stylua --check
```
