-- Second brain helpers shared by the zk, markdown, image and session configs.
-- The notebook lives at $ZK_NOTEBOOK_DIR (falls back to ~/Documents/wiki when
-- Neovim is started without the shell environment, e.g. from a GUI).
local M = {}

M.dir = vim.fs.normalize(vim.env.ZK_NOTEBOOK_DIR or '~/Documents/wiki')
M.diary_dir = M.dir .. '/diary'
M.index = M.dir .. '/index.md'

---@param path string
---@return boolean
function M.contains(path)
  if not path or path == '' then
    return false
  end
  path = vim.fs.normalize(path)
  return path == M.dir or vim.startswith(path, M.dir .. '/')
end

---@param buf? integer
---@return boolean
function M.is_note(buf)
  local name = vim.api.nvim_buf_get_name(buf or 0)
  return vim.endswith(name, '.md') and M.contains(name)
end

-- IDS ------------------------------------------------------------------------
-- The filename is the source of truth (links point at it), and the frontmatter
-- `id` follows it:
--   202605011939.md        ->  id: 202605011939
--   diary/202605180000.md  ->  id: 202605180000
-- Other names (index, clippings, archive) carry no id and are left alone, except
-- old random names (27ov.md) and date-named diaries (2026-05-18.md), which get
-- renamed to their id: see lua/notes/rename.lua.

---@param path string
---@return string?
function M.expected_id(path)
  local stem = vim.fs.basename(path):match('^(.*)%.md$')
  return stem and #stem == 12 and stem:match('^%d+$') or nil
end

-- Finds the edit that makes the frontmatter id match the filename. Returns nil
-- when nothing has to change (also for notes without frontmatter).
---@param lines string[]
---@param path string
---@return { row: integer, insert: boolean, text: string, old: string? }?
local function id_edit(lines, path)
  local id = M.expected_id(path)
  if not id or not (lines[1] or ''):match('^%-%-%-%s*$') then
    return nil
  end

  local cr = lines[1]:match('\r$') or ''
  local edit = { row = 2, insert = true, text = 'id: ' .. id .. cr }
  for row = 2, #lines do
    if lines[row]:match('^%-%-%-%s*$') then
      return edit
    end
    local old = lines[row]:match('^id:%s*(.-)%s*$')
    if old and edit.insert then
      if old:gsub('^(["\'])(.*)%1$', '%2') == id then
        return nil
      end
      edit = { row = row, insert = false, text = edit.text, old = old }
    end
  end
  return nil -- unterminated frontmatter
end

---@param lines string[] modified in place
local function apply_id_edit(lines, edit)
  if edit.insert then
    table.insert(lines, edit.row, edit.text)
  else
    lines[edit.row] = edit.text
  end
end

-- Syncs the id in a buffer, without writing it.
---@param buf integer
---@return boolean changed
function M.sync_buffer_id(buf)
  if not M.is_note(buf) or not vim.bo[buf].modifiable then
    return false
  end
  local edit = id_edit(vim.api.nvim_buf_get_lines(buf, 0, -1, false), vim.api.nvim_buf_get_name(buf))
  if not edit then
    return false
  end
  local first = edit.row - 1
  vim.api.nvim_buf_set_lines(buf, first, edit.insert and first or first + 1, false, { edit.text })
  return true
end

