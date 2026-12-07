-- O laboratório no LÖVE: liga a simulação (sim/) à UI (ui/).
-- A UI só lê o estado do mundo e manda comandos pela fila (world:command).
local World = require "sim.world"
local S = require "sim.scenarios"
local metrics = require "replay.metrics"
local Th = require "ui.theme"
local Map = require "ui.map"
local Panel = require "ui.panel"
local Log = require "ui.log"
local Overlay = require "ui.overlay"
local Replay = require "ui.replay"
local lg = love.graphics

local app = {
  mode = "twin",
  scenario = 1,
  protocol = { "v1", "v1", "v2", "v2" },  -- protocolo de cada cenário (V troca no 1 e 2)
  speed = 1,
  paused = false,
  sel = nil,
  params = { loss = 0.005, ack = true, hb = 2000, timeout = 6000, periodo = 10000, range = 1.5 },
  dirty = false,
  seed = 1,
}

local SPEEDS = { 0.25, 0.5, 1, 2, 4, 10 }

---------------------------------------------------------------------------
-- Cenários

function app:build_scenario()
  local idx = self.scenario
  local p = self.params
  local radio = { loss = p.loss, range = p.range }
  local params = { hb = p.hb, timeout = p.timeout, periodo = p.periodo, ack = p.ack }
  local opts = { seed = self.seed, radio = radio, params = params, track_air = true }
  local sc
  if idx <= 2 then
    local side = idx == 1 and 4 or 8
    if self.protocol[idx] == "v2" then
      opts.protocol = "protocol.v2_reparo"
      sc = S.grid(side, side, "v2", opts)
      sc.name = string.format("%d · grade %dx%d", idx, side, side)
    else
      -- V1: v3e com ACK, ou v1 (fase sem ACK) se o ACK estiver desligado
      sc = S.grid(side, side, p.ack and "v3e" or "v1", opts)
      sc.name = string.format("%d · grade %dx%d", idx, side, side)
    end
  else
    sc = S.ORDER[idx](opts)
  end
  return sc
end

function app:restart()
  local sc = self:build_scenario()
  self.world = World.new(sc)
  self.world:start()
  self.scenario_name = sc.name
  local prog = sc.program
  if prog == "protocol.v2_reparo" then
    self.protocol_name = "V2 · auto-recuperação"
  else
    self.protocol_name = "V1 · porte (" .. sc.params.variant .. ")"
  end
  self.dirty = false
  self.sel = nil
  self.metrics, self.metrics_t = nil, 0
  self.seen_air = 0
  self.L = Map.layout(self.world.list, self.layout.map, true)
end

function app:set_param(k, v)
  self.params[k] = v
  if k == "loss" and self.world then
    self.world:command({ op = "radio", key = "loss", value = v })  -- vale na hora
  else
    self.dirty = true
  end
end

---------------------------------------------------------------------------
-- Layout

function app:compute_layout(w, h)
  local pw = 330
  local bh = math.floor(h * 0.27)
  self.layout = {
    map = { x = 0, y = 0, w = w - pw, h = h - bh },
    panel = { x = w - pw, y = 0, w = pw, h = h - bh },
    log = { x = 0, y = h - bh, w = math.floor((w) * 0.55), h = bh },
    metrics = { x = math.floor(w * 0.55), y = h - bh, w = w - math.floor(w * 0.55), h = bh },
  }
end

function app.resize(w, h)
  app:compute_layout(w, h)
  if app.world then app.L = Map.layout(app.world.list, app.layout.map, true) end
  if app.mode == "replay" and app.replay.run then
    app.RL = Map.layout(app.replay.nodes, app.layout.map, false)
  end
end

---------------------------------------------------------------------------
-- Ciclo do LÖVE

function app.load()
  Th.load()
  lg.setBackgroundColor(Th.bg)
  app:compute_layout(lg.getDimensions())
  app.replay = Replay.new()
  app:restart()
end

function app:sim_time()
  if self.mode == "replay" then return self.replay.t / 1000 end
  return self.world.rt.now / 1000
end

