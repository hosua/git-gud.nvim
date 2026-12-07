--- What git-gud can do today, registered with the lazygit parity ids each
--- action covers. Add a line to meta.parity when a feature lands.
local M = {}

--- (Re)register the commands of `custom_commands`. Called when the registry
--- loads and again whenever `setup()` resolves a new config.
function M.sync_custom()
  local actions = require "git-gud.actions"
  for _, a in ipairs(actions.list()) do
    if a.id:match "^home%.custom_%d+$" then
      actions.unregister(a.id)
    end
  end
  local custom = require "git-gud.git.custom"
  for n, c in ipairs(require("git-gud.config").get().custom_commands or {}) do
    local where = custom.CONTEXTS[c.context or "global"]
    local id = "custom_" .. n
    actions.register("home." .. id, function(ctx)
      return require("git-gud.screens.home").dispatch(id, ctx)
    end, { tab = where.tab, desc = c.desc, key = c.key, groups = where.groups, custom = c })
  end
end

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
    tab = { "log", "reflog" },
    key = "o",
    groups = { "commits", "reflog" },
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
  -- `V` range marks on Status (opentui `range_marks`): stage, unstage and discard take every marked file.
  home("stage", "status", "stage", "s", { "unstaged", "untracked", "conflicts" }, {
    "files.stage",
    "list_panel_navigation.toggle_range_select",
  })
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
  local history, both = { "commits", "reflog" }, { "log", "reflog" }
  home("copy", both, "copy short hash", "y", history, {
    "commits.copy_abbreviated_commit_hash_to_clipboard",
    "reflog.copy_abbreviated_commit_hash_to_clipboard",
    "sub_commits.copy_abbreviated_commit_hash_to_clipboard",
  })
  home(
    "checkout",
    both,
    "checkout detached",
    "c",
    history,
    { "commits.checkout", "reflog.checkout", "sub_commits.checkout" },
    true
  )
  home("revert", "log", "revert commit", "R", commits, { "commits.revert" }, true)
  home(
    "reset",
    both,
    "reset branch (soft, mixed or hard)",
    nil,
    history,
    { "commits.reset", "reflog.reset", "sub_commits.reset" },
    true
  )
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
  home(
    "delete_branch",
    "branches",
    "delete branch or tag",
    "d",
    { "local_refs", "remote_refs", "tags" },
    { "local_branches.delete", "remote_branches.delete", "tags.delete" },
    true
  )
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

  -- Phase 2b: rebase mode, cherry-pick, conflicts, reflog and undo, tags, remotes.
  -- Anything that rewrites history confirms first, in danger.
  local rewrite = "rewrites the commits above it"
  home("rebase_start", "log", "rebase from here", "i", commits, {
    "commits.start_interactive_rebase",
    "commits.pick",
  })
  home("reword", "log", "reword commit message", "r", commits, { "commits.reword" }, true)
  home("squash", "log", "squash into the commit below (" .. rewrite .. ")", "s", commits, { "commits.squash" }, true)
  home("fixup", "log", "fixup into the commit below (" .. rewrite .. ")", "f", commits, { "commits.fixup" }, true)
  home("drop", "log", "drop commit (" .. rewrite .. ")", "d", commits, { "commits.drop" }, true)
  home("stop", "log", "stop at commit to amend it", "e", commits, { "commits.edit_start_interactive_rebase" }, true)
  home("move_up", "log", "move commit up (newer)", "<C-k>", commits, { "commits.move_commit_up_one" }, true)
  home("move_down", "log", "move commit down (older)", "<C-j>", commits, { "commits.move_commit_down_one" }, true)
  home(
    "fixup_commit",
    "log",
    "create fixup commit from staged changes",
    nil,
    commits,
    { "commits.create_fixup_commit" }
  )
  home("copy_pick", both, "copy commit (mark for cherry-pick)", "C", history, {
    "commits.copy_cherry_pick",
    "reflog.copy_cherry_pick",
    "sub_commits.copy_cherry_pick",
  })
  home("paste", both, "paste copied commits (cherry-pick)", "V", nil, { "commits.paste_cherry_pick" }, true)
  home("reset_copied", both, "reset copied commits selection", nil, nil, {
    "commits.reset_copied_cherry_picked_commits_selection",
    "reflog.reset_copied_cherry_picked_commits_selection",
    "sub_commits.reset_copied_cherry_picked_commits_selection",
  })
  home("branch_from", both, "new branch from commit", "+", history, {
    "commits.create_new_branch_off_of_commit",
    "reflog.create_new_branch_off_of_commit",
    "sub_commits.create_new_branch_off_of_commit",
  })
  home("tag_commit", "log", "tag commit", "T", commits, { "commits.tag_commit" })
  home("undo", both, "undo last history move", "u", nil, { "global_keybindings.undo" }, true)
  home("redo", both, "redo", "U", nil, { "global_keybindings.redo" }, true)

  home("ours", "status", "keep the HEAD side of the file", "o", { "conflicts" }, nil, true)
  home("theirs", "status", "keep the incoming side of the file", "t", { "conflicts" }, nil, true)
  home("resolve", "status", "resolve conflicts hunk by hunk", "M", { "conflicts" }, {
    "files.view_merge_conflict_options",
    "main_panel_merging.view_merge_conflict_options",
    "main_panel_merging.pick_hunk",
    "main_panel_merging.pick_both_hunks",
    "main_panel_merging.undo",
    "main_panel_merging.edit_file",
    "main_panel_merging.return_to_files_panel",
  })
  home("operation", "all", "continue/skip/abort", "O", nil, {
    "global_keybindings.view_merge_rebase_options",
  })
  home("op_continue", "all", "continue the operation in progress", nil)
  home("op_skip", "all", "skip the step of the operation in progress", nil, nil, nil, true)
  home("op_abort", "all", "abort the operation in progress", nil, nil, nil, true)

  home("new_tag", "branches", "new tag at ref", "T", branches, { "tags.new_tag", "local_branches.new_tag" })
  home("push_ref", "branches", "push branch or tag", "P", { "local_refs", "tags" }, { "tags.push_tag" })
  home("upstream", "branches", "upstream options", "u", { "local_refs", "remote_refs" }, {
    "local_branches.view_upstream_options",
    "remote_branches.set_as_upstream",
  })
  home("push", "status", "push current branch", "P")
  home("force_push", "status", "force push with lease (overwrites the remote branch)", nil, nil, nil, true)
  home("pull", "status", "pull (fast-forward only)", "F")
  home("fetch", "status", "fetch all remotes", "f", nil, { "files.fetch" })

  local remotes = { "remotes" }
  home("remote_add", "repo", "new remote", "+", nil, { "remotes.new_remote" })
  home("remote_remove", "repo", "remove remote", "d", remotes, { "remotes.remove" }, true)
  home("remote_rename", "repo", "rename remote", "r", remotes)
  home("remote_edit", "repo", "edit remote name or URL", "e", remotes, { "remotes.edit" })
  home("remote_fetch", "repo", "fetch remote", "f", remotes, { "remotes.fetch" })
  home("remote_branches", "repo", "show the remote's branches", nil, remotes, { "remotes.view_branches" })

  -- Phase 2c: custom patches, bisect, worktrees, submodules, custom commands, filtering.
  local refs = { "commits", "reflog", "local_refs", "remote_refs", "tags" }
  local patch_ids = {}
  for _, name in ipairs {
    "select_individual_changes",
    "apply_the_patch",
    "apply_it_in_reverse",
    "remove_it_from_its_original_commit",
    "move_it_to_the_index",
    "move_it_to_a_new_commit",
    "insert_it_as_a_commit_before_the_selected_commit",
    "move_it_into_an_existing_commit",
    "copy_patch_contents",
    "clear_the_patch",
  } do
    patch_ids[#patch_ids + 1] = "custom_patch_details." .. name
  end
  table.insert(patch_ids, "global_keybindings.view_custom_patch_options")
  home("patch_menu", "all", "custom patch: apply, move or copy", "<C-p>", nil, patch_ids)
  home("commit_files", both, "files of the commit (build a patch)", nil, history, {
    "commits.view_files",
    "sub_commits.view_files",
    "commit_files.toggle_file_included_in_patch",
    "commit_files.toggle_all_files",
    "commit_files.focus_file_diff_toggle_directory",
    "commit_files.toggle_file_tree_view",
    "commit_files.collapse_all_files",
    "commit_files.expand_all_files",
    "commit_files.copy_path_to_clipboard",
    "commit_files.copy_to_clipboard",
    "commit_files.checkout",
    "commit_files.discard",
    "commit_files.edit",
    "commit_files.open_file",
    "commit_files.filter_the_current_view_by_text",
  })
  home("bisect", { "log", "branches", "reflog" }, "bisect: start, mark or reset", "b", refs, {
    "commits.view_bisect_options",
    "local_branches.view_bisect_options",
    "remote_branches.view_bisect_options",
    "reflog.view_bisect_options",
    "sub_commits.view_bisect_options",
    "tags.view_bisect_options",
  })
  local worktree_bases = { "commits", "reflog", "local_refs", "remote_refs", "tags", "stashes" }
  home("worktree_new", { "log", "branches", "reflog", "stash", "repo" }, "new worktree", "w", worktree_bases, {
    "worktrees.new_worktree",
    "commits.new_worktree",
    "local_branches.new_worktree",
    "remote_branches.new_worktree",
    "reflog.new_worktree",
    "stash.new_worktree",
    "tags.new_worktree",
    "sub_commits.new_worktree",
  })
  home("sub_commits", "branches", "commits of the branch or tag", "L", branches, {
    "sub_commits.copy_commit_attribute_to_clipboard",
    "sub_commits.search_the_current_view_by_text",
  })
  home("difftool", { "status", "log", "branches", "reflog" }, "open the external diff tool (git difftool)", "<C-t>", {
    "staged",
    "unstaged",
    "commits",
    "reflog",
    "local_refs",
    "remote_refs",
    "tags",
  }, {
    "files.open_external_diff_tool_git_difftool",
    "commits.open_external_diff_tool_git_difftool",
    "reflog.open_external_diff_tool_git_difftool",
    "local_branches.open_external_diff_tool_git_difftool",
    "remote_branches.open_external_diff_tool_git_difftool",
    "tags.open_external_diff_tool_git_difftool",
    "sub_commits.open_external_diff_tool_git_difftool",
    "commit_files.open_external_diff_tool_git_difftool",
  })
  local worktrees, submodules = { "worktrees" }, { "submodules" }
  home(
    "worktree_switch",
    "repo",
    "switch to the worktree (changes the working directory)",
    nil,
    worktrees,
    { "worktrees.switch" },
    true
  )
  home("worktree_open", "repo", "open the worktree in the editor", nil, worktrees, { "worktrees.open_in_editor" })
  home("worktree_remove", "repo", "remove the worktree and its metadata", nil, worktrees, { "worktrees.remove" }, true)
  home("submodule_enter", "repo", "enter the submodule", nil, submodules, { "submodules.enter" })
  home("submodule_parent", "repo", "parent repo", "<BS>", nil)
  home("submodule_update", "repo", "update submodule", "u", submodules, { "submodules.update" })
  home("submodule_init", "repo", "initialize the submodule", nil, submodules, { "submodules.initialize" })
  home(
    "submodule_bulk",
    "repo",
    "all submodules: initialize, update or deinitialize",
    nil,
    nil,
    { "submodules.view_bulk_submodule_options" }
  )
  home("submodule_new", "repo", "new submodule", nil, nil, { "submodules.new_submodule" })
  home("submodule_url", "repo", "change the submodule's URL", nil, submodules, { "submodules.update_submodule_url" })
  home("submodule_remove", "repo", "remove the submodule", nil, submodules, { "submodules.remove" }, true)
  home(
    "submodule_copy",
    "repo",
    "copy the submodule's path",
    nil,
    submodules,
    { "submodules.copy_submodule_name_to_clipboard" }
  )
  home(
    "filter_log",
    "all",
    "filter the commit log by author or path",
    nil,
    nil,
    { "global_keybindings.view_filter_options" }
  )
  home(
    "filter_status",
    "status",
    "show only staged, unstaged, tracked or untracked files",
    nil,
    nil,
    { "files.filter_files_by_status" }
  )
  home("filter_text", "all", "narrow a list by text (press / in it)", nil, nil, {
    "files.filter_the_current_view_by_text",
    "local_branches.filter_the_current_view_by_text",
    "remote_branches.filter_the_current_view_by_text",
    "tags.filter_the_current_view_by_text",
    "stash.filter_the_current_view_by_text",
    "reflog.filter_the_current_view_by_text",
    "remotes.filter_the_current_view_by_text",
    "worktrees.filter_the_current_view_by_text",
    "submodules.filter_the_current_view_by_text",
    "menu.filter_the_current_view_by_text",
  })

  home("custom_commands", "all", "custom commands from your config…", nil, nil, { "configuration.custom_commands" })
  M.sync_custom()

  -- Legend order when the window is narrow: the keys used most stay (1),
  -- the rest drop first. The row menu and the palette list everything.
  local priority = {
    refresh = 3,
    patch_menu = 3,
    commit_files = 2,
    bisect = 3,
    worktree_new = 1,
    submodule_update = 1,
    submodule_parent = 1,
    copy = 3,
    checkout = 3,
    revert = 3,
    ["link.open_commit"] = 3,
    rebase_start = 1,
    reword = 1,
    copy_pick = 1,
    paste = 1,
    squash = 2,
    fixup = 2,
    drop = 2,
    stop = 3,
    move_up = 3,
    move_down = 3,
    branch_from = 3,
    tag_commit = 3,
    undo = 2,
    redo = 3,
    ours = 1,
    theirs = 1,
    resolve = 1,
    push = 2,
    pull = 2,
    fetch = 2,
    operation = 1,
    new_tag = 3,
    push_ref = 2,
    upstream = 2,
    delete_branch = 2,
    merge = 3,
    rebase = 3,
    branch_diff = 3,
    remote_add = 1,
    remote_remove = 2,
    remote_rename = 3,
    remote_edit = 2,
    remote_fetch = 2,
  }
  for id, level in pairs(priority) do
    local entry = require("git-gud.actions").get(id:find(".", 1, true) and id or ("home." .. id))
    if entry then
      entry.meta.priority = level
    end
  end
end

return M
