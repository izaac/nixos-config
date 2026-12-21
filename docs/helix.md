# Helix (Mac only)

> **Hosts**: Mac only **Defined in**: [`home/darwin/helix.nix`](../home/darwin/helix.nix)

Helix is a side install on the Mac, launched with `hx`. Neovim stays the default editor: `$EDITOR`,
`git`, `gh`, and existing aliases still open LazyVim. The module is imported only by
[`hosts/Mac/configuration.nix`](../hosts/Mac/configuration.nix), so Linux hosts are untouched.

The goal is to learn native Helix, not remap it into Vim. Helix is selection-first: motions select,
then operators act on the selection, and selections can be multiple at once. Only `+` and `-` are
added for increment/decrement in normal and select mode; native `C-a`/`C-x` remain. Everything else
keeps Helix defaults, including `Space`, selection verbs, `gc`, `%`, and `Ctrl-s`; all native window
keys remain untouched.

The colorscheme is built-in Catppuccin Mocha (`catppuccin_mocha`) to match Kitty, tmux, and LazyVim.
Tools come from three sources:

- Helix wrapper (`programs.helix.extraPackages`): `gofumpt`, `vtsls`, `pyright`, `ruff`, `prettier`.
- Shared user PATH: `nixd`, `alejandra`, `gopls`, `taplo`.
- Homebrew: `marksman` (prebuilt, avoids building the .NET SDK).

Language servers and formatters: Nix uses `nixd` + `alejandra`; Go uses `gopls` + `gofumpt`;
JS/TS/JSX/TSX uses `vtsls` + `prettier`; Python uses `pyright` + `ruff` (`ruff format` as
formatter); Markdown uses `marksman` + `prettier`; TOML uses `taplo`. Auto-format runs on save for
those languages.

## LazyVim to Helix

| Task                      | LazyVim habit             | Native Helix                                         |
| :------------------------ | :------------------------ | :--------------------------------------------------- |
| File picker               | `Space Space` / `Space f` | `Space f` (workspace root), `Space F` (cwd)          |
| Buffer picker             | `Space ,`                 | `Space b`                                            |
| Changed files             | `Space gg` / lazygit      | `Space g` (changed file picker)                      |
| Workspace search          | `Space /`                 | `Space /`                                            |
| Document symbols          | `Space ss`                | `Space s`                                            |
| Workspace symbols         | `Space sS`                | `Space S`                                            |
| Document diagnostics      | `Space cd`                | `Space d`                                            |
| Workspace diagnostics     | `Space cD`                | `Space D`                                            |
| Code action               | `Space ca`                | `Space a`                                            |
| Rename symbol             | `Space cr`                | `Space r`                                            |
| Hover docs                | `K`                       | `Space k`                                            |
| Comment toggle            | `gcc`                     | `Space c` (or `Ctrl-c`)                              |
| Clipboard yank/paste      | `y` / `p` with `+`        | `Space y` / `Space p` (default yank register is `+`) |
| Split/window menu         | `Ctrl-w ...`              | `Space w ...`, with `Ctrl-w h/j/k/l` for split focus |
| Jumplist picker           | `Ctrl-o` / Telescope      | `Space j`                                            |
| Definition / references   | `gd` / `gr`               | `gd` / `gr`                                          |
| Next / previous buffer    | `]b` / `[b`               | `gn` / `gp`                                          |
| Increment / decrement     | `Ctrl-a` / `Ctrl-x`       | `Ctrl-a` / `Ctrl-x`, plus `+` / `-`                  |
| Select line / all / regex | `V` / `ggVG` / visual     | `x` / `%` / `s` and `S`                              |

There is no safe direct parity in the current nixpkgs Helix pin (25.07.1) for lazygit integration,
hunk staging or blame UI, session management, Telescope extensions, full dot repeat or macros, or a
persistent file tree. Use terminal tools where appropriate: lazygit or `git` in a tmux/zellij pane
for staging, blame, and history; tmux/zellij for sessions; Helix pickers and `Space g` for files,
symbols, and changes. For external file changes run `:reload`; after a Home Manager rebuild run
`:config-reload`.

## 1-2 week trial checklist

- [ ] LSP: hover, definitions, references, diagnostics, completion, rename, and code actions in Nix,
      Go, JS/TS/JSX/TSX, Python, Markdown, and TOML.
- [ ] Format on save: confirm `alejandra`, `gofumpt`, `prettier`, `ruff format`, and `taplo format`.
- [ ] Pickers: `Space f`, `Space F`, `Space b`, `Space /`, `Space s`, `Space S`, `Space g`,
      `Space j`.
- [ ] Splits: open, focus, resize, and close with `Space w` and `Ctrl-w h/j/k/l`.
- [ ] Git: inspect changed files with `Space g`, stage or blame with lazygit/`git`, and check diffs.
- [ ] Clipboard: yank to `+` and paste from the system clipboard across terminal apps.
- [ ] Large files: open large Nix/TS files and the repo root; check response and LSP startup.
- [ ] Reload: test `:reload` after an external edit and `:config-reload` after a rebuild.
- [ ] Note rough edges before deciding whether to keep Helix as a daily driver or occasional side
      tool.

## References

- Official Helix docs: <https://docs.helix-editor.com/>,
  [keymap](https://docs.helix-editor.com/keymap.html),
  [languages](https://docs.helix-editor.com/languages.html)
- Julia Evans,
  [Notes on switching to Helix from Vim](https://jvns.ca/blog/2025/10/10/notes-on-switching-to-helix-from-vim/)
- Felix Knorr, [Helix review](https://felix-knorr.net/posts/2025-03-16-helix-review.html)
- Will Hbr, [From Vim to Helix](https://willhbr.net/2026/06/03/from-vim-to-helix)
- Davide Eisinger, [A month with Helix](https://davideisinger.com/journal/a-month-with-helix)
