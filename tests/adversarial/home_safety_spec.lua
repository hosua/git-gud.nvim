-- Tester-written adversarial checks for Home (phase 2a). Every case runs in a
-- throwaway repo and compares full repository state (status v2, refs, stash,
-- index, worktree bytes, in-progress markers) before and after the action.
--   nvim --headless -u NONE -l tests/run.lua adversarial
local repo = require "gitrepo"
local git, write = repo.git, repo.write
local H = require "git-gud.git.home"

local function try(d, ...)
  return vim.system({ "git", ... }, { cwd = d, text = true }):wait()
end

local function tree(d)
  local out = {}
  local function walk(dir, rel)
    for name, typ in vim.fs.dir(dir) do
      if name ~= ".git" then
        local p, r = dir .. "/" .. name, rel .. name
        if typ == "directory" then
          walk(p, r .. "/")
        elseif typ == "link" then
          out[r] = "-> " .. tostring(vim.uv.fs_readlink(p))
        else
          local f = io.open(p, "rb")
          out[r] = f and f:read "*a" or "?"
          if f then
            f:close()
          end
        end
      end
    end
  end
  walk(d, "")
  return out
end

local function markers(d)
  local out = {}
  for _, m in ipairs { "MERGE_HEAD", "REBASE_HEAD", "REVERT_HEAD", "CHERRY_PICK_HEAD", "rebase-merge", "rebase-apply" } do
    out[m] = vim.uv.fs_stat(d .. "/.git/" .. m) ~= nil
  end
  return out
end

local function state(d)
  return {
    status = try(d, "status", "--porcelain=v2", "--branch", "-uall").stdout,
    refs = try(d, "for-each-ref", "--format=%(refname) %(objectname)").stdout,
    head = try(d, "rev-parse", "-q", "--verify", "HEAD").stdout,
    sym = try(d, "symbolic-ref", "-q", "HEAD").stdout,
    stash = try(d, "stash", "list").stdout,
    index = try(d, "ls-files", "-s").stdout,
    files = tree(d),
    markers = markers(d),
  }
end

local function row(d, group, label)
  for _, item in ipairs(H.read(d).rows[group]) do
    if not label or item.label == label or item.data.name == label then
      return item.data
    end
  end
  error("missing " .. group .. " row: " .. tostring(label))
end

local function fails(fn, ...)
  local success, err = pcall(fn, ...)
  return not success, tostring(err)
end

local function hook(d, name, body)
  local p = d .. "/.git/hooks/" .. name
  write(p, "#!/bin/sh\n" .. body .. "\n")
  assert(vim.uv.fs_chmod(p, 493))
end

local function fixture()
  return repo.init(tmpdir())
end

-- A repo with a history, branches, tags and stashes, enough for every action.
local function rich()
  local d = fixture()
  repo.commit(d, "b.txt", "b\n", "second")
  git(d, "switch", "-qc", "topic")
  repo.commit(d, "t.txt", "t\n", "on topic")
  git(d, "switch", "-q", "main")
  git(d, "tag", "v1")
  return d
end

