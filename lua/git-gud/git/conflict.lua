--- Conflicted files: take one side of a whole file, or resolve it hunk by hunk
--- by rewriting the conflict markers. Only paths that git lists as unmerged are
--- ever touched, and a hunk edit is refused when the file changed since it was
--- shown.
local git = require "git-gud.git"
local u = require "git-gud.git.util"
local need = u.need
local M = {}

local function unmerged_entry(dir, path)
  need(type(path) == "string" and path ~= "", "Select a conflicted file")
  for _, e in ipairs(u.unmerged(dir)) do
    if e.path == path then
      return e
    end
  end
  error("That file is no longer conflicted; refresh Home", 0)
end

--- Take the whole file from our side (stage 2, HEAD) or theirs (stage 3). A
--- side that deleted the file deletes it.
function M.take(dir, path, side)
  need(side == "ours" or side == "theirs", "Unknown side")
  local entry = unmerged_entry(dir, path)
  local stage = side == "ours" and 2 or 3
  if not entry.stages[stage] then
    return u.run(dir, "--literal-pathspecs", "rm", "-q", "--", path)
  end
  u.run(dir, "--literal-pathspecs", "checkout", "--" .. side, "--", path)
  return u.run(dir, "--literal-pathspecs", "add", "--", path)
end

local function load(dir, path)
  unmerged_entry(dir, path)
  local abs = dir .. "/" .. path
  local stat = vim.uv.fs_lstat(abs)
  need(stat and stat.type == "file", "Only regular files can be resolved by hunk")
  local text = need(u.read_file(abs), "Cannot read the file")
  need(not text:find("\0", 1, true), "Binary files cannot be resolved by hunk; take ours or theirs")
  return text, abs
end

--- Conflict hunks of `text`, from the marker lines.
function M.parse(text)
  local lines = vim.split(text, "\n", { plain = true })
  local hunks, cur = {}, nil
  for i, line in ipairs(lines) do
    if line:match "^<<<<<<<[ \r]" or line == "<<<<<<<" then
      need(not cur, "Nested conflict markers: edit the file by hand")
      cur = { first = i, ours = {}, theirs = {}, base = nil, part = "ours" }
    elseif cur and (line:match "^|||||||[ \r]" or line == "|||||||") then
      cur.part, cur.base = "base", {}
    elseif cur and (line == "=======" or line == "=======\r") then
      cur.part = "theirs"
    elseif cur and (line:match "^>>>>>>>[ \r]" or line == ">>>>>>>") then
      cur.last = i
      hunks[#hunks + 1] = cur
      cur = nil
    elseif cur then
      table.insert(cur[cur.part], line)
    end
  end
  need(not cur, "Unterminated conflict markers: edit the file by hand")
  return hunks, lines
end

--- @return { index: integer, first: integer, last: integer, ours: string[], theirs: string[] }[] hunks, string sig
function M.hunks(dir, path)
  local text = load(dir, path)
  local hunks = M.parse(text)
  for i, h in ipairs(hunks) do
    h.index = i
  end
  return hunks, vim.fn.sha256(text), text
end

--- Replace one hunk with its ours, theirs or both sides. `sig` is the
--- signature M.hunks returned; the old text comes back for undo.
function M.pick(dir, path, index, side, sig)
  need(side == "ours" or side == "theirs" or side == "both", "Unknown side")
  local text, abs = load(dir, path)
  need(vim.fn.sha256(text) == sig, "The file changed since it was shown; reopen the conflict list")
  local hunks, lines = M.parse(text)
  local h = need(hunks[index], "That conflict no longer exists")
  local keep = {}
  if side ~= "theirs" then
    vim.list_extend(keep, h.ours)
  end
  if side ~= "ours" then
    vim.list_extend(keep, h.theirs)
  end
  local out = vim.list_slice(lines, 1, h.first - 1)
  vim.list_extend(out, keep)
  vim.list_extend(out, vim.list_slice(lines, h.last + 1, #lines))
  local new = table.concat(out, "\n")
  local f = need(io.open(abs, "wb"), "Cannot write the file")
  f:write(new)
  f:close()
  return text, vim.fn.sha256(new)
end

--- Put back the text that M.pick returned, if the file still holds what pick wrote.
function M.restore(dir, path, old, expect)
  local text, abs = load(dir, path)
  need(vim.fn.sha256(text) == expect, "The file changed since the last pick; undo refused")
  local f = need(io.open(abs, "wb"), "Cannot write the file")
  f:write(old)
  f:close()
  return vim.fn.sha256(old)
end

--- Number of conflict hunks still marked in a file (0 for binary or unreadable files).
function M.remaining(dir, path)
  local text = u.read_file(dir .. "/" .. path)
  if not text or text:find("\0", 1, true) then
    return 0
  end
  local ok, hunks = pcall(M.parse, text)
  return ok and #hunks or 1
end

return M
