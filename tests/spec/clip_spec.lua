local text = require "git-gud.text"

describe("text.clip", function()
  local function lines(n)
    local t = {}
    for i = 1, n do
      t[i] = "line " .. i
    end
    return table.concat(t, "\n") .. "\n"
  end

  it("keeps a text that fits", function()
    local s = lines(5)
    local out, left = text.clip(s, 5)
    eq(s, out)
    eq(0, left)
    out, left = text.clip(s, 50)
    eq(s, out)
    eq(0, left)
  end)

  it("cuts after the first lines and says how many were left out", function()
    local out, left = text.clip(lines(10), 3)
    eq(7, left)
    eq("line 1\nline 2\nline 3\n… 7 more lines (⏎ opens the whole diff)\n", out)
  end)

  it("counts a last line that has no newline", function()
    local out, left = text.clip("a\nb\nc\nd", 2)
    eq(2, left)
    ok(out:find("… 2 more lines", 1, true), out)
  end)

  it("keeps everything for 0 and for an empty text", function()
    local s = lines(10)
    eq(s, (text.clip(s, 0)))
    eq("", (text.clip("", 5)))
  end)

  it("handles a 100k-line text without building a table per line", function()
    local big = lines(100000)
    local out, left = text.clip(big, 400)
    eq(99600, left)
    ok(#out < 6000, #out)
  end)
end)