function app.update(dt)
  local t0 = love.timer.getTime()
  local now = t0
  if app.mode == "twin" then
    local w = app.world
    w:apply_commands()
    if not app.paused then
      -- 1 tick ≈ 1 ms; o teto evita a espiral quando um frame atrasa
      w:advance(math.min(dt, 0.1) * 1000 * app.speed)
    end
    -- carimba o tempo real dos quadros novos (para a animação) e descarta os velhos
    local rec = w.radio.recent
    for i = app.seen_air + 1, #rec do rec[i].rt0 = now end
    app.seen_air = #rec
    if #rec > 0 and rec[1].rt0 and now - rec[1].rt0 > Map.VIS then
      local keep = {}
      for i = 1, #rec do
        if rec[i].rt0 and now - rec[i].rt0 <= Map.VIS then keep[#keep + 1] = rec[i] end
      end
      w.radio.recent = keep
      app.seen_air = #keep
    end
    -- métricas a cada ~15 frames (é O(leituras); não precisa ser por frame)
    app.metrics_t = app.metrics_t + 1
    if app.metrics_t >= 15 or not app.metrics then
      app.metrics_t = 0
      app.metrics = metrics.compute(w.bslog, { scale = 1, ids = w:ids() })
    end
    Overlay.sample(w.rt, now)
  else
    local R = app.replay
    if not app.paused then R:update(math.min(dt, 0.1) * 1000 * app.speed, now) else R:update(0, now) end
    app.metrics_t = app.metrics_t + 1
    if app.metrics_t >= 15 or not app.metrics then
      app.metrics_t = 0
      app.metrics = R:partial_metrics()
    end
  end
  app.last_update = love.timer.getTime() - t0
end

function app.draw()
  local t0 = love.timer.getTime()
  local now = t0
  local Ly = app.layout
  if app.mode == "twin" then
    Map.draw_world(app.L, app.world, app.sel, now)
    local w = app.world
    Log.draw(Ly.log, w.bslog, app.sel, nil, function(e) return e.t / 1000 end)
    local st = w.radio.stats
    Log.draw_metrics(Ly.metrics, app.metrics, {
      repair = w.repair,
      line = string.format("rádio: %d quadros · %d colisões · %d perdas · fila cheia %d · %d mortes · erros %d",
        st.sent, st.collisions, st.losses, w.counters.queue_full or 0, w.counters.deaths or 0, #w.errors),
    })
  else
    local R = app.replay
    if app.RL then Map.draw_replay(app.RL, R, app.sel, now) end
    if R.run then
      Log.draw(Ly.log, R.run.events, app.sel, R.ptr, function(e) return R:time_of(e) end)
      local extra = { note_label = "comparação com o gêmeo (C)", note = "—" }
      if R.cmp_co then
        extra.note = string.format("rodando… %d%%", math.floor(R.cmp_progress * 100))
      elseif R.cmp then
        local d = R.cmp.twin.delivery
        extra.note = string.format("%.1f%% ± %.1f %s", 100 * d.mean, 100 * d.sd, d.inside and "(dentro)" or "(fora)")
      end
      local real = R.run.metrics
      extra.line = string.format("run completa: entrega %.1f%% · lat50 %.0f · lat90 %.0f · dups %d · escala %.4f tick/ms%s",
        100 * real.delivery, real.lat_median, real.lat_p90, real.dups, real.scale,
        R.cmp and string.format("   |   gêmeo (%d sementes): lat50 %.0f±%.0f · dups %.1f",
          R.cmp_n or 0, R.cmp.twin.lat_median.mean, R.cmp.twin.lat_median.sd,
          R.cmp.twin.dups.mean) or "")
      Log.draw_metrics(Ly.metrics, app.metrics, extra, "MÉTRICAS DA RUN REAL (até agora)")
    end
  end
  Panel.draw(app)
  Overlay.draw(app.mode == "twin" and app.world or nil, Ly.map.x + 12, Ly.map.y + 12)
  -- tempo no canto do mapa
  lg.setFont(Th.small)
  Th.set(Th.dim)
  lg.print(string.format("t = %.2f s   %s", app:sim_time(), app.paused and "PAUSADO" or ""),
    Ly.map.x + 14, Ly.map.y + Ly.map.h - 20)
  Overlay.record(app.last_update or 0, love.timer.getTime() - t0)
end

---------------------------------------------------------------------------
-- Entrada

function app:selected_info()
  if not self.sel then return nil end
  if self.mode == "replay" then
    local s = self.replay.node[self.sel]
    if not s then return nil end
    return string.format("nó %d\nleituras recebidas: %d\nentrega: %s", self.sel, s.count,
      s.delivery and string.format("%.1f%%", s.delivery * 100) or "—")
  end
  local n = self.world.byid[self.sel]
  if not n then return nil end
  local v = n.vars or {}
  local state = n.alive and (v.repairing and "reparando" or (v.parent == 0 and "sem pai" or "vivo"))
                or ("morto (" .. (n.dead_reason or "?") .. ")")
  return string.format("nó %d · %s\npai %s · nível %s · seq %s\nfila %d/10 · reparos %d%s%s",
    n.id, state, tostring(v.parent or "—"), (v.hops and v.hops < 255) and tostring(v.hops) or "sem rota",
    tostring(v.seq or 0), n.queue and n.queue.n or 0, v.repairs or 0,
    n.battery and string.format("\nbateria %.0f mV", n.battery) or "",
    n.error and ("\nerro: " .. n.error:sub(1, 80)) or "")
end

local function speed_step(d)
  local i = 1
  for k, s in ipairs(SPEEDS) do if s == app.speed then i = k end end
  app.speed = SPEEDS[math.max(1, math.min(#SPEEDS, i + d))]
end

function app.keypressed(k)
  if k == "escape" then love.event.quit() return end
  if k == "f1" then Overlay.on = not Overlay.on return end
  if k == "space" then app.paused = not app.paused return end
  if k == "+" or k == "=" or k == "kp+" then speed_step(1) return end
  if k == "-" or k == "kp-" then speed_step(-1) return end
  if k == "m" then
    app.mode = app.mode == "twin" and "replay" or "twin"
    app.sel = nil
    app.metrics, app.metrics_t = nil, 0
    if app.mode == "replay" and not app.replay.run then
      app.replay:open()
      app.RL = Map.layout(app.replay.nodes, app.layout.map, false)
    end
    return
  end
  if app.mode == "twin" then
    if k == "." and app.paused then app.world.rt:step() return end
    local n = tonumber(k)
    if n and n >= 1 and n <= 4 then app.scenario = n; app:restart() return end
    if k == "r" then app:restart() return end
    if k == "s" then app.seed = app.seed + 1; app:restart() return end
    if k == "v" and app.scenario <= 2 then
      app.protocol[app.scenario] = app.protocol[app.scenario] == "v1" and "v2" or "v1"
      app:restart()
      return
    end
  else
    local R = app.replay
    if k == "right" or k == "]" then R:select(1); app.RL = Map.layout(R.nodes, app.layout.map, false) end
    if k == "left" or k == "[" then R:select(-1); app.RL = Map.layout(R.nodes, app.layout.map, false) end
    if k == "c" then R:start_compare(12) end
    if k == "r" then R:open() end
    if k == "." then R:update(1000, love.timer.getTime()) end
  end
end

function app.mousemoved(x, y)
  app.hover_control = Panel.control_at(app, x, y)
end

function app.mousepressed(x, y, b)
  local c = Panel.control_at(app, x, y)
  if c and c.click then c.click(app) return end
  local L = app.mode == "twin" and app.L or app.RL
  if not L then return end
  local id = Map.node_at(L, x, y)
  if not id then return end
  if b == 1 then
    app.sel = app.sel ~= id and id or nil
  elseif b == 2 and app.mode == "twin" then
    app.world:command({ op = "toggle", id = id })
  end
end

function app.wheelmoved(_, dy)
  local x, y = love.mouse.getPosition()
  local c = Panel.control_at(app, x, y)
  if c and c.wheel then c.wheel(app, dy > 0 and 1 or -1) return end
  if app.mode == "twin" and app.L then
    local id, sensor = Map.sensor_at(app.L, x, y)
    if id then
      local step = sensor == "VOLTS" and 50 or 10
      app.world:command({ op = "sensor", id = id, sensor = sensor, delta = (dy > 0 and 1 or -1) * step })
    end
  end
end

return app
