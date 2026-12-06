-- Custom commands from the config: validation, template expansion, quoting,
-- prompts, confirmations and output. Disposable repositories only.
local repo = require "gitrepo"
local S = require "repostate"
local D = require "homedriver"
local C = require "git-gud.git.custom"
local config = require "git-gud.config"
local H = require "git-gud.git.home"
local git = repo.git
local state = S.state

local function fails(fn, ...)
  local success, err = pcall(fn, ...)
  return not success, tostring(err)
end

local function with_config(list, fn)
  config.resolve { custom_commands = list }
  local success, err = pcall(fn)
  config.resolve {}
  assert(success, err)
end

local function grow(d, group, name)
  for _, r in ipairs(H.read(d).rows[group]) do
    if r.data.name == name or r.label:sub(-#name) == name then
      return r.data
    end
  end
  error("no " .. group .. " row: " .. name)
end

local function wait_notice(rec)
  vim.wait(500, function()
    return #rec.notices > 0
  end)
  return rec.notices[#rec.notices]
end

describe("custom commands: validation", function()
  it("accepts a good list and names the bad option otherwise", function()
    eq(nil, C.validate {})
    eq(
      nil,
      C.validate { { desc = "x", command = { "git", "status" }, key = "X", context = "files", output = "popup" } }
    )
    for _, bad in ipairs {
      { { command = "git status" } },
      { { desc = "x" } },
      { { desc = "x", command = {} } },
      { { desc = "x", command = { 1 } } },
      { { desc = "x", command = "" } },
      { { desc = "x", command = "ls", context = "nowhere" } },
      { { desc = "x", command = "ls", output = "terminal" } },
      { { desc = "x", command = "ls", key = 5 } },
      { { desc = "x", command = "ls", prompts = { { type = "slider", title = "t" } } } },
      { { desc = "x", command = "ls", prompts = { { type = "input", title = "t", key = "bad key" } } } },
      { { desc = "x", command = "ls", prompts = { { type = "menu", title = "t", key = "k" } } } },
      "not a table",
    } do
      ok(C.validate(bad), vim.inspect(bad))
    end
  end)

  it("setup raises with the option's dotted name and keeps the old config", function()
    local before = config.get()
    local bad, msg = fails(config.resolve, { custom_commands = { { desc = "x" } } })
    ok(bad and msg:find("custom_commands[1].command", 1, true), msg)
    ok(config.get() ~= nil and before ~= nil)
    config.resolve {}
  end)
end)

describe("custom commands: expansion", function()
  local env = {
    Row = { name = "feature x", oid = "abc", group = "local_refs" },
    Repo = { dir = "/r", branch = "main" },
    Prompt = { Msg = "a b" },
  }

  it("keeps every value one argument in a list command", function()
    local e = C.expand({ command = { "git", "tag", "{{.Prompt.Msg}}", "{{ .Row.name }}" } }, env)
    eq({ "git", "tag", "a b", "feature x" }, e.argv)
  end)

  it("shell-quotes every value in a string command", function()
    local hostile = vim.tbl_deep_extend("force", env, { Prompt = { Msg = "x; touch /tmp/pwn $(id) `id` 'q'" } })
    local e = C.expand({ command = "echo {{.Prompt.Msg}}" }, hostile)
    local out = vim.system({ "sh", "-c", e.shell }, { text = true }):wait().stdout
    eq("x; touch /tmp/pwn $(id) `id` 'q'\n", out)
    eq(nil, vim.uv.fs_stat "/tmp/pwn")
  end)

  it("refuses an unknown variable, a missing row and a NUL byte", function()
    local _, err = C.expand({ command = { "echo", "{{.Row.nope}}" } }, env)
    ok(err and err:find("Row.nope", 1, true), err)
    local _, err2 = C.expand({ command = { "echo", "{{.Row.name}}" } }, { Repo = env.Repo })
    ok(err2, "no row")
    local _, err3 = C.expand({ command = { "echo", "{{.Prompt.Msg}}" } }, { Prompt = { Msg = "a\0b" } })
    ok(err3 and err3:find("NUL", 1, true), err3)
  end)
end)

describe("custom commands: from the Home tab", function()
  local function fixture()
    local d = repo.init(tmpdir())
    repo.commit(d, "b.txt", "b\n", "second")
    return d
  end

  it("runs a command with an input prompt on the selected row and refreshes", function()
    local d = fixture()
    with_config({
      {
        desc = "tag with message",
        key = "X",
        context = "commits",
        command = { "git", "tag", "-a", "-m", "{{.Prompt.Msg}}", "{{.Prompt.Name}}", "{{.Row.oid}}" },
        prompts = {
          { type = "input", title = "Tag name", key = "Name" },
          { type = "input", title = "Message", key = "Msg", default = "m" },
        },
      },
    }, function()
      D.with_driver(d, function(rec)
        local keys = rec.tab("log").keys
        local found
        for _, k in ipairs(keys) do
          found = found or (k.key == "X" and k)
        end
        ok(found and found.desc == "tag with message", "legend lists the key")
        eq(
          nil,
          vim.iter(rec.tab("status").keys):find(function(k)
            return k.key == "X"
          end),
          "only on its own tab"
        )
        local row = grow(d, "commits", "second")
        rec.key("log", "custom_1", row)
        ok(rec.input, "first prompt")
        rec.input.on_submit "v1-name"
        rec.input.on_submit "two words"
        vim.wait(500, function()
          return git(d, "tag", "--list") ~= ""
        end)
        eq("v1-name", git(d, "tag", "--list"))
        eq(row.oid, git(d, "rev-parse", "v1-name^{commit}"))
        eq("two words", git(d, "tag", "-n1", "--format=%(contents:subject)", "-l", "v1-name"))
      end)
    end)
  end)

  it("a string command with a hostile prompt value stays inert", function()
    local d = fixture()
    with_config({
      {
        desc = "write note",
        context = "global",
        command = "echo {{.Prompt.Msg}} > note.txt",
        prompts = { { type = "input", title = "Note", key = "Msg" } },
      },
    }, function()
      D.with_driver(d, function(rec)
        rec.key("status", "custom_1")
        rec.input.on_submit "hi; touch pwned"
        vim.wait(500, function()
          return vim.uv.fs_stat(d .. "/note.txt") ~= nil
        end)
        eq("hi; touch pwned", vim.fn.readfile(d .. "/note.txt")[1])
        eq(nil, vim.uv.fs_stat(d .. "/pwned"))
      end)
    end)
  end)

  it("confirm = true shows the exact command in danger with No as default; No runs nothing", function()
    local d = fixture()
    with_config({
      {
        desc = "rewrite note",
        context = "global",
        confirm = true,
        command = { "git", "tag", "{{.Repo.branch}}-snap" },
      },
    }, function()
      D.with_driver(d, function(rec)
        local before = state(d)
        rec.key("status", "custom_1")
        ok(rec.dialog and rec.dialog.danger)
        ok(vim.inspect(rec.dialog.lines):find("git tag main-snap", 1, true), vim.inspect(rec.dialog.lines))
        eq(
          "n",
          vim.tbl_filter(function(c)
            return c.default
          end, rec.dialog.choices)[1].key
        )
        rec.dialog.on_choice "n"
        eq(before, state(d))
        rec.dialog.on_choice "y"
        vim.wait(500, function()
          return git(d, "tag", "--list") ~= ""
        end)
        eq("main-snap", git(d, "tag", "--list"))
      end)
    end)
  end)

  it("a confirm prompt and a menu prompt gate and fill the command", function()
    local d = fixture()
    with_config({
      {
        desc = "pick tag",
        context = "global",
        command = { "git", "tag", "{{.Prompt.Kind}}-t" },
        prompts = {
          { type = "confirm", title = "Really?" },
          { type = "menu", title = "Kind", key = "Kind", options = { "alpha", { name = "Beta", value = "beta" } } },
        },
      },
    }, function()
      D.with_driver(d, function(rec)
        rec.key("status", "custom_1")
        ok(rec.dialog, "confirm prompt")
        rec.dialog.on_choice "n"
        eq("", git(d, "tag", "--list"))
        rec.key("status", "custom_1")
        rec.dialog.on_choice "y"
        vim.wait(500, function()
          return rec.list ~= nil
        end)
        eq(
          { "alpha", "Beta" },
          vim.tbl_map(function(r)
            return r.label
          end, rec.list.sections[1].rows)
        )
        rec.list.on_select(rec.list.sections[1].rows[2], { handle = { close = function() end } })
        rec.list.on_close()
        vim.wait(500, function()
          return git(d, "tag", "--list") ~= ""
        end)
        eq("beta-t", git(d, "tag", "--list"))
      end)
    end)
  end)

  it("output = popup shows stdout; a failing command shows stderr and Home survives", function()
    local d = fixture()
    with_config({
      { desc = "show", context = "global", output = "popup", command = { "git", "log", "--format=%s", "-1" } },
      { desc = "break", context = "global", command = { "git", "no-such-subcommand" } },
    }, function()
      D.with_driver(d, function(rec)
        rec.key("status", "custom_1")
        local n = wait_notice(rec)
        ok(n and n.msg:find("second", 1, true), vim.inspect(n))
        rec.notices = {}
        rec.key("status", "custom_2")
        local n2 = wait_notice(rec)
        ok(n2 and n2.o.level == "error" and n2.msg:find("no-such-subcommand", 1, true), vim.inspect(n2))
      end)
    end)
  end)

  it("an unknown template variable is a notice and nothing runs", function()
    local d = fixture()
    with_config({ { desc = "bad", context = "global", command = { "git", "tag", "{{.Row.name}}" } } }, function()
      D.with_driver(d, function(rec)
        local before = state(d)
        rec.key("status", "custom_1")
        local n = wait_notice(rec)
        ok(n and n.msg:find("Row.name", 1, true), vim.inspect(n))
        eq(before, state(d))
      end)
    end)
  end)

  it("the palette entry lists them, and explains itself with none configured", function()
    local d = fixture()
    D.with_driver(d, function(rec)
      rec.key("status", "custom_commands")
      local n = wait_notice(rec)
      ok(n and n.msg:find("No custom commands", 1, true))
    end)
    with_config({ { desc = "one", context = "global", command = { "git", "status" }, output = "popup" } }, function()
      D.with_driver(d, function(rec)
        rec.key("status", "custom_commands")
        vim.wait(300, function()
          return rec.list ~= nil
        end)
        eq("one", rec.list.sections[1].rows[1].label)
      end)
    end)
  end)
end)
