-- Modelo de rádio simples e configurável (não é um modelo físico).
--
-- Um envio tem duas durações diferentes:
--   * tx_time: de `emit SEND` até SEND_DONE (48 ticks, medido nas runs:
--     "cada envio já custa ~48 ms"). Inclui o MAC e o processamento.
--   * airtime: quanto o quadro ocupa o ar, poucos ticks, num instante
--     aleatório dentro da janela do MAC (mac_window). É só aí que há colisão.
--
-- Regras:
--   * Alcance: raio em células da grade (1,5 = os 8 vizinhos).
--   * Colisão: quem ouve dois quadros no ar ao mesmo tempo perde os dois. Quem
--     está no ar não recebe (half-duplex). Terminais ocultos colidem.
--   * CSMA: no instante de ir ao ar, se o canal está ocupado, recua um tempo
--     aleatório (até max_backoffs vezes). O canal é percebido até cs_range,
--     maior que o alcance de comunicação: assim quase não há terminal oculto.
--
-- Os valores padrão foram calibrados contra as runs reais (docs/validacao.md).
--   * Perda: cada entrega pode falhar com probabilidade `loss` (ruído).
--   * ACK: SEND_ACK devolve SEND_DONE_ACK(TRUE) se o destino recebeu e o ACK
--     voltou; o ACK pode se perder (ack_loss), e é aí que nasce a duplicata.
--   * Basestation (nó 1): só a raiz fala com ela, por um enlace dedicado. Ela
--     repassa ao host uma mensagem a cada bs_interval ticks e descarta o resto
--     em silêncio, com ACK TRUE (comportamento descrito no esqueleto).

local msg = require "terranet.msg"

local Radio = {}
Radio.__index = Radio

Radio.DEFAULTS = {
  range = 1.5,        -- células: alcance de comunicação
  cs_range = 3.5,     -- células: até onde um nó PERCEBE o canal ocupado (CSMA)
  tx_time = 48,       -- ticks de SEND até SEND_DONE
  airtime = 2,        -- ticks no ar
  mac_window = 40,    -- o quadro vai ao ar em [0, mac_window] ticks após o SEND
  jitter = 3,         -- ticks de processamento no receptor
  loss = 0.005,       -- probabilidade de perda por entrega
  ack_loss = 0.001,   -- probabilidade de o ACK se perder na volta
  ack_time = 6,       -- ticks entre o fim do quadro e o SEND_DONE_ACK
  csma = true,
  backoff = 10,       -- recuo máximo (ticks) quando o canal está ocupado
  max_backoffs = 5,
  bs_interval = 95,   -- a basestation repassa ~1 msg a cada 95 ms
  energy_tx = 0,      -- mV gastos por envio (0 = sem energia)
}

function Radio.new(world, params)
  local r = setmetatable({ world = world, rt = world.rt, p = {}, pool = {},
                           air = {}, lost = {}, recent = {},
                           stats = { sent = 0, delivered = 0, collisions = 0, losses = 0,
                                     bs_drops = 0, acks_lost = 0 } }, Radio)
  for k, v in pairs(Radio.DEFAULTS) do r.p[k] = v end
  for k, v in pairs(params or {}) do r.p[k] = v end
  return r
end

