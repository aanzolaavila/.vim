-- Second brain: zk notebook at $ZK_NOTEBOOK_DIR (see lua/notes.lua)
--
-- Global (<leader>w…, work from any buffer or directory)
--   ww  index            wd  this week's diary   wc  quick capture to diary
--   wn  new note         wf  find notes          wg  grep notes
--   wr  recent notes     wi  inbox (#wip)        wo  orphans
--   wt  browse tags      v_wn new note from selected title
--   v_wN new note from selected content           v_wm notes matching selection
--
-- :ZkCheckIds lists notes whose id differs from the filename, :ZkCheckIds! fixes
-- them (and offers to rename old style names like 27ov.md to their id). Saving a
-- note fixes its id automatically.
--
-- Inside a note (buffer-local)
--   <CR>   follow link (URLs open in the browser)   <BS>  go back
--   <Tab> / <S-Tab>  next / previous link
--   <localleader>n  new note + link it here     <localleader>i  insert link
--   <localleader>b  backlinks                   <localleader>l  outgoing links
--   K               preview linked note (LSP hover)
local notes = require('notes')
local zk = require('zk')
local commands = require('zk.commands')

zk.setup({
  picker = 'minipick',
  lsp = {
    config = {
      name = 'zk',
      cmd = { 'zk', 'lsp' },
      filetypes = { 'markdown' },
    },
    -- attach to markdown buffers that live inside a zk notebook
    auto_attach = { enabled = true },
  },
})

-- Always target the notebook, even when the current buffer/cwd is elsewhere
---@param options? table
local function in_notebook(options)
  return vim.tbl_extend('force', { notebook_path = notes.dir }, options or {})
end

local function run(name, options)
  return function()
    commands.get(name)(in_notebook(options))
  end
end

-- COMMANDS -------------------------------------------------------------------

local function edit_cmd(defaults, picker_options)
  return function(options)
    zk.edit(in_notebook(vim.tbl_extend('force', defaults, options or {})), picker_options)
  end
end

commands.add('ZkOrphans', edit_cmd({ orphan = true, sort = { 'modified' } }, { title = 'Zk Orphans' }))
commands.add('ZkRecents', edit_cmd({ modifiedAfter = '2 weeks ago', sort = { 'modified' } }, { title = 'Zk Recents' }))
commands.add('ZkInbox', edit_cmd({ tags = { 'wip' }, sort = { 'modified' } }, { title = 'Zk Inbox (#wip)' }))

local function new_note(extra)
  vim.ui.input({ prompt = 'New note title: ' }, function(title)
    if not title or vim.trim(title) == '' then
      return
    end
    zk.new(in_notebook(vim.tbl_extend('force', { title = vim.trim(title) }, extra or {})))
  end)
end

vim.api.nvim_create_user_command('ZkDiary', notes.open_diary, { desc = "Open this week's diary" })
vim.api.nvim_create_user_command('ZkCapture', function(cmd)
  if cmd.args ~= '' then
    notes.capture(cmd.args)
  else
    vim.ui.input({ prompt = 'Capture: ' }, notes.capture)
  end
end, { nargs = '*', desc = "Append a bullet to today's diary section" })

-- Keep the frontmatter `id` equal to the filename (rules in lua/notes.lua)

-- Asks which old style names (27ov.md, diary/2026-10-05.md) to rename, then renames them
local function rename_notes(renames)
  local rename = require('notes.rename')
  local list = table.concat(vim.tbl_map(rename.describe, renames), '\n')
  local answer = vim.fn.confirm('Rename notes to their id and update links?\n' .. list, '&All\n&One by one\n&Cancel', 3)
  if answer == 2 then
    renames = vim.tbl_filter(function(r)
      return vim.fn.confirm('Rename ' .. rename.describe(r) .. '?', '&Yes\n&No', 2) == 1
    end, renames)
  end
  if (answer ~= 1 and answer ~= 2) or #renames == 0 then
    return
  end

  local result, err = rename.apply(renames)
  if not result then
    vim.notify('Nothing renamed: ' .. err, vim.log.levels.ERROR)
    return
  end
  vim.print(string.format('Renamed %d notes, updated %d links. Originals: %s', #renames, result.links, result.backup))
end

vim.api.nvim_create_user_command('ZkCheckIds', function(cmd)
  local rename = require('notes.rename')
  local report = notes.check_ids(cmd.bang)
  local renames, blocked = {}, {}
  for _, r in ipairs(rename.plan()) do
    table.insert(r.to and renames or blocked, r)
  end

  if #report + #renames + #blocked == 0 then
    vim.notify('All note ids match their filename')
    return
  end

  local out = {}
  local function section(title, items)
    if #items > 0 then
      out[#out + 1] = title .. '\n' .. table.concat(items, '\n')
    end
  end
  section(cmd.bang and 'Fixed note ids:' or 'Mismatched note ids (:ZkCheckIds! fixes them):', report)
  if not cmd.bang then
    section('Filenames that differ from the id (:ZkCheckIds! renames them):', vim.tbl_map(rename.describe, renames))
  end
  section('Fix by hand:', vim.tbl_map(rename.describe, blocked))
  if #out > 0 then
    vim.print(table.concat(out, '\n'))
  end

  if cmd.bang and #renames > 0 then
    rename_notes(renames)
  end
end, { bang = true, desc = 'List notes whose id differs from the filename (! fixes them)' })

vim.api.nvim_create_autocmd('BufWritePre', {
  group = vim.api.nvim_create_augroup('zk_note_ids', { clear = true }),
  pattern = '*.md',
  desc = 'Make the note id match its filename',
  callback = function(event)
    -- `:w other.md` writes a copy: leave this buffer's own id alone
    if vim.fs.normalize(vim.fn.fnamemodify(event.match, ':p')) == vim.fs.normalize(vim.api.nvim_buf_get_name(event.buf)) then
      notes.sync_buffer_id(event.buf)
    end
  end,
})

-- GLOBAL MAPPINGS -----------------------------------------------------------

local function map(mode, lhs, rhs, desc)
  vim.keymap.set(mode, lhs, rhs, { desc = 'Notes: ' .. desc })
end

map('n', '<leader>ww', function() vim.cmd.edit(vim.fn.fnameescape(notes.index)) end, 'index')
map('n', '<leader>wd', notes.open_diary, "this week's diary")
map('n', '<leader>w<space>w', notes.open_diary, "this week's diary")
map('n', '<leader>wc', '<cmd>ZkCapture<cr>', 'quick capture to diary')
map('n', '<leader>wn', new_note, 'new note')
map('n', '<leader>wf', run('ZkNotes', { sort = { 'modified' } }), 'find notes')
map('n', '<leader>wr', '<cmd>ZkRecents<cr>', 'recent notes')
map('n', '<leader>wi', '<cmd>ZkInbox<cr>', 'inbox (#wip)')
map('n', '<leader>wo', '<cmd>ZkOrphans<cr>', 'orphan notes')
map('n', '<leader>wt', run('ZkTags', { sort = { 'note-count' } }), 'browse tags')
map('n', '<leader>wg', function()
  MiniPick.builtin.grep_live({}, { source = { cwd = notes.dir, name = 'Grep notes' } })
end, 'grep notes')

map('x', '<leader>wn', ":ZkNewFromTitleSelection<cr>", 'new note from selected title')
map('x', '<leader>wN', ":ZkNewFromContentSelection<cr>", 'new note from selected content')
map('x', '<leader>wm', ":ZkMatch<cr>", 'notes matching selection')

-- NOTE BUFFER MAPPINGS -------------------------------------------------------

-- Returns the link target under the cursor: [[wiki]], [text](target), or a bare URL
---@return string?
local function link_under_cursor()
  local line = vim.api.nvim_get_current_line()
  local col = vim.api.nvim_win_get_cursor(0)[2] + 1
  local patterns = {
    '()%[%[(.-)%]%]()',
    '()%[[^%]]*%]%((.-)%)()',
    '()(https?://[^%s%)>%]]+)()',
  }
  for _, pattern in ipairs(patterns) do
    for s, target, e in line:gmatch(pattern) do
      if col >= s and col < e then
        return target
      end
    end
  end
end

local LINK_REGEX = [=[\[\[.\{-}\]\]\|\[[^]]*\](.\{-})]=]

local function follow_link()
  local target = link_under_cursor()
  if not target then
    vim.cmd.normal({ args = { vim.keycode('<CR>') }, bang = true })
  elseif target:match('^https?://') then
    vim.ui.open(target)
  else
    vim.lsp.buf.definition()
  end
end

local function new_linked_note()
  local location = require('zk.util').get_lsp_location_from_caret()
  new_note({ insertLinkAtLocation = location })
end

vim.api.nvim_create_autocmd('FileType', {
  group = vim.api.nvim_create_augroup('zk_notes', { clear = true }),
  pattern = 'markdown',
  desc = 'Second brain mappings and options for notes inside the zk notebook',
  callback = function(event)
    if not notes.is_note(event.buf) then
      return
    end

    local function bmap(mode, lhs, rhs, desc)
      vim.keymap.set(mode, lhs, rhs, { buffer = event.buf, desc = 'Notes: ' .. desc })
    end

    bmap('n', '<CR>', follow_link, 'follow link')
    bmap('n', '<BS>', '<C-o>', 'go back')
    bmap('n', '<Tab>', function() vim.fn.search(LINK_REGEX, 'W') end, 'next link')
    bmap('n', '<S-Tab>', function() vim.fn.search(LINK_REGEX, 'bW') end, 'previous link')

    bmap('n', '<localleader>n', new_linked_note, 'new note, linked here')
    bmap('n', '<localleader>i', run('ZkInsertLink'), 'insert link to a note')
    bmap('x', '<localleader>i', ':ZkInsertLinkAtSelection<cr>', 'link selection to a note')
    bmap('n', '<localleader>b', run('ZkBacklinks'), 'backlinks')
    bmap('n', '<localleader>l', run('ZkLinks'), 'outgoing links')

    -- notes are hard-wrapped at 80 columns
    vim.opt_local.textwidth = 80
    vim.opt_local.spell = true
  end,
})
