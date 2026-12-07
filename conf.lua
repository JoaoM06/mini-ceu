-- Com um comando de headless.lua (test, sim, bench, ...) o LÖVE sobe sem janela.
local COMMANDS = { test = true, runs = true, sim = true, validate = true, bench = true,
                   corridor = true }

function love.conf(t)
  t.identity = "mini-ceu"
  t.version = "11.5"

  local headless = false
  for _, a in ipairs(arg or {}) do
    if COMMANDS[a] then headless = true end
  end

  if headless then
    t.window = false
    t.modules.window = false
    t.modules.graphics = false
    t.modules.audio = false
    t.modules.sound = false
    t.modules.joystick = false
    t.modules.video = false
    t.modules.physics = false
  else
    t.window.title = "mini-Céu: gêmeo digital de RSSF"
    t.window.width = 1280
    t.window.height = 800
    t.window.resizable = true
    t.window.minwidth = 1000
    t.window.minheight = 640
    t.window.msaa = 4
    t.modules.physics = false
    t.modules.joystick = false
    t.modules.video = false
  end
end
