-- O mapa da rede: nós com 3 LEDs e sensores, a árvore e os quadros no ar.
-- Só LÊ o estado do mundo. A geometria é calculada em layout(), fora do
-- love.draw; o fundo estático (enlaces de rádio) fica num Canvas.
local Th = require "ui.theme"
local lg = love.graphics

local Map = {}

local SENSORS = { "TEMP", "PHOTO", "VOLTS" }
local SENSOR_LABEL = { TEMP = "t", PHOTO = "p", VOLTS = "v" }
Map.VIS = 0.45          -- segundos reais que um quadro fica visível
local REPLAY_ROOT = { id = 11 }

-- nodes: lista com id, gx, gy (grade); rect: {x, y, w, h}
function Map.layout(nodes, rect, links)
  local maxx, maxy = 1, 1
  for _, n in ipairs(nodes) do
    if n.gx > maxx then maxx = n.gx end
    if n.gy > maxy then maxy = n.gy end
  end
  local pad = 34
  local cell = math.min((rect.w - 2 * pad) / maxx, (rect.h - 2 * pad) / maxy)
  local ox = rect.x + (rect.w - cell * maxx) / 2
  local oy = rect.y + (rect.h - cell * maxy) / 2 + 6
  local L = { cell = cell, r = math.max(7, math.min(22, cell * 0.24)), rect = rect, pos = {},
              sensor_boxes = {}, show_sensors = cell >= 85, nodes = nodes }
  for _, n in ipairs(nodes) do
    local x, y = ox + (n.gx - 0.5) * cell, oy + (n.gy - 0.5) * cell
    L.pos[n.id] = { x, y }
    if L.show_sensors then
      local boxes = {}
      for i, s in ipairs(SENSORS) do
        boxes[i] = { sensor = s, x = x - cell * 0.42 + (i - 1) * cell * 0.28, y = y + L.r + 4,
                     w = cell * 0.28, h = 12 }
      end
      L.sensor_boxes[n.id] = boxes
    end
  end
  -- fundo estático: os enlaces de rádio possíveis, num Canvas
  L.canvas = lg.newCanvas(rect.w, rect.h)
  lg.setCanvas(L.canvas)
  lg.clear(0, 0, 0, 0)
  lg.push()
  lg.translate(-rect.x, -rect.y)
  Th.set(Th.line, 0.35)
  lg.setLineWidth(1)
  if links then
    for _, n in ipairs(nodes) do
      local a = L.pos[n.id]
      for _, nb in ipairs(n.nbrs or {}) do
        if nb.id > n.id then
          local b = L.pos[nb.id]
          lg.line(a[1], a[2], b[1], b[2])
        end
      end
    end
  end
  lg.pop()
  lg.setCanvas()
  return L
end

function Map.node_at(L, x, y)
  local best, bd = nil, (L.r + 6) ^ 2
  for id, p in pairs(L.pos) do
    local d = (p[1] - x) ^ 2 + (p[2] - y) ^ 2
    if d < bd then best, bd = id, d end
  end
  return best
end

function Map.sensor_at(L, x, y)
  for id, boxes in pairs(L.sensor_boxes) do
    for _, b in ipairs(boxes) do
      if x >= b.x and x <= b.x + b.w and y >= b.y and y <= b.y + b.h then return id, b.sensor end
    end
  end
end

local function draw_bs(L, root)
  local p = L.pos[root.id]
  local x, y = p[1] - L.cell * 0.5, p[2] - L.cell * 0.5
  Th.set(Th.accent, 0.55)
  lg.setLineWidth(1.5)
  lg.line(x + 7, y + 7, p[1], p[2])
  Th.set(Th.panel2)
  lg.rectangle("fill", x - 9, y - 9, 18, 18, 3)
  Th.set(Th.accent)
  lg.rectangle("line", x - 9, y - 9, 18, 18, 3)
  lg.setFont(Th.tiny)
  lg.print("BS", x - 6, y - 5)
  return x, y
end

