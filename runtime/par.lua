-- par, par_or e par_and: composição paralela de trilhas, como no Céu-T.
--
--   par(f1, f2, ...)      as trilhas rodam juntas e o par nunca termina
--   par_or(f1, f2, ...)   termina quando a PRIMEIRA trilha termina; as irmãs
--                         são abortadas (seus awaits e timers somem).
--                         Devolve o índice de quem terminou.
--   par_and(f1, f2, ...)  termina quando TODAS terminam
--
-- Quem chama o par fica parado (yield PAR) até o par terminar. As filhas
-- começam na mesma reação, na ordem em que foram escritas.

local Scheduler = require "runtime.scheduler"
local PAR, DEAD = Scheduler.PAR, Scheduler.DEAD

local Par = {}
Par.__index = Par

function Par:child_done(child)
  if self.done then return end
  self.remaining = self.remaining - 1
  local parent_waiting = self.waiting
  if self.kind == "or" then
    self.winner = child.index
    self:abort()                      -- aborta as irmãs que ainda vivem
  elseif self.kind == "and" then
    if self.remaining == 0 then self.done = true end
  end
  -- "par" nunca termina, mesmo que todas as filhas acabem
  if self.done and parent_waiting then
    self.waiting = false
    local parent = self.parent
    parent.child_par = nil
    self.sched:resume(parent, self.winner)
  end
end

function Par:abort()
  self.done = true
  self.waiting = false
  for i = 1, #self.children do
    self.sched:kill_trail(self.children[i])
  end
end

local function run(kind, ...)
  local sched, parent = Scheduler.current, Scheduler.current_trail
  assert(parent, "par/par_or/par_and só podem ser usados dentro de uma trilha")
  local fns = { ... }
  local p = setmetatable({
    kind = kind, sched = sched, parent = parent, children = {},
    remaining = #fns, done = false, waiting = false, winner = nil,
  }, Par)
  parent.child_par = p

  -- cria e inicia cada filha, em ordem, nesta mesma reação
  for i = 1, #fns do
    if p.done then break end          -- par_or já decidido: não inicia o resto
    local child = sched:new_trail(fns[i], p, i)
    p.children[i] = child
    sched:resume(child)
    if parent.dead or sched.dead then coroutine.yield(DEAD) end
  end

  if not p.done then
    p.waiting = true
    coroutine.yield(PAR)              -- acordo quando o par terminar
  end
  parent.child_par = nil
  return p.winner
end

local M = {}
function M.par(...) return run("par", ...) end
function M.par_or(...) return run("or", ...) end
function M.par_and(...) return run("and", ...) end
return M
