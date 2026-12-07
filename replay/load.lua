-- Leitura das runs gravadas no TerraSim ("Download run", arquivos .terrarun).
-- O formato está descrito em docs/formato-runs.md.

local json = require "replay.json"
local msg = require "terranet.msg"

local M = {}

M.DIR = "terra/runs"

local function read_file(path)
  if love and love.filesystem and love.filesystem.getInfo(path) then
    return assert(love.filesystem.read(path))
  end
  local f = assert(io.open(path, "rb"))
  local s = f:read("*a")
  f:close()
  return s
end

function M.list(dir)
  dir = dir or M.DIR
  local out = {}
  if love and love.filesystem then
    for _, f in ipairs(love.filesystem.getDirectoryItems(dir)) do
      if f:find("terrarun") then out[#out + 1] = dir .. "/" .. f end
    end
  else
    local sep = package.config:sub(1, 1)
    local cmd = sep == "\\" and ('dir /b "' .. dir:gsub("/", "\\") .. '"') or ('ls "' .. dir .. '"')
    local p = io.popen(cmd)
    for f in p:lines() do
      if f:find("terrarun") then out[#out + 1] = dir .. "/" .. f end
    end
    p:close()
  end
  table.sort(out)
  return out
end

-- Ids dos nós da grade, como no TerraSim: linha*10 + coluna (11, 12, ...).
function M.grid_ids(grid)
  local ids = {}
  for r = 1, grid.lines do
    local cols = grid.cols_a
    if grid.cols_b and grid.cols_b > 0 and r >= grid.start_b then cols = grid.cols_b end
    for c = 1, cols do ids[#ids + 1] = r * 10 + c end
  end
  return ids
end

-- Tira comentários do Céu-T para detectar o que o código realmente faz.
local function strip_comments(code)
  code = code:gsub("/%*.-%*/", "")
  code = code:gsub("//[^\n]*", "")
  return code
end

-- Qual versão do mini-projeto gerou a run (o código vem dentro dela).
function M.detect_variant(code)
  local c = strip_comments(code)
  local v = {
    fase = c:find("fase%s*%*%s*SLOT_MS") ~= nil,
    ack = c:find("emit%s+SEND_ACK") ~= nil,
    dedup = c:find("uOrig") ~= nil or c:find("rx%.seq%s*!=") ~= nil,
    pausa_por_no = c:find("PAUSA_RAIZ%)?ms") ~= nil or c:find("pausa%s*=%s*10") ~= nil,
  }
  local name
  if not v.fase and not v.ack then name = "esqueleto"
  elseif v.fase and v.ack and v.dedup then name = "v3e"
  elseif v.fase and v.pausa_por_no then name = "v2"
  elseif v.fase and not v.ack then name = "v1"
  else name = "outra" end
  v.name = name
  return v
end

function M.load(path)
  local d = json.decode(read_file(path))
  assert(d.format == "terrarun", path .. ": não é um terrarun")
  local meta = d.meta
  local run = {
    file = path,
    name = path:match("([^/\\]+)$"):gsub("%.terrarun.*$", ""),
    config = meta.config,
    grid = meta.grid,
    truncated = meta.truncated == true,
    code = d.code and d.code[1] and d.code[1].code or "",
    activation = {},   -- nó -> instante (ms do host) em que ficou ativo
    events = {},       -- leituras que chegaram à basestation, em ordem
    deploys = {},      -- textos dos eventos de deploy
  }
  run.ids = M.grid_ids(meta.grid)
  run.variant = M.detect_variant(run.code)

  for _, e in ipairs(d.log) do
    if e.type == "user_message" then
      local m = msg.decode(msg.appMsg, e.data)
      run.events[#run.events + 1] = {
        t = e.timestamp_ms,          -- ms do relógio do host
        source = e.source,           -- último salto (sempre a raiz, 11)
        type = e.msg_type,
        origin = m.origin, seq = m.seq, temp = m.temp, gen = m.gen,
      }
    elseif e.type == "deploy_event" then
      if e.node then
        run.activation[e.node] = e.timestamp_ms
      else
        run.deploys[#run.deploys + 1] = { t = e.timestamp_ms, level = e.level, text = e.text }
      end
    end
  end
  table.sort(run.events, function(a, b) return a.t < b.t end)
  local ev = run.events
  run.t0 = ev[1] and ev[1].t or 0
  run.duration_ms = ev[1] and (ev[#ev].t - ev[1].t) or 0
  return run
end

function M.load_all(dir)
  local runs = {}
  for _, p in ipairs(M.list(dir)) do runs[#runs + 1] = M.load(p) end
  return runs
end

return M
