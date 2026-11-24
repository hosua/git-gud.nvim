--- The small menus around the main diff menu: the merge-conflict check, the
--- "diff this range?" question, "compare this commit with...", and the branch
--- list. All popup.nvim list menus.
local entries = require "git-gud.entries"
local git = require "git-gud.git"
local link = require "git-gud.link"
local state_mod = require "git-gud.state"
local text = require "git-gud.text"
local ui = require "git-gud.ui"
local viewer = require "git-gud.viewer"

local M = {}

--- Branches get an ahead/behind hint for this many rows; past that the hint
--- would cost a git call per row for a list nobody reads that far down.
local HINT_ROWS = 40

--- The popup shown before diffing when merging the trunk into HEAD would
--- conflict. Enter goes on to the diff, q stops there.
--- @param state GitGudState
--- @param continue fun()
--- @param fetched boolean|nil the refs were just fetched, so "behind" is current
function M.conflict_check(state, continue, fetched)
  local who = text.who(state)
  local header, groups = {}, {}
  if state.conflicts and #state.conflicts > 0 then
    header[#header + 1] = {
      text = ("! %s is out of date with %s: %s."):format(who, state.base, text.conflict_summary(state.conflicts)),
      level = "error",
    }
    header[#header + 1] = fetched and ("%d commit(s) behind, just fetched."):format(state.behind)
      or ("%d commit(s) behind, as of your last fetch. The pick key fetches first."):format(state.behind)
    local items = {}
    for _, c in ipairs(state.conflicts) do
      items[#items + 1] = {
        label = c.path,
        hint = c.hunks > 0 and ("%d conflict%s"):format(c.hunks, c.hunks == 1 and "" or "s")
          or "conflict (rename or delete, no markers)",
        level = "error",
      }
    end
    groups[#groups + 1] = { title = ("Files that would conflict with %s"):format(state.base), items = items }
  end
  require("popup.list_menu").open {
    title = "git diff: check before diffing",
    header = header,
    groups = groups,
    select_desc = "continue to the diff",
    on_select = function(_, close)
      close()
      state_mod.mark_seen(state)
      continue()
    end,
  }
end

--- B's last step: the command, then diff it, go back, or open the compare page
--- in the browser.
--- @param spec { cwd: string, a: GitGudCommit, b: GitGudCommit, back: fun() }
function M.confirm_range(spec)
  local range = text.pair_range(spec.a, spec.b)
  local older, newer = range:match "^(.-)%.%.(.-)$"
  local url, url_err = link.compare_url(spec.cwd, older, newer)
  local actions = {
    back = spec.back,
    diff = function()
      viewer.range(spec.cwd, range)
    end,
    web = function()
      if not url then
        ui.error_popup(url_err or "No web page for this repo.", " git diff ")
        return
      end
      local _, err = vim.ui.open(url)
      if err then
        ui.error_popup(("Could not open %s\n\n%s"):format(url, err), " git diff ")
      end
    end,
  }
  local function choose(id)
    return function(_, close)
      close()
      vim.schedule(actions[id])
    end
  end
  require("popup.list_menu").open {
    title = "Diff this range?",
    header = {
      "B) the two marked commits, oldest..newest:",
      "",
      { text = "$ " .. text.range_cmd(range), level = "info" },
      "",
      "In the browser (q):",
      { text = url or (url_err or "no web page"):gsub("\n.*", ""), level = url and "info" or "warn" },
    },
    groups = {
      {
        title = "What now?",
        hide_count = true,
        items = {
          { id = "back", label = "No, go back and choose again" },
          { id = "diff", label = "Yes, open the diff", level = "ok" },
          { id = "web", label = "Open the compare page in the browser", hint = older .. "..." .. newer },
        },
      },
    },
    keys = {
      { key = "y", desc = "open the diff", fn = choose "diff" },
      { key = "n", desc = "go back and choose again", fn = choose "back" },
      { key = "<Esc>", desc = "go back and choose again", fn = choose "back" },
      { key = "q", desc = "open the compare page in the browser", fn = choose "web" },
    },
    on_select = function(item, close)
      choose(item.id)(item, close)
    end,
    -- Esc goes back like n and q opens the browser, so neither dismisses.
    dismiss_keys = {},
  }
end

--- Pick a branch to compare HEAD (or `spec.from`, a commit) with. The trunk is
--- listed first, then the rest by most recent commit. Enter runs
--- spec.on_select(ref).
--- @param spec { cwd: string, refs: string[], uncommitted?: boolean, from?: string, on_select: fun(ref: string) }
function M.branches(spec)
  local from = spec.from
  local items = {}
  for i, ref in ipairs(spec.refs) do
    local hint
    if i <= HINT_ROWS then
      local counts = git.line(spec.cwd, "rev-list", "--left-right", "--count", (from or "HEAD") .. "..." .. ref)
      local ahead, behind = counts:match "^(%d+)%s+(%d+)$"
      hint = ahead and ("%s ahead, %s behind"):format(ahead, behind) or nil
    end
    items[#items + 1] = { id = ref, label = ref, hint = hint }
  end
  local header = {
    from
        and ("Enter shows git diff %s..<branch>: what changed from commit %s to the tip of the branch."):format(
          from,
          from
        )
      or (
        spec.uncommitted and "Enter shows HEAD since it branched off the one you pick, uncommitted work included."
        or "Enter shows git diff <branch>...HEAD: HEAD since it branched off the one you pick."
      ),
  }
  require("popup.list_menu").open {
    title = ("git diff: compare %s with which branch?"):format(from or "HEAD"),
    header = header,
    groups = { { title = "Branches", items = items } },
    select_desc = "diff",
    on_select = function(item, close)
      close()
      vim.schedule(function()
        spec.on_select(item.id)
      end)
    end,
  }
end

--- Ask what to compare a marked commit with, then diff from the commit to that.
--- @param state GitGudState
--- @param c GitGudCommit
function M.compare(state, c)
  local items = entries.compare_targets(state, c)
  if #items == 0 then
    ui.info_popup(
      ("Nothing to compare %s with.\n\nIt is HEAD, the tree is clean and there is no trunk or other branch."):format(
        c.hash
      ),
      " git diff "
    )
    return
  end
  require("popup.list_menu").open {
    title = ("git diff: compare %s with..."):format(c.hash),
    header = {
      ("%s  %s  (%s)"):format(c.hash, c.title, c.age),
      "Enter diffs from this commit to the row you pick; each row shows its git command.",
    },
    groups = { { title = "Compare with", hide_count = true, items = items } },
    select_desc = "diff",
    on_select = function(item, close)
      close()
      vim.schedule(function()
        if not item.branch then
          viewer.range(state.cwd, item.rev)
          return
        end
        M.branches {
          cwd = state.cwd,
          refs = state_mod.branch_refs(state),
          from = c.hash,
          on_select = function(ref)
            viewer.range(state.cwd, c.hash .. ".." .. ref)
          end,
        }
      end)
    end,
  }
end

return M
