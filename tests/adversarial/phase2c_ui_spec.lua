-- Phase 2c screens through the fake host: the same callbacks the real tabs and
-- lists fire, so a key, a menu entry and the palette are one path. Covers the
-- Patch menu and its pickers, bisect, worktrees, submodules, custom commands,
-- the log filter, and rule 07 drift on every spec the new screens produce.
local repo = require "gitrepo"
local S = require "repostate"
local D = require "homedriver"
local H = require "git-gud.git.home"
local P = require "git-gud.git.patch"
local git, write = repo.git, repo.write
local state = S.state

vim.env.GIT_CONFIG_COUNT = "1"
vim.env.GIT_CONFIG_KEY_0 = "protocol.file.allow"
vim.env.GIT_CONFIG_VALUE_0 = "always"

local function grow(d, group, name)
  for _, r in ipairs(H.read(d).rows[group]) do
    if r.data.name == name or r.label:sub(-#name) == name then
      return r.data
    end
  end
  error("no " .. group .. " row: " .. name)
end

local function history(d)
  return vim.split(git(d, "log", "--format=%s"), "\n", { plain = true })
end

local function fixture()
  local d = repo.init(tmpdir())
  repo.commit(d, "b.txt", "l1\nl2\nl3\nl4\nl5\nl6\nl7\nl8\nl9\nl10\nl11\nl12\n", "c2")
  write(d .. "/a.txt", "one\ntwo\n")
  write(d .. "/b.txt", "l1\nL2\nl3\nl4\nl5\nl6\nl7\nl8\nl9\nl10\nl11\nL12\n")
  git(d, "add", "-A")
  git(d, "commit", "-q", "-m", "c3")
  write(d .. "/c.txt", "see\n")
  git(d, "add", "-A")
  git(d, "commit", "-q", "-m", "c4")
  return d
end

local function settle(rec, pred)
  vim.wait(500, pred or function()
    return #rec.notices > 0 or rec.dialog ~= nil or rec.input ~= nil or rec.form ~= nil
  end)
end

local function pick(rec, id)
  for _, r in ipairs(rec.list.sections[1].rows) do
    if r.id == id then
      local on_select, on_close = rec.list.on_select, rec.list.on_close
      on_select(r, { handle = { close = function() end } })
      on_close()
      return true
    end
  end
  return false
end

local function tick(rec, ms)
  vim.wait(ms or 150)
  return rec
end

local TOKENS = { danger = true, warn = true, ok = true, info = true }
local function rule07(spec, where)
  local seen = {}
  for _, k in ipairs(spec.keys or {}) do
    ok(
      type(k.desc) == "string" and k.desc ~= "" and not k.desc:find("<", 1, true),
      where .. ": legend text of " .. k.key
    )
    ok(not seen[k.key], where .. ": " .. k.key .. " bound twice")
    seen[k.key] = true
    ok(
      not vim.tbl_contains({ "j", "k", "h", "l", "g", "G", "/", "n", "N", "q", "J", "K", "z" }, k.key),
      where .. ": " .. k.key .. " is navigation"
    )
  end
  for _, s in ipairs(spec.sections or {}) do
    for _, r in ipairs(s.rows or {}) do
      ok(r.hl == nil or TOKENS[r.hl], where .. ": hl token " .. tostring(r.hl))
      ok(type(r.id) == "string" and r.id ~= "", where .. ": row id")
    end
  end
  ok(type(spec.title) == "string" and spec.title ~= "", where .. ": title")
end

describe("phase 2c: commit files and the patch builder", function()
  it("F opens the files, ␣ picks a file, the menu reflects it, rule 07 holds", function()
    local d = fixture()
    D.with_driver(d, function(rec)
      rec.key("log", "commit_files", grow(d, "commits", "c3"))
      ok(rec.list, "files list opened")
      rule07(rec.list, "files")
      eq(
        { "a.txt", "b.txt" },
        vim.tbl_map(function(r)
          return r.data.path
        end, rec.list.sections[1].rows)
      )
      local row = rec.list.sections[1].rows[1]
      rec.list.on_action("toggle", { row = row, handle = rec.handle })
      eq("all", P.file_state(d, grow(d, "commits", "c3").oid, "a.txt"))
      ok(rec.patch.title:find("1 file", 1, true), rec.patch.title)
      eq(true, rec.patch.sections.files.rows[1].marked)
      -- the preview shows the file's diff
      local shown
      rec.list.preview.on_preview(row, function(p)
        shown = p
      end)
      ok(shown and shown.diff:find("+two", 1, true))
      rec.list.on_action("all", { handle = rec.handle })
      eq(2, P.summary(d).files)
    end)
  end)

  it("⏎ opens the picker for a file; ␣ picks a line, a picks a hunk, context is refused", function()
    local d = fixture()
    local c3 = grow(d, "commits", "c3")
    D.with_driver(d, function(rec)
      rec.key("log", "commit_files", c3)
      local files = rec.list
      files.on_select(files.sections[1].rows[2], { handle = rec.handle })
      local builder = rec.list
      ok(builder ~= files and builder.sections[1].id == "h1")
      rule07(builder, "builder")
      local rows = builder.sections[1].rows
      eq("-l2", rows[2].label)
      builder.on_action("line", { row = rows[1], handle = rec.handle })
      ok(#rec.toasts > 0 and rec.toasts[#rec.toasts]:find("Only added or removed", 1, true), "context line refused")
      eq(nil, P.get(d))
      builder.on_action("line", { row = rows[2], handle = rec.handle })
      eq(1, P.summary(d).lines)
      builder.on_action("hunk", { row = rows[2], handle = rec.handle })
      eq(2, P.summary(d).lines)
      builder.on_action("hunk", { row = rows[2], handle = rec.handle })
      eq(nil, P.get(d))
      builder.on_action("file", { row = rows[2], handle = rec.handle })
      eq(4, P.summary(d).lines)
      local with_h1
      for _, patch in ipairs(rec.patches) do
        with_h1 = patch.sections and patch.sections.h1 and patch or with_h1
      end
      eq(true, with_h1.sections.h1.rows[2].marked)
    end)
  end)

  it("the Patch menu with nothing picked explains how to start", function()
    local d = fixture()
    D.with_driver(d, function(rec)
      rec.key("log", "patch_menu")
      settle(rec)
      ok(rec.notices[1] and rec.notices[1].msg:find("No patch yet", 1, true))
    end)
  end)

  it("remove from commit asks first (danger, No default); No changes nothing, Yes rewrites", function()
    local d = fixture()
    local c3 = grow(d, "commits", "c3")
    P.toggle_lines(d, c3.oid, "b.txt", { { 1, 2 }, { 1, 3 } })
    D.with_driver(d, function(rec)
      rec.key("log", "patch_menu")
      rule07(rec.list, "patch menu")
      for _, r in ipairs(rec.list.sections[1].rows) do
        if r.id == "remove" or r.id == "index" or r.id == "new" or r.id == "before" or r.id == "existing" then
          eq("danger", r.hl, r.id)
        end
      end
      local before = state(d)
      ok(pick(rec, "remove"))
      settle(rec, function()
        return rec.dialog ~= nil
      end)
      ok(rec.dialog and rec.dialog.danger)
      eq(
        "n",
        vim.tbl_filter(function(c)
          return c.default
        end, rec.dialog.choices)[1].key
      )
      rec.dialog.on_choice "n"
      eq(before, state(d))
      ok(P.get(d), "the patch survives a No")
      rec.dialog.on_choice "y"
      eq("l2", vim.fn.readfile(d .. "/b.txt")[2])
      eq({ "c4", "c3", "c2", "first" }, history(d))
      eq(nil, P.get(d))
    end)
  end)

  it("a patch changed after the confirm is refused with a notice, nothing moves", function()
    local d = fixture()
    local c3 = grow(d, "commits", "c3")
    P.toggle_file(d, c3.oid, "a.txt")
    D.with_driver(d, function(rec)
      rec.key("log", "patch_menu")
      ok(pick(rec, "remove"))
      settle(rec, function()
        return rec.dialog ~= nil
      end)
      P.toggle_file(d, c3.oid, "b.txt")
      local before = state(d)
      rec.dialog.on_choice "y"
      vim.wait(500, function()
        return #rec.notices > 0
      end)
      eq(before, state(d))
      ok(rec.notices[#rec.notices].msg:find("changed after you confirmed", 1, true), vim.inspect(rec.notices))
    end)
  end)

  it("move into a new commit asks for a message, then confirms", function()
    local d = fixture()
    local c3 = grow(d, "commits", "c3")
    P.toggle_file(d, c3.oid, "a.txt")
    D.with_driver(d, function(rec)
      rec.key("log", "patch_menu")
      ok(pick(rec, "new"))
      settle(rec, function()
        return rec.input ~= nil
      end)
      ok(rec.input, "message prompt")
      rec.input.on_submit "split a"
      ok(rec.dialog and rec.dialog.danger)
      rec.dialog.on_choice "y"
      eq({ "c4", "split a", "c3", "c2", "first" }, history(d))
    end)
  end)

  it("move to an existing commit lists only the patch commit's older ancestors", function()
    local d = fixture()
    local c4 = grow(d, "commits", "c4")
    P.toggle_file(d, c4.oid, "c.txt")
    D.with_driver(d, function(rec)
      rec.key("log", "patch_menu")
      ok(pick(rec, "existing"))
      settle(rec, function()
        return rec.list and rec.list.title:find("Move the patch into", 1, true)
      end)
      local labels = vim.tbl_map(function(r)
        return r.label
      end, rec.list.sections[1].rows)
      eq(3, #labels, vim.inspect(labels))
      ok(not vim.tbl_contains(labels, "c4"))
    end)
  end)

  it("copy puts the patch on the clipboard and reset clears it", function()
    local d = fixture()
    local c4 = grow(d, "commits", "c4")
    P.toggle_file(d, c4.oid, "c.txt")
    D.with_driver(d, function(rec)
      rec.key("log", "patch_menu")
      ok(pick(rec, "copy"))
      tick(rec)
      ok(vim.fn.getreg('"'):find("+see", 1, true))
      rec.key("log", "patch_menu")
      ok(pick(rec, "reset"))
      tick(rec)
      eq(nil, P.get(d))
    end)
  end)

  it("checkout of one file from the files list asks, then replaces the working copy", function()
    local d = fixture()
    local c3 = grow(d, "commits", "c3")
    write(d .. "/a.txt", "mine\n")
    D.with_driver(d, function(rec)
      rec.key("log", "commit_files", c3)
      local row = rec.list.sections[1].rows[1]
      local list = rec.list
      list.on_action("checkout", { row = row, handle = rec.handle })
      ok(rec.dialog and rec.dialog.danger)
      eq("mine", vim.fn.readfile(d .. "/a.txt")[1])
      rec.dialog.on_choice "n"
      eq("mine", vim.fn.readfile(d .. "/a.txt")[1])
      list.on_action("checkout", { row = row, handle = rec.handle })
      rec.dialog.on_choice "y"
      eq("one", vim.fn.readfile(d .. "/a.txt")[1])
    end)
  end)

  it("removing one file's changes from a commit goes through the same confirm", function()
    local d = fixture()
    local c4 = grow(d, "commits", "c4")
    D.with_driver(d, function(rec)
      rec.key("log", "commit_files", c4)
      local list = rec.list
      list.on_action("discard", { row = list.sections[1].rows[1], handle = rec.handle })
      ok(rec.dialog and rec.dialog.danger)
      eq({ "c4", "c3", "c2", "first" }, history(d))
      rec.dialog.on_choice "y"
      eq(nil, vim.uv.fs_stat(d .. "/c.txt"))
      eq(nil, P.get(d))
      eq(false, rec.handles[list]:is_open(), "the files window named the old hash: it is closed")
    end)
  end)
end)

describe("phase 2c: bisect from Home", function()
  local function bugged()
    local d = repo.init(tmpdir())
    for i = 2, 6 do
      repo.commit(d, "f.txt", (i >= 4 and "bug\n" or "ok\n") .. i .. "\n", "c" .. i)
    end
    return d
  end

  it("starts with a mark, shows marks, and reset confirms before it moves", function()
    local d = bugged()
    D.with_driver(d, function(rec)
      rec.key("log", "bisect", grow(d, "commits", "c6"))
      rule07(rec.list, "bisect menu")
      eq(
        { "begin_bad", "begin_good" },
        vim.tbl_map(function(r)
          return r.id
        end, rec.list.sections[1].rows)
      )
      ok(pick(rec, "begin_bad"))
      tick(rec)
      ok(require("git-gud.git.bisect").state(d))
      rec.key("log", "bisect", grow(d, "commits", "first"))
      eq(
        { "bad", "good", "skip", "reset" },
        vim.tbl_map(function(r)
          return r.id
        end, rec.list.sections[1].rows)
      )
      ok(pick(rec, "good"))
      tick(rec)
      local s = require("git-gud.git.bisect").state(d)
      eq(1, #s.good)
      rec.key("log", "bisect", grow(d, "commits", "c6"))
      ok(pick(rec, "reset"))
      settle(rec, function()
        return rec.dialog ~= nil
      end)
      ok(rec.dialog and rec.dialog.danger)
      rec.dialog.on_choice "n"
      ok(require("git-gud.git.bisect").state(d), "No keeps the bisect")
      rec.dialog.on_choice "y"
      eq(nil, require("git-gud.git.bisect").state(d))
      eq("main", git(d, "branch", "--show-current"))
    end)
  end)

  it("a refused start (dirty tree) leaves no bisect behind and says why", function()
    local d = bugged()
    write(d .. "/f.txt", "dirty\n")
    D.with_driver(d, function(rec)
      local before = state(d)
      rec.key("log", "bisect", grow(d, "commits", "c6"))
      ok(pick(rec, "begin_bad"))
      settle(rec)
      eq(nil, require("git-gud.git.bisect").state(d))
      eq(before, state(d))
      ok(rec.notices[1] and rec.notices[1].msg:find("local changes", 1, true))
    end)
  end)
end)

local function with_siblings()
  local root = tmpdir()
  local d = root .. "/main"
  repo.init(d)
  repo.commit(d, "b.txt", "b\n", "second")
  return root, d
end

describe("phase 2c: worktrees from Home", function()
  it("w on a branch asks for a folder and a branch, then adds it", function()
    local root, d = with_siblings()
    D.with_driver(d, function(rec)
      rec.key("branches", "worktree_new", grow(d, "local_refs", "main"))
      ok(rec.form, "form")
      eq(
        { "path", "branch" },
        vim.tbl_map(function(f)
          return f.id
        end, rec.form.fields)
      )
      ok(
        rec.form.fields[1].value:find("main-main", 1, true) or rec.form.fields[1].value:find("../main-", 1, true),
        rec.form.fields[1].value
      )
      rec.form.on_submit { path = "../wt-new", branch = "wt-branch" }
      ok(vim.uv.fs_stat(root .. "/wt-new/a.txt"))
      eq(2, #H.read(d).rows.worktrees)
    end)
  end)

  it("a bad path or a taken branch name is a notice, not a half-made worktree", function()
    local root, d = with_siblings()
    D.with_driver(d, function(rec)
      rec.key("log", "worktree_new", grow(d, "commits", "second"))
      local before = state(d)
      rec.form.on_submit { path = "../wt-x", branch = "main" }
      vim.wait(500, function()
        return #rec.notices > 0
      end)
      ok(rec.notices[1].msg:find("already exists", 1, true), rec.notices[1].msg)
      eq(before, state(d))
      eq(nil, vim.uv.fs_stat(root .. "/wt-x"))
    end)
  end)

  it("remove asks first, refuses a dirty worktree with git's reason, and removes a clean one", function()
    local root, d = with_siblings()
    require("git-gud.git.worktree").add(d, { path = "../wt-r", branch = "r", base = git(d, "rev-parse", "HEAD") })
    local wt = grow(d, "worktrees", root .. "/wt-r")
    D.with_driver(d, function(rec)
      write(root .. "/wt-r/new.txt", "x\n")
      rec.key("repo", "worktree_remove", wt)
      ok(rec.dialog and rec.dialog.danger)
      rec.dialog.on_choice "n"
      ok(vim.uv.fs_stat(root .. "/wt-r"))
      rec.dialog.on_choice "y"
      vim.wait(500, function()
        return #rec.notices > 0
      end)
      ok(rec.notices[1].level == nil or rec.notices[1].o.level == "error")
      ok(vim.uv.fs_stat(root .. "/wt-r/new.txt"), "still there")
      vim.fn.delete(root .. "/wt-r/new.txt")
      rec.key("repo", "worktree_remove", wt)
      rec.dialog.on_choice "y"
      eq(nil, vim.uv.fs_stat(root .. "/wt-r"))
    end)
  end)

  it("switch confirms the directory change, then reopens Home there", function()
    local root, d = with_siblings()
    require("git-gud.git.worktree").add(d, { path = "../wt-s", branch = "s", base = git(d, "rev-parse", "HEAD") })
    local wt = grow(d, "worktrees", root .. "/wt-s")
    local old = vim.fn.getcwd()
    D.with_driver(d, function(rec)
      rec.key("repo", "worktree_switch", wt)
      ok(rec.dialog and rec.dialog.danger)
      eq(
        "n",
        vim.tbl_filter(function(c)
          return c.default
        end, rec.dialog.choices)[1].key
      )
      rec.dialog.on_choice "n"
      eq(vim.uv.fs_realpath(d), vim.uv.fs_realpath(vim.fn.getcwd()))
      rec.dialog.on_choice "y"
      vim.wait(500, function()
        return vim.uv.fs_realpath(vim.fn.getcwd()) == vim.uv.fs_realpath(root .. "/wt-s")
      end)
      eq(vim.uv.fs_realpath(root .. "/wt-s"), vim.uv.fs_realpath(vim.fn.getcwd()))
    end)
    vim.cmd.cd(old)
  end)

  it("⏎ on a worktree row is the group's own default and asks first; on a remote it still lists branches", function()
    local _, d = with_siblings()
    git(d, "remote", "add", "origin", d)
    git(d, "fetch", "-q", "origin")
    D.with_driver(d, function(rec)
      local row = rec.tab("repo").sections[2].rows[1]
      eq("worktrees", row.data.group)
      rec.tab("repo").on_select(row, { row = row, handle = rec.handle })
      ok(rec.dialog and rec.dialog.danger, "switch asks before the directory changes")
      rec.dialog = nil
      local remote = rec.tab("repo").sections[1].rows[1]
      rec.tab("repo").on_select(remote, { row = remote, handle = rec.handle })
      settle(rec, function()
        return rec.list ~= nil
      end)
      ok(rec.list and rec.list.title:find("Branches of origin", 1, true), "remote branches")
    end)
  end)
end)

describe("phase 2c: submodules from Home", function()
  local function super()
    local root = tmpdir()
    repo.init(root .. "/src")
    local d = root .. "/super"
    repo.init(d)
    git(d, "submodule", "add", "-q", root .. "/src", "libs/sub")
    git(d, "commit", "-qm", "add sub")
    return root, d
  end

  it("lists the submodule, u updates a fresh clone, enter and back-space move between repos", function()
    local root, d = super()
    git(root, "clone", "-q", d, root .. "/clone")
    local c = root .. "/clone"
    D.with_driver(c, function(rec)
      local row = rec.tab("repo").sections[3].rows[1]
      eq("submodules", row.data.group)
      ok(row.hint:find("uninitialized", 1, true), row.hint)
      rec.key("repo", "submodule_enter", row.data)
      settle(rec)
      ok(rec.notices[1].msg:find("not initialized", 1, true))
      rec.key("repo", "submodule_update", row.data)
      eq("ok", require("git-gud.git.submodule").list(c)[1].state)
      -- enter reopens Home inside the submodule; the parent is remembered
      rec.key("repo", "submodule_enter", row.data)
      vim.wait(500, function()
        return rec.tabs and rec.tabs.id and rec.tabs.id:find("libs/sub", 1, true) ~= nil
      end)
      ok(rec.tabs.id:find("libs/sub", 1, true), rec.tabs.id)
    end)
  end)

  it("new, url, bulk and remove all go through guarded actions and confirm what is destructive", function()
    local root, d = super()
    repo.init(root .. "/two")
    D.with_driver(d, function(rec)
      rec.key("repo", "submodule_new")
      eq(
        { "url", "path" },
        vim.tbl_map(function(f)
          return f.id
        end, rec.form.fields)
      )
      rec.form.on_submit { url = root .. "/two", path = "libs/two" }
      eq(2, #require("git-gud.git.submodule").list(d))
      local row = grow(d, "submodules", "libs/two")
      rec.key("repo", "submodule_url", row)
      rec.input.on_submit(root .. "/src")
      eq(root .. "/src", git(d, "config", "-f", ".gitmodules", "submodule.libs/two.url"))
      rec.key("repo", "submodule_bulk")
      ok(pick(rec, "deinit"))
      settle(rec, function()
        return rec.dialog ~= nil
      end)
      ok(rec.dialog and rec.dialog.danger)
      rec.dialog.on_choice "n"
      eq("ok", require("git-gud.git.submodule").list(d)[1].state)
      -- freshly added and still staged: git refuses to remove it without force, and so do we
      rec.key("repo", "submodule_remove", row)
      rec.dialog.on_choice "y"
      vim.wait(500, function()
        return #rec.notices > 0
      end)
      ok(rec.notices[#rec.notices].msg:find("staged in the index", 1, true), vim.inspect(rec.notices))
      eq(2, #require("git-gud.git.submodule").list(d))
      git(d, "commit", "-qm", "two")
      rec.key("repo", "submodule_remove", row)
      ok(rec.dialog and rec.dialog.danger)
      rec.dialog.on_choice "y"
      eq(1, #require("git-gud.git.submodule").list(d))
    end)
  end)

  it("back-space outside a submodule says so and does nothing else", function()
    local _, d = super()
    D.with_driver(d, function(rec)
      local before = state(d)
      rec.key("repo", "submodule_parent")
      ok(rec.toasts[#rec.toasts]:find("Not inside a submodule", 1, true))
      eq(before, state(d))
    end)
  end)
end)

describe("phase 2c: log filter", function()
  local function authors()
    local d = repo.init(tmpdir())
    repo.commit(d, "x.txt", "1\n", "by test")
    write(d .. "/y.txt", "2\n")
    git(d, "add", "y.txt")
    vim
      .system({ "git", "commit", "-q", "-m", "by alice" }, {
        cwd = d,
        env = { GIT_AUTHOR_NAME = "Alice", GIT_AUTHOR_EMAIL = "alice@example.com" },
      })
      :wait()
    return d
  end

  it("filters by author and by path, shows it in the header, and clears", function()
    local d = authors()
    D.with_driver(d, function(rec)
      rec.key("log", "filter_log")
      eq(
        { "author", "path" },
        vim.tbl_map(function(f)
          return f.id
        end, rec.form.fields)
      )
      rec.form.on_submit { author = "alice", path = "" }
      eq(1, #H.read(d).rows.commits)
      ok(rec.patch.title:find("log filtered by author", 1, true), rec.patch.title)
      eq(1, #rec.patch.tabs.log.sections.commits.rows)
      rec.key("log", "filter_log")
      eq("alice", rec.form.fields[1].value)
      rec.form.on_submit { author = "", path = "x.txt" }
      eq("by test", H.read(d).rows.commits[1].label:match "by test")
      ok(H.read(d).header:find("path", 1, true))
      rec.key("log", "filter_log")
      rec.form.on_submit { author = "  ", path = "" }
      eq(3, #H.read(d).rows.commits)
      ok(not H.read(d).header:find("filtered", 1, true))
    end)
  end)

  it("author text is literal and a hostile path is refused without breaking Home", function()
    local d = authors()
    D.with_driver(d, function(rec)
      rec.key("log", "filter_log")
      rec.form.on_submit { author = ".*", path = "" }
      eq(0, #H.read(d).rows.commits, "regex characters are not special")
      rec.key("log", "filter_log")
      rec.form.on_submit { author = "", path = "../../etc/passwd" }
      vim.wait(500, function()
        return #rec.notices > 0
      end)
      ok(#rec.notices > 0, "refused with a notice")
      rec.key("log", "filter_log")
      rec.form.on_submit { author = "--all", path = "--output=/tmp/pwn" }
      eq(nil, vim.uv.fs_stat "/tmp/pwn")
      ok(pcall(H.read, d), "read still works")
    end)
  end)
end)

describe("phase 2c: status filter and open", function()
  it("shows only the chosen file groups and leaves the actions' own reads alone", function()
    local d = fixture()
    write(d .. "/a.txt", "changed\n")
    write(d .. "/n.txt", "new\n")
    git(d, "add", "c.txt")
    write(d .. "/c.txt", "staged edit\n")
    git(d, "add", "c.txt")
    D.with_driver(d, function(rec)
      rec.key("status", "filter_status")
      eq(
        "all",
        vim.tbl_filter(function(r)
          return r.hint == "showing now"
        end, rec.list.sections[1].rows)[1].id
      )
      ok(pick(rec, "untracked"))
      tick(rec)
      local snap = H.read(d)
      eq(0, #snap.rows.staged + #snap.rows.unstaged)
      eq(1, #snap.rows.untracked)
      ok(snap.header:find("untracked files", 1, true), snap.header)
      -- staging is not limited by the view
      H.apply(d, "stage", grow(d, "untracked", "n.txt"))
      ok(
        git(d, "diff", "--cached", "--name-only"):find("n.txt", 1, true),
        "staged even though the view hides staged files"
      )
      rec.key("status", "filter_status")
      ok(pick(rec, "all"))
      tick(rec)
      ok(#H.read(d).rows.unstaged >= 1)
      ok(not H.read(d).header:find("showing", 1, true))
    end)
  end)

  it("o opens the working copy through vim.ui.open, and refuses a file that is not there", function()
    local d = fixture()
    local c4 = grow(d, "commits", "c4")
    local opened
    local real = vim.ui.open
    vim.ui.open = function(path)
      opened = path
      return {}, nil
    end
    local success, err = pcall(function()
      D.with_driver(d, function(rec)
        rec.key("log", "commit_files", c4)
        local row = rec.list.sections[1].rows[1]
        rec.list.on_action("open", { row = row, handle = rec.handle })
        eq(d .. "/c.txt", opened)
        vim.fn.delete(d .. "/c.txt")
        opened = nil
        rec.list.on_action("open", { row = row, handle = rec.handle })
        vim.wait(300, function()
          return #rec.notices > 0
        end)
        eq(nil, opened)
        ok(rec.notices[1].msg:find("not in the working tree", 1, true))
      end)
    end)
    vim.ui.open = real
    assert(success, err)
  end)
end)

describe("phase 2c: closing a child window returns the keyboard to its parent", function()
  local function quit(rec, spec)
    rec.handles[spec]:close()
    if spec.on_close then
      spec.on_close "quit"
    end
    vim.wait(400, function()
      return false
    end)
  end

  it("menu -> builder -> files -> Home, one level per close", function()
    local d = fixture()
    D.with_driver(d, function(rec)
      rec.key("log", "commit_files", grow(d, "commits", "c3"))
      local files = rec.list
      files.on_select(files.sections[1].rows[2], { handle = rec.handle })
      local builder = rec.list
      ok(builder ~= files)
      builder.on_action("line", { row = builder.sections[1].rows[2], handle = rec.handle })
      builder.on_action("menu", { handle = rec.handle })
      local menu = rec.list
      ok(menu ~= builder and menu.title:find("Patch", 1, true))
      rec.focus_log = {}
      quit(rec, menu)
      eq(rec.handles[builder], rec.focus_log[#rec.focus_log], "the menu hands the keyboard to the builder")
      quit(rec, builder)
      eq(rec.handles[files], rec.focus_log[#rec.focus_log], "the builder hands it to the files list")
      quit(rec, files)
      eq(rec.handle, rec.focus_log[#rec.focus_log], "the files list hands it back to Home")
    end)
  end)

  it("a window that is already gone is never refocused", function()
    local d = fixture()
    D.with_driver(d, function(rec)
      rec.key("log", "commit_files", grow(d, "commits", "c3"))
      local files = rec.list
      files.on_select(files.sections[1].rows[2], { handle = rec.handle })
      local builder = rec.list
      -- the files list closes first (for example edit): the builder's close must not revive it
      rec.handles[files]:close()
      rec.focus_log = {}
      quit(rec, builder)
      for _, h in ipairs(rec.focus_log) do
        ok(h ~= rec.handles[files], "a closed list was focused")
      end
    end)
  end)
end)
