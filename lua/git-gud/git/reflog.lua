--- Reflog rows and undo/redo of history moves. Undo and redo are ordinary
--- reflog entries that carry a marker in their message, so the next undo knows
--- how far back it already went (the same idea as lazygit's).
local git = require "git-gud.git"
local u = require "git-gud.git.util"
local need = u.need
local M = {}

local UNDO, REDO = "git-gud undo", "git-gud redo"

--- Entries of the HEAD reflog, newest first.
function M.entries(dir, limit)
  local res =
    git.run(dir, "reflog", "show", "--max-count=" .. (limit or 200), "--format=%H%x09%h%x09%gd%x09%ar%x09%gs", "HEAD")
  local out = {}
  if res.code ~= 0 then
    return out
  end
  for line in res.stdout:gmatch "[^\n]+" do
    local oid, short, sel, age, msg = line:match "^(%x+)\t(%x+)\t([^\t]*)\t([^\t]*)\t(.*)$"
    if oid then
      out[#out + 1] = { oid = oid, short = short, sel = sel, age = age, msg = msg }
    end
  end
  return out
end

local function is_marker(msg)
  return msg:sub(1, #UNDO) == UNDO and UNDO or msg:sub(1, #REDO) == REDO and REDO or nil
end

--- Group entries into moves. A rebase writes one entry per step and counts as
--- a single move; each other entry is its own move.
--- Returns the net number of undone moves at the top, and the moves.
local function moves(entries)
  local out, net, counting = {}, 0, true
  local i = 1
  while i <= #entries do
    local e = entries[i]
    local marker = is_marker(e.msg)
    if marker then
      if counting then
        net = net + (marker == UNDO and 1 or -1)
      end
      i = i + 1
    else
      counting = false
      if e.msg:match "^rebase" then
        -- from "rebase (finish)" back to "rebase (start)"
        local j = i
        while j <= #entries and not entries[j].msg:match "^rebase %(start%)" do
          j = j + 1
        end
        j = math.min(j, #entries)
        out[#out + 1] = { newest = e, oldest = entries[j], before = entries[j + 1], kind = "rebase" }
        i = j + 1
      else
        local from = e.msg:match "^checkout: moving from (.+) to "
        out[#out + 1] = {
          newest = e,
          oldest = e,
          before = entries[i + 1],
          kind = from and "checkout" or "move",
          from = from,
          to = e.msg:match "^checkout: moving from .+ to (.+)$",
        }
        i = i + 1
      end
    end
  end
  return net, out
end

local function branch_exists(dir, name)
  return git.run(dir, "rev-parse", "--verify", "--quiet", "--end-of-options", "refs/heads/" .. name).code == 0
end

local function goto_move(dir, mv, marker, target_oid, target_branch)
  local env = { GIT_REFLOG_ACTION = marker }
  need(not u.dirty(dir), "Commit or stash local changes first")
  need(not u.progress(dir), "Finish or abort the operation in progress first")
  if mv.kind == "checkout" then
    local name = target_branch
    if name and branch_exists(dir, name) then
      return u.runenv(dir, env, "switch", "--no-overwrite-ignore", "--", name)
    end
    return u.runenv(dir, env, "switch", "--no-overwrite-ignore", "--detach", target_oid)
  end
  need(u.run(dir, "ls-files", "--others", "--ignored", "--exclude-standard") == "", "Move ignored files aside first")
  return u.runenv(dir, env, "reset", "--hard", target_oid)
end

--- What undo would do next, or nil.
function M.next_undo(dir)
  local net, list = moves(M.entries(dir, 400))
  local mv = list[net + 1]
  if not mv or not mv.before then
    return nil
  end
  return mv, net
end

function M.undo(dir)
  local mv = need(M.next_undo(dir), "Nothing to undo")
  return goto_move(dir, mv, UNDO, mv.before.oid, mv.from)
end

function M.redo(dir)
  local net, list = moves(M.entries(dir, 400))
  need(net > 0, "Nothing to redo")
  local mv = list[net]
  return goto_move(dir, mv, REDO, mv.newest.oid, mv.to)
end

--- A one-line description of what undo or redo would do, for menus.
function M.describe(dir)
  local mv, net = M.next_undo(dir)
  return mv and mv.newest.msg or nil, net
end

return M
