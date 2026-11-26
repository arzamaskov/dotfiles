-- Real-server smoke test for the user configuration. Run with:
-- NVIM_VUE_TEST_NODE_MODULES=/path/to/vue-fixture/node_modules nvim --headless -i NONE -l tests/lsp_integration.lua
local root = "/tmp/nvim-lsp-integration-" .. vim.uv.os_getpid()
local vue_node_modules = assert(vim.env.NVIM_VUE_TEST_NODE_MODULES,
  "set NVIM_VUE_TEST_NODE_MODULES to a prepared Vue fixture node_modules directory")
vim.fn.delete(root, "rf")
vim.fn.mkdir(root, "p")
dofile(vim.fn.stdpath("config") .. "/init.lua")

local function write(path, contents)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  vim.fn.writefile(vim.split(contents, "\n", { plain = true }), path)
end

local function wait_for(description, predicate, timeout)
  assert(vim.wait(timeout or 30000, predicate, 100), "timed out waiting for " .. description)
end

local function clients(bufnr, name)
  return vim.lsp.get_clients({ bufnr = bufnr, name = name })
end

local function open(path, filetype)
  vim.cmd.edit(vim.fn.fnameescape(path))
  local bufnr = vim.api.nvim_get_current_buf()
  if filetype then vim.bo[bufnr].filetype = filetype end
  return bufnr
end

local function request(client, method, bufnr, line, character, extra)
  local params = vim.lsp.util.make_position_params(0, client.offset_encoding)
  params.textDocument = { uri = vim.uri_from_bufnr(bufnr) }
  params.position = { line = line, character = character }
  if extra then for key, value in pairs(extra) do params[key] = value end end
  local response = client:request_sync(method, params, 10000, bufnr)
  assert(response and not response.err, method .. " failed: " .. vim.inspect(response and response.err))
  return response.result
end

local function diagnostic_for(bufnr, fragment)
  local diagnostics = vim.diagnostic.get(bufnr)
  for _, diagnostic in ipairs(diagnostics) do
    if diagnostic.message:find(fragment, 1, true) then return true end
  end
  return false
end

local function location_start_line(locations)
  local location = locations and (locations[1] or locations)
  local range = location and (location.range or location.targetRange or location.targetSelectionRange)
  return range and range.start.line
end

local function assert_parser(bufnr, language)
  local parser = vim.treesitter.get_parser(bufnr)
  parser:parse()
  local languages = {}
  parser:for_each_tree(function(_, langtree) languages[langtree:lang()] = true end)
  assert(languages[language], "missing Tree-sitter " .. language .. " tree; found " .. vim.inspect(languages))
end

local function format_mapping(bufnr)
  vim.api.nvim_set_current_buf(bufnr)
  for _, mapping in ipairs(vim.api.nvim_get_keymap("n")) do
    if mapping.desc == "Format buffer" then
      assert(mapping.callback, "format mapping has no callback")
      mapping.callback()
      return
    end
  end
  error("configured format mapping is unavailable")
end

local function assert_definition_mapping(bufnr)
  for _, mapping in ipairs(vim.api.nvim_buf_get_keymap(bufnr, "n")) do
    if mapping.lhs == "gd" then
      assert(mapping.desc == "Go to definition" and mapping.callback,
        "gd is not bound to the configured LSP definition action")
      return
    end
  end
  error("configured gd mapping is unavailable")
end

