--- What git-gud can do today, registered with the lazygit parity ids each
--- action covers. Add a line to meta.parity when a feature lands.
local M = {}

function M.register()
  local reg = require("git-gud.actions").register
  local gg = function(name)
    return function(...)
      return require("git-gud")[name](...)
    end
  end

  reg("diff.worktree", gg "diff", { desc = "lazydiff: uncommitted vs HEAD" })
  reg("diff.smart", gg "smart", { desc = "worktree diff, or the menu when clean" })
  reg("diff.raw", gg "raw", { desc = "branch against origin main/master, plain text" })
  reg("diff.pick", gg "pick", {
    desc = "pick a diff: branch, commits, another branch, a commit, a..b",
    parity = { "global_keybindings.view_diffing_options" },
  })
  reg("link.open_commit", gg "open_commit", {
    desc = "open the commit's web page",
    parity = {
      "commits.open_commit_in_browser",
      "reflog.open_commit_in_browser",
      "sub_commits.open_commit_in_browser",
    },
  })
  reg("link.yank_commit", gg "yank_link", {
    desc = "yank the web URL of the commit under the cursor",
    note = "URL only; hash, diff, message and author are still missing",
    parity = {
      "commits.copy_commit_attribute_to_clipboard",
      "reflog.copy_commit_attribute_to_clipboard",
      "sub_commits.copy_commit_attribute_to_clipboard",
    },
  })
  reg("link.open_repo", gg "open_repo", { desc = "open the repo's web page" })
  reg("link.web", gg "web", { desc = "open the last diff on the host's web page" })
end

return M
