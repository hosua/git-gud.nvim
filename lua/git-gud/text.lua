--- Words and ranges for the diff menus. Pure: state in, strings out.
local M = {}

--- The first `max` lines of `text`, plus a note saying how many were left out. A 6000-line diff in a
--- preview pane is held by the window process (and re-rendered) for nothing: nobody reads past the first
--- screens, and Enter opens the whole diff. Counts newlines with `find`, so the cut costs no table.
--- @param text string
--- @param max integer lines to keep; 0 or less keeps everything
--- @return string clipped, integer left_out lines that were dropped
function M.clip(text, max)
  if max <= 0 or #text == 0 then
    return text, 0
  end
  local at = 0
  for _ = 1, max do
    at = text:find("\n", at + 1, true)
    if not at then
      return text, 0
    end
  end
  if at == #text then
    return text, 0
  end
  local left, pos = 0, at
  while pos do
    left = left + 1
    pos = text:find("\n", pos + 1, true)
  end
  -- every newline after the cut ends one line; a last line without a newline was counted by the miss above
  if text:sub(-1) == "\n" then
    left = left - 1
  end
  return text:sub(1, at) .. ("… %d more lines (⏎ opens the whole diff)\n"):format(left), left
end

--- The CLI line for a range, so the menu can show what Enter would run.
--- @param range string
--- @return string
function M.range_cmd(range)
  return "git diff " .. range
end

--- The two-dot range between two picked commits, oldest first, whatever order
--- they were picked in. Two-dot, not three: on a hand-picked pair you want
--- "what changed between these", not the merge-base view.
--- @param a GitGudCommit
--- @param b GitGudCommit
--- @return string
function M.pair_range(a, b)
  local older, newer = a, b
  if a.index < b.index then
    older, newer = b, a
  end
  return older.hash .. ".." .. newer.hash
end

--- "3 merge conflicts in 2 files". A file with no markers (rename/delete) still
--- counts as one conflict.
--- @param conflicts MergeConflict[]
--- @return string
function M.conflict_summary(conflicts)
  local n = 0
  for _, c in ipairs(conflicts) do
    n = n + math.max(c.hunks, 1)
  end
  return ("%d merge conflict%s in %d file%s"):format(n, n == 1 and "" or "s", #conflicts, #conflicts == 1 and "" or "s")
end

--- @param state GitGudState
--- @return string
function M.who(state)
  return state.detached and "HEAD" or state.branch
end

--- Why the menu opened instead of a diff: the repo facts that ruled out an
--- automatic pick. Shown at the top of the menu.
--- @param state GitGudState
--- @param forced boolean|nil the user asked for the menu
--- @param key string|nil the key that opened it, default "<leader>gd"
--- @return string
function M.menu_reason(state, forced, key)
  local parts = {}
  if forced then
    parts[#parts + 1] = ("Opened because you asked for the menu with %s."):format(key or "<leader>gd")
  end
  if state.dirty then
    parts[#parts + 1] = key == "<leader>gD"
        and "The tree has uncommitted changes; the first row shows them together with the branch's commits."
      or "The tree has uncommitted changes; on its own the diff key would show those."
  else
    parts[#parts + 1] = "The working tree is clean, so there is nothing uncommitted to show."
  end
  if state.detached then
    parts[#parts + 1] = "HEAD is detached, so there is no branch to compare against trunk."
  elseif not state.base then
    parts[#parts + 1] = "No origin/main or origin/master exists to compare the branch against."
  elseif state.ahead then
    parts[#parts + 1] = ("%s is ahead of %s; that diff is a row below."):format(state.branch, state.base)
  else
    parts[#parts + 1] = ("%s adds nothing on top of %s."):format(state.branch, state.base)
  end
  if state.behind > 0 then
    parts[#parts + 1] = ("It is %d commit(s) behind %s as of your last fetch."):format(state.behind, state.base)
  end
  return table.concat(parts, " ")
end

--- The trunk warning for a note, or nil when there is nothing to say. Yellow
--- when behind with no conflicts, red when merging would conflict.
--- @param state GitGudState
--- @param fetched boolean|nil refs were just fetched, so "behind" is current
--- @return string[]|nil lines, string|nil level
function M.trunk_warning(state, fetched)
  if state.behind == 0 then
    return nil
  end
  local who = M.who(state)
  if state.conflicts and #state.conflicts > 0 then
    return {
      ("! %s is out of date with %s: %s."):format(who, state.base, M.conflict_summary(state.conflicts)),
    },
      "error"
  end
  if state.conflicts then
    return {
      ("No conflicts detected, but %s is not up to date with %s"):format(who, state.base),
      fetched and ("(%d commit(s) behind, just fetched)."):format(state.behind)
        or ("(%d commit(s) behind, as of your last fetch)."):format(state.behind),
    },
      "warn"
  end
end

return M
