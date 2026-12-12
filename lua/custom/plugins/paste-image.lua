-- :PasteImage / <leader>ii: save the clipboard image next to the current file as
-- <name>-NN.png (next free number) and insert ![img](./<name>-NN.png) at the cursor. macOS only.
-- Buffers without a backing file (e.g. qtask://<id>) can set `vim.b.paste_image` to a table
-- `{ dir, name, link }` or a function returning one.
local function resolve_target()
  local custom = vim.b.paste_image
  if type(custom) == 'function' then custom = custom() end
  if type(custom) == 'table' and custom.dir and custom.name then
    return custom.dir, custom.name, custom.link or './'
  end
  local file = vim.api.nvim_buf_get_name(0)
  if file == '' then return nil, 'save this buffer to a file first' end
  if file:match('^%a[%w+.-]*://') then
    return nil, 'buffer is not backed by a file (' .. file .. ')'
  end
  return vim.fn.fnamemodify(file, ':p:h'), vim.fn.fnamemodify(file, ':t:r'), './'
end

local function paste_image()
  if not vim.bo.modifiable then
    return vim.notify('PasteImage: buffer is not modifiable', vim.log.levels.ERROR)
  end
  local dir, name, link = resolve_target()
  if not dir then return vim.notify('PasteImage: ' .. name, vim.log.levels.ERROR) end
  vim.fn.mkdir(dir, 'p')

  -- Next number = highest existing <name>-NN.* + 1, so nothing gets overwritten.
  local n = 0
  for entry in vim.fs.dir(dir) do
    local num = entry:match('^' .. vim.pesc(name) .. '%-(%d+)%.%w+$')
    if num then n = math.max(n, tonumber(num)) end
  end
  local image = string.format('%s-%02d.png', name, n + 1)
  local path = dir .. '/' .. image

  -- Clipboard images on macOS (screenshots, copied images) are available as PNG.
  local result = vim.system({ 'osascript',
    '-e', 'on run argv',
    '-e', 'set png to (the clipboard as «class PNGf»)',
    '-e', 'set f to open for access (POSIX file (item 1 of argv)) with write permission',
    '-e', 'write png to f',
    '-e', 'close access f',
    '-e', 'end run',
    '--', path,
  }):wait()
  if result.code ~= 0 then
    os.remove(path)
    return vim.notify('PasteImage: no image on the clipboard (copy one first, e.g. ⌘⌃⇧4)', vim.log.levels.ERROR)
  end

  vim.api.nvim_put({ '![img](' .. link .. image .. ')' }, 'c', true, true)
  vim.notify('PasteImage: saved ' .. (link == './' and image or (link .. image)))
end

vim.api.nvim_create_user_command('PasteImage', paste_image, { desc = 'Paste clipboard image as a Markdown link' })
vim.keymap.set('n', '<leader>ii', paste_image, { desc = '[I]mage [I]nsert from clipboard' })
