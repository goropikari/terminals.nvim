# terminals.nvim Architecture

This document describes the current architecture of `terminals.nvim`. It is intended to help contributors locate behavior, preserve invariants, and choose the right module when adding a feature.

## Overview

`terminals.nvim` manages Neovim terminal buffers and presents them as terminal tabs inside one or more managed windows. A terminal consists of a terminal buffer, its running job, metadata, and a project-scoped entry in the state store.

The main control flow is:

```mermaid
flowchart TD
    U[User command, keymap, or mouse event] --> I[terminals.init]
    I --> C[commands.lua]
    I --> T[terminal.lua]
    C --> T
    T --> S[state.lua]
    T --> W[window.lua]
    W --> B[Terminal buffer and job]
    B --> A[autocmds.lua]
    A --> S
    S --> UI[ui/winbar.lua]
    B --> TTL[title.lua]
    T --> P[picker.lua / send.lua]
```

The plugin keeps terminal windows separate from regular editing windows. This is important because managed terminal windows use `winfixbuf`; a normal file must not replace the terminal buffer in one of those windows.

## Module responsibilities

| Module                        | Responsibility                                                                                                                 |
| ----------------------------- | ------------------------------------------------------------------------------------------------------------------------------ |
| `plugin/terminals.lua`        | Loads the plugin once during startup.                                                                                          |
| `lua/terminals/init.lua`      | Public setup entry point, defaults, highlights, command-line abbreviations, and winbar callbacks.                              |
| `lua/terminals/commands.lua`  | Defines user commands and connects configurable keymaps to terminal operations.                                                |
| `lua/terminals/terminal.lua`  | Public terminal lifecycle API: create, show, hide, toggle, cycle, close, send, rename, and file opening from `gf`.             |
| `lua/terminals/state.lua`     | Owns project-scoped terminal metadata and active selection, plus tab-local window mappings, policies, layouts, and drag state. |
| `lua/terminals/window.lua`    | Creates split/float windows, applies window invariants, manages locking, and handles terminal-window registration.             |
| `lua/terminals/autocmds.lua`  | Synchronizes state with Neovim events such as buffer/window changes, terminal exit, window close, and quit.                    |
| `lua/terminals/ui/winbar.lua` | Renders the terminal tab strip and maps screen positions to terminal IDs.                                                      |
| `lua/terminals/ui/drag.lua`   | Implements winbar drag state and the temporary drag ghost window.                                                              |
| `lua/terminals/title.lua`     | Derives initial titles and updates titles from OSC terminal requests.                                                          |
| `lua/terminals/picker.lua`    | Provides terminal selection through `vim.ui.select`, Snacks, or Telescope.                                                     |
| `lua/terminals/send.lua`      | Sends lines, ranges, and visual selections to terminal jobs.                                                                   |

## State model

State is stored in memory in `state.lua`. The lookup key is the normalized project root: a Git repository root when available, otherwise the current working directory. Therefore terminal groups are isolated by project rather than by buffer or Neovim process.

Projects own terminal inventories and active selections. Each tabpage owns its managed windows, display policy, layout, and drag state.

```mermaid
classDiagram
    class ProjectState {
        terminals[]
        active_id
    }

    class TabState {
        policy
        primary_terminal_winid
        terminal_winids[]
        window_terminal_ids
        window_layout
        drag
    }

    class Terminal {
        id
        bufnr
        job_id
        title
        cwd
        alive
    }

    class Window {
        winid
        winfixbuf
        terminal_id
    }

    ProjectState "1" *-- "0..*" Terminal : owns
    TabState --> Window : maps terminal views
    Window --> Terminal : displays
```

The terminal ID identifies a logical terminal. A terminal buffer belongs to one logical terminal, while multiple managed windows may show that terminal. `window_terminal_ids` allows each managed split to show a different terminal independently.

The primary window is the window used by operations that do not receive an explicit `winid`. `terminal_windows()` prunes invalid window IDs before returning them.

## Window invariants

`window.lua` is the boundary between terminal lifecycle code and Neovim window operations.

Managed terminal windows must satisfy these invariants:

1. The window is registered in `state.terminal_winids`.
2. The window displays a terminal buffer known to `state.lua`.
3. `winfixbuf` is enabled, preventing regular buffers from replacing the terminal.
4. The terminal winbar is rendered only for that managed window.
5. Regular buffers opened from terminal interactions use another regular window.

Operations that temporarily need to replace a buffer, such as hiding a terminal, must use `window.unlocked()` and restore the previous `winfixbuf` value afterward.

Splits created through `TerminalSplit` or `TerminalVSplit` are explicitly registered as managed terminal windows. A plain new regular window is not registered as a terminal window.

## Terminal lifecycle

### Create

`terminal.create()`:

1. Resolves the project and terminal policy.
2. Ensures a managed split or float exists through `window.ensure()`.
3. Starts the requested command or shell in an unlisted buffer, using `vim.fn.jobstart()` with `term = true` and the managed window dimensions.
4. Attaches terminal-local mouse and keyboard mappings.
5. Adds terminal metadata to `state.lua` and associates the window with the terminal.
6. Locks the window and refreshes the winbar.

### Show

