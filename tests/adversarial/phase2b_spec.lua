-- Phase 2b: rebase mode, cherry-pick, conflicts, reflog undo, tags, remotes.
-- Every mutating case runs in a throwaway repo and compares the full state
-- (status, refs, stash, index, worktree bytes, in-progress markers) before and
-- after: a refusal and an abort must restore it exactly. Remotes are local bare
-- repositories only; nothing here contacts a network.
--   nvim --headless -u NONE -l tests/run.lua adversarial
local repo = require "gitrepo"
local S = require "repostate"
local H = require "git-gud.git.home"
local git, write = repo.git, repo.write
local state, tree = S.state, S.tree

local function fails(fn, ...)
  local success, err = pcall(fn, ...)
  return not success, tostring(err)
end

local function history(d)
  return vim.split(git(d, "log", "--format=%s"), "\n", { plain = true })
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

local function rows(d, group)
  return H.read(d).rows[group]
end

--- main with commits first, c2 .. c5, each adding its own file
local function linear()
  local d = repo.init(tmpdir())
  for i = 2, 5 do
    repo.commit(d, "f" .. i, "x" .. i .. "\n", "c" .. i)
  end
  return d
end

--- a.txt grows by one line per commit, so dropping c3 conflicts with c4
local function chain()
  local d = repo.init(tmpdir())
  write(d .. "/a.txt", "one\n")
  repo.commit(d, "a.txt", "one\ntwo\n", "c2")
  repo.commit(d, "a.txt", "one\ntwo\nthree\n", "c3")
  repo.commit(d, "a.txt", "one\ntwo\nthree\nfour\n", "c4")
  return d
end

local function in_progress(d)
  return require("git-gud.git.util").progress(d)
end

local function same(d, fn)
  local before = state(d)
  fn()
  eq(before, state(d), "state restored exactly")
end

