-- Escalonador de UM nó: as trilhas (corrotinas) e quem espera o quê.
--
-- Semântica (a mesma do Céu-T):
--   * Uma trilha roda até o próximo await, sem ser interrompida. Nunca há duas
--     trilhas rodando ao mesmo tempo, então não existe condição de corrida.
--   * Um evento externo (post) ou um timer começa uma REAÇÃO: acorda todas as
--     trilhas que o esperavam, em ordem de registro, uma de cada vez.
--   * emit de evento interno é tratado na hora, em pilha: quem esperava roda
--     agora, e o emissor continua depois.
--   * Uma trilha é sempre filha de um par (par, par_or, par_and) ou é a raiz
--     do programa. O par cuida do aborto (ver runtime/par.lua).
--
-- Este arquivo não sabe nada de rádio, LÖVE ou TerraNet.

local Scheduler = {}
Scheduler.__index = Scheduler

-- Marcadores que uma trilha devolve no yield para o escalonador.
local PAR  = {}   -- "estou parada esperando meu par terminar"
local DEAD = {}   -- "fui abortada enquanto rodava; não me retome"
Scheduler.PAR, Scheduler.DEAD = PAR, DEAD

-- A trilha que está rodando agora (pilha, por causa de emit aninhado).
Scheduler.current = nil        -- escalonador corrente
Scheduler.current_trail = nil  -- trilha corrente

function Scheduler.new(rt, id, outputs)
  return setmetatable({
    rt = rt,
    id = id,
    outputs = outputs or {},   -- nome -> function(sched, valor): eventos de saída
    waiting = {},              -- evento -> lista de trilhas, em ordem de registro
    error = nil,               -- mensagem, se o nó morreu por erro
    dead = false,              -- nó desligado (kill ou erro)
    trails = 0,                -- trilhas vivas (para medir memória)
    root = nil,
    pool = {},                 -- buffers de acordar, um por profundidade de emit
    depth = 0,
  }, Scheduler)
end

---------------------------------------------------------------------------
-- Trilhas

function Scheduler:new_trail(fn, par, index)
  self.trails = self.trails + 1
  return {
    co = coroutine.create(fn),
    sched = self,
    par = par,          -- o par de que sou filha (nil na raiz)
    index = index,      -- minha posição no par (para par_or dizer quem venceu)
    dead = false,
    wait_ev = nil,      -- evento que espero
    wait_key = nil,     -- filtro do evento (ex.: tipo da mensagem)
    timer = nil,        -- entrada no heap, se espero tempo
    child_par = nil,    -- o par que estou executando
  }
end

-- Proteção contra laço sem await: um gancho de contagem de instruções.
-- Funciona porque o programa do nó roda com JIT desligado (ver runtime/init).
local function loop_hook()
  error("laço sem await: a trilha passou do limite de passos numa reação", 2)
end

function Scheduler:set_hook(tr)
  local limit = self.rt.step_limit
  if limit and tr then debug.sethook(tr.co, loop_hook, "", limit) end
end

-- Retoma uma trilha e registra o que ela passou a esperar.
function Scheduler:resume(tr, ...)
  if tr.dead or self.dead then return end
  local prev_s, prev_t = Scheduler.current, Scheduler.current_trail
  Scheduler.current, Scheduler.current_trail = self, tr
  self.rt.stats.wakes = self.rt.stats.wakes + 1

  self:set_hook(tr)
  local ok, a, b = coroutine.resume(tr.co, ...)
  if self.rt.step_limit then
    debug.sethook(tr.co)
    debug.sethook()
    -- no LuaJIT o gancho é global: devolve a proteção a quem me retomou
    if prev_t and prev_s and not prev_t.dead then prev_s:set_hook(prev_t) end
  end

  Scheduler.current, Scheduler.current_trail = prev_s, prev_t

  if not ok then
    self:crash(a)
    return
  end
  if tr.dead or self.dead then return end
  if coroutine.status(tr.co) == "dead" then
    self:finished(tr)
    return
  end
  -- a trilha parou num await: registra
  if a == PAR or a == DEAD then
    return
  elseif type(a) == "number" then
    tr.timer = self.rt.timers:push(self.rt.now + a, Scheduler.wake_timer, self, tr)
  else
    tr.wait_ev, tr.wait_key = a, b
    local list = self.waiting[a]
    if not list then
      list = {}
      self.waiting[a] = list
    end
    list[#list + 1] = tr
  end
end

function Scheduler.wake_timer(self, tr)
  tr.timer = nil
  self.rt.stats.reactions = self.rt.stats.reactions + 1
  self:resume(tr)
end

-- Uma trilha terminou (chegou ao fim da função).
function Scheduler:finished(tr)
  tr.dead = true
  self.trails = self.trails - 1
  if tr.par then
    tr.par:child_done(tr)
  end
end

-- Mata uma trilha e, recursivamente, as filhas dela.
function Scheduler:kill_trail(tr)
  if tr.dead then return end
  tr.dead = true
  self.trails = self.trails - 1
  if tr.wait_ev then
    local list = self.waiting[tr.wait_ev]
    for i = 1, #list do
      if list[i] == tr then
        table.remove(list, i)
        break
      end
    end
    tr.wait_ev, tr.wait_key = nil, nil
  end
  if tr.timer then
    tr.timer.cancelled = true
    tr.timer = nil
  end
  if tr.child_par then
    tr.child_par:abort()
  end
end

---------------------------------------------------------------------------
-- Eventos

-- Acorda quem espera `ev` (com filtro `key`, se a espera tiver filtro).
-- Usado para eventos externos (post) e internos (emit).
function Scheduler:dispatch(ev, value, key)
  local list = self.waiting[ev]
  if not list or #list == 0 then return end

  -- separa os que acordam, preservando a ordem; os outros ficam na lista
  self.depth = self.depth + 1
  local buf = self.pool[self.depth]
  if not buf then
    buf = {}
    self.pool[self.depth] = buf
  end
  local nb, j = 0, 0
  for i = 1, #list do
    local tr = list[i]
    if tr.wait_key == nil or tr.wait_key == key then
      nb = nb + 1
      buf[nb] = tr
      tr.wait_ev, tr.wait_key = nil, nil
    else
      j = j + 1
      list[j] = tr
    end
  end
  for i = j + 1, #list do list[i] = nil end

  for i = 1, nb do
    local tr = buf[i]
    buf[i] = nil
    self:resume(tr, value)   -- pula sozinho se a trilha foi abortada no meio
  end
  self.depth = self.depth - 1
end

-- Evento externo: começa uma reação.
function Scheduler:post(ev, value, key)
  if self.dead then return end
  self.rt.stats.reactions = self.rt.stats.reactions + 1
  self:dispatch(ev, value, key)
end

function Scheduler:waiting_count(ev)
  local list = self.waiting[ev]
  return list and #list or 0
end

---------------------------------------------------------------------------
-- Vida do nó

function Scheduler:crash(msg)
  self.error = tostring(msg)
  self:kill()
  if self.rt.on_error then self.rt.on_error(self, self.error) end
end

function Scheduler:kill()
  if self.dead then return end
  self.dead = true
  if self.root then self:kill_trail(self.root) end
  self.waiting = {}
end

return Scheduler