local function run()
  for _, binary in ipairs({ "lua-language-server", "gopls", "vtsls", "vue-language-server" }) do
    local path = vim.fn.exepath(binary)
    assert(path:find("/mason/", 1, true), binary .. " is not running from Mason: " .. path)
    print(binary .. " => " .. path)
  end

  -- Lua: completion, definition, diagnostics and the configured format mapping.
  local lua_root = root .. "/lua"
  write(lua_root .. "/.luarc.json", "{}")
  local lua_file = lua_root .. "/main.lua"
  write(lua_file, "local known_symbol = 1\n---@type number\nlocal broken = 'wrong'\nlocal    value=known_symbol\nlocal incomplete = known_\n")
  local lua_buf = open(lua_file, "lua")
  wait_for("lua_ls", function() return #clients(lua_buf, "lua_ls") > 0 end)
  local lua_client = clients(lua_buf, "lua_ls")[1]
  assert_definition_mapping(lua_buf)
  wait_for("Lua diagnostics", function() return diagnostic_for(lua_buf, "number") end)
  local lua_lines = vim.api.nvim_buf_get_lines(lua_buf, 0, -1, false)
  local lua_value_line = assert(lua_lines[4]:find("known_symbol", 1, true))
  local lua_prefix_line = lua_lines[5]
  local completion = request(lua_client, "textDocument/completion", lua_buf, 4, #lua_prefix_line, {
    context = { triggerKind = 1 },
  })
  local items = completion and (completion.items or completion) or {}
  assert(vim.tbl_contains(vim.tbl_map(function(item) return item.label end, items), "known_symbol"),
    "Lua completion did not contain known_symbol")
  local definition = request(lua_client, "textDocument/definition", lua_buf, 3, lua_value_line - 1)
  assert(location_start_line(definition) == 0,
    "Lua definition did not resolve known_symbol")
  assert_parser(lua_buf, "lua")
  format_mapping(lua_buf)
  wait_for("Lua formatting", function()
    return vim.api.nvim_buf_get_lines(lua_buf, 3, 4, false)[1] == "local value = known_symbol"
  end)
  print("PASS: Lua completion, definition, diagnostics, formatting and Tree-sitter")

  -- Go: the real gopls completion/definition/diagnostics/format path and gotmpl.
  local go_root = root .. "/go"
  write(go_root .. "/go.mod", "module example.test/lspcheck\n\ngo 1.23\n")
  local go_file = go_root .. "/main.go"
  write(go_file, "package main\n\nfunc knownSymbol() int { return 1 }\nfunc main(){ missingSymbol(); knownSymbol() }\n")
  local go_buf = open(go_file, "go")
  wait_for("gopls for Go", function() return #clients(go_buf, "gopls") > 0 end)
  local go_client = clients(go_buf, "gopls")[1]
  assert_definition_mapping(go_buf)
  wait_for("Go diagnostics", function() return diagnostic_for(go_buf, "missingSymbol") end)
  local go_lines = vim.api.nvim_buf_get_lines(go_buf, 0, -1, false)
  local use_line = 3
  local symbol_start = assert(go_lines[use_line + 1]:find("knownSymbol", 1, true)) - 1
  local go_definition = request(go_client, "textDocument/definition", go_buf, use_line, symbol_start)
  assert(location_start_line(go_definition) == 2,
    "Go definition did not resolve knownSymbol")
  local go_completion = request(go_client, "textDocument/completion", go_buf, use_line, symbol_start + #"knownSymbol", {
    context = { triggerKind = 1 },
  })
  local go_items = go_completion and (go_completion.items or go_completion) or {}
  assert(vim.tbl_contains(vim.tbl_map(function(item) return item.label end, go_items), "knownSymbol"),
    "Go completion did not contain knownSymbol")
  assert_parser(go_buf, "go")
  local go_before_format = table.concat(vim.api.nvim_buf_get_lines(go_buf, 0, -1, false), "\n")
  format_mapping(go_buf)
  local formatted = vim.wait(5000, function()
    local formatted = table.concat(vim.api.nvim_buf_get_lines(go_buf, 0, -1, false), "\n")
    return formatted ~= go_before_format
      and formatted:find("func main%(%)[ \t]+{") ~= nil
  end, 100)
  assert(formatted, "Go formatting did not change the fixture: "
    .. table.concat(vim.api.nvim_buf_get_lines(go_buf, 0, -1, false), "\n"))

  local tmpl_file = go_root .. "/templates/page.tmpl"
  write(tmpl_file, "{{ define \"page\" }}{{ .Name }}{{ end }}\n")
  local tmpl_buf = open(tmpl_file, "gotmpl")
  wait_for("gopls for gotmpl", function() return #clients(tmpl_buf, "gopls") > 0 end)
  assert_parser(tmpl_buf, "gotmpl")
  print("PASS: Go completion, definition, diagnostics, formatting, gotmpl and Tree-sitter")

  -- Vue: language servers, forwarding plugin, diagnostics, template completion and injections.
  local vue_root = root .. "/vue"
  write(vue_root .. "/package.json", '{"name":"nvim-vue-lsp-test","version":"1.0.0","type":"module"}')
  write(vue_root .. "/package-lock.json", '{"name":"nvim-vue-lsp-test","version":"1.0.0","lockfileVersion":3,"packages":{"":{"name":"nvim-vue-lsp-test","version":"1.0.0"}}}')
  write(vue_root .. "/tsconfig.json", '{"compilerOptions":{"strict":true,"target":"ES2020","module":"ESNext"},"include":["**/*.vue","**/*.ts"]}')
  assert(vim.uv.fs_symlink(vue_node_modules, vue_root .. "/node_modules"),
    "could not link prepared Vue fixture dependencies")
  local vue_file = vue_root .. "/App.vue"
  write(vue_file, "<template>\n  <div>{{ greeting }}</div>\n  <span>{{ knownProp }}</span>\n</template>\n<script setup lang=\"ts\">\nconst greeting: string = 'hello'\nconst knownProp: string = 'value'\nconst another = gre\nconst broken: number = 'wrong'\n</script>\n<style scoped>\n.demo { col: red; }\n</style>\n")
  local vue_buf = open(vue_file, "vue")
  wait_for("vue_ls and vtsls", function()
    return #clients(vue_buf, "vue_ls") > 0 and #clients(vue_buf, "vtsls") > 0
  end, 60000)
  local vue_client, ts_client = clients(vue_buf, "vue_ls")[1], clients(vue_buf, "vtsls")[1]
  assert_definition_mapping(vue_buf)
  local plugin = ts_client.config.settings.vtsls.tsserver.globalPlugins[1]
  assert(plugin.name == "@vue/typescript-plugin" and vim.uv.fs_stat(plugin.location),
    "vtsls did not resolve the installed @vue/typescript-plugin")
  wait_for("Vue TypeScript diagnostics", function() return diagnostic_for(vue_buf, "number") end, 60000)
  local vue_completion = request(ts_client, "textDocument/completion", vue_buf, 1, 13, {
    context = { triggerKind = 1 },
  })
  local vue_items = vue_completion and (vue_completion.items or vue_completion) or {}
  assert(vim.tbl_contains(vim.tbl_map(function(item) return item.label end, vue_items), "greeting"),
    "Vue template completion did not contain script setup symbol greeting")
  local script_completion = request(ts_client, "textDocument/completion", vue_buf, 7, 20, {
    context = { triggerKind = 1 },
  })
  local script_items = script_completion and (script_completion.items or script_completion) or {}
  assert(vim.tbl_contains(vim.tbl_map(function(item) return item.label end, script_items), "greeting"),
    "Vue script completion did not contain greeting")
  local css_completion = request(vue_client, "textDocument/completion", vue_buf, 11, 11, {
    context = { triggerKind = 1 },
  })
  local css_items = css_completion and (css_completion.items or css_completion) or {}
  assert(vim.tbl_contains(vim.tbl_map(function(item) return item.label end, css_items), "color"),
    "vue_ls CSS completion did not contain color")
  local vue_definition = request(ts_client, "textDocument/definition", vue_buf, 1, 15)
  assert(vue_definition and #vue_definition > 0, "Vue template definition did not resolve")
  local references = request(ts_client, "textDocument/references", vue_buf, 6, 6, {
    context = { includeDeclaration = true },
  })
  assert(references and #references >= 2, "Vue script references did not include declaration and use")
  assert(vue_client:supports_method("textDocument/definition", { bufnr = vue_buf }), "vue_ls definition unavailable")
  wait_for("Vue/HTML/TypeScript/CSS Tree-sitter injections", function()
    local ok, parser = pcall(vim.treesitter.get_parser, vue_buf)
    if not ok then return false end
    local parsed, trees = pcall(parser.parse, parser)
    if not parsed then return false end
    local languages = {}
    parser:for_each_tree(function(_, langtree) languages[langtree:lang()] = true end)
    return languages.vue and languages.typescript and languages.css
  end, 30000)
  assert_parser(vue_buf, "vue")
  print("PASS: Vue template/script/CSS completion, definition, references, diagnostics and Tree-sitter injections")

end

local ok, err = xpcall(run, debug.traceback)
vim.fn.delete(root, "rf")
if not ok then
  io.stderr:write(err .. "\n")
  vim.cmd.cquit(1)
else
  vim.cmd("qa!")
end
