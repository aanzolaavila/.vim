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

-- DIARY ----------------------------------------------------------------------
-- One file per week, named after its Monday: diary/YYYY-MM-DD.md, with a
-- `## YYYY-MM-DD` section per day.

local function week_start(t)
  -- os.date wday: Sun=1 .. Sat=7  ->  days since Monday
  local days_since_monday = (os.date('*t', t).wday + 5) % 7
  return t - days_since_monday * 86400
end

---@return string path, string monday
function M.diary_path()
  local monday = os.date('%Y-%m-%d', week_start(os.time())) --[[@as string]]
  return string.format('%s/%s.md', M.diary_dir, monday), monday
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