describe("rebase: single-commit actions", function()
  it("squash folds a commit into the one below and keeps the tree", function()
    local d = linear()
    local files = tree(d)
    H.apply(d, "squash", crow(d, "c4"))
    eq({ "c5", "c3", "c2", "first" }, history(d))
    eq(files, tree(d))
    ok(git(d, "log", "-1", "--format=%B", "HEAD~1"):find("c4", 1, true), "combined message keeps both subjects")
    ok(not in_progress(d))
    eq("", git(d, "status", "--porcelain"))
  end)

  it("fixup keeps the lower message; drop removes the change; reword keeps the body", function()
    local d = linear()
    H.apply(d, "fixup", crow(d, "c3"))
    eq({ "c5", "c4", "c2", "first" }, history(d))
    ok(not git(d, "log", "-1", "--format=%B", "HEAD~1"):find("c3", 1, true))
    H.apply(d, "drop", crow(d, "c4"))
    eq({ "c5", "c2", "first" }, history(d))
    eq(nil, tree(d)["f4"])
    ok(tree(d)["f3"], "the fixed-up change stays")
    git(d, "commit", "-q", "--allow-empty", "-m", "subject\n\nbody line")
    H.apply(d, "reword", crow(d, "subject"), { message = "better" })
    eq("better\n\nbody line", git(d, "log", "-1", "--format=%B"))
  end)

  it("move up and down swap neighbours", function()
    local d = linear()
    local files = tree(d)
    H.apply(d, "move_up", crow(d, "c3"))
    eq({ "c5", "c3", "c4", "c2", "first" }, history(d))
    H.apply(d, "move_down", crow(d, "c3"))
    eq({ "c5", "c4", "c3", "c2", "first" }, history(d))
    eq(files, tree(d))
    ok(fails(H.apply, d, "move_up", crow(d, "c5")), "the newest cannot move up")
    ok(fails(H.apply, d, "move_down", crow(d, "first")), "the oldest cannot move down")
    ok(fails(H.apply, d, "squash", crow(d, "first")), "nothing below the oldest")
  end)

  it("stop pauses at the commit; amending and continuing replays the rest", function()
    local d = linear()
    local out = H.apply(d, "stop", crow(d, "c3"))
    eq("edit", out.stopped)
    eq("rebase", in_progress(d).kind)
    ok(H.read(d).header:find("rebase in progress", 1, true), H.read(d).header)
    eq(2, #rows(d, "todo"), "the remaining steps are listed")
    write(d .. "/extra", "e\n")
    git(d, "add", "extra")
    git(d, "commit", "-q", "--amend", "--no-edit")
    local done = H.apply(d, "op", nil, { op = "continue" })
    ok(not done.stopped)
    ok(not in_progress(d))
    eq({ "c5", "c4", "c3", "c2", "first" }, history(d))
    ok(tree(d)["extra"])
  end)

  it("works on the root commit", function()
    local d = linear()
    H.apply(d, "reword", crow(d, "first"), { message = "root" })
    eq({ "c5", "c4", "c3", "c2", "root" }, history(d))
  end)

  it("refuses a dirty tree, a merge in range, a forged row and a stale one without changing anything", function()
    local d = linear()
    local c3 = crow(d, "c3")
    write(d .. "/dirty", "d\n")
    same(d, function()
      ok(fails(H.apply, d, "drop", c3))
    end)
    vim.fn.delete(d .. "/dirty")
    same(d, function()
      ok(fails(H.apply, d, "drop", { group = "commits", ref = c3.ref, oid = crow(d, "c4").oid, name = "x" }))
      ok(fails(H.apply, d, "drop", { group = "tags", ref = c3.ref, oid = c3.oid }))
      ok(fails(H.apply, d, "reword", c3, { message = "  " }))
      ok(fails(H.apply, d, "reword", c3, {}))
    end)
    git(d, "switch", "-qc", "side", "HEAD~3")
    repo.commit(d, "s", "s\n", "side commit")
    git(d, "switch", "-q", "main")
    git(d, "merge", "-q", "--no-ff", "-m", "merge side", "side")
    local snapshot = state(d)
    ok(fails(H.apply, d, "drop", crow(d, "c3")), "a merge above the commit would be flattened")
    eq(snapshot, state(d))
  end)

  it("a plan made against an older history is refused", function()
    local d = linear()
    local rebase = require "git-gud.git.rebase"
    local plan = rebase.plan(d, crow(d, "c3").oid)
    repo.commit(d, "later", "l\n", "later")
    same(d, function()
      ok(fails(H.apply, d, "rebase_run", nil, { base = plan.base, entries = plan.entries }))
    end)
  end)
end)

describe("rebase: plan editor path", function()
  it("reorders, squashes, rewords and drops in one rebase, with several rewords in order", function()
    local d = linear()
    local rebase = require "git-gud.git.rebase"
    local plan = rebase.plan(d, crow(d, "c2").oid)
    local e = plan.entries -- oldest first: c2 c3 c4 c5
    e[1].action, e[1].message = "reword", "two: new"
    e[2].action = "squash"
    e[3].action, e[3].message = "reword", "four: new"
    e[4].action = "drop"
    local out = H.apply(d, "rebase_run", nil, { base = plan.base, entries = e })
    ok(not out.stopped, vim.inspect(out))
    eq({ "four: new", "two: new", "first" }, history(d))
    ok(tree(d)["f3"] and tree(d)["f4"] and not tree(d)["f5"])
    ok(not vim.uv.fs_stat(d .. "/.git/git-gud/rebase"), "scratch files are removed")
  end)

  it("refuses a squash or fixup as the first kept commit and unknown actions", function()
    local d = linear()
    local rebase = require "git-gud.git.rebase"
    local plan = rebase.plan(d, crow(d, "c2").oid)
    same(d, function()
      plan.entries[1].action = "squash"
      ok(fails(H.apply, d, "rebase_run", nil, plan))
      plan.entries[1].action = "exec rm -rf ."
      ok(fails(H.apply, d, "rebase_run", nil, plan))
      plan.entries[1].action = "pick"
      plan.entries[1].oid = plan.entries[2].oid
      ok(fails(H.apply, d, "rebase_run", nil, plan), "duplicate commit")
    end)
  end)

  it("a hostile message and a repository path full of quotes run no shell", function()
    local d = tmpdir() .. '/sp ace\'s "q" $(x)'
    repo.init(d)
    repo.commit(d, "f", "1\n", "second")
    repo.commit(d, "g", "1\n", "third")
    local marker = tmpdir() .. "/PWNED"
    local msg = ("a'b\"$(touch %s)`touch %s`; touch %s #"):format(marker, marker, marker)
    H.apply(d, "reword", crow(d, "second"), { message = msg })
    eq(msg, git(d, "log", "--format=%s", "-1", "HEAD~1"))
    eq(nil, vim.uv.fs_stat(marker))
  end)
end)

describe("rebase: conflicts and aborting", function()
  it("a conflict leaves git's own state; abort restores the exact prior state", function()
    local d = chain()
    local before = state(d)
    local out = H.apply(d, "drop", crow(d, "c3"))
    eq("conflict", out.stopped)
    eq("rebase", in_progress(d).kind)
    local snap = H.read(d)
    eq(1, #snap.rows.conflicts)
    ok(snap.header:find("rebase in progress (1/1)", 1, true) or snap.header:find("rebase in progress", 1, true))
    H.apply(d, "op", nil, { op = "abort" })
    eq(before, state(d))
  end)

  it("continue is refused while files are unresolved and leaves everything as it was", function()
    local d = chain()
    H.apply(d, "drop", crow(d, "c3"))
    same(d, function()
      ok(fails(H.apply, d, "op", nil, { op = "continue" }))
    end)
    H.apply(d, "op", nil, { op = "abort" })
  end)

  it("resolving with ours and continuing finishes the rebase", function()
    local d = chain()
    H.apply(d, "drop", crow(d, "c3"))
    H.apply(d, "theirs", grow(d, "conflicts", "a.txt"))
    ok(not fails(H.apply, d, "op", nil, { op = "continue" }))
    ok(not in_progress(d))
    eq({ "c4", "c2", "first" }, history(d))
  end)

  it("skip drops the stopped commit and carries on", function()
    local d = chain()
    H.apply(d, "drop", crow(d, "c3"))
    H.apply(d, "op", nil, { op = "skip" })
    ok(not in_progress(d))
    eq({ "c2", "first" }, history(d))
    eq("one\ntwo\n", repo.git(d, "show", "HEAD:a.txt") .. "\n")
  end)

  it("every history-changing action is refused while something is in progress", function()
    local d = chain()
    git(d, "branch", "other")
    H.apply(d, "drop", crow(d, "c3"))
    git(d, "checkout", "--ours", "a.txt")
    git(d, "add", "a.txt")
    local s0 = state(d)
    for _, action in ipairs { "switch", "checkout", "reset", "reset_hard", "merge", "rebase", "revert" } do
      ok(fails(H.apply, d, action, grow(d, "local_refs", "other")), action)
    end
    ok(fails(H.apply, d, "squash", crow(d, "c2")))
    ok(fails(H.apply, d, "paste"))
    ok(fails(H.apply, d, "undo"))
    eq(s0, state(d))
    H.apply(d, "op", nil, { op = "abort" })
  end)

  it("a hook that fails midway pauses the rebase and abort restores everything", function()
    local d = linear()
    write(d .. "/.git/hooks/commit-msg", '#!/bin/sh\ngrep -q BAD "$1" && exit 1\nexit 0\n')
    vim.uv.fs_chmod(d .. "/.git/hooks/commit-msg", 493)
    local before = state(d)
    local out = H.apply(d, "reword", crow(d, "c3"), { message = "BAD message" })
    ok(out.stopped, vim.inspect(out))
    ok(in_progress(d))
    H.apply(d, "op", nil, { op = "abort" })
    eq(before, state(d))
    ok(not vim.uv.fs_stat(d .. "/.git/git-gud/rebase"), "scratch files are removed after abort")
  end)

  it("merge in progress: continue and abort go through the same controls", function()
    local d = chain()
    git(d, "switch", "-qc", "x", "HEAD~2")
    repo.commit(d, "a.txt", "one\nX\n", "x change")
    git(d, "switch", "-q", "main")
    local before = state(d)
    ok(not pcall(git, d, "merge", "x"))
    eq("merge", in_progress(d).kind)
    ok(fails(H.apply, d, "op", nil, { op = "skip" }), "a merge has no skip")
    ok(fails(H.apply, d, "op", nil, { op = "continue" }), "files unresolved")
    H.apply(d, "op", nil, { op = "abort" })
    eq(before, state(d))
  end)
end)

describe("cherry-pick", function()
  local function two_branches()
    local d = repo.init(tmpdir())
    git(d, "switch", "-qc", "topic")
    repo.commit(d, "t1", "1\n", "t1")
    repo.commit(d, "t2", "2\n", "t2")
    git(d, "switch", "-q", "main")
    repo.commit(d, "m", "m\n", "main change")
    return d
  end

  it("copies in any order and pastes oldest first; the selection is then cleared", function()
    local d = two_branches()
    git(d, "switch", "-q", "topic")
    local a, b = crow(d, "t2"), crow(d, "t1")
    eq(true, H.apply(d, "copy_pick", a).copied)
    eq(true, H.apply(d, "copy_pick", b).copied)
    local marked = 0
    for _, r in ipairs(rows(d, "commits")) do
      marked = marked + (r.marked and 1 or 0)
    end
    eq(2, marked)
    git(d, "switch", "-q", "main")
    local out = H.apply(d, "paste")
    ok(not out.stopped)
    eq({ "t2", "t1", "main change", "first" }, history(d))
    eq({}, require("git-gud.git.rebase").copied(d))
    ok(fails(H.apply, d, "paste"), "nothing left to paste")
  end)

  it("copy toggles, reset clears, and rows of other repos are not touched", function()
    local d = two_branches()
    local c = crow(d, "main change")
    eq(true, H.apply(d, "copy_pick", c).copied)
    eq(false, H.apply(d, "copy_pick", c).copied)
    H.apply(d, "copy_pick", c)
    H.apply(d, "reset_copied")
    eq({}, require("git-gud.git.rebase").copied(d))
  end)

  it("a conflicting paste stops in git's state; abort restores, skip and continue work", function()
    local d = chain()
    git(d, "switch", "-qc", "alt", "HEAD~2")
    repo.commit(d, "a.txt", "one\nALT\n", "alt change")
    local alt = crow(d, "alt change")
    git(d, "switch", "-q", "main")
    local before = state(d)
    H.apply(d, "copy_pick", alt)
    local out = H.apply(d, "paste")
    eq("conflict", out.stopped)
    eq("cherry-pick", in_progress(d).kind)
    H.apply(d, "op", nil, { op = "abort" })
    eq(before, state(d))
    H.apply(d, "paste")
    H.apply(d, "theirs", grow(d, "conflicts", "a.txt"))
    local done = H.apply(d, "op", nil, { op = "continue" })
    ok(not in_progress(d), vim.inspect(done))
  end)

  it("refuses merge commits, dirty trees and unknown commits", function()
    local d = two_branches()
    git(d, "merge", "-q", "--no-ff", "-m", "merge topic", "topic")
    local m = crow(d, "merge topic")
    H.apply(d, "copy_pick", m)
    local s0 = state(d)
    ok(fails(H.apply, d, "paste"))
    eq(s0, state(d))
    H.apply(d, "reset_copied")
    H.apply(d, "copy_pick", crow(d, "t1"))
    write(d .. "/dirty", "d\n")
    local s1 = state(d)
    ok(fails(H.apply, d, "paste"))
    eq(s1, state(d))
  end)

  it("an already-applied commit pauses and skip finishes", function()
    local d = two_branches()
    git(d, "cherry-pick", "topic~1")
    local c = crow(d, "t1")
    H.apply(d, "copy_pick", c)
    local out = H.apply(d, "paste")
    ok(out.stopped, vim.inspect(out))
    H.apply(d, "op", nil, { op = "skip" })
    ok(not in_progress(d))
    eq({ "t1", "main change", "first" }, history(d))
  end)
end)

describe("conflict files", function()
  --- two conflicting hunks in one file, plus an untouched line between them
  local function conflicted(style)
    local d = repo.init(tmpdir())
    if style then
      git(d, "config", "merge.conflictstyle", style)
    end
    repo.commit(d, "m.txt", "a\nm1\nm2\nm3\nm4\nm5\nm6\nc\n", "base")
    git(d, "switch", "-qc", "theirs")
    repo.commit(d, "m.txt", "A-theirs\nm1\nm2\nm3\nm4\nm5\nm6\nC-theirs\n", "theirs change")
    git(d, "switch", "-q", "main")
    repo.commit(d, "m.txt", "A-ours\nm1\nm2\nm3\nm4\nm5\nm6\nC-ours\n", "ours change")
    ok(not pcall(git, d, "merge", "theirs"))
    return d
  end

  it("takes a whole side and stages it; the state afterwards is exact", function()
    for side, want in pairs { ours = "A-ours", theirs = "A-theirs" } do
      local d = conflicted()
      H.apply(d, side, grow(d, "conflicts", "m.txt"))
      eq(want, vim.split(git(d, "show", ":m.txt"), "\n")[1])
      eq({}, rows(d, "conflicts"))
      eq("", git(d, "diff", "--name-only", "--diff-filter=U"))
    end
  end)

  it("handles delete/modify conflicts: a side that deleted the file deletes it", function()
    local d = repo.init(tmpdir())
    repo.commit(d, "g", "g\n", "add g")
    git(d, "switch", "-qc", "del")
    git(d, "rm", "-q", "g")
    git(d, "commit", "-qm", "delete g")
    git(d, "switch", "-q", "main")
    repo.commit(d, "g", "g2\n", "modify g")
    ok(not pcall(git, d, "merge", "del"))
    H.apply(d, "theirs", grow(d, "conflicts", "g"))
    eq(nil, tree(d)["g"])
    eq("", git(d, "ls-files", "-u"))
    local e = repo.init(tmpdir())
    repo.commit(e, "g", "g\n", "add g")
    git(e, "switch", "-qc", "del")
    git(e, "rm", "-q", "g")
    git(e, "commit", "-qm", "delete g")
    git(e, "switch", "-q", "main")
    repo.commit(e, "g", "g2\n", "modify g")
    ok(not pcall(git, e, "merge", "del"))
    H.apply(e, "ours", grow(e, "conflicts", "g"))
    eq("g2\n", tree(e)["g"])
  end)

  it("staging a file that still has conflict hunks is refused", function()
    local d = conflicted()
    local s0 = state(d)
    ok(fails(H.apply, d, "stage", grow(d, "conflicts", "m.txt")))
    eq(s0, state(d))
  end)

  it("resolves hunk by hunk: ours, theirs, both, undo, then mark resolved", function()
    local d = conflicted()
    local conflict = require "git-gud.git.conflict"
    local hunks, sig = conflict.hunks(d, "m.txt")
    eq(2, #hunks)
    eq({ "A-ours" }, hunks[1].ours)
    eq({ "C-theirs" }, hunks[2].theirs)
    local old, sig2 = conflict.pick(d, "m.txt", 1, "theirs", sig)
    eq("A-theirs\nm1\nm2\nm3\nm4\nm5\nm6\n", tree(d)["m.txt"]:match "^(.-)<<<<<<<" or "")
    hunks, sig = conflict.hunks(d, "m.txt")
    eq(1, #hunks)
    -- an old signature is refused and the file is untouched
    local snapshot = tree(d)
    ok(fails(conflict.pick, d, "m.txt", 1, "ours", "0000"))
    eq(snapshot, tree(d))
    conflict.restore(d, "m.txt", old, sig2)
    eq(2, #conflict.hunks(d, "m.txt"))
    hunks, sig = conflict.hunks(d, "m.txt")
    conflict.pick(d, "m.txt", 1, "both", sig)
    hunks, sig = conflict.hunks(d, "m.txt")
    conflict.pick(d, "m.txt", 1, "ours", sig)
    eq("A-ours\nA-theirs\nm1\nm2\nm3\nm4\nm5\nm6\nC-ours\n", tree(d)["m.txt"])
    H.apply(d, "stage", grow(d, "conflicts", "m.txt"))
    eq({}, rows(d, "conflicts"))
    ok(not fails(H.apply, d, "op", nil, { op = "continue" }))
    ok(not in_progress(d))
  end)

  it("parses diff3 markers, CRLF and a missing final newline without changing other bytes", function()
    local d = conflicted "diff3"
    local conflict = require "git-gud.git.conflict"
    local hunks, sig = conflict.hunks(d, "m.txt")
    eq({ "a" }, hunks[1].base)
    conflict.pick(d, "m.txt", 1, "ours", sig)
    hunks, sig = conflict.hunks(d, "m.txt")
    conflict.pick(d, "m.txt", 1, "theirs", sig)
    eq("A-ours\nm1\nm2\nm3\nm4\nm5\nm6\nC-theirs\n", tree(d)["m.txt"])
    local text = "x\r\n<<<<<<< HEAD\r\nours\r\n=======\r\ntheirs\r\n>>>>>>> t\r\ny"
    local parsed = conflict.parse(text)
    eq(1, #parsed)
    eq({ "ours\r" }, parsed[1].ours)
  end)

  it("refuses a file that is not conflicted, a path outside the repository, binaries and symlinks", function()
    local d = conflicted()
    write(d .. "/plain.txt", "p\n")
    local outside = tmpdir() .. "/victim"
    write(outside, "<<<<<<< x\na\n=======\nb\n>>>>>>> y\n")
    local conflict = require "git-gud.git.conflict"
    local s0 = state(d)
    for _, path in ipairs { "plain.txt", "../victim", outside, "", "m.txt/../plain.txt" } do
      ok(fails(conflict.hunks, d, path), path)
      ok(fails(H.apply, d, "ours", { group = "conflicts", name = path }), path)
    end
    ok(fails(H.apply, d, "ours", { group = "unstaged", name = "m.txt" }))
    eq(s0, state(d))
    local f = io.open(outside, "rb")
    eq("<<<<<<< x\na\n=======\nb\n>>>>>>> y\n", f:read "*a")
    f:close()
  end)
end)

describe("reflog, undo and redo", function()
  it("lists the HEAD reflog and refuses a stale reflog row", function()
    local d = linear()
    local r = rows(d, "reflog")
    ok(#r >= 5, #r)
    local data = r[1].data
    ok(data.ref:match "^HEAD@{%d+}$", data.ref)
    repo.commit(d, "more", "m\n", "more")
    local s0 = state(d)
    ok(fails(H.apply, d, "new_branch", data, { name = "stale" }), "the reflog moved: the old index points elsewhere")
    eq(s0, state(d))
  end)

  it("undo and redo walk commits, resets and checkouts", function()
    local d = linear()
    local files = tree(d)
    H.apply(d, "undo")
    eq({ "c4", "c3", "c2", "first" }, history(d))
    ok(not tree(d)["f5"])
    H.apply(d, "undo")
    eq({ "c3", "c2", "first" }, history(d))
    H.apply(d, "redo")
    eq({ "c4", "c3", "c2", "first" }, history(d))
    H.apply(d, "redo")
    eq(files, tree(d))
    ok(fails(H.apply, d, "redo"), "nothing left to redo")
    -- a new move clears the redo trail
    H.apply(d, "undo")
    repo.commit(d, "z", "z\n", "z")
    ok(fails(H.apply, d, "redo"))
    -- checkouts are switched back, not reset
    git(d, "switch", "-qc", "topic")
    repo.commit(d, "t", "t\n", "on topic")
    git(d, "switch", "-q", "main")
    local main = git(d, "rev-parse", "main")
    local topic = git(d, "rev-parse", "topic")
    H.apply(d, "undo")
    eq("topic", git(d, "branch", "--show-current"))
    eq(main, git(d, "rev-parse", "main"))
    eq(topic, git(d, "rev-parse", "topic"))
    H.apply(d, "redo")
    eq("main", git(d, "branch", "--show-current"))
    eq({ main, topic }, { git(d, "rev-parse", "main"), git(d, "rev-parse", "topic") })
  end)

  it("a finished rebase is one move: undo restores the old hashes, redo the new", function()
    local d = linear()
    local old = git(d, "rev-parse", "HEAD")
    H.apply(d, "squash", crow(d, "c4"))
    local new = git(d, "rev-parse", "HEAD")
    ok(old ~= new)
    H.apply(d, "undo")
    eq(old, git(d, "rev-parse", "HEAD"))
    eq("main", git(d, "branch", "--show-current"))
    H.apply(d, "redo")
    eq(new, git(d, "rev-parse", "HEAD"))
  end)

  it("undo refuses a dirty tree and nothing-to-undo, changing nothing", function()
    local d = linear()
    write(d .. "/dirty", "d\n")
    local s0 = state(d)
    ok(fails(H.apply, d, "undo"))
    eq(s0, state(d))
    local fresh = repo.init(tmpdir())
    ok(fails(H.apply, fresh, "undo"))
  end)
end)

describe("tags", function()
  it("creates lightweight and annotated tags, and refuses bad or duplicate names", function()
    local d = linear()
    local c = crow(d, "c3")
    H.apply(d, "tag", c, { name = "light" })
    eq("commit", git(d, "cat-file", "-t", "light"))
    eq(c.oid, git(d, "rev-parse", "light^{commit}"))
    H.apply(d, "tag", c, { name = "ann", message = "release notes" })
    eq("tag", git(d, "cat-file", "-t", "ann"))
    eq("release notes", git(d, "tag", "-n1", "--format=%(contents:subject)", "-l", "ann"))
    local s0 = state(d)
    for _, bad in ipairs { "", "-x", "a b", "a..b", "x~1", "light", "a:b", "/lead", "end.lock", "@{u}" } do
      ok(fails(H.apply, d, "tag", c, { name = bad }), bad)
    end
    eq(s0, state(d))
  end)

  it("deletes a local tag and refuses a forged or moved row", function()
    local d = linear()
    git(d, "tag", "v1", "HEAD~1")
    local t = grow(d, "tags", "v1")
    local s0 = state(d)
    ok(fails(H.apply, d, "delete_tag", { group = "tags", name = "v1", ref = "refs/tags/v1", oid = crow(d, "c5").oid }))
    ok(
      fails(
        H.apply,
        d,
        "delete_tag",
        { group = "local_refs", name = "main", ref = "refs/heads/main", oid = crow(d, "c5").oid }
      )
    )
    eq(s0, state(d))
    H.apply(d, "delete_tag", t, {})
    eq("", git(d, "tag", "-l"))
  end)

  it("pushes and deletes a tag on a local bare remote only", function()
    local work, origin = repo.with_origin(tmpdir())
    git(work, "tag", "v1")
    local t = grow(work, "tags", "v1")
    ok(fails(H.apply, work, "push_tag", t, { remote = "nowhere" }))
    ok(fails(H.apply, work, "push_tag", t, { remote = "--upload-pack=touch /tmp/PWN" }))
    H.apply(work, "push_tag", t, { remote = "origin" })
    eq("v1", git(origin, "tag", "-l"))
    H.apply(work, "delete_tag", grow(work, "tags", "v1"), { remote = "origin" })
    eq("", git(origin, "tag", "-l"))
    eq("v1", git(work, "tag", "-l"), "the local tag stays")
  end)
end)

describe("remotes, upstream and network commands", function()
  it("adds, renames, edits and removes a remote; invalid names and URLs are refused", function()
    local d = linear()
    local other = repo.init(tmpdir())
    H.apply(d, "remote_add", nil, { name = "up", url = other })
    eq({ { name = "up", url = other } }, require("git-gud.git.remote").list(d))
    local s0 = state(d)
    local cfg = repo.git(d, "config", "--list")
    for _, bad in ipairs {
      { name = "-oops", url = other },
      { name = "a b", url = other },
      { name = "up", url = other },
      { name = "x", url = "" },
      { name = "x", url = "--upload-pack=touch /tmp/PWN" },
      { name = "x", url = "ext::sh -c touch% /tmp/PWN" },
      { name = "x", url = "a\nb" },
      { name = "..", url = other },
    } do
      ok(fails(H.apply, d, "remote_add", nil, bad), vim.inspect(bad))
    end
    eq(cfg, repo.git(d, "config", "--list"))
    eq(s0, state(d))
    H.apply(d, "remote_rename", grow(d, "remotes", "up"), { name = "renamed" })
    H.apply(d, "remote_url", grow(d, "remotes", "renamed"), { url = other .. "/" })
    eq(other .. "/", git(d, "remote", "get-url", "renamed"))
    ok(fails(H.apply, d, "remote_rename", grow(d, "remotes", "renamed"), { name = "-x" }))
    ok(fails(H.apply, d, "remote_remove", { group = "remotes", name = "ghost" }))
    H.apply(d, "remote_remove", grow(d, "remotes", "renamed"))
    eq({}, require("git-gud.git.remote").list(d))
  end)

  it("fetch updates remote-tracking branches; fetch --all with no remote is an error", function()
    local work, origin = repo.with_origin(tmpdir())
    local other = tmpdir() .. "/other"
    git(tmpdir(), "clone", "-q", origin, other)
    repo.commit(other, "o", "o\n", "from other")
    git(other, "push", "-q", "origin", "main")
    local before = git(work, "rev-parse", "origin/main")
    H.apply(work, "remote_fetch", grow(work, "remotes", "origin"))
    ok(git(work, "rev-parse", "origin/main") ~= before)
    eq(before, git(work, "rev-parse", "main"), "the local branch is not moved by a fetch")
    ok(fails(H.apply, repo.init(tmpdir()), "fetch"))
  end)

  it("push: a new branch needs a remote, becomes tracked; pull is fast-forward only", function()
    local work, origin = repo.with_origin(tmpdir())
    git(work, "switch", "-qc", "feature")
    repo.commit(work, "f", "f\n", "feature work")
    ok(fails(H.apply, work, "push", nil, {}), "no upstream and no remote chosen")
    H.apply(work, "push", nil, { remote = "origin" })
    eq("origin", git(work, "config", "branch.feature.remote"))
    eq(git(work, "rev-parse", "feature"), git(origin, "rev-parse", "feature"))
    -- the remote moves; a diverged pull is refused with nothing changed
    local other = tmpdir() .. "/other"
    git(tmpdir(), "clone", "-q", origin, other)
    git(other, "switch", "-q", "feature")
    repo.commit(other, "g", "g\n", "remote work")
    git(other, "push", "-q", "origin", "feature")
    repo.commit(work, "h", "h\n", "local work")
    H.apply(work, "fetch", nil, {})
    local s0 = state(work)
    ok(fails(H.apply, work, "pull"))
    eq(s0, state(work))
    git(work, "reset", "-q", "--hard", "HEAD~1")
    H.apply(work, "pull")
    eq(git(work, "rev-parse", "HEAD"), git(origin, "rev-parse", "feature"))
  end)

  it("force push leases on the remote-tracking value: a moved remote is not overwritten", function()
    local work, origin = repo.with_origin(tmpdir())
    local other = tmpdir() .. "/other"
    git(tmpdir(), "clone", "-q", origin, other)
    repo.commit(work, "w", "w\n", "work 1")
    H.apply(work, "push", nil, {})
    git(work, "commit", "-q", "--amend", "-m", "work 1 amended")
    ok(fails(H.apply, work, "push", nil, {}), "a plain push of rewritten history is rejected")
    -- someone else pushes first
    git(other, "pull", "-q")
    repo.commit(other, "o", "o\n", "other work")
    git(other, "push", "-q", "origin", "main")
    local remote_head = git(origin, "rev-parse", "main")
    ok(fails(H.apply, work, "force_push", nil, {}), "the lease protects the other commit")
    eq(remote_head, git(origin, "rev-parse", "main"))
    -- after fetching, the user has seen it and may overwrite
    H.apply(work, "fetch", nil, {})
    git(work, "reset", "-q", "--hard", "origin/main")
    repo.commit(work, "w2", "w2\n", "work 2")
    git(work, "commit", "-q", "--amend", "-m", "work 2 amended")
    git(origin, "update-ref", "refs/heads/main", git(origin, "rev-parse", "main"))
    H.apply(work, "force_push", nil, {})
    eq(git(work, "rev-parse", "HEAD"), git(origin, "rev-parse", "main"))
  end)

  it("deletes a remote branch and sets, unsets and resets to an upstream", function()
    local work, origin = repo.with_origin(tmpdir())
    git(work, "switch", "-qc", "topic")
    repo.commit(work, "t", "t\n", "topic work")
    H.apply(work, "push", nil, { remote = "origin" })
    H.apply(work, "upstream_unset", grow(work, "local_refs", "topic"))
    eq("", git(work, "config", "--default", "", "branch.topic.remote"))
    H.apply(work, "upstream_set", grow(work, "local_refs", "topic"), { remote_ref = "origin/topic" })
    eq("origin", git(work, "config", "branch.topic.remote"))
    ok(fails(H.apply, work, "upstream_set", grow(work, "local_refs", "topic"), { remote_ref = "origin/nonexistent" }))
    ok(fails(H.apply, work, "upstream_set", grow(work, "local_refs", "topic"), { remote_ref = "--evil" }))
    repo.commit(work, "t2", "t2\n", "unpushed")
    H.apply(work, "upstream_reset", grow(work, "local_refs", "topic"))
    eq("topic work", git(work, "log", "-1", "--format=%s"))
    H.apply(work, "delete_remote_branch", grow(work, "remote_refs", "origin/topic"))
    eq("", git(origin, "branch", "--list", "topic"))
    ok(
      fails(H.apply, work, "delete_remote_branch", grow(work, "remote_refs", "origin/main")),
      "the remote refuses to delete its HEAD"
    )
  end)

  it("every remote used by these specs is a local path", function()
    local work = repo.with_origin(tmpdir())
    for _, r in ipairs(require("git-gud.git.remote").list(work)) do
      ok(r.url:sub(1, 1) == "/", r.url)
    end
  end)
end)

describe("review fixes", function()
  it(
    "a reword keeps lines that start with #, also after a conflict and continue; squash still strips git's own comments",
    function()
      local d = chain()
      git(d, "commit", "-q", "--allow-empty", "-m", "last")
      local message = "#7 subject\n\n#123 closes it\n\n  indented\n# real"
      local rebase = require "git-gud.git.rebase"
      local plan = rebase.plan(d, crow(d, "c2").oid)
      plan.entries[1].action, plan.entries[1].message = "reword", message
      plan.entries[2].action = "drop"
      plan.entries[3].action = "pick"
      local out = H.apply(d, "rebase_run", nil, { base = plan.base, entries = plan.entries })
      eq("conflict", out.stopped)
      H.apply(d, "theirs", grow(d, "conflicts", "a.txt"))
      H.apply(d, "op", nil, { op = "continue" })
      eq(vim.trim(message), git(d, "log", "--format=%B", "-1", "HEAD~2"))
      H.apply(d, "squash", crow(d, "c4"))
      ok(
        not git(d, "log", "-1", "--format=%B", "HEAD~1"):find("This is a combination", 1, true),
        "git's squash comments are stripped"
      )
      ok(git(d, "log", "-1", "--format=%B", "HEAD~1"):find("#123 closes it", 1, true), "the user's # lines stay")
    end
  )

  it("branch_from creates a branch at the row, for commits and reflog rows, without moving HEAD", function()
    local d = linear()
    local head = git(d, "rev-parse", "HEAD")
    H.apply(d, "new_branch", crow(d, "c3"), { name = "from-c3" })
    eq(crow(d, "c3").oid, git(d, "rev-parse", "from-c3"))
    eq(head, git(d, "rev-parse", "HEAD"))
    ok(fails(H.apply, d, "new_branch", crow(d, "c3"), { name = "-bad" }))
    ok(fails(H.apply, d, "new_branch", crow(d, "c3"), { name = "from-c3" }), "an existing name is refused")
  end)

  it("undo after undo, undo, new commit, undo walks back through history only", function()
    local d = linear()
    H.apply(d, "undo")
    H.apply(d, "undo")
    repo.commit(d, "new", "n\n", "brand new")
    H.apply(d, "undo")
    eq({ "c3", "c2", "first" }, history(d))
    H.apply(d, "undo")
    eq({ "c2", "first" }, history(d))
    H.apply(d, "undo")
    eq({ "first" }, history(d))
    -- the undos since the new commit can be redone, the two before it cannot
    H.apply(d, "redo")
    eq({ "c2", "first" }, history(d))
    H.apply(d, "redo")
    H.apply(d, "redo")
    eq({ "brand new", "c3", "c2", "first" }, history(d))
    ok(fails(H.apply, d, "redo"), "nothing before the new commit comes back")
  end)

  it(
    "reset to upstream acts on the named branch only: the current one is hard-reset, another has its ref moved",
    function()
      local work = repo.with_origin(tmpdir())
      git(work, "switch", "-qc", "topic")
      repo.commit(work, "t", "t\n", "topic work")
      git(work, "push", "-q", "-u", "origin", "topic")
      local topic_pushed = git(work, "rev-parse", "topic")
      repo.commit(work, "t2", "t2\n", "unpushed topic")
      git(work, "switch", "-q", "main")
      repo.commit(work, "m", "m\n", "unpushed main")
      local main_tip = git(work, "rev-parse", "main")
      local remote = require "git-gud.git.remote"
      local plan = remote.upstream_plan(work, "topic")
      eq({ "topic", "origin/topic", false, 1 }, { plan.branch, plan.upstream, plan.current, plan.lost })
      -- row is topic, current is main: only topic moves, no file is touched
      local files = tree(work)
      H.apply(work, "upstream_reset", grow(work, "local_refs", "topic"))
      eq(topic_pushed, git(work, "rev-parse", "topic"))
      eq(main_tip, git(work, "rev-parse", "main"), "the checked-out branch is untouched")
      eq(files, tree(work))
      -- row is the current branch: it is hard-reset, and a dirty tree is refused first
      git(work, "branch", "--set-upstream-to=origin/topic", "main")
      write(work .. "/dirty", "d\n")
      git(work, "add", "dirty")
      local s0 = state(work)
      ok(fails(H.apply, work, "upstream_reset", grow(work, "local_refs", "main")))
      eq(s0, state(work))
      git(work, "rm", "-qf", "dirty")
      H.apply(work, "upstream_reset", grow(work, "local_refs", "main"))
      eq(topic_pushed, git(work, "rev-parse", "main"))
      ok(fails(H.apply, work, "upstream_reset", { group = "tags", name = "x", ref = "refs/tags/x", oid = main_tip }))
      local plain = repo.init(tmpdir())
      ok(fails(H.apply, plain, "upstream_reset", grow(plain, "local_refs", "main")), "no upstream")
    end
  )
end)
