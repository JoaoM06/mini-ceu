-- A fila de mensagens da TerraNet: até 10 mensagens, copiadas por valor.
--
-- Os slots são alocados uma vez (sem lixo por mensagem). O detalhe que importa
-- para o porte: Q_READY só dispara quando algo entra numa fila VAZIA. Quem não
-- esvazia a fila antes de esperar Q_READY fica parado com mensagem dentro;
-- o gêmeo reproduz isso de propósito.

local msg = require "terranet.msg"

local Queue = {}
Queue.__index = Queue

Queue.CAPACITY = 10

function Queue.new(capacity)
  local q = setmetatable({ cap = capacity or Queue.CAPACITY, head = 1, n = 0, slots = {} }, Queue)
  for i = 1, q.cap do q.slots[i] = {} end
  return q
end

-- Devolve true se coube; `was_empty` diz se deve disparar Q_READY.
function Queue:put(m)
  if self.n >= self.cap then return false, false end
  local i = (self.head - 1 + self.n) % self.cap + 1
  msg.copy(self.slots[i], m)
  self.n = self.n + 1
  return true, self.n == 1
end

-- Copia a mensagem mais antiga em `into`. false se vazia.
function Queue:get(into)
  if self.n == 0 then return false end
  msg.copy(into, self.slots[self.head])
  self.head = self.head % self.cap + 1
  self.n = self.n - 1
  return true
end

function Queue:clear()
  self.n, self.head = 0, 1
end

return Queue
