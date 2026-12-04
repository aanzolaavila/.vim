-- Toggle markdown task checkboxes.
--   "text"        -> "- [ ] text"
--   "- text"      -> "- [ ] text"      (also *, +, and "1." / "1)" lists)
--   "- [ ] text"  -> "- [x] text"
--   "- [x] text"  -> "- [ ] text"      ([X] counts as checked too)
local M = {}

local LIST_ITEMS = { '^(%s*[-*+]%s+)(.*)$', '^(%s*%d+[.)]%s+)(.*)$' }

---@param line string
---@return string
function M.toggle_line(line)
  for _, pattern in ipairs(LIST_ITEMS) do
    local prefix, body = line:match(pattern)
    if prefix then
      local mark, rest = body:match('^%[([ xX])%](.*)$')
      if mark then
        return prefix .. '[' .. (mark == ' ' and 'x' or ' ') .. ']' .. rest
      end
      return prefix .. '[ ] ' .. body
    end
  end

  local indent, text = line:match('^(%s*)(.*)$')
  return indent .. '- [ ] ' .. text
end

-- Toggles every line in [first, last] (1-based, inclusive); defaults to the cursor line.
---@param first? integer
---@param last? integer
function M.toggle(first, last)
  first = first or vim.api.nvim_win_get_cursor(0)[1]
  last = last or first
  local lines = vim.api.nvim_buf_get_lines(0, first - 1, last, false)
  for idx, line in ipairs(lines) do
    lines[idx] = M.toggle_line(line)
  end
  vim.api.nvim_buf_set_lines(0, first - 1, last, false, lines)
end

return M