-- Every markdown file in the notebook, skipping hidden folders (.zk, .obsidian)
---@return string[]
function M.files()
  local files = vim.fs.find(function(name, dir)
    return vim.endswith(name, '.md') and not (dir:sub(#M.dir + 1) .. '/'):find('/.', 1, true)
  end, { path = M.dir, type = 'file', limit = math.huge })
  table.sort(files)
  return files
end

-- Finds notes whose id differs from their filename and, with `fix`, corrects
-- them. Notes with unsaved changes are corrected in the buffer but not written.
---@param fix boolean
---@return string[] report one line per mismatch
function M.check_ids(fix)
  local report = {}
  for _, path in ipairs(M.files()) do
    local lines = vim.fn.readfile(path, 'b') -- 'b' keeps line endings as they are
    local edit = id_edit(lines, path)
    if edit then
      local note = ''
      if fix then
        local buf = vim.fn.bufnr('^' .. vim.fn.fnameescape(path) .. '$')
        if buf ~= -1 and vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].modified then
          M.sync_buffer_id(buf)
          note = ' (open with unsaved changes: save it to finish)'
        else
          apply_id_edit(lines, edit)
          vim.fn.writefile(lines, path, 'b')
        end
      end
      report[#report + 1] = string.format('%s: %s -> %s%s', path:sub(#M.dir + 2),
        edit.old or '(no id)', M.expected_id(path), note)
    end
  end

  if fix and #report > 0 then
    vim.cmd('checktime') -- reload open notes that changed on disk
    vim.system({ 'zk', 'index', '--notebook-dir', M.dir, '--quiet' })
  end
  return report
end

-- DIARY ----------------------------------------------------------------------
-- One file per week, named after its Monday: diary/YYYYMMDD0000.md, with a
-- `## YYYY-MM-DD` section per day.

local function week_start(t)
  -- os.date wday: Sun=1 .. Sat=7  ->  days since Monday
  local days_since_monday = (os.date('*t', t).wday + 5) % 7
  return t - days_since_monday * 86400
end

---@return string path, string monday
function M.diary_path()
  local monday = os.date('%Y-%m-%d', week_start(os.time())) --[[@as string]]
  local path = string.format('%s/%s0000.md', M.diary_dir, (monday:gsub('-', '')))
  -- keep using this week's note if it still has the old date name
  local old = string.format('%s/%s.md', M.diary_dir, monday)
  if not vim.uv.fs_stat(path) and vim.uv.fs_stat(old) then
    path = old
  end
  return path, monday
end

---@return string
local function today_heading()
  return '## ' .. os.date('%Y-%m-%d')
end

-- Renders the notebook's `diary` template through zk, but writes it to our own
-- Monday-based filename (zk would otherwise name it with a timestamp).
local function create_diary(path, monday)
  local res = vim.system({
    'zk', 'new', '--notebook-dir', M.dir, '--no-input', '--dry-run',
    '--group', 'diary', '--title', monday, M.diary_dir,
  }, { text = true }):wait()

  local lines
  if res.code == 0 and res.stdout and res.stdout ~= '' then
    lines = vim.split(vim.trim(res.stdout), '\n')
    -- the template stamps today's date; the id has to match the Monday filename
    local edit = id_edit(lines, path)
    if edit then
      apply_id_edit(lines, edit)
    end
  else
    vim.notify('zk could not render the diary template, using a bare note', vim.log.levels.WARN)
    lines = { '# ' .. monday, '', today_heading() }
  end

  vim.fn.mkdir(M.diary_dir, 'p')
  vim.fn.writefile(lines, path)
  -- keep zk's index (tags, backlinks, search) in sync with the new file
  vim.system({ 'zk', 'index', '--notebook-dir', M.dir, '--quiet' })
end

-- Returns the 0-based [start, finish) line range of today's section,
-- `start` being the heading line.
local function today_section(buf)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local heading = today_heading()
  local start
  for idx, line in ipairs(lines) do
    if start == nil and line == heading then
      start = idx - 1
    elseif start ~= nil and line:match('^#') then
      return start, idx - 1, lines
    end
  end
  return start, #lines, lines
end

local function save(buf)
  if vim.bo[buf].modified then
    vim.api.nvim_buf_call(buf, function() vim.cmd('silent update') end)
  end
end

-- Makes sure this week's diary exists and has a section for today.
---@return integer buf
function M.ensure_diary()
  local path, monday = M.diary_path()
  if not vim.uv.fs_stat(path) then
    create_diary(path, monday)
  end

  local buf = vim.fn.bufadd(path)
  vim.fn.bufload(buf)

  if today_section(buf) == nil then
    local last = vim.api.nvim_buf_line_count(buf)
    local tail = vim.api.nvim_buf_get_lines(buf, last - 1, last, false)[1]
    local new = tail == '' and { today_heading(), '' } or { '', today_heading(), '' }
    vim.api.nvim_buf_set_lines(buf, last, last, false, new)
    save(buf)
  end
  return buf
end

-- Opens this week's diary with the cursor at the end of today's section.
function M.open_diary()
  local buf = M.ensure_diary()
  vim.api.nvim_set_current_buf(buf)
  local start, finish, lines = today_section(buf)
  local target = finish
  while target > start + 1 and (lines[target] or '') == '' do
    target = target - 1
  end
  vim.api.nvim_win_set_cursor(0, { math.max(target, 1), 0 })
end

-- Appends `- HH:MM text` to today's section without leaving the current buffer.
---@param text string
function M.capture(text)
  text = vim.trim(text or '')
  if text == '' then
    return
  end

  local buf = M.ensure_diary()
  local start, finish, lines = today_section(buf)
  -- insert after the last non-empty line of the section
  local at = finish
  while at > start + 1 and (lines[at] or '') == '' do
    at = at - 1
  end

  local entry = string.format('- %s %s', os.date('%H:%M'), text)
  local prev = lines[at] or ''
  local new = prev:match('^%s*[-*+] ') and { entry } or { '', entry }
  vim.api.nvim_buf_set_lines(buf, at, at, false, new)
  save(buf)
  vim.notify('Captured to ' .. vim.fs.basename(vim.api.nvim_buf_get_name(buf)))
end

return M
