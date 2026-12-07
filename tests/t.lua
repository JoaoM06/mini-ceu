-- Mini framework de testes: sem dependências, roda em lua puro e no LÖVE.
local T = { cases = {}, failed = 0, passed = 0 }

function T.test(name, fn)
  T.cases[#T.cases + 1] = { name = name, fn = fn }
end

local function fmt(v)
  if type(v) == "table" then
    local parts = {}
    for i = 1, #v do parts[#parts + 1] = fmt(v[i]) end
    return "{" .. table.concat(parts, ",") .. "}"
  end
  return tostring(v)
end

function T.eq(got, want, msg)
  local ok
  if type(got) == "table" and type(want) == "table" then
    ok = fmt(got) == fmt(want)
  else
    ok = got == want
  end
  if not ok then
    error((msg or "eq") .. ": esperado " .. fmt(want) .. ", veio " .. fmt(got), 2)
  end
end

function T.ok(cond, msg)
  if not cond then error(msg or "condição falsa", 2) end
end

function T.near(got, want, tol, msg)
  if math.abs(got - want) > tol then
    error((msg or "near") .. ": esperado " .. want .. " ± " .. tol .. ", veio " .. got, 2)
  end
end

function T.run(filter)
  for _, c in ipairs(T.cases) do
    if not filter or c.name:find(filter, 1, true) then
      local ok, err = xpcall(c.fn, debug.traceback)
      if ok then
        T.passed = T.passed + 1
      else
        T.failed = T.failed + 1
        print("FALHOU  " .. c.name .. "\n  " .. tostring(err):gsub("\n", "\n  "))
      end
    end
  end
  print(string.format("%d passaram, %d falharam", T.passed, T.failed))
  return T.failed == 0
end

return T
