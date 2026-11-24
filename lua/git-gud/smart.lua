--- The diff key's brain: the right diff for the repo's state, or the menu.
---
--- A dirty tree is unambiguous (you have uncommitted work, you want to see it),
--- so that opens the worktree diff straight away. A clean tree is not: the
--- answer could be the branch, the last commit or an older one, so that opens
--- the menu. Asking for the menu (a count) forces it.
---
--- When the branch is behind the trunk and merging would conflict, a popup lists
--- the conflicting files before the diff opens. Behind without conflicts is a
--- yellow note instead.
local dialogs = require "git-gud.dialogs"
local entries = require "git-gud.entries"
local git = require "git-gud.git"
local menu = require "git-gud.menu"
local state_mod = require "git-gud.state"
local text = require "git-gud.text"
local ui = require "git-gud.ui"
local viewer = require "git-gud.viewer"

local M = {}

local TITLE = " git diff "

--- Diff whatever was typed in the menu: a range, or a single ref.
--- @param cwd string
--- @param input string
function M.diff_text(cwd, input)
  input = vim.trim(input)
  if input == "" then
    ui.error_popup("Nothing selected and nothing typed.", TITLE)
    return
  end
  local from, to = viewer.parse_target(input)
  if to then
    if not git.rev_exists(cwd, from) or not git.rev_exists(cwd, to) then
      ui.error_popup("Unknown revision in range: " .. input, TITLE)
      return
    end
    viewer.range(cwd, input)
    return
  end
  if git.rev_exists(cwd, input) then
    viewer.commit(cwd, input)
    return
  end
  ui.error_popup(
    table.concat({
      "Unknown revision: " .. input,
      "",
      "Type a ref (HEAD~3, a hash, a branch) or a range (a..b, a...b).",
    }, "\n"),
    TITLE
  )
end

--- Open the menu for a repo state.
--- @param state GitGudState
--- @param opts { forced?: boolean, trunk_first?: boolean, key?: string }|nil
function M.open_menu(state, opts)
  opts = opts or {}
  menu.open {
    state = state,
    reason = text.menu_reason(state, opts.forced, opts.key),
    entries = entries.menu_entries(state, { trunk_first = opts.trunk_first }),
    on_text = function(input)
      M.diff_text(state.cwd, input)
    end,
  }
end

--- The diff itself, once the checks are out of the way.
--- @param state GitGudState
--- @param opts { force_menu?: boolean }|nil
function M.proceed(state, opts)
  local forced = opts and opts.force_menu
  local action = state_mod.choose(state, forced)
  local warning, level = text.trunk_warning(state)

  if action == "worktree" then
    local lines = {
      "Uncommitted changes found: showing the working tree vs HEAD.",
      "For the branch, a commit or a range, open the menu (:GitGud menu).",
    }
    if warning then
      vim.list_extend(lines, { "" })
      vim.list_extend(lines, warning)
    end
    viewer.worktree(state.cwd)
    ui.toast_after_open(lines, { level = level, timeout_ms = 7000 })
    return
  end

  local function next_step()
    if action == "nothing" then
      ui.info_popup("Nothing to diff.\n\nClean tree and no commits yet.", TITLE)
    else
      M.open_menu(state, { forced = forced })
    end
  end

  -- The warning comes first and the menu waits for Enter, so the two never
  -- fight over focus.
  if warning then
    ui.notice(warning, { title = TITLE, level = level, on_close = next_step })
  else
    next_step()
  end
end

--- Smart diff: worktree when dirty, otherwise the menu.
--- @param opts { force_menu?: boolean }|nil
function M.diff_smart(opts)
  local cwd = git.repo_cwd()
  if not git.ensure_repo(cwd) then
    return
  end
  local state = state_mod.repo_state(cwd)
  if state_mod.needs_check(state) then
    dialogs.conflict_check(state, function()
      M.proceed(state, opts)
    end)
    return
  end
  M.proceed(state, opts)
end

return M
