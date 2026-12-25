local opts = {
	dir = vim.fn.stdpath("state") .. "/sessions/", -- directory where session files are saved
	-- minimum number of file buffers that need to be open to save
	-- Set to 0 to always save
	need = 1,
	branch = true, -- use git branch to save session
}

local persistence = require('persistence')
persistence.setup(opts)

vim.keymap.set('n', '<leader>ls', persistence.load, { silent = true, desc = "[l]oad [s]ession" })
vim.api.nvim_create_user_command('SessionLoad', persistence.load, { desc = "Load session" })
vim.api.nvim_create_user_command('SessionLoadLast', function() persistence.load({ last = true }) end,
	{ desc = "Load latest session" })
vim.api.nvim_create_user_command('SessionSelect', persistence.select, { desc = "Select session to restore" })
vim.api.nvim_create_user_command('SessionStop', persistence.stop, { desc = "Stop tracking session" })

local function session_exists()
	local session_file = persistence.current()
	return vim.fn.filereadable(session_file) == 1
end

-- Same markers as the LSP config (plugin/lang/all.lua)
local root_markers = { '.git', '.hg', '.jj' }

-- Only directories that are a project root (not a subdirectory, not a random folder)
local function is_project_root(dir)
	return vim.fs.root(dir, root_markers) == dir
end

-- True when nvim was started without file arguments.
-- `nvim` and `nvim .` (a directory that is the cwd) still count as "no files".
local function started_without_files(cwd)
	for _, arg in ipairs(vim.fn.argv()) do
		local path = vim.fs.normalize(vim.fn.fnamemodify(arg, ':p'))
		if vim.fn.isdirectory(path) == 0 or path ~= cwd then
			return false
		end
	end
	return true
end

-- `cmd | nvim -` (and things like `nvim +Man!`) read from stdin
local read_stdin = false
vim.api.nvim_create_autocmd("StdinReadPre", {
	callback = function() read_stdin = true end,
})

vim.api.nvim_create_autocmd("VimEnter", {
	callback = function()
		local cwd = vim.fs.normalize(vim.fn.getcwd())

		local denylist = {
			vim.fs.normalize("~"),
			vim.fs.normalize("~/wiki"),
		}

		if read_stdin
			or vim.env.NVIM_NO_SESSION              -- NVIM_NO_SESSION=1 nvim
			or vim.o.diff                         -- nvim -d / git difftool
			or #vim.api.nvim_list_uis() == 0      -- headless / embedded
			or not started_without_files(cwd)     -- nvim foo.txt, git commit, etc.
			or vim.tbl_contains(denylist, cwd)
			or not is_project_root(cwd)
			or not session_exists()
		then
			return
		end

		persistence.load()
	end,
	nested = true,
})
