local M = {}

local function completion_start(line, cursor)
  local before = line:sub(1, cursor)
  local quote, quote_start
  for index = 1, #before do
    local char = before:sub(index, index)
    if (char == "\"" or char == "'") and before:sub(index - 1, index - 1) ~= "\\" then
      if quote == char then
        quote, quote_start = nil, nil
      elseif not quote then
        quote, quote_start = char, index
      end
    end
  end
  local space = before:match(".*()%s") or 0
  local start = quote_start and quote_start + 1 or space + 1
  local text = before:sub(start)
  if text:match("^%./") or text:match("^%.%./") or text:match("^/") or text:match("^~/") then
    return start, text
  end
end

local function file_base()
  local name = vim.api.nvim_buf_get_name(0)
  if name == "" then
    return vim.fn.getcwd()
  end
  return vim.fs.dirname(vim.fn.fnamemodify(name, ":p"))
end

local function path_candidates(text)
  local prefix = text:sub(1, 2) == "~/" and "~/"
    or text:sub(1, 1) == "/" and "/"
    or text:sub(1, 3) == "../" and "../"
    or "./"
  local slash = text:match(".*()/") or 0
  local directory = slash > 0 and text:sub(1, slash) or prefix
  local leaf = text:sub(slash + 1)
  local lookup = directory
  if lookup:sub(1, 2) == "~/" then
    lookup = vim.fn.expand("~") .. lookup:sub(2)
  elseif lookup:sub(1, 1) ~= "/" then
    lookup = vim.fs.joinpath(file_base(), lookup)
  end
  lookup = vim.fs.normalize(lookup, { expand_env = false })

  local ok, handle = pcall(vim.uv.fs_scandir, lookup)
  if not ok or not handle then
    return {}
  end
  local result = {}
  while true do
    local name, kind = vim.uv.fs_scandir_next(handle)
    if not name then
      break
    end
    if kind == "link" then
      local target = vim.uv.fs_stat(vim.fs.joinpath(lookup, name))
      if target and target.type == "directory" then
        kind = "directory"
      end
    end
    if vim.startswith(name, leaf) then
      local word = directory .. name
      if kind == "directory" then
        word = word .. "/"
      end
      result[#result + 1] = { word = word, kind = kind == "directory" and "d" or "f" }
    end
  end
  table.sort(result, function(a, b) return a.word < b.word end)
  return result
end

function M.complete(findstart, base)
  local line = vim.api.nvim_get_current_line()
  local cursor = vim.api.nvim_win_get_cursor(0)[2]
  local start, text = completion_start(line, cursor)

  if start then
    if findstart == 1 then
      return start - 1
    end
    return { words = path_candidates(base), refresh = "always" }
  end

  if #vim.lsp.get_clients({ bufnr = 0, method = "textDocument/completion" }) > 0 then
    return vim.lsp.omnifunc(findstart, base)
  end
  return findstart == 1 and -3 or { words = {}, refresh = "always" }
end

function M.setup()
  vim.opt.complete = "Fv:lua.config_path_complete"
  vim.opt.autocomplete = true
end

_G.config_path_complete = M.complete

return M
