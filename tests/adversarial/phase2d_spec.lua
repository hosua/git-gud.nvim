-- Phase 2d: commits of a ref (sub-commits), the commit-files tree and git difftool,
-- through the fake host, in disposable repos.
local repo = require "gitrepo"
local D = require "homedriver"
local H = require "git-gud.git.home"
local DT = require "git-gud.git.difftool"
local P = require "git-gud.git.patch"
local T = require "git-gud.tree"
local git, write = repo.git, repo.write

local function grow(d, group, name)
  for _, r in ipairs(H.read(d).rows[group]) do
    if r.data.name == name or r.label:sub(-#name) == name then
      return r.data
    end
  end
  error("no " .. group .. " row: " .. name)
end

local function fixture()
  local d = repo.init(tmpdir())
  git(d, "branch", "-M", "main")
  git(d, "switch", "-q", "-c", "topic")
  repo.commit(d, "t1.txt", "1\n", "topic one")
  repo.commit(d, "src/a/x.txt", "x\n", "topic two")
  repo.commit(d, "src/b/y.txt", "y\n", "topic three")
  git(d, "switch", "-q", "main")
  repo.commit(d, "m.txt", "m\n", "main only")
  return d
end

local function subjects(rows)
  return vim.tbl_map(function(r)
    return r.label
  end, rows)
end

describe("phase 2d: sub-commits", function()
  it("lists the commits of the selected ref, not of HEAD", function()
    local d = fixture()
    local rows = H.commits_of(d, "refs/heads/topic").rows
    eq(git(d, "rev-list", "--count", "topic"), tostring(#rows))
    ok(subjects(rows)[1]:find("topic three", 1, true))
    for _, label in ipairs(subjects(rows)) do
      ok(not label:find("main only", 1, true))
    end
    eq("commits", rows[1].data.group)
  end)

  it("refuses a ref that is gone or is not a ref", function()
    local d = fixture()
    ok(not pcall(H.commits_of, d, "refs/heads/nope"))
    ok(not pcall(H.commits_of, d, "--output=/tmp/x"))
    ok(not pcall(H.commits_of, d, ""))
  end)

  it("opens from Branches, offers the history keys and passes rule 07", function()
    local d = fixture()
    D.with_driver(d, function(rec)
      rec.key("branches", "sub_commits", grow(d, "local_refs", "topic"))
      ok(rec.list, "list opened")
      ok(rec.list.title:find("topic", 1, true))
      eq(4, #rec.list.sections[1].rows)
      local seen = {}
      for _, k in ipairs(rec.list.keys) do
        ok(not seen[k.key], k.key .. " bound twice")
        seen[k.key] = true
        ok(not k.desc:find("<", 1, true))
      end
      ok(seen["y"] and seen["c"] and seen["C"] and seen["<C-t>"])
    end)
  end)

  it("checkout from it asks first, defaults to No, and moves HEAD only on y", function()
    local d = fixture()
    D.with_driver(d, function(rec)
      rec.key("branches", "sub_commits", grow(d, "local_refs", "topic"))
      local list = rec.list
      local row = list.sections[1].rows[2]
      rec.dialog = nil
      list.on_action("checkout", { row = row, handle = rec.handle })
      vim.wait(300, function()
        return rec.dialog ~= nil
      end)
      ok(rec.dialog and rec.dialog.danger)
      local default
      for _, c in ipairs(rec.dialog.choices) do
        if c.default then
          default = c.key
        end
      end
      eq("n", default)
      local head = git(d, "rev-parse", "HEAD")
      rec.dialog.on_choice "n"
      eq(head, git(d, "rev-parse", "HEAD"))
      rec.dialog.on_choice "y"
      eq(row.data.oid, git(d, "rev-parse", "HEAD"))
    end)
  end)

  it("a ref that moved after the list opened is refused, not followed", function()
    local d = fixture()
    D.with_driver(d, function(rec)
      rec.key("branches", "sub_commits", grow(d, "local_refs", "topic"))
      local list = rec.list
      local row = list.sections[1].rows[2]
      -- the commit disappears from under the list
      git(d, "branch", "-f", "other", "main")
      git(d, "update-ref", "-d", "refs/heads/topic")
      git(d, "reflog", "expire", "--expire=now", "--all")
      git(d, "gc", "-q", "--prune=now")
      local head = git(d, "rev-parse", "HEAD")
      rec.notices = {}
      list.on_action("copy_menu", { row = row, handle = rec.handle })
      pcall(function()
        rec.list.on_select(rec.list.sections[1].rows[1], { handle = { close = function() end } })
        rec.list.on_close()
      end)
      vim.wait(300, function()
        return #rec.notices > 0
      end)
      eq(head, git(d, "rev-parse", "HEAD"))
    end)
  end)

  it("copy… puts the author, message or hash on the register", function()
    local d = fixture()
    D.with_driver(d, function(rec)
      rec.key("branches", "sub_commits", grow(d, "local_refs", "topic"))
      local list = rec.list
      local row = list.sections[1].rows[1]
      for choice, want in pairs { hash = row.data.oid, message = "topic three", author = "Test <test@example.com>" } do
        list.on_action("copy_menu", { row = row, handle = rec.handle })
        local picker = rec.list
        for _, r in ipairs(picker.sections[1].rows) do
          if r.id == choice then
            picker.on_select(r, { handle = { close = function() end } })
            picker.on_close()
          end
        end
        vim.wait(300, function()
          return vim.fn.getreg '"' == want
        end)
        eq(want, vim.fn.getreg '"')
        rec.list = list
      end
    end)
  end)
end)

describe("phase 2d: file tree", function()
  it("builds directories, folds them and hides what is under a folded one", function()
    local files = {
      { path = "b.txt", status = "M" },
      { path = "src/a/x.txt", status = "A" },
      { path = "src/b/y.txt", status = "A" },
    }
    local flat = T.build(files, {})
    eq(
      { "file", "dir", "dir", "file", "dir", "file" },
      vim.tbl_map(function(e)
        return e.kind
      end, flat)
    )
    local folded = T.build(files, { src = true })
    eq(
      { "file", "dir" },
      vim.tbl_map(function(e)
        return e.kind
      end, folded)
    )
    eq({ "src", "src/a", "src/b" }, T.dirs(files))
    eq(1, #T.under(files, "src/a"))
    eq(0, #T.under({ { path = "src2/x" } }, "src"))
  end)

  it("t shows the tree, ⏎ folds a directory, - and = fold all, ␣ on a directory picks its files", function()
    local d = fixture()
    git(d, "switch", "-q", "topic")
    D.with_driver(d, function(rec)
      local c = grow(d, "commits", "topic three")
      -- a commit with two files in two directories
      write(d .. "/src/a/z.txt", "z\n")
      write(d .. "/src/b/w.txt", "w\n")
      git(d, "add", "-A")
      git(d, "commit", "-q", "-m", "wide")
      c = grow(d, "commits", "wide")
      rec.key("log", "commit_files", c)
      local files = rec.list
      eq(2, #files.sections[1].rows)
      files.on_action("tree", { handle = rec.handle })
      local rows = rec.patch.sections.files.rows
      eq(5, #rows)
      ok(rows[1].data.dir == "src")
      -- ␣ on the directory picks every file below it
      files.on_action("toggle", { row = rows[1], handle = rec.handle })
      eq(2, P.summary(d).files)
      files.on_action("toggle", { row = rows[1], handle = rec.handle })
      eq(nil, P.get(d))
      -- ⏎ folds, - folds all, = expands all
      files.on_select(rows[1], { handle = rec.handle })
      eq(1, #rec.patch.sections.files.rows)
      files.on_action("expand", { handle = rec.handle })
      eq(5, #rec.patch.sections.files.rows)
      files.on_action("collapse", { handle = rec.handle })
      eq(1, #rec.patch.sections.files.rows)
      -- editing, copying or discarding a directory does nothing to the repository
      local head = git(d, "rev-parse", "HEAD")
      files.on_action("discard", { row = rec.patch.sections.files.rows[1], handle = rec.handle })
      eq(head, git(d, "rev-parse", "HEAD"))
      eq(nil, P.get(d))
    end)
  end)
end)

describe("phase 2d: git difftool", function()
  local function with_tool(d)
    git(d, "config", "diff.tool", "probe")
    git(d, "config", "difftool.probe.cmd", 'echo "$LOCAL|$REMOTE|$MERGED" >> "' .. d .. '/../probe.log"')
  end

  it("says so when no tool is configured", function()
    local d = fixture()
    local ok_plan, err = pcall(DT.plan, d, grow(d, "commits", "main only"))
    ok(not ok_plan and tostring(err):find("diff.tool", 1, true), tostring(err))
  end)

  it("plans a commit, a root commit, a ref and files, argv only", function()
    local d = fixture()
    with_tool(d)
    local c = grow(d, "commits", "main only")
    eq(
      { "git", "--literal-pathspecs", "difftool", "--no-prompt", git(d, "rev-parse", c.oid .. "^"), c.oid },
      DT.plan(d, c)
    )
    local root = grow(d, "commits", "first")
    local argv = DT.plan(d, root)
    eq(root.oid, argv[#argv])
    eq(git(d, "hash-object", "-t", "tree", "/dev/null"), argv[#argv - 1])
    local ref = grow(d, "local_refs", "topic")
    eq({ ref.oid, "HEAD" }, { unpack(DT.plan(d, ref), 5) })
    write(d .. "/--weird", "w\n")
    git(d, "add", "--", "--weird")
    local staged = grow(d, "staged", "--weird")
    eq({ "--cached", "--", "--weird" }, { unpack(DT.plan(d, staged), 5) })
    write(d .. "/new.txt", "n\n")
    ok(not pcall(DT.plan, d, grow(d, "untracked", "new.txt")), "untracked has no difftool")
    ok(not pcall(DT.plan, d, nil))
    ok(not pcall(DT.plan, d, { group = "stashes", name = "stash@{0}" }))
  end)

  it("refuses a commit row whose hash changed", function()
    local d = fixture()
    with_tool(d)
    local c = vim.deepcopy(grow(d, "commits", "main only"))
    c.oid = ("0"):rep(40)
    ok(not pcall(DT.plan, d, c))
  end)

  it("really runs the configured tool on the planned argv", function()
    local d = fixture()
    with_tool(d)
    local c = grow(d, "commits", "main only")
    local res = vim.system(DT.plan(d, c), { cwd = d, text = true, env = { GIT_TERMINAL_PROMPT = "0" } }):wait()
    eq(0, res.code, res.stderr)
    local log = io.open(d .. "/../probe.log"):read "*a"
    ok(log:find("m.txt", 1, true), log)
  end)

  it("<C-t> on a row launches through the runner after leaving Home; a missing tool only notifies", function()
    local d = fixture()
    D.with_driver(d, function(rec)
      local launched
      local old = DT.runner
      DT.runner = function(argv, dir)
        launched = { argv = argv, dir = dir }
      end
      local c = grow(d, "commits", "main only")
      rec.notices = {}
      rec.key("log", "difftool", c)
      vim.wait(300, function()
        return #rec.notices > 0
      end)
      ok(#rec.notices > 0 and not launched, "no tool: notice only")
      with_tool(d)
      rec.key("log", "difftool", c)
      vim.wait(300, function()
        return launched ~= nil
      end)
      DT.runner = old
      ok(launched and launched.argv[3] == "difftool" and launched.argv[#launched.argv] == c.oid)
      eq(vim.uv.fs_realpath(d), vim.uv.fs_realpath(launched.dir))
    end)
  end)
end)
