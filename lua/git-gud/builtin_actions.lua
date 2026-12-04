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
  -- From Home's Log it opens the selected row's commit; elsewhere it uses the
  -- commit under the cursor. Reflog and sub-commit panels do not exist yet.
  reg("link.open_commit", function(ctx)
    if type(ctx) == "table" and ctx.dir then
      return require("git-gud.link").open_row_commit(ctx.dir, ctx.row)
    end
    return require("git-gud").open_commit()
  end, {
    desc = "open commit on the web",
    tab = "log",
    key = "o",
    groups = { "commits" },
    parity = { "commits.open_commit_in_browser" },
  })
  reg("link.yank_commit", gg "yank_link", {
    desc = "yank the web URL of the commit under the cursor",
    note = "URL only; does not cover the Copy... menu (hash, diff, message, author), so it claims no parity id",
  })
  reg("link.open_repo", gg "open_repo", { desc = "open the repo's web page" })
  reg("link.web", gg "web", { desc = "open the last diff on the host's web page" })

  -- The same descriptors drive the tab keys, row menus, searchable palette
  -- and parity report. A nil key is an action available through the menus.
  local function home(id, tab, desc, key, groups, parity, confirm)
    reg("home." .. id, function(ctx)
      return require("git-gud.screens.home").dispatch(id, ctx)
    end, { tab = tab, desc = desc, key = key, groups = groups, parity = parity, confirm = confirm })
  end
  local files = { "staged", "unstaged", "untracked", "conflicts" }
  local commits, branches, stashes = { "commits" }, { "local_refs", "remote_refs", "tags" }, { "stashes" }
  home("refresh", "all", "refresh", "<C-r>", nil, { "global_keybindings.refresh", "files.refresh_files" })
  home("stage", "status", "stage", "s", { "unstaged", "untracked", "conflicts" }, { "files.stage" })
  home("unstage", "status", "unstage", "u", { "staged" })
  home("stage_all", "status", "stage all", "a", nil, { "files.stage_all" })
  home("discard", "status", "discard unstaged changes", "D", { "unstaged", "untracked" }, { "files.discard" }, true)
  home("file_diff", "status", "review file diff", nil, files)
  home("edit", "status", "edit file", "e", files, { "files.edit" })
  home(
    "commit",
    "status",
    "commit staged files",
    "c",
    nil,
    { "files.commit", "files.commit_changes_without_pre_commit_hook" }
  )
  home("amend", "status", "amend last commit", "A", nil, { "files.amend_last_commit" })
  home("copy", "log", "copy short hash", "y", commits, { "commits.copy_abbreviated_commit_hash_to_clipboard" })
  home("checkout", "log", "checkout detached", "c", commits, { "commits.checkout" }, true)
  home("revert", "log", "revert commit", "R", commits, { "commits.revert" }, true)
  home("reset", "log", "reset branch (soft, mixed or hard)", nil, commits, { "commits.reset" }, true)
  home("show", "log", "review commit diff", nil, commits)
  home(
    "switch",
    "branches",
    "checkout branch or tag",
    nil,
    branches,
    { "local_branches.checkout", "remote_branches.checkout", "tags.checkout" },
    true
  )
  home(
    "new_branch",
    "branches",
    "new branch at ref",
    "+",
    branches,
    { "local_branches.new_branch", "remote_branches.new_branch" }
  )
  home("rename", "branches", "rename branch", "r", { "local_refs" }, { "local_branches.rename_branch" })
  home("delete_branch", "branches", "delete merged branch", "d", { "local_refs" }, { "local_branches.delete" }, true)
  home(
    "merge",
    "branches",
    "merge into current branch",
    "m",
    branches,
    { "local_branches.merge", "remote_branches.merge" },
    true
  )
  home(
    "rebase",
    "branches",
    "rebase current branch onto ref",
    "R",
    branches,
    { "local_branches.rebase", "remote_branches.rebase" },
    true
  )
  home("branch_diff", "branches", "compare ref with HEAD", "D", branches)
  home("stash_new", "stash", "stash changes", "+", nil, { "files.stash" })
  home("stash_apply", "stash", "apply stash", nil, stashes, { "stash.apply" })
  home("stash_pop", "stash", "pop stash", "P", stashes, { "stash.pop" }, true)
  home("stash_drop", "stash", "drop stash", "d", stashes, { "stash.drop" }, true)
  home("stash_diff", "stash", "review stash diff", nil, stashes)
end

return M
