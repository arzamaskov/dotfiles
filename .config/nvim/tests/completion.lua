vim.opt.rtp:prepend(vim.fn.getcwd())
vim.opt.swapfile = false
require("config.options")

local completion = require("config.completion")
completion.setup()
local root = vim.fn.tempname()
local file_dir = root .. "/src"
vim.fn.mkdir(file_dir .. "/nested dir", "p")
vim.fn.mkdir(file_dir .. "/юникод", "p")
vim.fn.mkdir(file_dir .. "/$HOME", "p")
vim.fn.writefile({}, file_dir .. "/hello.lua")
vim.fn.writefile({}, file_dir .. "/nested dir/file name.txt")
vim.fn.writefile({}, file_dir .. "/юникод/файл.txt")
vim.fn.writefile({}, file_dir .. "/$HOME/hello.lua")
vim.fn.writefile({}, root .. "/outside.lua")
assert(vim.uv.fs_symlink(file_dir .. "/nested dir", file_dir .. "/nested-link", { dir = true }))
assert(vim.uv.fs_symlink(file_dir .. "/does-not-exist", file_dir .. "/broken-link", { dir = true }))

local function setup(path, line)
  vim.cmd("%bwipeout!")
  vim.cmd("enew")
  if path then vim.api.nvim_buf_set_name(0, path) end
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { line })
  vim.api.nvim_win_set_cursor(0, { 1, #line })
end

local function words(line)
  setup(file_dir .. "/main.lua", line)
  local start = completion.complete(1, "")
  assert(start >= 0, "path completion should start at path prefix")
  local result = completion.complete(0, line:sub(start + 1))
  return start, result.words
end

local start, found = words('require("./he')
assert(start == #'require("', "path start should preserve opening quote")
assert(vim.tbl_contains(vim.tbl_map(function(item) return item.word end, found), "./hello.lua"), "should complete from current file directory")

local _, found_space = words('require("./nested dir/fi')
assert(vim.tbl_contains(vim.tbl_map(function(item) return item.word end, found_space), "./nested dir/file name.txt"), "should handle spaces inside quotes")
local _, found_directory = words('require("./nested')
assert(vim.tbl_contains(vim.tbl_map(function(item) return item.word end, found_directory), "./nested dir/"), "directory candidates should end with a slash")
local _, found_child = words('require("./nested dir/fi')
assert(vim.tbl_contains(vim.tbl_map(function(item) return item.word end, found_child), "./nested dir/file name.txt"), "typing after a directory slash should complete its children")
local _, found_link = words("./nested-link")
assert(vim.tbl_contains(vim.tbl_map(function(item) return item.word end, found_link), "./nested-link/"), "directory symlinks should be marked as directories")
local _, found_broken_link = words("./broken-link")
assert(vim.tbl_contains(vim.tbl_map(function(item) return item.word end, found_broken_link), "./broken-link"), "broken symlinks should remain file candidates")

local _, found_parent = words("../out")
assert(vim.tbl_contains(vim.tbl_map(function(item) return item.word end, found_parent), "../outside.lua"), "../ should resolve from current file directory")

local _, found_absolute = words(root .. "/out")
assert(vim.tbl_contains(vim.tbl_map(function(item) return item.word end, found_absolute), root .. "/outside.lua"), "absolute paths should complete")

local _, found_home = words("~/.con")
assert(vim.tbl_contains(vim.tbl_map(function(item) return item.word end, found_home), "~/.config/"), "~/ should resolve from the home directory")
local _, found_nested_home = words("~/.config/nvim/ini")
assert(vim.tbl_contains(vim.tbl_map(function(item) return item.word end, found_nested_home), "~/.config/nvim/init.lua"), "nested ~/ paths should resolve from the home directory")

local _, found_literal_home = words("./$HOME/he")
assert(vim.tbl_contains(vim.tbl_map(function(item) return item.word end, found_literal_home), "./$HOME/hello.lua"), "literal $HOME path components should not be expanded")

local _, found_missing = words("./missing-directory/file")
assert(#found_missing == 0, "missing directories should produce no candidates")

local _, found_unicode = words('"./юникод/ф')
assert(vim.tbl_contains(vim.tbl_map(function(item) return item.word end, found_unicode), "./юникод/файл.txt"), "Unicode path components should complete")

setup(nil, "./he")
vim.cmd("lcd " .. vim.fn.fnameescape(file_dir))
local unnamed_start = completion.complete(1, "")
local unnamed = completion.complete(0, "./he")
assert(unnamed_start == 0 and #unnamed.words == 1, "unnamed buffers should resolve relative paths from cwd")

setup(file_dir .. "/main.lua", "ordinary")
local no_path_start = completion.complete(1, "")
local none = completion.complete(0, "ordinary")
assert(no_path_start == -3 and none.refresh == "always" and #none.words == 0, "ordinary text should produce no path candidates")

-- Exercise source lookup, then enter Insert mode through the event loop to check autotrigger.
setup(file_dir .. "/main.lua", 'require("./he") tail')
vim.api.nvim_win_set_cursor(0, { 1, #'require("./he' })
local completion_start = completion.complete(1, "")
local native_items = completion.complete(0, "./he")
assert(completion_start == #'require("', "native source should replace only the typed path")
assert(native_items.words[1].word == "./hello.lua", "native source should provide the expected completion item")
assert(vim.o.autocomplete and vim.o.complete:find("Fv:lua.config_path_complete", 1, true), "setup should enable native automatic completion")
assert(vim.api.nvim_get_current_line():find(" tail", 1, true), "completion source lookup should preserve text after cursor")

setup(file_dir .. "/main.lua", 'require("./')
vim.api.nvim_win_set_cursor(0, { 1, #'require("./' })
vim.defer_fn(function()
  local ok, err = xpcall(function()
    vim.api.nvim_feedkeys("Ahe", "t", false)
    vim.defer_fn(function()
      local typed_ok, typed_err = xpcall(function()
        assert(vim.api.nvim_get_mode().mode:sub(1, 1) == "i", "test should be in Insert mode")
        assert(vim.fn.pumvisible() == 1, "native autocomplete should open as path characters are typed")
        vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<C-n><C-y>", true, false, true), "t", false)
        vim.defer_fn(function()
          local accepted_ok, accepted_err = xpcall(function()
            assert(vim.api.nvim_get_current_line() == 'require("./hello.lua', "accepting native completion should insert the selected path: " .. vim.api.nvim_get_current_line())
            vim.cmd("stopinsert")
            vim.fn.delete(root, "rf")
            print("PASS: native filesystem path completion")
            vim.cmd("qa!")
          end, debug.traceback)
          if not accepted_ok then
            print(accepted_err)
            vim.cmd("cquit 1")
          end
        end, 50)
      end, debug.traceback)
      if not typed_ok then
        print(typed_err)
        vim.cmd("cquit 1")
      end
    end, 100)
  end, debug.traceback)
  if not ok then
    print(err)
    vim.cmd("cquit 1")
  end
end, 0)
