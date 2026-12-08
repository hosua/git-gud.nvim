--- Every git call the plugin makes, and the checks that guard a diff (is this
--- a repo, does it have commits, what is the trunk, would a merge conflict).
--- Runs git through vim.system (the fetch still uses plenary.job). Nothing here opens a window except the two
--- ensure_* helpers, which show the reason when they refuse.
local Job = require "plenary.job"
local base = require "git-gud.base"
local config = require "git-gud.config"

local M = {}

--- Hard stop for a single synchronous git call.
local RUN_TIMEOUT_MS = 30000

--- @class GitResult
--- @field code integer -1 when git could not start
--- @field stdout string
--- @field stderr string

--- @param cwd string
--- @param args string[]
--- @param stdin string|nil
--- @return GitResult
local function exec(cwd, args, stdin)
  -- A missing directory would make the spawn throw. Report it like a failed
  -- git call so callers show their popup.
  if vim.fn.isdirectory(cwd) == 0 then
    return { code = -1, stdout = "", stderr = "not a directory: " .. tostring(cwd) }
  end
  -- vim.system, not plenary.job: a plenary job leaves about 1 KB in the Lua heap and 4 KB in Neovim's
  -- process per call (measured: 300 calls), and opening Home runs dozens. Bytes stay as git wrote them
  -- (no text mode, so no CRLF rewrite).
  local ok, res = pcall(function()
    return vim.system(vim.list_extend({ "git" }, args), { cwd = cwd, stdin = stdin, timeout = RUN_TIMEOUT_MS }):wait()
  end)
  if not ok then
    return { code = -1, stdout = "", stderr = tostring(res) }
  end
  if res.code == 124 and res.signal == 15 then
    return { code = -1, stdout = "", stderr = ("git timed out after %ds"):format(RUN_TIMEOUT_MS / 1000) }
  end
  local out = res.stdout or ""
  -- Lines, as the callers have always seen them: every line ends in a newline.
  if out ~= "" and out:sub(-1) ~= "\n" then
    out = out .. "\n"
  end
  return { code = res.code or -1, stdout = out, stderr = (res.stderr or ""):gsub("\n$", "") }
end

--- @param cwd string
--- @return GitResult
function M.run(cwd, ...)
  return exec(cwd, { ... }, nil)
end

--- Same, with `stdin` piped in (git blame --contents -).
--- @param cwd string
--- @param stdin string
--- @param args string[]
--- @return GitResult
function M.run_stdin(cwd, stdin, args)
  return exec(cwd, args, stdin)
end

--- First line of stdout, trimmed. "" when the call failed.
--- @return string
function M.line(cwd, ...)
  local res = exec(cwd, { ... }, nil)
  return res.code == 0 and vim.trim(res.stdout) or ""
end

