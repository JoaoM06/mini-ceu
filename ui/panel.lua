-- Painel da direita: modo, cenário, velocidade, parâmetros e o nó focado.
-- Os parâmetros mudam com a roda do mouse (ou clique, nos liga/desliga).
local Th = require "ui.theme"
local lg = love.graphics

local Panel = {}

local function row_label(x, y, w, label, value, hot, hint)
  lg.setFont(Th.font)
  Th.set(hot and Th.text or Th.dim)
  lg.print(label, x, y)
  Th.set(hot and Th.accent or Th.text)
  lg.printf(value, x, y, w, "right")
  if hint then
    lg.setFont(Th.tiny)
    Th.set(Th.faint)
    lg.print(hint, x, y + 15)
  end
end

-- Controles ajustáveis. app.ctl[i] = { y, h } é preenchido no draw de layout.
Panel.controls = {
  { key = "loss", label = "perda por entrega", live = true,
    show = function(a) return string.format("%.1f%%", a.params.loss * 100) end,
    wheel = function(a, d) a:set_param("loss", math.max(0, math.min(0.5, a.params.loss + d * 0.005))) end },
  { key = "ack", label = "ACK (SEND_ACK)",
    show = function(a) return a.params.ack and "ligado" or "desligado" end,
    click = function(a) a:set_param("ack", not a.params.ack) end },
  { key = "hb", label = "período do HB (V2)",
    show = function(a) return string.format("%.1f s", a.params.hb / 1000) end,
    wheel = function(a, d) a:set_param("hb", math.max(500, math.min(10000, a.params.hb + d * 500))) end },
  { key = "timeout", label = "timeout do HB (V2)",
    show = function(a) return string.format("%.1f s", a.params.timeout / 1000) end,
    wheel = function(a, d) a:set_param("timeout", math.max(1000, math.min(30000, a.params.timeout + d * 500))) end },
  { key = "periodo", label = "período de coleta",
    show = function(a) return string.format("%.0f s", a.params.periodo / 1000) end,
    wheel = function(a, d) a:set_param("periodo", math.max(2000, math.min(60000, a.params.periodo + d * 1000))) end },
  { key = "range", label = "alcance do rádio",
    show = function(a) return string.format("%.1f células", a.params.range) end,
    wheel = function(a, d) a:set_param("range", math.max(1, math.min(3, a.params.range + d * 0.5))) end },
}

function Panel.control_at(app, x, y)
  local r = app.layout.panel
  if x < r.x or x > r.x + r.w then return nil end
  for _, c in ipairs(Panel.controls) do
    if c.y and y >= c.y - 2 and y <= c.y + 18 then return c end
  end
end

function Panel.draw(app)
  local r = app.layout.panel
  Th.set(Th.panel)
  lg.rectangle("fill", r.x, r.y, r.w, r.h)
  Th.set(Th.line)
  lg.line(r.x, r.y, r.x, r.y + r.h)
  local x, w = r.x + 16, r.w - 32
  local y = r.y + 14

  lg.setFont(Th.big)
  Th.set(Th.text)
  lg.print("mini-Céu", x, y)
  lg.setFont(Th.small)
  Th.set(Th.dim)
  lg.print("gêmeo digital de RSSF · INF1350", x + 88, y + 6)
  y = y + 32

  -- modo
  local twin = app.mode == "twin"
  for i, m in ipairs({ { "GÊMEO", twin }, { "REPLAY", not twin } }) do
    local bx = x + (i - 1) * (w / 2)
    Th.set(m[2] and Th.accent or Th.panel2)
    lg.rectangle("fill", bx, y, w / 2 - 4, 24, 4)
    lg.setFont(Th.small)
    Th.set(m[2] and Th.bg or Th.dim)
    lg.printf(m[1], bx, y + 6, w / 2 - 4, "center")
  end
  lg.setFont(Th.tiny)
  Th.set(Th.faint)
  lg.print("M alterna", x, y + 27)
  y = y + 46

  if twin then
    row_label(x, y, w, "cenário", app.scenario_name, false, "teclas 1 a 4; V troca V1/V2 nos cenários 1 e 2")
    y = y + 36
    row_label(x, y, w, "protocolo", app.protocol_name, false)
    y = y + 22
  else
    local R = app.replay
    row_label(x, y, w, "run", R.run and R.run.name or "…", false, "setas esquerda/direita escolhem a run · C compara com o gêmeo")
    y = y + 36
    row_label(x, y, w, "grade · versão", R.run and (R.run.config .. " · " .. R.run.variant.name) or "", false)
    y = y + 22
  end
  local t = app:sim_time()
  row_label(x, y, w, "tempo simulado", string.format("%.2f s", t), false)
  y = y + 22
  row_label(x, y, w, "velocidade", string.format("%.2gx%s", app.speed, app.paused and "  (pausado)" or ""),
    false, "+ e − mudam · espaço pausa · . avança uma reação")
  y = y + 44

  if twin then
    lg.setFont(Th.small)
    Th.set(Th.dim)
    lg.print("PARÂMETROS  (roda do mouse / clique)", x, y)
    y = y + 18
    for _, c in ipairs(Panel.controls) do
      c.y = y
      local hot = app.hover_control == c
      row_label(x, y, w, c.label, c.show(app), hot)
      y = y + 20
    end
    lg.setFont(Th.tiny)
    Th.set(app.dirty and Th.warn or Th.faint)
    lg.print(app.dirty and "parâmetros mudaram: R reinicia o cenário" or "R reinicia o cenário", x, y + 2)
    y = y + 24
  else
    for _, c in ipairs(Panel.controls) do c.y = nil end
  end

  -- nó focado
  Th.set(Th.line)
  lg.line(x, y, x + w, y)
  y = y + 10
  lg.setFont(Th.small)
  Th.set(Th.dim)
  lg.print("NÓ FOCADO", x, y)
  y = y + 18
  local info = app:selected_info()
  lg.setFont(Th.font)
  Th.set(info and Th.text or Th.faint)
  lg.printf(info or "clique num nó (direito: mata/revive)", x, y, w)
  y = y + 96

  -- legenda
  Th.set(Th.line)
  lg.line(x, y, x + w, y)
  y = y + 10
  lg.setFont(Th.small)
  Th.set(Th.dim)
  lg.print("MENSAGENS", x, y)
  y = y + 16
  local cx = x
  for tpe = 1, 5 do
    Th.set(Th.msg[tpe])
    lg.circle("fill", cx + 5, y + 7, 4)
    lg.setFont(Th.tiny)
    Th.set(Th.dim)
    lg.print(Th.msg_name[tpe], cx + 12, y + 1)
    cx = cx + (tpe == 3 and 50 or 64)
    if tpe == 3 then cx, y = x, y + 16 end
  end
  Th.set(Th.bad)
  lg.print("x  perdida", cx + 6, y + 1)
  y = y + 22
  lg.setFont(Th.tiny)
  Th.set(Th.faint)
  lg.printf("anel = nível na árvore · laranja = reparando · X = morto · F1 desempenho",
    x, y, w)
end

return Panel
