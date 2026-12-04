-- Feed the actual Lua tabs spec to the pinned host's deterministic renderer.
-- Regenerate intentionally with UPDATE_HOME_FRAMES=1 make integration.
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h")
local core = vim.fs.normalize(vim.env.OPENTUI_DIR or root .. "/../opentui.nvim")
local bin = core .. "/bin/opentui-nvim"
if vim.fn.executable(bin) ~= 1 then
  print "skip Home frames: build OPENTUI_DIR first"
  return
end
local repo = require "gitrepo"
local golden = root .. "/tests/frames"

describe("OpenTUI Home frames", function()
  it("renders all tabs, unborn and detached HEAD, and a conflicted merge", function()
    vim.opt.rtp:append(core)
    local ui = require "opentui.ui"
    local real_tabs, old = ui.tabs, vim.fn.getcwd()
    local env = { "GIT_AUTHOR_DATE", "GIT_COMMITTER_DATE", "GIT_TEST_DATE_NOW" }
    local saved = {}
    for i, key in ipairs(env) do
      saved[i] = vim.env[key]
      vim.env[key] = i == 3 and "1610000100" or "1610000000 +0000"
    end
    local success, err = pcall(function()
      local dir, out = tmpdir(), tmpdir()
      vim.cmd.cd(dir)
      repo.git(dir, "init", "-qb", "main")
      local wire
      ui.tabs = function(spec)
        wire = ui.wire(require("opentui.pane").normalize("tabs", spec))
      end
      local function snapshot(names)
        require("git-gud.screens.home").open()
        local steps = {}
        for i, name in ipairs(names) do
          steps[#steps + 1] = { key = tostring(i) }
          steps[#steps + 1] = { frame = name }
        end
        vim.fn.writefile({ vim.json.encode(wire) }, out .. "/spec.json")
        vim.fn.writefile({ vim.json.encode(steps) }, out .. "/keys.json")
        local result = vim
          .system({
            bin,
            "host",
            "--spec=" .. out .. "/spec.json",
            "--script=" .. out .. "/keys.json",
            "--frames=" .. out,
            "--size=100x18",
            "--theme=" .. core .. "/ts/test/fixtures/theme_pinned.json",
          })
          :wait()
        eq(0, result.code, result.stderr)
        for _, name in ipairs(names) do
          local file = name .. ".txt"
          local frame = vim.fn.readfile(out .. "/" .. file)
          if vim.env.UPDATE_HOME_FRAMES == "1" then
            vim.fn.mkdir(golden, "p")
            vim.fn.writefile(frame, golden .. "/" .. file)
          end
          eq(vim.fn.readfile(golden .. "/" .. file), frame, name)
        end
      end
      snapshot { "empty" }
      repo.commit(dir, "fixture", "base\n", "initial revision")
      repo.git(dir, "switch", "-qc", "topic")
      repo.commit(dir, "fixture", "topic\n", "topic revision")
      repo.git(dir, "switch", "main")
      repo.commit(dir, "fixture", "main\n", "main revision")
      repo.write(dir .. "/fixture", "stashed\n")
      repo.git(dir, "stash", "push", "-m", "a saved change")
      repo.write(dir .. "/new", "added\n")
      snapshot { "status", "log", "branches", "stash" }
      repo.git(dir, "switch", "--detach", "HEAD")
      snapshot { "detached" }
      repo.git(dir, "switch", "main")
      ok(not pcall(repo.git, dir, "merge", "topic"))
      snapshot { "merge" }
    end)
    ui.tabs = real_tabs
    vim.cmd.cd(old)
    vim.opt.rtp:remove(core)
    for i, key in ipairs(env) do
      vim.env[key] = saved[i]
    end
    assert(success, err)
  end)
end)
