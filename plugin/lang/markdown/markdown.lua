local notes = require('notes')

local mason_required = vim.list_extend(vim.g.mason_ensure_installed or {}, {
	"marksman",
	"markdownlint",
})
vim.g.mason_ensure_installed = mason_required

local treesitter_required = vim.list_extend(vim.g.treesitter_ensure_installed or {}, {
	"markdown",
	"markdown_inline",
})
vim.g.treesitter_ensure_installed = treesitter_required

-- markdown-preview: only download its binary when it is missing
if #vim.api.nvim_get_runtime_file('app/bin/markdown-preview-*', false) == 0 then
	vim.schedule(function()
		vim.fn["mkdp#util#install"]()
	end)
end

-- marksman for markdown outside the notebook; inside it zk's LSP owns links,
-- completion and diagnostics (marksman would flag zk's `/note.md` links).
vim.lsp.config('marksman', {
	root_dir = function(bufnr, on_dir)
		local name = vim.api.nvim_buf_get_name(bufnr)
		if notes.contains(name) then
			return
		end
		on_dir(vim.fs.root(bufnr, { '.marksman.toml', '.git' }) or vim.fs.dirname(name))
	end,
})
vim.lsp.enable("marksman")

local markdown_group = vim.api.nvim_create_augroup('markdown_conf', { clear = true })

-- 'conceallevel' is window-local: set it whenever a markdown buffer is shown
-- (FileType alone misses buffers loaded in the background, e.g. the diary)
vim.api.nvim_create_autocmd({ 'FileType', 'BufWinEnter' }, {
	group = markdown_group,
	callback = function(event)
		if vim.bo[event.buf].filetype == 'markdown' and vim.api.nvim_get_current_buf() == event.buf then
			-- hide link URLs / emphasis markers except on the cursor line
			vim.opt_local.conceallevel = 2
		end
	end,
})

vim.api.nvim_create_autocmd('FileType', {
	group = markdown_group,
	pattern = 'markdown',
	callback = function(event)
		-- toggle task checkboxes (works on a visual range too)
		local checkbox = require('checkbox-toggle')
		vim.keymap.set('n', '<C-Space>', function() checkbox.toggle() end,
			{ buffer = event.buf, desc = 'Toggle checkbox' })
		vim.keymap.set('x', '<C-Space>', function()
			local first, last = vim.fn.line('v'), vim.fn.line('.')
			checkbox.toggle(math.min(first, last), math.max(first, last))
			vim.api.nvim_feedkeys(vim.keycode('<Esc>'), 'n', false)
		end, { buffer = event.buf, desc = 'Toggle checkboxes' })
	end
})

-- snippets

local ls = require 'luasnip'
local s, i, f = ls.s, ls.insert_node, ls.function_node
local fmt = require 'luasnip.extras.fmt'.fmt

local function date(format)
	return f(function() return os.date(format) end)
end

ls.add_snippets("markdown", {
	s("review", fmt([[
	Depends on:
	- TODO

	## Context

	{}

	## Description

	{}

	## How to test

	{}
	]], { i(3), i(1), i(2) })),

	s("smallreview", fmt([[
	Depends on:
	- TODO

	## Description

	{}
	]], { i(1) })),

	s({ trig = "today", desc = "YYYY-MM-DD" }, { date('%Y-%m-%d') }),
	s({ trig = "now", desc = "YYYY-MM-DD HH:MM" }, { date('%Y-%m-%d %H:%M') }),
	s({ trig = "task", desc = "checkbox" }, fmt("- [ ] {}", { i(1) })),
})
