-- Heap mínimo de timers: um por mundo (runtime), compartilhado por todos os nós.
--
-- Cada entrada é { time, seq, fn, a, b, cancelled }. A ordem é por tempo e,
-- no empate, por ordem de criação (seq): isso torna a simulação determinística.
-- Cancelar é preguiçoso: a entrada fica no heap marcada e é ignorada ao sair.

local Heap = {}
Heap.__index = Heap

function Heap.new()
  return setmetatable({ n = 0, seq = 0, live = 0 }, Heap)
end

local function less(x, y)
  if x.time ~= y.time then return x.time < y.time end
  return x.seq < y.seq
end

function Heap:push(time, fn, a, b)
  self.seq = self.seq + 1
  local e = { time = time, seq = self.seq, fn = fn, a = a, b = b, cancelled = false }
  local n = self.n + 1
  self.n = n
  self[n] = e
  -- sobe
  while n > 1 do
    local p = math.floor(n / 2)
    if less(self[n], self[p]) then
      self[n], self[p] = self[p], self[n]
      n = p
    else
      break
    end
  end
  return e
end

function Heap:peek()
  return self[1]
end

function Heap:pop()
  local n = self.n
  if n == 0 then return nil end
  local top = self[1]
  self[1] = self[n]
  self[n] = nil
  n = n - 1
  self.n = n
  -- desce
  local i = 1
  while true do
    local l, r = i * 2, i * 2 + 1
    local m = i
    if l <= n and less(self[l], self[m]) then m = l end
    if r <= n and less(self[r], self[m]) then m = r end
    if m == i then break end
    self[i], self[m] = self[m], self[i]
    i = m
  end
  return top
end

function Heap:size()
  return self.n
end

return Heap
