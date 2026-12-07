-- V2: auto-recuperação da árvore. Só existe no gêmeo.
--
-- Parte da v3e (fase por ID, ACK com 3 tentativas, descarte da última
-- leitura) e acrescenta:
--   1. Heartbeat: quem tem filhos manda HB(nível) em broadcast a cada HB_PERIODO.
--   2. Detecção: o filho roda par_or entre "ouvir o HB do pai" e TIMEOUT.
--      Três envios seguidos sem ACK para o pai também contam (PAI_MORTO).
--   3. Reparo: o órfão avisa os filhos (HB com nível INF, o "veneno"), espera
--      o aviso descer pela subárvore, manda JOIN_REQ e escolhe, entre os
--      JOIN_ACK, o vizinho de menor nível. Quem está sem rota não responde,
--      e o filho direto também não: assim a subárvore não vira pai de quem
--      a alimenta (sem ciclo).
--   4. Propagação: o nível vem no HB; quando o do pai muda, o filho corrige.
--   5. Mensagens: as da fila do nó morto se perdem; as do órfão esperam o
--      reparo (o destino é decidido na hora do envio, não na hora do qPut).
--
-- O rádio é um só, mas agora três trilhas transmitem (fila, HB e reparo).
-- O acesso é serializado por `enviar`, um mutex feito com um evento interno:
-- como uma reação roda até o fim sem interrupção, "testar e marcar ocupado"
-- é atômico, sem condição de corrida.

local ceu = require "runtime"
local msg = require "terranet.msg"
local await, emit, par, par_or = ceu.await, ceu.emit, ceu.par, ceu.par_or
local SEC = ceu.SEC

