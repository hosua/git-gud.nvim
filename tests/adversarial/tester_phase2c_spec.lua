-- Tester, phase 2c (PR #7). Written from the spec (git-gud.md, git-gud-lazygit-parity.md) and
-- the module contracts, not from the builder's specs. Every refusal compares the WHOLE
-- repository: refs, reflogs, index, worktree bytes, stash, .git in-progress files, worktree
-- list, submodule state and the top level of .git (no leftover temp index).
--   nvim --headless -u NONE -l tests/run.lua adversarial tester_phase2c
local repo = require "gitrepo"
local S = require "repostate"
local P = require "git-gud.git.patch"
local B = require "git-gud.git.bisect"
local W = require "git-gud.git.worktree"
local M = require "git-gud.git.submodule"
local C = require "git-gud.git.custom"
local H = require "git-gud.git.home"
local git, write = repo.git, repo.write

-- git refuses file:// submodule clones from local paths unless told.
vim.env.GIT_CONFIG_COUNT = "1"
vim.env.GIT_CONFIG_KEY_0 = "protocol.file.allow"
vim.env.GIT_CONFIG_VALUE_0 = "always"

local function fails(fn, ...)
  local success, err = pcall(fn, ...)
  return not success, tostring(err)
end

local function gitfiles(d)
  local names = {}
  for name in vim.fs.dir(d .. "/.git") do
    names[#names + 1] = name
  end
  table.sort(names)
  return names
end

--- The whole repository, as far as a user could notice a change.
local function snap(d)
  local s = S.state(d)
  s.reflog = S.try(d, "reflog", "show", "--all", "--format=%H %gd %gs").stdout
  s.worktrees = S.try(d, "worktree", "list", "--porcelain").stdout
  s.submodules = S.try(d, "submodule", "status").stdout
  s.gitfiles = gitfiles(d)
  s.config = table.concat(vim.fn.readfile(d .. "/.git/config"), "\n")
  s.tags = S.try(d, "tag", "-l").stdout
  return s
end

local function oid(d, subject)
  return git(d, "log", "--format=%H", "--grep=^" .. subject .. "$", "-1")
end

local function subjects(d)
  return vim.split(git(d, "log", "--format=%s"), "\n", { plain = true })
end

local function tree(d, rev)
  return git(d, "rev-parse", (rev or "HEAD") .. "^{tree}")
end

local function with_env(env, fn)
  local saved = {}
  for k, v in pairs(env) do
    saved[k] = vim.env[k]
    vim.env[k] = v
  end
  local success, err = pcall(fn)
  for k in pairs(env) do
    vim.env[k] = saved[k]
  end
  assert(success, err)
end

--- picks for every changed line of one hunk
local function hunk_picks(f, hi)
  local picks = {}
  for li, l in ipairs(f.hunks[hi].lines) do
    if l.k == "+" or l.k == "-" then
      picks[#picks + 1] = { hi, li }
    end
  end
  return picks
end

local function names(list)
  return vim.tbl_map(function(f)
    return f.path
  end, list)
end

--- c1 a.txt; c2 b.txt (12 lines); c3 "target" edits b.txt twice, adds t.txt (unicode author,
--- odd time zone, three-paragraph message); c4 edits b.txt line 6, adds exe.sh (755) and a
--- symlink; c5 appends to a.txt
local function hist()
  local d = repo.init(tmpdir())
  repo.commit(d, "b.txt", "l1\nl2\nl3\nl4\nl5\nl6\nl7\nl8\nl9\nl10\nl11\nl12\n", "base")
  write(d .. "/b.txt", "l1\nL2\nl3\nl4\nl5\nl6\nl7\nl8\nl9\nl10\nl11\nL12\n")
  write(d .. "/t.txt", "t1\nt2\n")
  git(d, "add", "-A")
  with_env({
    GIT_AUTHOR_NAME = "Zoë Ünï",
    GIT_AUTHOR_EMAIL = "zoe@example.org",
    GIT_AUTHOR_DATE = "2020-01-02T03:04:05+0530",
  }, function()
    git(d, "commit", "-q", "-m", "target", "-m", "second paragraph\nwith two lines", "-m", "Co-authored-by: X <x@y.z>")
  end)
  write(d .. "/b.txt", "l1\nL2\nl3\nl4\nl5\nM6\nl7\nl8\nl9\nl10\nl11\nL12\n")
  write(d .. "/exe.sh", "#!/bin/sh\necho hi\n")
  vim.uv.fs_chmod(d .. "/exe.sh", tonumber("755", 8))
  vim.uv.fs_symlink("a.txt", d .. "/lnk")
  git(d, "add", "-A")
  git(d, "commit", "-q", "-m", "later1")
  repo.commit(d, "a.txt", "one\ntwo\n", "later2")
  return d
end

--- build "the L2 change" of b.txt in the target commit
local function pick_l2(d)
  local c = oid(d, "target")
  local f = P.file(d, c, "b.txt")
  P.toggle_lines(d, c, "b.txt", hunk_picks(f, 1))
  return c
end

local function lstree(d, rev)
  return git(d, "ls-tree", "-r", rev)
end

-- Entries of an ls-tree listing, minus the given paths.
local function lstree_without(d, rev, skip)
  local out = {}
  for _, line in ipairs(vim.split(lstree(d, rev), "\n", { plain = true })) do
    local path = line:match "\t(.*)$"
    if not vim.tbl_contains(skip, path) then
      out[#out + 1] = line
    end
  end
  return out
end

describe("tester: patch bytes and hostile names", function()
  it("file names with spaces, quotes, newlines, a leading dash, globs and unicode survive reverse + forward", function()
    local d = repo.init(tmpdir())
    local hostile =
      { "sp ace.txt", "-dash.txt", 'q"uote.txt', "nl\nname.txt", "*", "üñï.txt", ":(top)x.txt", "back\\slash.txt" }
    for i, n in ipairs(hostile) do
      write(d .. "/" .. n, "body " .. i .. "\n")
    end
    git(d, "add", "-A")
    git(d, "commit", "-q", "-m", "hostile names")
    local c = git(d, "rev-parse", "HEAD")
    local files = names(P.files(d, c))
    table.sort(files)
    local want = vim.deepcopy(hostile)
    table.sort(want)
    eq(want, files)
    P.toggle_all(d, c)
    local before = S.tree(d)
    P.apply(d, { reverse = true })
    for _, n in ipairs(hostile) do
      ok(not vim.uv.fs_stat(d .. "/" .. n), "reverse removed " .. vim.inspect(n))
    end
    ok(vim.uv.fs_stat(d .. "/a.txt"), "a.txt untouched")
    P.apply(d, {})
    eq(before, S.tree(d), "forward restores every byte")
    -- single-file selection of a literal-magic name must only match that file
    P.reset(d)
    P.toggle_file(d, c, "*")
    local text = P.build(d)
    ok(text:find("body 5", 1, true) and not text:find("body 1", 1, true), "only the file named *")
  end)

  it("no-EOL file: picking every line reverses to the exact old bytes (no stray newline)", function()
    local d = repo.init(tmpdir())
    repo.commit(d, "n.txt", "x\ny", "noeol1")
    repo.commit(d, "n.txt", "x\ny\nz", "noeol2")
    local c = git(d, "rev-parse", "HEAD")
    local f = P.file(d, c, "n.txt")
    local all = {}
    for hi = 1, #f.hunks do
      vim.list_extend(all, hunk_picks(f, hi))
    end
    P.toggle_lines(d, c, "n.txt", all)
    P.apply(d, { reverse = true })
    local fh = io.open(d .. "/n.txt", "rb")
    eq("x\ny", fh:read "*a")
    fh:close()
  end)

  it("no-EOL file: a single picked line never corrupts the file or leaves a half-applied state", function()
    local d = repo.init(tmpdir())
    repo.commit(d, "n.txt", "x\ny", "noeol1")
    repo.commit(d, "n.txt", "x\ny\nz", "noeol2")
    local c = git(d, "rev-parse", "HEAD")
    local f = P.file(d, c, "n.txt")
    local plus_z
    for li, l in ipairs(f.hunks[1].lines) do
      if l.k == "+" and l.t == "z" then
        plus_z = li
      end
    end
    ok(plus_z, "the diff has a +z line")
    P.toggle_lines(d, c, "n.txt", { { 1, plus_z } })
    local before = snap(d)
    local failed = fails(P.apply, d, { reverse = true })
    local fh = io.open(d .. "/n.txt", "rb")
    local bytes = fh:read "*a"
    fh:close()
    if failed then
      eq(before, snap(d), "refused: nothing changed")
    else
      ok(bytes == "x\ny" or bytes == "x\ny\n", "applied, and the result is a plausible file: " .. vim.inspect(bytes))
    end
  end)

  it("CRLF files keep their carriage returns through a single-line reverse", function()
    local d = repo.init(tmpdir())
    local old = "a\r\nb\r\nc\r\nd\r\ne\r\nf\r\ng\r\nh\r\ni\r\nj\r\nk\r\nl\r\n"
    repo.commit(d, "w.txt", old, "crlf1")
    repo.commit(d, "w.txt", (old:gsub("b", "B"):gsub("l", "L")), "crlf2")
    local c = git(d, "rev-parse", "HEAD")
    local f = P.file(d, c, "w.txt")
    local picks = {}
    for li, l in ipairs(f.hunks[1].lines) do
      if (l.k == "+" or l.k == "-") and l.t:lower():sub(1, 1) == "b" then
        picks[#picks + 1] = { 1, li }
      end
    end
    eq(2, #picks)
    P.toggle_lines(d, c, "w.txt", picks)
    P.apply(d, { reverse = true })
    local fh = io.open(d .. "/w.txt", "rb")
    local bytes = fh:read "*a"
    fh:close()
    eq((old:gsub("l", "L")), bytes, "only the b line reverted; every \\r kept")
  end)

  it("binary and mode-only changes can only be taken whole; the whole file round-trips", function()
    local d = repo.init(tmpdir())
    local f = assert(io.open(d .. "/bin.dat", "wb"))
    f:write "\0\1\2\255old"
    f:close()
    write(d .. "/run.sh", "#!/bin/sh\n")
    git(d, "add", "-A")
    git(d, "commit", "-q", "-m", "bin1")
    f = assert(io.open(d .. "/bin.dat", "wb"))
    f:write "\0\1\2\255new\0"
    f:close()
    vim.uv.fs_chmod(d .. "/run.sh", tonumber("755", 8))
    git(d, "add", "-A")
    git(d, "commit", "-q", "-m", "bin2")
    local c = git(d, "rev-parse", "HEAD")
    for _, path in ipairs { "bin.dat", "run.sh" } do
      local bad = fails(P.toggle_lines, d, c, path, { { 1, 1 } })
      ok(bad, path .. ": line picks refused")
    end
    eq(nil, P.get(d), "a refused pick leaves no selection")
    P.toggle_all(d, c)
    P.apply(d, { reverse = true })
    local fh = io.open(d .. "/bin.dat", "rb")
    eq("\0\1\2\255old", fh:read "*a")
    fh:close()
    eq(tonumber("644", 8), bit.band(vim.uv.fs_stat(d .. "/run.sh").mode, tonumber("777", 8)), "mode restored")
    P.apply(d, {})
    fh = io.open(d .. "/bin.dat", "rb")
    eq("\0\1\2\255new\0", fh:read "*a")
    fh:close()
  end)

  it("a rename is a delete plus an add; removing it from its commit restores the old tree", function()
    local d = hist()
    git(d, "mv", "b.txt", "renamed.txt")
    write(d .. "/renamed.txt", "l1\nL2\nl3\nl4\nl5\nM6\nl7\nl8\nl9\nl10\nl11\nL12\nl13\n")
    git(d, "add", "-A")
    git(d, "commit", "-q", "-m", "rename")
    local c = git(d, "rev-parse", "HEAD")
    local before_tree = tree(d, "HEAD~1")
    eq({ "b.txt", "renamed.txt" }, names(P.files(d, c)))
    P.toggle_all(d, c)
    P.rewrite(d, { op = "remove" })
    eq(before_tree, tree(d), "the rename is gone and nothing else")
    eq("rename", subjects(d)[1], "the emptied commit keeps its place")
  end)
end)

describe("tester: a few picked lines inside a hunk that has other changes", function()
  -- the usual case: one hunk, two changes, the user picks one of them
  local function mk()
    local d = repo.init(tmpdir())
    repo.commit(d, "w.txt", "a\nb\nc\nd\ne\nf\ng\n", "c2")
    repo.commit(d, "w.txt", "a\nB\nc\nd\ne\nF\ng\n", "c3")
    repo.commit(d, "z.txt", "z\n", "c4")
    local c = git(d, "rev-parse", "HEAD~1")
    local f = P.file(d, c, "w.txt")
    eq(1, #f.hunks, "one hunk holds both changes")
    local picks = {}
    for li, l in ipairs(f.hunks[1].lines) do
      if (l.k == "+" or l.k == "-") and l.t:lower() == "b" then
        picks[#picks + 1] = { 1, li }
      end
    end
    eq(2, #picks)
    P.toggle_lines(d, c, "w.txt", picks)
    return d
  end

  it("apply in reverse takes out only that line", function()
    local d = mk()
    local before = snap(d)
    local bad, msg = fails(P.apply, d, { reverse = true })
    if bad then
      eq(before, snap(d))
    end
    ok(not bad, "reverse apply refused a valid single-line pick: " .. msg)
    eq({ "a", "b", "c", "d", "e", "F", "g" }, vim.fn.readfile(d .. "/w.txt"))
  end)

  it("remove from its commit takes out only that line and keeps the later commits", function()
    local d = mk()
    local old_head = git(d, "rev-parse", "HEAD")
    local before = snap(d)
    local bad, msg = fails(P.rewrite, d, { op = "remove" })
    if bad then
      eq(before, snap(d))
    end
    ok(not bad, "remove refused a valid single-line pick: " .. msg)
    eq("a\nb\nc\nd\ne\nF\ng", git(d, "show", "HEAD:w.txt"))
    eq("z.txt", git(d, "diff", "--name-only", "HEAD~1", "HEAD"))
    ok(git(d, "rev-parse", "HEAD") ~= old_head)
  end)

  it("move to the index keeps every worktree byte", function()
    local d = mk()
    local files = S.tree(d)
    local before = snap(d)
    local bad, msg = fails(P.rewrite, d, { op = "index" })
    if bad then
      eq(before, snap(d))
    end
    ok(not bad, "index refused a valid single-line pick: " .. msg)
    eq(files, S.tree(d))
    eq("w.txt", git(d, "diff", "--cached", "--name-only"))
  end)

  it("move into a new commit and into an older commit keep the final tree", function()
    for _, case in ipairs { { op = "new_commit", message = "just b" }, { op = "existing", target = "c2" } } do
      local d = mk()
      local final = tree(d)
      local before = snap(d)
      local target = case.target and oid(d, case.target)
      local bad, msg = fails(P.rewrite, d, { op = case.op, message = case.message, target = target })
      if bad then
        eq(before, snap(d))
      end
      ok(not bad, case.op .. " refused a valid single-line pick: " .. msg)
      eq(final, tree(d))
    end
  end)
end)

describe("tester: rewriting history keeps what it must", function()
  it("new commit / before / into an existing commit all keep the final tree, authors and messages", function()
    for _, case in ipairs {
      { op = "new_commit", message = "split off L2", delta = 1 },
      { op = "new_commit_before", message = "L2 first", target = "target", delta = 1 },
      { op = "existing", target = "base", delta = 0 },
    } do
      local d = hist()
      local final_tree = tree(d)
      local old_head = git(d, "rev-parse", "HEAD")
      local n = #subjects(d)
      local authors = git(d, "log", "--format=%an|%ae|%aI|%B", "--grep=^target$")
      pick_l2(d)
      local target = case.target and oid(d, case.target) or (case.op == "existing" and oid(d, "base"))
      local res = P.rewrite(d, { op = case.op, message = case.message, target = target })
      eq(final_tree, tree(d), case.op .. ": the final tree is identical")
      eq(n + case.delta, #subjects(d), case.op .. ": commit count")
      eq(old_head, res.old)
      eq(
        authors,
        git(d, "log", "--format=%an|%ae|%aI|%B", "--grep=^target$"),
        case.op .. ": author, date, message of the patch's commit"
      )
      eq("later2", subjects(d)[1])
      eq("", git(d, "status", "--porcelain", "-uall"), case.op .. ": clean")
      eq("commit", git(d, "cat-file", "-t", old_head), "old tip is still an object")
      ok(git(d, "reflog", "-n", "3"):find(old_head:sub(1, 7), 1, true), case.op .. ": old tip is in the reflog")
      eq("100755 blob", lstree(d, "HEAD"):match "(100755 blob) %x+\texe.sh", "exec bit kept")
      ok(lstree(d, "HEAD"):find("120000 blob", 1, true), "symlink kept")
      eq(nil, vim.uv.fs_stat(d .. "/.git/git-gud-patch-index"), "no temp index left")
    end
  end)

  it("remove: exactly the picked lines leave, every other path keeps mode and blob", function()
    local d = hist()
    local old_head = git(d, "rev-parse", "HEAD")
    pick_l2(d)
    P.rewrite(d, { op = "remove" })
    eq("b.txt", git(d, "diff", "--name-only", old_head, "HEAD"))
    eq(lstree_without(d, old_head, { "b.txt" }), lstree_without(d, "HEAD", { "b.txt" }))
    local b = git(d, "show", "HEAD:b.txt")
    ok(b:find("\nl2\n", 1, true) and not b:find("\nL2\n", 1, true), "L2 reverted")
    ok(b:find("\nL12", 1, true) and b:find("\nM6\n", 1, true), "L12 and the later edit stay: " .. b)
    eq("later2", subjects(d)[1])
    eq(5, #subjects(d))
  end)

  it("index: worktree bytes do not change at all; HEAD moves; the patch waits in the index", function()
    local d = hist()
    local files_before = S.tree(d)
    local old_head = git(d, "rev-parse", "HEAD")
    pick_l2(d)
    P.rewrite(d, { op = "index" })
    eq(files_before, S.tree(d), "every working tree byte is unchanged")
    ok(git(d, "rev-parse", "HEAD") ~= old_head)
    eq("b.txt", git(d, "diff", "--cached", "--name-only"))
    eq("", git(d, "diff", "--name-only"), "nothing unstaged")
    eq(subjects(d)[1], "later2")
  end)

  it("other branches and tags never move; only the checked-out branch does", function()
    local d = hist()
    git(d, "branch", "keep", oid(d, "later1"))
    git(d, "tag", "v-target", oid(d, "target"))
    git(d, "branch", "ahead", "HEAD")
    local keep, tag, ahead = git(d, "rev-parse", "keep"), git(d, "rev-parse", "v-target"), git(d, "rev-parse", "ahead")
    pick_l2(d)
    P.rewrite(d, { op = "remove" })
    eq(keep, git(d, "rev-parse", "keep"))
    eq(tag, git(d, "rev-parse", "v-target"))
    eq(ahead, git(d, "rev-parse", "ahead"))
  end)

  it("a patch that does not fit changes nothing: not refs, reflogs, index, files or .git", function()
    local d = hist()
    -- later1 edits the line next to L12's context; move L12 before "base": b.txt does not exist there
    local c = oid(d, "target")
    local f = P.file(d, c, "t.txt")
    P.toggle_lines(d, c, "t.txt", hunk_picks(f, 1))
    local before = snap(d)
    for _, case in ipairs {
      { op = "existing", target = oid(d, "base") }, -- t.txt is new in target; it applies at base, so this one fits
    } do
      -- fits: sanity check that a fitting move works, then undo by comparing trees
      local fine = pcall(P.rewrite, d, { op = case.op, target = case.target })
      ok(fine, "t.txt adds cleanly to an older commit")
    end
    -- now a real misfit: lines of b.txt into the root commit, where b.txt does not exist
    local d2 = hist()
    pick_l2(d2)
    local before2 = snap(d2)
    local bad, msg = fails(P.rewrite, d2, { op = "existing", target = oid(d2, "first") })
    ok(bad, "must refuse")
    ok(not msg:find("stack traceback", 1, true), msg)
    eq(before2, snap(d2), "unfitting patch: whole repository identical")
    local bad2 = fails(P.rewrite, d2, { op = "new_commit_before", message = "x", target = oid(d2, "base") })
    ok(bad2, "b.txt does not exist before base")
    eq(before2, snap(d2))
    ok(before and true)
  end)

  it("refuses on every kind of local change and never loses it (full state compare)", function()
    local function expect_refusal(label, mutate)
      local d = hist()
      pick_l2(d)
      mutate(d)
      local before = snap(d)
      local bad, msg = fails(P.rewrite, d, { op = "remove" })
      ok(bad, label .. ": must refuse")
      eq(before, snap(d), label .. ": nothing moved or was lost")
      return msg
    end
    expect_refusal("modified tracked file", function(d)
      write(d .. "/a.txt", "precious\n")
    end)
    expect_refusal("staged change", function(d)
      write(d .. "/a.txt", "staged\n")
      git(d, "add", "a.txt")
    end)
    expect_refusal("untracked file", function(d)
      write(d .. "/notes.txt", "my notes\n")
    end)
    expect_refusal("untracked file that the rewritten tree would write", function(d)
      -- c4 and later add exe.sh; an untracked copy named like a later file
      git(d, "rm", "-q", "--cached", "exe.sh")
      git(d, "commit", "-q", "-m", "drop exe from index")
      write(d .. "/exe.sh", "mine\n")
    end)
    expect_refusal("ignored file", function(d)
      write(d .. "/.gitignore", "secret.env\n")
      git(d, "add", ".gitignore")
      git(d, "commit", "-q", "-m", "ignore")
      write(d .. "/secret.env", "KEY=1\n")
    end)
    expect_refusal("index.lock held by another process", function(d)
      write(d .. "/.git/index.lock", "")
    end)
    expect_refusal("merge in progress", function(d)
      git(d, "switch", "-qc", "side", oid(d, "base"))
      repo.commit(d, "a.txt", "side\n", "side1")
      git(d, "switch", "-q", "main")
      repo.commit(d, "a.txt", "main\n", "main1")
      pcall(git, d, "merge", "side")
    end)
    expect_refusal("rebase stopped", function(d)
      local ok_ = pcall(function()
        vim
          .system({ "git", "rebase", "-q", "-i", oid(d, "base") }, {
            cwd = d,
            env = { GIT_SEQUENCE_EDITOR = "sed -i '1s/^pick/edit/'" },
          })
          :wait()
      end)
      ok(ok_)
    end)
  end)

  it("a bisect in progress is either refused or leaves bisect state coherent", function()
    local d = hist()
    B.start(d)
    B.mark(d, "bad", oid(d, "later2"))
    B.mark(d, "good", oid(d, "first"))
    pick_l2(d)
    local before = snap(d)
    local bad = fails(P.rewrite, d, { op = "remove" })
    if not bad then
      -- allowed: bisect refs must still point at objects that exist
      for _, line in
        ipairs(
          vim.split(
            git(d, "for-each-ref", "--format=%(objectname)", "refs/bisect"),
            "\n",
            { plain = true, trimempty = true }
          )
        )
      do
        eq("commit", git(d, "cat-file", "-t", line))
      end
      ok(false, "history was rewritten in the middle of a bisect (BISECT_START still set): refuse it, like a rebase")
    else
      eq(before, snap(d))
    end
  end)

  it("rewrites from the root commit and on a detached HEAD without touching the branch", function()
    local d = hist()
    -- root commit: removing a.txt from it conflicts with later2 (which edits it) -> refused or exact
    local root = oid(d, "first")
    P.toggle_file(d, root, "a.txt")
    local before = snap(d)
    local bad = fails(P.rewrite, d, { op = "remove" })
    if bad then
      eq(before, snap(d), "refused root rewrite changed nothing")
    else
      eq(5, #subjects(d))
    end
    P.reset(d)
    local d2 = hist()
    local main_tip = git(d2, "rev-parse", "main")
    git(d2, "checkout", "-q", "--detach")
    pick_l2(d2)
    P.rewrite(d2, { op = "remove" })
    eq(main_tip, git(d2, "rev-parse", "main"), "the branch stayed where it was")
    eq("", git(d2, "branch", "--show-current"), "still detached")
  end)

  it("a stale signature and a selection from another commit are refused before anything runs", function()
    local d = hist()
    local c = pick_l2(d)
    local sig = P.signature(d)
    P.toggle_file(d, c, "t.txt")
    local before = snap(d)
    local bad, msg = fails(P.rewrite, d, { op = "remove", sig = sig })
    ok(bad and msg:find("changed", 1, true), msg)
    ok(fails(P.apply, d, { sig = sig }))
    eq(before, snap(d))
    ok(fails(P.toggle_file, d, oid(d, "later1"), "exe.sh"), "second commit's patch refused while one is being built")
  end)

  it("apply to the worktree is all or nothing across files", function()
    local d = hist()
    local c = oid(d, "target")
    P.toggle_file(d, c, "t.txt")
    P.toggle_file(d, c, "b.txt")
    write(d .. "/b.txt", "completely different\n")
    git(d, "add", "b.txt")
    git(d, "commit", "-q", "-m", "diverge")
    local before = snap(d)
    ok(fails(P.apply, d, { reverse = true }))
    eq(before, snap(d), "t.txt must not have been reverted when b.txt did not fit")
  end)
end)

describe("tester: bisect", function()
  local function line_repo()
    local d = repo.init(tmpdir())
    for i = 2, 9 do
      repo.commit(d, "f.txt", (i >= 6 and "bug\n" or "ok\n") .. "v" .. i .. "\n", "c" .. i)
    end
    return d
  end
  local function is_bad(d)
    return vim.fn.readfile(d .. "/f.txt")[1] == "bug"
  end

  it("skips are honoured and reset after FOUND restores everything, also untracked files", function()
    local d = line_repo()
    write(d .. "/mine.txt", "untracked\n")
    local before = snap(d)
    B.start(d)
    B.mark(d, "bad", oid(d, "c9"))
    local r = B.mark(d, "good", oid(d, "first"))
    local guard, skipped = 0, false
    while not r.found and guard < 12 do
      guard = guard + 1
      local head = git(d, "rev-parse", "HEAD")
      local success, res
      if not skipped and (head == oid(d, "c3") or head == oid(d, "c4") or head == oid(d, "c8")) then
        skipped = true
        success, res = pcall(B.mark, d, "skip", head)
      else
        success, res = pcall(B.mark, d, is_bad(d) and "bad" or "good", head)
      end
      if not success then
        -- git: "only skipped commits left" is an answer, not a corrupt state
        ok(tostring(res):find("skip", 1, true), tostring(res))
        r = { found = true, out = oid(d, "c6") }
        break
      end
      r = res
    end
    ok(r.found, r.out)
    ok(r.out:find(oid(d, "c6"), 1, true), "c6 is the culprit")
    local home = H.read(d)
    ok(home.header:find("bisecting", 1, true))
    ok(#home.rows.bisect >= 3)
    B.reset(d)
    eq(nil, B.state(d))
    local after = snap(d)
    before.reflog, after.reflog = nil, nil -- bisect's checkouts legitimately add HEAD reflog lines
    eq(before, after, "reset: refs, index, files, untracked bytes and .git as they were")
  end)

  it("an untracked file that the midpoint checkout would overwrite is never overwritten", function()
    local d = line_repo()
    repo.commit(d, "later.txt", "tracked later\n", "adds later")
    write(d .. "/later.txt", "tracked later\n")
    git(d, "rm", "-q", "--cached", "later.txt")
    git(d, "commit", "-q", "-m", "stop tracking")
    write(d .. "/later.txt", "MINE, untracked\n")
    B.start(d)
    B.mark(d, "bad", git(d, "rev-parse", "HEAD"))
    local bad = fails(B.mark, d, "good", oid(d, "first"))
    -- either refused by git or applied; in both cases my untracked bytes survive
    local fh = io.open(d .. "/later.txt", "rb")
    local bytes = fh:read "*a"
    fh:close()
    ok(bytes == "MINE, untracked\n", "untracked file kept: " .. vim.inspect(bytes) .. " refused=" .. tostring(bad))
    pcall(B.reset, d)
    fh = io.open(d .. "/later.txt", "rb")
    eq("MINE, untracked\n", fh:read "*a")
    fh:close()
  end)

  it("starting from a detached HEAD resets to that very commit", function()
    local d = line_repo()
    git(d, "checkout", "-q", "--detach", oid(d, "c8"))
    local head = git(d, "rev-parse", "HEAD")
    B.start(d)
    B.mark(d, "bad", head)
    B.mark(d, "good", oid(d, "first"))
    B.reset(d)
    eq(head, git(d, "rev-parse", "HEAD"))
    eq("", git(d, "branch", "--show-current"))
  end)

  it("hostile ids are refused without running git bisect", function()
    local d = line_repo()
    B.start(d)
    local before = snap(d)
    for _, bad in ipairs { "--help", "-h", "HEAD", "main", "c9", "HEAD~1", "", "abc def", "\n", ("a"):rep(80), "../x" } do
      ok(fails(B.mark, d, "bad", bad), vim.inspect(bad))
    end
    ok(fails(B.mark, d, "bad", nil))
    ok(fails(B.mark, d, "bad", 12))
    eq(before, snap(d))
    B.reset(d)
  end)

  it("a failed bisect_begin through Home leaves no bisect behind", function()
    local d = line_repo()
    local row = { group = "commits", name = oid(d, "c9"), oid = oid(d, "c9") }
    for _, r in ipairs(H.read(d).rows.commits) do
      if r.data.oid == oid(d, "c9") then
        row = r.data
      end
    end
    write(d .. "/f.txt", "dirty\n")
    local before = snap(d)
    ok(fails(H.apply, d, "bisect_begin", row, { kind = "bad" }))
    eq(before, snap(d))
    git(d, "checkout", "--", "f.txt")
    ok(fails(H.apply, d, "bisect_begin", row, { kind = "meh" }))
    eq(nil, B.state(d))
  end)
end)

describe("tester: worktrees", function()
  local function wtrepo()
    local root = tmpdir()
    local d = repo.init(root .. "/main")
    repo.commit(d, "b.txt", "b\n", "c2")
    return root, d, git(d, "rev-parse", "HEAD")
  end

  it("refuses hostile paths, branches and bases, and changes nothing", function()
    local root, d, head = wtrepo()
    local before = snap(d)
    for _, case in ipairs {
      { path = "-evil", base = head },
      { path = root .. "/new\nline", base = head },
      { path = d .. "/inside", base = head },
      { path = "inside-rel", base = head },
      { path = root .. "/ok", base = "HEAD" },
      { path = root .. "/ok", base = head:sub(1, 8) },
      { path = root .. "/ok", base = head, branch = "--orphan" },
      { path = root .. "/ok", base = head, branch = "a..b" },
      { path = root .. "/ok", base = head, branch = "main" },
      { path = root .. "/ok", base = head, branch = "x y" },
      { path = root .. "/missing/parent/ok", base = head },
      { path = root, base = head },
      { path = "", base = head },
    } do
      ok(fails(W.add, d, case), vim.inspect(case))
    end
    eq(before, snap(d))
    ok(not vim.uv.fs_stat(root .. "/ok"))
  end)

  it("a path reached through a symlink into the repository folder is still refused", function()
    local root, d, head = wtrepo()
    vim.uv.fs_symlink(d, root .. "/alias")
    local bad = fails(W.add, d, { path = root .. "/alias/wt", base = head })
    ok(bad, "a worktree must not be created inside the repository through a symlink")
    ok(not vim.uv.fs_stat(d .. "/wt"))
  end)

  it("add, switch target is listed, remove: branch survives, files go", function()
    local root, d, head = wtrepo()
    W.add(d, { path = root .. "/wt1", branch = "feat", base = head })
    W.add(d, { path = root .. "/wt2", base = head })
    local list = W.list(d)
    eq(3, #list)
    eq("feat", list[2].branch)
    ok(list[3].detached)
    W.remove(d, root .. "/wt1")
    W.remove(d, root .. "/wt2")
    eq(1, #W.list(d))
    ok(not vim.uv.fs_stat(root .. "/wt1"))
    eq(head, git(d, "rev-parse", "feat"), "the branch is kept")
  end)

  it("refuses removal with tracked changes, untracked files, a lock, the main one or the one you are in", function()
    local root, d, head = wtrepo()
    local wt = root .. "/wt"
    W.add(d, { path = wt, branch = "feat", base = head })
    local before = snap(d)
    write(wt .. "/b.txt", "changed\n")
    ok(fails(W.remove, d, wt), "tracked change")
    git(wt, "checkout", "--", "b.txt")
    write(wt .. "/u.txt", "untracked\n")
    ok(fails(W.remove, d, wt), "untracked")
    vim.fn.delete(wt .. "/u.txt")
    git(d, "worktree", "lock", wt)
    ok(fails(W.remove, d, wt), "locked")
    git(d, "worktree", "unlock", wt)
    ok(fails(W.remove, d, d), "main")
    ok(fails(W.remove, wt, wt), "current")
    ok(fails(W.remove, d, root .. "/nope"), "stale row")
    ok(fails(W.remove, d, ""), "empty")
    ok(vim.uv.fs_stat(wt .. "/b.txt"))
    eq(before.refs, snap(d).refs)
    eq(before.worktrees, snap(d).worktrees)
  end)

  it("removing a worktree never deletes ignored files it holds (.env, build output)", function()
    local root, d, head = wtrepo()
    write(d .. "/.gitignore", "secret.env\nbuild/\n")
    git(d, "add", ".gitignore")
    git(d, "commit", "-q", "-m", "ignore")
    local wt = root .. "/wt"
    W.add(d, { path = wt, branch = "feat", base = git(d, "rev-parse", "HEAD") })
    write(wt .. "/secret.env", "TOKEN=1\n")
    write(wt .. "/build/out.bin", "artifact\n")
    local bad = fails(W.remove, d, wt)
    ok(
      bad and vim.uv.fs_stat(wt .. "/secret.env"),
      "ignored files are somebody's data: refuse (or ask) instead of deleting them"
    )
    ok(head)
  end)
end)

describe("tester: submodules", function()
  local function super()
    local root = tmpdir()
    local lib = repo.init(root .. "/lib")
    repo.commit(lib, "s.txt", "s\n", "sub2")
    local d = repo.init(root .. "/super")
    git(d, "submodule", "add", "-q", lib, "libs/sub")
    git(d, "commit", "-q", "-m", "add sub")
    return root, d, lib
  end

  it("refuses odd paths and urls, including a symlink out of the repository", function()
    local root, d, lib = super()
    local outside = root .. "/outside"
    vim.fn.mkdir(outside, "p")
    vim.uv.fs_symlink(outside, d .. "/link")
    local before = snap(d)
    local accepted = {}
    for _, case in ipairs {
      { lib, ".git/hooks/evil" },
      { lib, ".git" },
      { lib, "link/sub" },
      { lib, "a/../../b" },
      { lib, "libs/sub" },
      { lib, "libs/sub/inner" },
      { lib, "." },
      { lib, "" },
      { "", "x" },
      { "--upload-pack=touch " .. root .. "/pwned", "x" },
      { "ext::sh -c touch " .. root .. "/pwned", "x" },
      { "fd::17", "x" },
    } do
      if not fails(M.add, d, case[1], case[2]) then
        accepted[#accepted + 1] = case[2]
        S.try(d, "reset", "-q", "--hard")
        S.try(d, "submodule", "deinit", "-qf", "--all")
        vim.fn.delete(d .. "/" .. case[2], "rf")
      end
    end
    ok(not vim.uv.fs_stat(outside .. "/sub"), "nothing was cloned through the symlink")
    eq({}, accepted, "these submodule paths were accepted but must be refused")
    ok(not vim.uv.fs_stat(root .. "/pwned"))
    ok(not vim.uv.fs_stat(d .. "/.git/hooks/evil"))
    eq(before.refs, snap(d).refs)
    eq(before.index, snap(d).index)
  end)

  it("a hostile submodule name in .gitmodules cannot make remove delete outside .git/modules", function()
    local root, d, lib = super()
    local victim = d .. "/victim"
    vim.fn.mkdir(victim, "p")
    write(victim .. "/keep.txt", "do not delete\n")
    git(d, "submodule", "deinit", "-f", "libs/sub")
    local gm = vim.fn.readfile(d .. "/.gitmodules")
    for i, l in ipairs(gm) do
      gm[i] = l:gsub('%[submodule "libs/sub"%]', '[submodule "../../victim"]')
    end
    vim.fn.writefile(gm, d .. "/.gitmodules")
    git(d, "add", ".gitmodules")
    git(d, "commit", "-q", "-m", "hostile name")
    pcall(M.remove, d, "libs/sub")
    ok(vim.uv.fs_stat(victim .. "/keep.txt"), "victim folder survived")
    ok(vim.uv.fs_stat(lib), "the source repository survived")
    ok(root)
  end)

  it("remove keeps unrelated untracked files, other submodules and the superproject history", function()
    local root, d, lib = super()
    git(d, "submodule", "add", "-q", lib, "libs/two")
    git(d, "commit", "-q", "-m", "add two")
    write(d .. "/keep.txt", "untracked in super\n")
    local head = git(d, "rev-parse", "HEAD")
    M.remove(d, "libs/sub")
    eq(head, git(d, "rev-parse", "HEAD"), "no commit made or moved")
    ok(vim.uv.fs_stat(d .. "/keep.txt"))
    eq(1, #M.list(d))
    eq("libs/two", M.list(d)[1].path)
    ok(vim.uv.fs_stat(d .. "/libs/two/s.txt"), "the other submodule is intact")
    ok(vim.uv.fs_stat(d .. "/.git/modules/libs/two"))
    ok(root)
  end)

  it("remove refuses when the submodule has stashed work or a detached unpushed commit", function()
    local _, d = super()
    local sub = d .. "/libs/sub"
    write(sub .. "/s.txt", "wip\n")
    git(sub, "stash", "-q")
    local before = snap(d)
    local bad = fails(M.remove, d, "libs/sub")
    ok(bad, "a stash in the submodule is work that deinit would orphan")
    eq(before, snap(d))
  end)

  it("remove refuses when another local branch of the submodule holds commits no remote has", function()
    local _, d = super()
    local sub = d .. "/libs/sub"
    git(sub, "switch", "-qc", "wip")
    repo.commit(sub, "s.txt", "my unpushed work\n", "wip commit")
    git(sub, "switch", "-q", "--detach", "origin/HEAD")
    local before = snap(d)
    local bad = fails(M.remove, d, "libs/sub")
    ok(bad, "branch wip has an unpushed commit; deleting .git/modules/libs/sub destroys it")
    eq(before, snap(d))
    ok(vim.uv.fs_stat(d .. "/.git/modules/libs/sub"))
  end)

  it("update and set_url on rows that are gone are refused cleanly", function()
    local _, d = super()
    ok(fails(M.update, d, "nope"))
    ok(fails(M.update, d, "../x"))
    ok(fails(M.set_url, d, "libs/sub", "-oProxyCommand=x"))
    ok(fails(M.set_url, d, "libs/sub", "\nfile:///x"))
    ok(fails(M.set_url, d, "libs/sub", ""))
  end)
end)

describe("tester: custom commands, no shell injection", function()
  local hostile = {
    "$(touch PWNED)",
    "`touch PWNED`",
    "; touch PWNED",
    "'; touch PWNED; '",
    '"; touch PWNED; "',
    "a\nb",
    "x && touch PWNED",
    "| touch PWNED",
    "> PWNED",
    "%1 %s \\1 %%",
    "{{.Repo.dir}}",
    "$HOME ~ * ?",
    "--help",
  }

  it("a list command passes each hostile value as exactly one argument", function()
    local d = repo.init(tmpdir())
    for _, v in ipairs(hostile) do
      local ex =
        assert(C.expand({ command = { "printf", "%s", "{{.Prompt.v}}" } }, { Repo = { dir = d }, Prompt = { v = v } }))
      eq(3, #ex.argv)
      local res = C.run(d, ex)
      eq(0, res.code)
      eq(v, res.stdout, "printed back exactly")
      ok(not vim.uv.fs_stat(d .. "/PWNED"), "no injection with " .. v)
    end
  end)

  it("a string command quotes row and prompt values for sh", function()
    local d = repo.init(tmpdir())
    for _, v in ipairs(hostile) do
      local ex = assert(
        C.expand(
          { command = "printf %s {{.Prompt.v}} {{.Row.name}}" },
          { Repo = { dir = d }, Prompt = { v = v }, Row = { name = v } }
        )
      )
      local res = C.run(d, ex)
      eq(0, res.code, v)
      eq(v .. v, res.stdout, "both values printed back exactly")
      ok(not vim.uv.fs_stat(d .. "/PWNED"), "no injection with " .. v)
    end
  end)

  it("a value is never expanded a second time, and a missing value refuses with nothing run", function()
    local d = repo.init(tmpdir())
    local ex = assert(
      C.expand(
        { command = { "printf", "%s", "{{.Prompt.a}}" } },
        { Repo = { dir = "/x" }, Prompt = { a = "{{.Repo.dir}}" } }
      )
    )
    eq("{{.Repo.dir}}", ex.argv[3])
    local none, err = C.expand({ command = "echo {{.Row.name}}" }, { Repo = { dir = d } })
    eq(nil, none)
    ok(err:find("Row.name", 1, true), err)
    local none2 = C.expand({ command = { "echo", "{{.Prompt.nope}}" } }, { Repo = { dir = d }, Prompt = {} })
    eq(nil, none2)
  end)

  it("runs in the repository root, reports a non-zero exit with its stderr, and cannot hang on stdin", function()
    local d = repo.init(tmpdir())
    local res = C.run(d, { argv = { "pwd" } })
    eq(vim.uv.fs_realpath(d), vim.uv.fs_realpath(vim.trim(res.stdout)))
    local bad = C.run(d, { shell = "echo oops >&2; exit 3" })
    eq(3, bad.code)
    ok(bad.stderr:find("oops", 1, true))
    local missing = C.run(d, { argv = { "definitely-not-a-program-xyz" } })
    ok(missing.code ~= 0)
    local t0 = vim.uv.hrtime()
    C.run(d, { shell = "cat" }) -- would block forever if stdin were an open pipe nobody closes
    ok((vim.uv.hrtime() - t0) / 1e9 < 20, "a command that reads stdin finished")
  end)

  it("validation rejects every malformed entry with its dotted name", function()
    for _, bad in ipairs {
      { { desc = "x", command = "ok", prompts = { { type = "input", title = "t", key = "a b" } } } },
      { { desc = "x", command = "ok", prompts = { { type = "input", title = "t" } } } },
      { { desc = "x", command = "ok", prompts = { { type = "menu", title = "t", key = "k", options = {} } } } },
      { { desc = "x", command = "ok", prompts = { { type = "shell", title = "t", key = "k" } } } },
      { { desc = "x", command = "ok", context = "nowhere" } },
      { { desc = "x", command = "ok", output = "terminal" } },
      { { desc = "x", command = { "a", 1 } } },
      { { desc = "", command = "ok" } },
      { { desc = "x", command = "" } },
      { { desc = "x", command = "ok", key = "" } },
      { "not a table" },
    } do
      local err = C.validate(bad)
      ok(err and err:find("custom_commands", 1, true), vim.inspect(bad))
    end
    eq("string", type(C.validate "x"))
  end)
end)

describe("tester: log filters", function()
  local function logrepo()
    local d = repo.init(tmpdir())
    repo.commit(d, "lib/x.txt", "x\n", "touch x")
    with_env({ GIT_AUTHOR_NAME = "Bob [Builder]", GIT_AUTHOR_EMAIL = "bob@example.org" }, function()
      repo.commit(d, "y.txt", "y\n", "bob's change")
    end)
    repo.commit(d, "lib/x.txt", "x2\n", "touch x again")
    return d
  end
  local function commit_subjects(d)
    local out = {}
    for _, r in ipairs(H.read(d).rows.commits) do
      out[#out + 1] = r.label:gsub("^%x+ ", "")
    end
    return out
  end

  it("path and author narrow the Log; regex characters are literal; clear restores", function()
    local d = logrepo()
    eq(4, #commit_subjects(d))
    H.set_filter(d, { path = "lib" })
    eq({ "touch x again", "touch x" }, commit_subjects(d))
    H.set_filter(d, { author = "Bob [Builder]" })
    eq({ "bob's change" }, commit_subjects(d))
    H.set_filter(d, { author = ".*" })
    eq({}, commit_subjects(d), "a regex is not interpreted")
    H.set_filter(d, { author = "BOB", path = "y.txt" })
    eq({ "bob's change" }, commit_subjects(d))
    ok(H.read(d).header:find("filtered", 1, true))
    H.set_filter(d, nil)
    eq(4, #commit_subjects(d))
    ok(not H.read(d).header:find("filtered", 1, true))
  end)

  it("a bad path is refused, keeps the previous filter, and a hostile one is literal", function()
    local d = logrepo()
    H.set_filter(d, { path = "lib" })
    for _, bad in ipairs { "../..", "../outside", "/etc", ":(top)", ":(exclude)lib", "lib\0x" } do
      local failed = fails(H.set_filter, d, { path = bad })
      local f = H.filter(d)
      if failed then
        eq("lib", f and f.path, "kept the previous filter after refusing " .. bad)
      end
    end
    local snapshot = H.read(d)
    ok(snapshot.rows.commits, "Home still reads")
    H.set_filter(d, { path = "-x" })
    eq(0, #H.read(d).rows.commits)
    H.set_filter(d, { author = "--all" })
    eq(0, #H.read(d).rows.commits)
    H.set_filter(d, nil)
  end)

  it("filters are per repository", function()
    local a, b = logrepo(), logrepo()
    H.set_filter(a, { author = "Bob" })
    eq(4, #commit_subjects(b))
    eq(1, #commit_subjects(a))
    H.set_filter(a, nil)
  end)
end)

describe("tester: checking a file out of a commit stays inside the repository", function()
  it("a directory swapped for a symlink to the outside is never written through", function()
    local root = tmpdir()
    local d = repo.init(root .. "/r")
    repo.commit(d, "sub/x.txt", "committed\n", "adds sub/x.txt")
    local c = git(d, "rev-parse", "HEAD")
    local outside = root .. "/outside"
    vim.fn.mkdir(outside, "p")
    write(outside .. "/x.txt", "victim\n")
    vim.fn.delete(d .. "/sub", "rf")
    vim.uv.fs_symlink(outside, d .. "/sub")
    local row = { group = "commits", oid = c, ref = c, name = "sub/x.txt" }
    pcall(H.apply, d, "file_checkout", row, { path = "sub/x.txt" })
    eq(
      "victim\n",
      table.concat(vim.fn.readfile(outside .. "/x.txt"), "\n") .. "\n",
      "the file outside the repository is untouched"
    )
  end)

  it("refuses a path that the commit does not contain, a directory, and a stale row", function()
    local d = hist()
    local c = oid(d, "target")
    local row = { group = "commits", oid = c, ref = c, name = "b.txt" }
    local before = snap(d)
    for _, path in ipairs { "nope.txt", "../x", "/etc/passwd", "", "-x" } do
      ok(fails(H.apply, d, "file_checkout", row, { path = path }), vim.inspect(path))
    end
    ok(
      fails(
        H.apply,
        d,
        "file_checkout",
        { group = "commits", oid = ("0"):rep(40), ref = ("0"):rep(40), name = "x" },
        { path = "b.txt" }
      )
    )
    ok(fails(H.apply, d, "file_checkout", { group = "stashes", oid = c, ref = c, name = "b.txt" }, { path = "b.txt" }))
    eq(before, snap(d))
  end)
end)

describe("tester: post-image shape with only removed lines picked", function()
  -- c3 deletes d and changes b to B in one hunk; the user picks only the deletion
  local function mk()
    local d = repo.init(tmpdir())
    repo.commit(d, "w.txt", "a\nb\nc\nd\ne\nf\ng\n", "c2")
    repo.commit(d, "w.txt", "a\nB\nc\ne\nf\ng\n", "c3")
    repo.commit(d, "z.txt", "z\n", "c4")
    local c = git(d, "rev-parse", "HEAD~1")
    local f = P.file(d, c, "w.txt")
    eq(1, #f.hunks)
    local picks = {}
    for li, l in ipairs(f.hunks[1].lines) do
      if l.k == "-" and l.t == "d" then
        picks[#picks + 1] = { 1, li }
      end
    end
    eq(1, #picks)
    P.toggle_lines(d, c, "w.txt", picks)
    return d
  end

  it("apply in reverse brings d back and leaves B alone", function()
    local d = mk()
    P.apply(d, { reverse = true })
    eq({ "a", "B", "c", "d", "e", "f", "g" }, vim.fn.readfile(d .. "/w.txt"))
  end)

  it("remove from commit restores d in that commit only; later commit and B stay", function()
    local d = mk()
    local old_head = git(d, "rev-parse", "HEAD")
    P.rewrite(d, { op = "remove" })
    eq("a\nB\nc\nd\ne\nf\ng", git(d, "show", "HEAD:w.txt"))
    eq("a\nB\nc\nd\ne\nf\ng", git(d, "show", "HEAD~1:w.txt"))
    eq("z.txt", git(d, "diff", "--name-only", "HEAD~1", "HEAD"))
    ok(git(d, "rev-parse", "HEAD") ~= old_head)
    eq("", git(d, "status", "--porcelain", "-uall"))
  end)

  it("index keeps every worktree byte; new commit and existing commit keep the final tree", function()
    local d = mk()
    local files = S.tree(d)
    P.rewrite(d, { op = "index" })
    eq(files, S.tree(d))
    eq("w.txt", git(d, "diff", "--cached", "--name-only"))
    for _, case in ipairs { { op = "new_commit", message = "drop d" }, { op = "existing", target = "c2" } } do
      local d2 = mk()
      local final = tree(d2)
      P.rewrite(d2, { op = case.op, message = case.message, target = case.target and oid(d2, case.target) })
      eq(final, tree(d2), case.op)
      eq("", git(d2, "status", "--porcelain", "-uall"))
    end
  end)
end)

describe("tester: submodule remove with untracked files inside the submodule", function()
  local function super()
    local root = tmpdir()
    local lib = repo.init(root .. "/lib")
    repo.commit(lib, "s.txt", "s\n", "sub2")
    local d = repo.init(root .. "/super")
    git(d, "submodule", "add", "-q", lib, "libs/sub")
    git(d, "commit", "-q", "-m", "add sub")
    return d
  end

  it("refuses or keeps a plain, a nested and an ignored untracked file (bytes intact)", function()
    for _, case in ipairs {
      { path = "notes.txt", ignore = false },
      { path = "deep/dir/notes.txt", ignore = false },
      { path = "secret.env", ignore = true },
    } do
      local d = super()
      local sub = d .. "/libs/sub"
      if case.ignore then
        write(git(sub, "rev-parse", "--absolute-git-dir") .. "/info/exclude", "secret.env\n")
      end
      write(sub .. "/" .. case.path, "precious\n")
      local before = snap(d)
      local bad = fails(M.remove, d, "libs/sub")
      local kept = vim.uv.fs_stat(sub .. "/" .. case.path) ~= nil
      local moved = false
      for _, f in ipairs(vim.fn.globpath(d, "**/" .. vim.fs.basename(case.path), false, true)) do
        moved = moved or table.concat(vim.fn.readfile(f), "") == "precious"
      end
      ok(bad or moved, case.path .. ": removal was accepted and the file is gone")
      if bad then
        eq(before, snap(d), case.path .. ": refusal changes nothing")
        ok(kept)
      end
    end
  end)
end)
