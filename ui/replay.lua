-- Modo replay: reproduz uma run real do TerraSim como fluxo de eventos e
-- compara com o gêmeo. A comparação roda numa corrotina, uma semente por
-- frame, para a janela não travar (as corrotinas servem à UI também).
local load = require "replay.load"
local metrics = require "replay.metrics"
local compare = require "replay.compare"

local R = {}
R.__index = R

function R.new()
  local r = setmetatable({ files = load.list(), idx = 1, cache = {} }, R)
  -- começa na v3e 8x8, a mais interessante
  for i, f in ipairs(r.files) do
    if f:find("v3e_fase_ack_dedup1_8x8%.") then r.idx = i end
  end
  return r
end

function R:select(delta)
  self.idx = (self.idx - 1 + delta) % #self.files + 1
  self:open()
end

function R:open()
  local path = self.files[self.idx]
  local run = self.cache[path]
  if not run then
    run = load.load(path)
    run.metrics = metrics.for_run(run)
    self.cache[path] = run
  end
  self.run = run
  self.scale = run.metrics.scale
  self.t = 0             -- ms de host desde a primeira leitura
  self.ptr = 0           -- eventos já reproduzidos
  self.node = {}
  self.nodes = {}
  for _, id in ipairs(run.ids) do
    self.node[id] = { count = 0, delivery = nil, seen = {}, lo = math.huge, hi = -math.huge, n = 0 }
    self.nodes[#self.nodes + 1] = { id = id, gx = id % 10, gy = math.floor(id / 10) }
  end
  self.cmp, self.cmp_co, self.cmp_progress = nil, nil, 0
  return run
end

-- avança a reprodução; now_real para o brilho dos nós
function R:update(dt_ms, now_real)
  local run = self.run
  if not run then return end
  self.t = math.min(self.t + dt_ms, run.duration_ms + 2000)
  local t_abs = run.t0 + self.t
  local ev = run.events
  while self.ptr < #ev and ev[self.ptr + 1].t <= t_abs do
    self.ptr = self.ptr + 1
    local e = ev[self.ptr]
    local s = self.node[e.origin]
    if s then
      s.count = s.count + 1
      s.flash = now_real
      if not s.seen[e.seq] then
        s.seen[e.seq] = true
        s.n = s.n + 1
      end
      if e.seq < s.lo then s.lo = e.seq end
      if e.seq > s.hi then s.hi = e.seq end
      s.delivery = s.n / (s.hi - s.lo + 1)
    end
  end
  if self.cmp_co then
    local ok, err = coroutine.resume(self.cmp_co)
    if not ok then
      self.cmp_err = tostring(err)
      self.cmp_co = nil
    elseif coroutine.status(self.cmp_co) == "dead" then
      self.cmp_co = nil
    end
  end
end

-- métricas do que já foi reproduzido
function R:partial_metrics()
  local run = self.run
  if not run or self.ptr == 0 then return nil end
  local sub = {}
  for i = 1, self.ptr do sub[i] = run.events[i] end
  return metrics.compute(sub, { scale = self.scale, ids = run.ids })
end

-- C: compara a run com N sementes do gêmeo, uma por frame
function R:start_compare(n)
  if not self.run or self.cmp_co then return end
  n = n or 12
  self.cmp_n = n
  local run = self.run
  self.cmp, self.cmp_progress, self.cmp_err = nil, 0, nil
  self.cmp_co = coroutine.create(function()
    local res = compare.compare(run, { n = n, on_progress = function(i)
      self.cmp_progress = i / n
      coroutine.yield()
    end })
    self.cmp = res
  end)
end

function R:time_of(e)
  return (e.t - self.run.t0) / 1000
end

return R
