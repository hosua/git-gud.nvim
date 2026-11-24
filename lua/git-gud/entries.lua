--- The rows of the diff menu and of the "compare this commit with..." menu.
--- Built from a GitGudState; each row's `run` shows its diff in lazydiff.
local git = require "git-gud.git"
local state_mod = require "git-gud.state"
local text = require "git-gud.text"
local viewer = require "git-gud.viewer"

local M = {}

--- @class GitGudEntry
--- @field kind "action"|"commit"
--- @field label string
--- @field explain string one or two sentences: what this row would show
--- @field cmd string the git CLI line this row is equivalent to
--- @field run fun()
--- @field commit GitGudCommit|nil

--- Show what HEAD changed since it left `ref`. With uncommitted work that is the
--- merge base against the working tree, so saved-but-uncommitted edits are in
--- it; without, the plain three-dot range.
--- @param state GitGudState
--- @param ref string
function M.show_since(state, ref)
  if state_mod.has_uncommitted(state) then
    local mb = state_mod.merge_base(state.cwd, ref)
    if mb then
      viewer.range(state.cwd, mb)
      return
    end
  end
  viewer.range(state.cwd, ref .. "...HEAD")
end

local function worktree_row(state)
  return {
    kind = "action",
    label = "working tree vs HEAD",
    explain = "Every uncommitted change in the repo, staged and unstaged, against HEAD.",
    cmd = "git diff HEAD",
    run = function()
      viewer.worktree(state.cwd)
    end,
  }
end

--- The rows about the trunk: branch + uncommitted, branch commits only, another branch.
local function trunk_rows(state)
  local rows = {}
  local who = text.who(state)
  local uncommitted = state_mod.has_uncommitted(state)

  if state.merge_base and uncommitted then
    rows[#rows + 1] = {
      kind = "action",
      label = ("%s + uncommitted vs %s"):format(who, state.base),
      explain = ("Everything since %s left %s: its commits plus what is saved but not committed. "):format(
        who,
        state.base
      ) .. ("The merge base (%s) against the working tree. New untracked files are not part of a git diff."):format(
        state.merge_base
      ),
      cmd = ("git diff %s  # merge-base %s HEAD"):format(state.merge_base, state.base),
      run = function()
        viewer.range(state.cwd, state.merge_base)
      end,
    }
  end

  if state.ahead then
    local range = state.base .. "...HEAD"
    rows[#rows + 1] = {
      kind = "action",
      label = ("%s vs %s (commits only)"):format(who, state.base),
      explain = ("Everything this branch has committed on top of %s (from the merge base to HEAD). "):format(
        state.base
      ) .. "Uncommitted work is left out.",
      cmd = text.range_cmd(range),
      run = function()
        viewer.range(state.cwd, range)
      end,
    }
  end

  local refs = state_mod.branch_refs(state)
  if #refs > 0 then
    rows[#rows + 1] = {
      kind = "action",
      label = "HEAD vs another branch...",
      explain = "A second list of branches, trunk first, then remote and local ones by most recent commit. "
        .. "Enter there shows what HEAD changed since it branched off the one you pick"
        .. (uncommitted and ", uncommitted work included." or "."),
      cmd = uncommitted and "git diff $(git merge-base <branch> HEAD)" or "git diff <branch>...HEAD",
      run = function()
        require("git-gud.dialogs").branches {
          cwd = state.cwd,
          refs = refs,
          uncommitted = uncommitted,
          on_select = function(ref)
            M.show_since(state, ref)
          end,
        }
      end,
    }
  end
  return rows
end

--- Menu rows, best guess first. `trunk_first` puts the rows about the trunk on
--- top (the pick menu); otherwise the working tree leads.
--- @param state GitGudState
--- @param opts { trunk_first?: boolean }|nil
--- @return GitGudEntry[]
function M.menu_entries(state, opts)
  local entries = {}
  local first = state.dirty and { worktree_row(state) } or {}
  local second = trunk_rows(state)
  if opts and opts.trunk_first then
    first, second = second, first
  end
  vim.list_extend(entries, first)
  vim.list_extend(entries, second)

  if #state.commits > 0 then
    entries[#entries + 1] = {
      kind = "action",
      label = "last commit (HEAD)",
      explain = "What the most recent commit changed, against its parent.",
      cmd = "git show HEAD",
      run = function()
        viewer.commit(state.cwd, "HEAD")
      end,
    }
  end
  for _, c in ipairs(state.commits) do
    entries[#entries + 1] = {
      kind = "commit",
      label = c.hash .. "  " .. c.title,
      explain = ("What commit %s alone changed, against its parent."):format(c.hash),
      cmd = "git show " .. c.hash,
      commit = c,
      run = function()
        viewer.commit(state.cwd, c.hash)
      end,
    }
  end
  return entries
end

--- What a marked commit can be compared with: the smart ends of a range. Each
--- item's `rev` is what lazydiff gets.
--- @param state GitGudState
--- @param c GitGudCommit
--- @return table[] list_menu items: label, hint, rev, or branch = true
function M.compare_targets(state, c)
  local who = text.who(state)
  local items = {}
  local uncommitted = state_mod.has_uncommitted(state)
  if uncommitted then
    items[#items + 1] = {
      label = ("%s + uncommitted (working tree)"):format(who),
      hint = "git diff " .. c.hash,
      rev = c.hash,
    }
  end
  -- Rows that compare commits only are yellow when there is uncommitted work,
  -- since they leave it out.
  local commits_only = uncommitted and "warn" or nil
  local left_out = commits_only and ", uncommitted work left out" or ""
  -- c..HEAD is empty when c is HEAD.
  if c.index > 1 then
    items[#items + 1] = {
      label = ("HEAD (%s, commits only)"):format(who),
      hint = ("git diff %s..HEAD%s"):format(c.hash, left_out),
      rev = c.hash .. "..HEAD",
      level = commits_only,
    }
  end
  -- What is pushed: the branch's remote copy.
  local remote_ref = "origin/" .. state.branch
  if not state.detached and git.rev_exists(state.cwd, remote_ref) then
    items[#items + 1] = {
      label = ("%s (pushed, commits only)"):format(remote_ref),
      hint = ("git diff %s..%s%s"):format(c.hash, remote_ref, left_out),
      rev = c.hash .. ".." .. remote_ref,
      level = commits_only,
    }
  end
  if state.base then
    items[#items + 1] = {
      label = state.base .. " (trunk)",
      hint = ("git diff %s..%s"):format(c.hash, state.base),
      rev = c.hash .. ".." .. state.base,
    }
  end
  if #state_mod.branch_refs(state) > (state.base and 1 or 0) then
    items[#items + 1] = {
      label = "another branch...",
      hint = ("pick one, then git diff %s..<branch>"):format(c.hash),
      branch = true,
    }
  end
  return items
end

return M
