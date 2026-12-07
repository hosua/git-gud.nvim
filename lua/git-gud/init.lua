--- git-gud.nvim: public API.
---
--- Git features that do not belong to any one buffer: the diff menu, trunk
--- aware comparisons and host aware web links. Every diff is shown in the
--- lazydiff.nvim modal.
---
--- setup() is optional for the actions, which resolve the config on first use,
--- but it is also what installs the default keymaps and what fails loudly when
--- lazydiff.nvim or popup.nvim is missing.
local M = {}

--- @param opts table|nil user overrides, merged over config.defaults
function M.setup(opts)
  local cfg = require("git-gud.config").resolve(opts)
  require("git-gud.deps").assert()
  require("git-gud.keymaps").apply(cfg.keymaps)
end

--- Toggle the lazydiff modal on uncommitted work (staged and unstaged) vs HEAD.
function M.diff()
  local git = require "git-gud.git"
  local cwd = git.repo_cwd()
  if git.ensure_repo(cwd) then
    require("git-gud.viewer").toggle_worktree(cwd)
  end
end

--- The smart diff: worktree when the tree is dirty, otherwise the menu.
--- @param opts { force_menu?: boolean }|nil
function M.smart(opts)
  require("git-gud.smart").diff_smart(opts)
end

--- Fetch origin, then the diff menu (branch + uncommitted vs trunk, commits vs
--- trunk, another branch, a commit, a range) shown in lazydiff.
--- @param opts { menu?: boolean }|nil menu = false shows the trunk diff directly
function M.pick(opts)
  local menu = not (opts and opts.menu == false)
  require("git-gud.trunk").diff_vs_base { force_menu = menu }
end

--- The plain-text unified diff of the branch against origin main/master in a
--- scratch buffer. Not a lazydiff view.
function M.raw()
  require("git-gud.trunk").diff_vs_base { raw = true }
end

--- Yank the web URL of the commit under the cursor.
function M.yank_link()
  require("git-gud.link").yank_commit_url()
end

--- Open the repo's web page.
function M.open_repo()
  require("git-gud.link").open_repo()
end

--- Open the blamed commit's web page (the gitsigns-blame `gx`).
function M.open_commit()
  require("git-gud.link").open_commit()
end

--- Open the last diff shown on the host's web page.
function M.web()
  require("git-gud.web").open()
end

return M
