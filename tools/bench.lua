-- Medições de eficiência (M5): memória e tempo por número de nós, e a mesma
-- lógica escrita com corrotinas (mini-Céu) e como máquina de estados.
local ceu = require "runtime"
local World = require "sim.world"
local S = require "sim.scenarios"

local B = {}

local function kb() collectgarbage("collect"); collectgarbage("collect"); return collectgarbage("count") end

-- Uma grade lado×lado rodando o protocolo; mede memória e CPU.
function B.scale(side, sim_seconds, protocol)
  local before = kb()
  local sc = S.grid(side, side, "esqueleto", { seed = 1, protocol = protocol })
  sc.params.periodo = 10000
  local w = World.new(sc)
  w:start()
  w:run_until(5000)                      -- estabiliza (flood, primeira rodada)
  local mem = kb() - before
  local r0, k0 = w.rt.stats.reactions, w.rt.stats.wakes
  local t0 = os.clock()
  w:run_until(5000 + sim_seconds * 1000)
  local cpu = os.clock() - t0
  local trails = 0
  for _, n in ipairs(w.list) do if n.sched then trails = trails + n.sched.trails end end
  local reactions = w.rt.stats.reactions - r0
  return {
    nodes = #w.list, mem_kb = mem, kb_per_node = mem / #w.list, trails = trails,
    cpu_s = cpu, sim_s = sim_seconds, reactions = reactions,
    reactions_per_s = reactions / sim_seconds,
    us_per_reaction = reactions > 0 and cpu / reactions * 1e6 or 0,
    wakes_per_reaction = reactions > 0 and (w.rt.stats.wakes - k0) / reactions or 0,
    speedup = sim_seconds / math.max(cpu, 1e-6),
  }
end

-- A mesma lógica nas duas formas: a cada período, lê o sensor (split-phase)
-- e "envia" (split-phase), três estados. Sem rádio: só o custo do controle.
local PERIOD, SENSOR, TX = 1000, 2, 48

local function coroutine_nodes(rt, n, counter)
  local await, emit = ceu.await, ceu.emit
  for i = 1, n do
    rt:spawn(function()
      while true do
        await(PERIOD)
        emit("REQ_TEMP")
        local v = await("TEMP")
        emit("SEND", v)
        await("SEND_DONE")
        counter.n = counter.n + 1
      end
    end, { id = i, outputs = {
      REQ_TEMP = function(s) rt:after(SENSOR, function() s:post("TEMP", 500) end) end,
      SEND = function(s) rt:after(TX, function() s:post("SEND_DONE", 0) end) end,
    } })
  end
end

-- Máquina de estados equivalente: o estado vira uma variável e cada evento
-- vira um callback que decide para onde ir.
local function fsm_nodes(rt, n, counter)
  local function step(node, ev)
    if node.state == "espera" and ev == "TIMER" then
      node.state = "lendo"
      rt:after(SENSOR, step, node, "TEMP")
    elseif node.state == "lendo" and ev == "TEMP" then
      node.state = "enviando"
      rt:after(TX, step, node, "SEND_DONE")
    elseif node.state == "enviando" and ev == "SEND_DONE" then
      counter.n = counter.n + 1
      node.state = "espera"
      rt:after(PERIOD, step, node, "TIMER")
    end
  end
  for i = 1, n do
    local node = { id = i, state = "espera" }
    rt:after(PERIOD, step, node, "TIMER")
  end
end

function B.coroutine_vs_fsm(n, seconds)
  local out = {}
  for _, kind in ipairs({ "corrotina", "máquina de estados" }) do
    local before = kb()
    local rt = ceu.new({ step_limit = kind == "corrotina" and 1000000 or false })
    local counter = { n = 0 }
    if kind == "corrotina" then coroutine_nodes(rt, n, counter) else fsm_nodes(rt, n, counter) end
    local mem = kb() - before
    local t0 = os.clock()
    rt:run_until(seconds * 1000)
    local cpu = os.clock() - t0
    out[#out + 1] = { kind = kind, nodes = n, kb_per_node = mem / n, cpu_s = cpu,
                      us_per_cycle = cpu / math.max(counter.n, 1) * 1e6, cycles = counter.n }
  end
  -- sem o gancho de laço sem await (para separar o custo dele)
  local before = kb()
  local rt = ceu.new({ step_limit = false })
  local counter = { n = 0 }
  coroutine_nodes(rt, n, counter)
  local mem = kb() - before
  local t0 = os.clock()
  rt:run_until(seconds * 1000)
  local cpu = os.clock() - t0
  out[#out + 1] = { kind = "corrotina sem gancho", nodes = n, kb_per_node = mem / n, cpu_s = cpu,
                    us_per_cycle = cpu / math.max(counter.n, 1) * 1e6, cycles = counter.n }
  return out
end

function B.run()
  local lines = {}
  local function out(s) print(s); lines[#lines + 1] = s end

  out("## Memória e tempo por número de nós (porte V1, esqueleto, 60 s simulados)")
  out("")
  out("| nós | trilhas | memória (KB) | KB/nó | CPU (s) | reações/s simulado | µs/reação | trilhas acordadas/reação | × tempo real |")
  out("| --- | --- | --- | --- | --- | --- | --- | --- | --- |")
  local csv = { "nos,trilhas,mem_kb,kb_por_no,cpu_s,reacoes_por_s,us_por_reacao,acordadas_por_reacao,x_tempo_real" }
  for _, side in ipairs({ 4, 8, 16, 32 }) do
    local r = B.scale(side, 60)
    out(string.format("| %d | %d | %.0f | %.2f | %.3f | %.0f | %.1f | %.2f | %.0f× |", r.nodes, r.trails,
      r.mem_kb, r.kb_per_node, r.cpu_s, r.reactions_per_s, r.us_per_reaction, r.wakes_per_reaction, r.speedup))
    csv[#csv + 1] = string.format("%d,%d,%.1f,%.3f,%.4f,%.1f,%.2f,%.3f,%.1f", r.nodes, r.trails, r.mem_kb,
      r.kb_per_node, r.cpu_s, r.reactions_per_s, r.us_per_reaction, r.wakes_per_reaction, r.speedup)
  end
  out("")
  out("## Corrotina × máquina de estados (10 000 nós, 60 s simulados)")
  out("")
  out("| forma | KB/nó | CPU (s) | µs por ciclo (timer → sensor → envio) |")
  out("| --- | --- | --- | --- |")
  for _, r in ipairs(B.coroutine_vs_fsm(10000, 60)) do
    out(string.format("| %s | %.2f | %.3f | %.2f |", r.kind, r.kb_per_node, r.cpu_s, r.us_per_cycle))
  end

  local f = io.open("docs/medicoes.md", "w")
  if f then
    f:write("# Medições de eficiência\n\nGerado por `lovec . bench` (LuaJIT do LÖVE 11.5). ",
            "Os números variam com a máquina; a forma das curvas é o que importa.\n\n",
            table.concat(lines, "\n"), "\n")
    f:close()
    print("\ngravado: docs/medicoes.md")
  end
  f = io.open("docs/medicoes.csv", "w")
  if f then f:write(table.concat(csv, "\n"), "\n"); f:close() end
  return 0
end

return B
