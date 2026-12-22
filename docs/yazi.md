# Yazi keybinds

> See also: [Kitty Terminal](kitty.md), [tmux](tmux.md), [Kitty + tmux](kitty-tmux.md) and
> [CLI tools](cli-tools.md).

[Yazi](https://yazi-rs.github.io/) is the terminal file manager. `programs.yazi` in
[`home/shell/programs.nix`](../home/shell/programs.nix) defines exactly one custom key override,
`Alt+A` for select-all, and leaves every other key at the upstream `[mgr]` normal-mode default from
yazi 26.5.6 `keymap-default.toml`.

Because yazi runs inside [kitty](kitty.md) and [tmux](tmux.md), every key has to get past both
layers first. The overlap review below checks that none of the three key sets fight each other.

---

## Overlap review

Each row is a key that exists in more than one layer, or a key pair that looks like it might clash.

| Key                            | Layers involved                 | Result                                                                   |
| ------------------------------ | ------------------------------- | ------------------------------------------------------------------------ |
| `Ctrl+A`                       | tmux prefix, yazi               | Conflict: tmux eats it, so yazi select-all moved to `Alt+A`              |
| `Ctrl+S`, `Ctrl+R`             | yazi only                       | No kitty or tmux bind, passes through                                    |
| `Ctrl+C`, `Ctrl+Z`             | yazi only                       | No kitty or tmux bind, passes through                                    |
| `Ctrl+Shift+*` (kitty)         | kitty, yazi                     | Yazi uses plain keys or plain `Ctrl`, so no collision                    |
| `Shift+Up` / `Shift+Down`      | kitty, yazi                     | Kitty takes them for prompt jumps; yazi uses plain `Up` / `Down`         |
| `Ctrl+Shift+\`, `Ctrl+Shift+N` | kitty, tmux                     | Kitty splits and tmux splits are separate layers, no key collision       |
| `Ctrl+Tab`, `Cmd+W`            | kitty (Mac), yazi               | Yazi has no binding for either, no conflict                              |
| `Ctrl+Shift+1…4`               | kitty, yazi                     | Kitty uses ctrl+shift+digits; yazi uses plain digits `1…9`, no collision |
| `prefix h/j/k/l`, arrows       | tmux, yazi                      | tmux acts only after the prefix; yazi uses plain `h/j/k/l`, no collision |
| `Ctrl+h/j/k/l`                 | tmux (vim-tmux-navigator), yazi | Yazi does not use `Ctrl+h/j/k/l`, no collision                           |
| `v`, `y` in copy mode          | tmux copy-mode-vi, yazi         | Different panes and modes, no collision                                  |
| `prefix m`                     | tmux                            | Menus, unrelated to yazi                                                 |

### Select all in yazi: Alt+A

The tmux prefix is `Ctrl+A`, so tmux swallows it before yazi sees it. Yazi's stock select-all
(`Ctrl+A`) never fires while yazi runs in a tmux pane.

The fix lives in `home/shell/programs.nix` (`programs.yazi.keymap`): `Alt+A` is the sole custom key
override and runs `select_all --state=true`. Alt+A is free in kitty, tmux, and niri, and yazi's
defaults don't use it. Select-all with `Ctrl+A` stays unreachable in tmux, so use `Alt+A` instead.

### Verdict

One real collision: `Ctrl+A`, resolved for yazi by the `Alt+A` select-all above. Everything else is
layered and clean. Kitty binds start with `Ctrl+Shift`, tmux binds start with the `Ctrl+A` prefix,
and yazi uses plain keys or plain `Ctrl` keys that neither layer claims.

---

## Kitty

Custom binds from [`home/kitty-common.nix`](../home/kitty-common.nix). macOS extras come from
[`home/darwin/kitty.nix`](../home/darwin/kitty.nix). Full table in [kitty.md](kitty.md#keybindings).

| Keys                   | Action                           |
| ---------------------- | -------------------------------- |
| `Ctrl+Shift+T`         | New tab                          |
| `Ctrl+Shift+X`         | Close tab                        |
| `Ctrl+Shift+PageUp`    | Previous tab                     |
| `Ctrl+Shift+PageDown`  | Next tab                         |
| `Ctrl+Shift+1…4`       | Go to tab 1 to 4                 |
| `Ctrl+Shift+N`         | Split horizontally (cwd)         |
| `Ctrl+Shift+\`         | Split vertically (cwd)           |
| `Ctrl+Shift+←/→/↑/↓`   | Move focus to neighboring window |
| `Ctrl+Shift+F`         | Toggle stack layout (zoom)       |
| `Shift+↑` / `Shift+↓`  | Scroll to previous / next prompt |
| `⌘W` (Mac)             | Close tab                        |
| `Ctrl+Tab` (Mac)       | Next tab                         |
| `Ctrl+Shift+Tab` (Mac) | Previous tab                     |

---

## Tmux

Bindings from [`home/tmux.nix`](../home/tmux.nix). The prefix is `Ctrl+A`. Full list in
[tmux.md](tmux.md#keybindings).

| Keys                     | Action                          |
| ------------------------ | ------------------------------- |
| `Ctrl+A a`               | Send prefix through to the pane |
| `Ctrl+A Ctrl+A`          | Last window (not pass-through)  |
| `Ctrl+A h/j/k/l`, arrows | Select pane                     |
| `Ctrl+A \`               | Split horizontally              |
| `Ctrl+A v`               | Split vertically                |
| `Ctrl+A m`               | Tmux menus                      |
| copy-mode `v`            | Begin selection                 |
| copy-mode `y`            | Copy selection and cancel       |

---

## Yazi

Stock defaults except the `Alt+A` override, `[mgr]` normal mode. Rows are grouped by job.

### Navigation

| Keys                 | Action                 |
| -------------------- | ---------------------- |
| `h` / `Left`         | Leave parent directory |
| `l` / `Right`        | Enter directory        |
| `H`                  | Back in history        |
| `L`                  | Forward in history     |
| `j` / `k`, `Down/Up` | Move cursor down / up  |
| `gg`                 | Jump to top            |
| `G`                  | Jump to bottom         |

### Open

| Keys          | Action             |
| ------------- | ------------------ |
| `o` / `Enter` | Open               |
| `Shift+Enter` | Open interactively |

### Select

| Keys     | Action                                   |
| -------- | ---------------------------------------- |
| `Space`  | Toggle select and move down              |
| `Alt+A`  | Select all (`Ctrl+A` is the tmux prefix) |
| `Ctrl+R` | Invert selection                         |

### Clipboard

| Keys      | Action                      |
| --------- | --------------------------- |
| `y`       | Yank (copy)                 |
| `x`       | Cut                         |
| `p`       | Paste                       |
| `P`       | Paste, overwrite            |
| `Y` / `X` | Unyank (cancel copy or cut) |

### Delete and create

| Keys | Action                   |
| ---- | ------------------------ |
| `d`  | Move to trash            |
| `D`  | Delete permanently       |
| `r`  | Rename                   |
| `a`  | Create file or directory |

### Search and filter

| Keys      | Action                |
| --------- | --------------------- |
| `/`       | Smart find            |
| `?`       | Find previous         |
| `n` / `N` | Next / previous match |
| `s`       | fd search             |
| `S`       | ripgrep search        |
| `Ctrl+S`  | End search            |
| `f`       | Smart filter          |

### Tabs

| Keys      | Action                        |
| --------- | ----------------------------- |
| `t t`     | New tab                       |
| `t r`     | Rename tab                    |
| `[` / `]` | Switch to previous / next tab |
| `1…9`     | Switch to tab by number       |
| `{` / `}` | Swap tab left / right         |

### Shell and help

| Keys       | Action                  |
| ---------- | ----------------------- |
| `;`        | Shell, interactive      |
| `:`        | Shell, block until done |
| `~` / `F1` | Help                    |

### Quit

| Keys     | Action                    |
| -------- | ------------------------- |
| `q`      | Quit                      |
| `Q`      | Quit without changing cwd |
| `Ctrl+C` | Close                     |
| `Ctrl+Z` | Suspend                   |
