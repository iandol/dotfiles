-- Basic settings
local opt = vim.opt

-- UI
opt.number = true
opt.relativenumber = true
opt.cursorline = true
opt.wrap = true
opt.linebreak = true
opt.breakindent = true
opt.scrolloff = 10
opt.sidescrolloff = 8
opt.winborder = "rounded"
-- 0.12: popup-menu border, complementary to winborder.
pcall(function()
	opt.pumborder = "rounded"
end)

-- Files and undo
opt.fileencoding = "utf-8"
opt.undofile = true
local undodir = vim.fs.normalize(vim.fn.stdpath("state") .. "/undo")
vim.fn.mkdir(undodir, "p")
opt.undodir = undodir

-- Editing
opt.smartindent = true
opt.autoindent = true
opt.expandtab = false -- keep tabs for MATLAB
opt.shiftwidth = 4
opt.tabstop = 4
opt.softtabstop = 4

-- Search
opt.ignorecase = true
opt.smartcase = true
opt.hlsearch = false
opt.incsearch = true

-- Visual
opt.termguicolors = true
opt.signcolumn = "yes"
opt.colorcolumn = "100"
opt.showmatch = true

-- Splits
opt.splitbelow = true
opt.splitright = true

-- Interaction
opt.mouse = "a"
opt.clipboard = "unnamedplus"
opt.updatetime = 250 -- diagnostics/virtual-line responsiveness
opt.autoread = true -- 0.13: file-watcher-backed external-change detection
opt.completeopt = { "menuone", "noselect" }

-- Leader keys (before lazy.nvim loads)
vim.g.mapleader = " "
vim.g.maplocalleader = "\\"
