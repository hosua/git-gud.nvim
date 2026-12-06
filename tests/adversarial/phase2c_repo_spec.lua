-- Phase 2c: bisect, worktrees and submodules. Disposable repositories only;
-- submodules and worktrees live next to the repo under one temp dir and are
-- cloned from local paths, never from a network. Every refusal compares the
-- whole repository state before and after.
--   nvim --headless -u NONE -l tests/run.lua adversarial
local repo = require "gitrepo"
local S = require "repostate"
local B = require "git-gud.git.bisect"
local W = require "git-gud.git.worktree"
local M = require "git-gud.git.submodule"
local H = require "git-gud.git.home"
local git, write = repo.git, repo.write
local state = S.state

-- git refuses `file://`-style submodule clones from local paths unless told.
vim.env.GIT_CONFIG_COUNT = "1"
vim.env.GIT_CONFIG_KEY_0 = "protocol.file.allow"
vim.env.GIT_CONFIG_VALUE_0 = "always"

local function fails(fn, ...)
  local success, err = pcall(fn, ...)
  return not success, tostring(err)
end

--- c1 .. c8; "bug" appears in f.txt at c5
local function bugged()
  local d = repo.init(tmpdir())
  for i = 2, 8 do
    repo.commit(d, "f.txt", (i >= 5 and "bug\n" or "ok\n") .. "v" .. i .. "\n", "c" .. i)
  end
  return d
end

local function oid(d, subject)
  return git(d, "log", "main", "--format=%H", "--grep=^" .. subject .. "$", "-1")
end

local function is_bad(d)
  return vim.fn.readfile(d .. "/f.txt")[1] == "bug"
end

