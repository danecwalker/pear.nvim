# pear.nvim

Minimal, on-demand AI pair programmer for Neovim (**0.10+**) powered by the local
AI CLIs you already have installed — zero API keys, zero background usage burn.

## Highlights

- **Quiet single-pane floating chat** (Concept A): centered rounded overlay blended
  with your editor background, colored `▎` gutters (blue = you, green = pear),
  split top border (`● pear · file:line` / `model effort`), inline diff cards,
  auto-growing multi-line prompt bar, and `<Up>`/`<Down>` prompt history.
- **Toggleable preview pane (`<C-o>`)**: live syntax-highlighted attached code
  or unified diff preview.
- **Safe patching**: snapshots original lines, fuzzy re-anchors shifted hunks
  (±25 lines), and refuses to overwrite modified lines.
- **Cached, path-aware agent detection**: checks `PATH` plus common user bin dirs
  (`~/.local/bin`, `~/.opencode/bin`, `~/.grok/bin`, `/opt/homebrew/bin`, …),
  caches binaries & config metadata by mtime, and probes Ollama asynchronously.
- **Live streaming** for `claude` (`stream-json` partial chunks), throttled for
  smooth redraws. First `<C-c>` cancels an in-flight reply; second closes.

## Supported agents

Auto-detected in order: `claude`, `codex`, `agy`, `opencode`, `grok`, `copilot`,
`gemini`, `ollama`.

Run `:checkhealth pear` to inspect detected binaries and auth status, or
`:PearRefresh` to re-scan.

## Setup

```lua
require("pear").setup({
  provider = "auto",
  keymaps = {
    enabled = true,
    sidecar = "<leader>pt",
    ask = "<leader>pk",
    review = "<leader>pr",
    apply = "<leader>pa",
  },
})
```

### Inside the floating chat

| Key | Mode | Action |
| --- | ---- | ------ |
| `<CR>` | `i` / `n` (prompt) | Send message |
| `<C-j>` | `i` (prompt) | Insert newline (prompt auto-grows up to 5 rows) |
| `<Up>` / `<Down>` | `i` / `n` (prompt) | Cycle sent prompt history |
| `<C-k>` | `i` / `n` (prompt) | Focus chat feed |
| `i` / `<CR>` | `n` (chat) | Focus prompt bar |
| `<C-o>` | `i` / `n` | Toggle context/diff preview pane |
| `<C-a>` | `i` / `n` (`a` in chat) | Apply latest suggested patch |
| `<C-r>` | `i` / `n` (`r` in chat) | Review attached code / selection |
| `<C-g>` | `i` / `n` (`m` in chat) | Pick model (`<C-g>` avoids `<C-m>`/`<CR>` clash) |
| `<C-e>` | `i` / `n` (`e` in chat) | Pick reasoning effort |
| `<C-p>` | `i` / `n` (`p` in chat) | Pick agent |
| `<C-l>` | `i` / `n` (`c` in chat) | Clear chat |
| `<C-c>` | `i` / `n` (`q` / `<Esc>` in Normal) | Cancel streaming reply, or close |

## Commands

`:PearToggle`, `:PearAsk`, `:PearReview`, `:PearApply`, `:PearProvider`,
`:PearModel`, `:PearEffort`, `:PearRefresh`, `:checkhealth pear`.
