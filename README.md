# mux

Terminal sessions that live in headless Neovim servers, like tmux but in nvim. Each session has tabs of shells, a status bar, and a picker. A window is just a UI attached to a session, so it can move between sessions, and closing it leaves the session running.

Plugins can add sessions of their own through a session source (see below). [rig](https://github.com/snesjhon/rig.nvim) uses this to add one session per git worktree.

## Install

Needs nvim 0.12 or later. Opening a session window from a hotkey needs macOS and Ghostty. The picker uses [snacks.nvim](https://github.com/folke/snacks.nvim) when it is installed, else `vim.ui.select`.

```lua
-- in your nvim config
vim.pack.add({ "https://github.com/snesjhon/mux.nvim" })
```

Then run `mux setup` once, from the plugin's `bin/mux`. It checks nvim and links `mux` into `~/.local/bin`.

```sh
~/.local/share/nvim/site/pack/core/opt/mux.nvim/bin/mux setup
```

For zsh completion, add the plugin's `zsh` folder to `fpath`:

```zsh
(( $+commands[mux] )) && fpath=(${commands[mux]:A:h:h}/zsh $fpath)
```

## Config

`~/.config/mux/config.lua` (or `$MUX_CONFIG`). A `config.local.lua` next to it is merged in by session name, for sessions you keep out of a shared config. It can be a link to a file in another repo. Without any sessions (no config yet), mux has one, `main`, with a single shell in your home folder.

```lua
return {
  sessions = {
    dev = { path = "~/Developer", default = true, tabs = { "shell", { "notes", path = "~/notes" } } },
    app = { path = "~/Developer/app", tabs = { "agent", "term" } },
  },
  -- Plugins that add sessions: module -> plugin folder (see Session sources).
  sources = {},
  -- What the float key runs in a float over the tab. Optional.
  float = { "lazygit" },
}
```

See `lua/mux/config.lua` for every field.

## Keys

mux sets no keys until you pick them. Call this from your nvim config; outside a session it does nothing, except the move keys in an nvim opened from a session's shell, which move on to the session's next pane at its last split.

```lua
require("mux").keys({
  ["<C-h>"] = "left", ["<C-j>"] = "down", ["<C-k>"] = "up", ["<C-l>"] = "right",
  ["<C-S-d>"] = "float",
}, {
  -- A tool that opens in the nvim in front, else as a shell command.
  launch = { ["<C-S-n>"] = { nvim = ":LazyGit", shell = "lazygit" } },
})
```

| Action | What it does |
|---|---|
| `left` `down` `up` `right` | Move between panes. An nvim in front gets the key for its own splits; a shell gets it when there is no pane that way. |
| `prev_tab` `next_tab` `new_tab` `close_tab` | Tabs. Closing the last tab ends the session. |
| `split` | A new shell to the right. |
| `resize_left` `resize_right` | Move the divider. |
| `sidebar` | Show or hide a shell on the right of the tab. |
| `copy_mode` | Normal mode over the shell's scrollback; an nvim in front gets the key instead. |
| `float` | Show or hide the config's `float` command over the tab. Hiding keeps it running. |
| `pick` | The session picker (also `mux` with no name in a session's shell). |

## Commands

```
mux [session]    attach, or switch this window; inside a session, no name opens the picker
mux restart      reload the nvim config in every session
mux kill         stop every process in the sessions' shells, then quit them
mux setup        link mux onto PATH, check nvim
mux names        session names, for completion
```

Inside nvim, `:Mux <command>` runs the same commands.

## Session sources

A source is a Lua module with a `sessions(configured)` function. mux calls it every time it lists sessions, passing the configured sessions, and adds the sessions it returns (same fields as in the config). A configured session wins over a source's session of the same name. A source that isn't installed is skipped quietly, and one that errors is skipped with a warning, so a broken plugin never stops mux.

```lua
sources = { ["rig.source"] = "~/Developer/rig.nvim" },
```

The value is the plugin's folder, which mux puts on the runtimepath, since the `mux` command runs without your nvim config. Use `true` when the module is already on the runtimepath.

The picker calls sources each time it opens, so keep them fast.

## Lua API

For plugins built on mux. `require("mux.cli")`:

| Function | What it does |
|---|---|
| `sessions()` | name -> session, configured and from sources |
| `current()` | the socket of the session this shell runs in, or nil |
| `sock(name)`, `alive(sock)` | a session's socket path, and whether it runs |
| `ensure(name)` | start a session if needed; returns true, or false and the error |
| `open(name)` | show a session: switch this window, or attach this terminal |
| `switch(sock, name)` | move the window on `sock` to session `name` |
| `open_tab(name, tab, cmd, keys)` | from inside a session: switch to `name` and open `cmd` in its tab `tab` |
| `call(sock, lua, ...)` | run Lua in a session; returns the result, or nil and the error |
| `kill_procs(socks)`, `quit_one(sock)` | stop the processes in sessions, quit one session |
| `say(msg)`, `fail(msg)`, `exec(cmd)` | messages on stderr, and handing the terminal to a command |

Inside a session, through `call`, `require('mux.session')` has `send(text)` (type a line into the first tab), `first_fg()` (the first tab's foreground processes), `show_overlay(cmd)`, `hide_overlay()`, and `ptys()`.
