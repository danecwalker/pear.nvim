local detect = require("pear.providers.detect")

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

local function bin(cfg)
  return detect.find_bin((cfg and cfg.cmd) or "claude")
end

local function read_settings_model()
  local decoded = detect.read_json_cached("~/.claude/settings.json")
  if decoded and type(decoded.model) == "string" and decoded.model ~= "" then
    return decoded.model
  end
  return nil
end

function M.is_available(cfg)
  return bin(cfg) ~= nil
end

function M.status(cfg)
  local path = bin(cfg)
  local auth = detect.check_auth_files({
    "~/.claude/.credentials.json",
    "~/.claude/settings.json",
  })
  return {
    available = path ~= nil,
    path = path,
    configured = auth,
    note = auth and "configured" or "run `claude` to sign in",
  }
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

---@param prompt_text string
---@param cfg? table
---@param on_done fun(err: string|nil, text: string|nil)
---@param on_chunk? fun(accumulated_text: string)
function M.complete(prompt_text, cfg, on_done, on_chunk)
  local exe = bin(cfg)
  if not exe then
    vim.schedule(function()
      on_done("claude not found", nil)
    end)
    return nil
  end

  local streaming = type(on_chunk) == "function"
  local args = { exe, "-p", "--no-session-persistence" }
  if streaming then
    vim.list_extend(args, { "--output-format", "stream-json", "--include-partial-messages", "--verbose" })
  else
    vim.list_extend(args, { "--output-format", "text" })
  end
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

  local partial = ""
  local result_text = nil
  local line_buf = ""

  local function handle_stream_chunk(data)
    if not data or data == "" then
      return
    end
    line_buf = line_buf .. data
    while true do
      local nl = line_buf:find("\n", 1, true)
      if not nl then
        break
      end
      local line = line_buf:sub(1, nl - 1)
      line_buf = line_buf:sub(nl + 1)
      if line ~= "" then
        local ok, ev = pcall(vim.json.decode, line)
        if ok and type(ev) == "table" then
          if ev.type == "stream_event" and type(ev.event) == "table" then
            local delta = ev.event.delta
            if type(delta) == "table" and delta.type == "text_delta" and type(delta.text) == "string" then
              partial = partial .. delta.text
              vim.schedule(function()
                on_chunk(partial)
              end)
            end
          elseif ev.type == "result" and type(ev.result) == "string" then
            result_text = ev.result
          end
        end
      end
    end
  end

  local handle = vim.system(args, {
    stdin = prompt_text,
    text = true,
    timeout = (cfg and cfg.timeout_ms) or 60000,
    stdout = streaming and function(_, data)
      if data then
        handle_stream_chunk(data)
      end
    end or nil,
  }, function(res)
    vim.schedule(function()
      if res.signal and res.signal ~= 0 then
        on_done("cancelled", nil)
      elseif res.code ~= 0 then
        local msg = (res.stderr and res.stderr ~= "" and res.stderr) or ("claude exited with code " .. tostring(res.code))
        on_done(vim.trim(msg), nil)
      elseif streaming then
        if line_buf ~= "" then
          handle_stream_chunk("\n")
        end
        local final = result_text or partial
        on_done(nil, vim.trim(final))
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
