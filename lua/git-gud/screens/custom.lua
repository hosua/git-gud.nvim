--- Run one custom command: collect its prompts, show the command that will
--- run when it asked for a confirmation, run it, then refresh Home.
local custom = require "git-gud.git.custom"
local git = require "git-gud.git"
local palette = require "git-gud.screens.palette"
local M = {}

local function ui()
  return require "opentui.ui"
end

--- @param ctx table Home context
--- @param m table the action's meta (m.custom is the config entry)
--- @param row table|nil
function M.run(ctx, m, row)
  local cmd = m.custom
  local branch = git.line(ctx.dir, "symbolic-ref", "--quiet", "--short", "HEAD")
  local env = { Row = row, Repo = { dir = ctx.dir, branch = branch }, Prompt = {} }
  local prompts = cmd.prompts or {}
  local function finish()
    local expanded, err = custom.expand(cmd, env)
    if not expanded then
      return ui().notice(err, { level = "error", wait = true, on_close = ctx.refocus })
    end
    local function go()
      local res = custom.run(ctx.dir, expanded)
      ctx.refresh()
      if res.code ~= 0 then
        local text = vim.trim(res.stderr ~= "" and res.stderr or res.stdout)
        return vim.schedule(function()
          ui().notice(
            (text ~= "" and text or ("exit code " .. res.code)),
            { level = "error", wait = true, on_close = ctx.refocus }
          )
        end)
      end
      if cmd.output == "popup" then
        local text = vim.trim(res.stdout .. (res.stderr ~= "" and ("\n" .. res.stderr) or ""))
        return vim.schedule(function()
          ui().notice(text ~= "" and text or "(no output)", { level = "info", wait = true, on_close = ctx.refocus })
        end)
      end
      ctx.refocus()
      ui().toast(cmd.desc .. " · done", { level = "ok" })
    end
    if cmd.confirm then
      return ctx.ask(cmd.desc, vim.fn.strtrans(custom.show(expanded)), go)
    end
    go()
  end
  local function step(i)
    local p = prompts[i]
    if not p then
      return finish()
    end
    if p.type == "input" then
      ui().input {
        parent = true,
        title = p.title,
        prompt = p.title,
        default = p.default or "",
        on_submit = function(text)
          if text then
            env.Prompt[p.key] = text
            step(i + 1)
          end
        end,
      }
    elseif p.type == "confirm" then
      ctx.ask(p.title, cmd.desc, function()
        step(i + 1)
      end)
    else
      local rows = {}
      for n, o in ipairs(p.options) do
        local name = type(o) == "table" and (o.name or o.value) or o
        rows[#rows + 1] = {
          id = "o" .. n,
          label = vim.fn.strtrans(tostring(name)),
          data = { value = type(o) == "table" and (o.value or o.name) or o },
        }
      end
      palette.pick(p.title, rows, function(choice)
        env.Prompt[p.key] = tostring(choice.data.value)
        step(i + 1)
      end)
    end
  end
  step(1)
end

return M
