local config = require "git-gud.config"

describe("config", function()
  it("resolves defaults with no opts", function()
    local cfg, unknown = config.resolve()
    eq(config.defaults, cfg)
    eq({}, unknown)
  end)

  it("keeps the keymaps the config had before the port", function()
    eq({
      diff = "<leader>gd",
      pick = "<leader>gD",
      raw = "<leader>gp",
      yank_link = "<leader>gL",
      open_repo = "<leader>go",
      home = "<leader>gs",
      commit = "<leader>gc",
      palette = "<leader>g?",
      blame_open = "gx",
      web = false,
    }, config.defaults.keymaps)
  end)

  it("reports unknown keys instead of ignoring them", function()
    local notify = vim.notify
    vim.notify = function() end
    local _, unknown = config.resolve { notfy = false, keymaps = { dif = "x" } }
    vim.notify = notify
    table.sort(unknown)
    eq({ "keymaps.dif", "notfy" }, unknown)
  end)

  it("lets one key be disabled without touching the others", function()
    local cfg = config.resolve { keymaps = { raw = false } }
    eq(false, cfg.keymaps.raw)
    eq("<leader>gd", cfg.keymaps.diff)
  end)

  it("accepts keymaps = false", function()
    eq(false, (config.resolve { keymaps = false }).keymaps)
  end)

  it("names the option when a type is wrong", function()
    local ok_, err = pcall(config.resolve, { keymaps = { diff = 5 } })
    ok(not ok_ and err:find("keymaps.diff", 1, true), tostring(err))
    ok_, err = pcall(config.resolve, { log_count = "many" })
    ok(not ok_ and err:find("log_count", 1, true), tostring(err))
    config.resolve()
  end)

  it("does not mutate the defaults table", function()
    local before = vim.deepcopy(config.defaults)
    config.resolve { log_count = 5, keymaps = { diff = "x" } }
    eq(before, config.defaults)
    config.resolve()
  end)
end)
