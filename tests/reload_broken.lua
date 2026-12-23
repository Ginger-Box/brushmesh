-- live reload: a broken build must not take the open panel away, and a good
-- one replaces it without leaving the old one's timers running
local opened, closed, timers = 0, 0, {}
local FakeDlg = {}
FakeDlg.__index = function(t,k) if k=="data" then return {} end if k=="bounds" then return Rectangle(0,0,10,10) end
  if k=="close" then return function() closed = closed + 1 end end
  if k=="show" then return function(self, o) if o and o.wait == false then opened = opened + 1 end return self end end
  return function(self, a) return self end end
FakeDlg.__newindex = function(t,k,v) end
Dialog = function(o) return setmetatable({}, FakeDlg) end
Timer = function(o) local t = { interval=o.interval, ontick=o.ontick }; t.start=function(s) s.on=true end; t.stop=function(s) s.on=false end; timers[#timers+1]=t; return t end
local function running() local n = 0; for _, t in ipairs(timers) do if t.on then n = n + 1 end end return n end
local function check(c, m) if not c then error("FAIL: "..m, 2) end print("ok  "..m) end
local dir = app.params.dir
local function read(p) local f = io.open(p, "rb"); local s = f:read("a"); f:close(); return s end
local function write(p, s) local f = io.open(p, "wb"); f:write(s); f:close() end
local cmds = {}
local plugin = { path = dir, preferences = { reopen = true },
  newMenuGroup = function() end, newCommand = function(self, c) cmds[c.id] = c.onclick end }
dofile(dir .. "/plugin.lua")
init(plugin)
local spr = Sprite(32,32,ColorMode.RGB)
timers[1].ontick()
check(opened == 1 and not timers[1].on, "reopened after a restart")
check(running() == 1, "one timer runs")
local good, build = read(dir .. "/panel.lua"), read(dir .. "/build.txt")
write(dir .. "/panel.lua", good .. "\nthis is not Lua")
local ticker; for _, t in ipairs(timers) do if t.on then ticker = t end end
for i = 1, 8 do ticker.ontick() end
check(closed == 0 and running() == 1, "a broken build leaves the open panel alone")
write(dir .. "/panel.lua", good); write(dir .. "/build.txt", build .. "BB")
for i = 1, 8 do if ticker.on then ticker.ontick() end end
check(closed == 1 and opened == 2 and running() == 1 and not ticker.on, "a good build replaces it")
exit(plugin)
write(dir .. "/build.txt", build)
check(running() == 0 and closed == 2 and plugin.preferences.reopen == true, "exit stops everything")
print("ALL DONE")
