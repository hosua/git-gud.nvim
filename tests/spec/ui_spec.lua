local ui = require "git-gud.ui"

describe("ui.wrap", function()
  it("keeps short text on one line", function()
    eq({ "one two" }, ui.wrap("one two", 20))
  end)

  it("breaks at word boundaries", function()
    eq({ "aaa bbb", "ccc" }, ui.wrap("aaa bbb ccc", 8))
  end)

  it("never splits a long word", function()
    eq({ "short", "extraordinarily", "x" }, ui.wrap("short extraordinarily x", 10))
  end)

  it("returns nothing for empty text", function()
    eq({}, ui.wrap "")
  end)
end)
