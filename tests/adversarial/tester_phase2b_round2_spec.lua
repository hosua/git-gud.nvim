-- Round 2 re-verification of the phase 2b review fixes, written by the tester: the upstream
-- reset on a named branch, undo/redo against a stack model, reword and squash with `#` lines,
-- and branch-from-commit. Disposable repos and local bare remotes only.
local repo = require "gitrepo"
local S = require "repostate"
local D = require "homedriver"
local H = require "git-gud.git.home"
local git, write = repo.git, repo.write
local tree = S.tree

local function lines(s)
  return vim.split(s, "\n", { plain = true, trimempty = true })
end
local function history(d)
  return lines(git(d, "log", "--format=%s"))
end
local function fails(fn, ...)
  local success = pcall(fn, ...)
  return not success
end
local function grow(d, group, name)
  for _, r in ipairs(H.read(d).rows[group]) do
    if r.data.name == name or r.label:sub(-#name) == name then
      return r.data
    end
  end
  error("no " .. group .. " row: " .. name)
end
local function linear(n)
  local d = repo.init(tmpdir())
  for i = 2, n or 5 do
    repo.commit(d, "f" .. i, "x" .. i .. "\n", "c" .. i)
  end
  return d
end
local function wait_for(pred)
  vim.wait(800, pred, 20)
end
local function choose(rec, id)
  wait_for(function()
    return rec.list ~= nil
  end)
  for _, r in ipairs(rec.list.sections[1].rows) do
    if r.id == id then
      rec.list.on_select(r, { handle = { close = function() end } })
      rec.list.on_close()
      vim.wait(150)
      return
    end
  end
  error("no choice " .. id)
end
local function deep(d)
  local s = S.state(d)
  s.config = git(d, "config", "--list", "--local")
  return s
end

--- main with one unpushed commit, topic (not checked out) with `n` unpushed commits and an upstream
local function two_branches(n)
  local work, origin = repo.with_origin(tmpdir())
  git(work, "switch", "-qc", "topic")
  repo.commit(work, "t0", "t0\n", "topic pushed")
  git(work, "push", "-q", "-u", "origin", "topic")
  for i = 1, n do
    repo.commit(work, "t" .. i, "t" .. i .. "\n", "topic unpushed " .. i)
  end
  git(work, "switch", "-q", "main")
  repo.commit(work, "m", "m\n", "main unpushed")
  return work, origin
end

local function reset_dialog(rec, work, name)
  rec.key("branches", "upstream", grow(work, "local_refs", name))
  choose(rec, "reset")
  wait_for(function()
    return rec.dialog ~= nil
  end)
  return rec.dialog, table.concat(rec.dialog.lines, " ") .. " " .. tostring(rec.dialog.title)
end

describe("round 2: reset a branch to its upstream", function()
  it("non-current branch with 2 unpushed commits: the confirm names branch, exact upstream and drop count", function()
    local work = two_branches(2)
    D.with_driver(work, function(rec)
      local dialog, text = reset_dialog(rec, work, "topic")
      ok(text:find("topic", 1, true) and text:find("origin/topic", 1, true), text)
      ok(text:find("2", 1, true), "the drop count is shown: " .. text)
      ok(
        text:lower():find("ref only", 1, true) or text:lower():find("ref", 1, true),
        "says only the ref moves: " .. text
      )
      ok(dialog.danger, "a danger dialog")
      local default
      for _, c in ipairs(dialog.choices) do
        default = c.default and c.key or default
      end
      eq("n", default)
    end)
  end)

  it("No changes nothing; Yes moves only topic's ref, never main, the index, HEAD or any file", function()
    local work = two_branches(2)
    D.with_driver(work, function(rec)
      -- a dirty tree on the current branch must not matter for a ref-only move, and must stay as it is
      write(work .. "/m", "main edited by hand\n")
      write(work .. "/untracked", "u\n")
      git(work, "add", "m")
      write(work .. "/m", "main edited again\n")
      local before = deep(work)
      local dialog = reset_dialog(rec, work, "topic")
      dialog.on_choice "n"
      vim.wait(150)
      eq(before, deep(work), "No changes nothing")
      dialog = reset_dialog(rec, work, "topic")
      dialog.on_choice "y"
      vim.wait(300)
      local after = deep(work)
      eq(git(work, "rev-parse", "origin/topic"), git(work, "rev-parse", "topic"), "topic is at its upstream")
      eq(before.head, after.head, "HEAD untouched")
      eq(before.sym, after.sym, "still on main")
      eq(before.index, after.index)
      eq(before.files, after.files, "worktree bytes untouched")
      eq(before.stash, after.stash)
      local b, a = vim.deepcopy(before), vim.deepcopy(after)
      b.refs, a.refs = nil, nil
      eq(b, a)
      -- only one ref differs
      local changed = {}
      local old = {}
      for line in before.refs:gmatch "[^\n]+" do
        old[line] = true
      end
      for line in after.refs:gmatch "[^\n]+" do
        if not old[line] then
          changed[#changed + 1] = line:match "^(%S+)"
        end
      end
      eq({ "refs/heads/topic" }, changed)
      -- the dropped commits are still reachable from topic's reflog
      eq(2, #lines(git(work, "rev-list", "--reflog", "^origin/topic", "--grep=topic unpushed")))
    end)
  end)

  it(
    "the current branch: confirm says hard reset and counts the dropped commit; refuses dirty, resets when clean",
    function()
      local work = two_branches(1)
      D.with_driver(work, function(rec)
        local main_before = git(work, "rev-parse", "main")
        local topic_before = git(work, "rev-parse", "topic")
        local dialog, text = reset_dialog(rec, work, "main")
        ok(text:find("origin/main", 1, true), text)
        ok(text:lower():find("hard", 1, true), "says it overwrites the worktree: " .. text)
        ok(text:find("1", 1, true), "drop count: " .. text)
        -- dirty after the confirm opened: the check must still run at execution time
        write(work .. "/m", "late edit\n")
        local before = deep(work)
        dialog.on_choice "y"
        vim.wait(300)
        eq(before, deep(work), "dirty tree: nothing moved, nothing overwritten")
        eq("late edit\n", tree(work)["m"])
        git(work, "checkout", "-q", "--", "m")
        dialog = reset_dialog(rec, work, "main")
        dialog.on_choice "y"
        vim.wait(300)
        eq(git(work, "rev-parse", "origin/main"), git(work, "rev-parse", "main"))
        ok(main_before ~= git(work, "rev-parse", "main"))
        eq(topic_before, git(work, "rev-parse", "topic"), "the other branch is untouched")
        eq("main", git(work, "branch", "--show-current"))
      end)
    end
  )

  it(
    "refuses a stale row, a branch with no upstream, an upstream that vanished, an in-progress operation, and a branch checked out in another worktree",
    function()
      local work = two_branches(1)
      local remote = require "git-gud.git.remote"
      local row = grow(work, "local_refs", "topic")
      -- another worktree has topic checked out: git must refuse to move it
      local wt = tmpdir() .. "/wt"
      git(work, "worktree", "add", "-q", wt, "topic")
      local before = deep(work)
      ok(fails(H.apply, work, "upstream_reset", row))
      eq(before, deep(work))
      git(work, "worktree", "remove", "--force", wt)
      -- stale row
      local stale = vim.tbl_extend("force", row, { oid = git(work, "rev-parse", "main") })
      before = deep(work)
      ok(fails(H.apply, work, "upstream_reset", stale))
      ok(
        fails(
          H.apply,
          work,
          "upstream_reset",
          { group = "tags", name = "topic", ref = "refs/heads/topic", oid = row.oid }
        )
      )
      ok(fails(H.apply, work, "upstream_reset", nil))
      eq(before, deep(work))
      -- no upstream
      git(work, "switch", "-qc", "lonely")
      repo.commit(work, "l", "l\n", "lonely work")
      git(work, "switch", "-q", "main")
      before = deep(work)
      ok(fails(H.apply, work, "upstream_reset", grow(work, "local_refs", "lonely")))
      ok(fails(remote.reset_to_upstream, work, "no-such-branch"))
      ok(fails(remote.reset_to_upstream, work, "--hard"))
      eq(before, deep(work))
      -- upstream ref deleted
      git(work, "update-ref", "-d", "refs/remotes/origin/topic")
      before = deep(work)
      ok(fails(H.apply, work, "upstream_reset", grow(work, "local_refs", "topic")))
      eq(before, deep(work))
    end
  )

  it("a non-current branch behind or equal to its upstream resets with a count of zero and loses nothing", function()
    local work, origin = two_branches(0)
    local other = tmpdir() .. "/other"
    git(tmpdir(), "clone", "-q", "-b", "topic", origin, other)
    repo.commit(other, "o", "o\n", "from other")
    git(other, "push", "-q", "origin", "topic")
    git(work, "fetch", "-q", "origin")
    D.with_driver(work, function(rec)
      local _, text = reset_dialog(rec, work, "topic")
      ok(not text:find("dropping", 1, true), "nothing to drop: " .. text)
      rec.dialog.on_choice "y"
      vim.wait(300)
      eq(git(work, "rev-parse", "origin/topic"), git(work, "rev-parse", "topic"))
      eq("main", git(work, "branch", "--show-current"))
    end)
  end)
end)

describe("round 2: undo and redo follow a stack model", function()
  local function model_run(seed)
    math.randomseed(seed)
    local d = repo.init(tmpdir())
    local states = { git(d, "rev-parse", "HEAD") }
    local ptr, n = 1, 0
    local log = {}
    local function head()
      return git(d, "rev-parse", "HEAD")
    end
    local function push(oid)
      for i = #states, ptr + 1, -1 do
        states[i] = nil
      end
      states[#states + 1] = oid
      ptr = #states
    end
    for step = 1, 40 do
      local roll = math.random(100)
      if roll <= 30 then
        n = n + 1
        repo.commit(d, "m" .. n, "v" .. n .. "\n", "m" .. n)
        push(head())
        log[#log + 1] = "commit"
      elseif roll <= 60 then
        if ptr > 1 then
          H.apply(d, "undo")
          ptr = ptr - 1
          log[#log + 1] = "undo"
        else
          ok(fails(H.apply, d, "undo"), "seed " .. seed .. ": nothing to undo")
          log[#log + 1] = "undo!"
        end
      elseif roll <= 80 then
        if ptr < #states then
          H.apply(d, "redo")
          ptr = ptr + 1
          log[#log + 1] = "redo"
        else
          ok(fails(H.apply, d, "redo"), "seed " .. seed .. ": nothing to redo")
          log[#log + 1] = "redo!"
        end
      elseif roll <= 90 then
        local rows = H.read(d).rows.commits
        if #rows >= 3 then
          H.apply(d, "squash", rows[2].data)
          push(head())
          log[#log + 1] = "squash"
        end
      else
        local rows = H.read(d).rows.commits
        if #rows >= 2 then
          H.apply(d, "reset_hard", rows[2].data)
          push(head())
          log[#log + 1] = "reset"
        end
      end
      eq(
        states[ptr],
        head(),
        ("seed %d step %d (%s): HEAD must be the model state; ops %s"):format(
          seed,
          step,
          log[#log],
          table.concat(log, " ")
        )
      )
      eq("", git(d, "status", "--porcelain"))
      eq("main", git(d, "branch", "--show-current"))
    end
  end

  it(
    "random sequences of commit, undo, redo, squash (a rebase) and reset land on the model's commit every step",
    function()
      for seed = 1, 12 do
        model_run(seed)
      end
    end
  )

  it("the sequences the review asked for: undo,undo,new,undo,undo and the same around a rebase and a reset", function()
    local d = linear()
    H.apply(d, "undo")
    H.apply(d, "undo")
    repo.commit(d, "new", "n\n", "new")
    H.apply(d, "undo")
    eq({ "c3", "c2", "first" }, history(d))
    H.apply(d, "undo")
    eq({ "c2", "first" }, history(d))
    H.apply(d, "redo")
    eq({ "c3", "c2", "first" }, history(d))
    H.apply(d, "redo")
    eq({ "new", "c3", "c2", "first" }, history(d), "the new commit comes back with the second redo")
    ok(fails(H.apply, d, "redo"), "and no further")

    local e = linear()
    local tip = git(e, "rev-parse", "HEAD")
    H.apply(e, "squash", H.read(e).rows.commits[2].data)
    local squashed = git(e, "rev-parse", "HEAD")
    H.apply(e, "reset_hard", H.read(e).rows.commits[3].data)
    local reset = git(e, "rev-parse", "HEAD")
    H.apply(e, "undo")
    eq(squashed, git(e, "rev-parse", "HEAD"), "undo the reset")
    H.apply(e, "undo")
    eq(tip, git(e, "rev-parse", "HEAD"), "undo the rebase")
    H.apply(e, "redo")
    eq(squashed, git(e, "rev-parse", "HEAD"))
    H.apply(e, "redo")
    eq(reset, git(e, "rev-parse", "HEAD"))
    ok(fails(H.apply, e, "redo"))
  end)

  it("undo and redo confirm texts name the move; undo refuses with work in the tree and nothing is lost", function()
    local d = linear()
    D.with_driver(d, function(rec)
      rec.key("log", "undo", grow(d, "commits", "c3"))
      ok(rec.dialog)
      local text = table.concat(rec.dialog.lines, "\n")
      ok(text:find("c5", 1, true), text)
      ok(not text:find("c3", 1, true), text)
      rec.dialog.on_choice "n"
      write(d .. "/f2", "dirty\n")
      local before = deep(d)
      rec.key("log", "undo", grow(d, "commits", "c3"))
      rec.dialog.on_choice "y"
      vim.wait(300)
      eq(before, deep(d))
    end)
  end)
end)

describe("round 2: # lines survive reword and squash", function()
  local function msg(d, rev)
    return git(d, "log", "-1", "--format=%B", rev)
  end

  it("reword keeps every # line of the body, a subject starting with #, and leaves no config behind", function()
    local d = linear(3)
    local body = "#123 closes the issue\n\n  indented\n# real comment-looking line\n#"
    git(d, "commit", "-q", "--allow-empty", "-m", "subject", "-m", body)
    repo.commit(d, "after", "a\n", "after")
    local before = git(d, "log", "-1", "--format=%b", "HEAD~1")
    H.apply(d, "reword", H.read(d).rows.commits[2].data, { message = "new subject" })
    eq(before, git(d, "log", "-1", "--format=%b", "HEAD~1"))
    H.apply(d, "reword", H.read(d).rows.commits[2].data, { message = "#7 hash first" })
    eq("#7 hash first", git(d, "log", "-1", "--format=%s", "HEAD~1"))
    eq(before, git(d, "log", "-1", "--format=%b", "HEAD~1"))
    eq(
      "",
      git(d, "config", "--default", "", "core.commentChar"),
      "the comment char is passed per call, never persisted"
    )
    eq("", git(d, "config", "--default", "", "--global", "core.commentChar"))
  end)

  it("squash keeps both messages in full, # lines included, and none of git's own combination comments", function()
    local d = linear(2)
    git(d, "commit", "-q", "--allow-empty", "-m", "lower", "-m", "#1 lower body\n# kept")
    git(d, "commit", "-q", "--allow-empty", "-m", "upper", "-m", "#2 upper body")
    H.apply(d, "squash", H.read(d).rows.commits[1].data)
    local m = msg(d, "HEAD")
    ok(m:find("lower", 1, true) and m:find("upper", 1, true), m)
    ok(m:find("#1 lower body", 1, true), m)
    ok(m:find("# kept", 1, true), m)
    ok(m:find("#2 upper body", 1, true), m)
    ok(not m:find("This is a combination", 1, true), "git's own comment lines are stripped: " .. m)
    ok(not m:find("This is the 1st commit message", 1, true), m)
    ok(not m:find("\1", 1, true))
    eq("", git(d, "status", "--porcelain"))
  end)

  it(
    "fixup keeps the lower message exactly; a reword queued behind a conflict still keeps # lines after continue",
    function()
      local d = repo.init(tmpdir())
      repo.commit(d, "a.txt", "one\ntwo\n", "c2")
      git(d, "commit", "-q", "--allow-empty", "-m", "keeps", "-m", "#9 body")
      repo.commit(d, "a.txt", "one\ntwo\nthree\n", "c3")
      repo.commit(d, "a.txt", "one\ntwo\nthree\nfour\n", "c4")
      local rebase = require "git-gud.git.rebase"
      local plan = rebase.plan(d, H.read(d).rows.commits[4].data.oid)
      -- plan: keeps(empty) c3 c4 ... drop c3 so c4 conflicts, reword c4 after the conflict
      for _, e in ipairs(plan.entries) do
        if e.subject == "c3" then
          e.action = "drop"
        elseif e.subject == "c4" then
          e.action, e.message = "reword", "#8 four renamed"
        end
      end
      local out = H.apply(d, "rebase_run", nil, plan)
      eq("conflict", out.stopped)
      H.apply(d, "theirs", grow(d, "conflicts", "a.txt"))
      local done = H.apply(d, "op", nil, { op = "continue" })
      ok(not done.stopped, vim.inspect(done))
      eq("#8 four renamed", git(d, "log", "-1", "--format=%s"))
      eq("#9 body", git(d, "log", "-1", "--format=%b", "HEAD~1"), "the commit below keeps its # body")
    end
  )

  it("a user's own commit made after the rebase is not affected by the comment char", function()
    local d = linear(3)
    H.apply(d, "reword", H.read(d).rows.commits[2].data, { message = "r" })
    write(d .. "/z", "z\n")
    git(d, "add", "z")
    git(d, "commit", "-q", "-m", "#plain subject")
    eq("#plain subject", git(d, "log", "-1", "--format=%s"))
  end)
end)

describe("round 2: branch from a commit", function()
  it(
    "on Log and Reflog: asks for a name, creates the branch at that commit, HEAD and files stay, dirty tree allowed",
    function()
      local d = linear()
      write(d .. "/dirty", "d\n")
      D.with_driver(d, function(rec)
        local before = deep(d)
        local c3 = grow(d, "commits", "c3")
        rec.key("log", "branch_from", c3)
        wait_for(function()
          return rec.input ~= nil
        end)
        ok(rec.input, vim.inspect(rec.notices))
        rec.input.on_submit "from-log"
        vim.wait(200)
        eq(c3.oid, git(d, "rev-parse", "from-log"))
        local row
        for _, r in ipairs(H.read(d).rows.reflog) do
          if r.label:find("commit: c4", 1, true) then
            row = r.data
          end
        end
        rec.key("reflog", "branch_from", row)
        wait_for(function()
          return rec.input ~= nil
        end)
        rec.input.on_submit "from-reflog"
        vim.wait(200)
        eq(row.oid, git(d, "rev-parse", "from-reflog"))
        local after = deep(d)
        eq(before.head, after.head)
        eq(before.sym, after.sym)
        eq(before.files, after.files)
        eq(before.index, after.index)
      end)
    end
  )

  it("refuses an existing name, a bad name, an option-looking name and a stale row, creating nothing", function()
    local d = linear()
    D.with_driver(d, function(rec)
      local c3 = grow(d, "commits", "c3")
      local before = deep(d)
      for _, bad in ipairs { "main", "a b", "x..y", "-q", "--orphan", "", "bad~1", "@{u}", "end.lock" } do
        rec.key("log", "branch_from", c3)
        wait_for(function()
          return rec.input ~= nil
        end)
        pcall(rec.input.on_submit, bad)
        vim.wait(150)
        eq(before, deep(d), "name " .. vim.inspect(bad))
      end
      ok(
        fails(
          H.apply,
          d,
          "new_branch",
          { group = "commits", name = "x", oid = c3.oid, ref = (c3.ref:gsub(".", "0")) },
          { name = "n" }
        )
      )
      eq(before, deep(d))
    end)
  end)
end)
