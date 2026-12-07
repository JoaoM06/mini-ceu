-- LÖVE: sem comando abre o laboratório; com comando roda headless.lua.
--   love .                      o laboratório
--   lovec . test | sim | ...    sem janela (ver headless.lua)
--   lovec . shot <roteiro>      roda um roteiro da UI e salva PNGs (docs/img)
local H = require "headless"

local app, shot

function love.load(args)
  if args[1] and H[args[1]] and args[1] ~= "main" then
    local code = H.main(args)
    love.event.quit(code)
    return
  end
  app = require "ui.app"
  app.load(args)
  if args[1] == "shot" then shot = require("tools.shot").new(app, args[2]) end
end

function love.update(dt)
  if shot then dt = shot:update(dt) end
  if app then app.update(dt) end
end
function love.draw()
  if app then app.draw() end
  if shot then shot:after_draw() end
end
function love.keypressed(k, sc, r) if app then app.keypressed(k, sc, r) end end
function love.mousepressed(x, y, b) if app then app.mousepressed(x, y, b) end end
function love.wheelmoved(x, y) if app then app.wheelmoved(x, y) end end
function love.mousemoved(x, y) if app and app.mousemoved then app.mousemoved(x, y) end end
function love.resize(w, h) if app and app.resize then app.resize(w, h) end end
