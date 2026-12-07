-- Ponto de entrada sem janela. Funciona de dois jeitos:
--   lua headless.lua <comando> [args]        (lua 5.1 ou luajit puros)
--   lovec . <comando> [args]                 (o main.lua repassa para cá)
--
-- Comandos:
--   test [filtro]          roda as suítes de tests/
--   runs                   resumo de cada run gravada em terra/runs/
--   sim <cenário> [s] [semente]   roda um cenário e imprime métricas
--   validate [N]           gêmeo × runs reais (N sementes por run)
--   bench                  memória e tempo para 16..1024 nós
--   corridor               teste de reparo no cenário corredor

if not (love and love.filesystem) then
  package.path = "./?.lua;./?/init.lua;" .. package.path
end

local H = {}

local SUITES = { "tests.test_runtime", "tests.test_terranet", "tests.test_replay",
                 "tests.test_protocol" }

function H.test(filter)
  local T = require "tests.t"
  for _, s in ipairs(SUITES) do
    local ok, err = pcall(require, s)
    if not ok and not tostring(err):find("module '" .. s .. "' not found", 1, true) then
      print("ERRO ao carregar " .. s .. ": " .. tostring(err))
      return 1
    end
  end
  return T.run(filter) and 0 or 1
end

function H.runs()
  return require("tools.cli").runs()
end

function H.sim(...) return require("tools.cli").sim(...) end
function H.validate(...) return require("tools.cli").validate(...) end
function H.bench(...) return require("tools.cli").bench(...) end
function H.corridor(...) return require("tools.cli").corridor(...) end

function H.main(args)
  local cmd = args[1] or "test"
  local fn = H[cmd]
  if not fn or cmd == "main" then
    print("comando desconhecido: " .. tostring(cmd))
    return 2
  end
  local ok, code = xpcall(function() return fn(unpack(args, 2)) end, debug.traceback)
  if not ok then
    print(code)
    return 1
  end
  return code or 0
end

if not (love and love.filesystem) and arg then
  os.exit(H.main(arg))
end

return H
