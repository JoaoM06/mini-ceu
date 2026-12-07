-- Cores e fontes da UI (criadas uma vez, nunca no love.draw).
local Th = {}

Th.bg       = { 0.071, 0.078, 0.094 }
Th.panel    = { 0.102, 0.110, 0.133 }
Th.panel2   = { 0.125, 0.135, 0.162 }
Th.line     = { 0.22, 0.24, 0.28 }
Th.text     = { 0.88, 0.90, 0.93 }
Th.dim      = { 0.55, 0.58, 0.64 }
Th.faint    = { 0.32, 0.34, 0.39 }
Th.accent   = { 0.36, 0.72, 0.98 }
Th.good     = { 0.38, 0.82, 0.52 }
Th.warn     = { 0.98, 0.70, 0.28 }
Th.bad      = { 0.95, 0.36, 0.36 }

-- uma cor por tipo de mensagem
Th.msg = {
  [1] = { 0.36, 0.62, 0.98 },   -- SETUP (construção da árvore)
  [2] = { 0.38, 0.85, 0.50 },   -- DATA
  [3] = { 0.78, 0.50, 0.98 },   -- HB
  [4] = { 0.98, 0.62, 0.25 },   -- JOIN_REQ
  [5] = { 0.98, 0.80, 0.30 },   -- JOIN_ACK
}
Th.msg_name = { [1] = "SETUP", [2] = "DATA", [3] = "HB", [4] = "JOIN_REQ", [5] = "JOIN_ACK" }

Th.leds = { { 0.98, 0.30, 0.30 }, { 0.30, 0.92, 0.40 }, { 0.35, 0.60, 1.00 } }

-- cor de profundidade na árvore (nível 0 = raiz)
local depth = {
  { 0.36, 0.72, 0.98 }, { 0.33, 0.80, 0.80 }, { 0.38, 0.82, 0.52 }, { 0.70, 0.84, 0.36 },
  { 0.95, 0.80, 0.33 }, { 0.98, 0.62, 0.30 }, { 0.95, 0.45, 0.40 }, { 0.85, 0.40, 0.70 },
}
function Th.depth(h)
  if not h or h >= 255 then return Th.faint end
  return depth[math.min(#depth, h + 1)]
end

function Th.load()
  Th.font = love.graphics.newFont(13)
  Th.small = love.graphics.newFont(10)
  Th.tiny = love.graphics.newFont(9)
  Th.big = love.graphics.newFont(17)
  Th.mono = love.graphics.newFont(12)
end

function Th.set(c, a)
  love.graphics.setColor(c[1], c[2], c[3], a or 1)
end

return Th
