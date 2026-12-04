local image = require('image')

image.setup({
  tmux_show_only_in_active_window = true,
  window_overlap_clear_enabled = true,
  window_overlap_clear_ft_ingore = {
    'cmp_menu', 'cmp_docs', 'notify',
  },
  integrations = {
    markdown = {
      resolve_image_path = function(document_path, image_path, fallback)
        -- Reference: https://github.com/3rd/image.nvim/issues/190#issuecomment-2378156235
        -- Notes may use notebook-rooted paths (`/assets/x.png`), like zk links
        local notes = require('notes')
        if vim.startswith(image_path, '/') and notes.contains(document_path)
            and not vim.uv.fs_stat(image_path) then
          return notes.dir .. image_path
        end
        -- Fallback to the default behavior (relative to the note)
        return fallback(document_path, image_path)
      end
    }
  }
})
