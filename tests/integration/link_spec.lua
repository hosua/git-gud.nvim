local real = vim.fn.expand "~/.local/share/nvim"
assert(not vim.startswith(vim.fn.stdpath "data", real), "refusing to run against real data")

local R = require "gitrepo"
local fakes = require "fakes"
local link = require "git-gud.link"

local function repo_with_origin(url)
  local dir = R.init(tmpdir() .. "/r")
  R.git(dir, "remote", "add", "origin", url)
  return dir
end

describe("link.repo_url", function()
  it("turns an ssh origin into https", function()
    eq("https://github.com/o/r", (link.repo_url(repo_with_origin "git@github.com:o/r.git")))
  end)

  it("keeps an http origin's port", function()
    eq("http://gitea.lan:3030/o/r", (link.repo_url(repo_with_origin "http://gitea.lan:3030/o/r.git")))
  end)

  it("uses the first remote when there is no origin", function()
    local dir = R.init(tmpdir() .. "/r")
    R.git(dir, "remote", "add", "upstream", "git@gitlab.com:g/r.git")
    eq("https://gitlab.com/g/r", (link.repo_url(dir)))
  end)

  it("says why when there is no remote, no repo, or a local path", function()
    local dir = R.init(tmpdir() .. "/r")
    local url, err = link.repo_url(dir)
    eq(nil, url)
    ok(err:find "no remotes", err)
    url, err = link.repo_url(tmpdir())
    ok(err:find "Not inside a git repository", err)
    url, err = link.repo_url(repo_with_origin "/srv/git/r.git")
    ok(err:find "not a web URL", err)
  end)
end)

describe("link urls", function()
  it("builds a commit page for the detected host", function()
    local dir = repo_with_origin "git@gitlab.com:g/r.git"
    eq("https://gitlab.com/g/r/-/commit/abc123", (link.commit_url(dir, "abc123")))
  end)

  it("builds a github compare page with a file anchor", function()
    local dir = repo_with_origin "git@github.com:o/r.git"
    eq(
      "https://github.com/o/r/compare/a...b#diff-" .. vim.fn.sha256 "x/y.lua",
      (link.compare_url(dir, "a", "b", "x/y.lua"))
    )
  end)

  it("says a host has no compare page", function()
    local dir = repo_with_origin "git@git.sr.ht:~o/r"
    local url, err = link.compare_url(dir, "a", "b")
    eq(nil, url)
    ok(err:find "no compare page", err)
  end)

  it("lets git config git-gud.provider pin the host software", function()
    local dir = repo_with_origin "https://git.corp.example/o/r.git"
    eq("https://git.corp.example/o/r/commit/abc", (link.commit_url(dir, "abc")))
    R.git(dir, "config", "git-gud.provider", "gitlab")
    eq("https://git.corp.example/o/r/-/commit/abc", (link.commit_url(dir, "abc")))
  end)

  it("still reads the older nvim.provider key, and prefers git-gud.provider", function()
    local dir = repo_with_origin "https://git.corp.example/o/r.git"
    R.git(dir, "config", "nvim.provider", "bitbucket")
    eq("https://git.corp.example/o/r/commits/abc", (link.commit_url(dir, "abc")))
    R.git(dir, "config", "git-gud.provider", "gitlab")
    eq("https://git.corp.example/o/r/-/commit/abc", (link.commit_url(dir, "abc")))
  end)
end)

describe("link actions", function()
  local function with_open(fn)
    local w = fakes.windows()
    local opened = {}
    local saved_notify = vim.notify
    vim.notify = function() end
    local saved = vim.ui.open
    vim.ui.open = function(url)
      opened[#opened + 1] = url
      return {}, nil
    end
    local ok_, err = pcall(fn, opened, w)
    vim.ui.open = saved
    vim.notify = saved_notify
    w.restore()
    assert(ok_, err)
  end

  it("opens a pushed commit's page and warns about an unpushed one", function()
    with_open(function(opened, w)
      local work = R.with_origin(tmpdir())
      R.git(work, "remote", "set-url", "origin", "git@github.com:o/r.git")
      local pushed = R.git(work, "rev-parse", "HEAD")
      R.git(work, "update-ref", "refs/remotes/origin/main", pushed)
      link.open_commit_page(work, pushed)
      eq("https://github.com/o/r/commit/" .. pushed, opened[1])
      eq("info", w.toasts[1].opts.level)
      local local_only = R.commit(work, "b.txt", "b\n")
      link.open_commit_page(work, local_only)
      eq("warn", w.toasts[2].opts.level)
    end)
  end)

  it("opens a compare page between two commits", function()
    with_open(function(opened)
      local work = R.with_origin(tmpdir())
      R.git(work, "remote", "set-url", "origin", "git@github.com:o/r.git")
      local first = R.git(work, "rev-parse", "--short", "HEAD")
      R.commit(work, "b.txt", "b\n")
      local second = R.git(work, "rev-parse", "--short", "HEAD")
      link.open_compare(work, first, second)
      eq(("https://github.com/o/r/compare/%s...%s"):format(first, second), opened[1])
    end)
  end)

  it("refuses a compare of a commit with itself", function()
    with_open(function(opened, w)
      local work = R.with_origin(tmpdir())
      link.open_compare(work, "HEAD", "HEAD")
      eq(0, #opened)
      ok(w.errors[1]:find "same commit", w.errors[1])
    end)
  end)

  it("compares origin/<branch> by its branch name", function()
    with_open(function(opened)
      local work = R.with_origin(tmpdir())
      R.git(work, "remote", "set-url", "origin", "git@github.com:o/r.git")
      local sha = R.git(work, "rev-parse", "--short", "HEAD")
      link.open_compare(work, sha, "origin/feature-x")
      ok(opened[1]:find("compare/" .. sha .. "...feature-x", 1, true), opened[1])
    end)
  end)

  it("open_repo opens the origin page for the buffer's repo", function()
    with_open(function(opened)
      local work = R.with_origin(tmpdir())
      R.git(work, "remote", "set-url", "origin", "git@codeberg.org:o/r.git")
      vim.cmd("cd " .. vim.fn.fnameescape(work))
      link.open_repo()
      eq("https://codeberg.org/o/r", opened[1])
    end)
  end)

  it("yanks the commit under the cursor as a web URL", function()
    with_open(function(_, w)
      local work = R.with_origin(tmpdir())
      R.git(work, "remote", "set-url", "origin", "git@github.com:o/r.git")
      local sha = R.commit(work, "a.txt", "line one\n", "edit")
      vim.cmd("edit " .. vim.fn.fnameescape(work .. "/a.txt"))
      vim.api.nvim_win_set_cursor(0, { 1, 0 })
      link.yank_commit_url()
      eq("https://github.com/o/r/commit/" .. sha, vim.fn.getreg '"')
      vim.cmd "bwipeout!"
      ok(#w.errors == 0, "no error popup: " .. table.concat(w.errors, "|"))
    end)
  end)
end)
