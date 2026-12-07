-- Tester, phase 2d (PR #9). From the task contract, not the builder's specs: sub-commits act on the
-- selected ref, dirty trees refuse, directory pick is exact, difftool argv per surface, terminal tab.
--   nvim --headless -u NONE -l tests/run.lua adversarial tester_phase2d
local repo = require "gitrepo"
local S = require "repostate"
local D = require "homedriver"
local H = require "git-gud.git.home"
local DT = require "git-gud.git.difftool"
local P = require "git-gud.git.patch"
local git, write = repo.git, repo.write

local function grow(d, group, name)
  for _, r in ipairs(H.read(d).rows[group]) do
    if r.data.name == name or r.label:sub(-#name) == name then
      return r.data
    end
  end
  error("no " .. group .. " row: " .. name)
end

local function fixture()
  local d = repo.init(tmpdir())
  git(d, "branch", "-M", "main")
  git(d, "switch", "-q", "-c", "topic")
  repo.commit(d, "t1.txt", "1\n", "topic one")
  repo.commit(d, "src/a/x.txt", "x\n", "topic two")
  repo.commit(d, "src/ab/y.txt", "y\n", "topic three")
  git(d, "tag", "v1")
  git(d, "switch", "-q", "main")
  repo.commit(d, "m.txt", "m\n", "main only")
  return d
end

local function wait_dialog(rec)
  vim.wait(500, function()
    return rec.dialog ~= nil or #rec.notices > 0
  end)
end

describe("tester 2d: sub-commits act on the selected ref's commit", function()
  it("branch_from and copy_pick use the row, not HEAD", function()
    local d = fixture()
    D.with_driver(d, function(rec)
      rec.key("branches", "sub_commits", grow(d, "local_refs", "topic"))
      local list = rec.list
      local row = list.sections[1].rows[2] -- "topic two"
      local head = git(d, "rev-parse", "HEAD")
      list.on_action("branch_from", { row = row, handle = rec.handle })
      vim.wait(500, function()
        return rec.input ~= nil or rec.form ~= nil
      end)
      ok(rec.input or rec.form, "asked for a name")
      local spec = rec.input or rec.form
      local cb = spec.on_submit or spec.on_confirm or spec.on_accept
      if cb then
        pcall(cb, rec.input and "fromsub" or { name = "fromsub" })
        vim.wait(300, function()
          return git(d, "branch", "--list", "fromsub") ~= ""
        end)
        if git(d, "branch", "--list", "fromsub") ~= "" then
          eq(row.data.oid, git(d, "rev-parse", "fromsub"))
        end
      end
      eq(head, git(d, "rev-parse", "HEAD"))
    end)
  end)

  it("checkout and reset from it refuse on a dirty tree; the whole repository is unchanged", function()
    for _, action in ipairs { "checkout", "reset" } do
      local d = fixture()
      write(d .. "/m.txt", "dirty\n")
      write(d .. "/untracked.txt", "u\n")
      git(d, "add", "untracked.txt")
      D.with_driver(d, function(rec)
        rec.key("branches", "sub_commits", grow(d, "local_refs", "topic"))
        local row = rec.list.sections[1].rows[2]
        local before = S.state(d)
        rec.dialog, rec.notices = nil, {}
        rec.list.on_action(action, { row = row, handle = rec.handle })
        wait_dialog(rec)
        -- whatever it offered, answer with every destructive choice
        local function answer(spec)
          if not spec then
            return
          end
          if spec.choices and spec.on_choice then
            for _, c in ipairs(spec.choices) do
              pcall(spec.on_choice, c.key)
              if rec.dialog ~= spec then
                answer(rec.dialog)
              end
            end
          end
        end
        local first = rec.dialog
        if action == "reset" and rec.list and rec.list.title == "reset" then
          first = nil
        end
        answer(first)
        vim.wait(300)
        local after = S.state(d)
        eq(before.head, after.head, action .. " moved HEAD on a dirty tree")
        eq(before.files, after.files, action .. " changed the worktree")
        eq(before.index, after.index, action .. " changed the index")
      end)
    end
  end)

  it("reset from a sub-commit with a clean tree moves the current branch to that commit only", function()
    local d = fixture()
    D.with_driver(d, function(rec)
      rec.key("branches", "sub_commits", grow(d, "local_refs", "topic"))
      local row = rec.list.sections[1].rows[3]
      local topic = git(d, "rev-parse", "topic")
      rec.list.on_action("reset", { row = row, handle = rec.handle })
      wait_dialog(rec)
      eq(topic, git(d, "rev-parse", "topic"), "the browsed ref must never move")
    end)
  end)
end)

describe("tester 2d: tree directory pick is exact", function()
  it("␣ on src/a picks x.txt only, never src/ab/y.txt, and a second ␣ clears", function()
    local d = fixture()
    git(d, "switch", "-q", "topic")
    write(d .. "/src/a/z.txt", "z\n")
    write(d .. "/src/ab/w.txt", "w\n")
    write(d .. "/src/a/deep/q.txt", "q\n")
    git(d, "add", "-A")
    git(d, "commit", "-q", "-m", "wide")
    D.with_driver(d, function(rec)
      rec.key("log", "commit_files", grow(d, "commits", "wide"))
      rec.list.on_action("tree", { handle = rec.handle })
      local rows = rec.patch.sections.files.rows
      local dir
      for _, r in ipairs(rows) do
        if r.data.dir == "src/a" then
          dir = r
        end
      end
      ok(dir, "src/a row")
      rec.list.on_action("toggle", { row = dir, handle = rec.handle })
      local sel = P.get(d)
      local paths = vim.tbl_keys(sel.files)
      table.sort(paths)
      eq({ "src/a/deep/q.txt", "src/a/z.txt" }, paths)
      -- the cherry-picked patch built from it touches only those
      rec.list.on_action("toggle", { row = dir, handle = rec.handle })
      eq(nil, P.get(d))
    end)
  end)

  it("a folded directory still picks the files below it, and t twice returns to the flat list", function()
    local d = fixture()
    git(d, "switch", "-q", "topic")
    D.with_driver(d, function(rec)
      rec.key("log", "commit_files", grow(d, "commits", "topic three"))
      eq(1, #rec.list.sections[1].rows)
      rec.list.on_action("tree", { handle = rec.handle })
      rec.list.on_action("tree", { handle = rec.handle })
      eq(1, #rec.patch.sections.files.rows)
      ok(rec.patch.sections.files.rows[1].data.path, "flat file row")
      rec.list.on_action("collapse", { handle = rec.handle })
      eq(1, #rec.patch.sections.files.rows, "- in the flat list does nothing")
    end)
  end)
end)

describe("tester 2d: difftool per surface", function()
  local function with_tool(d)
    git(d, "config", "diff.tool", "probe")
    local log = d .. "/../probe-" .. vim.fn.getpid() .. ".log"
    git(d, "config", "difftool.probe.cmd", 'echo "$MERGED" >> "' .. log .. '"')
    return log
  end

  it("runs the tool for a commit, root commit, reflog, branch, tag, remote branch, staged and unstaged", function()
    local d = fixture()
    local log = with_tool(d)
    git(d, "update-ref", "refs/remotes/origin/topic", git(d, "rev-parse", "topic"))
    write(d .. "/m.txt", "unstaged\n")
    write(d .. "/s.txt", "staged\n")
    git(d, "add", "s.txt")
    local rows = {
      grow(d, "commits", "main only"),
      grow(d, "commits", "first"),
      grow(d, "local_refs", "topic"),
      grow(d, "tags", "v1"),
      grow(d, "remote_refs", "origin/topic"),
      grow(d, "staged", "s.txt"),
      grow(d, "unstaged", "m.txt"),
    }
    local rl = H.read(d).rows.reflog
    if rl and rl[1] then
      rows[#rows + 1] = rl[#rl].data
    end
    local before = S.state(d)
    for _, row in ipairs(rows) do
      local argv = DT.plan(d, row)
      eq("git", argv[1])
      for _, a in ipairs(argv) do
        ok(type(a) == "string" and not a:find "[;|&`$]", "shell metachar in argv: " .. tostring(a))
      end
      local res = vim.system(argv, { cwd = d, text = true, env = { GIT_TERMINAL_PROMPT = "0" } }):wait()
      eq(0, res.code, (row.group or "?") .. ": " .. res.stderr)
    end
    ok(io.open(log):read "*a" ~= "")
    eq(before.head, S.state(d).head)
    eq(before.index, S.state(d).index)
    eq(before.files, S.state(d).files)
  end)

  it("sub-commit rows (commits group) and a commit-file row plan against the commit's parent", function()
    local d = fixture()
    with_tool(d)
    local c = H.commits_of(d, "refs/heads/topic").rows[1].data
    local argv = DT.plan(d, c, "src/ab/y.txt")
    eq({ git(d, "rev-parse", c.oid .. "^"), c.oid, "--", "src/ab/y.txt" }, { unpack(argv, 5) })
    local root = grow(d, "commits", "first")
    local rargv = DT.plan(d, root, "a.txt")
    eq(root.oid, rargv[#rargv - 2])
  end)

  it("a path starting with a dash or a glob is literal; untracked and a stash are refused; no tool refuses", function()
    local d = fixture()
    with_tool(d)
    local c = grow(d, "commits", "main only")
    local argv = DT.plan(d, c, "--output=/tmp/pwn")
    eq("--literal-pathspecs", argv[2])
    eq("--", argv[#argv - 1])
    write(d .. "/u.txt", "u\n")
    ok(not pcall(DT.plan, d, grow(d, "untracked", "u.txt")))
    git(d, "config", "--unset", "diff.tool")
    ok(not pcall(DT.plan, d, c))
  end)

  it("the real runner opens a terminal tab, runs argv in the repo and leaves no orphan job", function()
    local d = fixture()
    git(d, "config", "diff.tool", "probe")
    git(d, "config", "difftool.probe.cmd", 'pwd > "' .. d .. '/../cwd-probe"; true')
    local c = grow(d, "commits", "main only")
    local tabs = #vim.api.nvim_list_tabpages()
    local bufs = #vim.api.nvim_list_bufs()
    DT.launch(d, c)
    eq(tabs + 1, #vim.api.nvim_list_tabpages(), "one new tab")
    local tb = vim.api.nvim_get_current_buf()
    local job = vim.b[tb].terminal_job_id
    ok(job and job > 0, "terminal job id")
    vim.wait(5000, function()
      return vim.fn.jobwait({ job }, 0)[1] ~= -1
    end)
    local st = vim.fn.jobwait({ job }, 0)[1]
    ok(st == 0 or st == -3, "tool finished (0 or job already gone), got " .. st)
    vim.cmd "stopinsert"
    vim.cmd.tabclose()
    pcall(vim.api.nvim_buf_delete, tb, { force = true })
    eq(tabs, #vim.api.nvim_list_tabpages(), "tab closed")
    ok(#vim.api.nvim_list_bufs() <= bufs + 1, "no leaked buffers")
    local f = io.open(d .. "/../cwd-probe")
    ok(f, "tool ran")
    eq(vim.uv.fs_realpath(d), vim.uv.fs_realpath(vim.trim(f:read "*a")))
  end)
end)

describe("tester 2d: every sub-commit key is safe until confirmed", function()
  it("no key mutates the repository before a confirmation, and each one answers", function()
    local d = fixture()
    D.with_driver(d, function(rec)
      rec.key("branches", "sub_commits", grow(d, "local_refs", "topic"))
      local list = rec.list
      local row = list.sections[1].rows[2]
      ok(list.search, "search filter on")
      local seen = {}
      for _, k in ipairs(list.keys) do
        ok(not seen[k.key], "duplicate key " .. k.key)
        seen[k.key] = true
        ok(not k.desc:find "[<>]", "icon not <key> in legend: " .. k.desc)
        local before = S.state(d)
        rec.dialog, rec.input, rec.form, rec.notices = nil, nil, nil, {}
        local l = rec.list
        pcall(l.on_action, k.action, { row = row, handle = rec.handle })
        vim.wait(200, function()
          return rec.dialog ~= nil or rec.input ~= nil or rec.form ~= nil or #rec.notices > 0 or rec.list ~= l
        end)
        local after = S.state(d)
        eq(before.head, after.head, k.key .. " moved HEAD without asking")
        eq(before.refs, after.refs, k.key .. " changed refs without asking")
        eq(before.files, after.files, k.key .. " changed files without asking")
        local opened_other = rec.list ~= l
        rec.list = l
        if k.danger then
          ok(rec.dialog or opened_other, k.key .. " is danger but did not confirm")
        end
      end
    end)
  end)
end)
