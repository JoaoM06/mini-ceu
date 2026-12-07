-- Roteiros de captura de tela da UI (para a documentação e para conferir a
-- UI sem ninguém olhando). Cada passo: { em segundos simulados, ação }.
local Shot = {}
Shot.__index = Shot

local SCRIPTS = {
  -- grade 8x8 com a v3e: árvore pronta e dados chegando
  v1 = { scenario = 2, steps = { { 35, "shot", "lab-8x8-v3e" } } },
  -- corredor: antes e depois de matar a ponte
  corredor = { scenario = 3, steps = {
    { 28, "shot", "corredor-antes" },
    { 30, "kill", 15 },
    { 31.2, "shot", "corredor-reparando" },
    { 55, "f1" },
    { 56, "shot", "corredor-depois" } } },
  replay = { mode = "replay", steps = { { 5, "key", "c" }, { 60, "shot", "replay-v3e-8x8" } } },
  -- fumaça: aperta todas as teclas e usa o mouse; falha se algo der erro
  teclas = { scenario = 1, steps = {
    { 1, "key", "v" }, { 2, "key", "f1" }, { 3, "key", "space" }, { 3, "key", "." },
    { 3, "key", "space" }, { 4, "mouse" }, { 5, "key", "4" }, { 6, "key", "s" }, { 7, "key", "r" },
    { 8, "key", "+" }, { 8, "key", "-" }, { 9, "key", "m" }, { 0, "key", "right" },
    { 0, "key", "left" }, { 0, "key", "." }, { 0, "key", "m" }, { 2, "key", "3" },
    { 3, "shot", "fumaca" } } },
  -- grade 4x4 com V2: matar um nó do meio
  v2 = { scenario = 1, protocol = "v2", steps = {
    { 25, "kill", 22 }, { 26.5, "shot", "v2-4x4-reparando" }, { 45, "shot", "v2-4x4-depois" } } },
}

function Shot.new(app, name)
  local s = setmetatable({ app = app, script = SCRIPTS[name or "v1"], i = 1, frames = 0 }, Shot)
  assert(s.script, "roteiro desconhecido: " .. tostring(name))
  if s.script.scenario then
    app.scenario = s.script.scenario
    if s.script.protocol then app.protocol[app.scenario] = s.script.protocol end
    app:restart()
  end
  if s.script.mode == "replay" then app.keypressed("m") end
  app.speed = 10
  love.filesystem.createDirectory("shots")
  return s
end

-- passo fixo de 1/30 s real: a simulação anda 10x isso
function Shot:update(_)
  self.frames = self.frames + 1
  return 1 / 30
end

function Shot:after_draw()
  local step = self.script.steps[self.i]
  if not step then
    if not self.quit_at then self.quit_at = self.frames + 5 end
    if self.frames >= self.quit_at then love.event.quit(0) end
    return
  end
  if self.app:sim_time() >= step[1] then
    if step[2] == "shot" then
      love.graphics.captureScreenshot("shots/" .. step[3] .. ".png")
      print("captura: " .. love.filesystem.getSaveDirectory() .. "/shots/" .. step[3] .. ".png")
    elseif step[2] == "kill" then
      self.app.world:command({ op = "toggle", id = step[3] })
      self.app.sel = step[3]
    elseif step[2] == "key" then
      self.app.keypressed(step[3])
    elseif step[2] == "mouse" then
      local a = self.app
      local id = next(a.L.pos)
      local p = a.L.pos[id]
      a.mousepressed(p[1], p[2], 1)              -- foca
      a.mousepressed(p[1], p[2], 2)              -- mata
      a.mousepressed(p[1], p[2], 2)              -- revive
      for _, c in ipairs(require("ui.panel").controls) do
        if c.y then
          a.mousemoved(a.layout.panel.x + 20, c.y + 4)
          if c.wheel then c.wheel(a, 1) end
          if c.click then c.click(a) end
        end
      end
      local b = a.L.sensor_boxes[id]
      if b then love.mouse.setPosition(b[1].x + 2, b[1].y + 2); a.wheelmoved(0, 1) end
    elseif step[2] == "f1" then
      self.app.keypressed("f1")
    end
    self.i = self.i + 1
  end
end

return Shot
