-- Phase 2b through the fake host, written by the tester: a sample of the newly claimed
-- parity ids is driven the way a user would reach it (key, row, dialog, form), and each
-- one must change the repository the way its lazygit counterpart does. Plus rule 07 and
-- the confirmation texts. Remotes are local bare repositories only.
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
local function chain()
  local d = repo.init(tmpdir())
  repo.commit(d, "a.txt", "one\ntwo\n", "c2")
  repo.commit(d, "a.txt", "one\ntwo\nthree\n", "c3")
  repo.commit(d, "a.txt", "one\ntwo\nthree\nfour\n", "c4")
  return d
end
local function wait_for(pred)
  vim.wait(800, pred, 20)
end
--- press a key that asks first, answer y, wait for the work
local function yes(rec)
  wait_for(function()
    return rec.dialog ~= nil
  end)
  ok(rec.dialog, "a confirm was expected")
  ok(rec.dialog.danger, "history and data-losing actions confirm in danger")
  rec.dialog.on_choice "y"
  vim.wait(150)
end
--- rows of the list as last drawn (the spec's own rows are only the first draw)
local function drawn(rec, section)
  for i = #rec.patches, 1, -1 do
    local sec = rec.patches[i].sections
    if sec and sec[section] then
      return sec[section].rows
    end
  end
  return nil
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
  error("no choice " .. id .. " in " .. vim.inspect(vim.tbl_map(function(r)
    return r.id
  end, rec.list.sections[1].rows)))
end

describe("tester parity sample: commits", function()
  it(
    "commits.start_interactive_rebase and commits.pick: the plan lists the range, p resets a row, start runs it",
    function()
      local d = linear()
      D.with_driver(d, function(rec)
        rec.key("log", "rebase_start", grow(d, "commits", "c3"))
        eq("git-gud.rebase-plan", rec.list.id)
        local plan = rec.list
        local function row(subject)
          for _, r in ipairs(drawn(rec, "todo") or plan.sections[1].rows) do
            if r.label:sub(-#subject) == subject then
              return r
            end
          end
        end
        plan.on_action("drop", { row = row "c4" })
        ok(row("c4").label:match "^drop", row("c4").label)
        plan.on_action("pick", { row = row "c4" })
        ok(row("c4").label:match "^pick", "p puts the commit back to pick")
        plan.on_action("drop", { row = row "c4" })
        plan.on_action("start", {})
        yes(rec)
        eq({ "c5", "c3", "c2", "first" }, history(d))
      end)
    end
  )

  it("commits.reword: confirm, then the subject input; the body stays", function()
    local d = linear(3)
    git(d, "commit", "-q", "--allow-empty", "-m", "subject", "-m", "body text")
    repo.commit(d, "z", "z\n", "tip")
    D.with_driver(d, function(rec)
      rec.key("log", "reword", grow(d, "commits", "subject"))
      yes(rec)
      wait_for(function()
        return rec.input ~= nil
      end)
      eq("subject", rec.input.default)
      rec.input.on_submit "renamed"
      vim.wait(150)
      eq({ "tip", "renamed", "c3", "c2", "first" }, history(d))
      eq("body text", git(d, "log", "-1", "--format=%b", "HEAD~1"))
    end)
  end)

  it("squash, fixup, drop, stop, move up and move down each confirm and do what they say", function()
    local cases = {
      { "squash", { "c5", "c4", "c2", "first" } },
      { "fixup", { "c5", "c4", "c2", "first" } },
      { "drop", { "c5", "c4", "c2", "first" } },
      { "move_up", { "c5", "c3", "c4", "c2", "first" } },
      { "move_down", { "c5", "c4", "c2", "c3", "first" } },
    }
    for _, c in ipairs(cases) do
      local d = linear()
      D.with_driver(d, function(rec)
        local s0 = S.state(d)
        rec.key("log", c[1], grow(d, "commits", "c3"))
        ok(rec.dialog and rec.dialog.danger, c[1] .. " confirms in danger")
        local default
        for _, ch in ipairs(rec.dialog.choices) do
          default = ch.default and ch.key or default
        end
        eq("n", default, c[1] .. " defaults to No")
        rec.dialog.on_choice "n"
        vim.wait(100)
        eq(s0, S.state(d), c[1] .. ": No changes nothing")
        rec.key("log", c[1], grow(d, "commits", "c3"))
        yes(rec)
        eq(c[2], history(d), c[1])
        eq("", git(d, "status", "--porcelain"))
      end)
    end
    local d = linear()
    D.with_driver(d, function(rec)
      rec.key("log", "stop", grow(d, "commits", "c3"))
      yes(rec)
      eq("rebase", require("git-gud.git.util").progress(d).kind)
      ok(#rec.notices > 0 or vim.wait(500, function()
        return #rec.notices > 0
      end), "the user is told it stopped")
    end)
  end)

  it(
    "commits.create_fixup_commit makes a fixup! commit from what is staged, and refuses with nothing staged",
    function()
      local d = linear()
      D.with_driver(d, function(rec)
        local row = grow(d, "commits", "c3")
        rec.key("log", "fixup_commit", row)
        vim.wait(200)
        eq({ "c5", "c4", "c3", "c2", "first" }, history(d), "nothing staged: nothing committed")
        ok(#rec.notices > 0, "the user sees why")
        write(d .. "/f3", "x3 fixed\n")
        git(d, "add", "f3")
        rec.key("log", "fixup_commit", grow(d, "commits", "c3"))
        vim.wait(200)
        eq("fixup! c3", history(d)[1])
      end)
    end
  )

  it("commits.copy_cherry_pick, paste_cherry_pick and reset_copied", function()
    local d = repo.init(tmpdir())
    git(d, "switch", "-qc", "topic")
    repo.commit(d, "t1", "1\n", "t1")
    repo.commit(d, "t2", "2\n", "t2")
    git(d, "switch", "-q", "main")
    repo.commit(d, "m", "m\n", "main change")
    git(d, "switch", "-q", "topic")
    D.with_driver(d, function(rec)
      rec.key("log", "copy_pick", grow(d, "commits", "t1"))
      rec.key("log", "copy_pick", grow(d, "commits", "t2"))
      vim.wait(100)
      rec.key("log", "reset_copied")
      eq({}, require("git-gud.git.rebase").copied(d))
      rec.key("log", "copy_pick", grow(d, "commits", "t1"))
      rec.key("log", "copy_pick", grow(d, "commits", "t2"))
      git(d, "switch", "-q", "main")
      rec.key("log", "paste")
      yes(rec)
      eq({ "t2", "t1", "main change", "first" }, history(d))
    end)
  end)

  it("commits.create_new_branch_off_of_commit: an input, then a branch at that commit, HEAD stays", function()
    local d = linear()
    D.with_driver(d, function(rec)
      local c3 = grow(d, "commits", "c3")
      rec.key("log", "branch_from", c3)
      wait_for(function()
        return rec.input ~= nil or #rec.notices > 0
      end)
      ok(rec.input, "a name prompt was expected, got: " .. vim.inspect(rec.notices))
      rec.input.on_submit "from-c3"
      vim.wait(150)
      eq(c3.oid, git(d, "rev-parse", "from-c3"))
      eq("main", git(d, "branch", "--show-current"), "creating a branch does not switch to it")
    end)
  end)

  it("commits.tag_commit: a form, then a tag on that commit", function()
    local d = linear()
    D.with_driver(d, function(rec)
      local c3 = grow(d, "commits", "c3")
      rec.key("log", "tag_commit", c3)
      rec.form.on_submit { name = "v-c3", message = "" }
      vim.wait(150)
      eq(c3.oid, git(d, "rev-parse", "v-c3^{commit}"))
    end)
  end)
end)

describe("tester parity sample: reflog and undo", function()
  it("reflog.reset (soft, mixed, hard), reflog.checkout, reflog.create_new_branch, reflog.copy_cherry_pick", function()
    for mode, check in pairs {
      soft = function(d)
        eq("x5\n", tree(d)["f5"], "soft keeps files")
        eq("f5", git(d, "diff", "--cached", "--name-only"), "soft keeps the change staged")
      end,
      mixed = function(d)
        eq("x5\n", tree(d)["f5"])
        eq("f5", git(d, "status", "--porcelain"):match "(f5)", "mixed leaves the change untracked")
      end,
      hard = function(d)
        eq(nil, tree(d)["f5"])
        eq("", git(d, "status", "--porcelain"))
      end,
    } do
      local d = linear()
      D.with_driver(d, function(rec)
        local target
        for _, r in ipairs(H.read(d).rows.reflog) do
          if r.label:find("commit: c4", 1, true) then
            target = r.data
          end
        end
        rec.key("reflog", "reset", target)
        choose(rec, mode)
        if mode == "hard" then
          yes(rec)
        else
          yes(rec)
        end
        eq("c4", history(d)[1], mode)
        check(d)
      end)
    end
    local d = linear()
    D.with_driver(d, function(rec)
      local row
      for _, r in ipairs(H.read(d).rows.reflog) do
        if r.label:find("commit: c3", 1, true) then
          row = r.data
        end
      end
      rec.key("reflog", "copy_pick", row)
      eq({ row.oid }, require("git-gud.git.rebase").copied(d))
      rec.key("reflog", "checkout", row)
      yes(rec)
      eq("", git(d, "branch", "--show-current"))
      eq(row.oid, git(d, "rev-parse", "HEAD"))
    end)
  end)

  it("reflog.create_new_branch_off_of_commit: an input, then a branch at that reflog entry", function()
    local d = linear()
    D.with_driver(d, function(rec)
      local row
      for _, r in ipairs(H.read(d).rows.reflog) do
        if r.label:find("commit: c3", 1, true) then
          row = r.data
        end
      end
      rec.key("reflog", "branch_from", row)
      wait_for(function()
        return rec.input ~= nil or #rec.notices > 0
      end)
      ok(rec.input, "a name prompt was expected, got: " .. vim.inspect(rec.notices))
      rec.input.on_submit "from-reflog"
      vim.wait(150)
      eq(row.oid, git(d, "rev-parse", "from-reflog"))
    end)
  end)

  it("global undo and redo: the key asks, No keeps everything, Yes undoes a drop and redo replays it", function()
    local d = linear()
    D.with_driver(d, function(rec)
      rec.key("log", "drop", grow(d, "commits", "c4"))
      yes(rec)
      eq({ "c5", "c3", "c2", "first" }, history(d))
      local gone = S.state(d)
      rec.key("log", "undo")
      ok(rec.dialog)
      rec.dialog.on_choice "n"
      vim.wait(100)
      eq(gone, S.state(d))
      rec.key("log", "undo")
      yes(rec)
      eq({ "c5", "c4", "c3", "c2", "first" }, history(d))
      rec.key("log", "redo")
      yes(rec)
      eq({ "c5", "c3", "c2", "first" }, history(d))
    end)
  end)

  it("the undo and redo confirms name the move they will undo or redo, not the row under the cursor", function()
    local d = linear()
    D.with_driver(d, function(rec)
      local what = require("git-gud.git.reflog").describe(d)
      ok(what and what:find("c5", 1, true), tostring(what))
      rec.key("log", "undo", grow(d, "commits", "c3"))
      ok(rec.dialog)
      local text = table.concat(rec.dialog.lines, "\n")
      ok(text:find(what, 1, true), "the confirm must say what is undone (" .. what .. ") but says: " .. text)
      ok(not text:find("c3", 1, true), "it names the selected commit c3, which the undo does not touch: " .. text)
      rec.dialog.on_choice "n"
    end)
  end)

  it("undo on a dirty tree says why and changes nothing", function()
    local d = linear()
    write(d .. "/f2", "dirty\n")
    D.with_driver(d, function(rec)
      local s0 = S.state(d)
      rec.key("log", "undo")
      yes(rec)
      vim.wait(300, function()
        return #rec.notices > 0
      end)
      ok(#rec.notices > 0 and tostring(rec.notices[1].msg):find("local changes", 1, true), vim.inspect(rec.notices))
      eq(s0, S.state(d))
    end)
  end)
end)

describe("tester parity sample: conflicts", function()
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

  it("main_panel_merging.pick_hunk, pick_both_hunks, undo, then mark resolved and continue through O", function()
    local d = conflicted()
    D.with_driver(d, function(rec)
      rec.key("status", "resolve", grow(d, "conflicts", "m.txt"))
      local screen = rec.list
      local function hunks()
        return drawn(rec, "hunks") or screen.sections[1].rows
      end
      screen.on_action("theirs", { row = hunks()[1] })
      eq(1, #hunks())
      screen.on_action("undo", {})
      eq(2, #hunks(), "undo brings the hunk back")
      screen.on_action("both", { row = hunks()[1] })
      screen.on_action("ours", { row = hunks()[1] })
      eq("A-ours\nA-theirs\nm1\nm2\nm3\nm4\nm5\nm6\nC-ours\n", tree(d)["m.txt"])
      screen.on_action("stage", {})
      vim.wait(150)
      eq("", git(d, "diff", "--name-only", "--diff-filter=U"))
      rec.key("status", "operation")
      choose(rec, "continue")
      vim.wait(300)
      ok(not require("git-gud.git.util").progress(d), "the merge finished")
      eq("A-ours\nA-theirs", git(d, "show", "HEAD:m.txt"):match "^(.-)\nm1")
    end)
  end)

  it("global view_merge_rebase_options offers continue and abort for a merge, never skip", function()
    local d = conflicted()
    D.with_driver(d, function(rec)
      rec.key("status", "operation")
      local offered = {}
      for _, r in ipairs(rec.list.sections[1].rows) do
        offered[#offered + 1] = r.id
      end
      eq({ "continue", "abort" }, offered)
      choose(rec, "abort")
      yes(rec)
      eq("", git(d, "status", "--porcelain"))
    end)
  end)

  it("the whole-file keys ask first and keep exactly one side", function()
    for key, want in pairs { ours = "A-ours", theirs = "A-theirs" } do
      local d = conflicted()
      D.with_driver(d, function(rec)
        rec.key("status", key, grow(d, "conflicts", "m.txt"))
        yes(rec)
        eq(want, lines(tree(d)["m.txt"])[1])
      end)
    end
  end)
end)

describe("tester parity sample: tags, upstream and remotes", function()
  local function with_remote()
    local work, origin = repo.with_origin(tmpdir())
    return work, origin
  end

  it("tags.new_tag, tags.push_tag, tags.delete (local, then on the remote)", function()
    local work, origin = with_remote()
    D.with_driver(work, function(rec)
      rec.key("branches", "new_tag", grow(work, "local_refs", "main"))
      rec.form.on_submit { name = "v1", message = "release" }
      vim.wait(200)
      eq("tag", git(work, "cat-file", "-t", "v1"))
      rec.key("branches", "push_ref", grow(work, "tags", "v1"))
      vim.wait(400)
      eq("v1", git(origin, "tag", "-l"))
      rec.key("branches", "delete_branch", grow(work, "tags", "v1"))
      choose(rec, "origin")
      yes(rec)
      vim.wait(300)
      eq("", git(origin, "tag", "-l"), "deleted on the remote")
      eq("v1", git(work, "tag", "-l"), "and kept locally")
      rec.key("branches", "delete_branch", grow(work, "tags", "v1"))
      choose(rec, "@local")
      yes(rec)
      eq("", git(work, "tag", "-l"))
    end)
  end)

  it(
    "local_branches.view_upstream_options: set, unset, and the reset confirm names the branch it will reset",
    function()
      local work = with_remote()
      git(work, "switch", "-qc", "topic")
      repo.commit(work, "t", "t\n", "topic work")
      git(work, "push", "-q", "-u", "origin", "topic")
      repo.commit(work, "t2", "t2\n", "unpushed topic work")
      git(work, "switch", "-q", "main")
      repo.commit(work, "m", "m\n", "unpushed main work")
      D.with_driver(work, function(rec)
        rec.key("branches", "upstream", grow(work, "local_refs", "topic"))
        choose(rec, "unset")
        vim.wait(200)
        eq("", git(work, "config", "--default", "", "branch.topic.remote"))
        rec.key("branches", "upstream", grow(work, "local_refs", "topic"))
        choose(rec, "set")
        choose(rec, "remote_refs: refs/remotes/origin/topic")
        vim.wait(200)
        eq("origin", git(work, "config", "branch.topic.remote"))
        -- the row is `topic` but the reset hits the branch that is checked out: the dialog must say which
        rec.key("branches", "upstream", grow(work, "local_refs", "topic"))
        choose(rec, "reset")
        wait_for(function()
          return rec.dialog ~= nil
        end)
        local text = table.concat(rec.dialog.lines, " ") .. " " .. tostring(rec.dialog.title)
        -- Builder fix for finding 4: the action acts on the branch it names (topic, not the checked-out
        -- main), so the confirm names that branch and the exact upstream ref.
        ok(
          text:find("topic", 1, true) and text:find("origin/topic", 1, true),
          "the confirm names the branch and its upstream: " .. text
        )
        local main_tip = git(work, "rev-parse", "main")
        rec.dialog.on_choice "n"
        eq(main_tip, git(work, "rev-parse", "main"))
        rec.dialog.on_choice "y"
        vim.wait(200)
        eq(main_tip, git(work, "rev-parse", "main"), "main (checked out) is untouched by resetting topic")
        eq(git(work, "rev-parse", "origin/topic"), git(work, "rev-parse", "topic"))
      end)
    end
  )

  it("remote_branches.set_as_upstream and remote_branches.delete", function()
    local work, origin = with_remote()
    git(work, "switch", "-qc", "side")
    repo.commit(work, "s", "s\n", "side work")
    git(work, "push", "-q", "origin", "side")
    D.with_driver(work, function(rec)
      rec.key("branches", "upstream", grow(work, "remote_refs", "origin/side"))
      vim.wait(200)
      eq("origin", git(work, "config", "branch.side.remote"), "the current branch tracks the chosen remote branch")
      rec.key("branches", "delete_branch", grow(work, "remote_refs", "origin/side"))
      yes(rec)
      vim.wait(300)
      eq("", git(origin, "branch", "--list", "side"))
    end)
  end)

  it("remotes.new_remote, edit, view_branches, fetch and remove", function()
    local work = with_remote()
    local extra = repo.init(tmpdir())
    git(extra, "branch", "extra-branch")
    D.with_driver(work, function(rec)
      rec.key("repo", "remote_add")
      rec.form.on_submit { name = "extra", url = extra }
      vim.wait(200)
      eq(extra, git(work, "remote", "get-url", "extra"))
      rec.key("repo", "remote_fetch", grow(work, "remotes", "extra"))
      vim.wait(400)
      eq("", (git(work, "status", "--porcelain")))
      ok(git(work, "branch", "-r"):find("extra/extra-branch", 1, true))
      rec.key("repo", "remote_branches", grow(work, "remotes", "extra"))
      local ids = {}
      for _, r in ipairs(rec.list.sections[1].rows) do
        ids[#ids + 1] = r.label
      end
      ok(vim.tbl_contains(ids, "extra/extra-branch") or #ids >= 2, vim.inspect(ids))
      rec.list.on_close()
      rec.key("repo", "remote_edit", grow(work, "remotes", "extra"))
      choose(rec, "name")
      rec.input.on_submit "renamed"
      vim.wait(200)
      eq(extra, git(work, "remote", "get-url", "renamed"))
      rec.key("repo", "remote_remove", grow(work, "remotes", "renamed"))
      yes(rec)
      ok(not git(work, "remote"):find("renamed", 1, true))
    end)
  end)

  it("files.fetch fetches every remote and moves no local branch", function()
    local work, origin = with_remote()
    local other = tmpdir() .. "/other"
    git(tmpdir(), "clone", "-q", origin, other)
    repo.commit(other, "o", "o\n", "from other")
    git(other, "push", "-q", "origin", "main")
    D.with_driver(work, function(rec)
      local main = git(work, "rev-parse", "main")
      rec.key("status", "fetch")
      vim.wait(500, function()
        return git(work, "rev-parse", "origin/main") ~= main
      end)
      ok(git(work, "rev-parse", "origin/main") ~= main)
      eq(main, git(work, "rev-parse", "main"))
    end)
  end)

  it("force push is only reachable behind a danger confirm whose default is No, and leases", function()
    local work, origin = with_remote()
    repo.commit(work, "w", "w\n", "work")
    git(work, "push", "-q", "origin", "main")
    git(work, "commit", "-q", "--amend", "-m", "work amended")
    local remote_before = git(origin, "rev-parse", "main")
    D.with_driver(work, function(rec)
      local entry = require("git-gud.actions").get "home.force_push"
      ok(entry.meta.confirm, "force push confirms")
      eq(nil, entry.meta.key, "no one-key shortcut for a force push")
      rec.key("status", "force_push")
      ok(rec.dialog and rec.dialog.danger)
      local default
      for _, c in ipairs(rec.dialog.choices) do
        default = c.default and c.key or default
      end
      eq("n", default)
      rec.dialog.on_choice "n"
      vim.wait(100)
      eq(remote_before, git(origin, "rev-parse", "main"), "No pushes nothing")
      -- the remote moves behind our back: Yes must still not overwrite it
      local other = tmpdir() .. "/other"
      git(tmpdir(), "clone", "-q", origin, other)
      repo.commit(other, "o", "o\n", "other")
      git(other, "push", "-q", "origin", "main")
      local theirs = git(origin, "rev-parse", "main")
      rec.key("status", "force_push")
      yes(rec)
      vim.wait(300)
      eq(theirs, git(origin, "rev-parse", "main"), "the lease refused to erase a commit the user never saw")
    end)
  end)
end)

describe("tester: rule 07 across every Home tab", function()
  local RESERVED =
    { "j", "k", "J", "K", "h", "l", "g", "G", "/", "n", "N", "q", "<C-d>", "<C-u>", "<Down>", "<Up>", "z" }

  it("no tab key shadows standard navigation and every legend text is a plain phrase", function()
    local d = chain()
    git(d, "remote", "add", "origin", d)
    D.with_driver(d, function(rec)
      for _, t in ipairs(rec.tabs.tabs) do
        for _, k in ipairs(rec.tab(t.id).keys) do
          ok(not vim.tbl_contains(RESERVED, k.key), ("tab %s binds %s, a standard navigation key"):format(t.id, k.key))
          ok(not k.desc:find("<", 1, true), "icons, not angle names: " .. k.desc)
          ok(#k.desc <= 90, k.desc)
        end
      end
    end)
  end)

  it("every key in a legend reaches a registered action, and every danger action is flagged", function()
    local d = chain()
    git(d, "remote", "add", "origin", d)
    D.with_driver(d, function(rec)
      for _, t in ipairs(rec.tabs.tabs) do
        for _, k in ipairs(rec.tab(t.id).keys) do
          if k.action ~= "menu" and k.action ~= "palette" then
            local a = require("git-gud.actions").get(k.action)
            ok(a, k.action)
            local mutates = vim.tbl_contains({
              "discard",
              "revert",
              "reset",
              "drop",
              "squash",
              "fixup",
              "stop",
              "move_up",
              "move_down",
              "paste",
              "undo",
              "redo",
              "delete_branch",
              "merge",
              "rebase",
              "remote_remove",
              "stash_drop",
              "stash_pop",
              "ours",
              "theirs",
              "checkout",
            }, (k.action:gsub("^home%.", "")))
            if mutates then
              ok(k.danger == true, k.action .. " rewrites or loses work but its legend entry is not danger")
            end
          end
        end
      end
    end)
  end)

  it("every danger confirm for a history rewrite names its target and its consequence", function()
    local d = linear()
    D.with_driver(d, function(rec)
      for _, id in ipairs { "squash", "fixup", "drop", "stop", "move_up", "move_down" } do
        rec.key("log", id, grow(d, "commits", "c3"))
        ok(rec.dialog, id)
        local text = table.concat(rec.dialog.lines, "\n")
        ok(text:find("c3", 1, true), id .. ": names the commit: " .. text)
        ok(rec.dialog.title:lower():find("commit", 1, true), id .. ": says what it does: " .. rec.dialog.title)
        rec.dialog.on_choice "n"
      end
    end)
  end)
end)

describe("tester: every registered Home action reaches code that exists", function()
  local SKIP = { "commit", "amend", "edit", "show", "file_diff", "branch_diff", "stash_diff", "refresh" }

  local function fixture()
    local d = linear()
    git(d, "switch", "-qc", "topic")
    repo.commit(d, "t", "t\n", "topic work")
    git(d, "switch", "-q", "main")
    git(d, "tag", "v0")
    git(d, "remote", "add", "origin", d)
    git(d, "fetch", "-q", "origin")
    return d
  end

  it("no action dispatches into 'Unknown Home action'", function()
    local ids = {}
    for _, a in ipairs(require("git-gud.actions").list()) do
      local id = a.id:match "^home%.(.+)$"
      if id and not vim.tbl_contains(SKIP, id) then
        ids[#ids + 1] = a
      end
    end
    ok(#ids > 40, #ids)
    local missing = {}
    for _, a in ipairs(ids) do
      local d = fixture()
      D.with_driver(d, function(rec)
        local m = a.meta
        local group = (m.groups or {})[1]
        local data
        if group == "commits" then
          data = grow(d, "commits", "c3")
        elseif group == "reflog" then
          data = H.read(d).rows.reflog[2].data
        elseif group == "local_refs" then
          data = grow(d, "local_refs", "topic")
        elseif group == "remote_refs" then
          data = grow(d, "remote_refs", "origin/topic")
        elseif group == "tags" then
          data = grow(d, "tags", "v0")
        elseif group == "remotes" then
          data = grow(d, "remotes", "origin")
        elseif group == "untracked" then
          write(d .. "/untracked", "u\n")
          data = grow(d, "untracked", "untracked")
        elseif group == "stashes" then
          write(d .. "/stashed-file", "s\n")
          git(d, "stash", "push", "-q", "-u", "-m", "s")
          data = H.read(d).rows.stashes[1].data
        end
        local tab = m.tab
        if tab == "all" or type(tab) == "table" or tab == nil then
          tab = "log"
        end
        if a.id == "home.op_continue" or a.id == "home.op_skip" or a.id == "home.op_abort" then
          return
        end
        rec.notices = {}
        local called, err = pcall(rec.key, tab, a.id:match "^home%.(.+)$", data)
        if rec.dialog then
          rec.dialog.on_choice "y"
        end
        if rec.input then
          pcall(rec.input.on_submit, "x-branch")
        end
        if rec.form then
          pcall(rec.form.on_submit, { name = "x-name", message = "", url = d })
        end
        vim.wait(250)
        for _, n in ipairs(rec.notices) do
          if tostring(n.msg):find("Unknown Home action", 1, true) then
            missing[#missing + 1] = a.id
          end
        end
        if not called then
          missing[#missing + 1] = a.id .. " (raised: " .. tostring(err):sub(1, 80) .. ")"
        end
      end)
    end
    eq({}, missing, "claimed actions with no implementation behind the key")
  end)
end)
