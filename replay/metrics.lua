-- Métricas da basestation, com a MESMA definição para a run real e o gêmeo.
--
-- Entrada: lista de leituras { t, origin, seq, gen } na ordem de chegada.
--   t   = instante da chegada (ms do host na run real; ticks no gêmeo)
--   gen = getTime() do nó na geração (ticks)
--
-- Entrega (definição do relatório do mini-projeto): por nó, seqs distintos
-- recebidos ÷ (maior seq − menor seq + 1); a entrega da rede é a média entre
-- os nós. Funciona com log cortado, porque só olha a janela que apareceu.
--
-- Latência relativa (também do relatório): por nó, (chegada − gen) menos o
-- menor valor daquele nó. Os relógios dos nós não estão alinhados com o do
-- host, então só a diferença faz sentido.
--
-- Escala do relógio: o gen avança 10001 ticks por período de 10 s, enquanto o
-- host registra ~9792 ms. Com 1,024 (o 1/1024 s nominal) sobra um drift de
-- ~27 ticks por período, que se soma à latência. Por isso a escala é estimada
-- de cada run (clock_scale); a nominal fica disponível para comparar com o
-- relatório.

local M = {}

M.NOMINAL_SCALE = 1.024

local function sorted_copy(t)
  local c = {}
  for i = 1, #t do c[i] = t[i] end
  table.sort(c)
  return c
end

function M.percentile(sorted, p)
  local n = #sorted
  if n == 0 then return 0 end
  local i = math.floor(p * (n - 1) + 0.5) + 1
  return sorted[math.min(n, math.max(1, i))]
end

function M.mean_std(xs)
  local n = #xs
  if n == 0 then return 0, 0 end
  local s = 0
  for i = 1, n do s = s + xs[i] end
  local mean = s / n
  local v = 0
  for i = 1, n do v = v + (xs[i] - mean) ^ 2 end
  return mean, n > 1 and math.sqrt(v / (n - 1)) or 0
end

local function by_node(events)
  local nodes = {}
  for _, e in ipairs(events) do
    local n = nodes[e.origin]
    if not n then
      n = { list = {} }
      nodes[e.origin] = n
    end
    n.list[#n.list + 1] = e
  end
  return nodes
end

-- Ticks do nó por ms do host: mediana, entre os nós, da inclinação gen × t.
function M.clock_scale(events)
  local slopes = {}
  for _, n in pairs(by_node(events)) do
    local a, b = n.list[1], n.list[#n.list]
    if #n.list >= 3 and b.t > a.t then slopes[#slopes + 1] = (b.gen - a.gen) / (b.t - a.t) end
  end
  if #slopes == 0 then return M.NOMINAL_SCALE end
  return M.percentile(sorted_copy(slopes), 0.5)
end

-- opts.scale: ticks por unidade de t (1 no gêmeo; estimada na run real)
-- opts.ids:   todos os nós esperados (quem nunca chegou conta como 0%)
-- opts.depth: nó -> profundidade, para a entrega por profundidade
function M.compute(events, opts)
  opts = opts or {}
  local scale = opts.scale or 1
  local nodes = by_node(events)
  local r = { per_node = {}, dups = 0, received = #events }

  local deliveries, lats = {}, {}
  local ids = opts.ids
  if not ids then
    ids = {}
    for id in pairs(nodes) do ids[#ids + 1] = id end
    table.sort(ids)
  end
  for _, id in ipairs(ids) do
    local n = nodes[id]
    local d = 0
    if n then
      local seen, cnt, lo, hi = {}, 0, math.huge, -math.huge
      local minlat = math.huge
      for _, e in ipairs(n.list) do
        if seen[e.seq] then
          r.dups = r.dups + 1
        else
          seen[e.seq] = true
          cnt = cnt + 1
        end
        if e.seq < lo then lo = e.seq end
        if e.seq > hi then hi = e.seq end
        local l = e.t * scale - e.gen
        if l < minlat then minlat = l end
      end
      d = cnt / (hi - lo + 1)
      for _, e in ipairs(n.list) do lats[#lats + 1] = e.t * scale - e.gen - minlat end
    end
    r.per_node[id] = d
    deliveries[#deliveries + 1] = d
  end
  r.delivery = (M.mean_std(deliveries))
  r.worst = 1
  for _, d in ipairs(deliveries) do if d < r.worst then r.worst = d end end

  table.sort(lats)
  r.lat_median = M.percentile(lats, 0.5)
  r.lat_p90 = M.percentile(lats, 0.9)

  if #events > 1 then
    local span = (events[#events].t - events[1].t) * scale / 1000
    r.duration_s = span
    r.per_minute = span > 0 and (#events / span * 60) or 0
  else
    r.duration_s, r.per_minute = 0, 0
  end

  if opts.depth then
    local sum, cnt = {}, {}
    for id, d in pairs(r.per_node) do
      local h = opts.depth[id]
      if h then
        sum[h] = (sum[h] or 0) + d
        cnt[h] = (cnt[h] or 0) + 1
      end
    end
    r.by_depth = {}
    for h, s in pairs(sum) do r.by_depth[h] = s / cnt[h] end
  end
  return r
end

-- Atalho para uma run carregada por replay/load.
function M.for_run(run, nominal)
  local scale = nominal and M.NOMINAL_SCALE or M.clock_scale(run.events)
  local r = M.compute(run.events, { scale = scale, ids = run.ids })
  r.scale = scale
  return r
end

return M
