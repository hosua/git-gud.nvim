-- What Home may hold in Neovim and how much of a big diff it sends to its window process. The
-- numbers behind these checks come from scripts/memprobe.py in the config repo (README, "Memory").
local repo = require "gitrepo"
local D = require "homedriver"

local function big_diff_repo()
  local d = repo.init(tmpdir())
  local old = {}
  for i = 1, 3000 do
    old[i] = ("line %04d of the big file"):format(i)
  end
  repo.commit(d, "big.txt", table.concat(old, "\n") .. "\n", "big")
  for i = 1, 3000 do
    old[i] = ("line %04d of the rewritten file"):format(i)
  end
  repo.write(d .. "/big.txt", table.concat(old, "\n") .. "\n")
  return d
end

local function lines_of(s)
  return #vim.split(s, "\n", { plain = true, trimempty = true })
end

describe("Home memory", function()
  it("sends at most preview_lines lines of a 6000-line diff to the preview pane", function()
    local d = big_diff_repo()
    local limit = require("git-gud.config").get().preview_lines
    local shown
    D.with_driver(d, function(rec)
      local body = rec.tab "status"
      local row
      for _, section in ipairs(body.sections) do
        for _, r in ipairs(section.rows) do
          if r.data.name == "big.txt" then
            row = r
          end
        end
      end
      ok(row, "big.txt is in Status")
      body.preview.on_preview(row, function(content)
        shown = content
      end)
    end)
    ok(shown and shown.diff, "preview answered")
    -- the cut line plus its note
    ok(lines_of(shown.diff) <= limit + 1, lines_of(shown.diff))
    ok(shown.diff:find("more lines", 1, true), "the note names what was left out")
  end)

  it("keeps the whole diff when preview_lines is 0", function()
    local d = big_diff_repo()
    local cfg = require "git-gud.config"
    cfg.resolve { preview_lines = 0 }
    local shown
    D.with_driver(d, function(rec)
      local body = rec.tab "status"
      body.preview.on_preview(body.sections[1].rows[1] or body.sections[2].rows[1], function(content)
        shown = content
      end)
    end)
    cfg.resolve {}
    ok(shown and shown.diff and lines_of(shown.diff) > 5000, shown and lines_of(shown.diff))
  end)

  it("lets go of Home's rows, handle and closures once it is closed", function()
    local d = big_diff_repo()
    local weak = setmetatable({}, { __mode = "v" })
    D.with_driver(d, function(rec)
      weak.rows = rec.tab("status").sections[2].rows
      weak.spec = rec.tabs
      -- a picker over Home sets the module-level context
      rec.tab("status").on_action("palette", { handle = rec.handle })
      rec.handle:close()
      rec.list, rec.tabs, rec.handles, rec.patches = nil, nil, {}, {}
      local palette = require "git-gud.screens.palette"
      weak.ctx = palette.get_current and palette.get_current() or palette.current
    end)
    collectgarbage "collect"
    collectgarbage "collect"
    eq(nil, weak.rows, "Status rows are still referenced")
    eq(nil, weak.ctx, "the Home context is still referenced")
  end)
end)
