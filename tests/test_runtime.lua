-- Uma regra semântica do mini-Céu por teste.
local T = require "tests.t"
local ceu = require "runtime"
local await, emit, par, par_or, par_and = ceu.await, ceu.emit, ceu.par, ceu.par_or, ceu.par_and

T.test("heap: ordem por tempo e, no empate, por criação", function()
  local Heap = require "runtime.timers"
  local h = Heap.new()
  h:push(30, "c"); h:push(10, "a1"); h:push(20, "b"); h:push(10, "a2")
  local out = {}
  while h:size() > 0 do out[#out + 1] = h:pop().fn end
  T.eq(out, { "a1", "a2", "b", "c" })
end)

T.test("trilhas acordadas pelo mesmo evento rodam em ordem de registro", function()
  local rt, log = ceu.new(), {}
  local n = rt:spawn(function()
    par(function() await("A"); log[#log + 1] = 1 end,
        function() await("A"); log[#log + 1] = 2 end,
        function() await("A"); log[#log + 1] = 3 end)
  end)
  n:post("A")
  T.eq(log, { 1, 2, 3 })
end)

T.test("await devolve o valor do evento e respeita o filtro", function()
  local rt, got = ceu.new(), {}
  local n = rt:spawn(function()
    local m = await("RECEIVE", 2)
    got[#got + 1] = m.v
  end)
  n:post("RECEIVE", { v = "tipo1" }, 1)
  T.eq(#got, 0, "filtro deixou passar tipo errado")
  n:post("RECEIVE", { v = "tipo2" }, 2)
  T.eq(got, { "tipo2" })
end)

T.test("um evento só acorda quem já esperava antes dele", function()
  local rt, count = ceu.new(), 0
  local n = rt:spawn(function()
    while true do
      await("A")
      count = count + 1
    end
  end)
  n:post("A")
  T.eq(count, 1)
end)

T.test("await de tempo acorda no instante lógico certo", function()
  local rt, at = ceu.new(), {}
  rt:spawn(function()
    await(100); at[#at + 1] = rt.now
    await(250); at[#at + 1] = rt.now
  end)
  rt:advance(99)
  T.eq(#at, 0)
  rt:advance(1)
  T.eq(at, { 100 })
  rt:advance(1000)
  T.eq(at, { 100, 350 })
end)

T.test("timers que vencem juntos acordam em ordem de registro", function()
  local rt, log = ceu.new(), {}
  rt:spawn(function()
    par(function() await(10); log[#log + 1] = "a" end,
        function() await(10); log[#log + 1] = "b" end)
  end)
  rt:spawn(function() await(10); log[#log + 1] = "c" end)
  rt:advance(10)
  T.eq(log, { "a", "b", "c" })
end)

T.test("par_or: o primeiro a terminar aborta os irmãos e cancela o timer", function()
  local rt, log = ceu.new(), {}
  local n = rt:spawn(function()
    local w = par_or(function() await("HB"); log[#log + 1] = "hb" end,
                     function() await(6000); log[#log + 1] = "timeout" end)
    log[#log + 1] = "venceu " .. w
    await("FIM")
  end)
  n:post("HB")
  T.eq(log, { "hb", "venceu 1" })
  rt:advance(10000)
  T.eq(log, { "hb", "venceu 1" }, "timer abortado não pode disparar")
end)

T.test("par_or: timeout vence e a espera do evento é removida", function()
  local rt, log = ceu.new(), {}
  local n = rt:spawn(function()
    local w = par_or(function() await("HB"); log[#log + 1] = "hb" end,
                     function() await(6000) end)
    log[#log + 1] = "venceu " .. w
    await("FIM")
  end)
  rt:advance(6000)
  n:post("HB")
  T.eq(log, { "venceu 2" })
  T.eq(n:waiting_count("HB"), 0, "espera abortada ficou na lista")
end)

T.test("par_or aninhado: abortar mata os netos e seus timers", function()
  local rt, log = ceu.new(), {}
  local n = rt:spawn(function()
    par_or(function()
             par(function() await(100); log[#log + 1] = "neto1" end,
                 function() await("X"); log[#log + 1] = "neto2" end)
           end,
           function() await("STOP") end)
    log[#log + 1] = "fim"
  end)
  n:post("STOP")
  rt:advance(200)
  n:post("X")
  T.eq(log, { "fim" })
end)

T.test("par_and continua só quando todas terminam", function()
  local rt, log = ceu.new(), {}
  local n = rt:spawn(function()
    par_and(function() await("A") end,
            function() await(50) end)
    log[#log + 1] = rt.now
  end)
  n:post("A")
  T.eq(#log, 0)
  rt:advance(50)
  T.eq(log, { 50 })
end)

T.test("par_or que termina sem esperar não chega a iniciar o resto", function()
  local rt, log = ceu.new(), {}
  rt:spawn(function()
    local w = par_or(function() log[#log + 1] = "rapido" end,
                     function() log[#log + 1] = "nunca"; await("A") end)
    log[#log + 1] = "w" .. w
  end)
  T.eq(log, { "rapido", "w1" })
end)

T.test("emit interno é tratado na mesma reação, em pilha", function()
  local rt, log = ceu.new(), {}
  local n = rt:spawn(function()
    par(function()
          await("X"); log[#log + 1] = "recebeu X"
        end,
        function()
          await("A")
          log[#log + 1] = "antes do emit"
          emit("X")
          log[#log + 1] = "depois do emit"
        end)
  end)
  n:post("A")
  T.eq(log, { "antes do emit", "recebeu X", "depois do emit" })
end)

T.test("emit que termina o par_or aborta o próprio emissor", function()
  local rt, log = ceu.new(), {}
  local n = rt:spawn(function()
    local w = par_or(function() await("A"); emit("X"); log[#log + 1] = "nao devia" end,
                     function() await("X"); log[#log + 1] = "X" end)
    log[#log + 1] = "w" .. w
  end)
  n:post("A")
  T.eq(log, { "X", "w2" })
end)

T.test("emit de saída vai para o ambiente do nó", function()
  local rt, out = ceu.new(), {}
  local n = rt:spawn(function()
    emit("LED0", 1)
  end, { outputs = { LED0 = function(_, v) out[#out + 1] = v end } })
  T.eq(out, { 1 })
  T.eq(n.error, nil)
end)

T.test("laço sem await vira erro do nó, sem travar o mundo", function()
  local rt, log = ceu.new({ step_limit = 100000 }), {}
  local bad = rt:spawn(function()
    await("A")
    local i = 0
    while true do i = i + 1 end
  end)
  local good = rt:spawn(function() await(10); log[#log + 1] = "ok" end)
  bad:post("A")
  T.ok(bad.error and bad.error:find("await"), "erro esperado, veio " .. tostring(bad.error))
  rt:advance(10)
  T.eq(log, { "ok" }, "outro nó deve continuar")
end)

T.test("erro de Lua numa trilha para só aquele nó", function()
  local rt = ceu.new()
  local n = rt:spawn(function()
    par(function() await("A"); error("boom") end,
        function() await(10) end)
  end)
  n:post("A")
  T.ok(n.error and n.error:find("boom"))
  rt:advance(20)
  T.eq(n:waiting_count("A"), 0)
end)

T.test("kill mata o nó: nada mais acorda", function()
  local rt, log = ceu.new(), {}
  local n = rt:spawn(function()
    while true do await(10); log[#log + 1] = rt.now end
  end)
  rt:advance(25)
  n:kill()
  rt:advance(100)
  T.eq(log, { 10, 20 })
end)

T.test("contadores do runtime: reações e trilhas acordadas", function()
  local rt = ceu.new()
  local n = rt:spawn(function()
    par(function() while true do await("A") end end,
        function() while true do await("A") end end)
  end)
  local r0, w0 = rt.stats.reactions, rt.stats.wakes
  n:post("A")
  T.eq(rt.stats.reactions - r0, 1)
  T.eq(rt.stats.wakes - w0, 2)
end)

T.test("mesma semente, mesma execução (rt:random)", function()
  local a, b = ceu.new({ seed = 42 }), ceu.new({ seed = 42 })
  for _ = 1, 5 do T.eq(a:random(1000), b:random(1000)) end
end)
