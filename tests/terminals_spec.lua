local all_commands = {
  'TerminalNew',
  'TerminalOpen',
  'TerminalToggle',
  'TerminalCloseWindow',
  'TerminalSplit',
  'TerminalVSplit',
  'TerminalSetPosition',
  'TerminalNext',
  'TerminalPrev',
  'TerminalClose',
  'TerminalPicker',
  'TerminalRename',
  'TerminalMoveLeft',
  'TerminalMoveRight',
  'TerminalSendLine',
  'TerminalSendSelection',
}

local stub = require('luassert.stub')
local visualmode_stub = nil
local chansend_stub = nil
local ui_select_stub = nil
local getmousepos_stub = nil
local screenpos_stub = nil
local getcmdtype_stub = nil
local getcmdline_stub = nil
local line_stub = nil
local telescope_modules = {}
local snacks_modules = {}

local function clear_modules()
  for name in pairs(package.loaded) do
    if name:match('^terminals') then
      package.loaded[name] = nil
    end
  end
  for name in pairs(telescope_modules) do
    package.loaded[name] = nil
  end
  telescope_modules = {}
  for name in pairs(snacks_modules) do
    package.loaded[name] = nil
  end
  snacks_modules = {}
  _G.Snacks = nil
end

local function clear_commands()
  for _, name in ipairs(all_commands) do
    pcall(vim.api.nvim_del_user_command, name)
  end
end

local function reset_editor()
  vim.cmd('silent! stopinsert')
  pcall(vim.api.nvim_del_augroup_by_name, 'TerminalsNvim')
  clear_commands()
  clear_modules()
  _G.TerminalsWinbarClick = nil
  _G.TerminalsWinbarAdd = nil
  vim.g.statusline_winid = nil

  while #vim.api.nvim_list_tabpages() > 1 do
    vim.cmd('silent! tabclose!')
  end

  pcall(vim.cmd, 'silent! only!')

  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(bufnr) and vim.bo[bufnr].buflisted == false then
      pcall(vim.api.nvim_buf_delete, bufnr, { force = true })
    end
  end

  local listed = vim.fn.getbufinfo({ buflisted = 1 })
  for _, item in ipairs(listed) do
    if vim.api.nvim_buf_is_valid(item.bufnr) and item.bufnr ~= vim.api.nvim_get_current_buf() then
      pcall(vim.api.nvim_buf_delete, item.bufnr, { force = true })
    end
  end

  pcall(vim.cmd, 'new')
end

local function setup(opts)
  reset_editor()
  require('terminals').setup(vim.tbl_deep_extend('force', {
    auto_close_on_exit = false,
    focus_terminal_on_open = true,
    start_in_insert = false,
    terminal_position = 'bottom',
    commands = all_commands,
  }, opts or {}))
end

