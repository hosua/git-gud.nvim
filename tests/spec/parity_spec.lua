local parity = require "git-gud.parity"
local actions = require "git-gud.actions"
local baseline = dofile(debug.getinfo(1, "S").source:gsub("^@", ""):gsub("parity_spec%.lua$", "parity_baseline.lua"))

describe("parity data", function()
  it("is not empty", function()
    ok(#parity > 0, "no entries")
  end)

  it("has unique, snake_case ids", function()
    local seen = {}
    for _, e in ipairs(parity) do
      ok(type(e.id) == "string" and e.id:match "^[a-z0-9_]+%.[a-z0-9_]+$", "bad id " .. tostring(e.id))
      ok(not seen[e.id], "duplicate id " .. e.id)
      seen[e.id] = true
    end
  end)

  it("gives every entry area, lazygit, where, how and status", function()
    for _, e in ipairs(parity) do
      for _, f in ipairs { "area", "lazygit", "where", "how", "status" } do
        ok(type(e[f]) == "string" and e[f] ~= "", e.id .. " is missing " .. f)
      end
      ok(type(e.key) == "string", e.id .. " key must be a string")
    end
  end)
end)

describe("parity registry", function()
  local ids = {}
  for _, e in ipairs(parity) do
    ids[e.id] = e
  end

  it("registers a callable action for every non-pending entry", function()
    local map = actions.parity_map()
    for _, e in ipairs(parity) do
      if e.status ~= "pending" then
        ok(map[e.id], e.id .. " is " .. e.status .. " but no action claims it")
      end
    end
  end)

  it("only lets actions claim parity ids that exist", function()
    for _, a in ipairs(actions.list()) do
      for _, pid in ipairs(a.meta.parity or {}) do
        ok(ids[pid], ("action %s claims unknown parity id %s"):format(a.id, pid))
      end
    end
  end)

  it("rejects duplicate action ids", function()
    local first = actions.list()[1]
    local okp = pcall(actions.register, first.id, function() end)
    ok(not okp, "duplicate register must fail")
  end)

  it("get returns what was registered", function()
    local a = actions.get "diff.pick"
    ok(a and type(a.fn) == "function", "diff.pick missing")
    eq(actions.get "no.such.action", nil)
  end)

  it("reports implemented ids through status()", function()
    eq(actions.status "global_keybindings.view_diffing_options", "implemented")
    eq(actions.status "files.stage", "implemented")
  end)

  it("prints the summary", function()
    local s = actions.summary()
    eq(s.implemented + s.pending, #parity)
    print(("parity: %d implemented / %d pending"):format(s.implemented, s.pending))
  end)

  it("never lets the pending count rise above the baseline", function()
    local s = actions.summary()
    ok(
      s.pending <= baseline.pending,
      ("pending %d is above the baseline %d: a feature regressed"):format(s.pending, baseline.pending)
    )
  end)
end)
