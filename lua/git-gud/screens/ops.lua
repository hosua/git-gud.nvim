--- The dialogs behind Home's history, conflict, tag and remote actions. Each
--- flow ends in `ctx.apply(id, row, opts)`, the one guarded mutation path.
local git = require "git-gud.git"
local rebase = require "git-gud.git.rebase"
local remote = require "git-gud.git.remote"
local palette = require "git-gud.screens.palette"
local M = {}

--- A remote name for `cb`: none is an error, one is used, several are asked.
local function choose_remote(ctx, title, cb)
  local ui = require "opentui.ui"
  local list = remote.list(ctx.dir)
  if #list == 0 then
    return ui.notice("This repository has no remotes: add one in the Repo tab", { level = "warn" })
  end
  if #list == 1 then
    return cb(list[1].name)
  end
  local rows = {}
  for _, r in ipairs(list) do
    rows[#rows + 1] = { id = r.name, label = vim.fn.strtrans(r.name), hint = vim.fn.strtrans(r.url), data = r }
  end
  palette.pick(title, rows, function(choice)
    cb(choice.data.name)
  end)
end

local function branch_rows(ctx, prefix)
  local rows = {}
  local snap = require("git-gud.git.home").read(ctx.dir)
  for _, r in ipairs(snap.rows.remote_refs) do
    if not prefix or r.data.name:sub(1, #prefix + 1) == prefix .. "/" then
      rows[#rows + 1] = r
    end
  end
  return rows
end

local HANDLERS = {}

function HANDLERS.rebase_start(ctx, _, row)
  local ui = require "opentui.ui"
  local ok, plan = pcall(rebase.plan, ctx.dir, row.oid)
  if not ok then
    return ui.notice(tostring(plan), { level = "error", wait = true })
  end
  require("git-gud.screens.rebase").open(ctx, plan)
end

function HANDLERS.reword(ctx, m, row)
  local subject = git.line(ctx.dir, "log", "-1", "--format=%s", row.oid)
  require("opentui.ui").input {
    parent = true,
    title = m.desc,
    prompt = "Subject",
    default = subject,
    on_submit = function(text)
      if text then
        ctx.apply("reword", row, { message = text })
      end
    end,
  }
end

local function tag_form(ctx, m, row)
  require("opentui.ui").form {
    parent = true,
    title = m.desc,
    fields = {
      { id = "name", label = "Name", type = "text", value = "" },
      { id = "message", label = "Message (annotated when set)", type = "text", value = "" },
    },
    on_submit = function(values)
      ctx.apply("tag", row, { name = values.name, message = values.message }, "tag")
    end,
  }
end
HANDLERS.new_tag = tag_form
HANDLERS.tag_commit = tag_form

function HANDLERS.delete_branch(ctx, m, row, proceed)
  if row.group == "remote_refs" then
    return ctx.apply("delete_remote_branch", row, nil, "delete remote branch")
  elseif row.group == "tags" then
    local rows = { { id = "@local", label = "local tag", hint = "this repository only" } }
    for _, r in ipairs(remote.list(ctx.dir)) do
      rows[#rows + 1] =
        { id = r.name, label = "on " .. vim.fn.strtrans(r.name), hint = "deletes it from the remote", hl = "danger" }
    end
    return palette.pick("Delete tag " .. vim.fn.strtrans(row.name), rows, function(choice)
      local remote_name = choice.id ~= "@local" and choice.id or nil
      ctx.ask(m.desc, vim.fn.strtrans(row.name) .. (remote_name and (" on " .. remote_name) or ""), function()
        ctx.apply("delete_tag", row, { remote = remote_name }, "delete tag")
      end)
    end)
  end
  proceed()
end

function HANDLERS.push_ref(ctx, _, row)
  if row.group == "tags" then
    return choose_remote(ctx, "Push tag " .. vim.fn.strtrans(row.name) .. " to", function(name)
      ctx.apply("push_tag", row, { remote = name }, "push tag")
    end)
  end
  if remote.upstream(ctx.dir, row.name) then
    return ctx.apply("push", row, nil, "push")
  end
  choose_remote(ctx, "Push " .. vim.fn.strtrans(row.name) .. " to (sets upstream)", function(name)
    ctx.apply("push", row, { remote = name }, "push")
  end)
end

function HANDLERS.push(ctx)
  local branch = git.line(ctx.dir, "symbolic-ref", "--quiet", "--short", "HEAD")
  if branch == "" then
    return require("opentui.ui").notice("Not on a branch", { level = "warn" })
  end
  if remote.upstream(ctx.dir, branch) then
    return ctx.apply("push", nil, nil, "push")
  end
  choose_remote(ctx, "Push " .. vim.fn.strtrans(branch) .. " to (sets upstream)", function(name)
    ctx.apply("push", nil, { remote = name }, "push")
  end)
end

function HANDLERS.upstream(ctx, _, row)
  if row.group == "remote_refs" then
    return ctx.apply("upstream_from", row, nil, "set upstream")
  end
  local rows = {
    { id = "set", label = "set upstream…", hint = "choose a remote branch" },
    { id = "unset", label = "unset upstream" },
    { id = "reset", label = "reset this branch to its upstream", hint = "drops its unpushed commits", hl = "danger" },
  }
  palette.pick("Upstream of " .. vim.fn.strtrans(row.name), rows, function(choice)
    if choice.id == "unset" then
      ctx.apply("upstream_unset", row, nil, "unset upstream")
    elseif choice.id == "reset" then
      local ok_plan, plan = pcall(remote.upstream_plan, ctx.dir, row.name)
      if not ok_plan then
        return require("opentui.ui").notice(tostring(plan), { level = "error", wait = true, on_close = ctx.refocus })
      end
      local how = plan.current and "hard reset: the working tree is overwritten" or "moves the branch ref only"
      local lost = plan.lost > 0 and (", dropping %d local commit%s"):format(plan.lost, plan.lost == 1 and "" or "s")
        or ""
      ctx.ask(
        "reset " .. vim.fn.strtrans(plan.branch) .. " to " .. vim.fn.strtrans(plan.upstream),
        how .. lost,
        function()
          ctx.apply("upstream_reset", row, nil, "reset to upstream")
        end
      )
    else
      local refs = branch_rows(ctx)
      palette.pick("Upstream for " .. vim.fn.strtrans(row.name), refs, function(target)
        ctx.apply("upstream_set", row, { remote_ref = target.data.name }, "set upstream")
      end)
    end
  end)
end

function HANDLERS.remote_branches(ctx, _, row)
  local rows = branch_rows(ctx, row.name)
  palette.pick("Branches of " .. vim.fn.strtrans(row.name), rows, function(target)
    require("git-gud.screens.home").dispatch("switch", vim.tbl_extend("force", ctx, { row = target.data }))
  end)
end

function HANDLERS.remote_add(ctx, m)
  require("opentui.ui").form {
    parent = true,
    title = m.desc,
    fields = {
      { id = "name", label = "Name", type = "text", value = "" },
      { id = "url", label = "URL or path", type = "text", value = "" },
    },
    on_submit = function(values)
      ctx.apply("remote_add", nil, values, "new remote")
    end,
  }
end

local function remote_input(ctx, row, action, prompt, default, field)
  require("opentui.ui").input {
    parent = true,
    title = prompt,
    prompt = prompt,
    default = default,
    on_submit = function(text)
      if text then
        ctx.apply(action, row, { [field] = text })
      end
    end,
  }
end

function HANDLERS.remote_rename(ctx, _, row)
  remote_input(ctx, row, "remote_rename", "New remote name", row.name, "name")
end

function HANDLERS.remote_edit(ctx, _, row)
  local rows = { { id = "name", label = "rename" }, { id = "url", label = "change URL" } }
  palette.pick("Edit remote " .. vim.fn.strtrans(row.name), rows, function(choice)
    if choice.id == "name" then
      remote_input(ctx, row, "remote_rename", "New remote name", row.name, "name")
    else
      local current = ""
      for _, r in ipairs(remote.list(ctx.dir)) do
        if r.name == row.name then
          current = r.url
        end
      end
      remote_input(ctx, row, "remote_url", "New URL", current, "url")
    end
  end)
end

function HANDLERS.operation(ctx)
  local ui = require "opentui.ui"
  local progress = require("git-gud.git.util").progress(ctx.dir)
  if not progress or progress.kind == "bisect" then
    return ui.toast(
      progress and "A bisect is running: use b to mark or reset it" or "Nothing is in progress",
      { level = "info" }
    )
  end
  local rows = { { id = "continue", label = "continue the " .. progress.kind } }
  if progress.kind ~= "merge" then
    rows[#rows + 1] =
      { id = "skip", label = "skip this step", hint = "drops the stopped commit's changes", hl = "warn" }
  end
  rows[#rows + 1] = {
    id = "abort",
    label = "abort the " .. progress.kind,
    hint = "restores the state before it started",
    hl = "danger",
  }
  palette.pick(progress.kind .. " in progress", rows, function(choice)
    require("git-gud.screens.home").dispatch("op_" .. choice.id, ctx)
  end)
end

function HANDLERS.resolve(ctx, _, row)
  require("git-gud.screens.conflict").open(ctx, row)
end

for name, fn in pairs(require "git-gud.screens.ops_repo") do
  HANDLERS[name] = fn
end

function M.run(id, ctx, m, row, proceed)
  local handler = HANDLERS[id] or (id:match "^custom_" and HANDLERS.custom)
  if not handler then
    return false
  end
  handler(ctx, m, row, proceed)
  return true
end

return M
