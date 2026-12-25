-- an Aseprite that is too old: nothing is loaded, the menu says what to do,
-- and it says so by itself once. (The version is faked: app.apiVersion.)
local function run(api, prefs, withTimer)
  local real, realAlert, realTimer, realPrint, realDofile = app, app.alert, Timer, print, dofile
  local out = { cmds = {}, alerts = {}, ticks = {}, printed = {}, loaded = {} }
  local fake = setmetatable({}, { __index = function(_, k)
    if k == "apiVersion" then return api elseif k == "version" then return "1.3.x" elseif k == "alert" then return function(a) out.alerts[#out.alerts+1] = a end end
    return real[k] end, __newindex = function(_, k, v) real[k] = v end })
  local env = setmetatable({ app = fake, print = function(s) out.printed[#out.printed+1] = s end,
    dofile = function(p) out.loaded[#out.loaded+1] = p; return { init = function() end } end }, { __index = _G })
  env._G = env
  if withTimer then env.Timer = function(o) local t = { start = function() out.ticks[#out.ticks+1] = o.ontick end, stop = function() end }; return t end
  else setmetatable(env, { __index = function(_, k) if k == "Timer" then return nil end return _G[k] end }) end
  assert(loadfile(app.params.src .. "/plugin.lua", "t", env))()
  local plugin = { path = app.params.dir, preferences = prefs, newCommand = function(_, c) out.cmds[#out.cmds+1] = c end }
  if api and api >= 22 then plugin.newMenuGroup = function() end end
  env.init(plugin)
  for _, f in ipairs(out.ticks) do pcall(f) end
  env.exit(plugin)
  return out
end
local function check(ok, m) print((ok and "  ok  " or "FAIL ") .. m) if not ok then error(m) end end
for _, api in ipairs({ 20, 25, 34, 37 }) do
  local prefs = {}
  local o = run(api, prefs, api >= 21)
  check(#o.loaded == 0 and #o.cmds == 1 and o.cmds[1].title:find("1.3.16", 1, true), "API " .. api .. ": nothing loaded, the menu says why")
  check(#o.alerts + #o.printed == 1, "API " .. api .. ": says so once at the start")
  o.cmds[1].onclick()
  local t = o.alerts[#o.alerts].text
  check(table.concat(t, " "):find("needs Aseprite 1.3.16 or newer", 1, true) and table.concat(t, " "):find("1.3.x", 1, true), "the text names both versions")
  local again = run(api, prefs, api >= 21)
  check(#again.alerts + #again.printed == 0, "API " .. api .. ": not again at the next start")
end
local o = run(38, {}, true)
check(#o.loaded == 3 and #o.cmds == 4 and #o.alerts == 0, "API 38: loads, four commands")
check(app.apiVersion >= 38, "this Aseprite: API " .. app.apiVersion)
print("ALL DONE")
