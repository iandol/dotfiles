return {
	"folke/which-key.nvim",
	event = "VeryLazy",
	opts = {
		delay = 0,
		---@type false | "classic" | "modern" | "helix"
		preset = "modern",
		notify = true,
		-- Expand groups that hold a single mapping: <leader>b now shows
		-- <leader>bf directly instead of hiding it behind a "+" group.
		expand = 1,
		---@type wk.Win.opts
		win = {
			padding = { 1, 1 },
		},
		plugins = {
			marks = true, -- ' and ` show a labelled mark list
			registers = true, -- " (and <C-r> in insert) show register contents
			spelling = {
				enabled = true, -- z= shows the suggestion list
				suggestions = 20,
			},
			-- Documentation-only help for Neovim's builtin keys; no mappings.
			presets = {
				operators = true,
				motions = true,
				text_objects = true,
				windows = true,
				nav = true,
				z = true,
				g = true,
			},
		},
		spec = {
			-- Name the <leader> groups instead of showing bare "+f", "+l", ...
			{ "<leader>", group = "Leader" },
			{ "<leader>f", group = "Find" },
			{ "<leader>l", group = "LSP / Git" },
			{ "<leader>b", group = "Buffers" },
			{ "<leader>g", group = "Pandoc" },
			{ "<leader>r", group = "Session" },
			-- Also label the builtin preset groups.
			{ "g", group = "Go to" },
			{ "gr", group = "LSP actions" },
			{ "z", group = "Folds / Spelling" },
			{ "[", group = "Previous" },
			{ "]", group = "Next" },
			-- Neovim 0.13 multicursor is builtin behavior, so there is no keymap
			-- for which-key to discover. Document the keys explicitly.
			{ "Q", mode = { "n", "x" }, desc = "Toggle/add multicursor" },
			{ "gQ", desc = "Restore multicursors" },
			{ "zq", mode = { "n", "x" }, desc = "Place cursors over motion" },
			{ "]C", desc = "Next multicursor" },
			{ "[C", desc = "Previous multicursor" },
			{ "<C-L>", desc = "Clear multicursors / redraw" },
			-- Insert-mode mappings are only listed by `:WhichKey i` (which-key
			-- does not trigger in insert mode by default). Copilot sets no desc.
			{ "<Tab>", mode = "i", desc = "Copilot accept / snippet jump" },
			{ "<C-]>", mode = "i", desc = "Copilot dismiss" },
			{ "<M-]>", mode = "i", desc = "Copilot next suggestion" },
			{ "<M-[>", mode = "i", desc = "Copilot previous suggestion" },
			{ "<M-Bslash>", mode = "i", desc = "Copilot suggest" },
			{ "<M-Right>", mode = "i", desc = "Copilot accept word" },
			{ "<M-C-Right>", mode = "i", desc = "Copilot accept line" },
		},
	},
	keys = {
		{
			"<leader>?",
			function()
				-- Buffer-local mappings only; `global = true` would hide them.
				require("which-key").show({ global = false })
			end,
			desc = "Buffer-local keymaps",
		},
		{
			"<leader>K",
			function()
				require("which-key").show({ global = true })
			end,
			mode = { "n", "x" },
			desc = "Global keymaps (this mode)",
		},
	},
}
