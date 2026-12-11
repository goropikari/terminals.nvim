local state = require('terminals.state')
local picker = require('terminals.picker')
local send = require('terminals.send')
local title = require('terminals.title')
local window = require('terminals.window')

---@class TerminalsConfig
---@field auto_close_on_exit boolean
---@field focus_terminal_on_open boolean
---@field keymaps table<string, table|false>
---@field commands string[]
---@field osc_title boolean
---@field shell? string
---@field start_in_insert boolean
---@field terminal_position string
---@field terminal_height number
---@field terminal_width number
---@field float { border?: string, height?: number, width?: number, row?: number, col?: number }

---@class TerminalsCreateOpts
---@field tabpage? integer
---@field cwd? string
---@field cmd? string
---@field title? string
---@field winid? integer
---@field focus? boolean
---@field automatic_replacement? boolean

---@class TerminalsShowOpts
---@field tabpage? integer
---@field winid? integer
---@field focus? boolean

---@class TerminalsSendOpts
---@field id? integer
---@field tabpage? integer
---@field newline? boolean
---@field submit_delay_ms? integer

---@class TerminalsPickOpts
---@field backend? '"ui_select"'|'"telescope"'|string
---@field prompt? string
---@field preview_max_lines? integer
---@field tabpage? integer

local M = {}

---@param tabpage? integer
---@return TerminalsConfig
local function config(tabpage)
  tabpage = tabpage or state.current_tabpage()
  return vim.tbl_deep_extend('force', {}, require('terminals').config, state.tab_policy(tabpage))
end

---@return boolean
local function is_quitting()
  return require('terminals')._is_quitting == true
end

---@param cmd? string
---@param tabpage? integer
---@return string
local function shell_for_command(cmd, tabpage)
  if cmd and cmd ~= '' then
    return cmd
  end

  local cfg = config(tabpage)
  return cfg.shell or vim.o.shell
end

---@return boolean
local function mouse_over_terminal_winbar()
  local pos = vim.fn.getmousepos()
  local winid = pos.winid
  if not winid or winid == 0 or not vim.api.nvim_win_is_valid(winid) then
    return false
  end

  local tabpage = vim.api.nvim_win_get_tabpage(winid)
  if not state.is_terminal_window(winid, tabpage) or vim.wo[winid].winbar == '' then
    return false
  end

  local topline = vim.api.nvim_win_call(winid, function()
    return vim.fn.line('w0')
  end)
  local first_text = vim.fn.screenpos(winid, topline, 1)
  return first_text.row > 0 and pos.screenrow == first_text.row - 1
end

---@param bufnr integer
local function attach_mouse_mappings(bufnr)
  local opts = { buf = bufnr, silent = true }
  local wheel_opts = { buf = bufnr, expr = true, remap = true, silent = true }

  vim.keymap.set({ 'n', 't' }, '<LeftDrag>', function()
    require('terminals.ui.drag').update()
  end, opts)

  vim.keymap.set({ 'n', 't' }, '<LeftRelease>', function()
    require('terminals.ui.drag').finish()
  end, opts)

  vim.keymap.set({ 'n', 't' }, '<ScrollWheelUp>', function()
    return require('terminals.terminal').handle_scroll_wheel('up')
  end, wheel_opts)

  vim.keymap.set({ 'n', 't' }, '<ScrollWheelDown>', function()
    return require('terminals.terminal').handle_scroll_wheel('down')
  end, wheel_opts)

  vim.keymap.set('n', 'gf', function()
    require('terminals.terminal').open_file_under_cursor()
  end, { buf = bufnr, desc = 'Open file under cursor' })
end