describe("bisect", function()
  it("finds the first bad commit and returns to the branch", function()
    local d = bugged()
    local before = state(d)
    B.start(d)
    ok(B.state(d), "running")
    B.mark(d, "bad", oid(d, "c8"))
    local r = B.mark(d, "good", oid(d, "first"))
    ok(not r.found)
    local guard = 0
    while not r.found and guard < 10 do
      guard = guard + 1
      r = B.mark(d, is_bad(d) and "bad" or "good", git(d, "rev-parse", "HEAD"))
    end
    ok(r.found, r.out)
    ok(r.out:find(oid(d, "c5"), 1, true), "c5 is the culprit: " .. r.out)
    B.reset(d)
    eq(nil, B.state(d))
    eq(before, state(d), "state restored exactly")
  end)

  it("marks show in the state, skips are remembered", function()
    local d = bugged()
    B.start(d)
    B.mark(d, "bad", oid(d, "c8"))
    B.mark(d, "good", oid(d, "first"))
    local mid = git(d, "rev-parse", "HEAD")
    B.mark(d, "skip", mid)
    local s = B.state(d)
    eq("bad", B.mark_of(s, oid(d, "c8")))
    eq("good", B.mark_of(s, oid(d, "first")))
    eq("skip", B.mark_of(s, mid))
    eq(3, #B.log(d))
    B.reset(d)
  end)

  it("refuses on a dirty tree, with a bad id, with nothing running, while rebasing", function()
    local d = bugged()
    write(d .. "/f.txt", "dirty\n")
    local before = state(d)
    local bad, msg = fails(B.start, d)
    ok(bad and msg:find("local changes", 1, true), msg)
    eq(before, state(d))
    git(d, "checkout", "--", "f.txt")
    ok(fails(B.mark, d, "bad", oid(d, "c8")), "not started")
    ok(fails(B.reset, d), "not started")
    B.start(d)
    ok(fails(B.start, d), "twice")
    ok(fails(B.mark, d, "bad", "--all"))
    ok(fails(B.mark, d, "bad", "deadbeef"))
    ok(fails(B.mark, d, "maybe", oid(d, "c8")))
    B.mark(d, "bad", oid(d, "c8"))
    B.mark(d, "good", oid(d, "first"))
    write(d .. "/f.txt", "edited while bisecting\n")
    local mid = state(d)
    ok(fails(B.mark, d, "good", git(d, "rev-parse", "HEAD")), "dirty mid-bisect")
    ok(fails(B.reset, d), "dirty reset")
    eq(mid, state(d), "nothing moved")
    git(d, "checkout", "--", "f.txt")
    B.reset(d)
  end)

  it("an untracked folder left behind by an older checkout does not block marks or reset", function()
    local d = repo.init(tmpdir())
    repo.commit(d, "f.txt", "ok\n", "c2")
    write(d .. "/libs/x.txt", "x\n")
    git(d, "add", "-A")
    git(d, "commit", "-qm", "adds libs")
    repo.commit(d, "f.txt", "bug\n", "c4")
    repo.commit(d, "f.txt", "bug\nmore\n", "c5")
    B.start(d)
    B.mark(d, "bad", oid(d, "c5"))
    B.mark(d, "good", oid(d, "first"))
    git(d, "checkout", "-q", "--detach", oid(d, "c2"))
    write(d .. "/leftover/y.txt", "y\n")
    B.mark(d, "good", git(d, "rev-parse", "HEAD"))
    B.reset(d)
    eq(nil, B.state(d))
    eq("main", git(d, "branch", "--show-current"))
    ok(vim.uv.fs_stat(d .. "/leftover/y.txt"), "untracked files are never touched")
  end)

  it("refuses to start in the middle of a merge", function()
    local d = bugged()
    git(d, "switch", "-qc", "side", oid(d, "c4"))
    repo.commit(d, "f.txt", "side\n", "s1")
    git(d, "switch", "-q", "main")
    ok(not pcall(git, d, "merge", "side"))
    local before = state(d)
    ok(fails(B.start, d))
    eq(before, state(d))
  end)

  it("shows in Home: marks on Log rows and the header", function()
    local d = bugged()
    B.start(d)
    B.mark(d, "bad", oid(d, "c8"))
    B.mark(d, "good", oid(d, "first"))
    local snap = H.read(d)
    local seen = {}
    for _, r in ipairs(snap.rows.commits) do
      if r.data.oid == oid(d, "c8") then
        seen.bad = r.hint:find("bad", 1, true) and r.hl == "danger"
      elseif r.data.oid == oid(d, "first") then
        seen.good = r.hint:find("good", 1, true) and r.hl == "ok"
      end
    end
    ok(seen.bad and seen.good, vim.inspect(seen))
    ok(snap.header:find("bisect", 1, true), snap.header)
    ok(#snap.rows.bisect >= 2, "the Repo tab lists the marks")
    B.reset(d)
  end)
end)

local function root_with(dir)
  -- the repo lives in <root>/main so siblings are possible
  local root = tmpdir()
  local d = root .. "/main"
  repo.init(d)
  return root, d
end

describe("worktrees", function()
  it("adds a worktree on a new branch, lists it and removes it", function()
    local root, d = root_with()
    local head = git(d, "rev-parse", "HEAD")
    W.add(d, { path = "../wt-one", branch = "feature", base = head })
    local list = W.list(d)
    eq(2, #list)
    ok(list[1].main and list[1].current)
    eq("feature", list[2].branch)
    eq(root .. "/wt-one", list[2].path)
    ok(vim.uv.fs_stat(root .. "/wt-one/a.txt"))
    W.remove(d, list[2].path)
    eq(1, #W.list(d))
    eq(nil, vim.uv.fs_stat(root .. "/wt-one"))
    ok(git(d, "branch", "--list", "feature") ~= "", "the branch stays")
  end)

  it("adds a detached worktree when no branch is given", function()
    local _, d = root_with()
    W.add(d, { path = "../wt-d", base = git(d, "rev-parse", "HEAD") })
    ok(W.list(d)[2].detached)
  end)

  it("refuses removal with changes, untracked files, a lock, the main or current worktree", function()
    local root, d = root_with()
    local head = git(d, "rev-parse", "HEAD")
    W.add(d, { path = "../wt-a", branch = "a", base = head })
    local wt = root .. "/wt-a"
    local before = state(d)
    write(wt .. "/a.txt", "changed\n")
    local bad, msg = fails(W.remove, d, wt)
    ok(bad, "modified file: " .. msg)
    git(wt, "checkout", "--", "a.txt")
    write(wt .. "/new.txt", "x\n")
    ok(fails(W.remove, d, wt), "untracked file")
    vim.fn.delete(wt .. "/new.txt")
    git(d, "worktree", "lock", wt)
    local bad2, msg2 = fails(W.remove, d, wt)
    ok(bad2 and msg2:find("locked", 1, true), msg2)
    git(d, "worktree", "unlock", wt)
    ok(fails(W.remove, d, d), "main")
    ok(fails(W.remove, wt, wt), "current")
    ok(fails(W.remove, d, root .. "/nothing"), "unknown path")
    ok(fails(W.remove, d, ""), "empty")
    ok(fails(W.remove, d, "--force"), "flag-like")
    eq(before, state(d))
    ok(vim.uv.fs_stat(wt), "still there")
  end)

  it("refuses bad paths, names and bases and changes nothing", function()
    local root, d = root_with()
    local head = git(d, "rev-parse", "HEAD")
    local before = state(d)
    for _, case in ipairs {
      { path = "", base = head },
      { path = "inside", base = head },
      { path = "./sub/x", base = head },
      { path = "-x", base = head },
      { path = "has\nnewline", base = head },
      { path = root .. "/main", base = head },
      { path = "../ok-path", branch = "-bad", base = head },
      { path = "../ok-path", branch = "bad name", base = head },
      { path = "../ok-path", branch = "main", base = head },
      { path = "../ok-path", base = "deadbeef" },
      { path = "../ok-path", base = "--detach" },
      { path = "../missing/parent/x", base = head },
    } do
      ok(fails(W.add, d, case), vim.inspect(case))
    end
    eq(before, state(d))
    eq(1, #W.list(d))
  end)

  it("Home lists worktrees as rows", function()
    local root, d = root_with()
    W.add(d, { path = "../wt-h", branch = "h", base = git(d, "rev-parse", "HEAD") })
    local rows = H.read(d).rows.worktrees
    eq(2, #rows)
    eq(root .. "/wt-h", rows[2].data.name)
  end)
end)

local function super()
  local root = tmpdir()
  local sub = root .. "/sub-src"
  repo.init(sub)
  repo.commit(sub, "s.txt", "s\n", "sub2")
  local d = root .. "/super"
  repo.init(d)
  git(d, "submodule", "add", "-q", sub, "libs/sub")
  git(d, "commit", "-qm", "add sub")
  return root, d, sub
end

describe("submodules", function()
  it("lists a submodule with its url, commit and state", function()
    local _, d, sub = super()
    local list = M.list(d)
    eq(1, #list)
    eq("libs/sub", list[1].path)
    eq(sub, list[1].url)
    eq("ok", list[1].state)
    eq(git(d .. "/libs/sub", "rev-parse", "HEAD"), list[1].oid)
  end)

  it("is uninitialized in a fresh clone and update clones it", function()
    local root, d = super()
    git(root, "clone", "-q", d, root .. "/clone")
    local c = root .. "/clone"
    eq("uninitialized", M.list(c)[1].state)
    M.update(c, "libs/sub")
    eq("ok", M.list(c)[1].state)
    ok(vim.uv.fs_stat(c .. "/libs/sub/s.txt"))
  end)

  it("shows a modified state when the checked out commit differs", function()
    local _, d = super()
    repo.commit(d .. "/libs/sub", "s.txt", "s2\n", "sub3")
    eq("modified", M.list(d)[1].state)
  end)

  it("bulk init, update and deinit act on every submodule", function()
    local root, d = super()
    git(root, "clone", "-q", d, root .. "/clone")
    local c = root .. "/clone"
    M.bulk(c, "init")
    M.bulk(c, "update")
    eq("ok", M.list(c)[1].state)
    M.bulk(c, "deinit")
    eq("uninitialized", M.list(c)[1].state)
    M.bulk(c, "recursive")
    eq("ok", M.list(c)[1].state)
    ok(fails(M.bulk, c, "everything"))
  end)

  it("changes a url and keeps .gitmodules and the local config in step", function()
    local root, d = super()
    local other = root .. "/elsewhere"
    repo.init(other)
    M.set_url(d, "libs/sub", other)
    eq(other, git(d, "config", "-f", ".gitmodules", "submodule.libs/sub.url"))
    eq(other, git(d, "config", "submodule.libs/sub.url"))
    ok(fails(M.set_url, d, "libs/sub", "-oProxyCommand=evil"))
    ok(fails(M.set_url, d, "libs/sub", "ext::sh -c touch /tmp/pwned"))
    ok(fails(M.set_url, d, "libs/nope", other))
  end)

  it("adds a submodule and refuses hostile urls and paths", function()
    local root, d = super()
    local lib = root .. "/lib2"
    repo.init(lib)
    local before = state(d)
    for _, case in ipairs {
      { "-evil", "x/y" },
      { "ext::sh -c id", "x/y" },
      { lib, "../out" },
      { lib, "-p" },
      { lib, "/abs" },
      { lib, "libs/sub" },
      { lib, "has\nnl" },
    } do
      ok(fails(M.add, d, case[1], case[2]), vim.inspect(case))
    end
    eq(before, state(d))
    M.add(d, lib, "libs/two")
    eq(2, #M.list(d))
    ok(vim.uv.fs_stat(d .. "/libs/two/a.txt"))
  end)

  it("removes a clean submodule, its entry and its metadata", function()
    local _, d = super()
    local gd = d .. "/.git/modules"
    ok(vim.uv.fs_stat(gd .. "/libs/sub"), "metadata exists")
    M.remove(d, "libs/sub")
    eq(0, #M.list(d))
    eq(nil, vim.uv.fs_stat(d .. "/libs/sub"))
    eq(nil, vim.uv.fs_stat(gd .. "/libs/sub"))
    ok(not git(d, "ls-files", "libs"):find("sub", 1, true))
    ok(
      not (
          vim.uv.fs_stat(d .. "/.gitmodules")
          and table.concat(vim.fn.readfile(d .. "/.gitmodules")):find("libs/sub", 1, true)
        )
    )
  end)

  it("refuses to remove a submodule with changes or with commits no remote has", function()
    local _, d = super()
    local before = state(d)
    write(d .. "/libs/sub/s.txt", "edited\n")
    local bad, msg = fails(M.remove, d, "libs/sub")
    ok(bad and msg:find("local changes", 1, true), msg)
    git(d .. "/libs/sub", "checkout", "--", "s.txt")
    write(d .. "/libs/sub/new.txt", "x\n")
    ok(fails(M.remove, d, "libs/sub"), "untracked file")
    vim.fn.delete(d .. "/libs/sub/new.txt")
    repo.commit(d .. "/libs/sub", "s.txt", "mine\n", "unpushed")
    git(d .. "/libs/sub", "remote", "remove", "origin")
    local bad2, msg2 = fails(M.remove, d, "libs/sub")
    ok(bad2 and msg2:find("no remote", 1, true), msg2)
    ok(vim.uv.fs_stat(d .. "/libs/sub/.git"), "untouched")
    ok(vim.uv.fs_stat(d .. "/.git/modules/libs/sub"), "metadata untouched")
    ok(fails(M.remove, d, "../escape"))
    ok(fails(M.remove, d, "nope"))
    ok(before.index == state(d).index, "index untouched")
  end)

  it("refuses removal when git rm would refuse, and keeps the submodule initialized", function()
    local _, d = super()
    -- a staged change to the gitlink makes `git rm` refuse; deinit must not have run
    repo.commit(d .. "/libs/sub", "s.txt", "next\n", "sub3")
    git(d, "add", "libs/sub")
    local before = state(d)
    ok(fails(M.remove, d, "libs/sub"))
    eq(before, state(d))
    ok(vim.uv.fs_stat(d .. "/libs/sub/.git"))
  end)

  it("Home lists submodules as rows", function()
    local _, d = super()
    local rows = H.read(d).rows.submodules
    eq(1, #rows)
    eq("libs/sub", rows[1].data.name)
  end)
end)
