-- radioMsg e pktype, como na TerraNet.
--
--   packet radioMsg with
--     var ubyte type; var ushort source; var ushort target; var payload[20] data;
--   end
--
-- Em Lua uma mensagem é uma tabela com type, source, target e os campos do
-- pktype. Um pktype declara os campos do payload, em ordem, com seus tipos;
-- a soma não pode passar de 20 bytes. A mensagem é um VALOR, como no Céu-T:
-- qPut, qGet, SEND e RECEIVE copiam campo a campo (ver M.copy).

local M = {}

M.PAYLOAD = 20
M.BROADCAST = 0xFFFF

local SIZE = { u8 = 1, ubyte = 1, u16 = 2, ushort = 2, u32 = 4, ulong = 4 }

-- Declara um pktype. fields = { {"origin","ushort"}, {"seq","ushort"}, ... }
function M.pktype(name, fields)
  local size = 0
  for _, f in ipairs(fields) do
    local s = SIZE[f[2]]
    assert(s, "tipo desconhecido no pktype " .. name .. ": " .. tostring(f[2]))
    f.size, f.offset = s, size
    size = size + s
  end
  assert(size <= M.PAYLOAD, string.format(
    "pktype %s ocupa %d bytes; o payload da TerraNet tem %d", name, size, M.PAYLOAD))
  return { name = name, fields = fields, size = size }
end

-- Uma mensagem nova, com todos os campos zerados.
function M.new(pk)
  local m = { type = 0, source = 0, target = 0, pk = pk }
  for _, f in ipairs(pk.fields) do m[f[1]] = 0 end
  return m
end

-- Cópia por valor (sem alocar): dst recebe os campos de src.
function M.copy(dst, src)
  dst.type, dst.source, dst.target, dst.pk = src.type, src.source, src.target, src.pk
  local pk = src.pk
  if pk then
    local fs = pk.fields
    for i = 1, #fs do
      local k = fs[i][1]
      dst[k] = src[k]
    end
  end
  return dst
end

-- Bytes do payload (big-endian, como aparecem no "data" das runs) -> campos.
function M.decode(pk, data, into)
  local m = into or { pk = pk }
  for _, f in ipairs(pk.fields) do
    local v = 0
    for k = 1, f.size do
      v = v * 256 + (data[f.offset + k] or 0)
    end
    m[f[1]] = v
  end
  return m
end

-- Campos -> bytes do payload (para conferir o limite e gerar runs do gêmeo).
function M.encode(m)
  local out = {}
  for _, f in ipairs(m.pk.fields) do
    local v = m[f[1]] or 0
    for k = f.size, 1, -1 do
      out[f.offset + k] = v % 256
      v = math.floor(v / 256)
    end
  end
  for i = 1, M.PAYLOAD do out[i] = out[i] or 0 end
  return out
end

-- O pktype do mini-projeto (contrato de telemetria do esqueleto).
M.appMsg = M.pktype("appMsg", {
  { "origin", "ushort" },  -- quem gerou a leitura
  { "seq",    "ushort" },  -- sequência na origem
  { "temp",   "ushort" },  -- valor do sensor
  { "gen",    "ulong" },   -- getTime() na geração
  { "hops",   "ubyte" },   -- profundidade do anunciante (SETUP)
})

return M
