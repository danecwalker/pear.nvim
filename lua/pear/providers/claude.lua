local M = {
  name = "claude",
  label = "Claude Code CLI (Pro/Max)",
}

local EFFORTS = {
  { id = "low", label = "low — Fast, light reasoning" },
  { id = "medium", label = "medium — Balanced speed & depth" },
  { id = "high", label = "high — Deeper analysis" },
  { id = "xhigh", label = "xhigh — Extra high reasoning" },
  { id = "max", label = "max — Maximum reasoning" },
}

local function read_settings_model()
  local path = vim.fn.expand("~/.claude/settings.json")
  if vim.fn.filereadable(path) ~= 1 then
    return nil
  end
  local ok, content = pcall(vim.fn.readfile, path)
  if not ok or not content then
    return nil
  end
  local dok, decoded = pcall(vim.json.decode, table.concat(content, "\n"))
  if dok and type(decoded) == "table" and type(decoded.model) == "string" and decoded.model ~= "" then
    return decoded.model
  end
  return nil
end

function M.is_available(cfg)
  local cmd = (cfg and cfg.cmd) or "claude"
  return vim.fn.executable(cmd) == 1
end

function M.default_model()
  return read_settings_model() or "sonnet"
end

function M.default_effort()
  return "low"
end

function M.list_efforts()
  return EFFORTS
end

function M.list_models(cfg, on_done)
  local items = {
    { id = "haiku", label = "haiku — Fast & lightweight" },
    { id = "sonnet", label = "sonnet — Balanced daily driver" },
    { id = "opus", label = "opus — Highest capability" },
  }
  local configured = (cfg and cfg.model) or read_settings_model()
  if configured then
    local seen = false
    for _, it in ipairs(items) do
      if it.id == configured then
        seen = true
        break
      end
    end
    if not seen then
      table.insert(items, 1, { id = configured, label = configured .. " (configured)" })
    end
  end
  vim.schedule(function()
    on_done(nil, items)
  end)
end

function M.complete(prompt_text, cfg, on_done)
  local cmd = (cfg and cfg.cmd) or "claude"
  local args = {
    cmd,
    "-p",
    "--output-format",
    "text",
    "--no-session-persistence",
  }
  if cfg and cfg.model and cfg.model ~= "" then
    table.insert(args, "--model")
    table.insert(args, cfg.model)
  end
  if cfg and cfg.effort and cfg.effort ~= "" then
    table.insert(args, "--effort")
    table.insert(args, cfg.effort)
  end
  if cfg and cfg.extra_args then
    vim.list_extend(args, cfg.extra_args)
  end

  local handle = vim.system(args, {
    stdin = prompt_text,
    text = true,
    timeout = (cfg and cfg.timeout_ms) or 45000,
  }, function(res)
    vim.schedule(function()
      if res.signal and res.signal ~= 0 then
        on_done("cancelled", nil)
      elseif res.code ~= 0 then
        local msg = (res.stderr and res.stderr ~= "" and res.stderr) or ("claude exited with code " .. tostring(res.code))
        on_done(vim.trim(msg), nil)
      else
        on_done(nil, vim.trim(res.stdout or ""))
      end
    end)
  end)

  return {
    cancel = function()
      pcall(function()
        handle:kill("sigterm")
      end)
    end,
  }
end

return M
