-- Renames notes that still have an old style filename to their frontmatter id,
-- and rewrites the links pointing at them:
--   27ov.md, id: 202610080205   ->  202610080205.md
--   diary/2026-10-05.md         ->  diary/202610050000.md
-- Date-named diaries without an id get one, taken from their date.
local notes = require('notes')

local M = {}

local function stem_of(path)
  return (vim.fs.basename(path):gsub('%.md$', ''))
end

local function relative(path)
  return path:sub(#notes.dir + 2)
end

---@param lines string[]
---@return string? id, integer? row line of the id, or of the closing `---` when there is no id
local function frontmatter_id(lines)
  if not (lines[1] or ''):match('^%-%-%-%s*$') then
    return nil
  end
  local id, row
  for i = 2, #lines do
    if lines[i]:match('^%-%-%-%s*$') then
      return id, row or i
    end
    local value = lines[i]:match('^id:%s*(.-)%s*$')
    if value and not id then
      id, row = value:gsub('^(["\'])(.*)%1$', '%2'), i
    end
  end
end

-- Sets the frontmatter id, adding the frontmatter when there is none.
---@param lines string[] modified in place
---@param id string
local function set_id(lines, id)
  local cr = (lines[1] or ''):match('\r$') or ''
  local old_id, row = frontmatter_id(lines)
  if old_id then
    lines[row] = 'id: ' .. id .. cr
  elseif row then
    table.insert(lines, 2, 'id: ' .. id .. cr)
  else
    for i, line in ipairs({ '---', 'id: ' .. id, '---', '' }) do
      table.insert(lines, i, line .. cr)
    end
  end
end

local function next_minute(id)
  local y, mo, d, h, mi = id:match('^(%d%d%d%d)(%d%d)(%d%d)(%d%d)(%d%d)$')
  return os.date('%Y%m%d%H%M', os.time({ year = y, month = mo, day = d, hour = h, min = mi + 1 }))
end

---@class NoteRename
---@field from string
---@field to? string nil when it cannot be renamed automatically
---@field id string
---@field old_id? string nil when the note has no id
---@field note? string
---@field reason? string

-- Lists the notes whose old style filename differs from their id.
---@return NoteRename[]
function M.plan()
  local files, taken, renames = notes.files(), {}, {}
  for _, path in ipairs(files) do
    taken[stem_of(path)] = true
  end

  local function in_diary(path)
    return vim.startswith(path, notes.diary_dir .. '/')
  end

  -- date-named diaries go first: they own the id of their day
  for _, path in ipairs(files) do
    local y, m, d = stem_of(path):match('^(%d%d%d%d)%-(%d%d)%-(%d%d)$')
    if y and in_diary(path) then
      local old_id = frontmatter_id(vim.fn.readfile(path, 'b'))
      local r = { from = path, id = y .. m .. d .. '0000', old_id = old_id }
      if taken[r.id] then
        r.reason = r.id .. '.md already exists'
      else
        taken[r.id] = true
        r.to = string.format('%s/%s.md', vim.fs.dirname(path), r.id)
        if not old_id then
          r.note = 'adds the id'
        elseif old_id ~= r.id then
          r.note = 'id was ' .. old_id
        end
      end
      renames[#renames + 1] = r
    end
  end

  for _, path in ipairs(files) do
    local stem = stem_of(path)
    if stem:match('^[%l%d][%l%d][%l%d][%l%d]$') then
      local old_id = frontmatter_id(vim.fn.readfile(path, 'b'))
      if old_id and old_id ~= '' and old_id ~= stem then
        local r = { from = path, id = old_id, old_id = old_id }
        local name
        if not old_id:match('^%d%d%d%d[01]%d[0-3]%d[0-2]%d[0-5]%d$') then
          r.reason = 'its id is not a timestamp'
        elseif in_diary(path) and old_id:match('0000$') then
          if taken[old_id] then
            r.reason = 'there is already a diary note for that day'
          else
            name = old_id
          end
        else
          -- two notes created in the same minute share an id: use the next free one
          while taken[r.id] do
            r.id = next_minute(r.id)
          end
          r.note = r.id ~= old_id and string.format('id %s is taken', old_id) or nil
          name = r.id
        end
        if name then
          taken[name] = true
          r.to = vim.fs.dirname(path) .. '/' .. name .. '.md'
        end
        renames[#renames + 1] = r
      end
    end
  end
  return renames
end

---@param r NoteRename
---@return string
function M.describe(r)
  if not r.to then
    return string.format('%s: id %s, not renamed: %s', relative(r.from), r.old_id or 'missing', r.reason)
  end
  local extra = r.note and string.format(' (%s)', r.note) or ''
  return string.format('%s -> %s%s', relative(r.from), relative(r.to), extra)
end

-- Returns a function that rewrites one link target found in `source`.
local function target_rewriter(source, by_path, by_stem, exists)
  local source_dir = vim.fs.dirname(source)
  return function(target)
    local cut = target:find('[#>|]') or target:find('%s+["\'(]') or (#target + 1)
    local path, rest = target:sub(1, cut - 1), target:sub(cut)
    if path:match('^<?%a[%w+.-]*:') then
      return nil -- URL
    end
    local open, dir, name = path:match('^(<?)(.-)([^/<]*)$')
    local stem, ext = name:match('^(.+)(%.md)$')
    stem, ext = stem or name, ext or ''
    if not by_stem[stem] then
      return nil
    end

    -- zk resolves links from the note first, then from the notebook root
    local rename
    local bases = vim.startswith(dir, '/') and { notes.dir } or { source_dir, notes.dir }
    for _, base in ipairs(bases) do
      local full = vim.fs.normalize(base .. '/' .. dir .. stem .. '.md')
      if exists[full] then
        rename = by_path[full]
        return rename and (open .. dir .. stem_of(rename.to) .. ext .. rest) or nil
      end
    end
    -- [[27ov]] may point at a note in any folder
    rename = dir == '' and by_stem[stem].rename or nil
    return rename and (open .. stem_of(rename.to) .. ext .. rest) or nil
  end
end

local function rewrite_line(line, rewrite)
  local function wrap(before, target, after)
    local new = rewrite(target)
    return new and (before .. new .. after) or nil
  end
  line = line:gsub('(%]%()([^)]*)(%))', wrap)
  line = line:gsub('(%[%[)([^%[%]]*)(%]%])', wrap)
  line = line:gsub('^(%s*%[[^%]]+%]:%s*)(%S+)(.*)$', wrap)
  return line
end

local function loaded_buffer(path)
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.fs.normalize(vim.api.nvim_buf_get_name(buf)) == path then
      return buf
    end
  end
end

-- Applies renames from plan(). Nothing is touched when an affected note has
-- unsaved changes. Every changed file is first copied to a backup folder.
---@param renames NoteRename[]
---@return { links: integer, backup: string }? result, string? err
function M.apply(renames)
  local files, by_path, by_stem, exists, count = notes.files(), {}, {}, {}, {}
  for _, path in ipairs(files) do
    exists[path] = true
    count[stem_of(path)] = (count[stem_of(path)] or 0) + 1
  end
  for _, r in ipairs(renames) do
    if vim.uv.fs_stat(r.to) then
      return nil, relative(r.to) .. ' already exists'
    end
    by_path[r.from] = r
  end
  for _, r in ipairs(renames) do
    local stem = stem_of(r.from)
    -- when several notes share the name, only follow links with an exact path
    by_stem[stem] = { rename = count[stem] == 1 and r or nil }
  end

  local changed, links = {}, 0
  for _, path in ipairs(files) do
    local lines = vim.fn.readfile(path, 'b')
    local rewrite = target_rewriter(path, by_path, by_stem, exists)
    local dirty = by_path[path] ~= nil
    for i, line in ipairs(lines) do
      local new = rewrite_line(line, function(target)
        local result = rewrite(target)
        links = links + (result and 1 or 0)
        return result
      end)
      if new ~= line then
        lines[i], dirty = new, true
      end
    end
    local r = by_path[path]
    if r and r.id ~= r.old_id then
      set_id(lines, r.id)
    end
    if dirty then
      changed[path] = lines
    end
  end

  for path in pairs(changed) do
    local buf = loaded_buffer(path)
    if buf and vim.bo[buf].modified then
      return nil, relative(path) .. ' has unsaved changes, save it first'
    end
  end

  local backup = vim.fn.stdpath('state') .. '/notes-backup/' .. os.date('%Y%m%d-%H%M%S')
  for path in pairs(changed) do
    local copy = backup .. '/' .. relative(path)
    vim.fn.mkdir(vim.fs.dirname(copy), 'p')
    assert(vim.uv.fs_copyfile(path, copy))
  end

  for path, lines in pairs(changed) do
    local stat = assert(vim.uv.fs_stat(path))
    assert(vim.fn.writefile(lines, path, 'b') == 0, 'cannot write ' .. path)
    if by_path[path] then
      -- a rename is not an edit: keep old notes out of the recent ones
      local mtime = stat.mtime.sec + stat.mtime.nsec / 1e9
      vim.uv.fs_utime(path, mtime, mtime)
    end
  end
  for _, r in ipairs(renames) do
    assert(vim.uv.fs_rename(r.from, r.to))
  end

  -- point windows at the new files and drop the old buffers
  for _, r in ipairs(renames) do
    local buf = loaded_buffer(r.from)
    if buf then
      for _, win in ipairs(vim.fn.win_findbuf(buf)) do
        vim.api.nvim_win_call(win, function()
          local view = vim.fn.winsaveview()
          vim.cmd('silent keepalt edit ' .. vim.fn.fnameescape(r.to))
          vim.fn.winrestview(view)
        end)
      end
      vim.api.nvim_buf_delete(buf, { force = true })
    end
  end
  vim.cmd('checktime')
  vim.system({ 'zk', 'index', '--notebook-dir', notes.dir, '--quiet' })
  return { links = links, backup = backup }
end

return M
