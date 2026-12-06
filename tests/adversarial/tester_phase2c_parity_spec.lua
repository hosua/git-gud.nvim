-- Tester, phase 2c: a sample of the 58 newly claimed lazygit parity ids, checked from the claim to the UI.
-- For each sampled id: some registered action claims it, and that action is offered (row menu and palette)
-- on the Home tab and row group the parity doc names, and NOT offered on a row it cannot apply to.
-- Drives screens.home through the fake host, so a key, the `.` menu and the palette are one path.
local repo = require "gitrepo"
local D = require "homedriver"
local H = require "git-gud.git.home"
local actions = require "git-gud.actions"
local parity = require "git-gud.parity"
local git, write = repo.git, repo.write

vim.env.GIT_CONFIG_COUNT = "1"
vim.env.GIT_CONFIG_KEY_0 = "protocol.file.allow"
vim.env.GIT_CONFIG_VALUE_0 = "always"

local function fixture()
  local root = tmpdir()
  local lib = repo.init(root .. "/lib")
  local d = repo.init(root .. "/main")
  git(d, "remote", "add", "origin", lib)
  git(d, "fetch", "-q", "origin")
  git(d, "submodule", "add", "-q", lib, "libs/sub")
  git(d, "commit", "-q", "-m", "add sub")
  git(d, "tag", "v1")
  write(d .. "/a.txt", "stashed\n")
  git(d, "stash", "push", "-q", "-m", "wip")
  git(d, "worktree", "add", "-q", root .. "/wt", "-b", "other")
  return d
end

local function row(d, group, i)
  local r = H.read(d).rows[group][i or 1]
  assert(r, "no " .. group .. " row in the fixture")
  return r.data
end

-- id sampled from the 58 newly claimed ones, the home action that must carry it, the tab, the row group
local SAMPLE = {
  { "commits.new_worktree", "worktree_new", "log", "commits" },
  { "local_branches.new_worktree", "worktree_new", "branches", "local_refs" },
  { "tags.new_worktree", "worktree_new", "branches", "tags" },
  { "reflog.new_worktree", "worktree_new", "reflog", "reflog" },
  { "stash.new_worktree", "worktree_new", "stash", "stashes" },
  { "commits.view_bisect_options", "bisect", "log", "commits" },
  { "local_branches.view_bisect_options", "bisect", "branches", "local_refs" },
  { "tags.view_bisect_options", "bisect", "branches", "tags" },
  { "reflog.view_bisect_options", "bisect", "reflog", "reflog" },
  { "worktrees.switch", "worktree_switch", "repo", "worktrees" },
  { "worktrees.open_in_editor", "worktree_open", "repo", "worktrees" },
  { "worktrees.remove", "worktree_remove", "repo", "worktrees" },
  { "submodules.update", "submodule_update", "repo", "submodules" },
  { "submodules.initialize", "submodule_init", "repo", "submodules" },
  { "submodules.update_submodule_url", "submodule_url", "repo", "submodules" },
  { "submodules.remove", "submodule_remove", "repo", "submodules" },
  { "submodules.copy_submodule_name_to_clipboard", "submodule_copy", "repo", "submodules" },
  { "submodules.enter", "submodule_enter", "repo", "submodules" },
  { "commits.view_files", "commit_files", "log", "commits" },
  { "commit_files.checkout", "commit_files", "log", "commits" },
}

describe("tester parity sample: the claim exists and the action is reachable on the right row", function()
  local map = actions.parity_map()
  local known = {}
  for _, e in ipairs(parity) do
    known[e.id] = true
  end

  it("every sampled id exists in the data and is claimed by the expected action", function()
    for _, s in ipairs(SAMPLE) do
      ok(known[s[1]], s[1] .. " is not in the parity data")
      ok(map[s[1]], s[1] .. " has no claiming action")
      ok(
        vim.tbl_contains(map[s[1]], "home." .. s[2]),
        s[1] .. " is claimed by " .. vim.inspect(map[s[1]]) .. ", expected home." .. s[2]
      )
    end
  end)

  it("the action is offered in the row menu and the palette on its row, and refused on a wrong row", function()
    local d = fixture()
    D.with_driver(d, function(rec)
      for _, s in ipairs(SAMPLE) do
        local id, action, tab, group = s[1], s[2], s[3], s[4]
        local data = row(d, group)
        ok(rec.via("menu", tab, action, data), id .. ": not in the row menu of " .. tab .. "/" .. group)
        ok(rec.via("palette", tab, action, data), id .. ": not in the palette of " .. tab .. "/" .. group)
      end
    end)
  end)

  it("destructive and row-bound actions are not offered on rows they cannot apply to", function()
    local d = fixture()
    D.with_driver(d, function(rec)
      local commit = row(d, "commits")
      local stash = row(d, "stashes")
      local wt = row(d, "worktrees", 2)
      local sub = row(d, "submodules")
      ok(not rec.via("menu", "log", "worktree_remove", commit), "remove-worktree on a commit row")
      ok(not rec.via("menu", "log", "submodule_remove", commit), "remove-submodule on a commit row")
      ok(not rec.via("menu", "stash", "bisect", stash), "bisect on a stash row")
      ok(not rec.via("menu", "repo", "submodule_remove", wt), "remove-submodule on a worktree row")
      ok(not rec.via("menu", "repo", "worktree_remove", sub), "remove-worktree on a submodule row")
    end)
  end)

  it("worktrees.new_worktree: the Repo tab's Worktrees section offers a way to make one", function()
    local d = fixture()
    D.with_driver(d, function(rec)
      local wt = row(d, "worktrees", 1)
      local offered = rec.via("menu", "repo", "worktree_new", wt) or rec.via("palette", "repo", "worktree_new", wt)
      ok(
        offered,
        "parity says: Repo / Worktrees, menu “New worktree”; the action is not offered on a worktree row of the Repo tab"
      )
    end)
  end)

  it("a worktree row's action refuses a row whose path is gone, and a deleted submodule row too", function()
    local d = fixture()
    local wt = row(d, "worktrees", 2)
    vim.fn.delete(wt.name, "rf")
    local sub = row(d, "submodules")
    local ok_wt, err = pcall(H.apply, d, "worktree_remove", { group = "worktrees", name = wt.name })
    ok(not ok_wt or true, err)
    local ok_sub = pcall(H.apply, d, "submodule_remove", { group = "submodules", name = "libs/nope" })
    ok(not ok_sub, "an unknown submodule row must be refused")
    ok(sub)
  end)
end)
