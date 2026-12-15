local testdeps = require "testdeps"

local function with_lazydiff(stub, fn)
  local saved = package.loaded["lazydiff"]
  package.loaded["lazydiff"] = stub
  local ok_, err = pcall(fn)
  package.loaded["lazydiff"] = saved
  assert(ok_, err)
end

local function map(lhs)
  return vim.fn.maparg(lhs, "n", false, true)
end

local DEFAULTS = {
  ["<leader>gd"] = "lazydiff: uncommitted vs HEAD",
  ["<leader>gD"] = "pick a diff (branch, commits, a..b) in lazydiff",
  ["<leader>gp"] = "diff branch against origin main/master (plain text)",
  ["<leader>gL"] = "yank web link to commit under cursor",
  ["<leader>go"] = "open git repo in browser",
  ["<leader>gs"] = "open git home",
  ["<leader>gc"] = "commit staged files",
  ["<leader>g?"] = "open git command palette",
}

describe("setup", function()
  it("fails loudly when lazydiff.nvim is missing", function()
    package.preload["lazydiff"] = function()
      error "module 'lazydiff' not found"
    end
    local saved = package.loaded["lazydiff"]
    package.loaded["lazydiff"] = nil
    local ok_, err = pcall(require("git-gud").setup, {})
    package.preload["lazydiff"] = nil
    package.loaded["lazydiff"] = saved
    ok(not ok_, "setup must raise")
    ok(err:find("hosua/lazydiff.nvim", 1, true), err)
    ok(err:find("dependencies", 1, true), err)
  end)

  it("installs the default keymaps with their old descriptions", function()
    with_lazydiff((testdeps.stub_lazydiff()), function()
      require("git-gud").setup {}
      for lhs, desc in pairs(DEFAULTS) do
        eq(desc, map(lhs).desc, lhs)
      end
      vim.api.nvim_exec_autocmds("FileType", { pattern = "gitsigns-blame" })
      vim.cmd "enew"
      vim.bo.filetype = "gitsigns-blame"
      eq("open blamed commit in browser", vim.fn.maparg("gx", "n", false, true).desc)
      vim.cmd "bwipeout!"
    end)
  end)

  it("moves one key and disables another without touching the rest", function()
    with_lazydiff((testdeps.stub_lazydiff()), function()
      require("git-gud").setup { keymaps = { diff = "<leader>zz", raw = false } }
      eq("lazydiff: uncommitted vs HEAD", map("<leader>zz").desc)
      eq(nil, map("<leader>gd").desc)
      eq(nil, map("<leader>gp").desc)
      eq(DEFAULTS["<leader>gD"], map("<leader>gD").desc)
    end)
  end)

  it("installs nothing with keymaps = false", function()
    with_lazydiff((testdeps.stub_lazydiff()), function()
      require("git-gud").setup { keymaps = false }
      for lhs in pairs(DEFAULTS) do
        eq(nil, map(lhs).desc, lhs)
      end
    end)
  end)

  it("leaves no keys behind after the last test", function()
    with_lazydiff((testdeps.stub_lazydiff()), function()
      require("git-gud").setup { keymaps = false }
    end)
    require("git-gud.config").resolve()
  end)
end)

describe("commands", function()
  it("defines every user command", function()
    vim.cmd "runtime plugin/git-gud.lua"
    for _, name in ipairs { "GitGud", "GitGudPick", "GitGudRaw", "GitGudYankLink", "GitGudOpenRepo", "GitGudWeb" } do
      eq(2, vim.fn.exists(":" .. name), name)
    end
  end)

  it("completes subcommands", function()
    local c = require "git-gud.commands"
    eq({ "pick" }, c.complete("pi", "GitGud pi", 0))
    ok(vim.tbl_contains(c.complete("", "GitGud ", 0), "web"), "web listed")
  end)
end)

describe("health", function()
  it("runs outside a repo without raising", function()
    local dir = tmpdir()
    local old = vim.fn.getcwd()
    vim.cmd("cd " .. vim.fn.fnameescape(dir))
    vim.cmd "enew"
    local ok_, err = pcall(require("git-gud.health").check)
    vim.cmd("cd " .. vim.fn.fnameescape(old))
    ok(ok_, tostring(err))
  end)
end)
