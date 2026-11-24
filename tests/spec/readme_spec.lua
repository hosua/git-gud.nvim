local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:gsub("^@", ""), ":p:h:h:h")

local function read(path)
  local f = assert(io.open(root .. "/" .. path))
  local text = f:read "*a"
  f:close()
  return text
end

describe("README", function()
  it("shows exactly the default config", function()
    local readme = read "README.md"
    local section = readme:match "## Configuration\n(.-)\n## "
    local code = section:match "```lua\n(.-)\n```"
    local captured
    local fn = assert(load(code, "README", "t", {
      require = function()
        return {
          setup = function(opts)
            captured = opts
          end,
        }
      end,
    }))
    fn()
    eq(require("git-gud.config").defaults, captured)
  end)

  it("lists every command the plugin defines", function()
    local readme = read "README.md"
    local plugin = read "plugin/git-gud.lua"
    for name in plugin:gmatch 'create_user_command%("(%w+)"' do
      ok(readme:find(":" .. name, 1, true), name .. " missing from the README")
    end
    for _, name in ipairs { "GitGudRaw", "GitGudYankLink", "GitGudOpenRepo", "GitGudWeb" } do
      ok(readme:find(":" .. name, 1, true), name .. " missing from the README")
    end
  end)

  it("lists every default key", function()
    local readme = read "README.md"
    for name, lhs in pairs(require("git-gud.config").defaults.keymaps) do
      if lhs then
        ok(readme:find("`" .. lhs .. "`", 1, true), name .. " (" .. lhs .. ") missing from the README")
      end
    end
  end)

  it("lists every subcommand", function()
    local readme = read "README.md"
    for name in pairs(require("git-gud.commands").subcommands) do
      if name ~= "diff" and name ~= "pick" then
        ok(readme:find(name, 1, true), name .. " missing from the README")
      end
    end
  end)
end)

describe("help file", function()
  it("builds helptags without errors", function()
    local dir = tmpdir()
    vim.fn.mkdir(dir .. "/doc", "p")
    vim.fn.writefile(vim.fn.readfile(root .. "/doc/git-gud.txt"), dir .. "/doc/git-gud.txt")
    vim.cmd("helptags " .. vim.fn.fnameescape(dir .. "/doc"))
    local tags = table.concat(vim.fn.readfile(dir .. "/doc/tags"), "\n")
    for _, tag in ipairs { "git-gud.txt", ":GitGud", ":GitGudPick", ":GitGudWeb", "git-gud.setup()" } do
      ok(tags:find(tag, 1, true), tag .. " has no help tag")
    end
  end)
end)
