-- Native Neovim 0.13 multicursor helpers.
--
-- The core feature is built in:
--   Q             toggle a cursor at the cursor/click position
--   zq{motion}    place cursors at each target (zq*, zqgn, zqw, ...)
--   {Visual}Q     one cursor per selected line
--   gQ            restore the previous multicursor set
--   <C-l>         clear cursors in the current buffer
--   ]C / [C       jump to the next/previous cursor
--
-- These helpers add the small workflows that are awkward to type repeatedly.

local M = {}

local ns = vim.api.nvim_create_namespace("nvim.multicursor")

local function supported()
	return vim.fn.has("nvim-0.13") == 1
end

function M.add_all_word_matches()
	if not supported() then
		return
	end
	local word = vim.fn.expand("<cword>")
	if word == "" then
		return
	end

	local pattern = "\\<" .. vim.fn.escape(word, "\\") .. "\\>"
	local matches = vim.fn.matchbufline("%", pattern, 1, "$")
	for _, match in ipairs(matches) do
		vim.api.nvim_buf_set_extmark(0, ns, match.lnum - 1, match.byteidx, {})
	end

	vim.notify(
		("multicursor: %d matches for %q"):format(#matches, word),
		vim.log.levels.INFO
	)
end

function M.clear()
	if not supported() then
		return
	end
	vim.api.nvim_buf_clear_namespace(0, ns, 0, -1)
end

function M.count()
	if not supported() then
		return 0
	end
	return #vim.api.nvim_buf_get_extmarks(0, ns, 0, -1, {})
end

function M.status()
	if not supported() then
		vim.notify("multicursor requires Neovim 0.13+", vim.log.levels.WARN)
		return
	end
	vim.notify(("multicursor: %d cursors"):format(M.count()), vim.log.levels.INFO)
end

function M.setup()
	if not supported() then
		return
	end
	vim.keymap.set("n", "<leader>ma", M.add_all_word_matches, {
		desc = "Multicursor: all word matches",
	})
	vim.keymap.set("n", "<leader>mc", M.clear, {
		desc = "Multicursor: clear",
	})
	vim.keymap.set("n", "<leader>ms", M.status, {
		desc = "Multicursor: status",
	})
end

return M