--- The directory to run git in. Resolved from the buffer's directory, not
--- getcwd(), so it works on a file opened from outside the working directory.
--- Buffers named by a URI (lazydiff://, gitsigns-diff://, oil://, term://) have
--- no directory on disk and fall back to getcwd().
--- @return string
function M.repo_cwd()
  local file = vim.api.nvim_buf_get_name(0)
  if file ~= "" and not file:match "^%a[%w+.-]*://" then
    local dir = vim.fs.dirname(file)
    if vim.fn.isdirectory(dir) == 1 then
      return dir
    end
  end
  return vim.fn.getcwd()
end

--- @param cwd string
--- @return boolean
function M.is_repo(cwd)
  return M.run(cwd, "rev-parse", "--is-inside-work-tree").code == 0
end

--- @param cwd string
--- @return boolean
function M.has_commits(cwd)
  return M.run(cwd, "rev-parse", "--verify", "--quiet", "HEAD").code == 0
end

--- Show a popup and return false when cwd is outside a work tree.
--- @return boolean
function M.ensure_repo(cwd)
  if M.is_repo(cwd) then
    return true
  end
  require("git-gud.ui").error_popup(table.concat({ "Not inside a git repository.", "", "Looked from: " .. cwd }, "\n"))
  return false
end

--- Show a popup and return false when the repo has no commits yet: there is no
--- HEAD, so nothing to compare against.
--- @return boolean
function M.ensure_commits(cwd)
  if M.has_commits(cwd) then
    return true
  end
  require("git-gud.ui").error_popup(table.concat({
    "This repo has no commits yet, so there is nothing to compare against.",
    "",
    "Make a first commit to use this.",
  }, "\n"))
  return false
end

--- @param cwd string
--- @param ref string
--- @return boolean
function M.rev_exists(cwd, ref)
  return M.run(cwd, "rev-parse", "--verify", "--quiet", ref).code == 0
end

--- The remote's default branch: origin/HEAD, else the configured guesses.
--- @param cwd string
--- @return string|nil ref e.g. "origin/main"
function M.resolve_base(cwd)
  local res = M.run(cwd, "symbolic-ref", "--quiet", "--short", "refs/remotes/origin/HEAD")
  return base.choose(res.code == 0 and res.stdout or "", function(ref)
    return M.rev_exists(cwd, ref)
  end, config.get().base_refs)
end

--- How many commits `ref` has that HEAD does not. 0 means up to date.
--- @return integer
function M.behind_count(cwd, ref)
  local res = M.run(cwd, "rev-list", "--count", "HEAD.." .. ref)
  return res.code == 0 and (tonumber(vim.trim(res.stdout)) or 0) or 0
end

--- @class MergeConflict
--- @field path string
--- @field hunks integer conflict markers in the merged file; 0 for rename/delete conflicts

--- Would merging `ref` into HEAD conflict? Runs the merge in memory with
--- `git merge-tree --write-tree` (git 2.38+): the work tree and index are not
--- touched, only unreferenced objects get written. Exit 1 means conflicts; the
--- merged tree then holds the files with <<<<<<< markers, which is where the
--- per-file hunk count comes from.
--- @return MergeConflict[]|nil conflicts, string|nil err
function M.merge_conflicts(cwd, ref)
  local res = M.run(cwd, "merge-tree", "--write-tree", "--name-only", "HEAD", ref)
  if res.code == 0 then
    return {}
  end
  if res.code ~= 1 then
    local err = vim.trim(res.stderr)
    return nil, err ~= "" and err or ("merge-tree exited " .. res.code)
  end
  -- stdout: the tree id, one conflicted path per line, a blank line, then messages.
  local lines = vim.split(res.stdout, "\n")
  local tree = lines[1]
  local out = {}
  for i = 2, #lines do
    if lines[i] == "" then
      break
    end
    local blob = M.run(cwd, "cat-file", "-p", tree .. ":" .. lines[i])
    local hunks = 0
    for _ in ("\n" .. blob.stdout):gmatch "\n<<<<<<< " do
      hunks = hunks + 1
    end
    out[#out + 1] = { path = lines[i], hunks = hunks }
  end
  return out
end

--- Does `range` add anything? Three-dot starts from the merge base, so commits
--- that landed on the base after the branch diverged are not counted.
--- `--quiet` exits 1 on differences and 0 on none, without reading the diff.
--- @return boolean
function M.range_has_changes(cwd, range)
  return M.run(cwd, "--no-pager", "diff", "--quiet", range).code == 1
end

--- @return boolean
function M.has_origin(cwd)
  local res = M.run(cwd, "remote")
  if res.code ~= 0 then
    return false
  end
  for _, remote in ipairs(vim.split(res.stdout, "\n", { trimempty = true })) do
    if vim.trim(remote) == "origin" then
      return true
    end
  end
  return false
end

--- `git fetch origin` without blocking the editor. `done(err)` runs on the
--- main loop with nil on success, or a short reason. A hung network is killed
--- after `timeout_ms`.
--- @param cwd string
--- @param timeout_ms integer
--- @param done fun(err: string|nil)
function M.fetch(cwd, timeout_ms, done)
  local finished = false
  local function finish(err)
    if finished then
      return
    end
    finished = true
    vim.schedule(function()
      done(err)
    end)
  end
  local job = Job:new {
    command = "git",
    args = { "fetch", "origin", "--quiet" },
    cwd = cwd,
    enable_recording = true,
    on_exit = function(j, code)
      if code == 0 then
        return finish(nil)
      end
      local stderr = vim.tbl_filter(function(l)
        return l ~= ""
      end, j:stderr_result() or {})
      finish(
        #stderr > 0 and table.concat(vim.list_slice(stderr, 1, 3), "\n") or ("git fetch exited " .. tostring(code))
      )
    end,
  }
  local ok, err = pcall(job.start, job)
  if not ok then
    return finish(tostring(err))
  end
  vim.defer_fn(function()
    if finished then
      return
    end
    pcall(function()
      job.handle:kill "sigterm"
    end)
    finish(("git fetch timed out after %ds"):format(timeout_ms / 1000))
  end, timeout_ms)
end

return M
