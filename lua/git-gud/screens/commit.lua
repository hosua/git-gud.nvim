--- Commit drafts stay in memory. The long-message editor is an acwrite
--- buffer, not .git/COMMIT_EDITMSG (which another git process may own).
local git = require "git-gud.git"
local M = {}

local function stamp(dir)
  local tree = git.run(dir, "write-tree")
  if tree.code ~= 0 then
    error(vim.trim(tree.stderr), 0)
  end
  return git.line(dir, "rev-parse", "--verify", "HEAD") .. ":" .. tree.stdout
end

local function editor(message, resume)
  vim.cmd.tabnew()
  local buf = vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_set_name(buf, "git-gud://draft/" .. buf .. "/COMMIT_EDITMSG")
  vim.bo[buf].buftype = "acwrite"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "gitcommit"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(message, "\n", { plain = true }))
  vim.api.nvim_create_autocmd("BufWriteCmd", {
    buffer = buf,
    callback = function()
      local text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
      vim.bo[buf].modified = false
      vim.schedule(function()
        vim.api.nvim_buf_delete(buf, { force = false })
        resume(text)
      end)
    end,
  })
end

function M.open(ctx, amend)
  local ui, cwd = require "opentui.ui", ctx.dir
  local original = stamp(cwd)
  local function form(message, amend_value, skip_hooks)
    local subject, body = message:match "^([^\n]*)\n?(.*)$"
    ui.form {
      parent = true,
      title = "Commit · " .. vim.fs.basename(cwd),
      fields = {
        { id = "message", label = "Subject", type = "text", value = subject },
        { id = "amend", label = "Amend HEAD", type = "toggle", value = amend_value },
        { id = "skip_hooks", label = "Skip pre-commit hooks", type = "toggle", value = skip_hooks },
        { id = "editor", label = "Edit full message in Neovim", type = "toggle", value = false },
      },
      on_submit = function(values)
        local text = values.message .. (body ~= "" and "\n" .. body or "")
        if values.editor then
          if ctx.handle then
            ctx.handle:close()
          end
          return vim.schedule(function()
            editor(text, function(edited)
              form(edited, values.amend, values.skip_hooks)
            end)
          end)
        end
        local function submit()
          if original ~= stamp(cwd) then
            error("HEAD or staged files changed. Review them and reopen the form.", 0)
          end
          ctx.apply("commit", nil, { message = text, amend = values.amend, skip_hooks = values.skip_hooks })
        end
        if values.amend then
          ctx.ask("Replace the last commit", git.line(cwd, "log", "-1", "--format=%h %s"), submit)
        else
          submit()
        end
      end,
    }
  end
  form(amend and git.run(cwd, "log", "-1", "--format=%B").stdout:gsub("\n+$", "") or "", amend, false)
end

return M
