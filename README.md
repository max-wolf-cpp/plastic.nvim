# plastic.nvim

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

A native Neovim client for **Plastic SCM (Unity Version Control)**.

I started this project after one of the game projects I work on switched from Git to Plastic SCM. As a long-time
Neovim user, I was used to having tools like Neogit, Gitsigns, and Diffview at my fingertips. I wanted a similarly
integrated experience with Plastic SCM.

The goal of plastic.nvim is to bring everyday version control workflows into Neovim.

The first version focuses on workspace information, pending changes, changelists, selective checkin, and statusline
integration.

<!-- rumdl-disable MD033 -->
<p align="center">
    <a href="#installation"><img src="https://img.shields.io/badge/Install-89b4fa?style=for-the-badge" alt="Install"></a>
    <a href="#pending-changes"><img src="https://img.shields.io/badge/Keymaps-a6e3a1?style=for-the-badge" alt="Keymaps"></a>
    <a href="#check-in-selected-files"><img src="https://img.shields.io/badge/Checkin-cba6f7?style=for-the-badge" alt="Checkin"></a>
    <a href="#lualine"><img src="https://img.shields.io/badge/Lualine-fab387?style=for-the-badge" alt="Lualine"></a>
    <a href="doc/plastic.txt"><img src="https://img.shields.io/badge/Neovim%20help-94e2d5?style=for-the-badge" alt="Neovim help"></a>
</p>
<!-- rumdl-enable MD033 -->

![Pending Changes with all three Gameplay files selected and a checked-out asset left unmarked](doc/images/status.png)

In this example, `3/8` means three of eight selectable files are marked for checkin. Selecting **Gameplay** leaves
the checked-out asset in **Default** and both **Private** files untouched.

## Installation

Use a current Neovim with `vim.system()` and a configured
[Unity Version Control CLI](https://docs.unity.com/en-us/unity-version-control/install-uvcs-cli).
Make sure Neovim can find `cm` on your `PATH`, or set `cm_path` to the executable's full path.

With [lazy.nvim](https://lazy.folke.io/spec), add a plugin spec such as `lua/plugins/plastic.lua`.

```lua
return {
    "max-wolf-cpp/plastic.nvim",
    lazy = false,
    opts = {},
    keys = {
        { "<leader>ps", "<cmd>Plastic toggle<cr>", desc = "Toggle Plastic status" },
    },
}
```

The mapping above is optional. The plugin installs no global mappings and works without calling `setup()`.

Tested on Windows with Neovim 0.12.6 and `cm` 11.0.16.10784.

## Pending Changes

Run `:Plastic` from a file in a Plastic workspace. In an unnamed buffer, the command uses the current directory.
The status view opens in a new tab by default.

| Key         | Action                                                                          |
| ----------- | ------------------------------------------------------------------------------- |
| `Space`     | Toggle a file or every selectable file under a heading, including folded groups |
| `Tab`       | Fold or unfold a heading                                                        |
| `Enter`     | Open a file in the original window or toggle a heading                          |
| `]f` / `[f` | Jump to the next or previous visible file                                       |
| `]s` / `[s` | Jump to the next or previous heading                                            |
| `c`         | Write a checkin comment for the marked files                                    |
| `r`         | Refresh and keep folds and marks for files still listed                         |
| `?`         | Toggle key hints                                                                |
| `q`         | Close the view and clear the marks                                              |

The **Private** group contains untracked files. Unchanged checkouts and directories appear for context and can't be
marked. A checkout alone doesn't tell you whether the server has locked the file.

## Check in selected files

1. Save the files you want to check in and mark them with `Space`.
2. Press `c` and write a comment in the split below the status view.
3. Press `Ctrl-S` in Insert or Normal mode to review the target, file list and comment.
4. Press `q` to edit the comment or **`y` to submit one changeset**.

![Review of two changes, one addition and the checkin comment on /main/dash](doc/images/checkin.png)

Marking a **Private** file includes it in the checkin. The review lists any new parent directories the file needs.
Other files in those directories stay unselected.

To pause, press `Esc` then `q` in the comment editor. Press `c` again to resume the draft. Neovim keeps drafts in
memory for each workspace and selector until you exit.

After a successful checkin, the plugin clears the draft and marks, then refreshes Pending Changes. If the outcome
is unclear, check the changeset history in Plastic and refresh with `r` before retrying.

## Lualine

![Lualine showing orbit-dev, /main/dash and pending file counts while editing Dash.cpp](doc/images/lualine.png)

If you use [Lualine](https://github.com/nvim-lualine/lualine.nvim), add `{ "plastic", changes = true }` to an
existing section. This example keeps the Git components alongside Plastic.

```lua
require("lualine").setup({
    sections = {
        lualine_b = { "branch", { "plastic", changes = true }, "diff", "diagnostics" },
    },
})
```

By default the component shows the workspace and branch or pinned selector. It stays empty outside Plastic workspaces.
With `changes = true`, the counters appear after the first refresh. Here `+1 ~3 -1 ?2` means one added, three changed,
one deleted and two private files. A move without a content change doesn't affect the counters.

Other statuslines can use `require("plastic").statusline({ changes = true })` for plain text.

## Refresh behavior

The plugin reads workspace and branch information from local `.plastic` metadata. It runs `cm` asynchronously when
you open or refresh the status view and when you check in. Editing, saving and redrawing the statusline never
launch `cm`. There is no background polling.

Use `:Plastic refresh` to update the counters without opening the view. If a refresh fails, the view marks the last
successful snapshot as stale. `:Plastic cancel` stops a refresh. A submitted checkin continues to completion.

## Configuration

Pass overrides in `opts` with lazy.nvim or call `require("plastic").setup()` once. This example opens status in a
vertical split, expands Private files and changes the confirmation key to uppercase `Y`.

```lua
require("plastic").setup({
    status = { layout = "vsplit" },
    sections = { private = { folded = false } },
    keymaps = { checkin = { confirm = "Y" } },
})
```

Both `status.layout` and `checkin.layout` accept `"tab"`, `"split"`, `"vsplit"` and `"current"`.
See `:help plastic-options` for all defaults and keymap overrides.

## Lua API

You can read the current workspace without opening the status view.

```lua
local plastic = require("plastic")
local workspace = plastic.get_workspace()
local changes = plastic.get_pending_changes()
```

The getters read cached data. `changes` is `nil` before the first successful refresh and an empty table for a clean
workspace. Call `plastic.refresh(callback)` to update the snapshot asynchronously.

See [the full reference](doc/plastic.txt) or run `:help plastic-api` in Neovim.

## License

[MIT](LICENSE).
