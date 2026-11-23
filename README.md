# 🍐 pear.nvim

An ambient AI pair programmer for Neovim (>= 0.10) powered by the AI subscription CLIs already logged in on your machine — **zero extra API keys**.

## How It Works

`pear.nvim` combines two low-friction TUIs:

1. **Ambient Whisper (default)** — Silently watches your buffer on `InsertLeave`, `CursorHold`, and `BufWritePost` (debounced). When it spots a genuine bug, edge case, or security issue, it drops a subtle sign-column glyph (`🍐`) and end-of-line virtual text. Press `<leader>pp` to peek a floating card with a real unified diff (`DiffAdd`/`DiffDelete`), `a` to apply, or `s` to escalate into the Sidecar.
2. **Sidecar Split (on-demand)** — Press `<leader>pt` to dock a live pair-programming split on the right (`35%` width) with multi-turn discussion, real unified diffs, one-keystroke apply (`a`), and interactive pickers for model (`m`), effort (`e`), and agent (`p`).

## Supported Local Providers

Auto-detected in order (`provider = "auto"`), with dynamic model & effort discovery from your local CLI configs/caches:

- **`claude`** — Claude Code CLI (Claude Pro / Max)
- **`codex`** — OpenAI Codex CLI (ChatGPT Plus / Pro; reads `~/.codex/models_cache.json` & `config.toml`)
- **`agy`** — Antigravity CLI (Gemini; reads `agy models` & settings)
- **`gemini`** — Gemini CLI
- **`ollama`** — Local Ollama (`ollama list`) or any OpenAI-compatible `/v1/chat/completions` endpoint

Run `:checkhealth pear` to verify which local providers are detected.

## Installation

### `vim.pack` (Neovim 0.12+)

```lua
vim.pack.add({
  { src = "https://github.com/danecwalker/pear.nvim" },
})

require("pear").setup({
  provider = "auto", -- "auto" | "claude" | "codex" | "agy" | "gemini" | "ollama"
  mode = "watching", -- "watching" | "quiet"
})
```

### `lazy.nvim`

```lua
{
  "danecwalker/pear.nvim",
  event = "VeryLazy",
  opts = {
    provider = "auto",
    mode = "watching",
    providers = {
      claude = { model = nil, effort = "low" },
      codex = { model = nil, effort = "low" },
      agy = { model = nil, effort = "low" },
    },
    trigger = {
      events = { "InsertLeave", "CursorHold", "BufWritePost" },
      debounce_ms = 1200,
    },
    ui = {
      whisper = { sign = "🍐", border = "rounded" },
      sidecar = { width = 0.35, position = "right" },
    },
  },
}
```

## Commands & Default Keymaps

| Command | Default Key | Action |
| :--- | :--- | :--- |
| `:PearPeek` | `<leader>pp` | Peek Ambient Whisper floating card (`a` apply, `s` Sidecar, `x` dismiss) |
| `:PearApply` | `<leader>pa` | Apply active suggestion patch directly |
| `:PearDismiss` | `<leader>px` | Dismiss active whisper |
| `:PearToggle` | `<leader>pt` | Toggle Sidecar split (`i` ask, `a` apply, `r` review, `m` model, `e` effort, `p` agent, `c` clear, `q` close) |
| `:PearReview` | `<leader>pr` | Force review current buffer right now |
| `:PearAsk [q]` | `<leader>pk` | Prompt and ask pear in Sidecar |
| `:PearWatch` / `:PearQuiet` | `<leader>pm` | Toggle `watching` / `quiet` mode |
| `:PearModel [id]` | — | Pick or set model for the active agent |
| `:PearEffort [level]` | — | Pick or set reasoning effort for the active agent |
| `:PearProvider [name]` | — | Pick or set active local AI agent |

## Statusline (`lualine.nvim`)

```lua
local function subtle_fg()
  local hl = vim.api.nvim_get_hl(0, { name = "Comment", link = false })
  return hl and hl.fg and { fg = string.format("#%06x", hl.fg) } or nil
end

sections = {
  lualine_x = {
    {
      function()
        local p = require("pear").status_parts()
        return "🍐 " .. p.model
      end,
      padding = { left = 1, right = 0 },
    },
    {
      function()
        local p = require("pear").status_parts()
        local bits = {}
        if p.effort then table.insert(bits, p.effort) end
        if p.state then table.insert(bits, p.state) end
        return table.concat(bits, " ")
      end,
      color = subtle_fg,
      padding = { left = 1, right = 1 },
    },
  },
}
```
