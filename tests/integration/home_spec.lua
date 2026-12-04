local repo = require "gitrepo"
local git = repo.git
local function fixture()
  return repo.init(tmpdir())
end
local function backend()
  return require "git-gud.git.home"
end
local function row(dir, section, label)
  for _, item in ipairs(backend().read(dir).rows[section]) do
    if not label or item.label == label then
      return item.data
    end
  end
  error("missing " .. section .. " row: " .. tostring(label))
end

describe("Home mutations in throwaway repos", function()
  it("routes key, context menu and palette through default-No confirmation", function()
    local d = fixture()
    local old = vim.fn.getcwd()
    local saved = package.loaded["opentui.ui"]
    local tabs, picker, dialog
    local ui = { features = { tabs = true, search = true, esc = true, start = true } }
    local handle = {
      close = function() end,
      is_open = function()
        return true
      end,
      update = function() end,
    }
    function ui.tabs(spec)
      tabs = spec
      return handle
    end
    function ui.list(spec)
      picker = spec
      return handle
    end
    function ui.confirm(spec)
      dialog = spec
    end
    function ui.toast() end
    package.loaded["opentui.ui"] = ui
    local success, err = pcall(function()
      vim.cmd.cd(d)
      repo.write(d .. "/a.txt", "mine\n")
      require("git-gud.screens.home").open()
      local body = tabs.tabs[1].spec
      local event = { row = body.sections[2].rows[1], handle = handle }
      for _, action in ipairs { "home.discard", "menu", "palette" } do
        body.on_action(action, event)
        if action ~= "home.discard" then
          if action == "palette" then
            eq(#require("git-gud.actions").list(), #picker.sections[1].rows)
          end
          local selected
          for _, candidate in ipairs(picker.sections[1].rows) do
            if candidate.id == "home.discard" then
              selected = candidate
            end
          end
          ok(selected)
          picker.on_select(selected, event)
          picker.on_close()
          ok(vim.wait(1000, function()
            return dialog ~= nil
          end))
        end
        ok(dialog.danger)
        eq({ key = "n", label = "cancel", default = true }, dialog.choices[2])
        dialog.on_choice "n"
        eq({ "mine" }, vim.fn.readfile(d .. "/a.txt"))
        dialog = nil
      end
      body.on_action("home.discard", event)
      repo.write(d .. "/a.txt", "edited by another process\n")
      ui.notice = function() end
      dialog.on_choice "y"
      eq({ "edited by another process" }, vim.fn.readfile(d .. "/a.txt"))
      body.on_action("home.discard", event)
      dialog.on_choice "y"
      eq({ "one" }, vim.fn.readfile(d .. "/a.txt"))
    end)
    vim.cmd.cd(old)
    package.loaded["opentui.ui"] = saved
    assert(success, err)
  end)

  it("stages and unstages just the literal path on unborn HEAD", function()
    local d = tmpdir()
    git(d, "init", "-q", "-b", "main")
    for _, p in ipairs { ":(glob)*", "other" } do
      repo.write(d .. "/" .. p, "new\n")
    end
    backend().apply(d, "stage", row(d, "untracked", ":(glob)*"))
    eq(":(glob)*", git(d, "diff", "--cached", "--name-only"))
    backend().apply(d, "unstage", row(d, "staged"))
    eq("", git(d, "ls-files"))
    backend().apply(d, "stage_all")
    eq(":(glob)*\nother", git(d, "ls-files"))
  end)

  it("only skips pre-commit checks if the toggle is set", function()
    local d = fixture()
    local hook = d .. "/.git/hooks/pre-commit"
    repo.write(hook, "#!/bin/sh\nexit 1\n")
    assert(vim.uv.fs_chmod(hook, 493))
    repo.write(d .. "/a.txt", "staged\n")
    git(d, "add", "--", "a.txt")
    local before = git(d, "rev-parse", "HEAD")
    ok(not pcall(backend().apply, d, "commit", nil, { message = "blocked" }))
    eq(before, git(d, "rev-parse", "HEAD"))
    backend().apply(d, "commit", nil, { message = "explicit skip", skip_hooks = true })
    eq("explicit skip", git(d, "log", "-1", "--format=%s"))
  end)

  it("discards unstaged changes only, preserving index and HEAD", function()
    local d = fixture()
    repo.write(d .. "/a.txt", "index\n")
    git(d, "add", ".")
    repo.write(d .. "/a.txt", "worktree\n")
    ok(not pcall(backend().apply, d, "discard", row(d, "staged")))
    backend().apply(d, "discard", row(d, "unstaged"))
    eq({ "index" }, vim.fn.readfile(d .. "/a.txt"))
    eq("index", git(d, "show", ":a.txt"))
    eq("one", git(d, "show", "HEAD:a.txt"))
  end)

  it("does not delete a formerly untracked file after another process stages it", function()
    local d = fixture()
    repo.write(d .. "/new", "precious\n")
    local old = row(d, "untracked")
    git(d, "add", "new")
    ok(not pcall(backend().apply, d, "discard", old))
    eq({ "precious" }, vim.fn.readfile(d .. "/new"))
  end)

  it("never replaces a directory of untracked children when restoring a deleted file", function()
    local d = fixture()
    vim.fn.delete(d .. "/a.txt")
    repo.write(d .. "/a.txt/precious", "keep\n")
    ok(not pcall(backend().apply, d, "discard", row(d, "unstaged", "a.txt")))
    eq({ "keep" }, vim.fn.readfile(d .. "/a.txt/precious"))
  end)

  it("checking out a remote creates a tracking branch; tags detach", function()
    local d = repo.with_origin(tmpdir())
    git(d, "update-ref", "refs/remotes/origin/topic", "HEAD")
    git(d, "tag", "v1")
    backend().apply(d, "switch", row(d, "remote_refs", "origin/topic"))
    eq("topic", git(d, "branch", "--show-current"))
    eq("origin/topic", git(d, "rev-parse", "--abbrev-ref", "@{upstream}"))
    backend().apply(d, "switch", row(d, "tags", "v1"))
    eq("", git(d, "branch", "--show-current"))
  end)

  it("refuses deletion of an unmerged branch even after confirmation", function()
    local d = fixture()
    git(d, "switch", "-qc", "topic")
    local oid = repo.commit(d, "unmerged", "keep\n")
    git(d, "switch", "main")
    ok(not pcall(backend().apply, d, "delete_branch", row(d, "local_refs", "topic")))
    eq(oid, git(d, "rev-parse", "topic"))
  end)

  it("commits and amends without appending another commit", function()
    local d = fixture()
    repo.write(d .. "/a.txt", "two\n")
    git(d, "add", ".")
    backend().apply(d, "commit", nil, { message = "second" })
    eq("two", git(d, "show", "HEAD:a.txt"))
    backend().apply(d, "commit", nil, { message = "amended", amend = true, skip_hooks = true })
    eq("amended", git(d, "log", "-1", "--format=%s"))
    eq("2", git(d, "rev-list", "--count", "HEAD"))
  end)

  it("creates, renames, switches to and deletes a merged local branch", function()
    local d = fixture()
    backend().apply(d, "new_branch", row(d, "local_refs"), { name = "feature" })
    backend().apply(d, "rename", row(d, "local_refs", "feature"), { name = "renamed" })
    backend().apply(d, "switch", row(d, "local_refs", "renamed"))
    eq("renamed", git(d, "branch", "--show-current"))
    backend().apply(d, "switch", row(d, "local_refs", "main"))
    backend().apply(d, "delete_branch", row(d, "local_refs", "renamed"))
    eq("* main", git(d, "branch"))
    ok(not pcall(backend().apply, d, "new_branch", nil, { name = "--force" }))
  end)

  it("refuses dirty checkout and reset; checkout of a commit detaches", function()
    local d = fixture()
    local first = row(d, "commits")
    repo.commit(d, "a.txt", "two\n")
    repo.write(d .. "/a.txt", "mine\n")
    for _, action in ipairs { "checkout", "reset" } do
      ok(not pcall(backend().apply, d, action, first))
    end
    eq({ "mine" }, vim.fn.readfile(d .. "/a.txt"))
    git(d, "restore", "--", "a.txt")
    backend().apply(d, "checkout", first)
    eq("", git(d, "branch", "--show-current"))
    eq(first.oid, git(d, "rev-parse", "HEAD"))
  end)

  it("starts a merge and rebase, reverts a commit, and resets softly", function()
    local d = fixture()
    git(d, "switch", "-qc", "topic")
    repo.commit(d, "topic", "topic\n")
    git(d, "switch", "main")
    backend().apply(d, "merge", row(d, "local_refs", "topic"))
    eq("topic", git(d, "show", "HEAD:topic"))
    backend().apply(d, "revert", row(d, "commits"))
    eq(0, vim.fn.filereadable(d .. "/topic"))
    backend().apply(d, "switch", row(d, "local_refs", "topic"))
    backend().apply(d, "rebase", row(d, "local_refs", "main"))
    eq(git(d, "rev-parse", "main"), git(d, "rev-parse", "HEAD"))
    local commits = backend().read(d).rows.commits
    backend().apply(d, "reset", commits[2].data)
    eq(commits[2].data.oid, git(d, "rev-parse", "HEAD"))
    eq("D\ttopic", git(d, "diff", "--cached", "--name-status"))
  end)

  it("creates, applies, pops and drops the selected stash, refusing shifted indices", function()
    local d = fixture()
    repo.write(d .. "/new", "precious\n")
    backend().apply(d, "stash_new", nil, { message = "first", untracked = true })
    local first = row(d, "stashes")
    eq(0, vim.fn.filereadable(d .. "/new"))
    backend().apply(d, "stash_apply", first)
    eq({ "precious" }, vim.fn.readfile(d .. "/new"))
    repo.write(d .. "/new", "second\n")
    backend().apply(d, "stash_new", nil, { message = "second", untracked = true })
    ok(not pcall(backend().apply, d, "stash_drop", first))
    eq(2, #backend().read(d).rows.stashes)
    backend().apply(d, "stash_pop", row(d, "stashes"))
    eq({ "second" }, vim.fn.readfile(d .. "/new"))
    backend().apply(d, "stash_drop", row(d, "stashes"))
    eq("", git(d, "stash", "list"))
  end)
  it("resets mixed (index cleared, files kept) and hard (files reset) on a clean tree", function()
    local d = fixture()
    repo.commit(d, "b.txt", "b\n", "second")
    local first = row(d, "commits", nil)
    local commits = backend().read(d).rows.commits
    backend().apply(d, "reset_mixed", commits[2].data)
    eq(commits[2].data.oid, git(d, "rev-parse", "HEAD"))
    eq("", git(d, "diff", "--cached", "--name-only"))
    eq("b.txt", git(d, "ls-files", "--others", "--exclude-standard"))
    eq(0, vim.fn.filereadable(d .. "/b.txt") - 1)
    git(d, "add", "b.txt")
    git(d, "commit", "-qm", "again")
    commits = backend().read(d).rows.commits
    backend().apply(d, "reset_hard", commits[2].data)
    eq(commits[2].data.oid, git(d, "rev-parse", "HEAD"))
    eq(0, vim.fn.filereadable(d .. "/b.txt"))
    ok(first)
  end)

  it("refuses every reset mode on a dirty tree and a hard reset over an ignored file", function()
    local d = fixture()
    repo.commit(d, "b.txt", "b\n", "second")
    local target = backend().read(d).rows.commits[2].data
    repo.write(d .. "/a.txt", "mine\n")
    for _, action in ipairs { "reset", "reset_mixed", "reset_hard" } do
      ok(not pcall(backend().apply, d, action, target), action)
    end
    eq({ "mine" }, vim.fn.readfile(d .. "/a.txt"))
    git(d, "restore", "--", "a.txt")
    repo.write(d .. "/.git/info/exclude", "keep.log\n")
    repo.write(d .. "/keep.log", "precious\n")
    ok(not pcall(backend().apply, d, "reset_hard", target))
    eq({ "precious" }, vim.fn.readfile(d .. "/keep.log"))
  end)

  it("shows git's own words without a Lua position, and the in-progress banner", function()
    local d = fixture()
    git(d, "switch", "-qc", "topic")
    repo.commit(d, "a.txt", "topic\n", "topic edit")
    git(d, "switch", "-q", "main")
    repo.commit(d, "a.txt", "main\n", "main edit")
    local success, err = pcall(backend().apply, d, "merge", row(d, "local_refs", "topic"))
    ok(not success)
    ok(err:find("CONFLICT", 1, true), err)
    eq(nil, err:find "%.lua:%d+")
    ok(backend().read(d).header:find("merge in progress", 1, true))
    local _, refused = pcall(backend().apply, d, "switch", row(d, "local_refs", "topic"))
    eq(nil, refused:find "%.lua:%d+")
    git(d, "merge", "--abort")
    repo.commit(d, "a.txt", "three\n", "three")
    success = pcall(backend().apply, d, "revert", backend().read(d).rows.commits[2].data)
    ok(not success)
    ok(backend().read(d).header:find("revert in progress", 1, true))
  end)

  it("discard refuses a same-size rewrite even when the mtime is restored", function()
    local d = fixture()
    repo.write(d .. "/a.txt", "mine1\n")
    local r = row(d, "unstaged", "a.txt")
    local sig = backend().fingerprint(d, r)
    local before = vim.uv.fs_stat(d .. "/a.txt").mtime
    local f = assert(io.open(d .. "/a.txt", "r+b"))
    f:write "mine2\n"
    f:close()
    vim.uv.fs_utime(d .. "/a.txt", before.sec, before.sec)
    ok(not pcall(backend().apply, d, "discard", r, { sig = sig }))
    eq({ "mine2" }, vim.fn.readfile(d .. "/a.txt"))
  end)
  it("defers an error notice past the closing confirm and refocuses Home when it closes", function()
    local d = fixture()
    local old, saved = vim.fn.getcwd(), package.loaded["opentui.ui"]
    local tabs, notice, toasts, focused, dialog = nil, nil, {}, 0, nil
    local handle = {
      close = function() end,
      is_open = function()
        return true
      end,
      update = function() end,
      focus = function()
        focused = focused + 1
      end,
    }
    package.loaded["opentui.ui"] = {
      features = { tabs = true, search = true, esc = true, start = true },
      tabs = function(spec)
        tabs = spec
        return handle
      end,
      confirm = function(spec)
        dialog = spec
      end,
      toast = function(msg)
        toasts[#toasts + 1] = msg
      end,
      notice = function(msg, o)
        notice = { msg = msg, o = o }
      end,
    }
    local success, err = pcall(function()
      vim.cmd.cd(d)
      require("git-gud.screens.home").open()
      tabs.tabs[3].spec.on_action(
        "home.delete_branch",
        { row = { data = row(d, "local_refs", "main") }, handle = handle }
      )
      dialog.on_choice "y"
      eq(nil, notice, "the notice must not open inside the confirm's callback")
    end)
    ok(vim.wait(500, function()
      return notice ~= nil
    end))
    eq("error", notice.o.level)
    eq(nil, notice.msg:find "%.lua:%d+")
    eq(0, focused)
    notice.o.on_close()
    ok(vim.wait(500, function()
      return focused == 1
    end))
    vim.cmd.cd(old)
    package.loaded["opentui.ui"] = saved
    assert(success, err)
  end)
end)
