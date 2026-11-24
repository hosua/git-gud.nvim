--- The pick key: fetch origin, then show what this branch changed since it left
--- the trunk (uncommitted work included), or open a menu to pick something else.
---
--- With uncommitted work the diff is the merge base against the working tree, so
--- you see your commits and the edits you have not committed yet in one view. A
--- clean tree gets the plain base...HEAD range.
local config = require "git-gud.config"
local dialogs = require "git-gud.dialogs"
local git = require "git-gud.git"
local raw = require "git-gud.raw"
local smart = require "git-gud.smart"
local state_mod = require "git-gud.state"
local text = require "git-gud.text"
local ui = require "git-gud.ui"
local viewer = require "git-gud.viewer"

local M = {}

local TITLE = " git diff "

--- The key the menu names in its header text. Only a label, the mapping is set
--- by the keymaps config.
local MENU_KEY = "<leader>gD"
local MENU_HINT = "The pick menu offers other ranges: commits only, a branch, a commit, or a typed a..b."

--- @class GitGudPick
--- @field rev string what lazydiff gets: a commit (vs working tree) or a range
--- @field what string one sentence for the note shown over the diff

--- What the pick key shows on its own. nil when there is nothing to show.
--- @param state GitGudState
--- @return GitGudPick|nil
function M.pick(state)
  local who = state.detached and "HEAD" or state.branch
  if state_mod.has_uncommitted(state) and state.merge_base then
    return {
      rev = state.merge_base,
      what = ("Showing %s since it left %s, commits plus uncommitted work (merge base %s vs working tree)."):format(
        who,
        state.base,
        state.merge_base
      ),
    }
  end

  if state.ahead then
    return {
      rev = state.base .. "...HEAD",
      what = ("Showing what %s has committed on top of %s. Nothing is uncommitted."):format(who, state.base),
    }
  end

  -- HEAD adds nothing over the trunk. The branch's remote counterpart differs
  -- from HEAD only when HEAD is behind it.
  if not state.detached then
    local remote_ref = "origin/" .. state.branch
    local range = state.base .. "..." .. remote_ref
    if git.rev_exists(state.cwd, remote_ref) and git.range_has_changes(state.cwd, range) then
      return {
        rev = range,
        what = ("%s adds nothing locally; showing %s vs %s instead."):format(who, remote_ref, state.base),
      }
    end
  end
end

--- @param state GitGudState
--- @param opts { raw?: boolean, force_menu?: boolean, fetched?: boolean }
local function show(state, opts)
  local function go()
    if opts.force_menu then
      smart.open_menu(state, { trunk_first = true, key = MENU_KEY })
      return
    end
    local chosen = M.pick(state)
    if not chosen then
      ui.info_popup(
        table.concat({
          "Nothing to show.",
          "",
          ("%s adds no commits on top of %s and nothing is uncommitted."):format(
            state.detached and "HEAD" or state.branch,
            state.base
          ),
          "",
          MENU_HINT,
        }, "\n"),
        TITLE
      )
      return
    end
    if opts.raw then
      raw.show(state.cwd, chosen.rev)
      return
    end
    viewer.range(state.cwd, chosen.rev)
    local lines = { chosen.what, MENU_HINT }
    local warning, level = text.trunk_warning(state, opts.fetched)
    if warning then
      lines[#lines + 1] = ""
      vim.list_extend(lines, warning)
    end
    ui.toast_after_open(lines, { level = level, timeout_ms = 8000 })
  end

  if state_mod.needs_check(state) then
    dialogs.conflict_check(state, go, opts.fetched)
  else
    go()
  end
end

--- Resolve the trunk and hand over, once any fetch has settled. A failed fetch
--- is not fatal: being offline leaves the mapping working against whatever refs
--- are already local, with a warning.
--- @param cwd string
--- @param fetch_err string|nil
--- @param opts { raw?: boolean, force_menu?: boolean, fetched?: boolean }
local function render(cwd, fetch_err, opts)
  local trunk = git.resolve_base(cwd)
  if not trunk then
    local lines = {
      "Could not find an upstream default branch.",
      "",
      "Tried: origin/HEAD, " .. table.concat(config.get().base_refs, ", "),
      "",
    }
    if fetch_err then
      vim.list_extend(lines, { "Fetching from origin also failed:", fetch_err })
    else
      lines[#lines + 1] = "Is a remote named 'origin' configured?"
    end
    ui.error_popup(table.concat(lines, "\n"), TITLE)
    return
  end
  if fetch_err then
    vim.notify(
      "git fetch origin failed; diffing against possibly stale refs.\n" .. fetch_err,
      vim.log.levels.WARN,
      { title = "git diff" }
    )
  end
  local state = state_mod.repo_state(cwd)
  -- repo_state resolves the trunk the same way; keep this call's answer.
  state.base = trunk
  show(state, vim.tbl_extend("force", opts, { fetched = opts.fetched and not fetch_err }))
end

--- Fetch origin, then show the trunk diff or the menu. The fetch is
--- asynchronous: it is a network call and must not freeze the editor.
--- @param opts { raw?: boolean, force_menu?: boolean }|nil
function M.diff_vs_base(opts)
  opts = opts or {}
  local cwd = git.repo_cwd()
  if not git.ensure_repo(cwd) or not git.ensure_commits(cwd) then
    return
  end
  if not git.has_origin(cwd) then
    render(cwd, nil, opts)
    return
  end
  vim.notify("Fetching origin...", vim.log.levels.INFO, { title = "git diff" })
  git.fetch(cwd, config.get().fetch_timeout_ms, function(err)
    -- The notice sits on the message line and nothing else clears it.
    vim.api.nvim_echo({}, false, {})
    render(cwd, err, vim.tbl_extend("force", opts, { fetched = true }))
  end)
end

return M
