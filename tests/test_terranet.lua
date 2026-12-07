-- TerraNet espelhada e rádio, em modo headless.
local T = require "tests.t"
local ceu = require "runtime"
local World = require "sim.world"
local msg = require "terranet.msg"
local await, emit, par = ceu.await, ceu.emit, ceu.par
local SEC = ceu.SEC

local function world(rows, cols, program, radio, extra)
  local sc = { rows = rows, cols = cols, program = program, seed = 7,
               radio = radio or { loss = 0, ack_loss = 0, jitter = 0, mac_window = 0 } }
  for k, v in pairs(extra or {}) do sc[k] = v end
  local w = World.new(sc)
  w:start()
  return w
end

T.test("slides: nó 11 envia contador em broadcast e os outros mostram nos LEDs", function()
  local cnt = msg.pktype("cnt", { { "d8", "ubyte" } })
  local w = world(2, 2, function(N)
    local m = msg.new(cnt)
    m.d8 = 0
    if N.getNodeId() == 11 then
      m.source = N.getNodeId()
      m.target = N.BROADCAST
      while true do
        await(10 * SEC)
        m.d8 = m.d8 + 1
        emit("SEND", m)
        await("SEND_DONE")
      end
    else
      while true do
        m = await("RECEIVE")
        emit("LEDS", m.d8)
      end
    end
  end)
  w:advance(30 * SEC + 200)   -- 3o SEND em 30,096 s; o quadro chega 5 ticks depois
  -- contador 3 = 0b011: LED0 e LED1 acesos
  for _, id in ipairs({ 12, 21, 22 }) do
    T.eq(w.byid[id].leds, { 1, 1, 0 }, "nó " .. id)
  end
  T.eq(w.byid[11].leds, { 0, 0, 0 })
end)

T.test("slides: Blink, três trilhas em par piscando em 1, 2 e 4 s", function()
  local toggles = { 0, 0, 0 }
  local w = world(1, 1, function()
    par(function() while true do await(1 * SEC); emit("LED0", 2); toggles[1] = toggles[1] + 1 end end,
        function() while true do await(2 * SEC); emit("LED1", 2); toggles[2] = toggles[2] + 1 end end,
        function() while true do await(4 * SEC); emit("LED2", 2); toggles[3] = toggles[3] + 1 end end)
  end)
  w:advance(8 * SEC)
  T.eq(toggles, { 8, 4, 2 })
  T.eq(w.byid[11].leds, { 0, 0, 0 }, "número par de toggles: tudo apagado")
  w:advance(1 * SEC)
  T.eq(w.byid[11].leds, { 1, 0, 0 })
end)

T.test("split-phase: REQ_TEMP e depois TEMP com o valor do sensor", function()
  local got
  local w = world(1, 1, function()
    emit("REQ_TEMP")
    got = await("TEMP")
  end)
  w.sensors:set(w.byid[11], "TEMP", 321)
  w:advance(10)
  T.eq(got, 321)
end)

T.test("Q_READY só dispara quando a fila estava vazia", function()
  local readies = 0
  local w = world(1, 1, function(N)
    local m = N.newMsg()
    par(function()
          while true do await("Q_READY"); readies = readies + 1 end
        end,
        function()
          N.qPut(m); N.qPut(m)     -- 2a entra com a fila não vazia
          await(10)
          N.qClear()
          N.qPut(m)                -- fila vazia de novo: dispara
        end)
  end)
  w:advance(100)
  T.eq(readies, 2)
end)

T.test("Q_READY: quem não esvazia a fila fica parado (o bug é reproduzido)", function()
  local sent = 0
  local w = world(1, 2, function(N)
    if N.getNodeId() ~= 11 then return end
    local m, out = N.newMsg(), N.newMsg()
    m.target = 12
    par(function()
          while true do           -- ERRADO: pega só uma por Q_READY
            await("Q_READY")
            if N.qGet(out) == N.SUCCESS then
              emit("SEND", out); await("SEND_DONE"); sent = sent + 1
            end
          end
        end,
        function()
          N.qPut(m); N.qPut(m); N.qPut(m)
        end)
  end)
  w:advance(5 * SEC)
  T.eq(sent, 1, "só a primeira sai; as outras ficam presas na fila")
  T.eq(w.byid[11].queue.n, 2)
end)

