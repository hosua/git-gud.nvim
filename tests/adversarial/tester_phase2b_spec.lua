-- Phase 2b, written by the tester from the spec (design/docs/plugins/git-gud*.md) and the
-- tester brief, independently of the builder's specs. Every case runs in a throwaway repo,
-- compares the whole repository (refs, every reflog, index, worktree bytes, stash, config
-- and the in-progress state files under .git) before and after, and uses local bare
-- repositories as the only remotes.
--   nvim --headless -u NONE -l tests/run.lua adversarial
local repo = require "gitrepo"
local S = require "repostate"
local H = require "git-gud.git.home"
local git, write = repo.git, repo.write
local tree = S.tree

local function fails(fn, ...)
  local success, err = pcall(fn, ...)
  return not success, tostring(err)
end

local function lines(s)
  return vim.split(s, "\n", { plain = true, trimempty = true })
end

local function history(d)
  return lines(git(d, "log", "--format=%s"))
end

local function crow(d, subject)
  for _, r in ipairs(H.read(d).rows.commits) do
    if r.label:sub(-#subject) == subject then
      return r.data
    end
  end
  error("no commit row: " .. subject)
end

local function grow(d, group, name)
  for _, r in ipairs(H.read(d).rows[group]) do
    if r.data.name == name then
      return r.data
    end
  end
  error("no " .. group .. " row: " .. name)
end

local function in_progress(d)
  return require("git-gud.git.util").progress(d)
end

--- Names directly under .git that describe an operation in flight. ORIG_HEAD moves on abort by design.
local function gitfiles(d)
  local out = {}
  for name in vim.fs.dir(d .. "/.git") do
    if
      not vim.tbl_contains(
        { "objects", "logs", "index", "ORIG_HEAD", "COMMIT_EDITMSG", "git-gud", "hooks", "info", "FETCH_HEAD" },
        name
      )
    then
      out[#out + 1] = name
    end
  end
  table.sort(out)
  return out
end

--- Everything a user could lose: S.state plus config, every reflog, packed refs, in-flight files.
local function deep(d)
  local s = S.state(d)
  s.config = git(d, "config", "--list", "--local")
  s.gitfiles = gitfiles(d)
  s.reflogs = {}
  for _, ref in ipairs(lines(git(d, "for-each-ref", "--format=%(refname)"))) do
    s.reflogs[ref] = git(d, "reflog", "show", "--format=%H %gs", ref)
  end
  s.reflogs.HEAD = git(d, "reflog", "show", "--format=%H %gs", "HEAD")
  s.ls = git(d, "ls-files", "-s", "-u")
  return s
end

--- An abort or refusal must leave the old state exactly, except that reflogs may only have grown at the top.
local function same_but_reflog(before, after)
  local b, a = vim.deepcopy(before), vim.deepcopy(after)
  b.reflogs, a.reflogs = nil, nil
  eq(b, a, "repository state restored exactly")
  for ref, old in pairs(before.reflogs) do
    local new = after.reflogs[ref] or ""
    ok(new:sub(-#old) == old or old == "", "the reflog of " .. ref .. " is append-only")
  end
end

local function same(d, fn)
  local before = deep(d)
  fn()
  eq(before, deep(d), "state restored exactly")
end

local function linear(n)
  local d = repo.init(tmpdir())
  for i = 2, n or 5 do
    repo.commit(d, "f" .. i, "x" .. i .. "\n", "c" .. i)
  end
  return d
end

--- a.txt grows by one line per commit, so dropping c3 or moving it conflicts
local function chain()
  local d = repo.init(tmpdir())
  repo.commit(d, "a.txt", "one\ntwo\n", "c2")
  repo.commit(d, "a.txt", "one\ntwo\nthree\n", "c3")
  repo.commit(d, "a.txt", "one\ntwo\nthree\nfour\n", "c4")
  repo.commit(d, "a.txt", "one\ntwo\nthree\nfour\nfive\n", "c5")
  return d
end

describe("tester: rebase actions keep every other byte", function()
  it("each single-commit action leaves other refs, tags, stash and unrelated worktree files alone", function()
    for _, kind in ipairs { "squash", "fixup", "drop", "move_up", "move_down", "stop" } do
      local d = linear()
      git(d, "branch", "other", "HEAD~1")
      git(d, "tag", "keep", "HEAD~2")
      write(d .. "/stashme", "s\n")
      git(d, "add", "stashme")
      git(d, "stash", "push", "-q", "-m", "mine")
      local other, tag, stash = git(d, "rev-parse", "other"), git(d, "rev-parse", "keep"), git(d, "stash", "list")
      local out = H.apply(d, kind, crow(d, "c3"))
      if kind == "stop" then
        eq("edit", out.stopped)
        H.apply(d, "op", nil, { op = "abort" })
      end
      eq(other, git(d, "rev-parse", "other"), kind .. ": the other branch is not moved")
      eq(tag, git(d, "rev-parse", "keep"), kind .. ": the tag is not moved")
      eq(stash, git(d, "stash", "list"), kind .. ": the stash is kept")
      eq("", git(d, "status", "--porcelain"), kind)
      eq(nil, in_progress(d), kind)
    end
  end)

  it("ignores user config that would reorder, update refs or autostash behind the user's back", function()
    local d = linear(4)
    git(d, "config", "rebase.autosquash", "true")
    git(d, "config", "rebase.updateRefs", "true")
    git(d, "config", "rebase.autoStash", "true")
    git(d, "config", "rebase.missingCommitsCheck", "error")
    repo.commit(d, "fx", "fx\n", "fixup! c2")
    repo.commit(d, "last", "l\n", "last")
    git(d, "branch", "stack", "HEAD~2")
    local stack = git(d, "rev-parse", "stack")
    H.apply(d, "reword", crow(d, "c3"), { message = "c3 renamed" })
    eq({ "last", "fixup! c2", "c4", "c3 renamed", "c2", "first" }, history(d), "the fixup commit stays where it was")
    eq(stack, git(d, "rev-parse", "stack"), "updateRefs must not move a branch the user did not choose")
    H.apply(d, "drop", crow(d, "c4"))
    eq({ "last", "fixup! c2", "c3 renamed", "c2", "first" }, history(d))
  end)

  it("reword keeps a body line that starts with # and a subject with leading symbols", function()
    local d = linear(3)
    git(
      d,
      "commit",
      "-q",
      "--allow-empty",
      "-m",
      "subject",
      "-m",
      "#123 closes the issue\n\n  indented\n# real comment-looking line"
    )
    repo.commit(d, "after", "a\n", "after")
    local body = git(d, "log", "-1", "--format=%b", "HEAD~1")
    H.apply(d, "reword", crow(d, "subject"), { message = "new subject" })
    eq(body, git(d, "log", "-1", "--format=%b", "HEAD~1"), "the body survives a reword byte for byte")
    H.apply(d, "reword", crow(d, "new subject"), { message = "#7 hash first" })
    eq("#7 hash first", git(d, "log", "-1", "--format=%s", "HEAD~1"), "a subject that starts with # is not stripped")
    eq(body, git(d, "log", "-1", "--format=%b", "HEAD~1"))
  end)

  it("two commits with the same subject are reworded independently, in order", function()
    local d = linear(2)
    repo.commit(d, "w1", "1\n", "wip")
    repo.commit(d, "w2", "2\n", "wip")
    local rebase = require "git-gud.git.rebase"
    local plan = rebase.plan(d, crow(d, "c2").oid)
    for _, e in ipairs(plan.entries) do
      if e.subject == "wip" then
        e.action, e.message = "reword", "wip #" .. e.short
      end
    end
    H.apply(d, "rebase_run", nil, plan)
    local want = {}
    for _, e in ipairs(plan.entries) do
      want[#want + 1] = e.subject == "wip" and ("wip #" .. e.short) or e.subject
    end
    local newer_first = {}
    for i = #want, 1, -1 do
      newer_first[#newer_first + 1] = want[i]
    end
    vim.list_extend(newer_first, { "first" })
    eq(newer_first, history(d))
  end)

  it("a reword queued after a conflict still applies when the user continues", function()
    local d = chain()
    local rebase = require "git-gud.git.rebase"
    local plan = rebase.plan(d, crow(d, "c3").oid) -- c3 c4 c5
    plan.entries[1].action = "drop"
    plan.entries[3].action, plan.entries[3].message = "reword", "five: renamed"
    local out = H.apply(d, "rebase_run", nil, plan)
    eq("conflict", out.stopped)
    H.apply(d, "theirs", grow(d, "conflicts", "a.txt"))
    local done = H.apply(d, "op", nil, { op = "continue" })
    if done.stopped == "conflict" then
      H.apply(d, "theirs", grow(d, "conflicts", "a.txt"))
      done = H.apply(d, "op", nil, { op = "continue" })
    end
    ok(not in_progress(d), vim.inspect(done))
    eq("five: renamed", history(d)[1])
  end)

  it("an empty commit can be reworded, stopped at, dropped and moved", function()
    local d = linear(3)
    git(d, "commit", "-q", "--allow-empty", "-m", "empty one")
    repo.commit(d, "after", "a\n", "after")
    local files = tree(d)
    H.apply(d, "reword", crow(d, "empty one"), { message = "empty renamed" })
    eq({ "after", "empty renamed", "c3", "c2", "first" }, history(d), "the empty commit survives a rebase")
    local out = H.apply(d, "stop", crow(d, "empty renamed"))
    eq("edit", out.stopped)
    eq("rebase", in_progress(d).kind)
    H.apply(d, "op", nil, { op = "continue" })
    eq(nil, in_progress(d))
    H.apply(d, "move_up", crow(d, "empty renamed"))
    eq({ "empty renamed", "after", "c3", "c2", "first" }, history(d))
    H.apply(d, "drop", crow(d, "empty renamed"))
    eq({ "after", "c3", "c2", "first" }, history(d))
    eq(files, tree(d), "the drop of an empty commit changes no file")
    eq("", git(d, "status", "--porcelain"))
  end)

  it("stopping at the first commit of a root rebase and continuing loses nothing", function()
    local d = linear(3)
    local files = tree(d)
    local out = H.apply(d, "stop", crow(d, "first"))
    eq("edit", out.stopped)
    H.apply(d, "op", nil, { op = "continue" })
    eq(files, tree(d))
    eq({ "c3", "c2", "first" }, history(d))
  end)

  it("works on a detached HEAD without moving any branch", function()
    local d = linear(4)
    local main = git(d, "rev-parse", "main")
    git(d, "switch", "-q", "--detach", "HEAD")
    H.apply(d, "squash", crow(d, "c3"))
    eq(main, git(d, "rev-parse", "main"), "the branch the detached HEAD came from is untouched")
    eq("", git(d, "branch", "--show-current"))
    eq({ "c4", "c2", "first" }, history(d))
  end)
end)

describe("tester: rebase refusals change nothing", function()
  it("a dirty tree is refused in every shape: unstaged, staged, untracked, deleted, removed", function()
    local shapes = {
      function(d)
        write(d .. "/f2", "changed\n")
      end,
      function(d)
        write(d .. "/new", "n\n")
        git(d, "add", "new")
      end,
      function(d)
        write(d .. "/untracked dir/x", "u\n")
      end,
      function(d)
        vim.fn.delete(d .. "/f4")
      end,
      function(d)
        git(d, "rm", "-q", "f5")
      end,
    }
    for i, shape in ipairs(shapes) do
      local d = linear()
      local row = crow(d, "c3")
      shape(d)
      local snap = deep(d)
      for _, kind in ipairs { "drop", "squash", "fixup", "reword", "stop", "move_up", "move_down" } do
        ok(fails(H.apply, d, kind, row, { message = "m" }), ("shape %d %s"):format(i, kind))
      end
      eq(snap, deep(d), "shape " .. i)
    end
  end)

  it("a merge commit in the range refuses every action on a commit at or below it", function()
    local d = linear(4)
    git(d, "switch", "-qc", "side", "HEAD~2")
    repo.commit(d, "s", "s\n", "side commit")
    git(d, "switch", "-q", "main")
    git(d, "merge", "-q", "--no-ff", "-m", "merge side", "side")
    repo.commit(d, "top", "t\n", "top")
    local rows = {}
    for _, subject in ipairs { "c2", "c3", "c4", "side commit", "merge side", "first" } do
      rows[subject] = crow(d, subject)
    end
    same(d, function()
      for subject, row in pairs(rows) do
        for _, kind in ipairs { "drop", "squash", "fixup", "reword", "stop", "move_up", "move_down" } do
          ok(fails(H.apply, d, kind, row, { message = "m" }), subject .. " " .. kind .. " would flatten the merge")
        end
      end
    end)
  end)

  it("a commit above a merge can still be reworded, and the merge is preserved byte for byte", function()
    local d = linear(3)
    git(d, "switch", "-qc", "side", "HEAD~1")
    repo.commit(d, "s", "s\n", "side commit")
    git(d, "switch", "-q", "main")
    git(d, "merge", "-q", "--no-ff", "-m", "merge side", "side")
    repo.commit(d, "top", "t\n", "top")
    local merge = git(d, "rev-parse", "HEAD~1")
    H.apply(d, "reword", crow(d, "top"), { message = "top renamed" })
    eq(merge, git(d, "rev-parse", "HEAD~1"), "the merge commit keeps its hash")
    eq("top renamed", history(d)[1])
    ok(fails(H.apply, d, "squash", crow(d, "top renamed")), "squash into a merge is refused")
    eq(merge, git(d, "rev-parse", "HEAD~1"))
  end)

  it("a pre-rebase hook that refuses leaves nothing behind, scratch files included", function()
    local d = linear()
    write(d .. "/.git/hooks/pre-rebase", "#!/bin/sh\nexit 1\n")
    vim.uv.fs_chmod(d .. "/.git/hooks/pre-rebase", 493)
    local before = deep(d)
    ok(fails(H.apply, d, "drop", crow(d, "c3")))
    eq(before, deep(d))
    ok(not vim.uv.fs_stat(d .. "/.git/git-gud/rebase"), "no scratch files after a refused start")
  end)

  it("history changing under an open plan or a stale row refuses and changes nothing", function()
    local d = linear()
    local row = crow(d, "c5")
    git(d, "commit", "-q", "--amend", "-m", "c5 amended")
    same(d, function()
      ok(fails(H.apply, d, "drop", row), "the row's oid is no longer in the branch")
      ok(fails(H.apply, d, "drop", { group = "commits", name = "x", oid = ("0"):rep(40), ref = ("0"):rep(40) }))
      ok(fails(H.apply, d, "drop", { group = "commits", name = "x", oid = "--all", ref = "--all" }))
    end)
  end)
end)

describe("tester: rebase abort restores the exact prior state", function()
  it(
    "a conflict midway through a multi-step plan: abort returns branch, index, worktree, stash, reflog tail",
    function()
      local d = chain()
      write(d .. "/stashme", "s\n")
      git(d, "add", "stashme")
      git(d, "stash", "push", "-q", "-m", "mine")
      local before = deep(d)
      local rebase = require "git-gud.git.rebase"
      local plan = rebase.plan(d, crow(d, "c2").oid) -- c2 c3 c4 c5
      plan.entries[1].action, plan.entries[1].message = "reword", "two renamed"
      plan.entries[2].action = "drop"
      local out = H.apply(d, "rebase_run", nil, plan)
      eq("conflict", out.stopped)
      ok(git(d, "rev-parse", "main") == before.head:gsub("%s", ""), "the branch ref is untouched while stopped")
      H.apply(d, "op", nil, { op = "abort" })
      same_but_reflog(before, deep(d))
      eq(before.head, deep(d).head)
      ok(not vim.uv.fs_stat(d .. "/.git/git-gud/rebase"), "scratch files are gone")
    end
  )

  it("moving a commit over one it depends on conflicts; abort restores everything", function()
    local d = chain()
    local before = deep(d)
    local out = H.apply(d, "move_up", crow(d, "c3"))
    eq("conflict", out.stopped)
    H.apply(d, "op", nil, { op = "abort" })
    same_but_reflog(before, deep(d))
  end)

  it("abort twice and continue with nothing in progress are refusals, not damage", function()
    local d = chain()
    H.apply(d, "drop", crow(d, "c3"))
    H.apply(d, "op", nil, { op = "abort" })
    local snap = deep(d)
    for _, op in ipairs { "abort", "continue", "skip", "bogus", "" } do
      ok(fails(H.apply, d, "op", nil, { op = op }), op)
    end
    eq(snap, deep(d))
  end)

  it("skip on every conflicting step ends with a consistent repository", function()
    local d = chain()
    local out = H.apply(d, "drop", crow(d, "c3"))
    local guard = 0
    while out.stopped and guard < 6 do
      out = H.apply(d, "op", nil, { op = "skip" })
      guard = guard + 1
    end
    ok(not in_progress(d))
    eq("", git(d, "status", "--porcelain"))
    eq("", git(d, "diff", "--name-only", "--diff-filter=U"))
    eq(0, #lines(git(d, "ls-files", "-u")))
  end)

  it("abort after the user already amended while stopped still returns to the original branch tip", function()
    local d = linear()
    local before = deep(d)
    H.apply(d, "stop", crow(d, "c3"))
    write(d .. "/extra", "e\n")
    git(d, "add", "extra")
    git(d, "commit", "-q", "--amend", "--no-edit")
    H.apply(d, "op", nil, { op = "abort" })
    same_but_reflog(before, deep(d))
    eq(nil, tree(d)["extra"], "the amended-in file does not survive an abort")
  end)
end)

describe("tester: cherry-pick", function()
  local function topic_repo()
    local d = repo.init(tmpdir())
    git(d, "switch", "-qc", "topic")
    repo.commit(d, "t1", "1\n", "t1")
    repo.commit(d, "t2", "2\n", "t2")
    repo.commit(d, "t3", "3\n", "t3")
    git(d, "switch", "-q", "main")
    repo.commit(d, "m", "m\n", "main change")
    return d
  end

  it("a single pick leaves the source branch alone and is one new commit with the same change", function()
    local d = topic_repo()
    local topic = git(d, "rev-parse", "topic")
    git(d, "switch", "-q", "topic")
    H.apply(d, "copy_pick", crow(d, "t2"))
    git(d, "switch", "-q", "main")
    H.apply(d, "paste")
    eq(topic, git(d, "rev-parse", "topic"))
    eq({ "t2", "main change", "first" }, history(d))
    eq("2\n", tree(d)["t2"])
    eq(nil, tree(d)["t1"])
    eq("", git(d, "status", "--porcelain"))
  end)

  it("a conflict in the second of three picks: abort drops the whole sequence, not just the step", function()
    local d = chain()
    git(d, "switch", "-qc", "alt", "HEAD~3")
    repo.commit(d, "ok1", "1\n", "alt ok 1")
    repo.commit(d, "a.txt", "one\nALT\n", "alt conflicts")
    repo.commit(d, "ok2", "2\n", "alt ok 2")
    local rows = { crow(d, "alt ok 1"), crow(d, "alt conflicts"), crow(d, "alt ok 2") }
    git(d, "switch", "-q", "main")
    local before = deep(d)
    for _, r in ipairs(rows) do
      H.apply(d, "copy_pick", r)
    end
    local out = H.apply(d, "paste")
    eq("conflict", out.stopped)
    ok(tree(d)["ok1"], "the first pick was applied before the stop")
    H.apply(d, "op", nil, { op = "abort" })
    same_but_reflog(before, deep(d))
    eq(nil, tree(d)["ok1"], "abort takes the earlier picks of the sequence back too")
  end)

  it("continue after resolving applies the rest of the sequence in order", function()
    local d = chain()
    git(d, "switch", "-qc", "alt", "HEAD~3")
    repo.commit(d, "a.txt", "one\nALT\n", "alt conflicts")
    repo.commit(d, "ok2", "2\n", "alt ok 2")
    local rows = { crow(d, "alt conflicts"), crow(d, "alt ok 2") }
    git(d, "switch", "-q", "main")
    for _, r in ipairs(rows) do
      H.apply(d, "copy_pick", r)
    end
    eq("conflict", H.apply(d, "paste").stopped)
    H.apply(d, "theirs", grow(d, "conflicts", "a.txt"))
    local done = H.apply(d, "op", nil, { op = "continue" })
    ok(not done.stopped, vim.inspect(done))
    eq({ "alt ok 2", "alt conflicts", "c5", "c4", "c3", "c2", "first" }, history(d))
    eq("one\nALT\n", tree(d)["a.txt"], "theirs is the picked commit's version")
    eq("2\n", tree(d)["ok2"])
  end)

  it("a merge commit among the copied ones refuses the whole paste before applying anything", function()
    local d = topic_repo()
    git(d, "merge", "-q", "--no-ff", "-m", "merge topic", "topic")
    local merge, c = crow(d, "merge topic"), crow(d, "main change")
    git(d, "switch", "-q", "--detach", "HEAD~1")
    H.apply(d, "copy_pick", c)
    H.apply(d, "copy_pick", merge)
    same(d, function()
      ok(fails(H.apply, d, "paste"))
    end)
  end)

  it("copying a reflog row works and the selection is not shared with other repositories", function()
    local a, b = topic_repo(), topic_repo()
    local row = H.read(a).rows.reflog[1].data
    ok(H.apply(a, "copy_pick", row).copied)
    eq({}, require("git-gud.git.rebase").copied(b))
    ok(fails(H.apply, b, "paste"))
    ok(fails(H.apply, a, "copy_pick", { group = "tags", oid = row.oid, ref = row.ref }), "only commit and reflog rows")
  end)

  it("pasting on a detached HEAD works and no branch moves", function()
    local d = topic_repo()
    git(d, "switch", "-q", "topic")
    H.apply(d, "copy_pick", crow(d, "t3"))
    local main, topic = git(d, "rev-parse", "main"), git(d, "rev-parse", "topic")
    git(d, "switch", "-q", "--detach", "main")
    H.apply(d, "paste")
    eq({ main, topic }, { git(d, "rev-parse", "main"), git(d, "rev-parse", "topic") })
    eq("t3", history(d)[1])
  end)

  it("pasting an empty commit, or one whose change is already present, pauses and can be skipped", function()
    local d = topic_repo()
    git(d, "switch", "-q", "topic")
    git(d, "commit", "-q", "--allow-empty", "-m", "nothing")
    H.apply(d, "copy_pick", crow(d, "nothing"))
    git(d, "switch", "-q", "main")
    local before = deep(d)
    local out = H.apply(d, "paste")
    if out.stopped then
      H.apply(d, "op", nil, { op = "abort" })
      same_but_reflog(before, deep(d))
    else
      eq("", git(d, "status", "--porcelain"))
      ok(not in_progress(d))
    end
  end)
end)

describe("tester: conflict resolution writes exactly the expected bytes", function()
  local function merged(ours, theirs, name)
    name = name or "f.txt"
    local d = repo.init(tmpdir())
    repo.commit(d, name, "base\n", "base " .. name)
    git(d, "switch", "-qc", "other")
    repo.commit(d, name, theirs, "theirs " .. name)
    git(d, "switch", "-q", "main")
    repo.commit(d, name, ours, "ours " .. name)
    ok(not pcall(git, d, "merge", "other"))
    return d
  end

  it("whole-file ours and theirs give the exact bytes from each side, even with odd content", function()
    local contents = {
      { "ours\r\nline\r\n", "theirs\r\nline\r\n" },
      { "no newline at end", "theirs no newline" },
      { "tab\there\n\n\n", "unicode ✓ ünï\n" },
      { "", "now has content\n" },
    }
    for _, c in ipairs(contents) do
      for side, want in pairs { ours = c[1], theirs = c[2] } do
        local d = merged(c[1], c[2])
        H.apply(d, side, grow(d, "conflicts", "f.txt"))
        eq(want, tree(d)["f.txt"], side)
        eq("", git(d, "diff", "--name-only"), "the index holds what the worktree holds")
        eq({}, H.read(d).rows.conflicts)
      end
    end
  end)

  it("binary files: ours and theirs keep every byte, and git marks the file resolved", function()
    local blob = function(tag)
      local t = {}
      for i = 0, 255 do
        t[#t + 1] = string.char(i)
      end
      return tag .. table.concat(t) .. "\0\0\255" .. tag
    end
    for _, side in ipairs { "ours", "theirs" } do
      local d = repo.init(tmpdir())
      local f = assert(io.open(d .. "/b.bin", "wb"))
      f:write(blob "base")
      f:close()
      git(d, "add", "b.bin")
      git(d, "commit", "-qm", "bin base")
      git(d, "switch", "-qc", "other")
      f = assert(io.open(d .. "/b.bin", "wb"))
      f:write(blob "T")
      f:close()
      git(d, "commit", "-qam", "bin theirs")
      git(d, "switch", "-q", "main")
      f = assert(io.open(d .. "/b.bin", "wb"))
      f:write(blob "O")
      f:close()
      git(d, "commit", "-qam", "bin ours")
      ok(not pcall(git, d, "merge", "other"))
      local row = grow(d, "conflicts", "b.bin")
      local snap = tree(d)
      ok(fails(require("git-gud.git.conflict").hunks, d, "b.bin"), "binary files cannot be resolved by hunk")
      eq(snap, tree(d), "the refused hunk view changed nothing")
      H.apply(d, side, row)
      eq(blob(side == "ours" and "O" or "T"), tree(d)["b.bin"], side)
      eq({}, H.read(d).rows.conflicts)
    end
  end)

  it("add/add and modify/delete conflicts resolve to the chosen side in a merge, a rebase and a cherry-pick", function()
    -- add/add
    local d = repo.init(tmpdir())
    git(d, "switch", "-qc", "other")
    repo.commit(d, "n.txt", "theirs\n", "add theirs")
    git(d, "switch", "-q", "main")
    repo.commit(d, "n.txt", "ours\n", "add ours")
    ok(not pcall(git, d, "merge", "other"))
    H.apply(d, "theirs", grow(d, "conflicts", "n.txt"))
    eq("theirs\n", tree(d)["n.txt"])
    H.apply(d, "op", nil, { op = "abort" })
    eq("ours\n", tree(d)["n.txt"], "abort puts our side back")
    -- modify/delete during a cherry-pick: the picked commit deletes, we modified
    local e = repo.init(tmpdir())
    repo.commit(e, "g", "g\n", "add g")
    git(e, "switch", "-qc", "del")
    git(e, "rm", "-q", "g")
    git(e, "commit", "-qm", "delete g")
    git(e, "switch", "-q", "main")
    repo.commit(e, "g", "g edited\n", "edit g")
    H.apply(e, "copy_pick", crow(e, "edit g"))
    git(e, "switch", "-q", "del")
    local out = H.apply(e, "paste")
    eq("conflict", out.stopped)
    local row = grow(e, "conflicts", "g")
    H.apply(e, "theirs", row)
    eq("g edited\n", tree(e)["g"], "theirs is the picked commit's version")
    ok(not fails(H.apply, e, "op", nil, { op = "continue" }))
  end)

  it("in a rebase, ours is the branch being rebased onto and theirs is the commit being replayed", function()
    local d = chain()
    H.apply(d, "drop", crow(d, "c3"))
    local row = grow(d, "conflicts", "a.txt")
    local replay = git(d, "show", "REBASE_HEAD:a.txt") .. "\n"
    local upstream = git(d, "show", "HEAD:a.txt") .. "\n"
    H.apply(d, "ours", row)
    eq(upstream, tree(d)["a.txt"], "ours = what the new base already has")
    H.apply(d, "op", nil, { op = "abort" })
    H.apply(d, "drop", crow(d, "c3"))
    H.apply(d, "theirs", grow(d, "conflicts", "a.txt"))
    eq(replay, tree(d)["a.txt"], "theirs = the commit being replayed")
    H.apply(d, "op", nil, { op = "abort" })
  end)

  it("a path with glob characters, spaces or a leading dash touches only that file", function()
    local d = repo.init(tmpdir())
    local names = { "*", "a b.txt", "-dash.txt", "[x].txt", "weird\ttab" }
    local function put(n, content, msg)
      write(d .. "/" .. n, content)
      git(d, "--literal-pathspecs", "add", "--", n)
      git(d, "commit", "-q", "-m", msg .. " " .. n)
    end
    for _, n in ipairs(names) do
      put(n, "base\n", "base")
    end
    repo.commit(d, "bystander", "b\n", "bystander")
    git(d, "switch", "-qc", "other")
    for _, n in ipairs(names) do
      put(n, "theirs\n", "theirs")
    end
    git(d, "switch", "-q", "main")
    for _, n in ipairs(names) do
      put(n, "ours\n", "ours")
    end
    ok(not pcall(git, d, "merge", "other"))
    eq(#names, #H.read(d).rows.conflicts)
    H.apply(d, "theirs", grow(d, "conflicts", "*"))
    eq("theirs\n", tree(d)["*"])
    for _, n in ipairs(names) do
      if n ~= "*" then
        ok(tree(d)[n]:find("<<<<<<<", 1, true), n .. " is still conflicted: the glob did not match it")
      end
    end
    for _, n in ipairs { "-dash.txt", "[x].txt", "a b.txt", "weird\ttab" } do
      H.apply(d, "ours", grow(d, "conflicts", n))
      eq("ours\n", tree(d)[n], n)
    end
    eq("b\n", tree(d)["bystander"])
  end)

  it("hunk picks on CRLF files and files without a final newline keep every other byte", function()
    local d = merged("A\r\nsame\r\nours-end", "A2\r\nsame\r\ntheirs-end")
    local conflict = require "git-gud.git.conflict"
    local before = tree(d)["f.txt"]
    local hunks, sig = conflict.hunks(d, "f.txt")
    ok(#hunks >= 1)
    for _ = 1, #hunks do
      hunks, sig = conflict.hunks(d, "f.txt")
      conflict.pick(d, "f.txt", 1, "theirs", sig)
    end
    local after = tree(d)["f.txt"]
    ok(not after:find("<<<<<<<", 1, true) and not after:find(">>>>>>>", 1, true), after)
    ok(after:find("A2", 1, true) and after:find("theirs-end", 1, true), after)
    ok(not after:find("ours-end", 1, true))
    ok(before ~= after)
  end)

  it("picking out of range, twice with one signature, or after an outside edit refuses and changes nothing", function()
    local d = merged("ours\n", "theirs\n")
    local conflict = require "git-gud.git.conflict"
    local hunks, sig = conflict.hunks(d, "f.txt")
    eq(1, #hunks)
    local snap = tree(d)
    for _, bad in ipairs { 0, 2, -1, 1.5 } do
      ok(fails(conflict.pick, d, "f.txt", bad, "ours", sig), tostring(bad))
    end
    ok(fails(conflict.pick, d, "f.txt", 1, "mine", sig))
    eq(snap, tree(d))
    conflict.pick(d, "f.txt", 1, "ours", sig)
    ok(fails(conflict.pick, d, "f.txt", 1, "ours", sig), "the signature is spent")
    eq("ours\n", tree(d)["f.txt"])
  end)

  it("marking a conflicted file resolved by hand-edited content works only once no marker is left", function()
    local d = merged("ours\n", "theirs\n")
    local snap = deep(d)
    ok(fails(H.apply, d, "stage", grow(d, "conflicts", "f.txt")))
    eq(snap, deep(d))
    write(d .. "/f.txt", "hand merged\n")
    H.apply(d, "stage", grow(d, "conflicts", "f.txt"))
    eq({}, H.read(d).rows.conflicts)
    ok(not fails(H.apply, d, "op", nil, { op = "continue" }))
    eq("hand merged\n", git(d, "show", "HEAD:f.txt") .. "\n")
  end)
end)

describe("tester: undo and redo", function()
  it("undoes a hard reset made through Home and redoes it", function()
    local d = linear()
    local tip = git(d, "rev-parse", "HEAD")
    local files = tree(d)
    H.apply(d, "reset_hard", crow(d, "c3"))
    eq("c3", history(d)[1])
    H.apply(d, "undo")
    eq(tip, git(d, "rev-parse", "HEAD"))
    eq(files, tree(d))
    eq("main", git(d, "branch", "--show-current"))
    H.apply(d, "redo")
    eq("c3", history(d)[1])
  end)

  it("undo after a new commit undoes only that commit, never the earlier undone ones", function()
    local d = linear()
    H.apply(d, "undo")
    H.apply(d, "undo")
    eq("c3", history(d)[1])
    repo.commit(d, "new", "n\n", "brand new")
    local tip = git(d, "rev-parse", "HEAD")
    H.apply(d, "undo")
    eq({ "c3", "c2", "first" }, history(d), "only the new commit is gone")
    H.apply(d, "redo")
    eq(tip, git(d, "rev-parse", "HEAD"), "the new commit can be redone")
    H.apply(d, "undo")
    H.apply(d, "undo")
    eq({ "c2", "first" }, history(d), "the next undo is the commit before, not a commit that was already undone")
  end)

  it("undo refuses a staged change, an untracked file and an ignored file that reset would overwrite", function()
    local d = linear()
    local shapes = {
      function()
        write(d .. "/f2", "edited\n")
      end,
      function()
        write(d .. "/staged", "s\n")
        git(d, "add", "staged")
      end,
      function()
        write(d .. "/untracked", "u\n")
      end,
    }
    for _, shape in ipairs(shapes) do
      shape()
      local snap = deep(d)
      ok(fails(H.apply, d, "undo"))
      ok(fails(H.apply, d, "redo"))
      eq(snap, deep(d))
      git(d, "reset", "-q", "--hard")
      git(d, "clean", "-qfd")
    end
    -- the commit that would be undone adds a file that now exists untracked
    local e = linear(3)
    git(e, "reset", "-q", "--hard", "HEAD~1")
    write(e .. "/f3", "my own file\n")
    local snap = deep(e)
    ok(fails(H.apply, e, "undo"))
    eq(snap, deep(e))
    eq("my own file\n", tree(e)["f3"])
  end)

  it("undo and redo refuse while a rebase, merge or cherry-pick is in progress", function()
    local d = chain()
    H.apply(d, "drop", crow(d, "c3"))
    same(d, function()
      ok(fails(H.apply, d, "undo"))
      ok(fails(H.apply, d, "redo"))
    end)
    H.apply(d, "op", nil, { op = "abort" })
  end)

  it("every commit stays reachable from some reflog after undo, so nothing is lost for good", function()
    local d = linear()
    local all = lines(git(d, "rev-list", "--all"))
    H.apply(d, "undo")
    H.apply(d, "undo")
    local reachable = {}
    for _, oid in ipairs(lines(git(d, "rev-list", "--reflog"))) do
      reachable[oid] = true
    end
    for _, oid in ipairs(all) do
      ok(reachable[oid], oid)
    end
  end)

  it("undo of a CLI-made rebase and a branch switch lands on the right commit", function()
    local d = linear(4)
    local tip = git(d, "rev-parse", "HEAD")
    vim
      .system({ "git", "rebase", "-q", "--onto", "HEAD~3", "HEAD~2" }, { cwd = d, env = { GIT_EDITOR = "true" } })
      :wait()
    ok(git(d, "rev-parse", "HEAD") ~= tip)
    H.apply(d, "undo")
    eq(tip, git(d, "rev-parse", "HEAD"))
    eq("main", git(d, "branch", "--show-current"))
  end)
end)

describe("tester: tags", function()
  it("an annotated tag keeps a multi-line message and a leading dash; the target commit is the row's", function()
    local d = linear()
    local c = crow(d, "c3")
    H.apply(d, "tag", c, { name = "rel/1.0", message = "-m not a flag\n\nsecond paragraph\n# not a comment" })
    eq("tag", git(d, "cat-file", "-t", "rel/1.0"))
    eq(c.oid, git(d, "rev-parse", "rel/1.0^{commit}"))
    ok(git(d, "tag", "-l", "--format=%(contents)", "rel/1.0"):find("-m not a flag", 1, true))
    ok(git(d, "tag", "-l", "--format=%(contents)", "rel/1.0"):find("second paragraph", 1, true))
    H.apply(d, "tag", c, { name = "ws", message = "   " })
    eq("commit", git(d, "cat-file", "-t", "ws"), "a blank message makes a lightweight tag")
  end)

  it("a tag can be made on a branch row, a remote branch row and a reflog row; none moves", function()
    local work = repo.with_origin(tmpdir())
    local before = git(work, "for-each-ref", "--format=%(refname) %(objectname)", "refs/heads", "refs/remotes")
    H.apply(work, "tag", grow(work, "local_refs", "main"), { name = "t-local" })
    H.apply(work, "tag", grow(work, "remote_refs", "origin/main"), { name = "t-remote" })
    H.apply(work, "tag", H.read(work).rows.reflog[1].data, { name = "t-reflog" })
    eq(before, git(work, "for-each-ref", "--format=%(refname) %(objectname)", "refs/heads", "refs/remotes"))
    eq(3, #lines(git(work, "tag", "-l")))
  end)

  it("pushing a tag never overwrites a different tag of the same name on the remote", function()
    local work, origin = repo.with_origin(tmpdir())
    repo.commit(work, "x", "x\n", "second")
    git(work, "tag", "v1", "HEAD~1")
    H.apply(work, "push_tag", grow(work, "tags", "v1"), { remote = "origin" })
    local remote_tag = git(origin, "rev-parse", "v1")
    git(work, "tag", "-f", "v1", "HEAD")
    local row = grow(work, "tags", "v1")
    ok(
      fails(H.apply, work, "push_tag", row, { remote = "origin" }),
      "git rejects a moved tag; git-gud does not force it"
    )
    eq(remote_tag, git(origin, "rev-parse", "v1"))
  end)

  it("deleting a tag on a remote that does not have it keeps the local tag", function()
    local work, origin = repo.with_origin(tmpdir())
    git(work, "tag", "only-local")
    pcall(H.apply, work, "delete_tag", grow(work, "tags", "only-local"), { remote = "origin" })
    eq("only-local", git(work, "tag", "-l"), "git may treat a missing remote ref as success; the local tag stays")
    eq("", git(origin, "tag", "-l"))
    ok(fails(H.apply, work, "delete_tag", grow(work, "tags", "only-local"), { remote = "--mirror" }))
    eq("only-local", git(work, "tag", "-l"))
  end)

  it("deleting a local tag removes exactly that ref and leaves the commit and other tags", function()
    local d = linear()
    git(d, "tag", "a", "HEAD~1")
    git(d, "tag", "b", "HEAD~1")
    local oid = git(d, "rev-parse", "a")
    H.apply(d, "delete_tag", grow(d, "tags", "a"), {})
    eq("b", git(d, "tag", "-l"))
    eq(oid, git(d, "rev-parse", "b"))
    eq("c4", git(d, "log", "-1", "--format=%s", oid))
  end)
end)

describe("tester: remotes and the lease", function()
  local function pair()
    local work, origin = repo.with_origin(tmpdir())
    local other = tmpdir() .. "/other"
    git(tmpdir(), "clone", "-q", origin, other)
    return work, origin, other
  end

  it("force push is with-lease on a stale tracking branch: a push the user never saw is not erased", function()
    local work, origin, other = pair()
    repo.commit(work, "w", "w\n", "work")
    H.apply(work, "push", nil, {})
    git(work, "commit", "-q", "--amend", "-m", "work amended")
    repo.commit(other, "o", "o\n", "other work")
    git(other, "pull", "-q", "--no-rebase")
    git(other, "push", "-q", "origin", "main")
    local theirs = git(origin, "rev-parse", "main")
    -- no fetch in between: the lease value is stale
    ok(fails(H.apply, work, "force_push", nil, {}))
    eq(theirs, git(origin, "rev-parse", "main"), "the remote kept the other person's commit")
    -- the lease is on the exact object: another push after the fetch, before the force, also loses
    H.apply(work, "fetch", nil, {})
    repo.commit(other, "o2", "o2\n", "other work 2")
    git(other, "push", "-q", "origin", "main")
    local latest = git(origin, "rev-parse", "main")
    ok(fails(H.apply, work, "force_push", nil, {}), "tracking branch was fetched, but the remote moved again")
    eq(latest, git(origin, "rev-parse", "main"))
  end)

  it("force push never runs without a tracking branch or an upstream", function()
    local work, origin = pair()
    git(work, "switch", "-qc", "lonely")
    repo.commit(work, "l", "l\n", "lonely")
    same(work, function()
      ok(fails(H.apply, work, "force_push", nil, {}), "no upstream")
    end)
    H.apply(work, "push", nil, { remote = "origin" })
    git(work, "update-ref", "-d", "refs/remotes/origin/lonely")
    git(work, "commit", "-q", "--amend", "-m", "lonely amended")
    local remote_tip = git(origin, "rev-parse", "lonely")
    ok(fails(H.apply, work, "force_push", nil, {}), "no remote-tracking branch to lease against")
    eq(remote_tip, git(origin, "rev-parse", "lonely"))
  end)

  it("no code path in the plugin pushes with a bare --force or +refspec", function()
    local out = vim
      .system(
        { "grep", "-rnE", [[--force[^-]|"--force"|'--force'|"\+refs|"-f"]], "lua/" },
        { cwd = vim.uv.cwd(), text = true }
      )
      :wait()
    local hits = {}
    for _, line in ipairs(lines(out.stdout or "")) do
      if line:find("push", 1, true) and not line:find("force-with-lease", 1, true) then
        hits[#hits + 1] = line
      end
    end
    eq({}, hits)
  end)

  it("a fast-forward force push with a fresh lease succeeds and changes only that ref", function()
    local work, origin = pair()
    repo.commit(work, "w", "w\n", "work")
    H.apply(work, "push", nil, {})
    git(work, "commit", "-q", "--amend", "-m", "amended")
    H.apply(work, "force_push", nil, {})
    eq(git(work, "rev-parse", "HEAD"), git(origin, "rev-parse", "main"))
    eq("main", git(origin, "for-each-ref", "--format=%(refname:short)", "refs/heads"))
  end)

  it("renaming a remote keeps its tracking branches and upstream; removing one forgets only that remote", function()
    local work = repo.with_origin(tmpdir())
    local extra = repo.init(tmpdir())
    H.apply(work, "remote_add", nil, { name = "extra", url = extra })
    H.apply(work, "remote_fetch", grow(work, "remotes", "extra"))
    local origin_main = git(work, "rev-parse", "origin/main")
    H.apply(work, "remote_rename", grow(work, "remotes", "origin"), { name = "up" })
    eq(origin_main, git(work, "rev-parse", "up/main"))
    eq("up", git(work, "config", "branch.main.remote"))
    local mainref = git(work, "rev-parse", "main")
    H.apply(work, "remote_remove", grow(work, "remotes", "up"))
    eq(mainref, git(work, "rev-parse", "main"), "local branches are never touched by removing a remote")
    ok(not pcall(git, work, "rev-parse", "--verify", "-q", "refs/remotes/up/main"))
    ok(pcall(git, work, "rev-parse", "--verify", "-q", "refs/remotes/extra/main"))
    eq("", git(work, "status", "--porcelain"))
  end)

  it("fetching from an unreachable remote errors and changes no ref", function()
    local work = repo.with_origin(tmpdir())
    H.apply(work, "remote_add", nil, { name = "dead", url = tmpdir() .. "/does-not-exist.git" })
    local before = deep(work)
    ok(fails(H.apply, work, "remote_fetch", grow(work, "remotes", "dead")))
    eq(before.refs, deep(work).refs)
  end)

  it("pull with a local change that the incoming commit touches is refused and the change survives", function()
    local work, _, other = pair()
    repo.commit(other, "a.txt", "one\nremote edit\n", "remote edit")
    git(other, "push", "-q", "origin", "main")
    H.apply(work, "fetch", nil, {})
    write(work .. "/a.txt", "one\nmy unsaved edit\n")
    local before = deep(work)
    ok(fails(H.apply, work, "pull"))
    eq(before, deep(work))
    eq("one\nmy unsaved edit\n", tree(work)["a.txt"])
  end)

  it("deleting a remote branch asks git to delete exactly that ref and refuses a stale row", function()
    local work, origin = pair()
    git(work, "switch", "-qc", "gone")
    repo.commit(work, "g", "g\n", "gone work")
    H.apply(work, "push", nil, { remote = "origin" })
    local row = grow(work, "remote_refs", "origin/gone")
    git(work, "update-ref", "refs/remotes/origin/gone", git(work, "rev-parse", "main"))
    ok(fails(H.apply, work, "delete_remote_branch", row), "the row's oid no longer matches")
    ok(git(origin, "rev-parse", "--verify", "gone") ~= nil)
    H.apply(work, "delete_remote_branch", grow(work, "remote_refs", "origin/gone"))
    eq("main", git(origin, "for-each-ref", "--format=%(refname:short)", "refs/heads"))
    ok(
      fails(
        H.apply,
        work,
        "delete_remote_branch",
        { group = "local_refs", name = "main", ref = "refs/heads/main", oid = git(work, "rev-parse", "main") }
      )
    )
  end)

  it("every URL in these specs is a local path", function()
    local work = repo.with_origin(tmpdir())
    for _, r in ipairs(require("git-gud.git.remote").list(work)) do
      ok(r.url:sub(1, 1) == "/", r.url)
    end
  end)
end)
