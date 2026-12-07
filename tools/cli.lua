-- Comandos de linha de comando chamados por headless.lua.
local C = {}

local function pct(x) return string.format("%5.1f%%", 100 * x) end

-- M0: resumo de cada run gravada.
function C.runs()
  local load = require "replay.load"
  local metrics = require "replay.metrics"
  print(string.format("%-36s %-4s %-9s %5s %6s %6s %7s %5s %6s %6s %6s",
    "run", "grade", "versão", "nós", "leit.", "dur(s)", "entrega", "dups", "escala", "lat50", "lat90"))
  for _, r in ipairs(load.load_all()) do
    local m = metrics.for_run(r)
    print(string.format("%-36s %-5s %-9s %4d %6d %6.0f %7s %5d %6.4f %6.0f %6.0f%s",
      r.name, r.config, r.variant.name, #r.ids, #r.events, r.duration_ms / 1000,
      pct(m.delivery), m.dups, m.scale, m.lat_median, m.lat_p90, r.truncated and "  (cortado)" or ""))
  end
  return 0
end

-- Roda um cenário headless e devolve (mundo, métricas).
function C.run_scenario(sc, seconds)
  local World = require "sim.world"
  local metrics = require "replay.metrics"
  local w = World.new(sc)
  w:start()
  w:run_until(seconds * 1000)
  local m = metrics.compute(w.bslog, { scale = 1, ids = w:ids(), depth = w:depths() })
  return w, m
end

local function parse_grid(g)
  local r, c = tostring(g or "4x4"):match("(%d+)x(%d+)")
  return tonumber(r) or 4, tonumber(c) or 4
end

-- sim <variante> <grade> [segundos] [semente]   ex.: sim esqueleto 8x8 150 3
function C.sim(variant, grid, seconds, seed)
  local S = require "sim.scenarios"
  local rows, cols = parse_grid(grid)
  local sc = S.grid(rows, cols, variant or "v3e", { seed = tonumber(seed) or 1 })
  local t0 = os.clock()
  local w, m = C.run_scenario(sc, tonumber(seconds) or 150)
  local st = w.radio.stats
  print(string.format("%s  %ds  semente %d  (%.2fs de CPU)", sc.name, tonumber(seconds) or 150,
    sc.seed, os.clock() - t0))
  print(string.format("entrega %s  pior nó %s  dups %d  lat50 %.0f  lat90 %.0f  leituras %d",
    pct(m.delivery), pct(m.worst), m.dups, m.lat_median, m.lat_p90, m.received))
  print(string.format("rádio: enviados %d  entregues %d  colisões %d  perdas %d  descartes bs %d  acks perdidos %d  fila cheia %d",
    st.sent, st.delivered, st.collisions, st.losses, st.bs_drops, st.acks_lost, w.counters.queue_full or 0))
  local ok, reach, orphans = w:tree_check()
  print(string.format("árvore: sem ciclo=%s  alcançam a raiz=%d  órfãos=%d  reações=%d",
    tostring(ok), reach, orphans, w.rt.stats.reactions))
  -- entrega por nó, na forma da grade
  for r = 1, rows do
    local line = {}
    for c = 1, cols do
      local id = require("sim.world").grid_id(r, c, rows, cols)
      line[#line + 1] = string.format("%4.0f", 100 * (m.per_node[id] or 0))
    end
    print("  " .. table.concat(line, " "))
  end
  return 0
end

-- validate [N]: gêmeo × cada run real (N sementes). Grava docs/validacao.csv.
function C.validate(n)
  local load = require "replay.load"
  local compare = require "replay.compare"
  n = tonumber(n) or 20
  local rows = { "run,grade,versao,metrica,real,gemeo_media,gemeo_dp,gemeo_min,gemeo_max,dentro" }
  print(string.format("%-28s %-4s %-9s | %-26s | %-26s | %-22s | %s", "run", "grd", "versão",
    "entrega real / gêmeo", "lat50 real / gêmeo", "dups real / gêmeo", "dentro"))
  local t0 = os.clock()
  for _, run in ipairs(load.load_all()) do
    if run.variant.name ~= "outra" and not run.name:find("^run_") then
      local c = compare.compare(run, { n = n })
      local d, l, u = c.twin.delivery, c.twin.lat_median, c.twin.dups
      print(string.format("%-28s %-4s %-9s | %6.1f%% / %5.1f±%4.1f%% %s | %5.0f / %5.0f±%4.0f [%3.0f,%3.0f] | %3d / %4.1f [%d,%d] |",
        run.name:sub(1, 28), run.config, run.variant.name,
        100 * c.real.delivery, 100 * d.mean, 100 * d.sd, d.inside and "ok" or "--",
        c.real.lat_median, l.mean, l.sd, l.min, l.max,
        c.real.dups, u.mean, u.min, u.max))
      for _, k in ipairs(compare.KEYS) do
        local tw = c.twin[k]
        rows[#rows + 1] = string.format("%s,%s,%s,%s,%.4f,%.4f,%.4f,%.4f,%.4f,%s", run.name, run.config,
          run.variant.name, k, c.real[k], tw.mean, tw.sd, tw.min, tw.max, tostring(tw.inside))
      end
    end
  end
  print(string.format("(%d sementes por run, %.1fs de CPU)", n, os.clock() - t0))
  local f = io.open("docs/validacao.csv", "w")
  if f then
    f:write(table.concat(rows, "\n"), "\n")
    f:close()
    print("gravado: docs/validacao.csv")
  end
  return 0
end

function C.bench() return require("tools.bench").run() end

-- corridor [N]: mata a ponte do corredor em N sementes e mede o reparo.
function C.corridor(n)
  local S = require "sim.scenarios"
  local World = require "sim.world"
  n = tonumber(n) or 10
  local times = {}
  print("semente | reparo (s) | sem ciclo | órfãos | reparos feitos")
  for seed = 1, n do
    local w = World.new(S.corredor({ seed = seed }))
    w:start()
    w:run_until(40000)
    w:kill(15)
    w:run_until(100000)
    local ok, _, orphans = w:tree_check()
    local reps = 0
    for _, nd in ipairs(w.list) do reps = reps + (nd.vars.repairs or 0) end
    local t = w.repair.done and w.repair.time / 1000 or nil
    if t then times[#times + 1] = t end
    print(string.format("%7d | %10s | %9s | %6d | %d", seed, t and string.format("%.1f", t) or "não",
      tostring(ok), orphans, reps))
  end
  local m = require("replay.metrics")
  table.sort(times)
  local mean, sd = m.mean_std(times)
  print(string.format("reparo: média %.1f s, dp %.1f s, mediana %.1f s, pior %.1f s (%d/%d reparados)",
    mean, sd, m.percentile(times, 0.5), times[#times] or 0, #times, n))
  return 0
end

return C
