--- Which commit the user means: the blame panel line, a hash under the cursor,
--- or the commit that last touched the cursor line.
local git = require "git-gud.git"

local M = {}

local MIN_ABBREV = 7
local FULL_SHA = 40

--- gitsigns names the blame panel after the source buffer's rev-name with a
--- `gitsigns-blame:` scheme, so the source cache is found by name. The sha is
--- read from gitsigns' blame cache because continuation lines show only a graph
--- glyph, not the hash.
local function from_blame_panel()
  local ok, cache_mod = pcall(require, "gitsigns.cache")
  if not ok then
    return nil, "gitsigns is not loaded."
  end
  local name = vim.api.nvim_buf_get_name(0)
  for _, bcache in pairs(cache_mod.cache) do
    if bcache:get_rev_bufname():gsub("^gitsigns:", "gitsigns-blame:") == name and bcache.blame then
      local lnum = vim.api.nvim_win_get_cursor(0)[1]
      local entry = bcache.blame.entries[lnum]
      if not entry or not entry.commit then
        return nil, ("No blame entry for line %d."):format(lnum)
      end
      return { sha = entry.commit.sha, cwd = bcache.git_obj.repo.toplevel }
    end
  end
  return nil, "gitsigns has no blame data for this panel. Re-run the blame and try again."
end

--- A 7 to 40 char hex word that is a commit in this repo.
local function from_cword(cwd)
  local word = vim.fn.expand "<cword>"
  if not word:match "^%x+$" or #word < MIN_ABBREV or #word > FULL_SHA then
    return nil
  end
  local res = git.run(cwd, "rev-parse", "--verify", "--quiet", word .. "^{commit}")
  if res.code ~= 0 then
    return nil
  end
  return { sha = vim.trim(res.stdout), cwd = cwd }
end

--- Blame the buffer's current contents (piped via --contents) so unsaved edits
--- above the cursor do not shift the line number.
local function from_line_blame(cwd)
  local file = vim.api.nvim_buf_get_name(0)
  if file == "" then
    return nil, "No commit under the cursor, and this buffer is not a file to blame."
  end
  local lnum = vim.api.nvim_win_get_cursor(0)[1]
  local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n") .. "\n"
  local res =
    git.run_stdin(cwd, text, { "blame", "--porcelain", "-L", lnum .. "," .. lnum, "--contents", "-", "--", file })
  if res.code ~= 0 then
    return nil, ("git blame failed:\n\n%s"):format(vim.trim(res.stderr))
  end
  return { sha = res.stdout:match "^(%x+)", cwd = cwd }
end

--- @return { sha: string, cwd: string }|nil
--- @return string|nil err
function M.at_cursor()
  if vim.bo.filetype == "gitsigns-blame" then
    return from_blame_panel()
  end
  local file = vim.api.nvim_buf_get_name(0)
  local cwd = file ~= "" and vim.fs.dirname(file) or vim.fn.getcwd()
  return from_cword(cwd) or from_line_blame(cwd)
end

--- A sha git gave for an uncommitted line is all zeros.
--- @param sha string|nil
--- @return boolean
function M.is_uncommitted(sha)
  return not sha or sha:match "^0+$" ~= nil
end

return M
