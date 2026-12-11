vim.pack.add { 'https://github.com/stevearc/oil.nvim' }

local oil = require 'oil'

oil.setup {
  confirmation = { border = 'rounded' },
  view_options = { show_hidden = true },
  win_options = {
    signcolumn = 'yes:2',
  },
}

vim.keymap.set('n', '<leader>pv', '<cmd>Oil<cr>', { desc = 'Open parent directory' })

-- Async git status indicators for files AND folders in oil.nvim (zero extra plugins).
-- Propagates dirty status upward so parent directories show a sign when any child has changes.
do
  local ns = vim.api.nvim_create_namespace 'oil_git_status'
  local group = vim.api.nvim_create_augroup('OilGitStatus', { clear = true })

  -- Priority order when a folder contains multiple change types (higher wins)
  local PRIORITY = {
    ['?'] = 1, -- untracked
    ['A'] = 2, -- added / staged
    ['D'] = 3, -- deleted
    ['M'] = 4, -- modified
    ['U'] = 5, -- conflict
  }

  local SIGN_META = {
    ['?'] = { text = '?', hl = 'DiagnosticInfo' },
    ['A'] = { text = '+', hl = 'DiagnosticOk' },
    ['D'] = { text = '-', hl = 'DiagnosticError' },
    ['M'] = { text = '~', hl = 'DiagnosticWarn' },
    ['U'] = { text = '!', hl = 'DiagnosticError' },
  }

  ---@param xy string 2-char porcelain status
  ---@return string|nil
  local function classify(xy)
    if xy == '??' then return '?' end
    if xy:find 'U' or xy == 'AA' or xy == 'DD' then return 'U' end
    if xy:find 'M' or xy:find 'R' or xy:find 'C' then return 'M' end
    if xy:find 'D' then return 'D' end
    if xy:find 'A' then return 'A' end
    return nil
  end

  local function merge_status(map, key, st)
    local cur = map[key]
    if not cur or (PRIORITY[st] or 0) > (PRIORITY[cur] or 0) then map[key] = st end
  end

  local function refresh_oil_git(buf)
    if not buf or not vim.api.nvim_buf_is_valid(buf) or vim.bo[buf].filetype ~= 'oil' then return end
    local dir = oil.get_current_dir(buf)
    if not dir or dir == '' then return end

    vim.system({ 'git', '-C', dir, 'rev-parse', '--show-toplevel' }, { text = true }, function(root_res)
      if root_res.code ~= 0 then
        vim.schedule(function()
          if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1) end
        end)
        return
      end
      local repo_root = vim.fs.normalize(vim.trim(root_res.stdout or ''))
      local norm_dir = vim.fs.normalize(dir):gsub('/+$', '')

      vim.system(
        { 'git', '-C', repo_root, 'status', '--porcelain', '--untracked-files=all', '-z' },
        { text = false },
        function(st_res)
          if st_res.code ~= 0 then return end
          local raw = st_res.stdout or ''
          -- Map immediate child entry name in `norm_dir` -> highest-priority status
          local child_status = {}
          local prefix = ''
          if norm_dir == repo_root then
            prefix = ''
          elseif norm_dir:sub(1, #repo_root + 1) == repo_root .. '/' then
            prefix = norm_dir:sub(#repo_root + 2) .. '/'
          else
            return
          end

          local i = 1
          local len = #raw
          while i <= len do
            local nul = raw:find('\0', i, true)
            if not nul then break end
            local entry = raw:sub(i, nul - 1)
            i = nul + 1
            if #entry >= 4 then
              local xy = entry:sub(1, 2)
              local rel = entry:sub(4)
              -- Renames/copies in -z format have a second NUL-terminated path; skip it
              if xy:sub(1, 1) == 'R' or xy:sub(1, 1) == 'C' then
                local next_nul = raw:find('\0', i, true)
                if next_nul then i = next_nul + 1 end
              end
              local st = classify(xy)
              if st then
                local rest = nil
                if prefix == '' then
                  rest = rel
                elseif rel:sub(1, #prefix) == prefix then
                  rest = rel:sub(#prefix + 1)
                end
                if rest and rest ~= '' then
                  local first_seg = rest:match '^([^/]+)'
                  if first_seg then merge_status(child_status, first_seg, st) end
                end
              end
            end
          end

          vim.schedule(function()
            if not vim.api.nvim_buf_is_valid(buf) or vim.bo[buf].filetype ~= 'oil' then return end
            vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
            local line_count = vim.api.nvim_buf_line_count(buf)
            for lnum = 1, line_count do
              local ok, entry = pcall(oil.get_entry_on_line, buf, lnum)
              if ok and entry and entry.name then
                local st = child_status[entry.name]
                if st then
                  local meta = SIGN_META[st]
                  local glyph = (entry.type == 'directory') and '●' or meta.text
                  vim.api.nvim_buf_set_extmark(buf, ns, lnum - 1, 0, {
                    sign_text = glyph,
                    sign_hl_group = meta.hl,
                  })
                end
              end
            end
          end)
        end
      )
    end)
  end

  vim.api.nvim_create_autocmd({ 'BufEnter', 'BufWritePost' }, {
    group = group,
    pattern = 'oil://*',
    callback = function(ev) refresh_oil_git(ev.buf) end,
  })
  vim.api.nvim_create_autocmd('User', {
    group = group,
    pattern = { 'OilEnter', 'OilActionsPost' },
    callback = function() refresh_oil_git(vim.api.nvim_get_current_buf()) end,
  })
end
