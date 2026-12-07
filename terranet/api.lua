-- API espelho da TerraNet: o que um nó vê, com os mesmos nomes dos slides.
--
--   emit (saídas)            await (entradas)
--   SEND(msg), SEND_ACK(msg) SEND_DONE, SEND_DONE_ACK, RECEIVE, RECEIVE(tipo)
--   REQ_TEMP/PHOTO/VOLTS     TEMP, PHOTO, VOLTS
--   LED0/1/2(v), LEDS(v)     —
--   —                        Q_READY, ERROR
--   funções: getNodeId, random, getTime, setRFPower, qPut, qGet, qSize, qClear
--
-- Cada nó recebe sua própria tabela T (variáveis isoladas). Esta camada só
-- traduz para o mundo (sim/world) e o rádio (sim/radio); não sabe de LÖVE.

local msg = require "terranet.msg"
local Queue = require "terranet.queue"

local M = {}

M.SUCCESS, M.FAIL = 0, 1
M.TRUE, M.FALSE = 1, 0
M.OFF, M.ON, M.TOGGLE = 0, 1, 2
M.BROADCAST = msg.BROADCAST
M.SENSOR_DELAY = 2      -- ticks entre REQ_* e a resposta (split-phase)

local function led(node, i, v)
  if v == M.TOGGLE then
    node.leds[i] = node.leds[i] == 1 and 0 or 1
  else
    node.leds[i] = v ~= 0 and 1 or 0
  end
end

-- Respostas dos sensores chegam numa reação POSTERIOR, como no Terra:
-- `emit REQ_TEMP(); v = await TEMP;` precisa que o await já esteja armado.
local function sensor_reply(node, ev)
  if node.sched and not node.sched.dead then
    node.sched:post(ev, node.world.sensors:read(node, ev))
  end
end

local function q_ready(node, sched)
  if node.sched == sched and not sched.dead then sched:post("Q_READY", M.SUCCESS) end
end

-- Monta a API de um nó. `node` é o registro do mundo (sim/world).
function M.build(world, node)
  local rt = world.rt
  node.queue = Queue.new()
  node.leds = { 0, 0, 0 }
  node.vars = {}            -- o protocolo publica aqui o que a UI mostra (pai, nível...)

  local T = {
    SUCCESS = M.SUCCESS, FAIL = M.FAIL, TRUE = M.TRUE, FALSE = M.FALSE,
    ON = M.ON, OFF = M.OFF, TOGGLE = M.TOGGLE, BROADCAST = M.BROADCAST,
    vars = node.vars,
    params = world.params,  -- parâmetros do cenário (períodos, variante...)
  }

  function T.getNodeId() return node.id end
  function T.random() return rt:random(65536) end            -- 0..65535
  function T.getTime() return math.floor(rt.now) end         -- ticks (ver docs/formato-runs.md)
  function T.setRFPower(p) node.rf_power = p; return M.SUCCESS end

  -- Fila: copia por valor. qPut numa fila vazia gera Q_READY (numa reação nova).
  function T.qPut(m)
    local ok, was_empty = node.queue:put(m)
    if not ok then
      world:count("queue_full", node)
      return M.FAIL
    end
    if was_empty then rt:at(rt.now, q_ready, node, node.sched) end
    return M.SUCCESS
  end
  function T.qGet(into)
    return node.queue:get(into) and M.SUCCESS or M.FAIL
  end
  function T.qSize() return node.queue.n end
  function T.qClear() node.queue:clear(); return M.SUCCESS end

  function T.newMsg(pk) return msg.new(pk or msg.appMsg) end

  local outputs = {
    SEND = function(_, m) world.radio:send(node, m, false) end,
    SEND_ACK = function(_, m) world.radio:send(node, m, true) end,
    REQ_TEMP = function() rt:after(M.SENSOR_DELAY, sensor_reply, node, "TEMP") end,
    REQ_PHOTO = function() rt:after(M.SENSOR_DELAY, sensor_reply, node, "PHOTO") end,
    REQ_VOLTS = function() rt:after(M.SENSOR_DELAY, sensor_reply, node, "VOLTS") end,
    LED0 = function(_, v) led(node, 1, v) end,
    LED1 = function(_, v) led(node, 2, v) end,
    LED2 = function(_, v) led(node, 3, v) end,
    -- LEDS recebe a máscara de bits (bit 0 = LED0); TOGGLE só vale em LEDx
    LEDS = function(_, v)
      for i = 1, 3 do node.leds[i] = math.floor(v / 2 ^ (i - 1)) % 2 end
    end,
  }
  return T, outputs
end

return M