-- Vizinhos de cada nó (pré-calculados uma vez por topologia).
function Radio:build_neighbors()
  local nodes = self.world.list
  local r2 = self.p.range * self.p.range
  local c2 = math.max(self.p.cs_range, self.p.range) ^ 2
  for _, a in ipairs(nodes) do
    a.nbrs, a.cs_nbrs = {}, {}
    for _, b in ipairs(nodes) do
      if a ~= b then
        local dx, dy = a.gx - b.gx, a.gy - b.gy
        local d2 = dx * dx + dy * dy
        if d2 <= r2 + 1e-9 then a.nbrs[#a.nbrs + 1] = b end
        if d2 <= c2 + 1e-9 then a.cs_nbrs[#a.cs_nbrs + 1] = b end
      end
    end
    self:node_down(a)
    a.cs_busy = 0
  end
end

local function new_frame(self)
  local f = table.remove(self.pool)
  if not f then f = { m = {} } end
  return f
end

local function free_frame(self, f)
  f.src, f.sched = nil, nil
  self.pool[#self.pool + 1] = f
end

local function chance(rt, p)
  return p > 0 and rt:random(1000000) < p * 1000000
end

-- emit SEND / SEND_ACK
function Radio:send(node, m, want_ack)
  if node.tx_frame then
    -- SEND sem esperar o SEND_DONE anterior: erro, como na TerraNet
    if node.sched then node.sched:post("ERROR", 1) end
    return
  end
  local rt = self.rt
  local f = new_frame(self)
  msg.copy(f.m, m)
  f.src, f.sched = node, node.sched
  f.ack = want_ack and m.target ~= msg.BROADCAST
  f.tries, f.t_req = 0, rt.now
  node.tx_frame = f
  rt:after(rt:random(self.p.mac_window + 1), Radio.go_air, self, f)
end

local function alive_owner(f)
  local n = f.src
  return n and n.alive and n.sched == f.sched
end

function Radio.go_air(self, f)
  local node, rt, p = f.src, self.rt, self.p
  if not alive_owner(f) then
    if node.tx_frame == f then node.tx_frame = nil end
    free_frame(self, f)
    return
  end
  if p.csma and node.cs_busy > 0 and f.tries < p.max_backoffs then
    f.tries = f.tries + 1
    rt:after(1 + rt:random(p.backoff), Radio.go_air, self, f)
    return
  end
  -- no ar
  self.stats.sent = self.stats.sent + 1
  f.t0, f.t1 = rt.now, rt.now + p.airtime
  node.on_air = f
  if node.rx_active > 0 then node.rx_ok = false end   -- half-duplex
  for _, nb in ipairs(node.nbrs) do
    if nb.alive then
      nb.rx_active = nb.rx_active + 1
      if nb.rx_active == 1 and not nb.on_air then
        nb.rx_frame, nb.rx_ok = f, true
      else
        if nb.rx_ok then self.stats.collisions = self.stats.collisions + 1 end
        nb.rx_ok = false          -- colisão: perde o atual e este
      end
    end
  end
  for _, nb in ipairs(node.cs_nbrs) do nb.cs_busy = nb.cs_busy + 1 end
  self.air[f] = true
  if self.world.track_air then
    local rec = self.recent
    rec[#rec + 1] = { from = node, to = f.m.target, type = f.m.type, t0 = f.t0, t1 = f.t1,
                      lost = {} }
    f.rec = rec[#rec]
  end
  if self.world.energy then self.world:spend(node, p.energy_tx) end
  rt:at(f.t1, Radio.end_air, self, f)
end

local function deliver(node, m)
  if node.inbox then                       -- programa ainda não partiu
    node.inbox[#node.inbox + 1] = m
    return
  end
  local s = node.sched
  if s and not s.dead then s:post("RECEIVE", m, m.type) end
end

local function post_done(s, ev, v)
  if not s.dead then s:post(ev, v) end
end

function Radio.end_air(self, f)
  local rt, node, p = self.rt, f.src, self.p
  self.air[f] = nil
  if node.on_air == f then node.on_air = nil end
  for _, nb in ipairs(node.cs_nbrs) do nb.cs_busy = math.max(0, nb.cs_busy - 1) end
  local target = f.m.target
  local target_ok = false

  for _, nb in ipairs(node.nbrs) do
    if nb.alive then
      local got = nb.rx_frame == f and nb.rx_ok and not nb.on_air
      nb.rx_active = nb.rx_active - 1
      if nb.rx_active <= 0 then nb.rx_active, nb.rx_frame, nb.rx_ok = 0, nil, false end
      if target == msg.BROADCAST or target == nb.id then
        if got and chance(rt, p.loss) then
          got = false
          self.stats.losses = self.stats.losses + 1
        end
        if got then
          if target == nb.id then target_ok = true end
          self.stats.delivered = self.stats.delivered + 1
          local copy = msg.copy({}, f.m)        -- cada receptor tem sua cópia
          rt:after(p.jitter > 0 and rt:random(p.jitter + 1) or 0, deliver, nb, copy)
        elseif f.rec then
          f.rec.lost[#f.rec.lost + 1] = nb
        end
      end
    end
  end

  -- A raiz fala com a basestation (nó 1) por um enlace dedicado. A chegada
  -- conta no fim do envio (t_req + tx_time): assim 48 ticks + a pausa de 50
  -- da fila ficam acima dos 95 da basestation, como nas runs (sem descarte).
  if target == self.world.BS and node.is_root then
    target_ok = true   -- o ACK da basestation volta TRUE mesmo se ela descartar
    rt:at(math.max(f.t_req + p.tx_time, rt.now), Radio.to_bs, self, msg.copy({}, f.m))
  end

  -- SEND_DONE / SEND_DONE_ACK para o dono, se ele ainda é o mesmo programa
  local s = f.sched
  if alive_owner(f) then
    local done_at = math.max(f.t_req + p.tx_time, rt.now)
    if f.ack then
      local acked = target_ok
      if acked and target ~= self.world.BS and chance(rt, p.ack_loss) then
        acked = false
        self.stats.acks_lost = self.stats.acks_lost + 1
      end
      done_at = math.max(done_at, rt.now + p.ack_time)
      rt:at(done_at, Radio.done, self, { f = f, ev = "SEND_DONE_ACK", v = acked and 1 or 0 })
    else
      rt:at(done_at, Radio.done, self, { f = f, ev = "SEND_DONE", v = 0 })
    end
  else
    if node.tx_frame == f then node.tx_frame = nil end
    free_frame(self, f)
  end
end

function Radio.to_bs(self, m)
  self.world:basestation_receive(m)
end

-- O rádio fica ocupado até o SEND_DONE: só aí aceita outro SEND.
function Radio.done(self, d)
  local f = d.f
  local node, s = f.src, f.sched
  if node.tx_frame == f then node.tx_frame = nil end
  free_frame(self, f)
  if s then post_done(s, d.ev, d.v) end
end

-- Quadros no ar agora (para a UI desenhar).
function Radio:in_air()
  return self.air
end

-- Um nó morreu (ou ligou): zera o estado do rádio dele.
function Radio:node_down(node)
  node.rx_active, node.rx_frame, node.rx_ok = 0, nil, false
  node.tx_frame, node.on_air = nil, nil
end

return Radio
