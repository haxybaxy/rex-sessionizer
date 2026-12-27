# rex-sessionizer

A project picker for [Rex](https://www.superlogical.com/rex), ported from [ThePrimeagen's tmux-sessionizer](https://github.com/theprimeagen/tmux-sessionizer). One key lists your project directories; pick one to switch to its own Rex session.




https://github.com/user-attachments/assets/09a28223-c15a-40e3-b7be-e7d16c04c0ba



## Features

- **Switch or create**: fuzzy-pick a directory under `~/work` (or [several work dirs](#several-work-dirs)) to jump to its session. If it has none yet, one is created with a shell started in the directory. Directories you never want listed can be [excluded](#excluding-directories).
- **New tabs**: a [second action](#new-tabs) opens the pick in a new tab instead, even when the project already has a session.
- **Nested projects**: when the current project holds only directories (a repo split into `frontend/` and `backend/`), those are listed first. Inside one of them, its siblings are listed first. Top-level projects are always below, and the current project last.
- **One session per directory**: sessions are labelled after their directory, so picking it again reopens the same session.

<details>
<summary>Example: what the picker lists</summary>

```
~/work/
├── project1/
├── project2/
│   ├── project2-fe/
│   └── project2-be/
└── zeta/

In project1:     project2, zeta, project1
In project2:     project2/project2-be, project2/project2-fe, project1, zeta, project2
In project2-fe:  project2/project2-be, project1, project2, zeta, project2/project2-fe
```

</details>

## Install

The default picker needs a Rex whose server and app can show palette prompts (see [Pickers](#pickers)). The float picker, which is also the fallback, needs `fzf` on your login shell's `PATH` and **Rex → Settings → Rex Server → Remote Control** turned on.

### With Amber

Declare the plugin in your [Amber](https://github.com/rawnly/amber) setup in `~/.config/rex/init.lua`. `opts` takes the [options](#options) below:

```lua
amber.setup({
  plugins = {
    { "haxybaxy/rex-sessionizer", opts = { work_dir = "~/work" } },
  },
})
rex.bind("ctrl+space>f", "sessionizer")
```

Then install it:

```sh
rex config reload && amber install
```

If you cloned the plugin before, remove its `require` line.

### Without Amber

```sh
git clone https://github.com/haxybaxy/rex-sessionizer ~/.config/rex/rex-sessionizer
```

Add to `~/.config/rex/init.lua`:

```lua
require("rex-sessionizer").setup{ work_dir = "~/work" }
rex.bind("ctrl+space>f", "sessionizer")
```

Then run `rex config reload`.

The picker is also in the command palette as "Switch Project…".

## Options

```lua
require("rex-sessionizer").setup{
  work_dir = "~/work",                 -- the directory whose subdirectories are projects
  work_dirs = nil,                     -- several work dirs, each with an optional depth (see below)
  bounds   = { 0.15, 0.1, 0.7, 0.8 },  -- float x, y, width, height as fractions of the window
  picker   = "native",                 -- "float" picks with fzf in a floating terminal instead (see below)
  layout   = nil,                      -- function(name, path) -> rex.layout for a new session or tab
  script   = nil,                      -- picker script (default: sessionizer.sh)
  exclude  = {},                       -- glob patterns for directory names to leave out (see below)
  home     = false,                    -- list the home directory too (see below)
}
```

<details>
<summary>Example: custom layout</summary>

```lua
require("rex-sessionizer").setup{
  work_dir = "~/work",
  -- nvim beside a shell
  layout = function(name, path)
    local shell = "com.superlogical.terminal.shell"
    return rex.layout.horizontal(0.6,
      rex.layout.block{ flavor = shell, options = { cwd = path, command = { "nvim" } } },
      rex.layout.block{ flavor = shell, options = { cwd = path } })
  end,
}
```

</details>

### Several work dirs

`work_dirs` replaces `work_dir` with a list. Each entry is a path, or `{ path, depth = n }`:

```lua
require("rex-sessionizer").setup{
  work_dirs = {
    "~/work",                       -- ~/work/* are projects
    { "~/clients", depth = 1 },     -- ~/clients/*/* are projects
  },
}
```

- **depth**: how many levels below the work dir to look for directories holding projects. `0`, the default, makes the work dir's subdirectories the projects. `1` scans each subdirectory of the work dir instead, so `~/clients/acme/site` is a project and `~/clients/acme` only groups projects.
- **Order**: projects are listed work dir by work dir, in the order given.
- **Titles**: with more than one work dir, the palette shows projects as `~/` paths.
- **Missing dirs**: a work dir that doesn't exist is skipped; the picker fails only when none of them exist.
- **Same names**: sessions are found by directory name, so `~/clients/acme/site` and `~/clients/globex/site` share one session: picking the second opens the first one's. Give such projects different directory names.

### Excluding directories

`exclude` leaves directories out of the picker by name. It takes a glob pattern, or a list of them:

```lua
require("rex-sessionizer").setup{
  work_dir = "~/work",
  exclude  = { "*.worktree", "archive" },
}
```

- **Matching**: each pattern is a shell glob (`*`, `?`, `[...]`) matched against the directory's name, not its path, so `archive` matches `~/work/archive` and `~/work/project2/archive`. Matching is case-sensitive.
- **Every level**: excluded directories are left out of the top-level projects, subprojects and siblings, along with the projects inside them. With a `depth`, folders that group projects are skipped too.
- **Only the picker**: `rex do sessionizer_go path=<dir>` still opens an excluded directory.

### Home directory

`home = true` lists the home directory too, as `~` at the top. Its session is labelled `home`, so a project directory named `home` would share it.

## New tabs

`sessionizer_new_tab` shows the same picker, but always opens something new: a tab in the project's session, started in the project directory, or the session itself if the project has none yet. It uses your `layout`, as a new session does.

For example, to pick a project for each new session or tab with `cmd+n`, in place of Rex's New Session:

```lua
rex.bind("cmd+n", "sessionizer_new_tab")
```

Rex's own Change Session (`cmd+k`) then jumps between the open sessions. The action is also in the command palette as "New Tab in Project…".

## Pickers

`picker = "native"`, the default since 0.3.0, lists projects in Rex's command palette. It needs a Rex whose server and app can show palette prompts (`rex.ui`, server API revision 17 or later).

- Picking a project switches in place: no float, no fzf, and no Remote Control needed.
- The list matches the float's, in the same order. Projects that already have a session are marked `open`, and the current one `current`.
- The fzf float is used when Rex can't ask in the palette, and for sessions on remote hosts.

`picker = "float"` always picks with fzf in a floating terminal, as before 0.3.0.

## CLI

```sh
rex do sessionizer                    # open the picker
rex do sessionizer_go path=<dir>      # open a directory's session: an absolute path, ~/path, or a path relative to a work dir (acme/site)
rex do sessionizer_new_tab            # open the picker, for a new tab
rex do sessionizer_new_tab path=<dir> # open a new tab in a directory's session
```

Run from the CLI, the switch needs Remote Control, whichever picker you use.

## Gotchas

- **Sessions are found by label**: two projects with the same directory name share a session, and renaming a session makes the next pick create a new one.
- **Symlinked `init.lua`**: clone next to the symlink, not its target.
- **`ctrl+space` as a prefix**: to still send it to the terminal, add `rex.bind("ctrl+space>ctrl+space", "pane.send_key", { key = "ctrl+space" })`.

## Upgrade

With Amber:

```sh
amber update haxybaxy/rex-sessionizer
```

Without Amber:

```sh
git -C ~/.config/rex/rex-sessionizer pull && rex config reload
```

## Development

Run `bash test/run.sh` to run all tests: the Lua tests against a fake `rex` (needs `luajit` or `lua`), the directory listing against a fixture, and shellcheck when it's installed.

## Credits

Ported from [ThePrimeagen's tmux-sessionizer](https://github.com/theprimeagen/tmux-sessionizer), by way of my own variant of it, which added the nested-project listing.