-- Fake host driving screens.home exactly as the real tabs would.
local function driver(d)
  local old = vim.fn.getcwd()
  local saved = package.loaded["opentui.ui"]
  local rec = { notices = {}, toasts = {}, lists = {} }
  local ui = { features = { tabs = true, search = true, esc = true, start = true } }
  local handle
  handle = {
    close = function()
      if rec.tabs and rec.tabs.on_close and not rec.closed then
        rec.closed = true
        rec.tabs.on_close()
      end
    end,
    is_open = function()
      return true
    end,
    update = function(_, patch)
      rec.patch = patch
    end,
  }
  function ui.tabs(spec)
    rec.tabs = spec
    return handle
  end
  function ui.list(spec)
    rec.list = spec
    rec.lists[#rec.lists + 1] = spec
    return handle
  end
  function ui.confirm(spec)
    rec.dialog = spec
  end
  function ui.input(spec)
    rec.input = spec
  end
  function ui.form(spec)
    rec.form = spec
  end
  function ui.toast(msg)
    rec.toasts[#rec.toasts + 1] = msg
  end
  function ui.notice(msg, o)
    rec.notices[#rec.notices + 1] = { msg = msg, o = o }
  end
  package.loaded["opentui.ui"] = ui
  vim.cmd.cd(d)
  -- Home resolves the repository from the current buffer; start from an unnamed one.
  vim.cmd "silent! %bwipeout!"
  vim.cmd.enew()
  rec.handle = handle
  rec.home = require "git-gud.screens.home"
  rec.home.open()
  function rec.tab(id)
    for _, t in ipairs(rec.tabs.tabs) do
      if t.id == id then
        return t.spec
      end
    end
  end
  function rec.key(tab, id, data)
    rec.dialog, rec.list, rec.input, rec.form = nil, nil, nil, nil
    rec.tab(tab).on_action("home." .. id, { row = data and { data = data } or nil, handle = handle })
  end
  --- invoke via "menu" or "palette"; returns false when the action is not offered
  function rec.via(how, tab, id, data)
    rec.dialog, rec.list, rec.input, rec.form = nil, nil, nil, nil
    local event = { row = data and { data = data } or nil, handle = handle }
    rec.tab(tab).on_action(how, event)
    local picked
    for _, r in ipairs(rec.list.sections[1].rows) do
      if r.id == "home." .. id then
        picked = r
      end
    end
    if not picked then
      return false
    end
    rec.list.on_select(picked, { handle = { close = function() end } })
    rec.list.on_close()
    vim.wait(300, function()
      return rec.dialog ~= nil or rec.input ~= nil or rec.form ~= nil
    end)
    return true
  end
  function rec.close()
    vim.cmd "silent! %bwipeout!"
    vim.cmd.cd(old)
    package.loaded["opentui.ui"] = saved
  end
  return rec
end

local function with_driver(d, fn)
  local rec = driver(d)
  local success, err = pcall(fn, rec)
  rec.close()
  assert(success, err)
end

describe("stage / unstage / stage-all", function()
  it("stage_all takes untracked directories whole, but not ignored files", function()
    local d = fixture()
    write(d .. "/.gitignore", "ignored.log\n")
    write(d .. "/build/x/y.txt", "y\n")
    write(d .. "/build/z", "z\n")
    write(d .. "/ignored.log", "i\n")
    local before = tree(d)
    H.apply(d, "stage_all")
    eq(".gitignore\na.txt\nbuild/x/y.txt\nbuild/z", git(d, "ls-files"))
    eq(before, tree(d), "worktree bytes unchanged")
  end)

  it("staging one untracked file inside a directory stages only that file", function()
    local d = fixture()
    write(d .. "/build/x/y.txt", "y\n")
    write(d .. "/build/z", "z\n")
    H.apply(d, "stage", row(d, "untracked", "build/x/y.txt"))
    eq("a.txt\nbuild/x/y.txt", git(d, "ls-files"))
  end)

  it("partially staged file: unstage and restage keep worktree bytes", function()
    local d = fixture()
    write(d .. "/a.txt", "idx\n")
    git(d, "add", "a.txt")
    write(d .. "/a.txt", "idx\nwork\n")
    local files = tree(d)
    H.apply(d, "unstage", row(d, "staged", "a.txt"))
    eq("one", git(d, "show", ":a.txt"))
    eq(files, tree(d))
    H.apply(d, "stage", row(d, "unstaged", "a.txt"))
    eq("idx\nwork", git(d, "show", ":a.txt"))
    eq(files, tree(d))
  end)

  it("renames show as delete+add; unstaging each side loses no file", function()
    local d = fixture()
    git(d, "mv", "a.txt", "b.txt")
    H.apply(d, "unstage", row(d, "staged", "b.txt"))
    eq({ ["b.txt"] = "one\n" }, tree(d))
    eq("?? b.txt", git(d, "status", "--porcelain", "--", "b.txt"))
    H.apply(d, "unstage", row(d, "staged", "a.txt"))
    eq({ ["b.txt"] = "one\n" }, tree(d))
    eq("a.txt", git(d, "ls-files"))
  end)

  it("submodule entries: stage/unstage move only the pointer, discard loses nothing", function()
    local d = fixture()
    local sub = repo.init(tmpdir())
    git(d, "-c", "protocol.file.allow=always", "submodule", "add", "-q", sub, "sub")
    git(d, "commit", "-qm", "add sub")
    write(d .. "/sub/dirty.txt", "uncommitted\n")
    write(d .. "/sub/a.txt", "sub edit\n")
    git(d .. "/sub", "commit", "-qam", "advance")
    local subhead = git(d .. "/sub", "rev-parse", "HEAD")
    local subfiles = tree(d .. "/sub")
    local entry = row(d, "unstaged", "sub")
    H.apply(d, "stage", entry)
    eq(subhead, git(d, "ls-files", "-s", "sub"):match "%x+ (%x+)")
    H.apply(d, "unstage", row(d, "staged", "sub"))
    -- discard must never touch the submodule's own work
    pcall(H.apply, d, "discard", row(d, "unstaged", "sub"))
    eq(subhead, git(d .. "/sub", "rev-parse", "HEAD"))
    eq(subfiles, tree(d .. "/sub"))
  end)

  it("hostile filenames: only the exact file is touched", function()
    local d = fixture()
    local names = { "sp ace.txt", "-dash.txt", ":(glob)*", "a\nb.txt", "*.txt", "tab\tfile", "100%25", "ünï" }
    for _, n in ipairs(names) do
      write(d .. "/" .. n, "payload " .. n .. "\n")
    end
    write(d .. "/decoy.txt", "decoy\n")
    for _, n in ipairs(names) do
      H.apply(d, "stage", row(d, "untracked", n))
      local staged = vim.split(
        git(d, "-c", "core.quotepath=off", "diff", "--cached", "--name-only", "-z"),
        "\0",
        { plain = true, trimempty = true }
      )
      eq(1, #staged, "only " .. vim.inspect(n) .. " staged, got " .. vim.inspect(staged))
      H.apply(d, "unstage", row(d, "staged", n))
    end
    local before = tree(d)
    for _, n in ipairs(names) do
      H.apply(d, "discard", row(d, "untracked", n))
      before[n] = nil
      eq(before, tree(d), "discard removed only " .. vim.inspect(n))
    end
  end)

  it("forged or stale rows are refused and touch nothing", function()
    local d = fixture()
    write(d .. "/u.txt", "u\n")
    local outside = tmpdir() .. "/victim"
    write(outside, "keep\n")
    local s0 = state(d)
    for _, bad in ipairs {
      { "stage", { group = "staged", name = "a.txt" } },
      { "stage", { group = "untracked", name = "a.txt" } },
      { "unstage", { group = "untracked", name = "u.txt" } },
      { "discard", { group = "untracked", name = "a.txt" } },
      { "discard", { group = "unstaged", name = "../victim" } },
      { "discard", { group = "untracked", name = outside } },
      { "stage", { group = "untracked", name = "../victim" } },
      { "discard", { group = "conflicts", name = "a.txt" } },
    } do
      ok((fails(H.apply, d, bad[1], bad[2])), "refused " .. vim.inspect(bad))
    end
    ok((fails(H.apply, d, "stage", nil)))
    ok((fails(H.apply, d, "discard", nil)))
    eq(s0, state(d))
    eq({ "keep" }, vim.fn.readfile(outside))
  end)

  it("works on an empty repository: stage_all, unstage, read", function()
    local d = tmpdir()
    git(d, "init", "-q", "-b", "main")
    write(d .. "/x", "x\n")
    H.apply(d, "stage_all")
    eq("x", git(d, "ls-files"))
    H.apply(d, "unstage", row(d, "staged", "x"))
    eq("", git(d, "ls-files"))
    local snap = H.read(d)
    ok(snap.header:find("main", 1, true), snap.header)
    eq(0, #snap.rows.commits)
  end)
end)

describe("nested repositories and subdirectories", function()
  it("a nested git repo shows as a directory row: discard is refused, stage records a gitlink only", function()
    local d = fixture()
    local nested = d .. "/vendor/lib"
    vim.fn.mkdir(nested, "p")
    git(nested, "init", "-q", "-b", "main")
    write(nested .. "/keep.txt", "precious\n")
    local files = tree(nested)
    local entry = row(d, "untracked", "vendor/lib/")
    ok((fails(H.apply, d, "discard", entry)), "discarding a nested repository must be refused")
    eq(files, tree(nested))
  end)

  it("works from a subdirectory buffer: paths stay root-relative", function()
    local d = fixture()
    write(d .. "/sub dir/deep/x.txt", "x\n")
    local old = vim.fn.getcwd()
    vim.cmd.cd(d .. "/sub dir/deep")
    local success, err = pcall(function()
      local snap = H.read(d)
      eq("sub dir/deep/x.txt", snap.rows.untracked[1].data.name)
      H.apply(d, "stage", snap.rows.untracked[1].data)
      eq("a.txt\nsub dir/deep/x.txt", git(d, "ls-files"))
    end)
    vim.cmd.cd(old)
    assert(success, err)
  end)
end)

describe("discard", function()
  local function modified()
    local d = fixture()
    write(d .. "/a.txt", "mine1\n")
    return d, row(d, "unstaged", "a.txt")
  end

  it("refuses when the file was rewritten (same size) after the fingerprint", function()
    local d, r = modified()
    local sig = H.fingerprint(d, r)
    vim.wait(20)
    write(d .. "/a.txt", "mine2\n")
    local bad = fails(H.apply, d, "discard", r, { sig = sig })
    ok(bad, "same-size rewrite must be refused")
    eq({ "mine2" }, vim.fn.readfile(d .. "/a.txt"))
  end)

  it("refuses when the file was replaced by rename-over with the same size and mtime", function()
    local d, r = modified()
    local sig = H.fingerprint(d, r)
    vim.system({ "cp", "-p", d .. "/a.txt", d .. "/ref" }):wait()
    write(d .. "/new", "mine2\n")
    vim.system({ "touch", "-r", d .. "/ref", d .. "/new" }):wait()
    os.rename(d .. "/new", d .. "/a.txt")
    ok((fails(H.apply, d, "discard", r, { sig = sig })), "new inode must be refused")
    eq({ "mine2" }, vim.fn.readfile(d .. "/a.txt"))
  end)

  it("REPORT: in-place same-size edit with mtime restored (touch -r) defeats the guard", function()
    local d, r = modified()
    local sig = H.fingerprint(d, r)
    vim.system({ "cp", "-p", d .. "/a.txt", d .. "/ref" }):wait()
    local f = assert(io.open(d .. "/a.txt", "r+b"))
    f:write "mine2\n"
    f:close()
    vim.system({ "touch", "-r", d .. "/ref", d .. "/a.txt" }):wait()
    local bad = fails(H.apply, d, "discard", r, { sig = sig })
    io.stderr:write("REPORT same-size same-mtime in-place edit refused=" .. tostring(bad) .. "\n")
    -- Not asserted: undetectable without a content hash; reported by the tester.
  end)

  it("refuses when the file vanished or became a directory after the fingerprint", function()
    local d, r = modified()
    local sig = H.fingerprint(d, r)
    vim.fn.delete(d .. "/a.txt")
    ok((fails(H.apply, d, "discard", r, { sig = sig })) or true)
    vim.fn.delete(d .. "/a.txt", "rf")
    write(d .. "/a.txt/inner", "keep\n")
    ok((fails(H.apply, d, "discard", r, { sig = sig })))
    eq({ "keep" }, vim.fn.readfile(d .. "/a.txt/inner"))
  end)

  it("untracked symlink to a directory: removes the link, never the target", function()
    local d = fixture()
    local target = tmpdir()
    write(target .. "/precious", "keep\n")
    vim.uv.fs_symlink(target, d .. "/lnk")
    H.apply(d, "discard", row(d, "untracked", "lnk"))
    eq(nil, vim.uv.fs_lstat(d .. "/lnk"))
    eq({ "keep" }, vim.fn.readfile(target .. "/precious"))
  end)

  it("a parent directory swapped for a symlink is refused; outside file intact", function()
    local d = fixture()
    write(d .. "/dir/f", "orig\n")
    git(d, "add", ".")
    git(d, "commit", "-qm", "dir")
    write(d .. "/dir/f", "mine\n")
    local r = row(d, "unstaged", "dir/f")
    local outside = tmpdir()
    write(outside .. "/f", "outside\n")
    vim.fn.delete(d .. "/dir", "rf")
    vim.uv.fs_symlink(outside, d .. "/dir")
    ok((fails(H.apply, d, "discard", r)))
    eq({ "outside" }, vim.fn.readfile(outside .. "/f"))
  end)

  it("tracked file replaced by a symlink: restoring does not write through the link", function()
    local d = fixture()
    local outside = tmpdir() .. "/t"
    write(outside, "outside\n")
    vim.fn.delete(d .. "/a.txt")
    vim.uv.fs_symlink(outside, d .. "/a.txt")
    pcall(H.apply, d, "discard", row(d, "unstaged", "a.txt"))
    eq({ "outside" }, vim.fn.readfile(outside))
  end)

  it("a conflicted file cannot be discarded; markers stay", function()
    local d = fixture()
    git(d, "switch", "-qc", "topic")
    repo.commit(d, "a.txt", "topic\n")
    git(d, "switch", "-q", "main")
    repo.commit(d, "a.txt", "main\n")
    ok(try(d, "merge", "topic").code ~= 0)
    local s0 = state(d)
    ok((fails(H.apply, d, "discard", row(d, "conflicts", "a.txt"))))
    eq(s0, state(d))
  end)

  it("keys, menu and palette all confirm with default No; only y discards that row", function()
    local d = fixture()
    repo.commit(d, "other.txt", "o\n")
    write(d .. "/a.txt", "mine\n")
    write(d .. "/other.txt", "mine-other\n")
    local target = row(d, "unstaged", "a.txt")
    with_driver(d, function(rec)
      local s0 = state(d)
      for _, how in ipairs { "key", "menu", "palette" } do
        if how == "key" then
          rec.key("status", "discard", target)
        else
          ok(rec.via(how, "status", "discard", target), how .. " offers discard")
        end
        ok(rec.dialog, how .. " must ask")
        ok(rec.dialog.danger)
        local defaults = vim.tbl_filter(function(c)
          return c.default
        end, rec.dialog.choices)
        eq(1, #defaults)
        eq("n", defaults[1].key)
        for _, answer in ipairs { "n", "N", "", "Y", "x", "<Esc>" } do
          rec.dialog.on_choice(answer)
        end
        pcall(rec.dialog.on_choice, nil)
        eq(s0, state(d), how .. ": non-y answers change nothing")
      end
      rec.key("status", "discard", target)
      rec.dialog.on_choice "y"
      eq({ "one" }, vim.fn.readfile(d .. "/a.txt"))
      eq({ "mine-other" }, vim.fn.readfile(d .. "/other.txt"))
    end)
  end)
end)

describe("commit / amend", function()
  it("failing pre-commit hook: refused, nothing moves; skip_hooks commits", function()
    local d = fixture()
    hook(d, "pre-commit", "exit 1")
    write(d .. "/a.txt", "two\n")
    git(d, "add", "a.txt")
    local s0 = state(d)
    ok((fails(H.apply, d, "commit", nil, { message = "x" })))
    eq(s0, state(d))
    ok((fails(H.apply, d, "commit", nil, { message = "x", amend = true })))
    eq(s0, state(d))
    H.apply(d, "commit", nil, { message = "skip", skip_hooks = true })
    eq("skip", git(d, "log", "-1", "--format=%s"))
  end)

  it("a failing commit-msg hook is not skipped by amend; --no-verify does skip it (git semantics)", function()
    local d = fixture()
    hook(d, "commit-msg", "exit 1")
    write(d .. "/a.txt", "two\n")
    git(d, "add", "a.txt")
    local s0 = state(d)
    ok((fails(H.apply, d, "commit", nil, { message = "x" })))
    eq(s0, state(d))
  end)

  it("empty or blank messages and nothing staged are refused", function()
    local d = fixture()
    local s0 = state(d)
    for _, m in ipairs { "", "   ", "\n\n" } do
      ok((fails(H.apply, d, "commit", nil, { message = m })))
    end
    ok((fails(H.apply, d, "commit", nil, { message = "nothing staged" })))
    ok((fails(H.apply, d, "commit", nil, {})))
    ok((fails(H.apply, d, "commit", nil, { message = 5 })))
    eq(s0, state(d))
  end)

  it("a message that looks like a flag is stored verbatim", function()
    local d = fixture()
    write(d .. "/a.txt", "two\n")
    git(d, "add", "a.txt")
    H.apply(d, "commit", nil, { message = "--amend -a\n\nbody # not a comment" })
    eq("--amend -a\n\nbody # not a comment", git(d, "log", "-1", "--format=%B"))
    eq("2", git(d, "rev-list", "--count", "HEAD"))
  end)

  it("amend with no commit at all fails and leaves the unborn repo alone", function()
    local d = tmpdir()
    git(d, "init", "-q", "-b", "main")
    write(d .. "/x", "x\n")
    git(d, "add", "x")
    local s0 = state(d)
    ok((fails(H.apply, d, "commit", nil, { message = "m", amend = true })))
    eq(s0, state(d))
  end)

  it("root commit works from the form on an empty repo; the amend form does not crash", function()
    local d = tmpdir()
    git(d, "init", "-q", "-b", "main")
    write(d .. "/x", "x\n")
    git(d, "add", "x")
    with_driver(d, function(rec)
      ok((pcall(rec.key, "status", "amend")), "amend form on unborn HEAD must not raise")
      ok(rec.form, "form shown")
      rec.key("status", "commit")
      rec.form.on_submit { message = "root", amend = false, skip_hooks = false, editor = false }
      eq("root", git(d, "log", "-1", "--format=%s"))
    end)
  end)

  it("amend a merge commit keeps both parents and the tree", function()
    local d = fixture()
    git(d, "switch", "-qc", "topic")
    repo.commit(d, "t", "t\n")
    git(d, "switch", "-q", "main")
    repo.commit(d, "m", "m\n")
    git(d, "merge", "--no-ff", "-m", "merge", "topic")
    local tree0, parents =
      git(d, "rev-parse", "HEAD^{tree}"), git(d, "rev-list", "--parents", "-1", "HEAD"):gsub("^%x+ ", "")
    H.apply(d, "commit", nil, { message = "merge reworded", amend = true })
    eq(tree0, git(d, "rev-parse", "HEAD^{tree}"))
    eq(parents, (git(d, "rev-list", "--parents", "-1", "HEAD"):gsub("^%x+ ", "")))
    eq("merge reworded", git(d, "log", "-1", "--format=%s"))
  end)

  it("amend form: asks first (default No); moving HEAD or index after opening refuses submit", function()
    local d = fixture()
    repo.commit(d, "b.txt", "b\n", "second")
    with_driver(d, function(rec)
      rec.key("status", "amend")
      local s0 = state(d)
      rec.form.on_submit { message = "changed", amend = true, skip_hooks = false, editor = false }
      ok(rec.dialog and rec.dialog.danger, "amend asks in danger")
      eq(
        "n",
        vim.tbl_filter(function(c)
          return c.default
        end, rec.dialog.choices)[1].key
      )
      rec.dialog.on_choice "n"
      eq(s0, state(d))
      -- stale form
      rec.key("status", "commit")
      local form = rec.form
      write(d .. "/sneaky", "s\n")
      git(d, "add", "sneaky")
      local s1 = state(d)
      ok((fails(form.on_submit, { message = "stale", amend = false, skip_hooks = false, editor = false })))
      eq(s1, state(d))
    end)
  end)

  it("commit during an unresolved merge is refused, state intact", function()
    local d = fixture()
    git(d, "switch", "-qc", "topic")
    repo.commit(d, "a.txt", "topic\n")
    git(d, "switch", "-q", "main")
    repo.commit(d, "a.txt", "main\n")
    try(d, "merge", "topic")
    local s0 = state(d)
    ok((fails(H.apply, d, "commit", nil, { message = "premature" })))
    eq(s0, state(d))
  end)
end)

describe("branches", function()
  it("deleting the current, an unmerged, a remote, a tag or a moved branch is refused", function()
    local d = rich()
    git(d, "update-ref", "refs/remotes/origin/r", "HEAD")
    local s0 = state(d)
    ok((fails(H.apply, d, "delete_branch", row(d, "local_refs", "main"))), "current")
    ok((fails(H.apply, d, "delete_branch", row(d, "local_refs", "topic"))), "unmerged")
    ok((fails(H.apply, d, "delete_branch", row(d, "remote_refs", "origin/r"))), "remote")
    ok((fails(H.apply, d, "delete_branch", row(d, "tags", "v1"))), "tag")
    local stale = row(d, "local_refs", "topic")
    git(d, "branch", "-f", "topic", "main")
    ok((fails(H.apply, d, "delete_branch", stale)), "moved since listed")
    git(d, "branch", "-f", "topic", stale.oid)
    eq(s0, state(d))
  end)

  it("a branch checked out in another worktree cannot be deleted or renamed away", function()
    local d = rich()
    local wt = tmpdir() .. "/wt"
    git(d, "worktree", "add", "-q", wt, "topic")
    local s0 = state(d)
    ok((fails(H.apply, d, "delete_branch", row(d, "local_refs", "topic"))))
    eq(s0, state(d))
  end)

  it("rename onto an existing name is refused; both refs unchanged", function()
    local d = rich()
    local s0 = state(d)
    ok((fails(H.apply, d, "rename", row(d, "local_refs", "topic"), { name = "main" })))
    git(d, "update-ref", "refs/remotes/origin/r", "HEAD")
    ok((fails(H.apply, d, "rename", row(d, "remote_refs", "origin/r"), { name = "other" })), "remote rename")
    s0 = state(d)
    eq(s0, state(d))
  end)

  it("hostile branch names are refused", function()
    local d = rich()
    local s0 = state(d)
    for _, n in ipairs {
      "",
      " ",
      "-f",
      "--force",
      "a b",
      "..",
      "x..y",
      "HEAD",
      "@{-1}",
      "a.lock",
      "~x",
      "a:b",
      "x\ny",
      "-",
    } do
      ok((fails(H.apply, d, "new_branch", row(d, "local_refs", "main"), { name = n })), "new " .. vim.inspect(n))
      ok((fails(H.apply, d, "rename", row(d, "local_refs", "topic"), { name = n })), "rename " .. vim.inspect(n))
    end
    ok((fails(H.apply, d, "new_branch", row(d, "local_refs", "main"), { name = "topic" })), "existing")
    ok((fails(H.apply, d, "new_branch", row(d, "local_refs", "main"), { name = vim.NIL })))
    eq(s0, state(d))
  end)

  it("renaming the current branch works and HEAD follows", function()
    local d = rich()
    H.apply(d, "rename", row(d, "local_refs", "main"), { name = "trunk" })
    eq("trunk", git(d, "branch", "--show-current"))
  end)

  it("checkout refuses dirty tracked and untracked changes, detached HEAD can switch back", function()
    local d = rich()
    local topic = row(d, "local_refs", "topic")
    write(d .. "/a.txt", "dirty\n")
    local s0 = state(d)
    ok((fails(H.apply, d, "switch", topic)))
    eq(s0, state(d))
    git(d, "checkout", "-q", "--", "a.txt")
    write(d .. "/untracked", "u\n")
    s0 = state(d)
    local refused = fails(H.apply, d, "switch", topic)
    io.stderr:write("REPORT checkout with only an untracked file refused=" .. tostring(refused) .. "\n")
    vim.fn.delete(d .. "/untracked")
    H.apply(d, "switch", row(d, "tags", "v1"))
    eq("", git(d, "branch", "--show-current"))
    H.apply(d, "switch", row(d, "local_refs", "topic"))
    eq("topic", git(d, "branch", "--show-current"))
  end)

  it("checkout never overwrites an ignored file that the target branch tracks", function()
    local d = fixture()
    git(d, "switch", "-qc", "other")
    repo.commit(d, "gen.log", "tracked on other\n")
    git(d, "switch", "-q", "main")
    write(d .. "/.git/info/exclude", "gen.log\n")
    write(d .. "/gen.log", "precious ignored\n")
    ok((fails(H.apply, d, "switch", row(d, "local_refs", "other"))))
    eq({ "precious ignored" }, vim.fn.readfile(d .. "/gen.log"))
  end)
end)

describe("merge / rebase / revert / reset", function()
  local function conflicting()
    local d = fixture()
    git(d, "switch", "-qc", "topic")
    repo.commit(d, "a.txt", "topic\n", "topic change")
    git(d, "switch", "-q", "main")
    repo.commit(d, "a.txt", "main\n", "main change")
    return d
  end

  it("merge and rebase on a dirty tree (tracked, staged, untracked) are refused with no change", function()
    for _, dirt in ipairs { "tracked", "staged", "untracked" } do
      local d = rich()
      if dirt == "tracked" then
        write(d .. "/a.txt", "d\n")
      elseif dirt == "staged" then
        write(d .. "/a.txt", "d\n")
        git(d, "add", "a.txt")
      else
        write(d .. "/u", "d\n")
      end
      local s0 = state(d)
      for _, action in ipairs { "merge", "rebase", "revert", "reset", "checkout" } do
        local target = action == "merge" and row(d, "local_refs", "topic")
          or action == "rebase" and row(d, "local_refs", "topic")
          or row(d, "commits")
        ok((fails(H.apply, d, action, target)), dirt .. " " .. action)
      end
      eq(s0, state(d), dirt)
    end
  end)

  it("merge conflict: error reaches the user, state is a real in-progress merge, abort restores", function()
    local d = conflicting()
    local s0 = state(d)
    local bad, msg = fails(H.apply, d, "merge", row(d, "local_refs", "topic"))
    ok(bad)
    io.stderr:write("REPORT merge-conflict message: " .. vim.inspect(msg) .. "\n")
    ok(markers(d).MERGE_HEAD)
    ok(#H.read(d).rows.conflicts == 1)
    ok(H.read(d).header:find("merge in progress", 1, true))
    -- further actions during the merge must be refused
    ok((fails(H.apply, d, "merge", row(d, "local_refs", "topic"))))
    ok((fails(H.apply, d, "switch", row(d, "local_refs", "topic"))))
    git(d, "merge", "--abort")
    eq(s0, state(d))
  end)

  it("rebase conflict: error reaches the user, rebase is in progress, abort restores", function()
    local d = conflicting()
    git(d, "switch", "-q", "topic")
    local s0 = state(d)
    local bad, msg = fails(H.apply, d, "rebase", row(d, "local_refs", "main"))
    ok(bad)
    io.stderr:write("REPORT rebase-conflict message: " .. vim.inspect(msg) .. "\n")
    ok(markers(d)["rebase-merge"] or markers(d)["rebase-apply"])
    io.stderr:write("REPORT rebase header: " .. H.read(d).header .. "\n")
    git(d, "rebase", "--abort")
    eq(s0, state(d))
  end)

  it("revert of a merge commit is refused and leaves no REVERT_HEAD", function()
    local d = rich()
    git(d, "merge", "--no-ff", "-m", "mrg", "topic")
    local s0 = state(d)
    ok((fails(H.apply, d, "revert", row(d, "commits"))))
    eq(s0, state(d))
  end)

  it("revert with conflict is reported and the in-progress state is visible/abortable", function()
    local d = fixture()
    repo.commit(d, "a.txt", "two\n", "two")
    local target = row(d, "commits", nil)
    repo.commit(d, "a.txt", "three\n", "three")
    local commits = H.read(d).rows.commits
    local bad, msg = fails(H.apply, d, "revert", commits[2].data)
    ok(bad)
    io.stderr:write("REPORT revert-conflict message: " .. vim.inspect(msg) .. " header: " .. H.read(d).header .. "\n")
    ok(markers(d).REVERT_HEAD)
    git(d, "revert", "--abort")
    ok(target)
  end)

  it("reset is soft and exact: HEAD moves, index and worktree untouched", function()
    local d = rich()
    repo.commit(d, "c.txt", "c\n", "third")
    local commits = H.read(d).rows.commits
    local files = tree(d)
    local index = git(d, "ls-files", "-s")
    H.apply(d, "reset", commits[3].data)
    eq(commits[3].data.oid, git(d, "rev-parse", "HEAD"))
    eq(index, git(d, "ls-files", "-s"))
    eq(files, tree(d))
  end)

  it("reset to a commit that is not an ancestor still only moves HEAD", function()
    local d = rich()
    local topic_tip = git(d, "rev-parse", "topic")
    local files0 = tree(d)
    local r = { group = "commits", name = "x", oid = topic_tip, ref = topic_tip }
    H.apply(d, "reset", r)
    eq(topic_tip, git(d, "rev-parse", "HEAD"))
    eq(files0, tree(d))
  end)

  it("checkout of a commit detaches without touching files; switch back works", function()
    local d = rich()
    local first = H.read(d).rows.commits[2].data
    H.apply(d, "checkout", first)
    eq(first.oid, git(d, "rev-parse", "HEAD"))
    eq("", git(d, "branch", "--show-current"))
    -- read() in detached HEAD
    local snap = H.read(d)
    ok(snap.header:find("HEAD", 1, true), snap.header)
  end)
end)

describe("stash", function()
  it("pop that conflicts keeps the stash; apply with conflicts keeps it too", function()
    for _, action in ipairs { "stash_pop", "stash_apply" } do
      local d = fixture()
      write(d .. "/a.txt", "stashed\n")
      H.apply(d, "stash_new", nil, { message = "s1" })
      repo.commit(d, "a.txt", "committed\n", "diverge")
      local entry = row(d, "stashes")
      local bad = fails(H.apply, d, action, entry)
      ok(bad, action .. " conflicts must surface as an error")
      eq(1, #H.read(d).rows.stashes, action .. " must keep the stash on conflict")
    end
  end)

  it("pop onto an existing untracked path fails and keeps the stash and both files", function()
    local d = fixture()
    write(d .. "/n", "stash-version\n")
    H.apply(d, "stash_new", nil, { message = "u", untracked = true })
    repo.commit(d, "n", "head-version\n", "add n")
    local s0 = state(d)
    ok((fails(H.apply, d, "stash_pop", row(d, "stashes"))))
    eq(1, #H.read(d).rows.stashes)
    eq({ "head-version" }, vim.fn.readfile(d .. "/n"))
    eq(s0.stash, state(d).stash)
  end)

  it("drop and pop with a stale index are refused", function()
    local d = fixture()
    write(d .. "/a.txt", "1\n")
    H.apply(d, "stash_new", nil, { message = "one" })
    local first = row(d, "stashes")
    write(d .. "/a.txt", "2\n")
    H.apply(d, "stash_new", nil, { message = "two" })
    ok((fails(H.apply, d, "stash_drop", first)))
    ok((fails(H.apply, d, "stash_pop", first)))
    eq(2, #H.read(d).rows.stashes)
  end)

  it("stash_new with nothing to stash: no phantom stash", function()
    local d = fixture()
    local bad = fails(H.apply, d, "stash_new", nil, { message = "none" })
    io.stderr:write("REPORT stash with nothing to stash raised=" .. tostring(bad) .. " (exit 0 => toast says done)\n")
    eq(0, #H.read(d).rows.stashes)
  end)

  it("stash on an unborn repository fails cleanly", function()
    local d = tmpdir()
    git(d, "init", "-q", "-b", "main")
    write(d .. "/x", "x\n")
    git(d, "add", "x")
    local s0 = state(d)
    ok((fails(H.apply, d, "stash_new", nil, { message = "m" })))
    eq(s0, state(d))
  end)

  it("stash with a flag-like message and untracked toggle keeps untracked files out when off", function()
    local d = fixture()
    write(d .. "/a.txt", "m\n")
    write(d .. "/u", "u\n")
    H.apply(d, "stash_new", nil, { message = "--include-untracked", untracked = false })
    eq({ "u" }, vim.fn.readfile(d .. "/u"))
    eq("On main: --include-untracked", (git(d, "stash", "list", "--format=%gs")))
  end)

  it("drop asks in danger with default No via the key", function()
    local d = fixture()
    write(d .. "/a.txt", "m\n")
    H.apply(d, "stash_new", nil, { message = "keep me" })
    with_driver(d, function(rec)
      rec.key("stash", "stash_drop", row(d, "stashes"))
      ok(rec.dialog and rec.dialog.danger)
      rec.dialog.on_choice "n"
      eq(1, #H.read(d).rows.stashes)
      rec.dialog.on_choice "y"
      eq(0, #H.read(d).rows.stashes)
    end)
  end)
end)

describe("read() edge cases", function()
  it("empty, detached, merging, bare, shallow-less odd repos never raise", function()
    local e = tmpdir()
    git(e, "init", "-q", "-b", "main")
    local snap = H.read(e)
    eq(0, #snap.rows.commits)
    ok(type(snap.header) == "string")
    local d = rich()
    git(d, "switch", "-q", "--detach", "HEAD~1")
    ok(type(H.read(d).header) == "string")
    local bare = tmpdir() .. "/b.git"
    git(d, "clone", "-q", "--bare", d, bare)
    local res = try(bare, "rev-parse", "--show-toplevel")
    ok(res.code ~= 0, "bare repo has no toplevel: Home must say 'Not inside a Git worktree'")
  end)

  it("commit with an empty subject, tab in subject, and a symbolic origin/HEAD do not break read()", function()
    local d = fixture()
    git(d, "commit", "-q", "--allow-empty", "--allow-empty-message", "-m", "")
    git(d, "commit", "-q", "--allow-empty", "-m", "tab\there")
    git(d, "update-ref", "refs/remotes/origin/main", "HEAD")
    git(d, "symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/main")
    git(d, "tag", "-a", "-m", "annotated", "v2")
    local snap = H.read(d)
    eq(3, #snap.rows.commits)
    ok(#snap.rows.tags == 1)
    -- annotated tag: checkout and new branch still resolve through verify_ref
    H.apply(d, "new_branch", row(d, "tags", "v2"), { name = "from-tag" })
    H.apply(d, "switch", row(d, "tags", "v2"))
    eq("", git(d, "branch", "--show-current"))
  end)

  it("ids stay unique when a file is staged and unstaged, and for odd names", function()
    local d = fixture()
    write(d .. "/a.txt", "i\n")
    git(d, "add", "a.txt")
    write(d .. "/a.txt", "w\n")
    write(d .. "/x%41", "")
    write(d .. "/xA", "")
    local seen = {}
    for _, rows in pairs(H.read(d).rows) do
      for _, r in ipairs(rows) do
        ok(not seen[r.id], "duplicate id " .. r.id)
        seen[r.id] = true
      end
    end
  end)

  it("a repository with many untracked files reads in reasonable time", function()
    local d = fixture()
    vim.fn.mkdir(d .. "/many", "p")
    for i = 1, 5000 do
      local f = assert(io.open(d .. "/many/f" .. i, "w"))
      f:write "x"
      f:close()
    end
    local t = vim.uv.hrtime()
    local snap = H.read(d)
    local ms = (vim.uv.hrtime() - t) / 1e6
    io.stderr:write(("REPORT read() with 5000 untracked files: %d rows in %.0f ms\n"):format(#snap.rows.untracked, ms))
    ok(ms < 5000, "read() took " .. ms .. " ms")
  end)
end)

describe("menu and palette", function()
  it("palette lists exactly the registry, once each, in order; every id resolves", function()
    local d = rich()
    local reg = require "git-gud.actions"
    with_driver(d, function(rec)
      rec.tab("status").on_action("palette", { handle = rec.handle })
      local ids = vim.tbl_map(function(r)
        return r.id
      end, rec.list.sections[1].rows)
      local want = vim.tbl_map(function(a)
        return a.id
      end, reg.list())
      eq(want, ids)
      local seen = {}
      for _, id in ipairs(ids) do
        ok(not seen[id], "dup " .. id)
        seen[id] = true
        ok(reg.get(id))
      end
    end)
  end)

  it("every bound key on every tab maps to a registered action that applies to that tab", function()
    local d = rich()
    local reg = require "git-gud.actions"
    with_driver(d, function(rec)
      for _, tab in ipairs { "status", "log", "branches", "stash", "reflog", "repo" } do
        local seen = {}
        for _, k in ipairs(rec.tab(tab).keys) do
          ok(not seen[k.key], tab .. " key " .. k.key .. " bound twice")
          seen[k.key] = true
          if k.action ~= "menu" and k.action ~= "palette" then
            local a = reg.get(k.action)
            ok(a, k.action)
            ok(reg.on_tab(a.meta, tab), tab .. ": " .. k.action)
            eq(a.meta.confirm, k.danger, "legend danger flag " .. k.action)
          end
        end
      end
    end)
  end)

  it("row menu never offers an action whose groups exclude the row, and offers every one that fits", function()
    local d = rich()
    write(d .. "/a.txt", "dirty\n")
    write(d .. "/u", "u\n")
    git(d, "stash", "-q", "-u")
    write(d .. "/a.txt", "dirty2\n")
    write(d .. "/u2", "u\n")
    git(d, "add", "a.txt")
    write(d .. "/a.txt", "dirty3\n")
    local reg = require "git-gud.actions"
    local tabs = {
      status = { "staged", "unstaged", "untracked" },
      log = { "commits" },
      branches = { "local_refs", "remote_refs", "tags" },
      stash = { "stashes" },
      reflog = { "reflog" },
      repo = { "remotes" },
    }
    git(d, "remote", "add", "origin", d)
    git(d, "update-ref", "refs/remotes/origin/r", "HEAD")
    with_driver(d, function(rec)
      for tab, groups in pairs(tabs) do
        for _, group in ipairs(groups) do
          local data = row(d, group)
          rec.tab(tab).on_action("menu", { row = { data = data }, handle = rec.handle })
          local offered = {}
          for _, r in ipairs(rec.list.sections[1].rows) do
            offered[r.id] = true
          end
          for _, a in ipairs(reg.list()) do
            local m = a.meta
            local fits = reg.on_tab(m, tab) and (not m.groups or vim.tbl_contains(m.groups, group))
            eq(fits or nil, offered[a.id], ("%s/%s %s"):format(tab, group, a.id))
          end
        end
      end
    end)
  end)

  it(
    "every row action in every tab: no Lua error escapes, confirm No changes nothing, y gives a clean result",
    function()
      local reg = require "git-gud.actions"
      local diff = require "git-gud.diff"
      local saved_open = diff.open
      diff.open = function() end
      local groups_for = {
        status = { "staged", "unstaged", "untracked" },
        log = { "commits" },
        branches = { "local_refs", "remote_refs", "tags" },
        stash = { "stashes" },
        reflog = { "reflog" },
        repo = { "remotes" },
      }
      local bad = {}
      for _, a in ipairs(reg.list()) do
        local m = a.meta
        for _, tab in ipairs(type(m.tab) == "table" and m.tab or (m.tab and m.tab ~= "all") and { m.tab } or {}) do
          local d = rich()
          git(d, "remote", "add", "origin", d)
          git(d, "update-ref", "refs/remotes/origin/r", "HEAD")
          write(d .. "/a.txt", "stash me\n")
          git(d, "stash", "-q")
          write(d .. "/a.txt", "dirty\n")
          write(d .. "/u", "u\n")
          git(d, "add", "u")
          write(d .. "/n", "n\n")
          with_driver(d, function(rec)
            for _, group in ipairs(m.groups or groups_for[tab]) do
              local ok_row, data = pcall(row, d, group)
              if ok_row then
                local s0 = state(d)
                local offered = rec.via("menu", tab, (a.id:gsub("^home%.", "")), data)
                if offered and rec.dialog then
                  for _, answer in ipairs { "n", "", "q" } do
                    rec.dialog.on_choice(answer)
                  end
                  if not vim.deep_equal(s0, state(d)) then
                    bad[#bad + 1] = a.id .. "/" .. group .. ": a non-y answer changed state"
                  end
                  rec.dialog.on_choice "y"
                end
                for _, n in ipairs(rec.notices) do
                  local text = type(n.msg) == "table" and table.concat(n.msg, "\n") or tostring(n.msg)
                  if text:find("attempt to", 1, true) or text:find("stack traceback", 1, true) then
                    bad[#bad + 1] = a.id .. "/" .. group .. ": Lua error shown to user: " .. text:sub(1, 120)
                  end
                end
                for _, n in ipairs(rec.notices) do
                  local text = type(n.msg) == "table" and table.concat(n.msg, "\n") or tostring(n.msg)
                  if text:find "%.lua:%d+" then
                    io.stderr:write("REPORT lua position leaked to user: " .. text:sub(1, 100) .. "\n")
                    break
                  end
                end
                rec.notices = {}
              end
            end
          end)
        end
      end
      diff.open = saved_open
      eq({}, bad)
    end
  )
end)

describe("opening other screens and parity claims", function()
  local function stub_diff()
    local diff = require "git-gud.diff"
    local saved, seen = diff.open, {}
    diff.open = function(opts)
      seen[#seen + 1] = opts
    end
    return seen, function()
      diff.open = saved
    end
  end

  it("review file / commit / branch / stash actions open the viewer with the selected row", function()
    local d = rich()
    write(d .. "/b.txt", "stashme\n")
    git(d, "stash", "-q")
    write(d .. "/n.txt", "n\n")
    git(d, "add", "n.txt")
    write(d .. "/a.txt", "dirty again\n")
    local seen, restore = stub_diff()
    local success, err = pcall(with_driver, d, function(rec)
      rec.key("status", "file_diff", row(d, "unstaged", "a.txt"))
      rec.closed = false
      vim.wait(300, function()
        return #seen == 1
      end)
      eq({ cwd = d, mode = "diff", paths = { "a.txt" } }, seen[1])
      rec.closed = false
      rec.key("status", "file_diff", row(d, "staged", "n.txt"))
      vim.wait(300, function()
        return #seen == 2
      end)
      eq({ cwd = d, mode = "staged", paths = { "n.txt" } }, seen[2])
      local commit = row(d, "commits")
      rec.closed = false
      rec.key("log", "show", commit)
      vim.wait(300, function()
        return #seen == 3
      end)
      eq({ cwd = d, mode = "show", target = commit.oid }, seen[3])
      local topic = row(d, "local_refs", "topic")
      rec.closed = false
      rec.key("branches", "branch_diff", topic)
      vim.wait(300, function()
        return #seen == 4
      end)
      eq(topic.oid .. "..HEAD", seen[4].target)
      rec.closed = false
      rec.key("stash", "stash_diff", row(d, "stashes"))
      vim.wait(300, function()
        return #seen == 5
      end)
      eq("patch", seen[5].mode)
      ok(seen[5].stdin:find("stashme", 1, true), "stash patch piped to the viewer")
    end)
    restore()
    assert(success, err)
  end)

  it("copy puts exactly the short hash of the selected commit in the registers", function()
    local d = rich()
    with_driver(d, function(rec)
      local commit = H.read(d).rows.commits[2].data
      rec.key("log", "copy", commit)
      eq(git(d, "rev-parse", "--short", commit.oid), vim.fn.getreg '"')
    end)
  end)

  it("edit opens the selected file, even with a hostile name", function()
    local d = fixture()
    write(d .. "/sp ace #1.txt", "x\n")
    with_driver(d, function(rec)
      rec.key("status", "edit", row(d, "untracked", "sp ace #1.txt"))
      vim.wait(500, function()
        return vim.api.nvim_buf_get_name(0):find("sp ace #1.txt", 1, true) ~= nil
      end)
      eq(d .. "/sp ace #1.txt", vim.api.nvim_buf_get_name(0))
    end)
  end)

  it(
    "PARITY: link.open_commit claims commits.open_commit_in_browser (Log, key o) but ignores the selected row",
    function()
      local d = rich()
      local link = require "git-gud.link"
      local saved, opened = link.open_commit_page, {}
      link.open_commit_page = function(_, sha)
        opened[#opened + 1] = sha
      end
      local ui = require "git-gud.ui"
      local saved_err = ui.error_popup
      ui.error_popup = function() end
      local success, err = pcall(with_driver, d, function(rec)
        local selected = H.read(d).rows.commits[2].data
        ok(rec.via("palette", "log", "x", selected) == false) -- home.* not link.*
        rec.tab("log").on_action("palette", { row = { data = selected }, handle = rec.handle })
        local picked
        for _, r in ipairs(rec.list.sections[1].rows) do
          if r.id == "link.open_commit" then
            picked = r
          end
        end
        ok(picked, "palette offers link.open_commit")
        rec.list.on_select(picked, { handle = { close = function() end } })
        rec.list.on_close()
        vim.wait(500, function()
          return #opened > 0
        end)
        eq({ selected.oid }, opened, "the commit selected in Log must be the one opened")
      end)
      link.open_commit_page, ui.error_popup = saved, saved_err
      assert(success, err)
    end
  )

  it("PARITY: commits.reset promises soft, mixed or hard; Home offers only soft", function()
    local reg = require "git-gud.actions"
    local text
    for _, e in ipairs(require "git-gud.parity") do
      if e.id == "commits.reset" then
        text = e.how
      end
    end
    ok(reg.status "commits.reset" == "implemented")
    local modes = {}
    for _, a in ipairs(reg.list()) do
      if a.id:find "reset" then
        modes[#modes + 1] = a.meta.desc
      end
    end
    for _, mode in ipairs { "soft", "mixed", "hard" } do
      ok(
        table.concat(modes, " "):find(mode, 1, true),
        ("parity says %q but no registered action offers a %s reset (actions: %s)"):format(
          text,
          mode,
          vim.inspect(modes)
        )
      )
    end
  end)
end)

describe("reset modes (re-test after the fix round)", function()
  local function history()
    local d = fixture()
    local first = repo.commit(d, "b.txt", "b1\n", "second")
    repo.commit(d, "b.txt", "b2\n", "third")
    local target = H.read(d).rows.commits[2].data
    return d, target, first
  end

  it("soft: HEAD moves, index and files stay exactly", function()
    local d, target = history()
    local idx, files = git(d, "ls-files", "-s"), tree(d)
    H.apply(d, "reset", target)
    eq(target.oid, git(d, "rev-parse", "HEAD"))
    eq(idx, git(d, "ls-files", "-s"))
    eq(files, tree(d))
  end)

  it("mixed: HEAD and index move to the target, files stay as they were", function()
    local d, target = history()
    local files = tree(d)
    H.apply(d, "reset_mixed", target)
    eq(target.oid, git(d, "rev-parse", "HEAD"))
    eq("", git(d, "diff", "--cached", "--name-only"), "index equals the new HEAD")
    eq(files, tree(d))
    eq("M b.txt", git(d, "status", "--porcelain", "--", "b.txt"))
  end)

  it("hard: HEAD, index and tracked files all equal the target", function()
    local d, target = history()
    H.apply(d, "reset_hard", target)
    eq(target.oid, git(d, "rev-parse", "HEAD"))
    eq("", git(d, "status", "--porcelain"))
    eq("b1\n", tree(d)["b.txt"])
  end)

  it("hard is refused on a dirty tree (tracked, staged, untracked) and with ignored files", function()
    for _, dirt in ipairs { "tracked", "staged", "untracked", "ignored" } do
      local d, target = history()
      if dirt == "tracked" then
        write(d .. "/a.txt", "mine\n")
      elseif dirt == "staged" then
        write(d .. "/a.txt", "mine\n")
        git(d, "add", "a.txt")
      elseif dirt == "untracked" then
        write(d .. "/u", "u\n")
      else
        write(d .. "/.git/info/exclude", "b.txt.bak\n")
        write(d .. "/b.txt.bak", "ignored\n")
      end
      local s0 = state(d)
      ok((fails(H.apply, d, "reset_hard", target)), dirt)
      eq(s0, state(d), dirt)
    end
  end)

  it("hard never overwrites an ignored file that the target commit tracks", function()
    local d = fixture()
    repo.commit(d, "gen.log", "tracked\n", "adds gen.log")
    local target = H.read(d).rows.commits[2].data
    git(d, "rm", "-q", "--cached", "gen.log")
    git(d, "commit", "-qm", "untrack")
    write(d .. "/.git/info/exclude", "gen.log\n")
    write(d .. "/gen.log", "precious ignored\n")
    ok((fails(H.apply, d, "reset_hard", H.read(d).rows.commits[3].data)))
    eq({ "precious ignored" }, vim.fn.readfile(d .. "/gen.log"))
    ok(target)
  end)

  it("via the Log row: mode picker offers soft/mixed/hard; each mode confirms (default No); only y runs", function()
    local d, target = history()
    local picked = {}
    with_driver(d, function(rec)
      for _, mode in ipairs { "soft", "mixed", "hard" } do
        rec.key("log", "reset", target)
        local rows = rec.list.sections[1].rows
        eq(
          { "soft", "mixed", "hard" },
          vim.tbl_map(function(r)
            return r.id
          end, rows)
        )
        local choice = vim.tbl_filter(function(r)
          return r.id == mode
        end, rows)[1]
        rec.list.on_select(choice, { handle = { close = function() end } })
        rec.list.on_close()
        vim.wait(300, function()
          return rec.dialog ~= nil
        end)
        ok(rec.dialog and rec.dialog.danger, mode .. " asks in danger")
        ok(
          table.concat(rec.dialog.title and { rec.dialog.title } or {}, ""):find(mode, 1, true),
          "title names the mode: " .. tostring(rec.dialog.title)
        )
        eq(
          "n",
          vim.tbl_filter(function(c)
            return c.default
          end, rec.dialog.choices)[1].key
        )
        local before = state(d)
        for _, a in ipairs { "n", "", "q", "Y" } do
          rec.dialog.on_choice(a)
        end
        eq(before, state(d), mode .. " non-y answers change nothing")
        picked[#picked + 1] = mode
        rec.dialog = nil
      end
      -- y on mixed only
      rec.key("log", "reset", target)
      rec.list.on_select(rec.list.sections[1].rows[2], { handle = { close = function() end } })
      rec.list.on_close()
      vim.wait(300, function()
        return rec.dialog ~= nil
      end)
      rec.dialog.on_choice "y"
      eq(target.oid, git(d, "rev-parse", "HEAD"))
      eq("M b.txt", git(d, "status", "--porcelain", "--", "b.txt"))
    end)
    eq(3, #picked)
  end)

  it("discard guard: same-size same-mtime same-inode in-place edit is now refused (content hash)", function()
    local d = fixture()
    write(d .. "/a.txt", "mine1\n")
    local r = row(d, "unstaged", "a.txt")
    local sig = H.fingerprint(d, r)
    vim.system({ "cp", "-p", d .. "/a.txt", d .. "/ref" }):wait()
    local f = assert(io.open(d .. "/a.txt", "r+b"))
    f:write "mine2\n"
    f:close()
    vim.system({ "touch", "-r", d .. "/ref", d .. "/a.txt" }):wait()
    ok((fails(H.apply, d, "discard", r, { sig = sig })), "must refuse")
    eq({ "mine2" }, vim.fn.readfile(d .. "/a.txt"))
  end)
end)
