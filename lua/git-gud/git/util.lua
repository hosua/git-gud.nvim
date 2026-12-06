--- Shared plumbing for the mutating git modules: argv-only calls, plain error
--- messages, and what a repository is in the middle of.
local git = require "git-gud.git"
local M = {}

--- Refuse with a plain message. `assert` in Neovim prefixes file:line, which
--- would reach the user's notice.
function M.need(cond, msg)
  if not cond then
    error(msg, 0)
  end
  return cond
end

--- Git writes CONFLICT lines to stdout and the reason to stderr; show both.
function M.failure(res)
  local parts = {}
  for _, text in ipairs { res.stdout or "", res.stderr or "" } do
    text = vim.trim(text)
    if text ~= "" then
      parts[#parts + 1] = text
    end
  end
  if #parts == 0 then
    return "git command failed"
  end
  -- Progress output rewrites its line with \r, and the hint: lines only repeat
  -- what the notice and the O menu already offer.
  local lines = {}
  for _, line in ipairs(vim.split((table.concat(parts, "\n"):gsub("\r", "\n")), "\n", { plain = true })) do
    if not line:match "^hint:" and not line:match "^Rebasing %(%d+/%d+%)$" then
      lines[#lines + 1] = line
    end
  end
  if #lines > 14 then
    lines = vim.list_slice(lines, 1, 14)
    lines[#lines + 1] = "…"
  end
  return table.concat(lines, "\n")
end

--- Run git with extra environment variables. Never prompts: a credential or
--- editor request fails instead of hanging the editor.
--- @return { code: integer, stdout: string, stderr: string }
function M.sys(dir, env, ...)
  local e = { GIT_TERMINAL_PROMPT = "0", GIT_EDITOR = "true", GIT_SEQUENCE_EDITOR = "true", GIT_MERGE_AUTOEDIT = "no" }
  for k, v in pairs(env or {}) do
    e[k] = v
  end
  local res = vim.system({ "git", ... }, { cwd = dir, env = e, text = true, timeout = 60000 }):wait()
  return { code = res.code, stdout = res.stdout or "", stderr = res.stderr or "" }
end

function M.run(dir, ...)
  local res = git.run(dir, ...)
  if res.code ~= 0 then
    error(M.failure(res), 0)
  end
  return res.stdout
end

function M.runenv(dir, env, ...)
  local res = M.sys(dir, env, ...)
  if res.code ~= 0 then
    error(M.failure(res), 0)
  end
  return res.stdout
end

function M.gitdir(dir)
  return git.line(dir, "rev-parse", "--absolute-git-dir")
end

local function read(path)
  local f = io.open(path, "rb")
  if not f then
    return nil
  end
  local s = f:read "*a"
  f:close()
  return s
end
M.read_file = read

--- What the repository is in the middle of, or nil.
--- @return { kind: string, step?: integer, total?: integer, interactive?: boolean, gitdir: string }|nil
function M.progress(dir)
  local gd = M.gitdir(dir)
  if gd == "" then
    return nil
  end
  local function has(name)
    return vim.uv.fs_stat(gd .. "/" .. name) ~= nil
  end
  for _, name in ipairs { "rebase-merge", "rebase-apply" } do
    if has(name) then
      local p = { kind = "rebase", gitdir = gd, interactive = name == "rebase-merge" }
      local step = tonumber(vim.trim(read(gd .. "/" .. name .. "/" .. (p.interactive and "msgnum" or "next")) or ""))
      local total = tonumber(vim.trim(read(gd .. "/" .. name .. "/" .. (p.interactive and "end" or "last")) or ""))
      p.step, p.total = step, total
      return p
    end
  end
  if has "MERGE_HEAD" then
    return { kind = "merge", gitdir = gd }
  end
  if has "CHERRY_PICK_HEAD" then
    return { kind = "cherry-pick", gitdir = gd }
  end
  if has "REVERT_HEAD" then
    return { kind = "revert", gitdir = gd }
  end
  if has "sequencer" then
    local todo = read(gd .. "/sequencer/todo") or ""
    return { kind = todo:match "^%s*revert" and "revert" or "cherry-pick", gitdir = gd }
  end
  if has "BISECT_START" then
    return { kind = "bisect", gitdir = gd }
  end
  return nil
end

--- Paths that are unmerged in the index, in index order, with their codes.
--- @return { path: string, stages: table<integer, boolean> }[]
function M.unmerged(dir)
  local res = vim.system({ "git", "ls-files", "-u", "-z" }, { cwd = dir }):wait()
  local out, seen = {}, {}
  for _, rec in ipairs(vim.split(res.stdout or "", "\0", { plain = true, trimempty = true })) do
    local stage, path = rec:match "^%d+ %x+ (%d)\t(.*)$"
    if path then
      if not seen[path] then
        seen[path] = { path = path, stages = {} }
        out[#out + 1] = seen[path]
      end
      seen[path].stages[tonumber(stage)] = true
    end
  end
  return out
end

--- A working tree with local changes is refused by the history-rewriting calls.
function M.dirty(dir)
  local res = vim.system({ "git", "status", "--porcelain=v1", "-z", "--no-renames", "-uall" }, { cwd = dir }):wait()
  return res.code ~= 0 or (res.stdout or "") ~= ""
end

return M
