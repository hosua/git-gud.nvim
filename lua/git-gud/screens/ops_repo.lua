--- The dialogs behind Home's phase 2c actions: bisect, worktrees, submodules,
--- the Patch menu, custom commands and the log filter. Every flow ends in
--- `ctx.apply(id, row, opts)`, the one guarded mutation path, or in a read-only
--- screen.
local palette = require "git-gud.screens.palette"
local H = {}

local function ui()
  return require "opentui.ui"
end

local function fail(ctx, e)
  vim.schedule(function()
    ui().notice(tostring(e), { level = "error", wait = true, on_close = ctx.refocus })
  end)
end

---------------------------------------------------------------------------
-- Patches

function H.patch_menu(ctx)
  require("git-gud.screens.patch").menu(ctx)
end

function H.commit_files(ctx, _, row)
  require("git-gud.screens.patch").files(ctx, row)
end

function H.sub_commits(ctx, _, row)
  require("git-gud.screens.sub_commits").open(ctx, row)
end

function H.difftool(ctx, _, row)
  local difftool = require "git-gud.git.difftool"
  local planned, err = pcall(difftool.plan, ctx.dir, row)
  if not planned then
    return fail(ctx, err)
  end
  ctx.leave(function()
    difftool.launch(ctx.dir, row)
  end)
end

---------------------------------------------------------------------------
-- Bisect

function H.bisect(ctx, m, row)
  local bisect = require "git-gud.git.bisect"
  local what = vim.fn.strtrans(row.name or row.oid:sub(1, 7))
  if row.group == "bisect" then
    row = { group = "commits", oid = row.oid, ref = row.oid, name = row.name }
  end
  local rows
  if not bisect.state(ctx.dir) then
    rows = {
      { id = "begin_bad", label = "start: " .. what .. " is bad", hint = "the newest known broken commit" },
      { id = "begin_good", label = "start: " .. what .. " is good", hint = "an older commit that worked" },
    }
  else
    rows = {
      { id = "bad", label = "mark " .. what .. " as bad", hl = "danger" },
      { id = "good", label = "mark " .. what .. " as good", hl = "ok" },
      { id = "skip", label = "skip " .. what, hint = "cannot be tested", hl = "warn" },
      { id = "reset", label = "reset bisect", hint = "stop and go back to where you started", hl = "danger" },
    }
  end
  palette.pick("Bisect · " .. m.desc, rows, function(choice)
    local id = choice.id
    if id == "reset" then
      ctx.ask("reset bisect", "returns to the commit you started from", function()
        ctx.apply("bisect_reset", nil, nil, "bisect reset")
      end)
    elseif id:match "^begin_" then
      ctx.apply("bisect_begin", row, { kind = id:sub(7) }, "bisect start")
    else
      ctx.apply("bisect_" .. id, row, nil, "bisect " .. id)
    end
  end)
end

---------------------------------------------------------------------------
-- Worktrees

function H.worktree_new(ctx, m, row)
  local stem = vim.fs.basename(ctx.dir)
  local suggestion = "../" .. stem .. "-" .. (row.name and row.name:gsub("[^%w._-]", "-") or row.oid:sub(1, 7))
  ui().form {
    parent = true,
    title = m.desc,
    fields = {
      { id = "path", label = "Folder", type = "text", value = suggestion },
      { id = "branch", label = "New branch (empty = detached)", type = "text", value = "" },
    },
    on_submit = function(values)
      ctx.apply("worktree_add", row, values, "new worktree")
    end,
  }
end

function H.worktree_switch(ctx, _, row)
  local entry_ok, entry = pcall(require("git-gud.git.worktree").entry, ctx.dir, row.name)
  if not entry_ok then
    return fail(ctx, entry)
  end
  if entry.current then
    return ui().toast("Already in this worktree", { level = "info" })
  end
  local path = entry.path
  ctx.leave(function()
    vim.api.nvim_set_current_dir(path)
    require("git-gud.screens.home").open("repo", path)
  end)
end

function H.worktree_open(ctx, _, row)
  local entry_ok, entry = pcall(require("git-gud.git.worktree").entry, ctx.dir, row.name)
  if not entry_ok then
    return fail(ctx, entry)
  end
  ctx.leave(function()
    vim.api.nvim_cmd({ cmd = "edit", args = { entry.path }, magic = { file = false } }, {})
  end)
end

function H.worktree_remove(ctx, _, row)
  ctx.apply("worktree_remove", row, nil, "remove worktree")
end

---------------------------------------------------------------------------
-- Submodules

function H.submodule_enter(ctx, _, row)
  local sub = require "git-gud.git.submodule"
  local entry_ok, dir = pcall(sub.dir, ctx.dir, row.name)
  if not entry_ok then
    return fail(ctx, dir)
  end
  if not dir then
    return ui().notice(
      "This submodule is not initialized: press u to fetch and update it",
      { level = "warn", wait = true, on_close = ctx.refocus }
    )
  end
  local parent = ctx.dir
  ctx.leave(function()
    require("git-gud.screens.home").open("repo", dir, parent)
  end)
