-- Gêmeo × run real: roda o gêmeo N vezes (sementes diferentes) na mesma grade
-- e versão da run e vê se a métrica real cai dentro da faixa do gêmeo.
--
-- A comparação é por faixas sobre sementes, nunca mensagem a mensagem: o
-- random() e o rádio do TerraSim não são os do gêmeo.

local metrics = require "replay.metrics"
local World = require "sim.world"
local S = require "sim.scenarios"

local M = {}

M.KEYS = { "delivery", "lat_median", "lat_p90", "dups", "per_minute" }

-- Cenário do gêmeo equivalente a uma run.
function M.scenario_for(run, seed, radio)
  local variant = run.variant.name
  if variant == "outra" then variant = "v1" end
  return S.grid(run.grid.lines, run.grid.cols_a, variant, { seed = seed, radio = radio })
end

-- Uma execução do gêmeo, cortada como a run (mesmo número de leituras se o
-- log real foi cortado; mesma duração senão).
function M.twin_once(run, seed, radio)
  local w = World.new(M.scenario_for(run, seed, radio))
  w:start()
  local real_scale = metrics.clock_scale(run.events)
  -- a primeira leitura real chega ~10 s depois da partida; o gêmeo roda o
  -- mesmo trecho mais essa folga
  local seconds = run.duration_ms * real_scale / 1000 + 12
  w:run_until(seconds * 1000)
  local log = w.bslog
  if run.truncated and #log > #run.events then
    local cut = {}
    for i = 1, #run.events do cut[i] = log[i] end
    log = cut
  end
  return metrics.compute(log, { scale = 1, ids = w:ids() }), w
end

-- opts: n (sementes), radio (parâmetros), on_progress(i, n)
function M.compare(run, opts)
  opts = opts or {}
  local n = opts.n or 20
  local real = metrics.for_run(run)
  local samples = {}
  for _, k in ipairs(M.KEYS) do samples[k] = {} end
  for seed = 1, n do
    local m = M.twin_once(run, seed, opts.radio)
    for _, k in ipairs(M.KEYS) do samples[k][#samples[k] + 1] = m[k] end
    if opts.on_progress then opts.on_progress(seed, n) end
  end
  local out = { run = run, real = real, twin = {} }
  for _, k in ipairs(M.KEYS) do
    local xs = samples[k]
    table.sort(xs)
    local mean, sd = metrics.mean_std(xs)
    local lo, hi = xs[1], xs[#xs]
    out.twin[k] = { mean = mean, sd = sd, min = lo, max = hi, p10 = metrics.percentile(xs, 0.1),
                    p90 = metrics.percentile(xs, 0.9) }
    local r = real[k]
    -- dentro da faixa: entre o mínimo e o máximo das sementes, ou a 2 desvios
    out.twin[k].inside = (r >= lo and r <= hi) or math.abs(r - mean) <= 2 * sd
  end
  return out
end

return M
