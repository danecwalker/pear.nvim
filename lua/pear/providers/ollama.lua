local detect = require("pear.providers.detect")

local M = {
  name = "ollama",
  label = "Ollama / Local OpenAI-compatible Endpoint",
}

local function tags_url(cfg)
  local endpoint = (cfg and cfg.endpoint) or "http://127.0.0.1:11434/v1/chat/completions"
  local base = endpoint:match("^(https?://[^/]+)")
  return base and (base .. "/api/tags") or endpoint
end

function M.refresh(cfg)
  detect.probe_endpoint(tags_url(cfg))
end

function M.is_available(cfg)
  if not detect.find_bin("curl") then
    return false
  end
  local url = tags_url(cfg)
  local reachable = detect.get_endpoint_status(url)
  if reachable == nil then
    -- Kick off a non-blocking reachability probe for next check
    detect.probe_endpoint(url)
    return false
  end
  return reachable == true
end

function M.status(cfg)
  local has_curl = detect.find_bin("curl") ~= nil
  local has_cli = detect.find_bin("ollama") ~= nil
  local reachable = detect.get_endpoint_status(tags_url(cfg))
  if not has_curl then
    return { available = false, path = nil, configured = false, note = "curl not found" }
  end
  if reachable == nil then
    detect.probe_endpoint(tags_url(cfg))
  end
  return {
    available = reachable == true,
    path = has_cli and detect.find_bin("ollama") or (cfg and cfg.endpoint),
    configured = reachable == true,
    note = reachable == true and "server reachable" or (has_cli and "daemon not running" or "not reachable"),
  }
end

function M.default_model(cfg)
  return (cfg and cfg.model) or "qwen2.5-coder:7b"
end

function M.list_efforts()
  return {
    { id = "low", label = "low" },
    { id = "medium", label = "medium" },
    { id = "high", label = "high" },
  }
end

function M.list_models(cfg, on_done)
  if vim.fn.executable("ollama") ~= 1 then
    vim.schedule(function()
      on_done(nil, { { id = M.default_model(cfg), label = M.default_model(cfg) } })
    end)
    return
  end
  vim.system({ "ollama", "list" }, { text = true, timeout = 8000 }, function(res)
    vim.schedule(function()
      local items = {}
      if res.code == 0 and res.stdout then
        for i, line in ipairs(vim.split(res.stdout, "\n", { plain = true })) do
          if i > 1 and line ~= "" then
            local name = line:match("^(%S+)")
            if name then
              table.insert(items, { id = name, label = name })
            end
          end
        end
      end
      if #items == 0 then
        table.insert(items, { id = M.default_model(cfg), label = M.default_model(cfg) })
      end
      on_done(nil, items)
    end)
  end)
end

function M.complete(prompt_text, cfg, on_done)
  local endpoint = (cfg and cfg.endpoint) or "http://127.0.0.1:11434/v1/chat/completions"
  local model = (cfg and cfg.model) or "qwen2.5-coder:7b"

  local payload = {
    model = model,
    temperature = 0.2,
    messages = {
      { role = "user", content = prompt_text },
    },
  }
  if cfg and cfg.effort and cfg.effort ~= "" then
    payload.reasoning_effort = cfg.effort
  end
  local body = vim.json.encode(payload)

  local args = {
    "curl",
    "-sS",
    "-X",
    "POST",
    endpoint,
    "-H",
    "Content-Type: application/json",
  }
  if cfg and cfg.api_key and cfg.api_key ~= "" then
    table.insert(args, "-H")
    table.insert(args, "Authorization: Bearer " .. cfg.api_key)
  end
  table.insert(args, "-d")
  table.insert(args, body)

  local handle = vim.system(args, {
    text = true,
    timeout = (cfg and cfg.timeout_ms) or 45000,
  }, function(res)
    vim.schedule(function()
      if res.signal and res.signal ~= 0 then
        on_done("cancelled", nil)
        return
      end
      if res.code ~= 0 then
        on_done(vim.trim(res.stderr or ("curl exited with code " .. tostring(res.code))), nil)
        return
      end
      local ok, decoded = pcall(vim.json.decode, res.stdout or "")
      if not ok or type(decoded) ~= "table" then
        on_done("invalid JSON from ollama endpoint", nil)
        return
      end
      local content = decoded.choices and decoded.choices[1] and decoded.choices[1].message and decoded.choices[1].message.content
      if not content then
        on_done(decoded.error and decoded.error.message or "empty completion from ollama", nil)
        return
      end
      on_done(nil, vim.trim(content))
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
