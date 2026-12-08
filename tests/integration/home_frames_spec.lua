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
      local function host(names, steps)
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
      local function snapshot(names)
        require("git-gud.screens.home").open()
        local steps = {}
        for i, name in ipairs(names) do
          steps[#steps + 1] = { key = tostring(i) }
          steps[#steps + 1] = { frame = name }
        end
        host(names, steps)
      end
      --- a list screen opened over Home: capture the spec it hands to ui.list
      local function screen(name, open)
        local real_list = ui.list
        ui.list = function(spec)
          -- `parent` says where the window is drawn, not what it shows: the core strips it too.
          local plain = vim.tbl_extend("force", {}, spec)
          plain.parent = nil
          wire = ui.wire(require("opentui.spec").normalize(plain))
          return setmetatable({}, {
            __index = function()
              return function() end
            end,
          })
        end
        local success, err = pcall(open)
        ui.list = real_list
        assert(success, err)
        host({ name }, { { frame = name } })
      end
      local function find(group, text)
        for _, row in ipairs(require("git-gud.git.home").read(dir).rows[group]) do
          if row.label:find(text, 1, true) then
            return row.data
          end
        end
        error("no row " .. text)
      end
      local function ctx_for()
        return {
          dir = dir,
          ask = function() end,
          apply = function() end,
          refresh = function() end,
          leave = function() end,
        }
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
      repo.git(dir, "remote", "add", "origin", "/srv/example.git")
      snapshot { "status", "log", "branches", "stash", "reflog", "repo" }
      repo.git(dir, "switch", "--detach", "HEAD")
      snapshot { "detached" }
      repo.git(dir, "switch", "main")
      ok(not pcall(repo.git, dir, "merge", "topic"))
      snapshot { "merge" }
      screen("conflict-screen", function()
        require("git-gud.screens.conflict").open(ctx_for(), find("conflicts", "fixture"))
      end)
      repo.git(dir, "merge", "--abort")
      vim.fn.delete(dir .. "/new")
      local home = require "git-gud.git.home"
      screen("rebase-plan", function()
        local plan = require("git-gud.git.rebase").plan(dir, find("commits", "initial revision").oid)
        plan.entries[2].action = "squash"
        require("git-gud.screens.rebase").open(ctx_for(), plan)
      end)
      home.apply(dir, "stop", find("commits", "initial revision"))
      snapshot { "rebase-status", "rebase-log" }
      home.apply(dir, "op", nil, { op = "abort" })
      home.apply(dir, "drop", find("commits", "initial revision"))
      snapshot { "rebase-conflict" }
      home.apply(dir, "op", nil, { op = "abort" })
      -- phase 2c: the patch screens and the bisect menu
      local P = require "git-gud.git.patch"
      local screens = require "git-gud.screens.patch"
      local main_rev = find("commits", "main revision")
      P.toggle_file(dir, main_rev.oid, "fixture")
      screen("commit-files", function()
        screens.files(ctx_for(), main_rev)
      end)
      P.reset(dir)
      P.toggle_lines(dir, main_rev.oid, "fixture", { { 1, 2 } })
      screen("patch-builder", function()
        screens.builder(ctx_for(), main_rev.oid, "fixture")
      end)
      screen("patch-menu", function()
        screens.menu(ctx_for())
      end)
      P.reset(dir)
      screen("bisect-menu", function()
        require("git-gud.screens.ops").run("bisect", ctx_for(), { desc = "bisect: start, mark or reset" }, main_rev)
      end)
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
