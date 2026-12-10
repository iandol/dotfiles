-- lazy.nvim bootstrap (this is not the LazyVim distribution)
require("lazy_bootstrap")

-- General options; must load before lazy.nvim so <leader> is correct.
require("options")

-- Setup lazy.nvim
require("lazy").setup({
	spec = { { import = "plugins" } },
	git = { timeout = 30 },
	install = { missing = false },
	ui = { size = { width = 0.8, height = 0.8 }, border = "" },
})

-- LSP -------------------------------------------------------------------------
-- Neovim 0.11+ native LSP configuration. lua_ls and matlab_ls come from
-- nvim-lspconfig; elvishls is the small custom config in lsp/.
vim.lsp.config("lua_ls", {
	settings = {
		Lua = {
			workspace = {
				library = vim.api.nvim_get_runtime_file("", true),
			},
		},
	},
})

-- Resolve the MATLAB install root, i.e. what matlab_ls expects as
-- installPath. MATLAB_ROOT wins; otherwise use the newest install in the
-- platform's default location: /usr/local/MATLAB/R* on Linux,
-- /Applications/MATLAB_R*.app on macOS. Stay unset on other platforms.
local function matlab_install()
	local dirs = {}
	if vim.fn.has("linux") == 1 then
		dirs = vim.fn.glob("/usr/local/MATLAB/R*", false, true)
	elseif vim.fn.has("mac") == 1 then
		dirs = vim.fn.glob("/Applications/MATLAB_R*.app", false, true)
	end
	dirs = vim.tbl_filter(function(p)
		return vim.fn.isdirectory(p) == 1
	end, dirs)
	table.sort(dirs)
	return dirs[#dirs]
end

local matlab_root = vim.env.MATLAB_ROOT
if matlab_root == nil or matlab_root == "" then
	matlab_root = matlab_install()
end
if matlab_root then
	vim.lsp.config("matlab_ls", {
		settings = {
			MATLAB = {
				langserver = {
					installPath = matlab_root,
				},
			},
		},
	})
end

vim.lsp.enable({ "elvishls", "lua_ls", "matlab_ls" })

-- Neovim 0.12+ native LSP completion. This replaces a separate completion
-- plugin for simple setups.
vim.api.nvim_create_autocmd("LspAttach", {
	callback = function(args)
		local client = vim.lsp.get_client_by_id(args.data.client_id)
		if client and client:supports_method("textDocument/completion") then
			vim.lsp.completion.enable(true, client.id, args.buf, { autotrigger = true })
		end
	end,
})

-- Elvish ----------------------------------------------------------------------
-- Neovim 0.13 detects *.elv natively; no vim.filetype.add() needed.
vim.api.nvim_create_autocmd("FileType", {
	pattern = { "elvish" },
	callback = function()
		vim.treesitter.start()
	end,
})

-- Native multicursor helpers (0.13+; no-op on older Neovim).
require("multicursor").setup()

-- Keymaps ---------------------------------------------------------------------
local km = vim.keymap
km.set("n", "<leader>o", ":update<CR> :source<CR>", { desc = "Reload File" })
km.set("n", "<leader>!", ":quitall!<CR>", { desc = "QUIT ALL!" })
km.set("n", "<leader>w", ":write<CR>", { desc = "Write File" })
km.set("n", "<leader>q", ":write<CR> :quitall<CR>", { desc = "Write & Quit" })
km.set("n", "<leader>s", ":SudaWrite<CR>", { desc = "Sudo Write File" })
km.set("n", "K", vim.lsp.buf.hover, { desc = "LSP Hover" })
km.set("n", "<leader>lf", vim.lsp.buf.format, { desc = "LSP Format" })
km.set("n", "<leader>ld", vim.lsp.buf.definition, { desc = "LSP Definition" })
km.set("n", "<leader>lrf", vim.lsp.buf.references, { desc = "LSP References" })
km.set("n", "<leader>la", vim.lsp.buf.code_action, { desc = "LSP Code Action" })
km.set("n", "<leader>lrn", vim.lsp.buf.rename, { desc = "[R]e[n]ame" })
km.set("n", "<leader>go", function()
	require("auto-pandoc").run_pandoc()
end, { desc = "Run Pandoc" })

-- 0.12/0.13 native session features.
if vim.fn.exists(":restart") == 2 then
	km.set("n", "<leader>rr", "<cmd>restart<CR>", { desc = "Restart Nvim" })
end
if vim.fn.exists(":connect") == 2 then
	km.set("n", "<leader>rc", "<cmd>connect<CR>", { desc = "Connect to Nvim server" })
end

-- Neovim 0.13 changes Q from "replay recorded register" to "add multicursor".
-- Native multicursor: Q / v_Q, zq{motion}, gQ, q=, ]C/[C, Ctrl-L, Ctrl-click.
-- If the old macro replay is needed, opt in explicitly:
-- vim.keymap.set("n", "Q", function()
-- 	local reg = vim.fn.reg_recorded()
-- 	return reg == "" and "" or ("@" .. reg)
-- end, { expr = true })
