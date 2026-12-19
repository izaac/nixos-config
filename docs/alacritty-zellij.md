# Alacritty + Zellij (Mac POC)

> **Host**: Mac only **Defined in**: [`home/darwin/alacritty.nix`](../home/darwin/alacritty.nix) and
> [`home/darwin/zellij.nix`](../home/darwin/zellij.nix)

This is a proof of concept that mirrors the Kitty + tmux stack with
[Alacritty](https://alacritty.org/) + [Zellij](https://zellij.dev/). Kitty and tmux stay the default
on every host; the POC is wired only into the Mac's home-manager imports and does not change the
shell auto-start, so both stacks can coexist while evaluating it.

## Try it

Open Alacritty from `~/Applications/Home Manager Apps` and run `zellij`, or start it directly:

```bash
alacritty -e zellij
```

Kitty and tmux keep working unchanged in parallel. Nothing attaches Zellij automatically, unlike the
SSH tmux auto-attach in [zsh](zsh.md).

## Who owns what

| Job               | Handled by | How                                                                |
| ----------------- | ---------- | ------------------------------------------------------------------ |
| Tabs and panes    | zellij     | Splits, tabs and panes all go through the `Ctrl+a` prefix          |
| Window and keys   | alacritty  | OS window, clipboard and terminal-level keys (`Cmd`, `Ctrl+Shift`) |
| Editor navigation | neovim     | `Ctrl+HJKL` through `zellij-nav.nvim` + `vim-zellij-navigator`     |

Alacritty has no tabs or splits by design, so Zellij fills the role tmux fills under Kitty. The
shortcut split follows the same rule as [Kitty + tmux](kitty-tmux.md#why-the-shortcuts-never-clash):
Alacritty owns `Cmd` and `Ctrl+Shift`, Zellij owns everything behind the `Ctrl+a` prefix, and Neovim
keeps bare `Ctrl+HJKL` at pane edges.

## Keybindings

Zellij runs with the `Ctrl+a` prefix, matching [tmux](tmux.md#keybindings). Press the prefix, let
go, then press the key. Zellij's default tmux mode already covers `%`, `"`, `h/j/k/l` and arrows,
`z`, `x`, `c`, `,`, `n`, `p`, `[`, `d`, `o` and `Space`; the config adds the tmux docs keys that
differ:

| Keys                     | Action                                  |
| ------------------------ | --------------------------------------- |
| `Ctrl+a` `\`             | Split pane horizontally (left/right)    |
| `Ctrl+a` `v`             | Split pane vertically (top/bottom)      |
| `Ctrl+a` `h/j/k/l`       | Move focus left / down / up / right     |
| `Ctrl+a` `←/↓/↑/→`       | Move focus by arrow                     |
| `Ctrl+a` `c`             | New tab                                 |
| `Ctrl+a` `n` / `p`       | Next / previous tab                     |
| `Ctrl+a` `1…4`           | Go to tab 1 to 4                        |
| `Ctrl+a` `Ctrl+a`        | Toggle the previous tab (Alt-Tab style) |
| `Ctrl+a` `,`             | Rename the current tab                  |
| `Ctrl+a` `&`             | Close the current tab                   |
| `Ctrl+a` `x`             | Close the focused pane                  |
| `Ctrl+a` `z`             | Zoom the focused pane, toggle           |
| `Ctrl+a` `a`             | Send a literal `Ctrl+a` down            |
| `Ctrl+a` `a` then prefix | Drive a nested Zellij session           |
| `Ctrl+a` `[`             | Enter scroll mode                       |
| `Ctrl+a` `d`             | Detach the session                      |

Alacritty-side keys:

| Keys                 | Action       |
| -------------------- | ------------ |
| `Cmd+C` / `Cmd+V`    | Copy / paste |
| `Ctrl+Shift+C` / `V` | Copy / paste |

Unlike tmux, there is no `Ctrl+a` `w` window picker and no `tmux-menus` popup. Zellij's own modes
remain available, including session management on `Ctrl+o`.

## Neovim integration

Neovim runs inside both multiplexers with one shared spec. The `tmux-navigator.lua` plugin selects
the navigation plugin from the environment:

- **Inside Zellij** (`ZELLIJ` set): `swaits/zellij-nav.nvim` maps `Ctrl+HJKL` to Zellij-aware
  motion; at the edge of a Neovim split it calls `zellij action move-focus`.
- **Inside tmux or plain**: `christoomey/vim-tmux-navigator` keeps the existing mapping.

On the Zellij side, `vim-zellij-navigator` sends `Ctrl+HJKL` to Neovim when a pane is running Vim or
Neovim, and moves focus otherwise. `zellij-autolock` switches Zellij to locked mode while
`nvim`/`vim` is the foreground command, so Zellij's modal keys do not steal editor shortcuts, and
unlocks when the editor exits.

Clipboard and colors follow the same idea as
[Kitty + tmux](kitty-tmux.md#colors-clipboard-and-focus): Alacritty uses the Catppuccin Mocha theme
and supports OSC 52, so Zellij copies reach the macOS clipboard.

## Mac-specific parity

| Area       | Kitty (`home/darwin/kitty.nix`) | Alacritty (`home/darwin/alacritty.nix`) |
| ---------- | ------------------------------- | --------------------------------------- |
| Shell      | nix `zsh --login`               | nix `zsh --login`                       |
| Option key | `macos_option_as_alt yes`       | `option_as_alt "Both"`                  |
| Font       | `font_size 14`                  | JetBrainsMono Nerd Font, size 14        |
| Opacity    | 0.90                            | 0.90                                    |
| Padding    | 8px (from kitty common)         | 8px                                     |
| Scrollback | 10000 lines                     | 10000 lines                             |
| Theme      | kitty defaults (no Stylix)      | `catppuccin_mocha`                      |

Alacritty theme names use underscores (`catppuccin_mocha`), while Zellij theme names use hyphens
(`catppuccin-mocha`). Both name the same palette; the spelling follows each tool's own convention.

## Known POC limits

- Alacritty cannot open tabs or splits itself; every tab and pane is a Zellij one.
- `zellij-autolock` allowlists only `nvim` and `vim`, so other full-screen programs still share keys
  with Zellij's normal mode.
- The plugin `.wasm` is linked from the Nix store into `~/.config/zellij/plugins`; a plugin update
  changes the store path, so Zellij may ask for permissions once per update.
- `zellij` and `alacritty` are Mac-only additions in this POC. Moving the stack to Linux later means
  adding Linux modules beside [`home/kitty.nix`](../home/kitty.nix) and re-checking the
  `vim-tmux-navigator` selection there.
