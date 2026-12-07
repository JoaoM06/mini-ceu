-- mini-Céu: um runtime reativo síncrono no estilo Céu-T, em Lua puro.
--
-- Um "runtime" (rt) é o mundo lógico: um relógio, um heap de timers único e
-- os nós. Cada nó tem seu próprio escalonador (variáveis e trilhas isoladas).
--
-- API usada dentro do programa de um nó (ver docs e tests/test_runtime.lua):
--   v = await("EVENTO" [, filtro])   espera um evento (filtro = tipo da msg)
--   await(ms)                        espera tempo lógico
--   emit("EVENTO", v)                evento interno, ou de saída se o nó
--                                    tiver um tratador com esse nome
--   par(f...), par_or(f...), par_and(f...)

local Heap = require "runtime.timers"
local Scheduler = require "runtime.scheduler"
local P = require "runtime.par"

local M = {}
M.SEC = 1000          -- o tempo lógico é em milissegundos
M.MIN = 60 * M.SEC

-- await: só devolve o controle ao escalonador dizendo o que espera.
function M.await(what, filter)
  assert(Scheduler.current_trail, "await fora de uma trilha")
  return coroutine.yield(what, filter)
end

-- emit: saída para o ambiente do nó, ou evento interno tratado agora (pilha).
function M.emit(ev, value)
  local sched, tr = Scheduler.current, Scheduler.current_trail
  assert(tr, "emit fora de uma trilha")
  local out = sched.outputs[ev]
  if out then
    out(sched, value)
  else
    sched:dispatch(ev, value, value ~= nil and type(value) == "table" and value.type or nil)
  end
  -- se a reação ao emit abortou o próprio emissor, ele para aqui
  if tr.dead or sched.dead then coroutine.yield(Scheduler.DEAD) end
end

M.par, M.par_or, M.par_and = P.par, P.par_or, P.par_and

---------------------------------------------------------------------------
-- O runtime (mundo lógico)

local Runtime = {}
Runtime.__index = Runtime

function M.new(opts)
  opts = opts or {}
  local rt = setmetatable({
    now = 0,
    timers = Heap.new(),
    nodes = {},
    step_limit = opts.step_limit == nil and 1000000 or opts.step_limit,
    on_error = opts.on_error,
    seed = opts.seed or 1,
    stats = { reactions = 0, wakes = 0 },
  }, Runtime)
  rt.rng = rt.seed % 2147483646 + 1
  return rt
end

-- Gerador determinístico (Park-Miller). Toda aleatoriedade da simulação
-- passa por aqui: mesma semente, mesma execução.
function Runtime:random(n)
  self.rng = (self.rng * 16807) % 2147483647
  if n then return self.rng % n end
  return self.rng
end

-- Cria um nó para `program`, sem rodar. opts.outputs: tratadores de saída.
function Runtime:create(program, opts)
  opts = opts or {}
  -- Com JIT, laços compilados não chamam o gancho de contagem: sem isto a
  -- detecção de laço sem await não funciona no LÖVE (LuaJIT).
  if jit and self.step_limit then jit.off(program, true) end
  local s = Scheduler.new(self, opts.id or (#self.nodes + 1), opts.outputs)
  self.nodes[#self.nodes + 1] = s
  s.root = s:new_trail(program, nil, 1)
  return s
end

-- Primeira reação do nó: roda o programa até o primeiro await.
function Runtime:start(s, arg)
  self.stats.reactions = self.stats.reactions + 1
  s:resume(s.root, arg)
  return s
end

function Runtime:spawn(program, opts)
  return self:start(self:create(program, opts), opts and opts.arg)
end

-- Agenda uma chamada fn(a, b) no instante t (usado por rádio e sensores).
function Runtime:at(t, fn, a, b)
  if t < self.now then t = self.now end
  return self.timers:push(t, fn, a, b)
end

function Runtime:after(ms, fn, a, b)
  return self.timers:push(self.now + ms, fn, a, b)
end

-- Avança o relógio lógico até now + dt, disparando o que vencer no caminho.
function Runtime:advance(dt)
  self:run_until(self.now + dt)
end

function Runtime:run_until(t)
  local h = self.timers
  while true do
    local e = h:peek()
    if not e or e.time > t then break end
    h:pop()
    if not e.cancelled then
      self.now = e.time
      e.fn(e.a, e.b)
    end
  end
  self.now = t
end

-- Executa só a próxima entrada do heap (o "." da UI com a simulação pausada).
function Runtime:step()
  local h = self.timers
  while h:size() > 0 do
    local e = h:pop()
    if not e.cancelled then
      self.now = e.time
      e.fn(e.a, e.b)
      return true
    end
  end
  return false
end

function Runtime:next_time()
  local h = self.timers
  while h:size() > 0 and h:peek().cancelled do h:pop() end
  local e = h:peek()
  return e and e.time
end

return M
