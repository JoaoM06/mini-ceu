-- V1: porte do mini-projeto Terra (terra/original/), quase linha a linha.
--
-- Um único arquivo cobre as versões que têm runs gravadas, escolhidas por
-- params.variant (as diferenças entre elas são pequenas e estão marcadas):
--   "esqueleto"  o esqueleto do desafio, sem mudanças
--   "v1"         + fase por ID
--   "v2"         + pausa da fila sorteada por nó e flood repetido
--   "v3e"        v1 + ACK com até 3 tentativas + descarte da última leitura
--
-- Cada trilha do `par` do Céu-T virou uma função local com o nome da seção
-- do original: fila (A), flood (B1), dados (B2) e leitura (C). O código Céu-T
-- correspondente está nos comentários `--|`. Desvios: docs/PORTE.md.

local ceu = require "runtime"
local msg = require "terranet.msg"
local await, emit, par = ceu.await, ceu.emit, ceu.par
local SEC = ceu.SEC

local VARIANTS = {
  esqueleto = {},
  v1 = { fase = true },
  v2 = { fase = true, pausa_por_no = true, flood_repetido = true },
  v3e = { fase = true, ack = true, dedup = true },
}

local function program(T)
  local V = VARIANTS[T.params.variant or "v3e"]
  assert(V, "variante desconhecida: " .. tostring(T.params.variant))
  local P = T.params

  --| #define ROOT        11
  --| #define BASESTATION 1
  --| #define NO_PARENT   0
  --| #define T_SETUP     1
  --| #define T_DATA      2
  --| #define PERIODO     10s
  --| #define PAUSA_FILA  50ms
  local ROOT = P.root or 11
  local BASESTATION = 1
  local NO_PARENT = 0
  local T_SETUP, T_DATA = 1, 2
  local PERIODO = P.periodo or 10 * SEC
  local PAUSA_FILA = P.pausa_fila or 50

  --| #define COLS        9
  --| #define SLOT_MS     120
  --| #define PAUSA_RAIZ  55
  local COLS = P.cols_fase or 9
  local SLOT_MS = P.slot_ms or 120
  local PAUSA_RAIZ = 55

  --| var ushort me     = getNodeId();
  --| var ushort parent = NO_PARENT;
  --| var ubyte  myHops = 0;
  --| var ushort seqNo  = 0;
  --| var ushort fase   = 0;
  --| var ushort uOrig = 0;  var ushort uSeq = 0;
  --| var ubyte  tentativa = 0;  var ubyte ok = FALSE;
  local me = T.getNodeId()
  local parent = NO_PARENT
  local myHops = 0
  local seqNo = 0
  local fase = 0
  local uOrig, uSeq = 0, 0
  local tentativa, ok = 0, T.FALSE
  local pausa = 0

  --| var appMsg rx; var appMsg outMsg; var appMsg sample; var appMsg beacon;
  local rx = msg.new(msg.appMsg)
  local outMsg = msg.new(msg.appMsg)
  local sample = msg.new(msg.appMsg)
  local beacon = msg.new(msg.appMsg)

  -- o que a UI mostra (o TerraSim mostrava só LEDs e sensores)
  local vars = T.vars
  local function publish()
    vars.parent, vars.hops, vars.seq = parent, myHops, seqNo
  end

  --| if me == ROOT then
  --|     parent = BASESTATION;  myHops = 0;
  --|     beacon.type = T_SETUP; beacon.source = me; beacon.target = BROADCAST; beacon.hops = 0;
  --|     qPut(beacon);
  --| end
  if me == ROOT then
    parent = BASESTATION
    myHops = 0
    beacon.type = T_SETUP
    beacon.source = me
    beacon.target = T.BROADCAST
    beacon.hops = 0
    T.qPut(beacon)
  end
  publish()

  -- (A) A FILA: um consumidor só, para o rádio nunca ter dois envios juntos.
  local function fila()
    --| loop do
    --|     loop do
    --|         if qGet(outMsg) != SUCCESS then break; end
    while true do
      while true do
        if T.qGet(outMsg) ~= T.SUCCESS then break end
        --| if me == ROOT or outMsg.target == BROADCAST then       [v3e]
        --|     emit SEND(outMsg); await SEND_DONE;
        --| else  ...ACK com até 3 tentativas...
        if not V.ack or me == ROOT or outMsg.target == T.BROADCAST then
          emit("SEND", outMsg)
          await("SEND_DONE")
        else
          --| tentativa = 0; ok = FALSE;
          --| loop do
          --|     emit SEND_ACK(outMsg);
          --|     ok = await SEND_DONE_ACK;
          --|     tentativa = tentativa + 1;
          --|     if ok == TRUE then break; end
          --|     if tentativa >= 3 then break; end
          --|     await (random() % 100)ms;
          --| end
          tentativa = 0
          ok = T.FALSE
          while true do
            emit("SEND_ACK", outMsg)
            ok = await("SEND_DONE_ACK")
            tentativa = tentativa + 1
            if ok == T.TRUE then break end
            if tentativa >= 3 then break end
            await(T.random() % 100)
          end
        end
        if V.pausa_por_no then
          --| if me == ROOT then await (PAUSA_RAIZ)ms;
          --| else pausa = 10 + (random() + me * 37) % 40; await (pausa)ms; end   [v2]
          if me == ROOT then
            await(PAUSA_RAIZ)
          else
            pausa = 10 + (T.random() + me * 37) % 40
            await(pausa)
          end
        else
          --| await PAUSA_FILA;
          await(PAUSA_FILA)
        end
      end
      --| await Q_READY;
      await("Q_READY")
    end
  end

  -- (B1) O FLOOD: só mensagens SETUP chegam aqui.
  local function flood()
    --| loop do
    --|     rx = await RECEIVE(T_SETUP);
    --|     if parent == NO_PARENT then
    --|         parent = rx.source;
    --|         myHops = rx.hops + 1;
    --|         await (random() % 200)ms;
    --|         beacon.type = T_SETUP; beacon.source = me;
    --|         beacon.target = BROADCAST; beacon.hops = myHops;
    --|         qPut(beacon);
    --|     end
    --| end
    while true do
      msg.copy(rx, await("RECEIVE", T_SETUP))
      if parent == NO_PARENT then
        parent = rx.source
        myHops = rx.hops + 1
        publish()
        await(T.random() % 200)
        beacon.type = T_SETUP
        beacon.source = me
        beacon.target = T.BROADCAST
        beacon.hops = myHops
        T.qPut(beacon)
        if V.flood_repetido then
          --| await (300 + random() % 300)ms; qPut(beacon);                  [v2]
          await(300 + T.random() % 300)
          T.qPut(beacon)
        end
      end
    end
  end

  -- (B2) OS DADOS: roteamento salto a salto.
  local function dados()
    --| loop do
    --|     rx = await RECEIVE(T_DATA);
    --|     if rx.target == me then
    --|         if rx.origin != uOrig or rx.seq != uSeq then            [v3e]
    --|             uOrig = rx.origin; uSeq = rx.seq;
    --|             if me == ROOT then emit LED2(TOGGLE); end
    --|             rx.source = me; rx.target = parent;
    --|             qPut(rx);
    --|         end
    --|     end
    --| end
    while true do
      msg.copy(rx, await("RECEIVE", T_DATA))
      if rx.target == me then
        if not V.dedup or rx.origin ~= uOrig or rx.seq ~= uSeq then
          uOrig = rx.origin
          uSeq = rx.seq
          if me == ROOT then emit("LED2", T.TOGGLE) end
          rx.source = me
          rx.target = parent
          T.qPut(rx)
        end
      end
    end
  end

  -- (C) A LEITURA PERIÓDICA: todo nó gera dado, inclusive quem só roteia.
  local function leitura()
    --| emit LED1(ON);                                                     [v3e]
    --| if me >= 11 then
    --|     fase = ((me / 10) - 1) * COLS + ((me % 10) - 1);
    --|     await (fase * SLOT_MS)ms;
    --| end
    if V.ack then emit("LED1", T.ON) end
    if V.fase and me >= 11 then
      fase = (math.floor(me / 10) - 1) * COLS + ((me % 10) - 1)
      await(fase * SLOT_MS)
    end
    --| loop do
    --|     await PERIODO;
    --|     if parent != NO_PARENT then
    --|         emit REQ_TEMP();
    --|         sample.temp = await TEMP;
    --|         sample.type = T_DATA; sample.source = me; sample.target = parent;
    --|         sample.origin = me; seqNo = seqNo + 1; sample.seq = seqNo;
    --|         sample.gen = getTime();
    --|         qPut(sample);
    --|     end
    --| end
    while true do
      await(PERIODO)
      if parent ~= NO_PARENT then
        emit("REQ_TEMP")
        sample.temp = await("TEMP")
        sample.type = T_DATA
        sample.source = me
        sample.target = parent
        sample.origin = me
        seqNo = seqNo + 1
        sample.seq = seqNo
        sample.gen = T.getTime()
        publish()
        T.qPut(sample)
      end
    end
  end

  --| par do (A) with (B1) with (B2) with (C) end
  par(fila, flood, dados, leitura)
end

return program
