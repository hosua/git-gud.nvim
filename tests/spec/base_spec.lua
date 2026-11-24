local base = require "git-gud.base"

local function exists_in(list)
  return function(ref)
    return vim.tbl_contains(list, ref)
  end
end

describe("base.choose (trunk detection)", function()
  local guesses = { "origin/main", "origin/master" }

  it("trusts origin/HEAD when it resolves", function()
    eq("origin/develop", base.choose("origin/develop\n", exists_in { "origin/develop", "origin/main" }, guesses))
  end)

  it("falls back to origin/main when origin/HEAD is unset", function()
    eq("origin/main", base.choose("", exists_in { "origin/main", "origin/master" }, guesses))
  end)

  it("falls back to origin/master when that is all there is", function()
    eq("origin/master", base.choose(nil, exists_in { "origin/master" }, guesses))
  end)

  it("ignores an origin/HEAD that points at a missing ref", function()
    eq("origin/main", base.choose("origin/gone", exists_in { "origin/main" }, guesses))
  end)

  it("returns nil when nothing matches", function()
    eq(nil, base.choose("", exists_in {}, guesses))
  end)

  it("honours custom guesses", function()
    eq("upstream/trunk", base.choose("", exists_in { "upstream/trunk" }, { "upstream/trunk" }))
  end)
end)