local function create_titles(...)
  local terminal = require('terminals.terminal')
  local ids = {}
  for _, title in ipairs({ ... }) do
    ids[#ids + 1] = terminal.create({ title = title }).id
  end
  return ids
end

local function titles()
  local state = require('terminals.state')
  local result = {}
  for _, term in ipairs(state.list()) do
    result[#result + 1] = term.title
  end
  return result
end

local function wait_for(predicate, timeout)
  local ok = vim.wait(timeout or 1000, predicate, 20)
  assert.is_true(ok)
end

local function terminal_lines(bufnr)
  return vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
end

describe('terminals.nvim', function()
  before_each(function()
    setup()
  end)

  after_each(function()
    if visualmode_stub then
      visualmode_stub:revert()
      visualmode_stub = nil
    end
    if chansend_stub then
      chansend_stub:revert()
      chansend_stub = nil
    end
    if ui_select_stub then
      ui_select_stub:revert()
      ui_select_stub = nil
    end
    if getmousepos_stub then
      getmousepos_stub:revert()
      getmousepos_stub = nil
    end
    if getcmdtype_stub then
      getcmdtype_stub:revert()
      getcmdtype_stub = nil
    end
    if getcmdline_stub then
      getcmdline_stub:revert()
      getcmdline_stub = nil
    end
    if line_stub then
      line_stub:revert()
      line_stub = nil
    end
    if screenpos_stub then
      screenpos_stub:revert()
      screenpos_stub = nil
    end
  end)

  it('keeps terminal groups isolated across projects', function()
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')

    local first_tab = vim.api.nvim_get_current_tabpage()
    local dir1 = vim.fn.tempname()
    vim.fn.mkdir(dir1, 'p')
    vim.cmd('tcd ' .. dir1)
    terminal.create({ title = 'one' })

    vim.cmd('tabnew')
    local second_tab = vim.api.nvim_get_current_tabpage()
    local dir2 = vim.fn.tempname()
    vim.fn.mkdir(dir2, 'p')
    vim.cmd('tcd ' .. dir2)
    terminal.create({ title = 'two' })

    assert.are.same(1, #state.list(first_tab))
    assert.are.same(1, #state.list(second_tab))
    assert.are.same('one', state.list(first_tab)[1].title)
    assert.are.same('two', state.list(second_tab)[1].title)
  end)

  it('keeps tab-local terminal position policies isolated per tabpage', function()
    local terminals = require('terminals')
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')

    local first_tab = vim.api.nvim_get_current_tabpage()
    local dir1 = vim.fn.tempname()
    vim.fn.mkdir(dir1, 'p')
    vim.cmd('tcd ' .. dir1)
    terminal.create({ title = 'one' })
    local first_win = state.terminal_window(first_tab)

    vim.cmd('tabnew')
    local second_tab = vim.api.nvim_get_current_tabpage()
    local dir2 = vim.fn.tempname()
    vim.fn.mkdir(dir2, 'p')
    vim.cmd('tcd ' .. dir2)
    terminals.set_tab_policy({
      terminal_position = 'float',
      float = {
        width = 30,
        height = 8,
      },
    }, second_tab)
    terminal.create({ title = 'two' })
    local second_win = state.terminal_window(second_tab)

    assert.are.same('', vim.api.nvim_win_get_config(first_win).relative)
    assert.are.same('editor', vim.api.nvim_win_get_config(second_win).relative)
    assert.are.same('bottom', terminals.get_tab_policy(first_tab).terminal_position or 'bottom')
    assert.are.same('float', terminals.get_tab_policy(second_tab).terminal_position)
  end)

  it('shares shells and keeps windows and policies local to each tab in a project', function()
    local terminals = require('terminals')
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')
    local first_tab = vim.api.nvim_get_current_tabpage()
    local first = terminal.create()
    local first_win = state.terminal_window(first_tab)

    vim.cmd.tabnew()
    local second_tab = vim.api.nvim_get_current_tabpage()
    vim.cmd.TerminalToggle()
    local second_win = state.terminal_window(second_tab)

    assert.are_not.same(first_win, second_win)
    assert.are.same(first.bufnr, vim.api.nvim_win_get_buf(second_win))
    assert.are.same(first.bufnr, vim.api.nvim_win_get_buf(first_win))
    terminals.set_tab_policy({ terminal_position = 'float' }, second_tab)
    assert.are.same({}, terminals.get_tab_policy(first_tab))
    assert.are.same('editor', vim.api.nvim_win_get_config(state.terminal_window(second_tab)).relative)
    assert.is_true(vim.api.nvim_win_is_valid(first_win))

    assert.is_true(terminal.close(first.id))
    local replacement = state.active(first_tab)
    assert.are_not.same(first.id, replacement.id)
    assert.are.same(replacement.bufnr, vim.api.nvim_win_get_buf(first_win))
    assert.are.same(replacement.bufnr, vim.api.nvim_win_get_buf(state.terminal_window(second_tab)))
  end)

  it('hides a previous project shell on directory change and opens the correct shell on the first toggle', function()
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')
    local a, b = vim.fn.tempname(), vim.fn.tempname()
    vim.fn.mkdir(a, 'p')
    vim.fn.mkdir(b, 'p')
    vim.cmd.tcd(a)
    local tab = vim.api.nvim_get_current_tabpage()
    local original = terminal.create()

    vim.cmd.tabnew()
    vim.cmd.tcd(b)
    local other = terminal.create()
    vim.api.nvim_set_current_tabpage(tab)
    vim.cmd.tcd(b)

    assert.is_nil(state.terminal_window())
    assert.are.same({}, vim.fn.win_findbuf(original.bufnr))
    vim.cmd.TerminalToggle()
    assert.are.same(other.bufnr, vim.api.nvim_win_get_buf(state.terminal_window()))
    assert.are.same(other.id, terminal.current_or_active().id)

    vim.cmd.tcd(a)
    assert.is_nil(state.terminal_window())
    vim.cmd.TerminalToggle()
    assert.are.same(original.bufnr, vim.api.nvim_win_get_buf(state.terminal_window()))
    assert.are.same(-1, vim.fn.jobwait({ original.job_id }, 0)[1])
  end)

  it('keeps the original terminal view after a failed spawn', function()
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')
    local original = terminal.create()
    local winid = vim.api.nvim_get_current_win()

    assert.has_error(function()
      terminal.create({ cwd = vim.fn.tempname() })
    end)

    assert.are.same(winid, vim.api.nvim_get_current_win())
    assert.are.same(original.bufnr, vim.api.nvim_win_get_buf(winid))
    assert.are.same(original, state.active())
    assert.are.same(-1, vim.fn.jobwait({ original.job_id }, 0)[1])
  end)

  it('preserves editor focus when creating a split or floating terminal without focusing it', function()
    setup({ focus_terminal_on_open = false, start_in_insert = true })
    local state = require('terminals.state')
    local winid = vim.api.nvim_get_current_win()

    vim.cmd.TerminalNew()
    assert.are.same(winid, vim.api.nvim_get_current_win())
    assert.is_not_nil(state.terminal_window())
    vim.cmd.TerminalToggle()
    vim.cmd.TerminalSetPosition('float')
    vim.cmd.TerminalNew()

    assert.are.same(winid, vim.api.nvim_get_current_win())
    assert.are.same('editor', vim.api.nvim_win_get_config(state.terminal_window()).relative)
  end)

  it('rejects an unknown position without changing the terminal layout', function()
    vim.cmd.TerminalSetPosition('top')
    vim.cmd.TerminalNew()
    local state = require('terminals.state')
    local winid = state.terminal_window()

    assert.has_error(function()
      vim.cmd.TerminalSetPosition('typo')
    end)
    assert.are.same('top', state.tab_policy().terminal_position)
    assert.are.same(winid, state.terminal_window())
  end)

  it('toggles the dedicated window without killing the terminal buffer', function()
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')

    terminal.create({ title = 'one' })
    local active = state.active()
    local bufnr = active.bufnr

    terminal.toggle()
    assert.is_nil(state.terminal_window())
    assert.is_true(vim.api.nvim_buf_is_valid(bufnr))

    terminal.toggle()
    assert.is_not_nil(state.terminal_window())
    assert.are.same(bufnr, state.active().bufnr)
  end)

  it('reopens the current tab terminal window when the tab policy changes', function()
    local terminals = require('terminals')
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')

    terminal.create({ title = 'one' })
    local previous_win = state.terminal_window()

    terminals.set_tab_policy({
      terminal_position = 'left',
      terminal_width = 24,
    })

    local winid = state.terminal_window()
    assert.are_not.same(previous_win, winid)
    assert.are.same(24, vim.api.nvim_win_get_width(winid))
  end)

  it('keeps the resized terminal height after toggle', function()
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')

    terminal.create({ title = 'one' })
    local winid = state.terminal_window()

    vim.api.nvim_set_current_win(winid)
    vim.cmd('resize 9')
    vim.cmd('doautocmd <nomodeline> WinResized')

    terminal.toggle()
    terminal.toggle()

    wait_for(function()
      return state.terminal_window() ~= nil
    end)
    assert.are.same(9, vim.api.nvim_win_get_height(state.terminal_window()))
  end)

  it('keeps the resized terminal width after toggle', function()
    local terminals = require('terminals')
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')

    terminal.create({ title = 'one' })
    terminals.set_tab_policy({
      terminal_position = 'left',
      terminal_width = 24,
    })

    local winid = state.terminal_window()
    vim.api.nvim_set_current_win(winid)
    vim.cmd('vertical resize 31')
    vim.cmd('doautocmd <nomodeline> WinResized')

    terminal.toggle()
    terminal.toggle()

    assert.are.same(31, vim.api.nvim_win_get_width(state.terminal_window()))
  end)

  it('keeps the terminal cursor at the prompt after split toggle', function()
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')

    local term = terminal.create({ cmd = 'printf "alpha\\nbeta\\nprompt> "; cat', title = 'one' })
    wait_for(function()
      return table.concat(vim.api.nvim_buf_get_lines(term.bufnr, 0, -1, false), '\n'):match('prompt> ') ~= nil
    end)

    terminal.open_split()
    terminal.toggle()
    terminal.toggle()

    local winid = state.terminal_window()
    local cursor = vim.api.nvim_win_get_cursor(winid)
    local line = vim.api.nvim_buf_get_lines(term.bufnr, cursor[1] - 1, cursor[1], false)[1] or ''
    assert.are.same('prompt> ', line)
    assert.are.same(#line - 1, cursor[2])
  end)

  it('supports ratio-based terminal height and width', function()
    local terminals = require('terminals')
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')

    local editor_height = vim.o.lines - vim.o.cmdheight
    local editor_width = vim.o.columns

    terminals.set_tab_policy({
      terminal_position = 'bottom',
      terminal_height = 0.4,
    })
    terminal.create({ title = 'ratio-h' })
    local winid_h = state.terminal_window()
    assert.are.same(math.floor(editor_height * 0.4), vim.api.nvim_win_get_height(winid_h))

    terminals.set_tab_policy({
      terminal_position = 'left',
      terminal_width = 0.2,
    })
    terminal.create({ title = 'ratio-w' })
    local winid_w = state.terminal_window()
    assert.are.same(math.floor(editor_width * 0.2), vim.api.nvim_win_get_width(winid_w))
  end)

  it('starts a job with the width of its managed split', function()
    if vim.fn.executable('stty') ~= 1 then
      return
    end

    setup({ terminal_position = 'left', terminal_width = 25 })
    local terminal = require('terminals.terminal').create({ cmd = 'stty size' })
    wait_for(function()
      return not terminal.alive
    end)

    assert.are.same('25', terminal_lines(terminal.bufnr)[1]:match('^%d+%s+(%d+)$'))
  end)

  it('marks the dedicated terminal window as winfixbuf', function()
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')

    terminal.create({ title = 'one' })

    assert.is_true(vim.wo[state.terminal_window()].winfixbuf)
  end)

  it('opens a file under the cursor from a terminal in a regular window', function()
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')
    local cwd = vim.fn.tempname()
    local filename = 'under_cursor.txt'
    local path = cwd .. '/' .. filename
    vim.fn.mkdir(cwd, 'p')
    vim.fn.writefile({ 'opened' }, path)

    local current = terminal.create({ cwd = cwd, cmd = 'printf "' .. filename .. '\\n"', title = 'one' })
    wait_for(function()
      return terminal_lines(current.bufnr)[1] == filename
    end)
    vim.api.nvim_win_set_cursor(state.terminal_window(), { 1, 0 })

    assert.is_true(terminal.open_file_under_cursor())
    assert.are.same(vim.fn.fnamemodify(path, ':p'), vim.fn.expand('%:p'))
    assert.are.same(current.bufnr, vim.api.nvim_win_get_buf(state.terminal_window()))
  end)

  it('keeps regular buffers out of the dedicated terminal window', function()
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')

    terminal.create({ title = 'one' })
    local terminal_buf = state.active().bufnr
    local windows_before = #vim.api.nvim_tabpage_list_wins(0)

    vim.api.nvim_set_current_win(state.terminal_window())
    local ok = pcall(vim.cmd, 'new')

    assert.is_true(ok)
    assert.are.same(windows_before + 1, #vim.api.nvim_tabpage_list_wins(0))
    assert.are.same(terminal_buf, vim.api.nvim_win_get_buf(state.terminal_window()))
  end)

  it('creates a managed terminal split only through TerminalSplit', function()
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')

    terminal.create({ title = 'one' })
    local winid = state.terminal_window()
    local windows_before = #vim.api.nvim_tabpage_list_wins(0)

    vim.cmd('TerminalSplit')

    assert.are.same(windows_before + 1, #vim.api.nvim_tabpage_list_wins(0))
    assert.are.same(winid, state.terminal_window())
    assert.are.same(2, #state.terminal_windows())
  end)

  it('splits from the current terminal window', function()
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')

    terminal.create({ title = 'one' })
    local root = state.terminal_window()

    vim.api.nvim_set_current_win(root)
    vim.cmd('TerminalSplit')
    local first_split = vim.api.nvim_get_current_win()

    vim.api.nvim_set_current_win(first_split)
    vim.cmd('TerminalVSplit')
    local second_split = vim.api.nvim_get_current_win()

    local first_col = vim.fn.win_screenpos(first_split)[2]
    local second_col = vim.fn.win_screenpos(second_split)[2]

    assert.is_true(second_col > first_col)
    assert.are_not.same(root, second_split)
  end)

  it('supports independent terminals per managed split', function()
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')

    local ids = create_titles('one', 'two', 'three')
    terminal.show(ids[1], { winid = state.terminal_window() })
    vim.cmd('TerminalVSplit')
    local right = vim.api.nvim_get_current_win()
    local left = state.terminal_window()

    terminal.show(ids[2], { winid = left })
    terminal.show(ids[3], { winid = right })

    assert.are.same(ids[2], state.window_terminal(left).id)
    assert.are.same(ids[3], state.window_terminal(right).id)
    assert.are.same(state.find_terminal(ids[2]).bufnr, vim.api.nvim_win_get_buf(left))
    assert.are.same(state.find_terminal(ids[3]).bufnr, vim.api.nvim_win_get_buf(right))
  end)

  it('renders winbar tabs for the target managed split', function()
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')
    local winbar = require('terminals.ui.winbar')

    local ids = create_titles('one', 'two')
    terminal.show(ids[1], { winid = state.terminal_window() })
    vim.cmd('TerminalVSplit')
    local right = vim.api.nvim_get_current_win()
    local left = state.terminal_window()

    terminal.show(ids[1], { winid = left })
    terminal.show(ids[2], { winid = right })
    vim.api.nvim_set_current_win(right)

    vim.g.statusline_winid = left
    winbar.render()
    vim.g.statusline_winid = nil

    assert.are.same(ids[1], winbar.layout_for_win(left)[1].id)
    assert.are.same("%!v:lua.require'terminals.ui.winbar'.render()", vim.wo[left].winbar)
    assert.are.same("%!v:lua.require'terminals.ui.winbar'.render()", vim.wo[right].winbar)
  end)

  it('restores a missing winbar on managed split enter', function()
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')

    local ids = create_titles('one', 'two')
    terminal.show(ids[1], { winid = state.terminal_window() })
    vim.cmd('TerminalVSplit')
    local right = vim.api.nvim_get_current_win()
    local left = state.terminal_window()

    vim.wo[left].winbar = ''
    vim.api.nvim_set_current_win(left)
    vim.api.nvim_exec_autocmds('WinEnter', {})

    assert.are.same("%!v:lua.require'terminals.ui.winbar'.render()", vim.wo[left].winbar)
    assert.are.same("%!v:lua.require'terminals.ui.winbar'.render()", vim.wo[right].winbar)
  end)

  it('does not auto-register a regular window that shows a terminal buffer', function()
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')

    terminal.create({ title = 'one' })
    local managed_before = vim.deepcopy(state.terminal_windows())
    local bufnr = state.active().bufnr

    vim.cmd('new')
    vim.cmd('buffer ' .. bufnr)

    assert.are.same(managed_before, state.terminal_windows())
    assert.is_false(state.is_terminal_window(vim.api.nvim_get_current_win()))
  end)

  it('cycles only the current managed split', function()
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')

    local ids = create_titles('one', 'two', 'three')
    terminal.show(ids[1], { winid = state.terminal_window() })
    vim.cmd('TerminalVSplit')
    local right = vim.api.nvim_get_current_win()
    local left = state.terminal_window()

    terminal.show(ids[1], { winid = left })
    terminal.show(ids[2], { winid = right })

    vim.api.nvim_set_current_win(right)
    terminal.cycle(1)

    assert.are.same(ids[1], state.window_terminal(left).id)
    assert.are.same(ids[3], state.window_terminal(right).id)
  end)

  it('creates a managed split from a terminal window via TerminalSplit', function()
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')

    terminal.create({ title = 'one' })
    local windows_before = #vim.api.nvim_tabpage_list_wins(0)

    vim.api.nvim_set_current_win(state.terminal_window())
    vim.cmd('TerminalSplit')
    wait_for(function()
      return #vim.api.nvim_tabpage_list_wins(0) == windows_before + 1
    end)

    assert.are.same(2, #state.terminal_windows())
  end)

  it('registers a ctrl-w split from a managed terminal window', function()
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')

    terminal.create({ title = 'one' })
    local root = state.terminal_window()
    local windows_before = #vim.api.nvim_tabpage_list_wins(0)

    vim.api.nvim_set_current_win(root)
    vim.cmd('wincmd v')
    local split = vim.api.nvim_get_current_win()
    wait_for(function()
      return #state.terminal_windows() == 2
    end)

    assert.are.same(windows_before + 1, #vim.api.nvim_tabpage_list_wins(0))
    assert.are.same(state.active().bufnr, vim.api.nvim_win_get_buf(split))
    assert.is_true(state.is_terminal_window(split))
    assert.are.same("%!v:lua.require'terminals.ui.winbar'.render()", vim.wo[split].winbar)
  end)

  it('closes only the current managed terminal window', function()
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')

    terminal.create({ title = 'one' })
    local bufnr = state.active().bufnr
    vim.cmd('TerminalSplit')
    local windows_before = #vim.api.nvim_tabpage_list_wins(0)
    local managed = state.terminal_windows()

    vim.api.nvim_set_current_win(managed[#managed])
    terminal.close_window()

    assert.are.same(windows_before - 1, #vim.api.nvim_tabpage_list_wins(0))
    assert.are.same(1, #state.terminal_windows())
    assert.is_true(vim.api.nvim_buf_is_valid(bufnr))
  end)

  it('rewrites terminal-window commands to managed window commands', function()
    local terminals = require('terminals')
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')

    terminal.create({ title = 'one' })
    vim.api.nvim_set_current_win(state.terminal_window())

    getcmdtype_stub = stub(vim.fn, 'getcmdtype')
    getcmdtype_stub.returns(':')
    getcmdline_stub = stub(vim.fn, 'getcmdline')
    getcmdline_stub.returns('split')

    assert.are.same('TerminalSplit', terminals.command_abbrev('split'))
    getcmdline_stub:revert()
    getcmdline_stub = stub(vim.fn, 'getcmdline')
    getcmdline_stub.returns('vsplit')
    assert.are.same('TerminalVSplit', terminals.command_abbrev('vsplit'))
    getcmdline_stub:revert()
    getcmdline_stub = stub(vim.fn, 'getcmdline')
    getcmdline_stub.returns('q')
    assert.are.same('TerminalCloseWindow', terminals.command_abbrev('q'))
  end)

  it('keeps split commands unchanged outside terminal windows', function()
    local terminals = require('terminals')

    vim.cmd('new')
    getcmdtype_stub = stub(vim.fn, 'getcmdtype')
    getcmdtype_stub.returns(':')
    getcmdline_stub = stub(vim.fn, 'getcmdline')
    getcmdline_stub.returns('split')

    assert.are.same('split', terminals.command_abbrev('split'))
  end)

  it('creates a fresh terminal when closing the last one', function()
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')

    terminal.create({ title = 'solo' })
    local previous = state.active()
    local winid = state.terminal_window()

    terminal.close(previous.id)

    assert.are.same(1, #state.list())
    assert.is_not_nil(state.active())
    assert.are_not.same(previous.bufnr, state.active().bufnr)
    assert.are.same(winid, state.terminal_window())
  end)

  it('keeps another terminal active when closing one with siblings', function()
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')

    create_titles('one', 'two', 'three')
    local previous = state.active()

    terminal.close(previous.id)

    assert.are.same(2, #state.list())
    assert.is_not_nil(state.active())
    assert.are_not.same(previous.id, state.active().id)
  end)

  it('keeps the managed window open when closing the current terminal via the close handler', function()
    local terminals = require('terminals')
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')

    local ids = create_titles('one', 'two')
    terminal.show(ids[1])
    local winid = state.terminal_window()
    local previous_bufnr = vim.api.nvim_win_get_buf(winid)

    vim.api.nvim_set_current_win(winid)
    vim.cmd('TerminalClose')

    assert.is_true(vim.api.nvim_win_is_valid(winid))
    assert.are.same(winid, state.terminal_window())
    assert.are.same(1, #state.list())
    assert.are.same(ids[2], state.active().id)
    assert.are.same(state.active().bufnr, vim.api.nvim_win_get_buf(winid))
    assert.are_not.same(previous_bufnr, vim.api.nvim_win_get_buf(winid))
  end)

  it('creates a fresh terminal when deleting the last exited terminal buffer', function()
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')

    local previous = terminal.create({ cmd = 'printf "done\\n"', title = 'solo' })

    wait_for(function()
      return previous.alive == false
    end)
    vim.api.nvim_buf_delete(previous.bufnr, { force = true })

    wait_for(function()
      local active = state.active()
      local current_winid = state.terminal_window()
      return current_winid ~= nil
        and vim.api.nvim_win_is_valid(current_winid)
        and state.is_terminal_window(current_winid)
        and #state.list() == 1
        and active ~= nil
        and active.bufnr ~= previous.bufnr
        and vim.api.nvim_win_get_buf(current_winid) == active.bufnr
    end)

    local current_winid = state.terminal_window()
    assert.is_true(vim.api.nvim_win_is_valid(current_winid))
    assert.is_true(state.is_terminal_window(current_winid))
    assert.are.same(1, #state.list())
    assert.is_not_nil(state.active())
    assert.are_not.same(previous.bufnr, state.active().bufnr)
    assert.are.same(state.active().bufnr, vim.api.nvim_win_get_buf(current_winid))
  end)

  it('preserves exited terminal output when Enter is pressed after the shell exits', function()
    local root = vim.fn.fnamemodify(vim.api.nvim_get_runtime_file('lua/terminals/init.lua', false)[1], ':h:h:h')
    local channel = vim.fn.jobstart({ vim.v.progpath, '--embed', '--headless', '--clean', '-u', 'NONE' }, { rpc = true })
    local function remote(code)
      return vim.fn.rpcrequest(channel, 'nvim_exec_lua', code, { root })
    end

    local ok, err = pcall(function()
      remote([[
        vim.opt.rtp:prepend(...)
        require('terminals').setup({ auto_close_on_exit = false })
        _G.exited_terminal = require('terminals.terminal').create()
      ]])
      wait_for(function()
        return remote('return vim.api.nvim_get_mode().mode == "t"')
      end)
      vim.fn.rpcrequest(channel, 'nvim_input', [[printf "done\n"; exit 7<CR>]])
      wait_for(function()
        return remote('return not _G.exited_terminal.alive and vim.api.nvim_get_mode().mode == "nt"')
      end)
      vim.fn.rpcrequest(channel, 'nvim_input', '<CR>')
      -- A second input is queued behind Enter. Confirm it actually ran.
      vim.fn.rpcrequest(channel, 'nvim_input', ':let g:entered_after_exit = 1<CR>')
      wait_for(function()
        return remote('return vim.g.entered_after_exit == 1')
      end)
      assert.is_true(remote([[
        local previous = _G.exited_terminal
        local winid = require('terminals.state').terminal_window()
        return winid ~= nil and vim.api.nvim_win_get_buf(winid) == previous.bufnr
          and table.concat(vim.api.nvim_buf_get_lines(previous.bufnr, 0, -1, false), '\n'):find('done', 1, true) ~= nil
      ]]))
    end)
    vim.fn.jobstop(channel)
    assert(ok, err)
  end)

  it('does not stop other terminal jobs when quitting a regular tab', function()
    local terminal = require('terminals.terminal')
    local original = terminal.create()
    local first_tab = vim.api.nvim_get_current_tabpage()
    vim.cmd.tabnew()
    vim.cmd.quit()

    assert.are.same(first_tab, vim.api.nvim_get_current_tabpage())
    assert.are.same(-1, vim.fn.jobwait({ original.job_id }, 0)[1])
    assert.is_true(original.alive)
  end)

  it('replaces a finished background terminal without changing the current editor window', function()
    setup({ auto_close_on_exit = true, start_in_insert = true })
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')
    local first_tab = vim.api.nvim_get_current_tabpage()
    local original = terminal.create()
    local first_win = state.terminal_window(first_tab)
    vim.cmd.stopinsert()
    vim.cmd.tabnew()
    local current_win = vim.api.nvim_get_current_win()

    assert.is_true(terminal.send('exit 7', { id = original.id, tabpage = first_tab }))
    wait_for(function()
      local replacement = state.active(first_tab)
      return replacement ~= nil and replacement.id ~= original.id
    end)
    assert.are.same(current_win, vim.api.nvim_get_current_win())
    assert.are.same(state.active(first_tab).bufnr, vim.api.nvim_win_get_buf(first_win))
  end)

  it('removes an exited shell even if none of its project tabs are open', function()
    setup({ auto_close_on_exit = true })
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')
    local a, b = vim.fn.tempname(), vim.fn.tempname()
    vim.fn.mkdir(a, 'p')
    vim.fn.mkdir(b, 'p')
    vim.cmd.tcd(a)
    local tab = vim.api.nvim_get_current_tabpage()
    local original = terminal.create()

    vim.cmd.tabnew()
    vim.cmd.tcd(b)
    vim.cmd.tabclose(tostring(vim.api.nvim_tabpage_get_number(tab)))
    assert.is_true(vim.fn.chansend(original.job_id, 'exit 7\n') > 0)
    wait_for(function()
      return not vim.api.nvim_buf_is_valid(original.bufnr)
    end)

    vim.cmd.tcd(a)
    assert.are.same({}, state.list())
    vim.cmd.TerminalToggle()
    assert.are_not.same(original.id, state.active().id)
    assert.is_true(state.active().alive)
  end)

  it('keeps failed replacement output and stops rapid automatic restarts', function()
    setup({ auto_close_on_exit = true, shell = vim.fn.tempname() })
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')
    local original = terminal.create()
    wait_for(function()
      local active = state.active()
      return active and active.id ~= original.id and not active.alive
    end)

    local replacement = state.active()
    vim.wait(150, function()
      return state.active().id ~= replacement.id
    end)
    assert.are.same(replacement.id, state.active().id)
    assert.are.same(replacement.bufnr, vim.api.nvim_win_get_buf(state.terminal_window()))
  end)

  it('switches to a sibling terminal when deleting the shown exited terminal buffer', function()
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')

    local first = terminal.create({ cmd = 'printf "done\\n"', title = 'one' })
    wait_for(function()
      return first.alive == false
    end)

    local second = terminal.create({ title = 'two' })
    local ids = { first.id, second.id }
    terminal.show(ids[1])
    local previous = state.window_terminal(state.terminal_window())

    vim.api.nvim_buf_delete(previous.bufnr, { force = true })

    wait_for(function()
      local active = state.active()
      local current_winid = state.terminal_window()
      return current_winid ~= nil
        and vim.api.nvim_win_is_valid(current_winid)
        and state.is_terminal_window(current_winid)
        and #state.list() == 1
        and active ~= nil
        and active.id == ids[2]
        and vim.api.nvim_win_get_buf(current_winid) == active.bufnr
    end)

    local current_winid = state.terminal_window()
    assert.is_true(vim.api.nvim_win_is_valid(current_winid))
    assert.is_true(state.is_terminal_window(current_winid))
    assert.are.same(1, #state.list())
    assert.are.same(ids[2], state.active().id)
    assert.are.same(state.active().bufnr, vim.api.nvim_win_get_buf(current_winid))
  end)

  it('renders the plugin winbar only in the dedicated terminal window', function()
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')

    terminal.create({ title = 'one' })
    vim.cmd('vsplit')
    require('terminals.ui.winbar').refresh_all()

    local dedicated = state.terminal_window()
    local other = nil
    for _, winid in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      if winid ~= dedicated then
        other = winid
        break
      end
    end

    assert.is_not_nil(dedicated)
    assert.is_not_nil(other)
    assert.is_true(vim.wo[dedicated].winbar ~= '')
    assert.are.same('', vim.wo[other].winbar)
  end)

  it('moves the active terminal right', function()
    local terminal = require('terminals.terminal')

    local ids = create_titles('one', 'two', 'three')
    terminal.show(ids[2])
    vim.cmd('TerminalMoveRight')

    assert.are.same({ 'one', 'three', 'two' }, titles())
  end)

  it('moves the active terminal left', function()
    local terminal = require('terminals.terminal')

    local ids = create_titles('one', 'two', 'three')
    terminal.show(ids[2])
    vim.cmd('TerminalMoveLeft')

    assert.are.same({ 'two', 'one', 'three' }, titles())
  end)

  it('cycles to the next terminal', function()
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')

    local ids = create_titles('one', 'two', 'three')
    terminal.show(ids[1])
    terminal.cycle(1)

    assert.are.same('two', state.active().title)
  end)

  it('cycles terminals with mouse wheel on the winbar', function()
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')

    local ids = create_titles('one', 'two', 'three')
    terminal.show(ids[2])
    local winid = state.terminal_window()
    local text_row = vim.api.nvim_win_get_position(winid)[1] + 2

    getmousepos_stub = stub(vim.fn, 'getmousepos')
    getmousepos_stub.returns({
      screenrow = text_row - 1,
      winid = winid,
    })
    screenpos_stub = stub(vim.fn, 'screenpos')
    screenpos_stub.returns({
      row = text_row,
    })

    assert.are.same('<Ignore>', terminal.handle_scroll_wheel('down'))
    wait_for(function()
      return state.active().title == 'three'
    end)
    assert.are.same('three', state.active().title)

    assert.are.same('<Ignore>', terminal.handle_scroll_wheel('up'))
    wait_for(function()
      return state.active().title == 'two'
    end)
    assert.are.same('two', state.active().title)
  end)

  it('keeps normal wheel scrolling when the mouse is not on the winbar', function()
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')

    local ids = create_titles('one', 'two')
    terminal.show(ids[1])
    local winid = state.terminal_window()
    local text_row = vim.api.nvim_win_get_position(winid)[1] + 2

    getmousepos_stub = stub(vim.fn, 'getmousepos')
    getmousepos_stub.returns({
      screenrow = text_row,
      winid = winid,
    })
    screenpos_stub = stub(vim.fn, 'screenpos')
    screenpos_stub.returns({
      row = text_row,
    })

    assert.are.same('<ScrollWheelDown>', terminal.handle_scroll_wheel('down'))
    assert.are.same('one', state.active().title)
    assert.are.same('<ScrollWheelDown>', terminal.handle_scroll_wheel('down'))
    assert.are.same('one', state.active().title)
  end)

  it('still treats wheel input as winbar scrolling when the buffer is scrolled', function()
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')

    local ids = create_titles('one', 'two', 'three')
    terminal.show(ids[2])
    local winid = state.terminal_window()

    getmousepos_stub = stub(vim.fn, 'getmousepos')
    getmousepos_stub.returns({
      screenrow = 4,
      winid = winid,
    })
    line_stub = stub(vim.fn, 'line')
    line_stub.returns(42)
    screenpos_stub = stub(vim.fn, 'screenpos')
    screenpos_stub.invokes(function(_, lnum)
      if lnum == 1 then
        return { row = 0 }
      end
      return { row = 5 }
    end)

    assert.are.same('<Ignore>', terminal.handle_scroll_wheel('down'))
    wait_for(function()
      return state.active().title == 'three'
    end)
    assert.are.same('three', state.active().title)
  end)

  it('updates the terminal title from OSC title sequences', function()
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')

    terminal.create({ title = 'bash' })
    local active = state.active()

    vim.b[active.bufnr].term_title = 'server console'
    local ok = terminal.handle_term_request(active.bufnr)

    assert.is_true(ok)
    wait_for(function()
      return state.active().title == 'server console'
    end)
    assert.are.same('server console', vim.b[active.bufnr].term_title)
  end)

  it('escapes terminal titles before rendering them in the winbar', function()
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')
    local winbar = require('terminals.ui.winbar')

    terminal.create({ title = 'safe' })
    local active = state.active()

    terminal.rename(active.id, '100% %{danger}\nnext')
    local rendered = winbar.render()

    assert.is_truthy(rendered:find('100%% %%{danger} next', 1, true))

    vim.b[active.bufnr].term_title = 'OSC % title'
    terminal.handle_term_request(active.bufnr)
    wait_for(function()
      return state.active().title == 'OSC % title'
    end)
    rendered = winbar.render()

    assert.is_truthy(rendered:find('OSC %% title', 1, true))
  end)

  it('treats a plain winbar click as selection, not a reorder drag', function()
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')
    local winbar = require('terminals.ui.winbar')

    local ids = create_titles('one', 'two', 'three')
    terminal.show(ids[1])
    local winid = state.terminal_window()
    winbar.render()
    local source = winbar.layout_for_win(winid)[1]

    local mouse = {
      winid = winid,
      wincol = source.start_col + 1,
      screenrow = 1,
      screencol = source.start_col + 1,
    }
    getmousepos_stub = stub(vim.fn, 'getmousepos')
    getmousepos_stub.invokes(function()
      return mouse
    end)

    _G.TerminalsWinbarClick(ids[1], nil, 'l', nil)
    require('terminals.ui.drag').finish()

    assert.are.same({ 'one', 'two', 'three' }, titles())
    assert.are.same('one', state.active().title)
  end)

  it('keeps the managed window open when middle-click closes the shown terminal', function()
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')
    local winbar = require('terminals.ui.winbar')

    local ids = create_titles('one', 'two')
    terminal.show(ids[1])
    local winid = state.terminal_window()
    local previous_bufnr = vim.api.nvim_win_get_buf(winid)

    winbar.render()
    getmousepos_stub = stub(vim.fn, 'getmousepos')
    getmousepos_stub.invokes(function()
      return {
        winid = winid,
        wincol = 2,
        screenrow = 1,
        screencol = 2,
      }
    end)

    _G.TerminalsWinbarClick(ids[1], nil, 'm', nil)

    assert.is_true(vim.api.nvim_win_is_valid(winid))
    assert.are.same(winid, state.terminal_window())
    assert.are.same(1, #state.list())
    assert.are.same(ids[2], state.active().id)
    assert.are.same(state.active().bufnr, vim.api.nvim_win_get_buf(winid))
    assert.are_not.same(previous_bufnr, vim.api.nvim_win_get_buf(winid))
  end)

  it('shows a drop indicator and reorders only after a real drag threshold is crossed', function()
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')
    local drag = require('terminals.ui.drag')
    local winbar = require('terminals.ui.winbar')

    local ids = create_titles('one', 'two', 'three')
    terminal.show(ids[1])
    local winid = state.terminal_window()
    winbar.render()
    local layout = winbar.layout_for_win(winid)

    local mouse = {
      winid = winid,
      wincol = layout[1].start_col + 1,
      screenrow = 1,
      screencol = layout[1].start_col + 1,
    }
    getmousepos_stub = stub(vim.fn, 'getmousepos')
    getmousepos_stub.invokes(function()
      return mouse
    end)

    _G.TerminalsWinbarClick(ids[1], nil, 'l', nil)

    mouse.wincol = layout[1].start_col + 2
    mouse.screencol = layout[1].start_col + 2
    drag.update()
    assert.are.same(nil, state.drag() and state.drag().target_index or nil)
    assert.is_nil(drag.ghost_window())

    mouse.wincol = layout[2].end_col
    mouse.screencol = layout[2].end_col
    drag.update()

    local rendered = winbar.render()
    assert.is_truthy(rendered:find('▏', 1, true))
    assert.are.same(3, state.drag().target_index)
    assert.is_true(vim.api.nvim_win_is_valid(drag.ghost_window()))

    drag.finish()

    assert.are.same({ 'two', 'one', 'three' }, titles())
    assert.is_nil(drag.ghost_window())
  end)

  it('uses the visible width of percent signs to resolve winbar drag targets', function()
    local state = require('terminals.state')
    local winbar = require('terminals.ui.winbar')
    create_titles('build%%%%%%%%%%%%', 'second', 'third')
    local winid = state.terminal_window()

    winbar.render()
    assert.are.same(19, winbar.layout_for_win(winid)[1].end_col)
    assert.are.same(4, winbar.target_index_for_position(winid, 33))
  end)

  it('uses visible winbar columns after clipping a long title', function()
    setup({ terminal_position = 'left', terminal_width = 27 })
    local state = require('terminals.state')
    local winbar = require('terminals.ui.winbar')
    create_titles('build%%%%%%%%%%%%', 'second', 'third')
    local winid = state.terminal_window()

    winbar.render()
    assert.are.same(4, winbar.target_index_for_position(winid, 23))
  end)

  it('opens a picker with vim.ui.select and switches to the selected terminal', function()
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')

    local ids = create_titles('one', 'two', 'three')
    terminal.show(ids[1])

    local captured = nil
    ui_select_stub = stub(vim.ui, 'select')
    ui_select_stub.invokes(function(items, opts, on_choice)
      captured = {
        items = items,
        prompt = opts.prompt,
        labels = vim.tbl_map(opts.format_item, items),
      }
      on_choice(items[2])
    end)

    vim.cmd('TerminalPicker')

    assert.is_not_nil(captured)
    assert.are.same('Select terminal', captured.prompt)
    assert.are.same(3, #captured.items)
    assert.are.same('* one [' .. vim.fn.fnamemodify(vim.uv.cwd(), ':t') .. ']', captured.labels[1])
    assert.are.same('two', state.active().title)
  end)

  it('shows terminal output in the telescope picker preview and scrolls to the end', function()
    local terminal = require('terminals.terminal')

    terminal.create({ cmd = 'cat', title = 'cat one' })
    terminal.create({ cmd = 'cat', title = 'cat two' })
    local target = require('terminals.state').active()
    terminal.send({ 'alpha', 'beta', 'gamma' }, { id = target.id })

    wait_for(function()
      return table.concat(terminal_lines(target.bufnr), '\n'):match('gamma') ~= nil
    end)

    local captured = {}
    telescope_modules['telescope.finders'] = true
    package.loaded['telescope.finders'] = {
      new_table = function(spec)
        captured.finder = spec
        return spec
      end,
    }

    telescope_modules['telescope.config'] = true
    package.loaded['telescope.config'] = {
      values = {
        generic_sorter = function()
          return 'sorter'
        end,
      },
    }

    telescope_modules['telescope.actions'] = true
    package.loaded['telescope.actions'] = {
      close = function() end,
      select_default = {
        replace = function(_, fn)
          captured.select_default = fn
        end,
      },
    }

    telescope_modules['telescope.actions.state'] = true
    package.loaded['telescope.actions.state'] = {
      get_selected_entry = function()
        return nil
      end,
    }

    telescope_modules['telescope.previewers'] = true
    package.loaded['telescope.previewers'] = {
      new_buffer_previewer = function(spec)
        captured.previewer = spec
        return spec
      end,
    }

    telescope_modules['telescope.previewers.utils'] = true
    package.loaded['telescope.previewers.utils'] = {
      highlighter = function(bufnr, ft)
        captured.highlighter = {
          bufnr = bufnr,
          ft = ft,
        }
      end,
    }

    telescope_modules['telescope.pickers'] = true
    package.loaded['telescope.pickers'] = {
      new = function(_, spec)
        captured.picker = spec
        return {
          find = function()
            local preview_buf = vim.api.nvim_create_buf(false, true)
            local preview_win = vim.api.nvim_open_win(preview_buf, false, {
              relative = 'editor',
              row = 0,
              col = 0,
              width = 20,
              height = 5,
              style = 'minimal',
            })
            spec.previewer.define_preview({ state = { bufnr = preview_buf } }, {
              value = spec.finder.results[2],
            }, {
              preview_win = preview_win,
            })
            captured.preview_buf = preview_buf
            captured.preview_cursor = vim.api.nvim_win_get_cursor(preview_win)
            vim.api.nvim_win_close(preview_win, true)
          end,
        }
      end,
    }

    local ok = terminal.pick({ backend = 'telescope' })

    assert.is_true(ok)
    assert.is_not_nil(captured.previewer)
    assert.are.same('Terminal Output', captured.previewer.title)
    local preview_lines = vim.api.nvim_buf_get_lines(captured.preview_buf, 0, -1, false)
    assert.are.same({ 'alpha', 'beta', 'gamma' }, {
      preview_lines[#preview_lines - 2],
      preview_lines[#preview_lines - 1],
      preview_lines[#preview_lines],
    })
    assert.are.same(#preview_lines, captured.preview_cursor[1])
    assert.are.same('bash', vim.bo[captured.preview_buf].filetype)
    assert.are.same('bash', captured.highlighter.ft)
  end)

  it('opens a picker with snacks.nvim and switches to the selected terminal', function()
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')

    local ids = create_titles('one', 'two')
    terminal.show(ids[1])

    local captured = {}
    snacks_modules['snacks'] = true
    package.loaded['snacks'] = {
      picker = {
        select = function(items, opts, on_choice)
          captured.items = items
          captured.prompt = opts.prompt
          captured.labels = vim.tbl_map(opts.format_item, items)
          on_choice(items[2])
        end,
      },
    }

    local ok = terminal.pick({ backend = 'snacks', prompt = 'Pick terminal' })

    assert.is_true(ok)
    assert.are.same('Pick terminal', captured.prompt)
    assert.are.same(2, #captured.items)
    assert.are.same('* one [' .. vim.fn.fnamemodify(vim.uv.cwd(), ':t') .. ']', captured.labels[1])
    assert.are.same('two', state.active().title)
  end)

  it('sends the current line to the active terminal', function()
    local terminal = require('terminals.terminal')

    terminal.create({ cmd = 'cat', title = 'cat' })
    vim.cmd('new')
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'echo hello' })
    vim.api.nvim_win_set_cursor(0, { 1, 0 })

    vim.cmd('TerminalSendLine')

    local target = require('terminals.state').active().bufnr
    wait_for(function()
      return table.concat(terminal_lines(target), '\n'):match('echo hello') ~= nil
    end)
  end)

  it('sends the current line as bracketed paste and submits once', function()
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')

    state.add_terminal({
      id = 1,
      bufnr = vim.api.nvim_create_buf(false, true),
      job_id = 123,
      title = 'target',
      cwd = vim.uv.cwd(),
      alive = true,
    })
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'echo hello', 'echo ignored' })
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    chansend_stub = stub(vim.fn, 'chansend')
    chansend_stub.returns(1)

    local ok = terminal.send_current_line_as_bracketed_paste({ submit_delay_ms = 1 })

    assert.is_true(ok)
    assert.stub(chansend_stub).was.called_with(123, '\27[200~echo hello\27[201~')
    wait_for(function()
      return #chansend_stub.calls == 2
    end)
    assert.stub(chansend_stub).was.called_with(123, '\r')
  end)

  it('sends the visual selection to the active terminal', function()
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')

    state.add_terminal({
      id = 1,
      bufnr = vim.api.nvim_create_buf(false, true),
      job_id = 123,
      title = 'target',
      cwd = vim.uv.cwd(),
      alive = true,
    })
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'first line', 'second line' })

    vim.fn.setpos("'<", { 0, 1, 2, 0 })
    vim.fn.setpos("'>", { 0, 1, 6, 0 })
    visualmode_stub = stub(vim.fn, 'visualmode')
    visualmode_stub.returns('v')
    chansend_stub = stub(vim.fn, 'chansend')
    chansend_stub.returns(1)

    local ok = terminal.send_visual_selection()

    assert.is_true(ok)
    assert.stub(chansend_stub).was.called_with(123, 'irst \n')
  end)

  it('sends complete UTF-8 characters and honors exclusive visual endpoints', function()
    local terminal = require('terminals.terminal')
    local target = terminal.create()
    vim.cmd.wincmd('p')
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'café!' })
    vim.fn.setpos("'<", { 0, 1, 1, 0 })
    vim.fn.setpos("'>", { 0, 1, 4, 0 })
    visualmode_stub = stub(vim.fn, 'visualmode')
    visualmode_stub.returns('v')
    chansend_stub = stub(vim.fn, 'chansend')
    chansend_stub.returns(1)

    assert.is_true(terminal.send_visual_selection())
    assert.stub(chansend_stub).was.called_with(target.job_id, 'café\n')

    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'selected' })
    vim.fn.setpos("'<", { 0, 1, 1, 0 })
    vim.fn.setpos("'>", { 0, 1, 4, 0 })
    local previous = vim.o.selection
    vim.o.selection = 'exclusive'
    local ok = terminal.send_visual_selection()
    vim.o.selection = previous
    assert.is_true(ok)
    assert.stub(chansend_stub).was.called_with(target.job_id, 'sel\n')
  end)

  it('sends full Ex ranges and sends visual selections when explicitly requested', function()
    local target = require('terminals.terminal').create()
    vim.cmd.wincmd('p')
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'selected text' })
    vim.fn.setpos("'<", { 0, 1, 1, 0 })
    vim.fn.setpos("'>", { 0, 1, 3, 0 })
    visualmode_stub = stub(vim.fn, 'visualmode')
    visualmode_stub.returns('v')
    chansend_stub = stub(vim.fn, 'chansend')
    chansend_stub.returns(1)

    vim.cmd('1TerminalSendSelection')
    vim.cmd('TerminalSendSelection!')

    assert.stub(chansend_stub).was.called_with(target.job_id, 'selected text\n')
    assert.stub(chansend_stub).was.called_with(target.job_id, 'sel\n')

    vim.api.nvim_feedkeys(vim.keycode(":'<,'>TerminalSendSelection<CR>"), 'xt', false)
    assert.are.same('sel\n', chansend_stub.calls[3].vals[2])

    vim.api.nvim_feedkeys(vim.keycode(":silent '<,'>TerminalSendSelection<CR>"), 'xt', false)
    assert.are.same('sel\n', chansend_stub.calls[4].vals[2])

    assert.has_error(function()
      vim.cmd("'<,'>TerminalSendSelection")
    end)
    assert.are.same(4, #chansend_stub.calls)
    vim.cmd('1,1TerminalSendSelection lines')
    assert.are.same('selected text\n', chansend_stub.calls[5].vals[2])

    vim.cmd.normal({ args = { '0v7l' }, bang = true })
    vim.cmd('TerminalSendSelection!')
    vim.cmd.normal({ args = { vim.keycode('<Esc>') }, bang = true })
    assert.stub(chansend_stub).was.called_with(target.job_id, 'selected\n')
  end)

  it('returns false when a retained terminal job has exited', function()
    local terminal = require('terminals.terminal')
    local target = terminal.create({ cmd = 'exit 7' })
    wait_for(function()
      return not target.alive
    end)
    vim.cmd.wincmd('p')
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'command' })

    assert.is_false(terminal.send('command'))
    assert.is_false(terminal.send_current_line_as_bracketed_paste())
  end)

  it('clips each line for visual block selections', function()
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')

    state.add_terminal({
      id = 1,
      bufnr = vim.api.nvim_create_buf(false, true),
      job_id = 123,
      title = 'target',
      cwd = vim.uv.cwd(),
      alive = true,
    })
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'first line', 'second line' })

    vim.fn.setpos("'<", { 0, 1, 2, 0 })
    vim.fn.setpos("'>", { 0, 2, 6, 0 })
    visualmode_stub = stub(vim.fn, 'visualmode')
    visualmode_stub.returns('\22')
    chansend_stub = stub(vim.fn, 'chansend')
    chansend_stub.returns(1)

    local ok = terminal.send_visual_selection()

    assert.is_true(ok)
    assert.stub(chansend_stub).was.called_with(123, 'irst \necond\n')
  end)

  it('sends the visual selection as bracketed paste and submits once', function()
    local terminal = require('terminals.terminal')
    local state = require('terminals.state')

    state.add_terminal({
      id = 1,
      bufnr = vim.api.nvim_create_buf(false, true),
      job_id = 123,
      title = 'target',
      cwd = vim.uv.cwd(),
      alive = true,
    })
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'first line', 'second line' })

    vim.fn.setpos("'<", { 0, 1, 2, 0 })
    vim.fn.setpos("'>", { 0, 2, 6, 0 })
    visualmode_stub = stub(vim.fn, 'visualmode')
    visualmode_stub.returns('v')
    chansend_stub = stub(vim.fn, 'chansend')
    chansend_stub.returns(1)

    local ok = terminal.send_visual_selection_as_bracketed_paste({ submit_delay_ms = 1 })

    assert.is_true(ok)
    assert.stub(chansend_stub).was.called_with(123, '\27[200~irst line\nsecond\27[201~')
    wait_for(function()
      return #chansend_stub.calls == 2
    end)
    assert.stub(chansend_stub).was.called_with(123, '\r')
  end)

  it('does not send a bracketed paste visual selection without an active terminal', function()
    local terminal = require('terminals.terminal')

    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'first line' })
    vim.fn.setpos("'<", { 0, 1, 1, 0 })
    vim.fn.setpos("'>", { 0, 1, 5, 0 })
    visualmode_stub = stub(vim.fn, 'visualmode')
    visualmode_stub.returns('v')
    chansend_stub = stub(vim.fn, 'chansend')
    chansend_stub.returns(1)

    local ok = terminal.send_visual_selection_as_bracketed_paste()

    assert.is_false(ok)
    assert.stub(chansend_stub).was_not.called()
  end)
end)