T.test("fila: no máximo 10, qPut falha cheia, cópia por valor", function()
  local res, seqs = {}, {}
  world(1, 1, function(N)
    local m, out = N.newMsg(), N.newMsg()
    for i = 1, 11 do
      m.seq = i
      res[i] = N.qPut(m)
    end
    while N.qGet(out) == N.SUCCESS do seqs[#seqs + 1] = out.seq end
  end)
  T.eq(res[10], 0); T.eq(res[11], 1)
  T.eq(seqs, { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 })
end)

T.test("rádio: SEND_DONE chega após tx_time e a msg chega só ao alcance", function()
  local got, done_at = {}, nil
  local w = world(1, 3, function(N)
    local id = N.getNodeId()
    if id == 11 then
      local m = N.newMsg(); m.source = 11; m.target = N.BROADCAST; m.seq = 5
      emit("SEND", m)
      await("SEND_DONE")
      done_at = N.getTime()
    else
      local r = await("RECEIVE")
      got[id] = r.seq
    end
  end, { loss = 0, jitter = 0, range = 1, mac_window = 0 })
  w:advance(1000)
  T.eq(done_at, 48)
  T.eq(got[12], 5)
  T.eq(got[13], nil, "nó 13 está a 2 células")
end)

T.test("rádio: dois vizinhos transmitindo juntos colidem no receptor do meio", function()
  local got = 0
  local w = world(1, 3, function(N)
    local id = N.getNodeId()
    local m = N.newMsg(); m.source = id; m.target = 12
    if id ~= 12 then
      emit("SEND", m); await("SEND_DONE")
    else
      while true do await("RECEIVE"); got = got + 1 end
    end
  end, { loss = 0, jitter = 0, range = 1, csma = false, mac_window = 0 })
  w:advance(1000)
  T.eq(got, 0)
  T.ok(w.radio.stats.collisions >= 1)
end)

T.test("rádio: SEND_ACK devolve TRUE se entregue e FALSE se o destino está morto", function()
  local res = {}
  local w = world(1, 2, function(N)
    if N.getNodeId() ~= 11 then while true do await("RECEIVE") end end
    local m = N.newMsg(); m.source = 11; m.target = 12
    emit("SEND_ACK", m); res[1] = await("SEND_DONE_ACK")
    await(1000)
    emit("SEND_ACK", m); res[2] = await("SEND_DONE_ACK")
  end)
  w:advance(500)
  w:kill(12)
  w:advance(2000)
  T.eq(res, { 1, 0 })
end)

T.test("basestation repassa 1 msg a cada ~95 ms e descarta o resto em silêncio", function()
  local acks = {}
  local w = world(1, 1, function(N)
    local m = N.newMsg(); m.source = 11; m.target = 1
    for i = 1, 3 do
      m.seq = i
      emit("SEND_ACK", m)
      acks[i] = await("SEND_DONE_ACK")   -- sem pausa: chegadas a 48 ticks
    end
  end)
  w:advance(1000)
  T.eq(acks, { 1, 1, 1 }, "ACK volta TRUE mesmo descartando")
  T.eq(#w.bslog, 2)
  T.eq(w.radio.stats.bs_drops, 1)
end)

T.test("mesma semente dá a mesma execução no mundo", function()
  local function run()
    local w = world(3, 3, function(N)
      local m = N.newMsg(); m.source = N.getNodeId(); m.target = N.BROADCAST
      while true do
        await(N.random() % 300)
        emit("SEND", m); await("SEND_DONE")
      end
    end, { loss = 0.1 })
    w:advance(20 * SEC)
    return w.radio.stats.delivered, w.radio.stats.collisions, w.rt.stats.reactions
  end
  local a1, b1, c1 = run()
  local a2, b2, c2 = run()
  T.eq({ a1, b1, c1 }, { a2, b2, c2 })
end)

T.test("erro num nó aparece no mundo e não derruba os outros", function()
  local w = world(1, 2, function(N)
    if N.getNodeId() == 12 then await(10); error("falha de teste") end
    while true do await(100) end
  end)
  w:advance(50)
  T.ok(w.byid[12].error and w.byid[12].error:find("falha de teste"))
  T.ok(w.byid[11].alive)
end)
