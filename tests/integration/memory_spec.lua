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

describe("git calls", function()
  local function heap()
    collectgarbage "collect"
    collectgarbage "collect"
    return collectgarbage "count"
  end

  it("leave nothing in the Lua heap (a plenary job kept ~1 KB per call)", function()
    local d = repo.init(tmpdir())
    local git = require "git-gud.git"
    for _ = 1, 20 do
      git.run(d, "status", "--porcelain")
    end
    local before = heap()
    for _ = 1, 300 do
      git.run(d, "status", "--porcelain")
    end
    local grew = heap() - before
    ok(grew < 60, ("the Lua heap grew %.0f KB over 300 git calls"):format(grew))
  end)

  it("give output the way callers read it: every line ends in a newline, stderr has none", function()
    local d = repo.init(tmpdir())
    local git = require "git-gud.git"
    local res = git.run(d, "log", "--format=%s", "-n", "1")
    eq("first\n", res.stdout)
    eq(0, res.code)
    res = git.run(d, "rev-parse", "--verify", "nope")
    ok(res.code ~= 0)
    ok(not res.stderr:find "\n$", "stderr ends in a newline")
    eq("", git.run(d, "status", "--porcelain").stdout)
    eq(-1, git.run(d .. "/missing", "status").code)
  end)

  it("pass stdin through", function()
    local d = repo.init(tmpdir())
    local res = require("git-gud.git").run_stdin(d, "hello\n", { "hash-object", "--stdin" })
    eq(0, res.code)
    eq(41, #res.stdout)
  end)
end)

describe("raw diff", function()
  it("is read in the background and leaves no buffer after the tab closes", function()
    local d = big_diff_repo()
    local tabs = #vim.api.nvim_list_tabpages()
    require("git-gud.raw").show(d, "HEAD")
    -- git has not been waited for: nothing is open yet when show returns
    eq(tabs, #vim.api.nvim_list_tabpages())
    ok(
      vim.wait(10000, function()
        return vim.bo.filetype == "diff"
      end),
      "the raw diff opened"
    )
    ok(vim.api.nvim_buf_line_count(0) > 5000, vim.api.nvim_buf_line_count(0))
    vim.cmd "tabclose"
    eq(tabs, #vim.api.nvim_list_tabpages())
    eq(-1, vim.fn.bufnr "git diff HEAD", "the scratch buffer is wiped with its tab")
  end)
end)