end

function H.submodule_parent(ctx)
  if not ctx.parent then
    return ui().toast("Not inside a submodule", { level = "info" })
  end
  local parent = ctx.parent
  ctx.leave(function()
    require("git-gud.screens.home").open("repo", parent)
  end)
end

function H.submodule_update(ctx, _, row, proceed)
  proceed()
end
H.submodule_init = H.submodule_update

function H.submodule_bulk(ctx)
  palette.pick("Submodules · all", {
    { id = "init", label = "initialize all", hint = "register them without cloning" },
    { id = "update", label = "update all", hint = "clone missing ones and check out the recorded commits" },
    { id = "recursive", label = "update all, recursively" },
    { id = "deinit", label = "deinitialize all", hint = "git refuses ones with local changes", hl = "danger" },
  }, function(choice)
    local function go()
      ctx.apply("submodule_bulk", nil, { kind = choice.id }, "submodules " .. choice.id)
    end
    if choice.id == "deinit" then
      ctx.ask("deinitialize every submodule", "their working folders are emptied", go)
    else
      go()
    end
  end)
end

function H.submodule_new(ctx, m)
  ui().form {
    parent = true,
    title = m.desc,
    fields = {
      { id = "url", label = "URL or path", type = "text", value = "" },
      { id = "path", label = "Folder (relative to the repository)", type = "text", value = "" },
    },
    on_submit = function(values)
      ctx.apply("submodule_add", nil, values, "new submodule")
    end,
  }
end

function H.submodule_url(ctx, _, row)
  ui().input {
    parent = true,
    title = "Submodule URL",
    prompt = "New URL",
    default = (function()
      local found, entry = pcall(require("git-gud.git.submodule").entry, ctx.dir, row.name)
      return found and entry.url or ""
    end)(),
    on_submit = function(url)
      if url then
        ctx.apply("submodule_url", row, { url = url }, "update submodule URL")
      end
    end,
  }
end

function H.submodule_remove(ctx, _, row)
  ctx.apply("submodule_remove", row, nil, "remove submodule")
end

function H.submodule_copy(ctx, _, row)
  vim.fn.setreg('"', row.name)
  vim.fn.setreg("+", row.name)
  ui().toast("Copied " .. vim.fn.strtrans(row.name), { level = "ok" })
end

---------------------------------------------------------------------------
-- Custom commands

--- A picker over the configured commands, for the palette.
function H.custom_commands(ctx)
  local rows = {}
  for _, a in ipairs(require("git-gud.actions").list()) do
    if a.meta.custom then
      rows[#rows + 1] = { id = a.id, label = a.meta.desc, hint = a.meta.key and ("key " .. a.meta.key) or "" }
    end
  end
  if #rows == 0 then
    return ui().notice(
      'No custom commands yet.\nAdd them to setup{ custom_commands = { { desc = "…", command = { "git", "…" } } } }.',
      { level = "info", wait = true, on_close = ctx.refocus }
    )
  end
  palette.pick("Custom commands", rows, function(choice)
    require("git-gud.screens.home").dispatch((choice.id:gsub("^home%.", "")), ctx)
  end)
end

function H.custom(ctx, m, row)
  require("git-gud.screens.custom").run(ctx, m, row)
end

---------------------------------------------------------------------------
-- Filtering the log

function H.filter_log(ctx, m)
  local repo = require "git-gud.git.home"
  local current = repo.filter(ctx.dir) or {}
  ui().form {
    parent = true,
    title = m.desc,
    fields = {
      { id = "author", label = "Author (empty = anyone)", type = "text", value = current.author or "" },
      { id = "path", label = "Path (empty = everything)", type = "text", value = current.path or "" },
    },
    on_submit = function(values)
      local success, err = pcall(repo.set_filter, ctx.dir, values)
      if not success then
        return fail(ctx, err)
      end
      ctx.refresh()
      ctx.refocus()
      ui().toast(repo.filter(ctx.dir) and "Log filtered" or "Log filter cleared", { level = "ok" })
    end,
  }
end

function H.filter_status(ctx)
  local repo = require "git-gud.git.home"
  local current = repo.status_filter(ctx.dir)
  local rows = {}
  for _, mode in ipairs(repo.STATUS_MODES) do
    rows[#rows + 1] = {
      id = mode,
      label = mode == "all" and "all files" or (mode .. " files"),
      hint = mode == current and "showing now" or "",
    }
  end
  palette.pick("Filter files by status", rows, function(choice)
    repo.set_status_filter(ctx.dir, choice.id)
    ctx.refresh()
    ctx.refocus()
  end)
end

function H.filter_text(ctx)
  ui().toast("Press / in a list to narrow it by text; Esc clears", { level = "info" })
  ctx.refocus()
end

return H
