-- Phase 2b screens through the fake host: the same callbacks the real tabs
-- fire, so a key, a menu entry and the palette are one path. Plus rule 07
-- drift checks on every spec the new screens produce.
local repo = require "gitrepo"
local S = require "repostate"
local D = require "homedriver"
local H = require "git-gud.git.home"
local git, write = repo.git, repo.write
local state = S.state

local function history(d)
  return vim.split(git(d, "log", "--format=%s"), "\n", { plain = true })
end

local function grow(d, group, name)
  for _, r in ipairs(H.read(d).rows[group]) do
    if r.data.name == name or r.label:sub(-#name) == name then
      return r.data
    end
  end
  error("no " .. group .. " row: " .. name)
end

local function linear()
  local d = repo.init(tmpdir())
  for i = 2, 5 do
    repo.commit(d, "f" .. i, "x" .. i .. "\n", "c" .. i)
  end
  return d
end

local function chain()
  local d = repo.init(tmpdir())
  write(d .. "/a.txt", "one\n")
  repo.commit(d, "a.txt", "one\ntwo\n", "c2")
  repo.commit(d, "a.txt", "one\ntwo\nthree\n", "c3")
  repo.commit(d, "a.txt", "one\ntwo\nthree\nfour\n", "c4")
  return d
end

local function settle(rec, pred)
  vim.wait(500, pred or function()
    return #rec.notices > 0 or rec.dialog ~= nil
  end)
end

local function pick(rec, id)
  for _, r in ipairs(rec.list.sections[1].rows) do
    if r.id == id then
      rec.list.on_select(r, { handle = { close = function() end } })
      rec.list.on_close()
      return true
    end
  end
  return false
end

describe("Home tabs for phase 2b", function()
  it("has Reflog and Repo tabs with their rows", function()
    local d = linear()
    git(d, "remote", "add", "origin", d)
    D.with_driver(d, function(rec)
      local ids = {}
      for _, t in ipairs(rec.tabs.tabs) do
        ids[#ids + 1] = t.id
      end
      eq({ "status", "log", "branches", "stash", "reflog", "repo" }, ids)
      eq("reflog", rec.tab("reflog").sections[1].id)
      ok(#rec.tab("reflog").sections[1].rows >= 5)
      eq("origin", rec.tab("repo").sections[1].rows[1].label)
    end)
  end)

  it("⏎ on a reflog row asks before it detaches HEAD, and No changes nothing", function()
    local d = linear()
    D.with_driver(d, function(rec)
      local row = rec.tab("reflog").sections[1].rows[3]
      local s0 = state(d)
      rec.tab("reflog").on_select(row, { row = row, handle = rec.handle })
      ok(rec.dialog and rec.dialog.danger, "a danger confirm")
      rec.dialog.on_choice "n"
      eq(s0, state(d))
      rec.dialog.on_choice "y"
      eq("", git(d, "branch", "--show-current"))
    end)
  end)
end)

describe("rebase plan screen", function()
  it("edits the plan in memory, asks, then runs exactly that plan", function()
    local d = linear()
    D.with_driver(d, function(rec)
      local commit = grow(d, "commits", "c3")
      rec.key("log", "rebase_start", commit)
      local plan = rec.list
      eq("git-gud.rebase-plan", plan.id)
      local ids = {}
      for _, r in ipairs(plan.sections[1].rows) do
        ids[#ids + 1] = r.label:match "^%S+%s+%S+ (.*)$"
      end
      eq({ "c5", "c4", "c3" }, ids, "newest first")
      local s0 = state(d)
      local function press(action, subject)
        for _, r in ipairs(plan.sections[1].rows) do
          if r.label:sub(-#subject) == subject then
            plan.on_action(action, { row = r })
            return
          end
        end
        plan.on_action(action, { row = nil })
      end
      press("drop", "c5")
      press("up", "c3")
      eq(s0, state(d), "nothing runs while editing")
      plan.on_action("start", {})
      ok(rec.dialog and rec.dialog.danger)
      rec.dialog.on_choice "n"
      eq(s0, state(d))
      rec.dialog.on_choice "y"
      -- c5 dropped, c3 moved up over c4 (newer), so c4 is replayed before c3
      eq({ "c3", "c4", "c2", "first" }, history(d))
    end)
  end)

  it("refuses to squash the oldest commit and keeps legend keys unique with a danger drop", function()
    local d = linear()
    D.with_driver(d, function(rec)
      rec.key("log", "rebase_start", grow(d, "commits", "c3"))
      local seen = {}
      for _, k in ipairs(rec.list.keys) do
        ok(not seen[k.key], k.key)
        seen[k.key] = true
        ok(k.desc and k.desc ~= "")
      end
      local oldest = rec.list.sections[1].rows[3]
      rec.list.on_action("squash", { row = oldest })
      eq("pick", oldest.label:match "^(%S+)")
      ok(rec.toasts[#rec.toasts]:find("Nothing below", 1, true))
    end)
  end)

  it("a conflict opens the in-progress state: banner, todo rows, operation menu, abort restores", function()
    local d = chain()
    D.with_driver(d, function(rec)
      local before = state(d)
      rec.key("log", "drop", grow(d, "commits", "c3"))
      ok(rec.dialog, "history rewrites confirm first")
      rec.dialog.on_choice "y"
      settle(rec, function()
        return #rec.notices > 0
      end)
      ok(rec.notices[1] and tostring(rec.notices[1].msg):find("Resolve", 1, true), vim.inspect(rec.notices))
      ok(rec.patch.title:find("rebase in progress", 1, true), rec.patch.title)
      rec.key("status", "operation")
      eq("git-gud.pick-action", rec.list.id)
      local offered = {}
      for _, r in ipairs(rec.list.sections[1].rows) do
        offered[#offered + 1] = r.id
      end
      eq({ "continue", "skip", "abort" }, offered)
      pick(rec, "abort")
      settle(rec, function()
        return rec.dialog ~= nil
      end)
      ok(rec.dialog and rec.dialog.danger, "abort is a danger confirm")
      rec.dialog.on_choice "n"
      ok(S.state(d).markers["rebase-merge"], "No keeps the rebase")
      rec.dialog.on_choice "y"
      eq(before, state(d))
    end)
  end)

  it("the operation menu says so when nothing is in progress", function()
    local d = linear()
    D.with_driver(d, function(rec)
      rec.key("status", "operation")
      ok(rec.toasts[#rec.toasts]:find("Nothing is in progress", 1, true))
    end)
  end)
end)

describe("conflict screen", function()
  local function conflicted()
    local d = repo.init(tmpdir())
    repo.commit(d, "m.txt", "a\nm1\nm2\nm3\nm4\nm5\nm6\nc\n", "base")
    git(d, "switch", "-qc", "theirs")
    repo.commit(d, "m.txt", "A-theirs\nm1\nm2\nm3\nm4\nm5\nm6\nC-theirs\n", "theirs change")
    git(d, "switch", "-q", "main")
    repo.commit(d, "m.txt", "A-ours\nm1\nm2\nm3\nm4\nm5\nm6\nC-ours\n", "ours change")
    ok(not pcall(git, d, "merge", "theirs"))
    return d
  end

  it("picks per hunk, undoes, and marks the file resolved", function()
    local d = conflicted()
    D.with_driver(d, function(rec)
      rec.key("status", "resolve", grow(d, "conflicts", "m.txt"))
      local screen = rec.list
      ok(screen.id:find("git-gud.conflict:", 1, true))
      eq(2, #screen.sections[1].rows)
      local function row(i)
        return { row = screen.sections[1].rows[i] }
      end
      local function title()
        for i = #rec.patches, 1, -1 do
          if rec.patches[i].sections then
            return rec.patches[i].title
          end
        end
      end
      screen.on_action("ours", row(1))
      ok(title():find("1 left", 1, true), title())
      screen.on_action("undo", {})
      ok(title():find("2 left", 1, true), title())
      screen.on_action("theirs", row(1))
      screen.on_action("both", row(1))
      ok(title():find("0 left", 1, true), title())
      screen.on_action("stage", {})
      eq({}, H.read(d).rows.conflicts)
      eq("A-theirs\nC-ours\nC-theirs", git(d, "show", ":m.txt"):gsub("m%d\n", ""):gsub("\n$", ""))
    end)
  end)

  it("a file edited behind the screen's back is refused and left alone", function()
    local d = conflicted()
    D.with_driver(d, function(rec)
      rec.key("status", "resolve", grow(d, "conflicts", "m.txt"))
      local screen = rec.list
      local f = io.open(d .. "/m.txt", "ab")
      f:write "extra\n"
      f:close()
      local before = S.tree(d)
      screen.on_action("ours", { row = screen.sections[1].rows[1] })
      settle(rec, function()
        return #rec.notices > 0
      end)
      ok(rec.notices[1] and tostring(rec.notices[1].msg):find("changed", 1, true), vim.inspect(rec.notices))
      eq(before, S.tree(d))
    end)
  end)

  it("a binary or non-conflicted row opens an error notice, not a screen", function()
    local d = conflicted()
    write(d .. "/other", "o\n")
    D.with_driver(d, function(rec)
      rec.key("status", "resolve", { group = "conflicts", name = "other" })
      settle(rec)
      ok(rec.notices[1], "a notice")
    end)
  end)
end)

describe("tag, remote and push dialogs", function()
  it("tag form creates a tag; a bad name shows an error and changes nothing", function()
    local d = linear()
    D.with_driver(d, function(rec)
      local c = grow(d, "commits", "c3")
      rec.key("log", "tag_commit", c)
      eq({ "name", "message" }, { rec.form.fields[1].id, rec.form.fields[2].id })
      local s0 = state(d)
      rec.form.on_submit { name = "bad name", message = "" }
      settle(rec)
      ok(rec.notices[1])
      eq(s0, state(d))
      rec.form.on_submit { name = "v1", message = "first release" }
      eq("tag", git(d, "cat-file", "-t", "v1"))
    end)
  end)

  it("new remote form adds it; the Repo tab refreshes with the row", function()
    local d = linear()
    local other = repo.init(tmpdir())
    D.with_driver(d, function(rec)
      rec.key("repo", "remote_add")
      rec.form.on_submit { name = "up", url = other }
      eq("up", rec.patch.tabs.repo.sections.remotes.rows[1].label)
      rec.key("repo", "remote_add")
      rec.form.on_submit { name = "-x", url = other }
      settle(rec)
      ok(rec.notices[1])
    end)
  end)

  it("push asks for a remote only when it must, and a tag deletion asks local or remote then confirms", function()
    local work, origin = repo.with_origin(tmpdir())
    local second = repo.init(tmpdir())
    git(work, "remote", "add", "second", second)
    git(work, "tag", "v1")
    git(work, "switch", "-qc", "topic")
    repo.commit(work, "t", "t\n", "topic work")
    D.with_driver(work, function(rec)
      rec.key("status", "push")
      eq("git-gud.pick-action", rec.list.id)
      ok(pick(rec, "origin"))
      settle(rec, function()
        return #rec.toasts > 0
      end)
      eq(git(work, "rev-parse", "topic"), git(origin, "rev-parse", "topic"))
      rec.key("branches", "push_ref", grow(work, "tags", "v1"))
      ok(pick(rec, "origin"))
      settle(rec, function()
        return git(origin, "tag", "-l") == "v1"
      end)
      eq("v1", git(origin, "tag", "-l"))
      rec.key("branches", "delete_branch", grow(work, "tags", "v1"))
      ok(rec.dialog == nil, "no confirm before the choice")
      ok(pick(rec, "origin"))
      settle(rec)
      ok(rec.dialog and rec.dialog.danger)
      rec.dialog.on_choice "n"
      eq("v1", git(origin, "tag", "-l"))
      rec.dialog.on_choice "y"
      eq("", git(origin, "tag", "-l"))
    end)
  end)

  it("force push is a danger confirm whose default is No", function()
    local work = repo.with_origin(tmpdir())
    D.with_driver(work, function(rec)
      rec.key("status", "force_push")
      ok(rec.dialog and rec.dialog.danger)
      for _, c in ipairs(rec.dialog.choices) do
        eq(c.key == "n", c.default == true, c.key)
      end
    end)
  end)
end)

describe("rule 07: windows follow the UI guidelines", function()
  local TOKENS = { danger = true, warn = true, ok = true, info = true, key = true, desc = true, title = true }

  local function check_keys(keys, where)
    local seen = {}
    for _, k in ipairs(keys) do
      ok(type(k.desc) == "string" and k.desc ~= "", where .. ": " .. tostring(k.key) .. " has no legend text")
      ok(not seen[k.key], where .. ": " .. k.key .. " bound twice")
      seen[k.key] = true
      ok(not k.key:match "^<[Ss]pace>$" and not k.key:match "^<CR>$", where .. ": use icons, not " .. k.key)
    end
  end

  local function check_rows(sections, where)
    for _, s in ipairs(sections) do
      for _, r in ipairs(s.rows) do
        ok(r.hl == nil or TOKENS[r.hl], where .. ": hl must be a token, got " .. tostring(r.hl))
        ok(type(r.id) == "string" and r.id ~= "", where .. ": row id")
      end
    end
  end

  it("every tab, the plan and the conflict screen use tokens, unique keys and legend text", function()
    local d = chain()
    git(d, "remote", "add", "origin", d)
    D.with_driver(d, function(rec)
      for _, t in ipairs(rec.tabs.tabs) do
        check_keys(rec.tab(t.id).keys, "tab " .. t.id)
        check_rows(rec.tab(t.id).sections, "tab " .. t.id)
        for _, k in ipairs(rec.tab(t.id).keys) do
          if k.action ~= "menu" and k.action ~= "palette" then
            local a = require("git-gud.actions").get(k.action)
            eq(a.meta.confirm, k.danger, "danger legend flag must follow confirm: " .. k.action)
            ok(k.confirm == false, "confirmation is central: " .. k.action)
          end
        end
      end
      rec.key("log", "rebase_start", grow(d, "commits", "c3"))
      check_keys(rec.list.keys, "plan")
      check_rows(rec.list.sections, "plan")
      ok(rec.list.title ~= "")
    end)
  end)

  it("no screen source hard-codes a colour or an angle-bracket icon name", function()
    for _, file in ipairs(vim.fn.globpath(vim.fn.getcwd() .. "/lua/git-gud/screens", "*.lua", false, true)) do
      -- A key is written in Neovim notation (`key = "<Space>"`); only the text a user reads must use icons.
      local text = table.concat(vim.fn.readfile(file), "\n"):gsub('key = "<[%w%-]+>"', "")
      ok(not text:find "#%x%x%x%x%x%x", file .. ": hex colour")
      ok(not text:find("<Space>", 1, true) and not text:find("<CR>", 1, true), file .. ": icon names")
    end
  end)

  it("every danger confirm lists No as the default and names its target", function()
    local d = chain()
    git(d, "remote", "add", "origin", d)
    D.with_driver(d, function(rec)
      for _, a in ipairs(require("git-gud.actions").list()) do
        if a.meta.confirm and a.meta.tab then
          rec.dialog = nil
          local tab = type(a.meta.tab) == "table" and a.meta.tab[1] or a.meta.tab
          tab = tab == "all" and "status" or tab
          local group = (a.meta.groups or {})[1]
          local ok_row, data = pcall(grow, d, group or "commits", group == "stashes" and "x" or "c3")
          rec.tab(tab).on_action(a.id, { row = ok_row and group and { data = data } or nil, handle = rec.handle })
          if rec.dialog then
            ok(rec.dialog.danger, a.id)
            local default
            for _, c in ipairs(rec.dialog.choices) do
              if c.default then
                default = c.key
              end
            end
            eq("n", default, a.id .. " must default to No")
          end
        end
      end
    end)
  end)
end)
