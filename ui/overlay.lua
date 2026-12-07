-- Overlay de desempenho (F1): tempo de update (média e p95), reações por
-- segundo, trilhas acordadas por reação, memória. Buffers alocados uma vez.
local Th = require "ui.theme"
local lg = love.graphics

local O = { on = false }
local N = 120
local upd, drw = {}, {}
local sorted = {}
for i = 1, N do upd[i], drw[i], sorted[i] = 0, 0, 0 end
local idx, filled = 0, 0
local last = { t = 0, reactions = 0, wakes = 0, rps = 0, wpr = 0, mem = 0 }

function O.record(update_s, draw_s)
  idx = idx % N + 1
  upd[idx], drw[idx] = update_s, draw_s
  if filled < N then filled = filled + 1 end
end

local function stats(buf)
  local s = 0
  for i = 1, filled do
    s = s + buf[i]
    sorted[i] = buf[i]
  end
  for i = filled + 1, N do sorted[i] = math.huge end
  table.sort(sorted)
  local p95 = sorted[math.max(1, math.floor(filled * 0.95))]
  return filled > 0 and s / filled or 0, filled > 0 and p95 or 0
end

-- chamado uma vez por segundo real
function O.sample(rt, real_t)
  local dt = real_t - last.t
  if dt < 1 then return end
  local r, w = rt.stats.reactions, rt.stats.wakes
  last.rps = (r - last.reactions) / dt
  last.wpr = r > last.reactions and (w - last.wakes) / (r - last.reactions) or 0
  last.reactions, last.wakes, last.t = r, w, real_t
  last.mem = collectgarbage("count")
end

function O.draw(world, x, y)
  if not O.on then return end
  local um, u95 = stats(upd)
  local dm, d95 = stats(drw)
  local trails, heap = 0, world and world.rt.timers:size() or 0
  if world then
    for _, n in ipairs(world.list) do
      if n.sched and not n.sched.dead then trails = trails + n.sched.trails end
    end
  end
  local w, h = 300, 150
  Th.set(Th.bg, 0.88)
  lg.rectangle("fill", x, y, w, h, 6)
  Th.set(Th.accent)
  lg.rectangle("line", x, y, w, h, 6)
  lg.setFont(Th.mono)
  Th.set(Th.text)
  lg.print(string.format(
    "DESEMPENHO (F1)\n" ..
    "update  %.3f ms  (p95 %.3f)\n" ..
    "draw    %.3f ms  (p95 %.3f)\n" ..
    "FPS %d   memória %.0f KB\n" ..
    "reações/s %.0f   trilhas/reação %.2f\n" ..
    "nós %d   trilhas vivas %d   heap %d",
    um * 1000, u95 * 1000, dm * 1000, d95 * 1000, love.timer.getFPS(), last.mem,
    last.rps, last.wpr, world and #world.list or 0, trails, heap), x + 12, y + 10)
end

return O