`terminal.show(id)` sets the active terminal, ensures a target managed window, displays the terminal buffer there, moves the cursor to the latest output, and refreshes the winbar.

### Hide and toggle

`terminal.hide()` snapshots the layout, replaces managed windows with temporary placeholder buffers, and closes those windows without stopping jobs. `terminal.toggle()` hides existing managed windows or shows/creates the active terminal when they are absent.

### Close

`terminal.close(id)` removes the terminal from state, switches shown windows to a sibling terminal when one exists, or creates a replacement terminal when the last terminal is closed. The terminal buffer is then deleted.

When a job exits, `autocmds.lua` marks the terminal as no longer alive. With `auto_close_on_exit`, it schedules the same close path; otherwise the terminal remains available as scrollback.

The normal create/show path is:

```mermaid
sequenceDiagram
    participant User
    participant Terminal as terminal.lua
    participant Window as window.lua
    participant State as state.lua
    participant Nvim as Neovim
    participant Job as terminal job

    User->>Terminal: create(opts)
    Terminal->>Window: ensure(tabpage)
    Window->>Nvim: create split or float
    Terminal->>Nvim: create unlisted buffer
    Terminal->>Job: jobstart(shell or cmd, {term = true})
    Terminal->>State: add terminal and window mapping
    Terminal->>Window: lock managed window
    Terminal-->>User: terminal metadata

    User->>Terminal: show(id)
    Terminal->>State: set active terminal
    Terminal->>Window: ensure target window
    Terminal->>Nvim: display terminal buffer
    Terminal->>State: update window -> terminal mapping
```

## Event synchronization

`autocmds.lua` is responsible for reconciling external Neovim changes with plugin state:

| Event                                            | Effect                                                                                      |
| ------------------------------------------------ | ------------------------------------------------------------------------------------------- |
| `TabEnter`, `WinEnter`, `BufEnter`, `DirChanged` | Reconcile the current buffer/window and refresh the winbar.                                 |
| `WinNew`                                         | Detect a cloned terminal window created by a normal split and register it when appropriate. |
| `TermClose`                                      | Mark the terminal dead or close it according to `auto_close_on_exit`.                       |
| `BufUnload`, `BufDelete`                         | Remove terminals whose buffers are actually gone and select/create a replacement.           |
| `TermRequest`                                    | Forward OSC title sequences to the title handler.                                           |
| `WinClosed`                                      | Remove closed windows from managed-window state.                                            |
| `WinResized`, `ColorScheme`                      | Refresh layout-dependent UI or highlights.                                                  |
| `VimLeavePre`                                    | Stop terminal jobs during shutdown.                                                         |

Callbacks should remain safe to run after the originating buffer or window has become invalid. The existing code uses validity checks and scheduled callbacks for events whose ordering depends on Neovim cleanup.

## User interaction paths

### Commands and configurable keymaps

`init.lua` loads command definitions through `commands.lua`. Command handlers call the public API in `terminal.lua`; they should not mutate `state.lua` directly unless the operation is inherently state-only, such as reordering.

### Winbar

The winbar is an expression that calls `ui.winbar.render()`. Mouse callbacks are exposed through `_G.TerminalsWinbarClick` and `_G.TerminalsWinbarAdd`, because Neovim's winbar click expressions require globally addressable functions. A click resolves the target window and tabpage before switching, renaming, closing, or beginning a drag.

### `gf` in a terminal

The terminal buffer receives a buffer-local normal-mode `gf` mapping when it is created. `terminal.open_file_under_cursor()`:

1. Reads the filename under the cursor with `expand('<cfile>')`.
2. Resolves relative paths against the terminal's process `cwd`.
3. Finds a regular window in the same tabpage, preferring the previous window.
4. Creates a regular split when no regular window exists.
5. Opens the file there, leaving the managed terminal window and job intact.

This behavior deliberately avoids unlocking the terminal window just to run `gf`, since doing so would violate the managed-window invariant.

```mermaid
flowchart LR
    G[Normal-mode gf] --> X[expand cfile]
    X --> R{Absolute path?}
    R -- No --> J[Join terminal cwd]
    R -- Yes --> F[Use path]
    J --> E{Regular window available?}
    F --> E
    E -- Yes --> O[Open file there]
    E -- No --> N[Create regular split]
    N --> O
    O --> K[Keep managed terminal window and job]
```

## Extension guidelines

- Put new terminal behavior in `terminal.lua`; keep commands and keymaps as adapters.
- Put all project, terminal, and managed-window bookkeeping in `state.lua`.
- Put split/float creation and `winfixbuf` changes in `window.lua`.
- Refresh the winbar after changing terminal selection, ordering, titles, or managed-window membership.
- Add a user-facing behavior test in `tests/terminals_spec.lua`.
- If a command, default, or visible interaction changes, update `README.md` as well as this document when the architecture is affected.
- Do not edit `deps/` unless intentionally updating vendored dependencies.

## Verification

Run the project test suite from the repository root:

```sh
make test
```

The tests use `tests/minimal_init.lua` and Plenary to exercise terminal lifecycle, project isolation, window policies, managed splits, winbar behavior, input sending, and terminal file opening.
