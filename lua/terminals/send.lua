local state = require('terminals.state')

local M = {}

---@param opts? TerminalsSendOpts
---@return TerminalsTerminal?
local function target_terminal(opts)
  opts = opts or {}
  if opts.id then
    return state.find_terminal(opts.id, opts.tabpage)
  end
  return require('terminals.terminal').current_or_active(opts.tabpage)
end

---@param terminal TerminalsTerminal?
---@param payload string
---@return boolean
local function send_payload(terminal, payload)
  if not terminal or not terminal.alive or not terminal.job_id or terminal.job_id <= 0 then
    return false
  end
  local ok, written = pcall(vim.fn.chansend, terminal.job_id, payload)
  return ok and written > 0
end

---@param text string|string[]
---@param opts? TerminalsSendOpts
---@return boolean
function M.send(text, opts)
  opts = opts or {}
  local terminal = target_terminal(opts)
  local payload = text
  if type(payload) == 'table' then
    payload = table.concat(payload, '\n')
  end
  if type(payload) ~= 'string' or payload == '' then
    return false
  end
  if opts.newline ~= false and not payload:match('\n$') then
    payload = payload .. '\n'
  end

  return send_payload(terminal, payload)
end

---@param opts? TerminalsSendOpts
---@return boolean
function M.send_current_line(opts)
  return M.send(vim.api.nvim_get_current_line(), opts)
end

---@param payload string
---@param opts? TerminalsSendOpts
---@return boolean
local function send_as_bracketed_paste(payload, opts)
  opts = opts or {}
  if payload == '' then
    return false
  end

  local terminal = target_terminal(opts)
  if not send_payload(terminal, '\27[200~' .. payload .. '\27[201~') then
    return false
  end
  vim.defer_fn(function()
    send_payload(terminal, '\r')
  end, opts.submit_delay_ms or 20)
  return true
end

---@param opts? TerminalsSendOpts
---@return boolean
function M.send_current_line_as_bracketed_paste(opts)
  return send_as_bracketed_paste(vim.api.nvim_get_current_line(), opts)
end

---@param start_line? integer
---@param end_line? integer
---@param opts? TerminalsSendOpts
---@return boolean
function M.send_range(start_line, end_line, opts)
  if not start_line or not end_line then
    return false
  end
  local lines = vim.api.nvim_buf_get_lines(0, start_line - 1, end_line, false)
  if #lines == 0 then
    return false
  end
  return M.send(lines, opts)
end

---@return string[]?
local function visual_selection_lines()
  local mode = vim.fn.mode()
  local start_pos, end_pos
  if mode == 'v' or mode == 'V' or mode == '\22' then
    start_pos = vim.fn.getpos('v')
    end_pos = vim.fn.getpos('.')
  else
    mode = vim.fn.visualmode()
    start_pos = vim.fn.getpos("'<")
    end_pos = vim.fn.getpos("'>")
  end
  if mode == '' or start_pos[2] == 0 or end_pos[2] == 0 then
    return nil
  end
  return vim.fn.getregion(start_pos, end_pos, { type = mode })
end

---@param opts? TerminalsSendOpts
---@return boolean
function M.send_visual_selection(opts)
  local lines = visual_selection_lines()
  if not lines or #lines == 0 then
    return false
  end

  return M.send(lines, opts)
end

---@param opts? TerminalsSendOpts
---@return boolean
function M.send_visual_selection_as_bracketed_paste(opts)
  opts = opts or {}
  local lines = visual_selection_lines()
  if not lines or #lines == 0 then
    return false
  end

  local payload = table.concat(lines, '\n')
  if payload == '' then
    return false
  end

  return send_as_bracketed_paste(payload, opts)
end

return M
