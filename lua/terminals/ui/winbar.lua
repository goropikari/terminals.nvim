local state = require('terminals.state')

---@class TerminalsWinbarLayoutEntry
---@field id integer
---@field index integer
---@field start_col integer
---@field end_col integer

local M = {
  layouts = {},
}

local WINBAR_EXPR = "%!v:lua.require'terminals.ui.winbar'.render()"
local DROP_MARKER = '%#TerminalsWinbarFill# %#TerminalsWinbarDrag#▏%#TerminalsWinbarFill# '

---@param title string
---@return string
local function sanitize_label_text(title)
  title = title:gsub('[%c]', ' ')
  return vim.trim(title)
end

---@param text string
---@param active boolean
---@param highlight string?
---@return string
local function render_label(text, active, highlight)
  local hl = active and '%#TerminalsWinbarActive#' or '%#TerminalsWinbarInactive#'
  return (highlight or hl) .. text:gsub('%%', '%%%%')
end

---@param drag TerminalsDragState?
---@param terminal_id integer
---@param index integer
---@return string?
local function drag_highlight(drag, terminal_id, index)
  if not (drag and drag.active) then
    return nil
  end
  if drag.source_id == terminal_id or drag.target_index == index + 1 then
    return '%#TerminalsWinbarDrag#'
  end
  return nil
end

---@return string
local function add_button()
  return '%#TerminalsWinbarButton#%@v:lua.TerminalsWinbarAdd@ + %X'
end

---@return integer
local function render_winid()
  local winid = vim.g.statusline_winid
  if type(winid) == 'number' and vim.api.nvim_win_is_valid(winid) then
    return winid
  end
  return vim.api.nvim_get_current_win()
end

---@param winid integer
---@param tabpage integer
---@return string[], TerminalsWinbarLayoutEntry[]
local function build_tabs(winid, tabpage)
  local chunks = {}
  local entries = {}
  local col = 1
  local drag = state.drag(tabpage)
  local active = state.window_terminal(winid, tabpage)
  local terminals = state.list(tabpage)

  for index, terminal in ipairs(terminals) do
    local is_active = active and active.id == terminal.id
    if drag and drag.active and drag.target_index == index then
      chunks[#chunks + 1] = DROP_MARKER
      col = col + 3
    end

    local hl = drag_highlight(drag, terminal.id, index)
    local text = ' ' .. sanitize_label_text(terminal.title) .. ' '
    local label = render_label(text, is_active, hl)
    chunks[#chunks + 1] = string.format('%%%d@v:lua.TerminalsWinbarClick@%s%%X', terminal.id, label)
    local width = vim.fn.strdisplaywidth(text)
    entries[#entries + 1] = {
      id = terminal.id,
      index = index,
      start_col = col,
      end_col = col + width - 1,
    }
    col = col + width
  end

  if drag and drag.active and drag.target_index == (#terminals + 1) then
    chunks[#chunks + 1] = DROP_MARKER
    col = col + 3
  end

  -- Neovim removes cells from the left when the tabs and the add button overflow.
  local clipped = math.max(0, col - 1 + 3 - vim.api.nvim_win_get_width(winid))
  for _, entry in ipairs(entries) do
    entry.start_col = entry.start_col - clipped
    entry.end_col = entry.end_col - clipped
  end
  return chunks, entries
end

---@return string
function M.render()
  local winid = render_winid()
  local tabpage = vim.api.nvim_win_get_tabpage(winid)
  local chunks, entries = build_tabs(winid, tabpage)
  M.layouts[winid] = entries
  if #entries == 0 then
    return ''
  end
  return table.concat({
    '%#TerminalsWinbarFill#',
    table.concat(chunks, ''),
    '%#TerminalsWinbarFill#',
    '%=',
    add_button(),
  }, '')
end

---@param winid integer
---@return TerminalsWinbarLayoutEntry[]
function M.layout_for_win(winid)
  return M.layouts[winid] or {}
end

---@param winid integer
---@param col integer
---@return integer?
function M.target_index_for_position(winid, col)
  local layout = M.layout_for_win(winid)
  if #layout == 0 then
    return nil
  end

  for _, entry in ipairs(layout) do
    if col < entry.start_col then
      return entry.index
    end
    if col >= entry.start_col and col <= entry.end_col then
      local midpoint = math.floor((entry.start_col + entry.end_col) / 2)
      if col <= midpoint then
        return entry.index
      end
      return entry.index + 1
    end
  end

  local last = layout[#layout]
  if col > last.end_col then
    return #layout + 1
  end
  return 1
end

---@param winid integer
function M.refresh_window(winid)
  if not vim.api.nvim_win_is_valid(winid) then
    return
  end

  local tabpage = vim.api.nvim_win_get_tabpage(winid)
  if not state.is_terminal_window(winid, tabpage) or #state.list(tabpage) == 0 then
    vim.wo[winid].winbar = ''
    return
  end

  vim.wo[winid].winbar = WINBAR_EXPR
end

---@param terminal_id integer
---@param tabpage? integer
function M.refresh_terminal_windows(terminal_id, tabpage)
  state.prune()
  for _, winid in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_is_valid(winid) then
      local current_tabpage = vim.api.nvim_win_get_tabpage(winid)
      if (not tabpage or current_tabpage == tabpage) and state.is_terminal_window(winid, current_tabpage) then
        local current = state.window_terminal(winid, current_tabpage)
        if current and current.id == terminal_id then
          M.refresh_window(winid)
        end
      end
    end
  end
  pcall(vim.cmd, 'redrawstatus')
end

function M.refresh_all()
  require('terminals.terminal').prune_invalid_buffers()
  state.prune()
  for _, winid in ipairs(vim.api.nvim_list_wins()) do
    M.refresh_window(winid)
  end
  pcall(vim.cmd, 'redrawstatus')
end

return M
