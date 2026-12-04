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

  reg("diff.worktree", gg "diff", { desc = "uncommitted vs HEAD" })
  -- Both panes operate on the same reviewed selection. Custom patch
  -- composition and moving changes between commits are separate features.
  local staging = {}
  for _, area in ipairs { "main_panel_normal", "secondary" } do
    for _, name in ipairs {
      "switch_diff_pane",
      "toggle_range_select",
      "edit_file",
      "stage",
      "discard",
      "copy_selected_diff_lines_to_clipboard",
      "go_to_previous_hunk",
      "go_to_next_hunk",
      "go_to_previous_file",
      "go_to_next_file",
    } do
      staging[#staging + 1] = area .. "." .. name
    end
  end
  reg("diff.staging", function(opts)
    return require("git-gud.diff").open(opts or { mode = "diff" })
  end, { desc = "review and stage files, hunks or selected lines", parity = staging })
  reg("diff.smart", gg "smart", { desc = "worktree diff, or the menu when clean" })
  reg("diff.raw", gg "raw", { desc = "branch against origin main/master, plain text" })
  reg("diff.pick", gg "pick", {
    desc = "pick a diff: branch, commits, another branch, a commit, a..b",
    note = "reverse direction is by typing b..a",
    parity = { "global_keybindings.view_diffing_options" },
  })
  reg("link.open_commit", gg "open_commit", {
    desc = "open the commit's web page",
    note = "works on the cursor/blame commit only until the log/reflog panels exist",
    parity = {
      "commits.open_commit_in_browser",
      "reflog.open_commit_in_browser",
      "sub_commits.open_commit_in_browser",
    },
  })
  reg("link.yank_commit", gg "yank_link", {
    desc = "yank the web URL of the commit under the cursor",
    note = "URL only; does not cover the Copy... menu (hash, diff, message, author), so it claims no parity id",
  })
  reg("link.open_repo", gg "open_repo", { desc = "open the repo's web page" })
  reg("link.web", gg "web", { desc = "open the last diff on the host's web page" })
end

return M