local function program(T)
  local P = T.params
  local ROOT = P.root or 11
  local BASESTATION, NO_PARENT = 1, 0
  local T_SETUP, T_DATA, T_HB, T_JOIN_REQ, T_JOIN_ACK = 1, 2, 3, 4, 5
  local INF = 255                         -- nível de quem está sem rota
  local MAX_HOPS = 30                     -- acima disso, suspeita de ciclo
  local PERIODO = P.periodo or 10 * SEC
  local PAUSA_FILA = 50
  local COLS, SLOT_MS = P.cols_fase or 9, P.slot_ms or 120
  local HB_PERIODO = P.hb or 2 * SEC
  local TIMEOUT = P.timeout or 6 * SEC
  local ESPERA_VENENO = 400               -- o aviso desce ~50 ticks por nível
  local JANELA_JOIN = 300                 -- quanto espero por JOIN_ACKs
  local USA_ACK = P.ack ~= false

  local me = T.getNodeId()
  local parent, myHops = NO_PARENT, INF
  local seqNo, uOrig, uSeq = 0, 0, 0
  local temFilhos = false
  local falhas = 0                        -- envios seguidos ao pai sem ACK
  local reparando = false
  local ocupado = false                   -- o rádio está com alguém?

  local rx, outMsg, sample = msg.new(msg.appMsg), msg.new(msg.appMsg), msg.new(msg.appMsg)
  local beacon, hb, ctl = msg.new(msg.appMsg), msg.new(msg.appMsg), msg.new(msg.appMsg)
  local cand = msg.new(msg.appMsg)

  local vars = T.vars
  vars.repairs = 0
  local function publish()
    vars.parent, vars.hops, vars.seq = parent, myHops, seqNo
    vars.repairing, vars.children = reparando, temFilhos
  end

  -- Mutex do rádio: espera o rádio livre, envia e libera.
  -- Devolve true se o envio foi confirmado (ou se não pedia ACK).
  local function enviar(m, com_ack)
    while ocupado do await("RADIO_LIVRE") end
    ocupado = true
    local ok = true
    if com_ack then
      ok = false
      for _ = 1, 3 do
        emit("SEND_ACK", m)
        if await("SEND_DONE_ACK") == T.TRUE then ok = true; break end
        await(T.random() % 100)
      end
    else
      emit("SEND", m)
      await("SEND_DONE")
    end
    ocupado = false
    emit("RADIO_LIVRE")
    return ok
  end

  local function adota(novo_pai, nivel_pai)
    parent, myHops = novo_pai, nivel_pai + 1
    publish()
    emit("NOVO_PAI")
  end

  if me == ROOT then
    parent, myHops = BASESTATION, 0
    beacon.type, beacon.source, beacon.target, beacon.hops = T_SETUP, me, T.BROADCAST, 0
    T.qPut(beacon)
  end
  publish()

  -- (A) FILA: como na v3e, mas o destino do DATA é o pai ATUAL, e um órfão
  -- segura a mensagem até o reparo terminar.
  local function fila()
    while true do
      while T.qGet(outMsg) == T.SUCCESS do
        if outMsg.type == T_DATA then
          while parent == NO_PARENT do await("NOVO_PAI") end
          outMsg.source, outMsg.target = me, parent
          local com_ack = USA_ACK and me ~= ROOT
          if enviar(outMsg, com_ack) then
            falhas = 0
          elseif com_ack then
            falhas = falhas + 1
            if falhas >= 3 then
              falhas = 0
              emit("PAI_MORTO")          -- o pai não confirma nada há 3 envios
            end
          end
        else
          enviar(outMsg, false)          -- SETUP é broadcast
        end
        await(me == ROOT and 55 or PAUSA_FILA)
      end
      await("Q_READY")
    end
  end

  -- (B1) FLOOD inicial: igual ao porte, mas só enquanto não tenho pai.
  local function flood()
    while true do
      msg.copy(rx, await("RECEIVE", T_SETUP))
      if parent == NO_PARENT and not reparando then
        adota(rx.source, rx.hops)
        await(T.random() % 200)
        beacon.type, beacon.source, beacon.target, beacon.hops = T_SETUP, me, T.BROADCAST, myHops
        T.qPut(beacon)
      end
    end
  end

  -- (B2) DADOS: roteamento salto a salto, com o descarte da v3e. Quem me
  -- manda dados é meu filho: a partir daí eu passo a mandar HB.
  local function dados()
    local d = msg.new(msg.appMsg)
    while true do
      msg.copy(d, await("RECEIVE", T_DATA))
      if d.target == me then
        if not temFilhos then
          temFilhos = true
          publish()
        end
        if d.origin ~= uOrig or d.seq ~= uSeq then
          uOrig, uSeq = d.origin, d.seq
          if me == ROOT then emit("LED2", T.TOGGLE) end
          T.qPut(d)                      -- source/target são decididos no envio
        end
      end
    end
  end

  -- (C) LEITURA periódica, com a fase por ID.
  local function leitura()
    emit("LED1", T.ON)
    if me >= 11 and me < 100 then
      await(((math.floor(me / 10) - 1) * COLS + (me % 10 - 1)) * SLOT_MS)
    end
    while true do
      await(PERIODO)
      if parent ~= NO_PARENT then
        emit("REQ_TEMP")
        sample.temp = await("TEMP")
        sample.type, sample.origin = T_DATA, me
        seqNo = seqNo + 1
        sample.seq, sample.gen = seqNo, T.getTime()
        publish()
        T.qPut(sample)
      end
    end
  end

  -- (D) HEARTBEAT: quem tem filhos anuncia o próprio nível.
  local function heartbeat()
    while true do
      await(HB_PERIODO + T.random() % 200)
      if temFilhos and parent ~= NO_PARENT then
        hb.type, hb.source, hb.target, hb.hops = T_HB, me, T.BROADCAST, myHops
        enviar(hb, false)
      end
    end
  end

  -- O reparo: veneno para a subárvore, JOIN_REQ, escolhe o melhor JOIN_ACK.
  local function reparar(motivo)
    vars.last_reason = motivo
    vars.repairs = vars.repairs + 1
    reparando, temFilhos = true, false
    parent, myHops = NO_PARENT, INF
    publish()
    emit("LED0", T.ON)

    -- 1. aviso aos filhos: "estou sem rota". Vai duas vezes porque broadcast
    --    não tem ACK; se ainda assim se perder, o filho cai pelo TIMEOUT.
    for _ = 1, 2 do
      ctl.type, ctl.source, ctl.target, ctl.hops = T_HB, me, T.BROADCAST, INF
      enviar(ctl, false)
      await(ESPERA_VENENO / 2)
    end

    while parent == NO_PARENT do
      -- 2. pergunta aos vizinhos
      ctl.type, ctl.source, ctl.target, ctl.hops = T_JOIN_REQ, me, T.BROADCAST, INF
      enviar(ctl, false)
      -- 3. junta as respostas durante a janela e fica com a de menor nível
      local melhor, melhor_nivel = NO_PARENT, INF
      par_or(
        function()
          while true do
            msg.copy(cand, await("RECEIVE", T_JOIN_ACK))
            -- origin = o pai de quem respondeu: se for eu, é meu filho (ciclo)
            if cand.target == me and cand.origin ~= me and cand.hops < melhor_nivel then
              melhor, melhor_nivel = cand.source, cand.hops
            end
          end
        end,
        function() await(JANELA_JOIN) end)
      if melhor ~= NO_PARENT then
        adota(melhor, melhor_nivel)
      else
        await(SEC + T.random() % SEC)    -- ninguém com rota ainda: tenta de novo
      end
    end
    reparando = false
    publish()
    emit("LED0", T.OFF)
  end

  -- (E) DETECÇÃO: par_or entre o HB do pai e o TIMEOUT.
  local function vigia()
    while true do
      if parent == NO_PARENT or me == ROOT then
        await("NOVO_PAI")
      else
        local motivo
        local pai = parent
        -- Só arma o TIMEOUT depois do primeiro HB: o pai só descobre que é
        -- pai quando recebe meu primeiro dado. Até lá, vale o PAI_MORTO.
        local armado = false
        par_or(
          function()
            while true do
              local r
              if armado then
                r = par_or(
                  function() repeat msg.copy(hb, await("RECEIVE", T_HB)) until hb.source == pai end,
                  function() await(TIMEOUT) end)
              else
                repeat msg.copy(hb, await("RECEIVE", T_HB)) until hb.source == pai
                r = 1
              end
              if r == 2 then motivo = "timeout"; return end
              armado = true
              if hb.hops >= INF then motivo = "pai sem rota"; return end
              if hb.hops + 1 ~= myHops then
                myHops = hb.hops + 1         -- o nível do pai mudou: corrijo
                publish()
              end
              if myHops > MAX_HOPS then motivo = "nível alto (ciclo?)"; return end
            end
          end,
          function() await("PAI_MORTO"); motivo = "sem ACK" end,
          function() await("NOVO_PAI") end)    -- trocou de pai por fora
        if motivo and parent == pai then reparar(motivo) end
      end
    end
  end

  -- (F) RESPONDE JOIN_REQ: só quem tem rota, e nunca ao próprio pai.
  local function responde()
    local req, ack = msg.new(msg.appMsg), msg.new(msg.appMsg)
    while true do
      msg.copy(req, await("RECEIVE", T_JOIN_REQ))
      if parent ~= NO_PARENT and myHops < INF and req.source ~= parent then
        local quem = req.source
        await(T.random() % 60)           -- espalha as respostas dos vizinhos
        if parent ~= NO_PARENT and myHops < INF then
          ack.type, ack.source, ack.target = T_JOIN_ACK, me, quem
          ack.hops, ack.origin = myHops, parent
          enviar(ack, false)
        end
      end
    end
  end

  -- (G) ENTRADA: quem liga (ou religa) e não ouve o flood em 3 s pede para entrar.
  local function entrada()
    if me == ROOT then return end
    local w = par_or(function() await("NOVO_PAI") end, function() await(3 * SEC) end)
    if w == 2 and parent == NO_PARENT and not reparando then reparar("sem pai ao ligar") end
  end

  par(fila, flood, dados, leitura, heartbeat, vigia, responde, entrada)
end

return program
