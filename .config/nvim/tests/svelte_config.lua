vim.opt.rtp:prepend(vim.fn.getcwd())
vim.opt.swapfile = false
package.preload["config.options"] = function() end

local pack_added = false
vim.pack.add = function() pack_added = true end

local mason_lspconfig_options
package.preload["mason"] = function()
  return { setup = function() end }
end
package.preload["mason-lspconfig"] = function()
  return { setup = function(options) mason_lspconfig_options = options end }
end

require("config.plugins")
assert(pack_added, "plugin configuration should load")
assert(vim.tbl_contains(mason_lspconfig_options.ensure_installed, "svelte"),
  "Mason should install the Svelte language server")
assert(vim.tbl_contains(mason_lspconfig_options.automatic_enable, "svelte"),
  "Mason should automatically enable the Svelte language server")
assert(vim.filetype.match({ filename = "Component.svelte" }) == "svelte",
  "Neovim should detect Svelte filetypes")

print("PASS: Svelte LSP registration and filetype detection")
vim.cmd("qa!")
