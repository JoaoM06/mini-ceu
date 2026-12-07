-- Sensores por nó: temp, photo e volts, com ruído opcional.
-- A UI muda os valores com a roda do mouse, como no modo View do TerraSim.

local Sensors = {}
Sensors.__index = Sensors

Sensors.DEFAULTS = { TEMP = 500, PHOTO = 300, VOLTS = 3000 }

function Sensors.new(world, noise)
  return setmetatable({ world = world, noise = noise or 0 }, Sensors)
end

function Sensors:init(node)
  node.sensor = { TEMP = Sensors.DEFAULTS.TEMP, PHOTO = Sensors.DEFAULTS.PHOTO,
                  VOLTS = node.battery or Sensors.DEFAULTS.VOLTS }
end

function Sensors:read(node, ev)
  local v = node.sensor[ev] or 0
  if ev == "VOLTS" and node.battery then v = math.floor(node.battery) end
  if self.noise > 0 then
    v = v + self.world.rt:random(2 * self.noise + 1) - self.noise
  end
  if v < 0 then v = 0 end
  return v
end

function Sensors:set(node, ev, v)
  if v < 0 then v = 0 end
  if v > 65535 then v = 65535 end
  node.sensor[ev] = v
  if ev == "VOLTS" and node.battery then node.battery = v end
end

return Sensors
