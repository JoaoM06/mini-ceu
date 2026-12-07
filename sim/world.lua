-- O mundo simulado: a grade de nós, o rádio, os sensores e a basestation.
--
-- Cada nó roda o programa do protocolo num escalonador mini-Céu próprio.
-- Todos compartilham um runtime (relógio lógico + heap de timers), então a
-- simulação é um laço de eventos discretos: nada de polling por frame.
--
-- A UI só lê o estado e manda comandos (world:command); nenhuma lógica de
-- protocolo mora aqui nem na UI. Este arquivo não usa love.*.

local ceu = require "runtime"
local api = require "terranet.api"
local Radio = require "sim.radio"
local Sensors = require "sim.sensors"

local World = {}
World.__index = World

World.BS = 1            -- a basestation

-- Ids da grade: linha*10 + coluna, como no TerraSim (até 9x9);
-- em grades maiores, linha*100 + coluna.
function World.grid_id(r, c, rows, cols)
  if rows <= 9 and cols <= 9 then return r * 10 + c end
  return r * 100 + c
end

-- scenario: { rows, cols, program, params, radio, seed, energy, noise,
--             boot = {per_hop, jitter}, skip = {ids que não existem} }
function World.new(sc)
  local w = setmetatable({}, World)
  w.scenario = sc
  w.BS = World.BS
  w.rt = ceu.new({ seed = sc.seed or 1, on_error = function(s, e) w:on_node_error(s, e) end })
  w.params = sc.params or {}
  w.radio = Radio.new(w, sc.radio)
  w.sensors = Sensors.new(w, sc.noise)
  w.energy = sc.energy             -- { initial, threshold, tx, idle_per_s } ou nil
  w.list, w.byid = {}, {}
  w.bslog = {}                     -- leituras que chegaram à basestation
  w.bs_free_at = 0
  w.counters = {}
  w.errors = {}
  w.track_air = sc.track_air or false  -- a UI liga para animar os quadros
  w.listeners = {}

  local program = sc.program
  if type(program) == "string" then program = require(program) end
  w.program = program

  local skip = {}
  for _, id in ipairs(sc.skip or {}) do skip[id] = true end
  for r = 1, sc.rows do
    for c = 1, sc.cols do
      local id = World.grid_id(r, c, sc.rows, sc.cols)
      if not skip[id] then
        local n = { id = id, row = r, col = c, gx = (sc.positions and sc.positions[id] and sc.positions[id][1]) or c,
                    gy = (sc.positions and sc.positions[id] and sc.positions[id][2]) or r,
                    alive = false, world = w }
        w.list[#w.list + 1] = n
        w.byid[id] = n
      end
    end
  end
  w.root = w.byid[sc.root or w.list[1].id]
  w.root.is_root = true
  if w.params.root == nil then w.params.root = w.root.id end
  w.radio:build_neighbors()
  return w
end

function World:boot(node)
  node.alive = true
  node.error = nil
  node.dead_reason = nil
  if self.energy then node.battery = node.battery or self.energy.initial end
  self.sensors:init(node)
  local T, outputs = api.build(self, node)
  node.T = T
  node.booted_at = self.rt.now
  node.sched = self.rt:create(self.program, { id = node.id, outputs = outputs })
  self.rt:start(node.sched, T)
  local inbox = node.inbox
  node.inbox = nil
  for _, m in ipairs(inbox or {}) do node.sched:post("RECEIVE", m, m.type) end
end

-- Atraso de partida de cada nó. No TerraSim o deploy entra pela raiz e se
-- espalha pelo rádio: nas runs, cada nó liga ~45 ticks por salto (distância
-- de Chebyshev até a raiz), com uma variação de ~20 (docs/formato-runs.md).
function World:boot_delay(n)
  local b = self.scenario.boot
  if not b or n.is_root then return 0 end
  local d = math.max(math.abs(n.gx - self.root.gx), math.abs(n.gy - self.root.gy))
  return math.floor(b.per_hop * d) + self.rt:random((b.jitter or 0) + 1)
end

-- Liga todos os nós, cada um no seu atraso de deploy.
function World:start()
  -- os rádios dos nós que partem já no instante 0 ligam antes de qualquer
  -- programa rodar: senão o primeiro transmitiria para vizinhos "desligados"
  -- O rádio de todos liga no instante 0; o programa parte no seu atraso. O
  -- que chega antes fica na caixa de entrada (node.inbox) e é entregue quando
  -- o programa começa: sem isso, ninguém ouviria o flood da raiz, e nas runs
  -- todos os nós acharam pai.
  local delays = {}
  for i, n in ipairs(self.list) do
    delays[i] = self:boot_delay(n)
    n.alive = true
    n.inbox = {}
  end
  for i, n in ipairs(self.list) do
    if delays[i] > 0 then
      self.rt:after(delays[i], World.boot, self, n)
    else
      self:boot(n)
    end
  end
  if self.energy and self.energy.idle_per_s then
    self.rt:after(1000, World.drain_tick, self)
  end
end

function World:advance(ticks)
  self.rt:advance(ticks)
end

function World:run_until(t)
  self.rt:run_until(t)
end

---------------------------------------------------------------------------
-- Basestation

function World:basestation_receive(m)
  local now = self.rt.now
  if now < self.bs_free_at then
    self.radio.stats.bs_drops = self.radio.stats.bs_drops + 1
    return true       -- descarta em silêncio, mas o ACK do rádio volta TRUE
  end
  self.bs_free_at = now + self.radio.p.bs_interval
  local e = { t = now, source = m.source, type = m.type, origin = m.origin, seq = m.seq,
              temp = m.temp, gen = m.gen }
  self.bslog[#self.bslog + 1] = e
  for _, f in ipairs(self.listeners) do f(e) end
  return true
end

---------------------------------------------------------------------------
-- Vida dos nós (comandos da UI e de cenários)

function World:kill(id, reason)
  local n = self.byid[id]
  if not n or not n.alive then return end
  n.alive = false
  n.dead_reason = reason or "desligado"
  n.died_at = self.rt.now
  if n.sched then n.sched:kill() end
  self.radio:node_down(n)
  if n.queue then n.queue:clear() end
  n.leds = { 0, 0, 0 }
  for k in pairs(n.vars or {}) do n.vars[k] = nil end
  self:count("deaths", n)
  self:start_repair_probe(id)
end

-- Tempo de reparo: da morte até todo nó vivo que AINDA tem caminho físico
-- até a raiz voltar a alcançá-la pela árvore, sem ciclo. Quem ficou isolado
-- (partição) não conta.
function World:start_repair_probe(id)
  local r = { killed = id, t0 = self.rt.now, done = false }
  self.repair = r
  self.repairs = self.repairs or {}
  self.repairs[#self.repairs + 1] = r
  self.rt:after(100, World.repair_probe, self, r)
end

function World:connected_to_root()
  local seen, q = {}, {}
  if not self.root.alive then return seen end
  seen[self.root] = true
  q[1] = self.root
  local i = 1
  while q[i] do
    for _, nb in ipairs(q[i].nbrs) do
      if nb.alive and not seen[nb] then
        seen[nb] = true
        q[#q + 1] = nb
      end
    end
    i = i + 1
  end
  return seen
end

function World.repair_probe(self, r)
  if r.done or self.repair ~= r then return end
  local conn = self:connected_to_root()
  local all = true
  for _, n in ipairs(self.list) do
    if n.alive and conn[n] then
      local seen, cur = {}, n
      while cur and not cur.is_root do
        if seen[cur] then cur = nil; break end
        seen[cur] = true
        local p = cur.vars and cur.vars.parent
        cur = p and p ~= 0 and self.byid[p] or nil
        if cur and not cur.alive then cur = nil end
      end
      if not cur then all = false; break end
    end
  end
  if all then
    r.done, r.time = true, self.rt.now - r.t0
  elseif self.rt.now - r.t0 < 120000 then
    self.rt:after(100, World.repair_probe, self, r)
  end
end

function World:revive(id)
  local n = self.byid[id]
  if not n or n.alive then return end
  if self.energy then n.battery = self.energy.initial end
  self:boot(n)
end

function World:toggle(id)
  local n = self.byid[id]
  if not n then return end
  if n.alive then self:kill(id) else self:revive(id) end
end

function World:on_node_error(sched, err)
  local n = self.byid[sched.id]
  if n and n.sched == sched then
    n.error = err
    self.errors[#self.errors + 1] = { id = n.id, t = self.rt.now, err = err }
    n.alive = false
    n.dead_reason = "erro"
    self.radio:node_down(n)
  end
end

function World:count(name)
  self.counters[name] = (self.counters[name] or 0) + 1
end

-- Energia (opcional): cada envio gasta; abaixo do limiar o nó morre.
function World:spend(n, mv)
  if not n.battery or n.is_root then return end   -- a raiz é alimentada pela basestation
  n.battery = n.battery - mv
  if n.sensor then n.sensor.VOLTS = math.max(0, math.floor(n.battery)) end
  if n.battery < self.energy.threshold and n.alive then self:kill(n.id, "bateria") end
end

function World.drain_tick(self)
  for _, n in ipairs(self.list) do
    if n.alive then self:spend(n, self.energy.idle_per_s) end
  end
  self.rt:after(1000, World.drain_tick, self)
end

---------------------------------------------------------------------------
-- Comandos da UI: entram numa fila e são aplicados entre reações, no início
-- do próximo update. A UI nunca mexe no estado do mundo diretamente.

function World:command(cmd)
  self.commands = self.commands or {}
  self.commands[#self.commands + 1] = cmd
end

function World:apply_commands()
  local q = self.commands
  if not q or #q == 0 then return end
  self.commands = {}
  for _, c in ipairs(q) do
    if c.op == "toggle" then
      self:toggle(c.id)
    elseif c.op == "sensor" then
      local n = self.byid[c.id]
      if n and n.sensor then self.sensors:set(n, c.sensor, (n.sensor[c.sensor] or 0) + c.delta) end
    elseif c.op == "radio" then
      self.radio.p[c.key] = c.value      -- só parâmetros lidos a cada envio (loss, ack_loss)
    end
  end
end

---------------------------------------------------------------------------
-- Leituras do estado (para UI e métricas)

function World:depths()
  local d = {}
  for _, n in ipairs(self.list) do
    if n.vars and n.vars.hops then d[n.id] = n.vars.hops end
  end
  return d
end

function World:ids()
  local ids = {}
  for _, n in ipairs(self.list) do ids[#ids + 1] = n.id end
  return ids
end

-- Verifica a árvore: todo nó vivo com pai chega à raiz sem ciclo?
-- Devolve: sem_ciclo (bool), nós alcançando a raiz, nós órfãos.
function World:tree_check()
  local reach, orphans, cycle = 0, 0, false
  for _, n in ipairs(self.list) do
    if n.alive then
      local seen, cur, steps = {}, n, 0
      while cur and not cur.is_root do
        if seen[cur] then cycle = true; break end
        seen[cur] = true
        local p = cur.vars and cur.vars.parent
        cur = p and p ~= 0 and self.byid[p] or nil
        if cur and not cur.alive then cur = nil end
        steps = steps + 1
      end
      if cur and cur.is_root then reach = reach + 1 else orphans = orphans + 1 end
    end
  end
  return not cycle, reach, orphans
end

return World
