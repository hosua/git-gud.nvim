-- Stacked windows: every dialog and list Home opens over itself passes `parent = true`, so the core
-- draws it inside Home's own process instead of starting a second opentui-nvim (about 100M each).
-- The fake host records each spec; the spec, not the real core, is what git-gud controls.
-- Sites with no Home behind them (`:GitGud palette`, the commit form after the editor) pass it too
-- and the core opens those on their own, so nothing here needs a Home to exist.
local repo = require "gitrepo"
local D = require "homedriver"
local H = require "git-gud.git.home"
local git, write = repo.git, repo.write

local function grow(d, group, name)
  for _, r in ipairs(H.read(d).rows[group]) do
    if r.data.name == name or r.label:sub(-#name) == name then
      return r.data
    end
  end
  error("no " .. group .. " row: " .. name)
end

--- Every window opened so far, from `from`, must be `kinds` in order and each must ask to be stacked.
local function stacked(rec, kinds, from)
  from = from or 1
  local got = {}
  for i = from, #rec.opened do
    local w = rec.opened[i]
    got[#got + 1] = w.kind .. (w.spec.parent == true and "" or "!")
  end
  eq(kinds, got)
end

local function pick(rec, id)
  for _, r in ipairs(rec.list.sections[1].rows) do
    if r.id == id then
      rec.list.on_select(r, { handle = { close = function() end } })
      rec.list.on_close()
      vim.wait(300, function()
        return false
      end)
      return
    end
  end
  error("no choice " .. id)
end

local function fixture()
  local d = repo.init(tmpdir())
  repo.commit(d, "b.txt", "l1\nl2\nl3\n", "second")
  repo.commit(d, "c.txt", "c\n", "third")
  return d
end

describe("stacked windows: Home's sub-windows ask the core to draw them in its process", function()
  it("the row-action menu, the command palette and the target picker", function()
    local d = fixture()
    D.with_driver(d, function(rec)
      rec.tab("log").on_action("menu", { row = { data = grow(d, "commits", "third") }, handle = rec.handle })
      rec.tab("log").on_action("palette", { handle = rec.handle })
      stacked(rec, { "list", "list" })
    end)
  end)

  it("the danger confirm and the confirm of a marked range", function()
    local d = fixture()
    write(d .. "/b.txt", "mine\n")
    write(d .. "/c.txt", "mine\n")
    D.with_driver(d, function(rec)
      rec.key("status", "discard", { group = "unstaged", name = "b.txt" })
      stacked(rec, { "confirm" })
      local picked = {}
      for _, section in ipairs(rec.tab("status").sections) do
        for _, r in ipairs(section.rows) do
          picked[#picked + 1] = r
        end
      end
      local ids = vim.tbl_map(function(r)
        return r.id
      end, picked)
      rec.tab("status").on_action("home.discard", { row = picked[1], marked = ids, handle = rec.handle })
      stacked(rec, { "confirm", "confirm" })
    end, { range_marks = true, multi = true })
  end)

  it("the branch name input and the stash form", function()
    local d = fixture()
    D.with_driver(d, function(rec)
      rec.key("branches", "new_branch", grow(d, "local_refs", "main"))
      rec.key("stash", "stash_new")
      stacked(rec, { "input", "form" })
    end)
  end)

  it("the commit form, the reword input, the tag form and the remote forms", function()
    local d = fixture()
    write(d .. "/b.txt", "staged\n")
    git(d, "add", "b.txt")
    D.with_driver(d, function(rec)
      rec.key("status", "commit")
      rec.key("log", "reword", grow(d, "commits", "third"))
      rec.dialog.on_choice "y"
      vim.wait(300, function()
        return rec.input ~= nil
      end)
      rec.key("branches", "new_tag", grow(d, "local_refs", "main"))
      rec.key("repo", "remote_add")
      stacked(rec, { "form", "confirm", "input", "form", "form" })
    end)
  end)

  it("the remote editor and its input", function()
    local d = fixture()
    git(d, "remote", "add", "extra", d)
    D.with_driver(d, function(rec)
      rec.key("repo", "remote_edit", grow(d, "remotes", "extra"))
      pick(rec, "name")
      stacked(rec, { "list", "input" })
    end)
  end)

  it("the rebase plan and the reword input inside it", function()
    local d = fixture()
    D.with_driver(d, function(rec)
      rec.key("log", "rebase_start", grow(d, "commits", "second"))
      local plan = rec.list
      eq("git-gud.rebase-plan", plan.id)
      plan.on_action("reword", { row = plan.sections[1].rows[1] })
      stacked(rec, { "list", "input" })
    end)
  end)

  it("a branch's commits, a commit's files, the line picker and the Patch menu", function()
    local d = fixture()
    D.with_driver(d, function(rec)
      rec.key("branches", "sub_commits", grow(d, "local_refs", "main"))
      rec.key("log", "commit_files", grow(d, "commits", "second"))
      local files = rec.list
      files.on_select { data = { path = "b.txt" } }
      rec.key("log", "commit_files", grow(d, "commits", "second"))
      rec.list.on_action("all", { handle = rec.handle })
      rec.list.on_action("menu", { handle = rec.handle })
      pick(rec, "new")
      stacked(rec, { "list", "list", "list", "list", "list", "input" })
    end)
  end)

  it("the conflict resolver", function()
    local d = repo.init(tmpdir())
    repo.commit(d, "m.txt", "a\nb\nc\n", "base")
    git(d, "switch", "-qc", "theirs")
    repo.commit(d, "m.txt", "A\nb\nc\n", "theirs change")
    git(d, "switch", "-q", "main")
    repo.commit(d, "m.txt", "Z\nb\nc\n", "ours change")
    ok(not pcall(git, d, "merge", "theirs"))
    D.with_driver(d, function(rec)
      rec.key("status", "resolve", grow(d, "conflicts", "m.txt"))
      stacked(rec, { "list" })
    end)
  end)

  it("the worktree, submodule and log-filter forms", function()
    local root = tmpdir()
    repo.init(root .. "/src")
    local d = root .. "/super"
    repo.init(d)
    vim.env.GIT_CONFIG_COUNT, vim.env.GIT_CONFIG_KEY_0, vim.env.GIT_CONFIG_VALUE_0 =
      "1", "protocol.file.allow", "always"
    git(d, "submodule", "add", "-q", root .. "/src", "libs/sub")
    git(d, "commit", "-qm", "add sub")
    D.with_driver(d, function(rec)
      rec.key("branches", "worktree_new", grow(d, "local_refs", "main"))
      rec.key("repo", "submodule_new")
      rec.key("repo", "submodule_url", grow(d, "submodules", "libs/sub"))
      rec.key("log", "filter_log")
      stacked(rec, { "form", "form", "input", "form" })
    end)
  end)

  it("the prompts of a custom command", function()
    local config = require "git-gud.config"
    config.resolve {
      custom_commands = {
        {
          desc = "note",
          context = "global",
          command = { "git", "status" },
          prompts = {
            { type = "input", title = "Note", key = "Msg" },
            { type = "menu", title = "Pick one", key = "Which", options = { "a", "b" } },
          },
        },
      },
    }
    local d = fixture()
    local success, err = pcall(D.with_driver, d, function(rec)
      rec.key("status", "custom_1")
      rec.input.on_submit "hello"
      vim.wait(300, function()
        return #rec.opened >= 2
      end)
      stacked(rec, { "input", "list" })
    end)
    config.resolve {}
    assert(success, err)
  end)
end)
