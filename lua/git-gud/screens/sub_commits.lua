--- The commits of one branch, remote branch or tag, opened from Branches. It
--- is the Log's own row type, so every history action runs through Home's
--- `dispatch` (confirmations, guards and `ctx.apply` included); this module
--- only lists rows and routes keys.
local git = require "git-gud.git"
local repo = require "git-gud.git.home"
local palette = require "git-gud.screens.palette"
local M = {}

local function ui()
  return require "opentui.ui"
end

--- Key -> Home action id. Every id is a registered "home.<id>" action.
M.KEYS = {
  { key = "y", desc = "copy hash", id = "copy", priority = 2 },
  { key = "Y", desc = "copy…", action = "copy_menu", priority = 3 },
  { key = "c", desc = "checkout", id = "checkout", priority = 2, danger = true },
  { key = "+", desc = "new branch", id = "branch_from", priority = 3 },
  { key = "o", desc = "open on web", id = "link.open_commit", priority = 3 },
  { key = "b", desc = "bisect", id = "bisect", priority = 3 },
  { key = "w", desc = "new worktree", id = "worktree_new", priority = 3 },
  { key = "C", desc = "copy commit", id = "copy_pick", priority = 2 },
  { key = "X", desc = "reset copied", id = "reset_copied", priority = 3 },
  { key = "R", desc = "reset branch", id = "reset", priority = 3, danger = true },
  { key = "<C-t>", desc = "difftool", id = "difftool", priority = 3 },
}

local function fail(ctx, e)
  vim.schedule(function()
    ui().notice(tostring(e), { level = "error", wait = true, on_close = ctx.refocus })
  end)
end

local function copy(text, what)
  vim.fn.setreg('"', text)
  vim.fn.setreg("+", text)
  ui().toast("Copied " .. what, { level = "ok" })
end

--- The Copy… menu: hash, URL, diff, message or author of one commit.
function M.copy_menu(ctx, row)
  local rows = {
    { id = "hash", label = "full hash" },
    { id = "url", label = "web URL" },
    { id = "diff", label = "diff" },
    { id = "message", label = "message" },
    { id = "author", label = "author" },
  }
  palette.pick("Copy from " .. row.oid:sub(1, 7), rows, function(choice)
    -- The row is a hint: read from the commit it names, nothing else.
    local oid = git.line(ctx.dir, "rev-parse", "--verify", "--end-of-options", row.oid .. "^{commit}")
    if oid == "" or oid ~= row.oid then
      return fail(ctx, "The commit changed; refresh Home")
    end
    local id = choice.id
    if id == "hash" then
      copy(oid, "the hash")
    elseif id == "url" then
      local url, err = require("git-gud.link").commit_url(ctx.dir, oid)
      if not url then
        return fail(ctx, err or "No web URL for this repository")
      end
      copy(url, "the URL")
    else
      local args = ({
        diff = { "show", "--format=", "--patch", oid },
        message = { "log", "-1", "--format=%B", oid },
        author = { "log", "-1", "--format=%an <%ae>", oid },
      })[id]
      local res = git.run(ctx.dir, "--no-pager", unpack(args))
      if res.code ~= 0 then
        return fail(ctx, res.stderr)
      end
      copy((res.stdout:gsub("%s+$", "")), "the " .. id)
    end
  end)
end

--- @param ctx table Home context
--- @param row table a branch, remote branch or tag row
function M.open(ctx, row)
  local ok, found = pcall(repo.commits_of, ctx.dir, row.ref)
  if not ok then
    return fail(ctx, found)
  end
  if #found.rows == 0 then
    return ui().notice("That ref has no commits", { level = "info", wait = true, on_close = ctx.refocus })
  end
  local name = vim.fn.strtrans(row.name)
  local handle
  local tip = found.tip
  local function read()
    local read_ok, fresh = pcall(repo.commits_of, ctx.dir, row.ref)
    if not read_ok then
      if handle and handle:is_open() then
        handle:close "select"
      end
      return nil
    end
    tip = fresh.tip
    return fresh.rows
  end
  local function render()
    local rows = read()
    if rows then
      handle:update { sections = { commits = { rows = rows } } }
    end
  end
  -- A mutation made from here refreshes Home as usual, then this list.
  local inner = vim.tbl_extend("force", ctx, {})
  inner.apply = function(...)
    ctx.apply(...)
    if handle and handle:is_open() then
      render()
    end
  end
  inner.refresh = function()
    ctx.refresh()
    if handle and handle:is_open() then
      render()
    end
  end
  local keys = {}
  for _, k in ipairs(M.KEYS) do
    keys[#keys + 1] = {
      key = k.key,
      desc = k.desc,
      action = k.action or k.id,
      priority = k.priority,
      danger = k.danger,
      confirm = k.danger and false or nil,
    }
  end
  local features = ui().features
  handle = ui().list {
    parent = true,
    id = "git-gud.sub-commits:" .. tostring(row.ref),
    title = "Commits · " .. name,
    columns = 1,
    search = features.search or features.search_filter and "filter" or nil,
    esc = features.esc and "close" or nil,
    start = features.start and found.rows[1].id or nil,
    sections = { { id = "commits", title = "Commits", rows = found.rows } },
    keys = keys,
    select_desc = features.select_desc and "files" or nil,
    preview = {
      position = "right",
      on_preview = function(r, cb)
        if not (r and r.data) then
          return cb(nil, "Nothing selected")
        end
        local res = git.run(ctx.dir, "--no-pager", "show", "--stat", "--format=fuller", r.data.oid)
        if res.code ~= 0 then
          return cb(nil, res.stderr)
        end
        cb {
          diff = require("git-gud.text").clip(res.stdout, require("git-gud.config").get().preview_lines),
          title = r.label,
        }
      end,
    },
    on_close = function()
      if ctx.pop then
        ctx.pop(handle)
        ctx.refocus()
      end
    end,
    on_select = function(r, event)
      if r and r.data then
        event.handle = event.handle or handle
        require("git-gud.screens.home").dispatch("commit_files", vim.tbl_extend("force", inner, { row = r.data }))
      end
    end,
    on_action = function(action, event)
      local data = event.row and event.row.data
      if not data then
        return
      end
      if action == "copy_menu" then
        return M.copy_menu(inner, data)
      end
      local id = action
      if id == "difftool" then
        handle:close "select"
      end
      if id == "link.open_commit" then
        return require("git-gud.actions").get(id).fn(vim.tbl_extend("force", inner, { row = data }))
      end
      require("git-gud.screens.home").dispatch(id, vim.tbl_extend("force", inner, { row = data }))
    end,
  }
  if ctx.push then
    ctx.push(handle)
  end
  return handle
end

return M
