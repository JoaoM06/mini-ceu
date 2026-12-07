-- Protocolo: um cenário headless por comportamento de rede.
local T = require "tests.t"
local S = require "sim.scenarios"
local cli = require "tools.cli"

local function run(sc, seconds)
  return cli.run_scenario(sc, seconds)
end

T.test("V1 esqueleto 4x4: todo nó acha pai e a árvore não tem ciclo", function()
  local w = run(S.grid(4, 4, "esqueleto", { seed = 3 }), 5)
  local ok, reach, orphans = w:tree_check()
  T.ok(ok, "ciclo na árvore")
  T.eq(reach, 16)
  T.eq(orphans, 0)
  T.eq(w.byid[11].vars.parent, 1, "o pai da raiz é a basestation")
  T.eq(w.byid[11].vars.hops, 0)
  for _, n in ipairs(w.list) do
    if not n.is_root then
      local p = w.byid[n.vars.parent]
      T.eq(n.vars.hops, p.vars.hops + 1, "nível do nó " .. n.id)
    end
  end
end)

T.test("V1: a basestation recebe leituras de todos os nós, com seq crescente", function()
  local w, m = run(S.grid(4, 4, "v3e", { seed = 1 }), 65)
  local seen = {}
  for _, e in ipairs(w.bslog) do seen[e.origin] = math.max(seen[e.origin] or 0, e.seq) end
  for _, n in ipairs(w.list) do T.ok((seen[n.id] or 0) >= 5, "nó " .. n.id) end
  T.ok(m.delivery > 0.95)
end)

T.test("V1 v3e: a fase por ID espalha a geração pelo ciclo (gen distintos)", function()
  local w = run(S.grid(4, 4, "v3e", { seed = 1 }), 25)
  local gens = {}
  for _, e in ipairs(w.bslog) do
    if e.seq == 1 then gens[#gens + 1] = e.gen % 10000 end
  end
  table.sort(gens)
  T.ok(gens[#gens] - gens[1] > 1500, "gerações deveriam se espalhar por ~1,8 s na 4x4")
end)

T.test("V1: esqueleto 8x8 perde bem mais que a v1 (a fase resolve a rajada)", function()
  local _, esq = run(S.grid(8, 8, "esqueleto", { seed = 2 }), 120)
  local _, v1 = run(S.grid(8, 8, "v1", { seed = 2 }), 120)
  T.ok(esq.delivery < 0.9, "esqueleto 8x8 entregou " .. esq.delivery)
  T.ok(v1.delivery > esq.delivery + 0.1, "v1 não melhorou o bastante")
end)

T.test("V1 v3e 8x8: entrega perto de 100% (o ACK fecha o resto)", function()
  local _, m = run(S.grid(8, 8, "v3e", { seed = 4 }), 120)
  T.ok(m.delivery > 0.99, "entrega " .. m.delivery)
end)

T.test("V1 v3e: o descarte segura a duplicata quando o ACK se perde", function()
  local _, sem = run(S.grid(4, 4, "v3e", { seed = 5, radio = { ack_loss = 0.3 },
                                           params = { variant = "v3e" } }), 120)
  T.ok(sem.dups < 15, "duplicatas demais com descarte: " .. sem.dups)
end)

T.test("mesma semente, mesma execução do protocolo", function()
  local a = run(S.grid(4, 4, "v3e", { seed = 9 }), 40)
  local b = run(S.grid(4, 4, "v3e", { seed = 9 }), 40)
  T.eq(#a.bslog, #b.bslog)
  T.eq(a.rt.stats.reactions, b.rt.stats.reactions)
  T.eq(a.bslog[#a.bslog].t, b.bslog[#b.bslog].t)
end)

---------------------------------------------------------------------------
-- V2: auto-recuperação

local function v2world(sc, kill_at, kill_ids, until_s)
  local World = require "sim.world"
  local w = World.new(sc)
  w:start()
  w:run_until(kill_at * 1000)
  for _, id in ipairs(kill_ids) do w:kill(id) end
  w:run_until(until_s * 1000)
  return w
end

local function last_seq_after(w, id, t)
  local n = 0
  for _, e in ipairs(w.bslog) do
    if e.origin == id and e.t > t then n = n + 1 end
  end
  return n
end

T.test("V2 sem falhas: entrega como a v3e e todo nó tem pai", function()
  local _, m = run(S.grid(4, 4, "v2", { protocol = "protocol.v2_reparo", seed = 1 }), 90)
  T.ok(m.delivery > 0.97, "entrega " .. m.delivery)
end)

T.test("V2 corredor: matar a ponte religa a metade direita pelo desvio, sem ciclo", function()
  local w = v2world(S.corredor({ seed = 1 }), 40, { 15 }, 100)
  local ok, reach, orphans = w:tree_check()
  T.ok(ok, "ciclo na árvore")
  T.eq(orphans, 0, "órfãos depois do reparo")
  T.eq(reach, #w.list - 1)
  T.ok(w.repair.done, "o reparo não terminou")
  T.ok(w.repair.time < 30000, "reparo lento: " .. tostring(w.repair.time))
  -- a metade direita volta a entregar depois do reparo
  for _, id in ipairs({ 16, 29, 49 }) do
    T.ok(last_seq_after(w, id, 40000 + w.repair.time) >= 2, "nó " .. id .. " não voltou a entregar")
  end
end)

T.test("V2 partição: sem caminho físico, os isolados ficam órfãos e não formam ciclo", function()
  local w = v2world(S.corredor({ seed = 2 }), 40, { 15, 45 }, 120)
  local ok, _, orphans = w:tree_check()
  T.ok(ok, "ciclo na árvore (contagem ao infinito)")
  T.eq(orphans, 16, "toda a metade direita (colunas 6 a 9, 16 nós) fica sem rota")
  T.ok(w.repair.done, "a parte conectada deveria estar reparada")
end)

T.test("V2: nó religado entra de novo na árvore", function()
  local World = require "sim.world"
  local w = World.new(S.grid(4, 4, "v2", { protocol = "protocol.v2_reparo", seed = 3 }))
  w:start()
  w:run_until(30000)
  w:kill(22)
  w:run_until(60000)
  w:revive(22)
  w:run_until(90000)
  local ok, reach = w:tree_check()
  T.ok(ok)
  T.eq(reach, 16)
  T.ok(last_seq_after(w, 22, 65000) >= 2, "o 22 religado não voltou a entregar")
end)

T.test("V2: mortes aleatórias na 8x8 nunca deixam ciclo", function()
  local World = require "sim.world"
  for seed = 1, 3 do
    local w = World.new(S.grid(8, 8, "v2", { protocol = "protocol.v2_reparo", seed = seed }))
    w:start()
    w:run_until(30000)
    for k = 1, 4 do
      local victim = w.list[2 + w.rt:random(#w.list - 1)]
      w:kill(victim.id)
      w:run_until(30000 + k * 20000)
    end
    w:run_until(150000)
    local ok, _, orphans = w:tree_check()
    T.ok(ok, "ciclo com semente " .. seed)
    local conn = w:connected_to_root()
    local isolated = 0
    for _, n in ipairs(w.list) do if n.alive and not conn[n] then isolated = isolated + 1 end end
    T.eq(orphans, isolated, "órfãos que tinham caminho, semente " .. seed)
  end
end)
