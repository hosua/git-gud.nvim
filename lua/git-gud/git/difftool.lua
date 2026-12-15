--- `git difftool` launches. `plan` is pure: it validates the row against the
--- repository again and returns the argv; `launch` runs it in a terminal tab.
local git = require "git-gud.git"
local u = require "git-gud.git.util"
local need = u.need
local M = {}

local EMPTY_TREE_ARGS = { "hash-object", "-t", "tree", "--stdin" }

--- The tool git would use, or nil when none is configured.
--- @param dir string
--- @return string|nil
function M.tool(dir)
  local name = git.line(dir, "config", "--get", "diff.tool")
  if name == "" then
    name = git.line(dir, "config", "--get", "difftool.tool")
  end
  return name ~= "" and name or nil
end

local function parent_of(dir, oid)
  local p = git.line(dir, "rev-parse", "--verify", "--quiet", "--end-of-options", oid .. "^")
  if p ~= "" then
    return p
  end
  -- A root commit is compared with the empty tree.
  local res = vim.system({ "git", unpack(EMPTY_TREE_ARGS) }, { cwd = dir, stdin = "", text = true }):wait()
  need(res.code == 0, "Could not find the empty tree")
  return vim.trim(res.stdout)
end

--- @param dir string repository root
--- @param row table a Home row (commit, ref or file)
--- @param path string|nil narrow to one file of a commit
--- @return string[] argv of the command to run in `dir`
function M.plan(dir, row, path)
  need(M.tool(dir), "No diff tool configured: run `git config diff.tool <name>` first")
  need(row and row.group, "Select something to compare first")
  local argv = { "git", "--literal-pathspecs", "difftool", "--no-prompt" }
  local g = row.group
  if g == "commits" or g == "reflog" then
    need(
      row.oid
        and git.line(dir, "rev-parse", "--verify", "--quiet", "--end-of-options", row.oid .. "^{commit}") == row.oid,
      "Refresh Home: the commit changed"
    )
    vim.list_extend(argv, { parent_of(dir, row.oid), row.oid })
  elseif g == "local_refs" or g == "remote_refs" or g == "tags" then
    need(
      row.ref
        and row.oid
        and git.line(dir, "rev-parse", "--verify", "--quiet", "--end-of-options", row.ref .. "^{commit}") == row.oid,
      "The selected ref changed; refresh Home"
    )
    vim.list_extend(argv, { row.oid, "HEAD" })
  elseif g == "staged" or g == "unstaged" then
    need(row.name and row.name ~= "", "Select a file first")
    if g == "staged" then
      argv[#argv + 1] = "--cached"
    end
  else
    error("A diff tool cannot compare that row", 0)
  end
  if path or g == "staged" or g == "unstaged" then
    vim.list_extend(argv, { "--", path or row.name })
  end
  return argv
end

--- Hook for tests; the default opens a terminal tab and waits for the tool.
M.runner = function(argv, dir)
  vim.cmd.tabnew()
  local opts = { cwd = dir, on_exit = function() end }
  if vim.fn.has "nvim-0.11" == 1 then
    opts.term = true
    vim.fn.jobstart(argv, opts)
  else
    vim.fn.termopen(argv, opts)
  end
  vim.cmd.startinsert()
end

function M.launch(dir, row, path)
  local argv = M.plan(dir, row, path)
  return M.runner(argv, dir)
end

return M
