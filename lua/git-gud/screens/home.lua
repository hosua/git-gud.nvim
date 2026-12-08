--- Home owns one repository-scoped context. Keys, row selection and menus
--- all reach the same dispatch path, including its confirmation boundary.
local git = require "git-gud.git"
local repo = require "git-gud.git.home"
local registry = require "git-gud.actions"
local palette = require "git-gud.screens.palette"
local M = {}

local TABS = {
  { "status", "Status", "file_diff", { "staged", "unstaged", "untracked", "conflicts" } },
  { "log", "Log", "commit_files", { "commits" } },
  { "branches", "Branches", "switch", { "local_refs", "remote_refs", "tags" } },
  { "stash", "Stash", "stash_apply", { "stashes" } },
  { "reflog", "Reflog", "checkout", { "reflog" } },
  { "repo", "Repo", "remote_branches", { "remotes", "worktrees", "submodules", "bisect" } },
}
-- What ⏎ does on a row of each group when it is not the tab's default.
local ENTER = { worktrees = "worktree_switch", submodules = "submodule_enter", bisect = "bisect" }
-- Lists that narrow as you type with `/`. The Log keeps `/` as find (lazygit's own split).
local FILTER_TABS = { status = true, branches = true, stash = true, reflog = true, repo = true }
local TITLES = {
  staged = "Staged",
  unstaged = "Unstaged",
  untracked = "Untracked",
  conflicts = "Conflicts",
  commits = "Commits",
  local_refs = "Local",
  remote_refs = "Remote",
  tags = "Tags",
  stashes = "Stashes",
  reflog = "HEAD reflog",
  remotes = "Remotes",
  worktrees = "Worktrees",
  submodules = "Submodules",
  bisect = "Bisect marks",
}

local RESET_MODES = {
  { id = "soft", label = "soft", hint = "move HEAD only; index and files stay" },
  { id = "mixed", label = "mixed", hint = "move HEAD and clear the index; files stay" },
  { id = "hard", label = "hard", hint = "move HEAD and reset files: uncommitted work is lost", hl = "danger" },
}

local function ask(title, target, proceed)
  require("opentui.ui").confirm {
    parent = true,
    title = title,
    danger = true,
    lines = { title .. "?", target },
    choices = { { key = "y", label = "proceed" }, { key = "n", label = "cancel", default = true } },
    on_choice = function(key)
      if key == "y" then
        proceed()
      end
    end,
  }
end

--- A preview shows the first screens of a diff; the pane would hold every line of a rewritten file.
local function clip(text)
  return (require("git-gud.text").clip(text, require("git-gud.config").get().preview_lines))
end

local function preview(dir, data, label)
  if not data then
    return nil, "Nothing selected"
  end
  local g = data.group
  local args
  if g == "commits" then
    args = { "show", "--stat", "--format=fuller", data.oid }
  elseif g == "stashes" then
    args = { "stash", "show", "-p", "--include-untracked", data.oid }
  elseif g == "remotes" then
    args = { "remote", "show", "-n", "--", data.name }
  elseif g == "worktrees" then
    local lines = { data.name, "" }
    local res = git.run(dir, "log", "-5", "--format=%h %s (%ar)", data.oid)
    vim.list_extend(lines, vim.split(res.stdout, "\n", { plain = true, trimempty = true }))
    return { diff = clip(table.concat(lines, "\n") .. "\n"), title = label }
  elseif g == "submodules" then
    local res = git.run(dir, "--literal-pathspecs", "submodule", "summary", "--", data.name)
    return {
      diff = res.stdout ~= "" and clip(res.stdout) or ("Submodule " .. data.name .. " (" .. (data.oid or "") .. ")\n"),
      title = label,
    }
  elseif g == "bisect" or g == "reflog" or g == "todo" then
    args = { "show", "--stat", "--format=fuller", data.oid }
  elseif g == "staged" then
    args = { "diff", "--cached", "--", data.name }
  elseif g == "untracked" then
    local stat = vim.uv.fs_lstat(dir .. "/" .. data.name)
    if not stat or not (stat.type == "file" or stat.type == "link") then
      return nil, "Not a regular file"
    end
    args = { "diff", "--no-index", "--", "/dev/null", data.name }
  elseif g == "unstaged" or g == "conflicts" then
    args = { "diff", "--", data.name }
  else
    args = { "show", "--stat", "-1", data.oid }
  end
  local res = git.run(dir, "--literal-pathspecs", "--no-pager", unpack(args))
  if res.code ~= 0 and not (g == "untracked" and res.code == 1) then
    return nil, res.stderr
  end
  return { diff = clip(res.stdout), title = label }
end

function M.dispatch(id, ctx)
  local m = registry.get("home." .. id).meta
  local row = ctx.row
  if row and row.group == "todo" then
    return require("opentui.ui").notice(
      "That is a step of the rebase in progress: continue or abort it (O)",
      { level = "info" }
    )
  end
  if m.groups and not (row and vim.tbl_contains(m.groups, row.group)) then
    local rows, snap = {}, repo.read(ctx.dir)
    for _, group in ipairs(m.groups) do
      vim.list_extend(rows, snap.rows[group])
    end
    return palette.pick("Select target · " .. m.desc, rows, function(target)
      M.dispatch(id, vim.tbl_extend("force", ctx, { row = target.data }))
    end)
  end
  local ui = require "opentui.ui"
  if id == "reset" and not ctx.mode then
    return palette.pick("Reset to " .. vim.fn.strtrans(row.name) .. " · mode", RESET_MODES, function(choice)
      M.dispatch(id, vim.tbl_extend("force", ctx, { mode = choice.id }))
    end)
  end
  -- Pin what the user is shown: the confirmed discard must hit that very file.
  local sig = id == "discard" and row and repo.fingerprint(ctx.dir, row) or nil
  local function execute()
    if id == "commit" or id == "amend" then
      require("git-gud.screens.commit").open(ctx, id == "amend")
    elseif id == "refresh" then
      ctx.refresh()
    elseif id == "copy" then
      local hash = git.line(ctx.dir, "rev-parse", "--short", row.oid)
      vim.fn.setreg('"', hash)
      vim.fn.setreg("+", hash)
      ui.toast("Copied " .. hash, { level = "ok" })
    elseif id == "edit" then
      ctx.leave(function()
        -- `#`, `%` and wildcards in a filename must stay literal.
        vim.api.nvim_cmd({ cmd = "edit", args = { ctx.dir .. "/" .. row.name }, magic = { file = false } }, {})
      end)
    elseif id == "show" or id == "file_diff" or id == "branch_diff" or id == "stash_diff" then
      local opts = { cwd = ctx.dir, mode = "diff" }
      if id == "show" then
        opts.mode, opts.target = "show", row.oid
      elseif id == "branch_diff" then
        opts.target = row.oid .. "..HEAD"
      elseif id == "stash_diff" then
        local patch, err = preview(ctx.dir, row)
        if not patch then
          error(err, 0)
        end
        opts.mode, opts.stdin = "patch", patch.diff
      else
        opts.mode = row.group == "staged" and "staged" or "diff"
        opts.paths = { row.name }
      end
      ctx.leave(function()
        require("git-gud.diff").open(opts)
      end)
    elseif id == "new_branch" or id == "rename" or id == "branch_from" then
      ui.input {
        parent = true,
        title = m.desc,
        prompt = "Branch name",
        on_submit = function(name)
          if name then
            ctx.apply(id == "branch_from" and "new_branch" or id, row, { name = name }, m.desc)
          end
        end,
      }
    elseif id:match "^op_" then
      ctx.apply("op", nil, { op = id:sub(4) }, m.desc)
    elseif
      require("git-gud.screens.ops").run(id, ctx, m, row, function()
        ctx.apply(id, row, sig and { sig = sig } or nil)
      end)
    then
      return
    elseif id == "stash_new" then
      ui.form {
        parent = true,
        title = "New stash",
        fields = {
          { id = "message", label = "Message", type = "text", value = "" },
          { id = "untracked", label = "Include untracked files", type = "toggle", value = false },
        },
        on_submit = function(values)
          ctx.apply(id, nil, values)
        end,
      }
    else
      ctx.apply(id == "reset" and ctx.mode ~= "soft" and "reset_" .. ctx.mode or id, row, sig and { sig = sig } or nil)
    end
  end
  if m.confirm and not (id == "delete_branch" and row and row.group == "tags") then
    local title = id == "reset" and ("reset branch (" .. ctx.mode .. ")") or m.desc
    local target = row and vim.fn.strtrans(row.name) or ctx.dir
    if id == "undo" or id == "redo" then
      -- The move is what the user confirms, not the row under the cursor.
      local move = require("git-gud.git.reflog").describe(ctx.dir, id)
      if not move then
        return execute()
      end
      target = vim.fn.strtrans(move)
    end
    return ctx.ask(title, target, execute)
  end
  execute()
end

local function keys(tab)
  local out =
    { { key = ".", desc = "row actions", action = "menu" }, { key = ":", desc = "palette", action = "palette" } }
  for _, a in ipairs(registry.list()) do
    local m = a.meta
    if registry.on_tab(m, tab) and m.key then
      -- Confirm centrally: a palette selection has no corresponding core key.
      out[#out + 1] =
        { key = m.key, desc = m.desc, action = a.id, danger = m.confirm, confirm = false, priority = m.priority }
    end
  end
  return out
end

local function section_rows(snap, group)
  -- An empty section stays empty: a placeholder row would be counted.
  if group == "commits" and #snap.rows.todo > 0 then
    -- The steps a rebase in progress has left sit above the commits.
    return vim.list_extend(vim.deepcopy(snap.rows.todo), snap.rows.commits)
  end
  return snap.rows[group]
end

-- Status keys that act on every marked file when the core has `V` range marks.
local RANGE_KEYS = {
  ["home.stage"] = { verb = "stage", groups = { "unstaged", "untracked", "conflicts" } },
  ["home.unstage"] = { verb = "unstage", groups = { "staged" } },
  ["home.discard"] = { verb = "discard", groups = { "unstaged", "untracked" } },
}

--- The marked rows of one action's groups, as row data. nil when nothing is marked (the key
--- then acts on the cursor row); `{}` when rows are marked but none suits the action.
local function marked_files(ctx, name, event)
  local range = RANGE_KEYS[name]
  if not range or type(event) ~= "table" or type(event.marked) ~= "table" or #event.marked == 0 then
    return nil
  end
  local want, out, snap = {}, {}, repo.read(ctx.dir)
  for _, id in ipairs(event.marked) do
    want[id] = true
  end
  for _, group in ipairs(range.groups) do
    for _, r in ipairs(snap.rows[group]) do
      if want[r.id] then
        out[#out + 1] = r.data
      end
    end
  end
  return out, range
end

--- Run `verb` on each file in turn: a file that fails does not stop the rest, and the failures
--- are told together. One refresh and one toast for the whole range.
local function apply_range(ctx, verb, files, sigs)
  local ui, failed = require "opentui.ui", {}
  for _, data in ipairs(files) do
    local success, err = pcall(repo.apply, ctx.dir, verb, data, sigs and { sig = sigs[data.name] } or nil)
    if not success then
      failed[#failed + 1] = ("%s: %s"):format(vim.fn.strtrans(data.name), tostring(err))
    end
  end
  ctx.refresh()
  if ctx.handle and ctx.handle.mark then
    pcall(ctx.handle.mark, ctx.handle, {})
  end
  local done = #files - #failed
  if #failed > 0 then
    return vim.schedule(function()
      ui.notice(
        ("%s: %d of %d done\n%s"):format(verb, done, #files, table.concat(failed, "\n")),
        { level = "error", wait = true, on_close = ctx.refocus }
      )
    end)
  end
  ui.toast(("%s · %d file%s"):format(verb, done, done == 1 and "" or "s"), { level = "ok" })
  ctx.refocus()
end

local function range_action(ctx, name, files, range)
  local ui = require "opentui.ui"
  if #files == 0 then
    return ui.notice(("None of the marked files can be used with %s"):format(range.verb), { level = "warn" })
  end
  if range.verb ~= "discard" then
    return apply_range(ctx, range.verb, files)
  end
  -- Pin what the user is shown: each confirmed discard must hit that very file.
  local sigs, lines = {}, { ("Discard %d file%s?"):format(#files, #files == 1 and "" or "s") }
  for _, data in ipairs(files) do
    sigs[data.name] = repo.fingerprint(ctx.dir, data)
    lines[#lines + 1] = ("%s (%s)"):format(
      vim.fn.strtrans(data.name),
      data.group == "untracked" and "deleted" or "reset"
    )
  end
  ui.confirm {
    parent = true,
    title = ("discard %d files"):format(#files),
    danger = true,
    lines = lines,
    choices = { { key = "y", label = "proceed" }, { key = "n", label = "cancel", default = true } },
    on_choice = function(key)
      if key == "y" then
        apply_range(ctx, "discard", files, sigs)
      end
    end,
  }
end

local function tabs(ctx, snap)
  local result, ui = {}, require "opentui.ui"
  for _, tab in ipairs(TABS) do
    local id, sections = tab[1], {}
    for _, group in ipairs(tab[4]) do
      sections[#sections + 1] = { id = group, title = TITLES[group], rows = section_rows(snap, group) }
    end
    local function action(name, event)
      local context = vim.tbl_extend("force", ctx, { tab = id, row = event.row and event.row.data })
      if name == "menu" or name == "palette" then
        return palette.open(context, name == "menu")
      end
      if ui.features.range_marks and id == "status" then
        local files, range = marked_files(ctx, name, event)
        if files then
          return range_action(ctx, name, files, range)
        end
      end
      registry.get(name).fn(context)
    end
    local body = {
      columns = 1,
      -- `V` marks a range of files that stage, unstage and discard then act on.
      multi = (id == "status" and ui.features.range_marks) and true or nil,
      keys = keys(id),
      sections = sections,
      search = (FILTER_TABS[id] and ui.features.search_filter and "filter") or ui.features.search or nil,
      preview = {
        position = "right",
        on_preview = function(row, cb)
          cb(preview(ctx.dir, row.data, row.label))
        end,
      },
      on_action = action,
      on_select = function(row, event)
        if row and row.data then
          action("home." .. (ENTER[row.data.group] or tab[3]), event)
        end
      end,
    }
    for _, section in ipairs(sections) do
      if ui.features.start and section.rows[1] then
        body.start = section.rows[1].id
        break
      end
    end
    result[#result + 1] = { id = id, title = tab[2], spec = body }
  end
  return result
end

--- @param screen string|nil tab id, "palette" or "commit"
--- @param dir string|nil a repository root to open instead of the current buffer's
--- @param parent string|nil the repository this one was entered from (a submodule)
function M.open(screen, dir, parent)
  local loaded, ui = pcall(require, "opentui.ui")
  if not loaded or not ui.features or not ui.features.tabs then
    return require("git-gud.ui").error_popup "Git Home needs opentui.nvim with tabs support."
  end
  local cwd = dir or git.repo_cwd()
  local root = git.run(cwd, "rev-parse", "--show-toplevel")
  if root.code ~= 0 then
    return ui.notice("Not inside a Git worktree", { level = "warn" })
  end
  local ctx = { dir = root.stdout:gsub("\n$", ""), ask = ask, parent = parent }
  local snap = repo.read(ctx.dir)
  local after_close
  ctx.leave = function(fn)
    if ctx.handle and ctx.handle:is_open() then
      after_close = fn
      ctx.handle:close()
    else
      fn()
    end
  end
  ctx.refresh = function()
    if not ctx.handle or not ctx.handle:is_open() then
      return
    end
    snap = repo.read(ctx.dir)
    local patch = { tabs = {}, title = "Git Home · " .. snap.header }
    for _, tab in ipairs(TABS) do
      local sections = {}
      for _, group in ipairs(tab[4]) do
        sections[group] = { rows = section_rows(snap, group) }
      end
      patch.tabs[tab[1]] = { sections = sections }
    end
    ctx.handle:update(patch)
  end
  -- A dialog or list that was open over Home closes and Neovim may hand focus
  -- to the editor underneath; Home must keep the keyboard (rule 07, Modal).
  -- Windows opened over Home (files, builder, menus) form a stack. Closing one
  -- returns the keyboard to the one below it, all the way back to Home.
  ctx.stack = {}
  ctx.push = function(h)
    ctx.stack[#ctx.stack + 1] = h
  end
  ctx.pop = function(h)
    for i = #ctx.stack, 1, -1 do
      if ctx.stack[i] == h then
        table.remove(ctx.stack, i)
        return
      end
    end
  end
  local function refocus()
    -- Deferred: the dialog's own close hands focus back after on_close runs.
    vim.defer_fn(function()
      local target = ctx.handle
      for i = #ctx.stack, 1, -1 do
        if ctx.stack[i]:is_open() then
          target = ctx.stack[i]
          break
        end
      end
      if target and target:is_open() and target.focus and ctx.handle and ctx.handle:is_open() then
        target:focus()
      end
    end, 120)
  end
  ctx.refocus = refocus
  palette.set_current(ctx)
  ctx.apply = function(id, row, opts, label)
    local success, out = pcall(repo.apply, ctx.dir, id, row, opts)
    ctx.refresh()
    if not success then
      -- The confirm that led here is still closing, and focus would fall to the
      -- editor under Home. Show the notice after it, then take focus back.
      return vim.schedule(function()
        ui.notice(tostring(out), {
          level = "error",
          wait = true,
          on_close = refocus,
        })
      end)
    end
    if id == "stash_new" and type(out) == "string" and out:find("No local changes", 1, true) then
      return ui.toast("Nothing to stash", { level = "warn" })
    end
    if type(out) == "table" and out.stopped then
      local hint = out.stopped == "conflict" and "Resolve the files in Status, then press O to continue"
        or out.stopped == "edit" and "Amend as needed, then press O to continue"
        or "Fix it, then press O to continue, skip or abort"
      return vim.schedule(function()
        ui.notice(
          hint .. "\n" .. (out.stopped == "edit" and "" or (out.message or "")),
          { level = "warn", wait = true, on_close = refocus }
        )
      end)
    end
    if id == "copy_pick" and type(out) == "table" then
      refocus()
      return ui.toast(
        out.copied and "Copied for cherry-pick: press V on the target branch" or "Removed from the copied commits",
        { level = "ok" }
      )
    end
    local entry = registry.get("home." .. id)
    ui.toast((label or (entry and entry.meta.desc) or id) .. " · done", { level = "ok" })
    refocus()
  end
  if screen == "palette" then
    return palette.open(ctx, false)
  end
  if screen == "commit" then
    return M.dispatch("commit", ctx)
  end
  ctx.handle = ui.tabs {
    id = "git-gud.home:" .. ctx.dir,
    title = "Git Home · " .. snap.header,
    width = 0.92,
    height = 0.85,
    tabs = tabs(ctx, snap),
    active = screen or "status",
    on_close = function()
      if after_close then
        vim.schedule(after_close)
      end
    end,
  }
  return ctx.handle
end

return M
