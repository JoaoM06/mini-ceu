-- Cenários prontos (teclas 1 a 4 na UI) e o construtor de grades.
local S = {}

local function merge(dst, src)
  for k, v in pairs(src or {}) do dst[k] = v end
  return dst
end

-- Grade rows x cols rodando o porte V1 na variante pedida.
-- opts: seed, radio = {...}, params = {...}, protocol = "protocol.v1_porte"
function S.grid(rows, cols, variant, opts)
  opts = opts or {}
  return {
    name = opts.name or string.format("grade %dx%d (%s)", rows, cols, variant or "v3e"),
    rows = rows, cols = cols,
    program = opts.protocol or "protocol.v1_porte",
    params = merge({ variant = variant or "v3e" }, opts.params),
    radio = merge({}, opts.radio),
    seed = opts.seed or 1,
    -- partida em onda, como o deploy do TerraSim (medido nas runs)
    boot = opts.boot == nil and { per_hop = 45, jitter = 20 } or opts.boot or nil,
    energy = opts.energy,
    skip = opts.skip,
    track_air = opts.track_air,
  }
end

-- 1: a grade 4x4 das runs gravadas
function S.grade4x4(opts) return S.grid(4, 4, "v3e", merge({ name = "1 · grade 4x4 (v3e)" }, opts)) end

-- 2: 8x8 para escala
function S.grade8x8(opts) return S.grid(8, 8, "v3e", merge({ name = "2 · grade 8x8 (v3e)" }, opts)) end

-- 3: corredor. Duas metades 4x4 ligadas por uma ponte (o nó 15, no alto) e
--    por um desvio (o 45, embaixo). A árvore cresce pela ponte; matar o 15
--    deixa a metade direita inteira órfã, e ela tem de se religar pelo desvio:
--    o pior caso do reparo. Com alcance 1,5, a coluna 4 só alcança a 6 por
--    esses dois nós.
function S.corredor(opts)
  opts = opts or {}
  local skip = { 25, 35 }
  local sc = S.grid(4, 9, "v2", merge({
    name = "3 · corredor (reparo V2)",
    protocol = "protocol.v2_reparo",
    skip = skip,
  }, opts))
  return sc
end

-- 4: bateria. Quem está perto da raiz repassa mais, gasta mais e morre antes.
function S.bateria(opts)
  return S.grid(5, 5, "v2", merge({
    name = "4 · bateria (reparo V2 + energia)",
    protocol = "protocol.v2_reparo",
    energy = { initial = 3000, threshold = 2200, idle_per_s = 1 },
    radio = { energy_tx = 1.2 },
  }, opts))
end

S.ORDER = { S.grade4x4, S.grade8x8, S.corredor, S.bateria }

return S