-- Gêmeo: estado vivo do mundo.
function Map.draw_world(L, w, sel, now_real)
  local r = L.r
  lg.setColor(1, 1, 1)
  lg.draw(L.canvas, L.rect.x, L.rect.y)

  local bsx, bsy = draw_bs(L, w.root)

  -- árvore: aresta de cada nó até o pai
  lg.setLineWidth(math.max(1.5, r * 0.16))
  for _, n in ipairs(w.list) do
    local p = n.alive and n.vars and n.vars.parent
    local pn = p and w.byid[p]
    if pn and pn.alive and not n.is_root then
      local a, b = L.pos[n.id], L.pos[pn.id]
      Th.set(Th.depth(n.vars.hops), 0.85)
      lg.line(a[1], a[2], b[1], b[2])
      -- ponta na direção do pai
      local dx, dy = b[1] - a[1], b[2] - a[2]
      local d = math.sqrt(dx * dx + dy * dy)
      if d > 0 then
        lg.circle("fill", b[1] - dx / d * (r + 3), b[2] - dy / d * (r + 3), math.max(2, r * 0.18))
      end
    end
  end

  -- quadros no ar (animação em tempo real, independente da velocidade)
  local rec = w.radio.recent
  for i = 1, #rec do
    local q = rec[i]
    local age = q.rt0 and (now_real - q.rt0) or 0
    if age <= Map.VIS then
      local t = age / Map.VIS
      local c = Th.msg[q.type] or Th.text
      local a = L.pos[q.from.id]
      if q.to == 0xFFFF then
        Th.set(c, (q.type == 3 and 0.25 or 0.5) * (1 - t))
        lg.setLineWidth(q.type == 3 and 1 or 2)
        lg.circle("line", a[1], a[2], r + t * L.cell * (q.type == 3 and 0.7 or 1.2))
      else
        local bx, by
        if q.to == w.BS then
          bx, by = bsx, bsy
        elseif L.pos[q.to] then
          bx, by = L.pos[q.to][1], L.pos[q.to][2]
        end
        if bx then
          local lost = false
          for k = 1, #q.lost do if q.lost[k].id == q.to then lost = true end end
          if lost and t > 0.5 then
            -- perdida: pisca e some no meio do caminho
            local mx, my = (a[1] + bx) / 2, (a[2] + by) / 2
            local blink = math.floor(age * 20) % 2 == 0 and 1 or 0.25
            Th.set(Th.bad, blink * (1 - t))
            lg.setLineWidth(2)
            lg.line(mx - 5, my - 5, mx + 5, my + 5)
            lg.line(mx - 5, my + 5, mx + 5, my - 5)
          else
            local x, y = a[1] + (bx - a[1]) * t, a[2] + (by - a[2]) * t
            Th.set(c, 1 - t * 0.4)
            lg.circle("fill", x, y, math.max(3, r * 0.28))
          end
        end
      end
    end
  end

  -- nós
  for _, n in ipairs(w.list) do
    local p = L.pos[n.id]
    local x, y = p[1], p[2]
    local h = n.vars and n.vars.hops
    if n.alive then
      Th.set(Th.panel2)
      lg.circle("fill", x, y, r)
      local ring = Th.depth(h)
      if n.vars and n.vars.repairing then
        ring = Th.warn
        Th.set(Th.warn, 0.25 + 0.2 * math.sin(now_real * 8))
        lg.circle("fill", x, y, r + 5)
      elseif n.vars and n.vars.parent == 0 then
        ring = Th.faint
      end
      Th.set(ring)
      lg.setLineWidth(n.is_root and 3.5 or 2)
      lg.circle("line", x, y, r)
    else
      Th.set(n.error and Th.bad or Th.faint, 0.6)
      lg.setLineWidth(2)
      lg.circle("line", x, y, r)
      lg.line(x - r * 0.6, y - r * 0.6, x + r * 0.6, y + r * 0.6)
      lg.line(x - r * 0.6, y + r * 0.6, x + r * 0.6, y - r * 0.6)
    end
    if sel == n.id then
      Th.set(Th.text)
      lg.setLineWidth(1.5)
      lg.circle("line", x, y, r + 6)
    end
    -- id
    lg.setFont(r >= 14 and Th.small or Th.tiny)
    Th.set(n.alive and Th.text or Th.dim)
    lg.printf(tostring(n.id), x - r, y - (r >= 14 and 2 or 5), 2 * r, "center")
    -- LEDs
    if n.leds and r >= 10 then
      for i = 1, 3 do
        local lx, ly = x + (i - 2) * r * 0.42, y - r * 0.42
        if n.leds[i] == 1 then
          Th.set(Th.leds[i])
          lg.circle("fill", lx, ly, r * 0.15 + 1)
        else
          Th.set(Th.line)
          lg.circle("fill", lx, ly, r * 0.12)
        end
      end
    end
    -- nível
    if h and h < 255 and r >= 12 then
      lg.setFont(Th.tiny)
      Th.set(Th.dim)
      lg.print("n" .. h, x + r * 0.75, y - r - 6)
    end
    -- sensores (roda do mouse muda)
    local boxes = L.sensor_boxes[n.id]
    if boxes and n.sensor then
      lg.setFont(Th.tiny)
      for _, b in ipairs(boxes) do
        Th.set(Th.dim)
        lg.print(SENSOR_LABEL[b.sensor] .. n.sensor[b.sensor], b.x, b.y)
      end
    end
  end
end

-- Replay: posições da run; cada nó brilha quando uma leitura dele chega.
function Map.draw_replay(L, R, sel, now_real)
  local r = L.r
  lg.setColor(1, 1, 1)
  lg.draw(L.canvas, L.rect.x, L.rect.y)
  if L.pos[11] then draw_bs(L, REPLAY_ROOT) end
  for _, n in ipairs(L.nodes) do
    local p = L.pos[n.id]
    local x, y = p[1], p[2]
    local st = R.node[n.id]
    local age = st and st.flash and (now_real - st.flash) or 99
    if age < 0.6 then
      Th.set(Th.msg[2], 0.5 * (1 - age / 0.6))
      lg.circle("fill", x, y, r + 8 * (1 - age / 0.6) + 2)
    end
    Th.set(Th.panel2)
    lg.circle("fill", x, y, r)
    local d = st and st.delivery
    local c = not d and Th.faint or (d >= 0.99 and Th.good or (d >= 0.9 and Th.warn or Th.bad))
    Th.set(c)
    lg.setLineWidth(n.id == 11 and 3.5 or 2)
    lg.circle("line", x, y, r)
    if sel == n.id then
      Th.set(Th.text)
      lg.circle("line", x, y, r + 6)
    end
    lg.setFont(r >= 14 and Th.small or Th.tiny)
    Th.set(Th.text)
    lg.printf(tostring(n.id), x - r, y - 6, 2 * r, "center")
    if st and r >= 12 then
      lg.setFont(Th.tiny)
      Th.set(Th.dim)
      lg.printf(st.count .. (d and string.format(" · %d%%", math.floor(d * 100 + 0.5)) or ""),
        x - r * 2, y + r + 3, r * 4, "center")
    end
  end
end

return Map
