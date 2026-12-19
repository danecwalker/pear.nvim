-- Cached, path-aware local AI agent discovery.
-- Avoids calling `vim.fn.executable` or reading config files on every
-- statusline redraw, and checks common CLI install dirs even when Neovim
-- was launched with a minimal GUI PATH.
local M = {}

local uv = vim.uv or vim.loop

local EXTRA_BIN_DIRS = {
  "~/.local/bin",
  "~/.opencode/bin",
  "~/.grok/bin",
  "~/.cargo/bin",
  "~/.bun/bin",
  "~/.deno/bin",
  "~/.npm-global/bin",
  "/opt/homebrew/bin",
  "/usr/local/bin",
}

---@type table<string, { path: string|nil, configured: boolean, auth_note: string|nil }>
local bin_cache = {}
---@type table<string, { mtime: number, data: any }>
local file_cache = {}
---@type table<string, boolean|nil>
local endpoint_cache = {}

local function file_exists(path)
  local st = uv.fs_stat(vim.fn.expand(path))
  return st ~= nil
end

local function is_exec_file(path)
  local st = uv.fs_stat(path)
  if not st or st.type ~= "file" then
    return false
  end
  -- bit 0o111 (any exec bit)
  return (st.mode % 512) >= 64 or vim.fn.executable(path) == 1
end

---Locate an executable by checking PATH first, then common user bin dirs.
---@param cmd string
---@return string|nil
function M.find_bin(cmd)
  if not cmd or cmd == "" then
    return nil
  end
  if bin_cache[cmd] ~= nil then
    return bin_cache[cmd].path
  end

  local found = nil
  if cmd:find("/", 1, true) then
    local expanded = vim.fn.expand(cmd)
    if vim.fn.executable(expanded) == 1 then
      found = expanded
    end
  else
    local ep = vim.fn.exepath(cmd)
    if ep and ep ~= "" then
      found = ep
    else
      for _, dir in ipairs(EXTRA_BIN_DIRS) do
        local candidate = vim.fn.expand(dir) .. "/" .. cmd
        if is_exec_file(candidate) and vim.fn.executable(candidate) == 1 then
          found = candidate
          break
        end
      end
    end
  end

  bin_cache[cmd] = { path = found }
  return found
end

---Check if any of the given config/auth files exist.
---@param paths string[]
---@return boolean, string|nil
function M.check_auth_files(paths)
  if not paths or #paths == 0 then
    return true, nil
  end
  for _, p in ipairs(paths) do
    if file_exists(p) then
      return true, p
    end
  end
  return false, nil
end

---Read and cache a text file by mtime so repeated statusline redraws stay O(1).
---@param path string
---@return string[]|nil
function M.read_lines_cached(path)
  local expanded = vim.fn.expand(path)
  local st = uv.fs_stat(expanded)
  if not st then
    file_cache[expanded] = nil
    return nil
  end
  local mtime = st.mtime and st.mtime.sec or 0
  local cached = file_cache[expanded]
  if cached and cached.mtime == mtime then
    return cached.data
  end
  local ok, lines = pcall(vim.fn.readfile, expanded)
  if not ok or type(lines) ~= "table" then
    return nil
  end
  file_cache[expanded] = { mtime = mtime, data = lines }
  return lines
end

---Read and cache a JSON file by mtime.
---@param path string
---@return table|nil
function M.read_json_cached(path)
  local expanded = vim.fn.expand(path)
  local key = "json:" .. expanded
  local st = uv.fs_stat(expanded)
  if not st then
    file_cache[key] = nil
    return nil
  end
  local mtime = st.mtime and st.mtime.sec or 0
  local cached = file_cache[key]
  if cached and cached.mtime == mtime then
    return cached.data
  end
  local ok, lines = pcall(vim.fn.readfile, expanded)
  if not ok or type(lines) ~= "table" then
    return nil
  end
  local dok, decoded = pcall(vim.json.decode, table.concat(lines, "\n"))
  if not dok or type(decoded) ~= "table" then
    return nil
  end
  file_cache[key] = { mtime = mtime, data = decoded }
  return decoded
end

---Probe an HTTP endpoint asynchronously (e.g. Ollama `/api/tags`) and cache result.
---@param url string
---@param on_done? fun(reachable: boolean)
---@return boolean|nil  cached reachability, or nil if not probed yet
function M.probe_endpoint(url, on_done)
  if endpoint_cache[url] ~= nil then
    if on_done then
      vim.schedule(function()
        on_done(endpoint_cache[url])
      end)
    end
    return endpoint_cache[url]
  end
  if vim.fn.executable("curl") ~= 1 then
    endpoint_cache[url] = false
    if on_done then
      vim.schedule(function()
        on_done(false)
      end)
    end
    return false
  end
  vim.system(
    { "curl", "-fsS", "--max-time", "0.4", url },
    { text = true, timeout = 1200 },
    function(res)
      local ok = res ~= nil and res.code == 0
      endpoint_cache[url] = ok
      if on_done then
        vim.schedule(function()
          on_done(ok)
        end)
      end
    end
  )
  return nil
end

function M.get_endpoint_status(url)
  return endpoint_cache[url]
end

---Clear all detection/file caches so the next lookup re-scans the machine.
function M.refresh()
  bin_cache = {}
  file_cache = {}
  endpoint_cache = {}
end

return M
