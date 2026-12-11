local state = require('terminals.state')
local window = require('terminals.window')

local M = {}

---@param bufnr integer
---@param terminal TerminalsTerminal
---@param tabpage integer
---@return integer?
local function close_target_winid(bufnr, terminal, tabpage)
  local current = vim.api.nvim_get_current_win()
  if vim.api.nvim_win_is_valid(current) and state.is_terminal_window(current, tabpage) then
    local ok, current_bufnr = pcall(vim.api.nvim_win_get_buf, current)
    if ok and current_bufnr == bufnr then
      return current
    end
  end

  for _, winid in ipairs(state.terminal_windows(tabpage)) do
    if vim.api.nvim_win_is_valid(winid) then
      local ok, win_bufnr = pcall(vim.api.nvim_win_get_buf, winid)
      if ok and win_bufnr == bufnr then
        return winid
      end
    end
  end

  for _, winid in ipairs(state.terminal_windows(tabpage)) do
    local shown = state.window_terminal(winid, tabpage)
    if shown and shown.id == terminal.id and vim.api.nvim_win_is_valid(winid) then
      return winid
    end
  end

  return state.terminal_window(tabpage)
end

---@param setup_highlights fun()
---@return integer
function M.setup(setup_highlights)
  local group = vim.api.nvim_create_augroup('TerminalsNvim', { clear = true })

  vim.api.nvim_create_autocmd({ 'TabEnter', 'WinEnter', 'BufEnter', 'DirChanged' }, {
    group = group,
    callback = function(args)
      local terminal = require('terminals.terminal')
      local tabpage = state.current_tabpage()
      if args.event == 'DirChanged' then
        for _, tab in ipairs(vim.api.nvim_list_tabpages()) do
          window.reconcile_project(tab)
        end
      elseif args.event == 'TabEnter' then
        window.reconcile_project(tabpage)
      end
      local winid = vim.api.nvim_get_current_win()
      local bufnr = vim.api.nvim_get_current_buf()
      local current = state.find_terminal_by_bufnr(bufnr, tabpage)
      if current and state.is_terminal_window(winid, tabpage) then
        state.add_terminal_window(winid, tabpage)
      elseif #state.terminal_windows(tabpage) == 0 then
        state.set_terminal_window(nil, tabpage)
      end
      terminal.sync_current_buffer()
      require('terminals.ui.winbar').refresh_all()
    end,
  })

  vim.api.nvim_create_autocmd('WinNew', {
    group = group,
    callback = function()
      vim.schedule(function()
        require('terminals.terminal').register_cloned_terminal_window()
      end)
    end,
  })

  vim.api.nvim_create_autocmd({ 'TermClose', 'BufDelete', 'BufUnload' }, {
    group = group,
    callback = function(args)
      local terminals = require('terminals')
      local terminal_api = require('terminals.terminal')
      local terminal, _, tabpage, project = state.find_terminal_by_bufnr(args.buf)
      if terminal then
        if terminals._is_quitting then
          state.remove_terminal(terminal.id, tabpage, project)
          return
        end

        if args.event == 'TermClose' then
          terminal.alive = false
          local status = vim.v.event.status
          local failed_replacement = terminal.replaced_at and (status == 126 or status == 127 or vim.uv.now() - terminal.replaced_at < 1000)
          if terminals.config.auto_close_on_exit and not failed_replacement then
            vim.schedule(function()
              local existing, _, owner, owning_project = state.find_terminal_by_bufnr(args.buf)
              if not existing then
                return
              end
              if owner then
                terminal_api.close(existing.id, { tabpage = owner, auto_exit = true })
              else
                state.remove_terminal(existing.id, nil, owning_project)
                if vim.api.nvim_buf_is_valid(args.buf) then
                  vim.api.nvim_buf_delete(args.buf, { force = true })
                end
              end
            end)
          else
            vim.keymap.set({ 'n', 't' }, '<CR>', '<Ignore>', { buf = args.buf, silent = true })
            vim.schedule(function()
              if vim.api.nvim_get_current_buf() == args.buf then
                vim.cmd.stopinsert()
              end
            end)
            require('terminals.ui.winbar').refresh_all()
          end
          return
        end

        if not tabpage then
          if args.event == 'BufDelete' then
            state.remove_terminal(terminal.id, nil, project)
          elseif args.event == 'BufUnload' then
            vim.schedule(function()
              if not vim.api.nvim_buf_is_valid(args.buf) then
                state.remove_terminal(terminal.id, nil, project)
              end
            end)
          end
          return
        end

        local winid = close_target_winid(args.buf, terminal, tabpage)
        if args.event == 'BufUnload' then
          local cwd = terminal.cwd
          vim.schedule(function()
            -- Keep finished terminal output while its buffer is still valid.
            if terminal.alive == false and vim.api.nvim_buf_is_valid(args.buf) then
              return
            end

            local existing = state.find_terminal(terminal.id, tabpage)
            if not existing then
              return
            end

            terminal_api.close(terminal.id, {
              tabpage = tabpage,
              winid = winid and vim.api.nvim_win_is_valid(winid) and winid or state.terminal_window(tabpage),
            })

            if state.terminal_window(tabpage) then
              return
            end

            local active = state.active(tabpage)
            if active then
              terminal_api.show(active.id, { tabpage = tabpage })
            elseif not terminals._is_quitting then
              terminal_api.create({
                cwd = cwd,
                tabpage = tabpage,
              })
            end
          end)
          require('terminals.ui.winbar').refresh_all()
          return
        end

        terminal_api.close(terminal.id, {
          tabpage = tabpage,
          winid = winid,
        })
        require('terminals.ui.winbar').refresh_all()
      end
    end,
  })

  vim.api.nvim_create_autocmd('TermRequest', {
    group = group,
    callback = function(args)
      local terminals = require('terminals')
      if not terminals.config.osc_title then
        return
      end
      local bufnr = args.buf
      local sequence = args.data and args.data.sequence or nil
      require('terminals.terminal').handle_term_request(bufnr, sequence)
    end,
  })

  vim.api.nvim_create_autocmd('WinClosed', {
    group = group,
    callback = function(args)
      local closed = tonumber(args.match)
      if not closed then
        return
      end
      for _, tabpage in ipairs(vim.api.nvim_list_tabpages()) do
        if state.is_terminal_window(closed, tabpage) then
          state.remove_terminal_window(closed, tabpage)
        end
      end
      require('terminals.ui.winbar').refresh_all()
    end,
  })

  vim.api.nvim_create_autocmd('WinResized', {
    group = group,
    callback = function()
      require('terminals.ui.winbar').refresh_all()
    end,
  })

  vim.api.nvim_create_autocmd('ColorScheme', {
    group = group,
    callback = setup_highlights,
  })

  vim.api.nvim_create_autocmd('VimLeavePre', {
    group = group,
    callback = function()
      local terminals = require('terminals')
      if terminals._is_quitting then
        return
      end
      terminals._is_quitting = true
      require('terminals.terminal').cleanup_for_quit()
    end,
  })
  return group
end

return M
