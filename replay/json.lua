-- Decodificador JSON mínimo (só leitura), para as runs .terrarun.
-- Sem dependências: o projeto não pode usar nada além do LÖVE.

local M = {}

local byte, sub, find = string.byte, string.sub, string.find
local tonumber, concat, char = tonumber, table.concat, string.char

local function skip(s, i)
  local _, e = find(s, "^[ \t\r\n]*", i)
  return e + 1
end

local decode_value

local function utf8_char(cp)
  if cp < 0x80 then return char(cp) end
  if cp < 0x800 then return char(0xC0 + math.floor(cp / 64), 0x80 + cp % 64) end
  if cp < 0x10000 then
    return char(0xE0 + math.floor(cp / 4096), 0x80 + math.floor(cp / 64) % 64, 0x80 + cp % 64)
  end
  return char(0xF0 + math.floor(cp / 262144), 0x80 + math.floor(cp / 4096) % 64,
              0x80 + math.floor(cp / 64) % 64, 0x80 + cp % 64)
end

local ESC = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n",
              r = "\r", t = "\t" }

local function decode_string(s, i)
  -- i aponta para a aspa de abertura
  local parts, j = {}, i + 1
  while true do
    local a = find(s, '["\\]', j)
    if not a then error("string JSON sem fim na posição " .. i) end
    parts[#parts + 1] = sub(s, j, a - 1)
    if byte(s, a) == 34 then -- "
      return concat(parts), a + 1
    end
    local c = sub(s, a + 1, a + 1)
    if c == "u" then
      local cp = tonumber(sub(s, a + 2, a + 5), 16)
      local nxt = a + 6
      if cp >= 0xD800 and cp <= 0xDBFF and sub(s, nxt, nxt + 1) == "\\u" then
        local lo = tonumber(sub(s, nxt + 2, nxt + 5), 16)
        cp = 0x10000 + (cp - 0xD800) * 1024 + (lo - 0xDC00)
        nxt = nxt + 6
      end
      parts[#parts + 1] = utf8_char(cp)
      j = nxt
    else
      parts[#parts + 1] = ESC[c] or c
      j = a + 2
    end
  end
end

function decode_value(s, i)
  i = skip(s, i)
  local c = byte(s, i)
  if c == 123 then -- {
    local obj = {}
    i = skip(s, i + 1)
    if byte(s, i) == 125 then return obj, i + 1 end
    while true do
      local k
      k, i = decode_string(s, skip(s, i))
      i = skip(s, i)
      if byte(s, i) ~= 58 then error("esperava ':' na posição " .. i) end
      obj[k], i = decode_value(s, i + 1)
      i = skip(s, i)
      local d = byte(s, i)
      if d == 125 then return obj, i + 1 end
      if d ~= 44 then error("esperava ',' ou '}' na posição " .. i) end
      i = i + 1
    end
  elseif c == 91 then -- [
    local arr, n = {}, 0
    i = skip(s, i + 1)
    if byte(s, i) == 93 then return arr, i + 1 end
    while true do
      n = n + 1
      arr[n], i = decode_value(s, i)
      i = skip(s, i)
      local d = byte(s, i)
      if d == 93 then return arr, i + 1 end
      if d ~= 44 then error("esperava ',' ou ']' na posição " .. i) end
      i = i + 1
    end
  elseif c == 34 then
    return decode_string(s, i)
  elseif sub(s, i, i + 3) == "true" then
    return true, i + 4
  elseif sub(s, i, i + 4) == "false" then
    return false, i + 5
  elseif sub(s, i, i + 3) == "null" then
    return M.null, i + 4
  else
    local a, b = find(s, "^-?%d+%.?%d*[eE]?[-+]?%d*", i)
    if not a then error("JSON inválido na posição " .. i) end
    return tonumber(sub(s, a, b)), b + 1
  end
end

M.null = setmetatable({}, { __tostring = function() return "null" end })

function M.decode(s)
  local v = decode_value(s, 1)
  return v
end

return M
