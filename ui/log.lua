-- Log da basestation (como o Analyze do TerraSim) e o quadro de métricas.
local Th = require "ui.theme"
local lg = love.graphics

local Log = {}

local function frame(rect, title)
  Th.set(Th.panel)
  lg.rectangle("fill", rect.x, rect.y, rect.w, rect.h)
  Th.set(Th.line)
  lg.line(rect.x, rect.y, rect.x + rect.w, rect.y)
  lg.setFont(Th.small)
  Th.set(Th.dim)
  lg.print(title, rect.x + 12, rect.y + 8)
end

-- events: lista {t, origin, seq, temp, gen}; filtro por nó; t0/scale para tempo
function Log.draw(rect, events, filter, upto, t_of)
  frame(rect, filter and ("LOG DA BASESTATION · só o nó " .. filter .. " (clique no nó de novo para tirar)")
                     or "LOG DA BASESTATION · clique num nó para filtrar")
  lg.setFont(Th.mono)
  local lh = 16
  local rows = math.floor((rect.h - 30) / lh)
  local y = rect.y + 26 + (rows - 1) * lh
  local shown = 0
  local i = upto or #events
  while i >= 1 and shown < rows do
    local e = events[i]
    if not filter or e.origin == filter then
      Th.set(shown == 0 and Th.text or Th.dim)
      lg.print(string.format("t=%7.2f  DATA  orig=%-3d seq=%-4d temp=%-5d gen=%d",
        t_of(e), e.origin, e.seq, e.temp, e.gen), rect.x + 12, y)
      y = y - lh
      shown = shown + 1
    end
    i = i - 1
  end
  if shown == 0 then
    Th.set(Th.faint)
    lg.print("(nada chegou ainda)", rect.x + 12, rect.y + 28)
  end
end

local function stat(x, y, label, value, color)
  lg.setFont(Th.tiny)
  Th.set(Th.dim)
  lg.print(label, x, y)
  lg.setFont(Th.big)
  Th.set(color or Th.text)
  lg.print(value, x, y + 12)
end

-- m: métricas (replay/metrics.compute); extra: {repair, radio stats...}
function Log.draw_metrics(rect, m, extra, title)
  frame(rect, title or "MÉTRICAS")
  if not m or (m.received or 0) == 0 then
    lg.setFont(Th.font)
    Th.set(Th.faint)
    lg.print("— esperando a primeira leitura chegar à basestation", rect.x + 14, rect.y + 34)
    return
  end
  local x0, y0 = rect.x + 14, rect.y + 30
  local cw = (rect.w - 28) / 3
  local d = m.delivery or 0
  stat(x0, y0, "entrega", string.format("%.1f%%", 100 * d), d >= 0.99 and Th.good or (d >= 0.9 and Th.warn or Th.bad))
  stat(x0 + cw, y0, "latência (mediana · p90)", string.format("%.0f · %.0f ms", m.lat_median or 0, m.lat_p90 or 0))
  stat(x0 + 2 * cw, y0, "perda", string.format("%.1f%%", 100 * (1 - d)), Th.text)
  local y1 = y0 + 46
  stat(x0, y1, "leituras/min na base", string.format("%.0f", m.per_minute or 0))
  stat(x0 + cw, y1, "duplicatas · pior nó", string.format("%d · %.0f%%", m.dups or 0, 100 * (m.worst or 0)))
  if extra and extra.repair then
    local r = extra.repair
    stat(x0 + 2 * cw, y1, "tempo de reparo (nó " .. r.killed .. ")",
      r.done and string.format("%.1f s", r.time / 1000) or "reparando…", r.done and Th.good or Th.warn)
  elseif extra and extra.note then
    stat(x0 + 2 * cw, y1, extra.note_label or "", extra.note)
  else
    stat(x0 + 2 * cw, y1, "tempo de reparo", "—", Th.faint)
  end
  if extra and extra.line then
    lg.setFont(Th.tiny)
    Th.set(Th.dim)
    lg.printf(extra.line, x0, rect.y + rect.h - 18, rect.w - 28)
  end
end

return Log
