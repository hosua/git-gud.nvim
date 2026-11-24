local text = require "git-gud.text"

local function state(over)
  return vim.tbl_extend("force", {
    branch = "feature",
    detached = false,
    dirty = false,
    base = "origin/main",
    ahead = true,
    behind = 0,
  }, over or {})
end

describe("text.pair_range", function()
  local newer = { hash = "bbb", index = 1 }
  local older = { hash = "aaa", index = 5 }

  it("is oldest..newest whatever order the commits were marked in", function()
    eq("aaa..bbb", text.pair_range(older, newer))
    eq("aaa..bbb", text.pair_range(newer, older))
  end)
end)

describe("text.range_cmd", function()
  it("prefixes git diff", function()
    eq("git diff a..b", text.range_cmd "a..b")
  end)
end)

describe("text.conflict_summary", function()
  it("counts hunks, and a marker-less conflict as one", function()
    eq("3 merge conflicts in 2 files", text.conflict_summary { { path = "a", hunks = 2 }, { path = "b", hunks = 1 } })
    eq("1 merge conflict in 1 file", text.conflict_summary { { path = "a", hunks = 0 } })
  end)
end)

describe("text.menu_reason", function()
  it("says the tree is clean and the branch is ahead", function()
    local r = text.menu_reason(state())
    ok(r:find "working tree is clean", r)
    ok(r:find "feature is ahead of origin/main", r)
  end)

  it("explains a detached HEAD", function()
    ok(text.menu_reason(state { detached = true }):find "detached", "detached")
  end)

  it("explains a missing trunk", function()
    local s = state { ahead = false }
    s.base = nil
    ok(text.menu_reason(s):find "No origin/main", "no trunk")
  end)

  it("mentions being behind and a forced menu", function()
    local r = text.menu_reason(state { behind = 3 }, true, "<leader>gD")
    ok(r:find "3 commit%(s%) behind", r)
    ok(r:find "<leader>gD", r)
  end)
end)

describe("text.trunk_warning", function()
  it("is silent when up to date", function()
    eq(nil, text.trunk_warning(state()))
  end)

  it("is red when merging would conflict", function()
    local lines, level = text.trunk_warning(state { behind = 2, conflicts = { { path = "a", hunks = 1 } } })
    eq("error", level)
    ok(lines[1]:find "out of date with origin/main", lines[1])
  end)

  it("is yellow when behind without conflicts, and says whether it just fetched", function()
    local lines, level = text.trunk_warning(state { behind = 2, conflicts = {} }, true)
    eq("warn", level)
    ok(lines[2]:find "just fetched", lines[2])
    lines = text.trunk_warning(state { behind = 2, conflicts = {} })
    ok(lines[2]:find "last fetch", lines[2])
  end)

  it("says nothing when the merge check did not run", function()
    eq(nil, text.trunk_warning(state { behind = 2 }))
  end)
end)
