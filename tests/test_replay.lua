-- Leitura das runs reais e métricas. Os números de referência vêm do relatório
-- do mini-projeto (terra/original/relatorio_mini_projeto_terra.txt).
local T = require "tests.t"
local json = require "replay.json"
local msg = require "terranet.msg"
local load = require "replay.load"
local metrics = require "replay.metrics"

T.test("json: objetos, listas, números, strings com escape", function()
  local v = json.decode('{"a":[1,-2.5,3e2],"b":"x\\ny\\u00e9","c":true,"d":null,"e":{}}')
  T.eq(v.a, { 1, -2.5, 300 })
  T.eq(v.b, "x\nyé")
  T.eq(v.c, true)
  T.eq(v.d, json.null)
end)

T.test("pktype: mais de 20 bytes é recusado", function()
  local ok = pcall(msg.pktype, "grande", { { "a", "ulong" }, { "b", "ulong" }, { "c", "ulong" },
                                           { "d", "ulong" }, { "e", "ulong" }, { "f", "ubyte" } })
  T.ok(not ok)
  T.eq(msg.appMsg.size, 11)
end)

T.test("pktype: decode e encode do payload big-endian das runs", function()
  local data = { 0, 11, 0, 1, 1, 244, 0, 0, 137, 51, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2, 0 }
  local m = msg.decode(msg.appMsg, data)
  T.eq(m.origin, 11); T.eq(m.seq, 1); T.eq(m.temp, 500); T.eq(m.gen, 35123)
  local back = msg.encode(m)
  for i = 1, 10 do T.eq(back[i], data[i]) end
end)

T.test("copy é por valor", function()
  local a = msg.new(msg.appMsg)
  a.seq = 7
  local b = msg.copy(msg.new(msg.appMsg), a)
  a.seq = 8
  T.eq(b.seq, 7)
end)

local runs
local function get(name)
  if not runs then
    runs = {}
    for _, r in ipairs(load.load_all()) do runs[r.name] = r end
  end
  local r = runs[name]
  assert(r, "run não encontrada: " .. name)
  return r
end

T.test("todas as runs carregam, com grade e eventos", function()
  local all = load.load_all()
  T.eq(#all, 12)
  for _, r in ipairs(all) do
    T.ok(#r.events > 0, r.name)
    T.ok(#r.ids == r.grid.lines * r.grid.cols_a, r.name)
  end
end)

T.test("versão detectada pelo código dentro da run", function()
  T.eq(get("caso-base-8x8").variant.name, "esqueleto")
  T.eq(get("v1_fase_por_id_8x8").variant.name, "v1")
  T.eq(get("v2_fase_pausa_flood_8x8").variant.name, "v2")
  T.eq(get("v3e_fase_ack_dedup1_8x8").variant.name, "v3e")
end)

T.test("entrega reproduz o relatório (8x8: 78,8 / 96,1 / 95,7 / 100%)", function()
  T.near(metrics.for_run(get("caso-base-8x8")).delivery, 0.788, 0.0006)
  T.near(metrics.for_run(get("v1_fase_por_id_8x8")).delivery, 0.961, 0.0006)
  T.near(metrics.for_run(get("v2_fase_pausa_flood_8x8")).delivery, 0.957, 0.0006)
  T.near(metrics.for_run(get("v3e_fase_ack_dedup1_8x8")).delivery, 1.0, 0.0001)
  T.near(metrics.for_run(get("caso-base-4x4")).delivery, 0.974, 0.0006)
end)

T.test("latência com escala nominal fica perto do relatório", function()
  -- relatório: mediana 427 ms (esqueleto 8x8) e 210 ms (v3e 8x8)
  T.near(metrics.for_run(get("caso-base-8x8"), true).lat_median, 427, 30)
  T.near(metrics.for_run(get("v3e_fase_ack_dedup1_8x8"), true).lat_median, 210, 20)
end)

T.test("escala estimada do relógio fica perto de 1,0213 tick/ms", function()
  T.near(metrics.for_run(get("v3e_fase_ack_dedup1_8x8")).scale, 1.0213, 0.002)
end)

T.test("nenhuma run real tem duplicata, exceto a v3b (ACK sem descarte eficaz)", function()
  T.eq(metrics.for_run(get("v3e_fase_ack_dedup1_8x8")).dups, 0)
  T.eq(metrics.for_run(get("run_2026-11-18-05-20_Routing_task")).dups, 8)
end)