---@param winid integer
---@param bufnr integer
local function move_window_to_terminal_end(winid, bufnr)
  if not (vim.api.nvim_win_is_valid(winid) and vim.api.nvim_buf_is_valid(bufnr)) then
    return
  end
  local line_count = vim.api.nvim_buf_line_count(bufnr)
  if line_count > 0 then
    local target_line = line_count
    local target_text = ''
    local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    for index = #lines, 1, -1 do
      if lines[index] ~= '' then
        target_line = index
        target_text = lines[index]
        break
      end
    end
    pcall(vim.api.nvim_win_set_cursor, winid, { target_line, #target_text })
    pcall(vim.api.nvim_win_call, winid, function()
      vim.cmd('normal! zb')
    end)
  end
end

---@param winid? integer
---@param tabpage? integer
---@return boolean
function M.is_terminal_window(winid, tabpage)
  return window.is_terminal_window(winid, tabpage)
end

---@param terminal TerminalsTerminal
---@param winid integer
---@param opts TerminalsShowOpts
local function focus_terminal(terminal, winid, opts)
  local cfg = config(opts.tabpage)
  if opts.focus ~= false and cfg.focus_terminal_on_open and vim.api.nvim_get_current_win() ~= winid then
    vim.api.nvim_set_current_win(winid)
  end
  if opts.focus ~= false and cfg.start_in_insert and terminal.alive and vim.api.nvim_get_current_win() == winid then
    vim.cmd('startinsert')
  end
end

---@param opts? TerminalsCreateOpts
---@return TerminalsTerminal
function M.create(opts)
  opts = opts or {}
  local tabpage = opts.tabpage or state.current_tabpage()
  local cwd = opts.cwd or vim.uv.cwd()
  if vim.fn.isdirectory(cwd) ~= 1 then
    error('Invalid terminal cwd: ' .. cwd)
  end

  local original_win = vim.api.nvim_get_current_win()
  local cmd = opts.cmd
  local winid = opts.winid
  if not (winid and vim.api.nvim_win_is_valid(winid) and vim.api.nvim_win_get_tabpage(winid) == tabpage) then
    winid = window.terminal_window(tabpage)
  end
  local created_window = winid == nil
  winid = winid or window.ensure(tabpage, opts.focus)

  local bufnr = vim.api.nvim_create_buf(false, false)
  vim.bo[bufnr].bufhidden = 'hide'
  vim.bo[bufnr].filetype = 'terminal'
  local width = vim.api.nvim_win_get_width(winid)
  local height = vim.api.nvim_win_get_height(winid)
  local ok, job_id = pcall(vim.api.nvim_buf_call, bufnr, function()
    return vim.fn.jobstart(shell_for_command(cmd, tabpage), {
      term = true,
      cwd = cwd,
      width = width,
      height = height,
    })
  end)
  if not ok or job_id <= 0 then
    pcall(vim.api.nvim_buf_delete, bufnr, { force = true })
    if created_window and vim.api.nvim_win_is_valid(winid) then
      vim.api.nvim_win_close(winid, true)
      if vim.api.nvim_win_is_valid(original_win) then
        vim.api.nvim_set_current_win(original_win)
      end
    end
    error(ok and 'Could not start terminal job' or job_id, 0)
  end

  local terminal = {
    id = state.next_id(),
    bufnr = bufnr,
    job_id = job_id,
    title = opts.title or title.for_command(cmd, tabpage),
    cwd = cwd,
    alive = true,
    replaced_at = opts.automatic_replacement and vim.uv.now() or nil,
  }

  attach_mouse_mappings(bufnr)
  state.add_terminal(terminal, tabpage)
  M.show(terminal.id, { tabpage = tabpage, winid = winid, focus = opts.focus })
  title.ensure_timer()
  return terminal
end

local wheel_passthrough = false

---@param direction '"up"'|'"down"'|string
---@return string
function M.handle_scroll_wheel(direction)
  local key = direction == 'up' and '<ScrollWheelUp>' or '<ScrollWheelDown>'

  if wheel_passthrough then
    wheel_passthrough = false
    return key
  end

  if mouse_over_terminal_winbar() then
    vim.schedule(function()
      M.cycle(direction == 'up' and -1 or 1)
    end)
    return '<Ignore>'
  end

  wheel_passthrough = true
  return key
end

---@return boolean
function M.open_file_under_cursor()
  local tabpage = state.current_tabpage()
  local terminal = state.find_terminal_by_bufnr(vim.api.nvim_get_current_buf(), tabpage)
  if not terminal then
    return false
  end

  local filename = vim.fn.expand('<cfile>')
  if filename == '' then
    return false
  end

  if vim.fn.isabsolutepath(filename) == 0 then
    filename = vim.fs.joinpath(terminal.cwd, filename)
  end
  if vim.fn.filereadable(filename) ~= 1 then
    return false
  end

  local current_win = vim.api.nvim_get_current_win()
  local target_win = nil
  local previous_win = vim.fn.win_getid(vim.fn.winnr('#'))
  if
    previous_win ~= current_win
    and vim.api.nvim_win_is_valid(previous_win)
    and vim.api.nvim_win_get_tabpage(previous_win) == tabpage
    and not state.is_terminal_window(previous_win, tabpage)
  then
    target_win = previous_win
  end

  if not target_win then
    for _, winid in ipairs(vim.api.nvim_tabpage_list_wins(tabpage)) do
      if winid ~= current_win and not state.is_terminal_window(winid, tabpage) then
        target_win = winid
        break
      end
    end
  end

  if not target_win then
    vim.api.nvim_win_call(current_win, function()
      vim.cmd('belowright new')
    end)
    target_win = vim.api.nvim_get_current_win()
  end

  vim.api.nvim_set_current_win(target_win)
  vim.cmd('edit ' .. vim.fn.fnameescape(filename))
  return true
end

---@param id integer
---@param opts? TerminalsShowOpts
---@return TerminalsTerminal?
function M.show(id, opts)
  opts = opts or {}
  local tabpage = opts.tabpage or state.current_tabpage()
  local terminal = state.set_active(id, tabpage)
  if not terminal then
    return nil
  end

  if not vim.api.nvim_buf_is_valid(terminal.bufnr) then
    state.remove_terminal(id, tabpage)
    require('terminals.ui.winbar').refresh_all()
    return nil
  end

  local winid = opts.winid or window.ensure(tabpage, opts.focus)
  state.add_terminal_window(winid, tabpage)
  state.set_window_terminal(winid, terminal.id, tabpage)
  window.unlocked(winid, function()
    vim.api.nvim_win_set_buf(winid, terminal.bufnr)
  end)
  move_window_to_terminal_end(winid, terminal.bufnr)
  window.set_locked(winid, true)
  focus_terminal(terminal, winid, { tabpage = tabpage, focus = opts.focus })
  require('terminals.ui.winbar').refresh_all()

  return terminal
end

function M.hide(...)
  return window.hide(...)
end

function M.close_window(...)
  return window.close_window(...)
end

---@return boolean
function M.toggle()
  local tabpage = state.current_tabpage()
  window.reconcile_project(tabpage)
  if window.terminal_window(tabpage) then
    return M.hide(tabpage)
  end

  local active = state.active(tabpage)
  if active then
    return M.show(active.id, { tabpage = tabpage }) ~= nil
  end

  return M.create() ~= nil
end

---@param tabpage? integer
---@return integer?
function M.active_id(tabpage)
  local terminal = state.active(tabpage)
  return terminal and terminal.id or nil
end

---@param tabpage? integer
---@return TerminalsTerminal?
function M.current_or_active(tabpage)
  tabpage = tabpage or state.current_tabpage()
  local winid = window.current()
  local terminal = state.is_terminal_window(winid, tabpage) and state.window_terminal(winid, tabpage) or nil
  if terminal then
    return terminal
  end

  local bufnr = vim.api.nvim_get_current_buf()
  terminal = state.find_terminal_by_bufnr(bufnr, tabpage)
  if terminal then
    return terminal
  end
  return state.active(tabpage)
end

M.send = send.send
M.send_current_line = send.send_current_line
M.send_current_line_as_bracketed_paste = send.send_current_line_as_bracketed_paste
M.send_range = send.send_range
M.send_visual_selection = send.send_visual_selection
M.send_visual_selection_as_bracketed_paste = send.send_visual_selection_as_bracketed_paste

---@param step integer
function M.cycle(step)
  local tabpage = state.current_tabpage()
  local terminals = state.list(tabpage)
  if #terminals == 0 then
    return
  end

  local current_win = window.current()
  local winid = state.is_terminal_window(current_win, tabpage) and current_win or window.terminal_window(tabpage)
  local current = winid and state.window_terminal(winid, tabpage) or state.active(tabpage)
  local current_index = 1
  if current then
    for index, terminal in ipairs(terminals) do
      if terminal.id == current.id then
        current_index = index
        break
      end
    end
  end

  local next_index = ((current_index - 1 + step) % #terminals) + 1
  M.show(terminals[next_index].id, { tabpage = tabpage, winid = winid })
end

M.pick = picker.pick

---@param id integer
---@param title_text string
---@return boolean
function M.rename(id, title_text)
  local terminal = state.find_terminal(id)
  if not terminal then
    return false
  end
  terminal.title = title_text
  require('terminals.ui.winbar').refresh_all()
  return true
end

M.handle_term_request = title.handle_term_request

---@param id integer
---@param opts? TerminalsShowOpts|{ tabpage?: integer, auto_exit?: boolean }
---@return boolean
function M.close(id, opts)
  opts = opts or {}
  local tabpage = opts.tabpage or state.current_tabpage()
  local terminal = state.find_terminal(id, tabpage)
  if not terminal then
    return false
  end

  local shown_windows = {}
  local current_win = vim.api.nvim_get_current_win()
  for _, owner in ipairs(vim.api.nvim_list_tabpages()) do
    if state.find_terminal(id, owner) then
      for _, winid in ipairs(state.terminal_windows(owner)) do
        if vim.api.nvim_win_get_buf(winid) == terminal.bufnr then
          shown_windows[#shown_windows + 1] = { winid = winid, tabpage = owner }
        end
      end
    end
  end
  if not is_quitting() and #state.list(tabpage) == 1 and #shown_windows > 0 then
    local target = shown_windows[1]
    for _, shown in ipairs(shown_windows) do
      if shown.winid == (opts.winid or current_win) then
        target = shown
        break
      end
    end
    M.create({
      cwd = vim.fn.isdirectory(terminal.cwd) == 1 and terminal.cwd or state.get_tab_cwd(target.tabpage),
      tabpage = target.tabpage,
      winid = target.winid,
      focus = opts.focus ~= false and target.winid == current_win,
      automatic_replacement = opts.auto_exit,
    })
  end

  state.remove_terminal(id, tabpage)
  local active = state.active(tabpage)
  if active and not is_quitting() then
    for _, shown in ipairs(shown_windows) do
      if vim.api.nvim_win_is_valid(shown.winid) and vim.api.nvim_win_get_buf(shown.winid) ~= active.bufnr then
        shown.focus = opts.focus ~= false and shown.winid == current_win
        M.show(active.id, shown)
      end
    end
  end

  if vim.api.nvim_buf_is_valid(terminal.bufnr) then
    pcall(vim.api.nvim_buf_delete, terminal.bufnr, { force = true })
  end

  title.ensure_timer()
  require('terminals.ui.winbar').refresh_all()
  return true
end

function M.cleanup_for_quit()
  title.stop_timer()
  for _, terminal in ipairs(state.all_terminals()) do
    if terminal.alive and terminal.job_id and terminal.job_id > 0 then
      pcall(vim.fn.jobstop, terminal.job_id)
    end
  end
end

M.sync_current_buffer = window.sync_current_buffer
M.register_or_reject_terminal_window = window.register_or_reject_terminal_window
M.register_cloned_terminal_window = window.register_cloned_terminal_window
M.prune_invalid_buffers = window.prune_invalid_buffers
M.open_split = window.open_split

return M
