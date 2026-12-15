--- Custom patches: the files of one commit, the hunk and line picker, and the
--- Patch menu. The selection lives in git-gud.git.patch; nothing here changes a
--- repository except through `ctx.apply`, the one guarded mutation path.
local git = require "git-gud.git"
local patch = require "git-gud.git.patch"
local tree = require "git-gud.tree"
local palette = require "git-gud.screens.palette"
local M = {}

local function ui()
  return require "opentui.ui"
end

local function short(oid)
  return oid:sub(1, 7)
end

local function describe(ctx)
  local s = patch.summary(ctx.dir)
  if not s then
    return "No patch yet: pick files, hunks or lines of a commit"
  end
  return ("%d file%s, %d line%s from %s"):format(
    s.files,
    s.files == 1 and "" or "s",
    s.lines,
    s.lines == 1 and "" or "s",
    short(s.oid)
  )
end

local function fail(e, ctx)
  vim.schedule(function()
    ui().notice(tostring(e), { level = "error", wait = true, on_close = ctx and ctx.refocus })
  end)
end

---------------------------------------------------------------------------
-- The Patch menu

local RESET = { id = "reset", label = "reset patch", hint = "forget every picked change" }

--- Commits from the patch's own commit down to the root: where it can move to.
local function older_than(ctx, oid, include_self)
  local res = git.run(ctx.dir, "rev-list", oid)
  local ok = {}
  for line in res.stdout:gmatch "%x+" do
    ok[line] = true
  end
  local out = {}
  for _, r in ipairs(require("git-gud.git.home").read(ctx.dir).rows.commits) do
    if ok[r.data.oid] and (include_self or r.data.oid ~= oid) then
      out[#out + 1] = r
    end
  end
  return out
end

local function rewrite(ctx, action, label, title, detail, opts)
  local sig = patch.signature(ctx.dir)
  -- A successful rewrite spends the patch; a refused one keeps it.
  ctx.ask(title, detail, function()
    ctx.apply(action, nil, vim.tbl_extend("force", { sig = sig }, opts or {}), label)
  end)
end

function M.menu(ctx)
  local s = patch.summary(ctx.dir)
  if not s then
    return ui().notice(
      "No patch yet.\nOpen a commit's files (⏎ in the Log), then ␣ picks a file or ⏎ picks hunks and lines.",
      { level = "info", wait = true, on_close = ctx.refocus }
    )
  end
  local rows = {
    { id = "apply", label = "apply", hint = "to the working tree" },
    { id = "reverse", label = "apply in reverse", hint = "undo it in the working tree" },
    { id = "copy", label = "copy patch to clipboard" },
    {
      id = "remove",
      label = "remove from commit",
      hint = "rewrites " .. short(s.oid) .. " and the commits above it",
      hl = "danger",
    },
    { id = "index", label = "move to index", hint = "out of the commit and into the working tree", hl = "danger" },
    { id = "new", label = "move into new commit", hint = "right above " .. short(s.oid), hl = "danger" },
    { id = "before", label = "move into new commit before…", hint = "pick an older commit", hl = "danger" },
    { id = "existing", label = "move to selected commit…", hint = "pick an older commit", hl = "danger" },
    RESET,
  }
  local commit = vim.fn.strtrans(git.line(ctx.dir, "log", "-1", "--format=%h %s", s.oid))
  palette.pick("Patch · " .. describe(ctx), rows, function(choice)
    local id = choice.id
    if id == "apply" or id == "reverse" then
      ctx.apply(
        id == "apply" and "patch_apply" or "patch_reverse",
        nil,
        { sig = patch.signature(ctx.dir) },
        choice.label
      )
    elseif id == "copy" then
      local text = patch.text(ctx.dir)
      vim.fn.setreg('"', text)
      vim.fn.setreg("+", text)
      ui().toast("Copied the patch", { level = "ok" })
    elseif id == "reset" then
      patch.reset(ctx.dir)
      ctx.refocus()
      ui().toast("Patch cleared", { level = "ok" })
    elseif id == "remove" then
      rewrite(
        ctx,
        "patch_remove",
        "remove from commit",
        "remove the patch from " .. commit,
        "rewrites the commits above it",
        nil
      )
    elseif id == "index" then
      rewrite(
        ctx,
        "patch_index",
        "move to index",
        "move the patch out of " .. commit,
        "rewrites the commits above it",
        nil
      )
    elseif id == "new" then
      ui().input {
        parent = true,
        title = "Move into new commit",
        prompt = "Commit message",
        on_submit = function(message)
          if message and vim.trim(message) ~= "" then
            rewrite(
              ctx,
              "patch_new_commit",
              "move into new commit",
              "move the patch into a new commit above " .. commit,
              "rewrites the commits above it",
              { message = message }
            )
          end
        end,
      }
    else
      local include_self = id == "before"
      local targets = older_than(ctx, s.oid, include_self)
      palette.pick(id == "before" and "New commit goes before" or "Move the patch into", targets, function(target)
        local function go(message)
          local where = vim.fn.strtrans(target.label)
          rewrite(
            ctx,
            id == "before" and "patch_new_commit_before" or "patch_existing",
            choice.label,
            id == "before" and ("insert a commit before " .. where) or ("move the patch into " .. where),
            "rewrites the commits above it",
            { target = target.data.oid, message = message }
          )
        end
        if id == "before" then
          ui().input {
            parent = true,
            title = "New commit before",
            prompt = "Commit message",
            on_submit = function(message)
              if message and vim.trim(message) ~= "" then
                go(message)
              end
            end,
          }
        else
          go()
        end
      end)
    end
  end)
end

---------------------------------------------------------------------------
-- Line and hunk picker

local function line_rows(file, oid, dir)
  local entry = (patch.get(dir) or { files = {} }).files[file.path]
  local sections = {}
  for hi, h in ipairs(file.hunks) do
    local rows = {}
    for li, l in ipairs(h.lines) do
      local want = entry and (entry.whole or (entry.lines or {})[hi .. ":" .. li])
      local change = l.k == "+" or l.k == "-"
      rows[#rows + 1] = {
        id = ("h%d:%d"):format(hi, li),
        label = vim.fn.strtrans(l.k .. l.t),
        hl = l.k == "+" and "ok" or l.k == "-" and "danger" or nil,
        marked = change and want and true or nil,
        data = { hunk = hi, line = li, change = change },
      }
    end
    sections[#sections + 1] = { id = "h" .. hi, title = h.header, rows = rows }
  end
  return sections
end

--- @param oid string the commit
--- @param path string a file of it
function M.builder(ctx, oid, path, on_change)
  local file_ok, file = pcall(patch.file, ctx.dir, oid, path)
  if not file_ok then
    return fail(file, ctx)
  end
  if file.whole_only then
    return ui().notice(
      "This file can only be added as a whole (binary, new mode or empty change): use ␣ in the file list.",
      { level = "info", wait = true }
    )
  end
  local handle
  local function render()
    local patch_sections = {}
    for _, s in ipairs(line_rows(file, oid, ctx.dir)) do
      patch_sections[s.id] = { rows = s.rows }
    end
    handle:update {
      title = "Pick changes · " .. vim.fn.strtrans(path) .. " · " .. describe(ctx),
      sections = patch_sections,
    }
  end
  local function toggle(picks)
    local success, err = pcall(patch.toggle_lines, ctx.dir, oid, path, picks)
    if not success then
      return fail(err)
    end
    render()
    if on_change then
      on_change()
    end
  end
  local function hunk_picks(hi)
    local picks = {}
    for li, l in ipairs(file.hunks[hi].lines) do
      if l.k == "+" or l.k == "-" then
        picks[#picks + 1] = { hi, li }
      end
    end
    return picks
  end
  local first
  for _, s in ipairs(line_rows(file, oid, ctx.dir)) do
    for _, r in ipairs(s.rows) do
      first = first or (r.data.change and r.id)
    end
  end
  handle = ui().list {
    parent = true,
    id = "git-gud.patch-lines:" .. oid .. ":" .. path,
    title = "Pick changes · " .. vim.fn.strtrans(path) .. " · " .. describe(ctx),
    columns = 1,
    esc = ui().features.esc and "close" or nil,
    start = ui().features.start and first or nil,
    sections = line_rows(file, oid, ctx.dir),
    keys = {
      { key = "<Space>", desc = "pick line", action = "line", priority = 1 },
      { key = "a", desc = "pick hunk", action = "hunk", priority = 1 },
      { key = "A", desc = "pick file", action = "file", priority = 2 },
      { key = "<C-p>", desc = "patch", action = "menu", priority = 2 },
    },
    on_close = function()
      if ctx.pop then
        ctx.pop(handle)
        ctx.refocus()
      end
    end,
    on_action = function(action, event)
      local data = event.row and event.row.data
      if action == "menu" then
        return M.menu(ctx)
      elseif action == "file" then
        local picks = {}
        for hi = 1, #file.hunks do
          vim.list_extend(picks, hunk_picks(hi))
        end
        return toggle(picks)
      end
      if not data then
        return
      end
      if action == "line" then
        if not data.change then
          return ui().toast("Only added or removed lines can be picked", { level = "info" })
        end
        toggle { { data.hunk, data.line } }
      elseif action == "hunk" then
        toggle(hunk_picks(data.hunk))
      end
    end,
  }
  if ctx.push then
    ctx.push(handle)
  end
  return handle
end

---------------------------------------------------------------------------
-- The files of a commit

local function escape(path)
  return (path:gsub("[^%w%./_-]", function(c)
    return ("%%%02X"):format(c:byte())
  end))
end

--- @param view { tree: boolean, collapsed: table<string, boolean> }|nil
local function file_rows(ctx, oid, view)
  local list = patch.files(ctx.dir, oid)
  local function file_row(f, label)
    local st = patch.file_state(ctx.dir, oid, f.path)
    return {
      id = "f:" .. escape(f.path),
      label = vim.fn.strtrans(label),
      hint = st == "all" and "in patch" or st == "some" and "some lines in patch" or "",
      hl = f.status == "A" and "ok" or f.status == "D" and "danger" or nil,
      marked = st == "all" or nil,
      data = { path = f.path, status = f.status },
    }
  end
  local out = {}
  if not (view and view.tree) then
    for _, f in ipairs(list) do
      out[#out + 1] = file_row(f, f.status .. " " .. f.path)
    end
    return out
  end
  for _, e in ipairs(tree.build(list, view.collapsed)) do
    local pad = ("  "):rep(e.depth)
    if e.kind == "dir" then
      local under = tree.under(list, e.path)
      local all = #under > 0
      for _, f in ipairs(under) do
        all = all and patch.file_state(ctx.dir, oid, f.path) == "all"
      end
      out[#out + 1] = {
        id = "d:" .. escape(e.path),
        label = vim.fn.strtrans(pad .. (e.folded and "▸ " or "▾ ") .. e.name .. "/"),
        hint = all and "in patch" or "",
        marked = all or nil,
        data = { dir = e.path },
      }
    else
      out[#out + 1] = file_row(e.file, pad .. e.file.status .. " " .. e.name)
    end
  end
  return out
end

--- @param ctx table Home context
--- @param row { oid: string, name: string } a commit row
function M.files(ctx, row)
  local oid = row.oid
  local view = { tree = false, collapsed = {} }
  local listed, rows = pcall(file_rows, ctx, oid, view)
  if not listed then
    return fail(rows, ctx)
  end
  if #rows == 0 then
    return ui().notice("This commit changes no files", { level = "info", wait = true, on_close = ctx.refocus })
  end
  local subject = vim.fn.strtrans(git.line(ctx.dir, "log", "-1", "--format=%h %s", oid))
  local handle
  local function title()
    return "Files · " .. subject .. " · " .. describe(ctx)
  end
  local function render()
    handle:update { title = title(), sections = { files = { rows = file_rows(ctx, oid, view) } } }
  end
  local function guard(fn, ...)
    local success, err = pcall(fn, ...)
    if not success then
      return fail(err)
    end
    render()
  end
  handle = ui().list {
    parent = true,
    id = "git-gud.commit-files:" .. oid,
    title = title(),
    columns = 1,
    search = ui().features.search_filter and "filter" or ui().features.search or nil,
    esc = ui().features.esc and "close" or nil,
    start = ui().features.start and rows[1].id or nil,
    sections = { { id = "files", title = "Files", rows = rows } },
    select_desc = ui().features.select_desc and "pick changes" or nil,
    keys = {
      { key = "<Space>", desc = "pick file", action = "toggle", priority = 1 },
      { key = "a", desc = "pick all", action = "all", priority = 2 },
      { key = "<C-p>", desc = "patch", action = "menu", priority = 1 },
      { key = "v", desc = "review the whole commit", action = "review", priority = 2 },
      { key = "y", desc = "copy path", action = "copy", priority = 3 },
      { key = "t", desc = "tree view", action = "tree", priority = 3 },
      { key = "-", desc = "collapse all", action = "collapse", priority = 4 },
      { key = "=", desc = "expand all", action = "expand", priority = 4 },
      { key = "<C-t>", desc = "difftool", action = "difftool", priority = 4 },
      { key = "e", desc = "edit", action = "edit", priority = 3 },
      { key = "o", desc = "open in default application", action = "open", priority = 3 },
      { key = "c", desc = "checkout file", action = "checkout", priority = 3, danger = true, confirm = false },
      { key = "d", desc = "remove from commit", action = "discard", priority = 2, danger = true, confirm = false },
    },
    preview = {
      position = "right",
      on_preview = function(r, cb)
        if not (r and r.data) then
          return cb(nil, "Nothing selected")
        end
        local f_ok, f = pcall(patch.file, ctx.dir, oid, r.data.path)
        if f_ok then
          cb {
            diff = require("git-gud.text").clip(f.text, require("git-gud.config").get().preview_lines),
            title = r.label,
          }
        else
          cb(nil, tostring(f))
        end
      end,
    },
    on_close = function()
      if ctx.pop then
        ctx.pop(handle)
        ctx.refocus()
      end
    end,
    on_select = function(r)
      if r and r.data and r.data.dir then
        view.collapsed[r.data.dir] = not view.collapsed[r.data.dir] or nil
        return render()
      end
      if r and r.data then
        M.builder(ctx, oid, r.data.path, render)
      end
    end,
    on_action = function(action, event)
      local data = event.row and event.row.data
      if action == "menu" then
        return M.menu(ctx)
      elseif action == "all" then
        return guard(patch.toggle_all, ctx.dir, oid)
      elseif action == "tree" then
        view.tree = not view.tree
        return render()
      elseif action == "collapse" or action == "expand" then
        if not view.tree then
          return ui().toast("Press t for the tree view first", { level = "info" })
        end
        view.collapsed = {}
        if action == "collapse" then
          for _, d in ipairs(tree.dirs(patch.files(ctx.dir, oid))) do
            view.collapsed[d] = true
          end
        end
        return render()
      end
      if not data then
        return
      end
      if data.dir then
        if action == "toggle" then
          return guard(patch.toggle_dir, ctx.dir, oid, data.dir)
        end
        return ui().toast("Select a file (this is a directory)", { level = "info" })
      end
      if action == "difftool" then
        local difftool = require "git-gud.git.difftool"
        local row_like = { group = "commits", oid = oid, ref = oid, name = data.path }
        local planned, err = pcall(difftool.plan, ctx.dir, row_like, data.path)
        if not planned then
          return fail(err, ctx)
        end
        handle:close "select"
        return ctx.leave(function()
          difftool.launch(ctx.dir, row_like, data.path)
        end)
      end
      if action == "toggle" then
        guard(patch.toggle_file, ctx.dir, oid, data.path)
      elseif action == "copy" then
        vim.fn.setreg('"', data.path)
        vim.fn.setreg("+", data.path)
        ui().toast("Copied " .. vim.fn.strtrans(data.path), { level = "ok" })
      elseif action == "review" then
        handle:close "select"
        require("git-gud.screens.home").dispatch("show", vim.tbl_extend("force", ctx, { row = row }))
      elseif action == "open" then
        local path = ctx.dir .. "/" .. data.path
        if not vim.uv.fs_stat(path) then
          return fail(data.path .. " is not in the working tree")
        end
        local opened, err = vim.ui.open(path)
        if not opened then
          return fail(err or "Nothing could open that file")
        end
      elseif action == "edit" then
        handle:close "select"
        ctx.leave(function()
          vim.api.nvim_cmd({ cmd = "edit", args = { ctx.dir .. "/" .. data.path }, magic = { file = false } }, {})
        end)
      elseif action == "checkout" then
        ctx.ask(
          "replace the working copy of " .. vim.fn.strtrans(data.path),
          "with its version in " .. subject,
          function()
            ctx.apply(
              "file_checkout",
              { group = "commits", oid = oid, ref = oid, name = data.path },
              { path = data.path },
              "checkout file"
            )
          end
        )
      elseif action == "discard" then
        local sel = patch.get(ctx.dir)
        if sel then
          return fail "A patch is being built: reset it first (Patch menu), so nothing is mixed up"
        end
        ctx.ask(
          "remove " .. vim.fn.strtrans(data.path) .. " changes from " .. subject,
          "rewrites the commits above it",
          function()
            local picked, err = pcall(patch.toggle_file, ctx.dir, oid, data.path)
            if not picked then
              return fail(err)
            end
            ctx.apply("patch_remove", nil, { sig = patch.signature(ctx.dir) }, "remove file changes from the commit")
            patch.reset(ctx.dir)
            -- The commit was rewritten: this window still names the old hash, so close it.
            local still_there = git.run(ctx.dir, "merge-base", "--is-ancestor", oid, "HEAD").code == 0
            if not still_there and handle:is_open() then
              handle:close "select"
            end
          end
        )
      end
    end,
  }
  if ctx.push then
    ctx.push(handle)
  end
  return handle
end

return M
