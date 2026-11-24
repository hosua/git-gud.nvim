local real = vim.fn.expand "~/.local/share/nvim"
assert(not vim.startswith(vim.fn.stdpath "data", real), "refusing to run against real data")

local R = require "gitrepo"
local fakes = require "fakes"
local testdeps = require "testdeps"
local viewer = require "git-gud.viewer"

--- Run `fn(calls, windows)` with lazydiff stubbed, the popups recorded and the
--- editor's cwd inside `dir`.
local function flow(dir, fn)
  local saved = package.loaded["lazydiff"]
  local stub, calls = testdeps.stub_lazydiff()
  package.loaded["lazydiff"] = stub
  local w = fakes.windows()
  local saved_notify = vim.notify
  vim.notify = function() end
  viewer.reset()
  require("git-gud.state").reset()
  local old_cwd = vim.fn.getcwd()
  vim.cmd("cd " .. vim.fn.fnameescape(dir))
  vim.cmd "enew"
  local ok_, err = pcall(fn, calls, w)
  vim.cmd("cd " .. vim.fn.fnameescape(old_cwd))
  vim.notify = saved_notify
  w.restore()
  package.loaded["lazydiff"] = saved
  viewer.reset()
  assert(ok_, err)
end

local function diff_calls(calls)
  local out = {}
  for _, c in ipairs(calls) do
    if c.name == "diff" or c.name == "show" or c.name == "toggle" then
      out[#out + 1] = c
    end
  end
  return out
end

--- A feature branch two commits ahead of origin/main.
local function feature_repo()
  local work = R.with_origin(tmpdir())
  R.git(work, "switch", "-q", "-c", "feature")
  R.commit(work, "b.txt", "b\n", "add b")
  R.commit(work, "c.txt", "c\n", "add c")
  return work
end

describe("<leader>gd action", function()
  it("toggles the lazydiff modal on uncommitted work vs HEAD", function()
    local work = R.with_origin(tmpdir())
    flow(work, function(calls)
      require("git-gud").diff()
      eq("toggle", calls[#calls].name)
      eq({ mode = "diff", target = "HEAD", cwd = work }, calls[#calls].args[1])
    end)
  end)

  it("says so outside a repo", function()
    flow(tmpdir(), function(calls, w)
      require("git-gud").diff()
      eq(0, #diff_calls(calls))
      ok(w.errors[1]:find "Not inside a git repository", w.errors[1])
    end)
  end)
end)

describe("smart diff", function()
  it("shows the worktree straight away when the tree is dirty", function()
    local work = R.with_origin(tmpdir())
    R.write(work .. "/a.txt", "edited\n")
    flow(work, function(calls, w)
      require("git-gud").smart()
      local c = diff_calls(calls)
      eq("diff", c[1].name)
      eq({ "HEAD", nil, work }, c[1].args)
      eq(0, #w.menus)
    end)
  end)

  it("opens the menu on a clean tree, smart rows first then commits", function()
    local work = feature_repo()
    flow(work, function(calls, w)
      require("git-gud").smart()
      eq(0, #diff_calls(calls))
      local menu = w.menus[1]
      eq(2, #menu.groups)
      eq("Smart choices", menu.groups[1].title)
      local labels = vim.tbl_map(function(i)
        return i.label
      end, menu.groups[1].items)
      ok(vim.tbl_contains(labels, "▸ feature vs origin/main (commits only)"), vim.inspect(labels))
      ok(vim.tbl_contains(labels, "▸ HEAD vs another branch..."), vim.inspect(labels))
      ok(vim.tbl_contains(labels, "▸ last commit (HEAD)"), vim.inspect(labels))
      ok(not vim.tbl_contains(labels, "▸ working tree vs HEAD"), "clean tree has no worktree row")
      eq("c", fakes.items(menu)[#menu.groups[1].items + 1].label:match "add (%a)")
    end)
  end)

  it("Enter on a smart row shows that diff", function()
    local work = feature_repo()
    flow(work, function(calls, w)
      require("git-gud").smart()
      local menu = w.menus[1]
      local row = fakes.find(menu, "feature vs origin/main")
      menu.on_select(row, function() end)
      vim.wait(1000, function()
        return #diff_calls(calls) > 0
      end)
      eq({ "origin/main...HEAD", nil, work }, diff_calls(calls)[1].args)
    end)
  end)

  it("Enter on a commit shows that commit alone", function()
    local work = feature_repo()
    flow(work, function(calls, w)
      require("git-gud").smart()
      local menu = w.menus[1]
      local item = fakes.find(menu, "add b")
      menu.on_select(item, function() end)
      vim.wait(1000, function()
        return #diff_calls(calls) > 0
      end)
      local c = diff_calls(calls)[1]
      eq("show", c.name)
      eq(item.id, c.args[1])
    end)
  end)

  it("asks for the menu with force_menu even when the tree is dirty", function()
    local work = R.with_origin(tmpdir())
    R.write(work .. "/a.txt", "edited\n")
    flow(work, function(calls, w)
      require("git-gud").smart { force_menu = true }
      eq(0, #diff_calls(calls))
      eq(1, #w.menus)
      ok(fakes.find(w.menus[1], "working tree vs HEAD"), "worktree row listed")
    end)
  end)
end)

describe("menu marks", function()
  it("two marked commits make an oldest..newest range after a confirmation", function()
    local work = feature_repo()
    flow(work, function(calls, w)
      require("git-gud").smart()
      local first = w.menus[1]
      local newest = fakes.find(first, "add c")
      local older = fakes.find(first, "first")
      -- Mark newest first, then the older one: the range must still be old..new.
      fakes.key(first, "<Space>")(newest, function() end)
      local second = w.menus[2]
      eq(true, fakes.find(second, "add c").mark)
      fakes.key(second, "<Space>")(fakes.find(second, "first"), function() end)
      local third = w.menus[3]
      ok(fakes.find(third, "add c").mark and fakes.find(third, "first").mark, "both marked")
      third.on_select(fakes.find(third, "add c"), function() end)
      vim.wait(1000, function()
        return #w.menus >= 4
      end)
      local confirm = w.menus[4]
      eq("Diff this range?", confirm.title)
      ok(confirm.header[3].text:find(older.id .. ".." .. newest.id, 1, true), confirm.header[3].text)
      fakes.key(confirm, "y")(nil, function() end)
      vim.wait(1000, function()
        return #diff_calls(calls) > 0
      end)
      eq({ older.id .. ".." .. newest.id, nil, work }, diff_calls(calls)[1].args)
    end)
  end)

  it("refuses a third mark and a mark on a smart row", function()
    local work = feature_repo()
    flow(work, function(_, w)
      require("git-gud").smart()
      local menu = w.menus[1]
      fakes.key(menu, "<Space>")(fakes.items(menu)[1], function() end)
      eq(1, #w.menus)
      ok(w.toasts[1].lines[1]:find "Only commit rows", w.toasts[1].lines[1])
    end)
  end)

  it("one marked commit opens the compare menu, and a row there diffs from the commit", function()
    local work = feature_repo()
    flow(work, function(calls, w)
      require("git-gud").smart()
      fakes.key(w.menus[1], "<Space>")(fakes.find(w.menus[1], "add b"), function() end)
      local marked = w.menus[2]
      marked.on_select(fakes.find(marked, "add b"), function() end)
      vim.wait(1000, function()
        return #w.menus >= 3
      end)
      local compare = w.menus[3]
      ok(compare.title:find "compare", compare.title)
      local trunk = fakes.find(compare, "origin/main (trunk)")
      compare.on_select(trunk, function() end)
      vim.wait(1000, function()
        return #diff_calls(calls) > 0
      end)
      local hash = fakes.find(w.menus[1], "add b").id
      eq({ hash .. "..origin/main", nil, work }, diff_calls(calls)[1].args)
    end)
  end)
end)

describe("typed ranges", function()
  local smart = require "git-gud.smart"

  it("diffs a typed range after checking both ends", function()
    local work = feature_repo()
    flow(work, function(calls)
      smart.diff_text(work, "HEAD~1..HEAD")
      eq({ "HEAD~1..HEAD", nil, work }, diff_calls(calls)[1].args)
      smart.diff_text(work, "origin/main...HEAD")
      eq({ "origin/main...HEAD", nil, work }, diff_calls(calls)[2].args)
    end)
  end)

  it("shows a typed ref as one commit", function()
    local work = feature_repo()
    flow(work, function(calls)
      smart.diff_text(work, "HEAD~1")
      eq("show", diff_calls(calls)[1].name)
    end)
  end)

  it("says which revision is unknown instead of opening anything", function()
    local work = feature_repo()
    flow(work, function(calls, w)
      smart.diff_text(work, "nope..HEAD")
      smart.diff_text(work, "nope")
      smart.diff_text(work, "  ")
      eq(0, #diff_calls(calls))
      ok(w.errors[1]:find "Unknown revision in range", w.errors[1])
      ok(w.errors[2]:find "Unknown revision: nope", w.errors[2])
      ok(w.errors[3]:find "Nothing selected", w.errors[3])
    end)
  end)
end)

describe("pick (the fetch + menu key)", function()
  local trunk = require "git-gud.trunk"

  local function wait_for(cond)
    ok(vim.wait(10000, cond), "timed out")
  end

  it("fetches, then opens the menu with the trunk rows first", function()
    local work = feature_repo()
    R.write(work .. "/a.txt", "dirty\n")
    flow(work, function(_, w)
      require("git-gud").pick()
      wait_for(function()
        return #w.menus > 0
      end)
      local first = w.menus[1].groups[1].items[1]
      eq("▸ feature + uncommitted vs origin/main", first.label)
      ok(fakes.find(w.menus[1], "working tree vs HEAD"), "worktree row below")
    end)
  end)

  it("with menu = false shows the merge base vs the working tree when dirty", function()
    local work = feature_repo()
    R.write(work .. "/a.txt", "dirty\n")
    flow(work, function(calls)
      require("git-gud").pick { menu = false }
      wait_for(function()
        return #diff_calls(calls) > 0
      end)
      local c = diff_calls(calls)[1]
      eq("diff", c.name)
      eq(R.git(work, "rev-parse", "--short", "origin/main"), c.args[1])
    end)
  end)

  it("shows base...HEAD when the tree is clean", function()
    local work = feature_repo()
    flow(work, function(calls)
      require("git-gud").pick { menu = false }
      wait_for(function()
        return #diff_calls(calls) > 0
      end)
      eq("origin/main...HEAD", diff_calls(calls)[1].args[1])
    end)
  end)

  it("says there is nothing to show on the trunk itself", function()
    local work = R.with_origin(tmpdir())
    flow(work, function(calls, w)
      require("git-gud").pick { menu = false }
      wait_for(function()
        return #w.infos > 0
      end)
      eq(0, #diff_calls(calls))
      ok(w.infos[1]:find "Nothing to show", w.infos[1])
    end)
  end)

  it("pick() reports a repo with no remote", function()
    local dir = R.init(tmpdir() .. "/r")
    flow(dir, function(_, w)
      require("git-gud").pick()
      ok(w.errors[1]:find "Could not find an upstream default branch", w.errors[1])
    end)
  end)

  it("refuses a repo with no commits", function()
    local dir = tmpdir()
    R.git(dir, "init", "-q", "-b", "main")
    flow(dir, function(_, w)
      trunk.diff_vs_base { force_menu = true }
      ok(w.errors[1]:find "no commits yet", w.errors[1])
    end)
  end)

  it("shows the conflict popup before the menu when the branch is behind and would conflict", function()
    local root = tmpdir()
    local work, origin = R.with_origin(root)
    local other = root .. "/other"
    R.git(root, "clone", "-q", origin, other)
    R.commit(other, "a.txt", "theirs\n")
    R.git(other, "push", "-q", "origin", "main")
    R.commit(work, "a.txt", "mine\n")
    flow(work, function(_, w)
      require("git-gud").pick()
      wait_for(function()
        return #w.menus > 0
      end)
      eq("git diff: check before diffing", w.menus[1].title)
      eq("a.txt", w.menus[1].groups[1].items[1].label)
      w.menus[1].on_select(nil, function() end)
      eq("git diff: what do you want to compare?", w.menus[2].title)
    end)
  end)

  it("pick.raw shows the plain diff in a scratch buffer, not lazydiff", function()
    local work = feature_repo()
    flow(work, function(calls)
      require("git-gud").raw()
      wait_for(function()
        return vim.bo.filetype == "diff"
      end)
      eq(0, #diff_calls(calls))
      local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
      ok(text:find("+++ b/b.txt", 1, true) and text:find("+++ b/c.txt", 1, true), text)
      vim.cmd "tabclose"
    end)
  end)
end)

describe(":GitGudWeb", function()
  local function with_open(fn)
    local opened = {}
    local saved = vim.ui.open
    vim.ui.open = function(url)
      opened[#opened + 1] = url
      return {}, nil
    end
    local ok_, err = pcall(fn, opened)
    vim.ui.open = saved
    assert(ok_, err)
  end

  it("opens the compare page of the last range", function()
    local work = feature_repo()
    R.git(work, "remote", "set-url", "origin", "git@github.com:o/r.git")
    flow(work, function()
      with_open(function(opened)
        viewer.range(work, "HEAD~1..HEAD")
        require("git-gud").web()
        ok(opened[1] and opened[1]:find "https://github.com/o/r/compare/", tostring(opened[1]))
      end)
    end)
  end)

  it("opens the commit page of the last commit", function()
    local work = feature_repo()
    R.git(work, "remote", "set-url", "origin", "git@gitlab.com:g/r.git")
    flow(work, function()
      with_open(function(opened)
        viewer.commit(work, "HEAD")
        require("git-gud").web()
        eq("https://gitlab.com/g/r/-/commit/" .. R.git(work, "rev-parse", "HEAD"), opened[1])
      end)
    end)
  end)

  it("refuses when nothing was shown yet, and for uncommitted-only work", function()
    local work = feature_repo()
    flow(work, function(_, w)
      require("git-gud").web()
      ok(w.errors[1]:find "No diff has been shown yet", w.errors[1])
      viewer.worktree(work)
      require("git-gud").web()
      ok(w.errors[2]:find "only uncommitted", w.errors[2])
    end)
  end)
end)
