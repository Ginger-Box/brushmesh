local FakeDlg = {}
FakeDlg.__index = function(t,k) if k=="data" then return {} end if k=="bounds" then return Rectangle(0,0,10,10) end return function(self, a) return self end end
FakeDlg.__newindex = function(t,k,v) end
Dialog = function(o) return setmetatable({}, FakeDlg) end
Timer = function(o) return { start=function() end, stop=function() end } end
local cmds = {}
local plugin = { path = app.params.dir, preferences = {},
  newMenuGroup = function() end, newCommand = function(self, c) cmds[c.id] = c.onclick end }
dofile(app.params.dir .. "/plugin.lua")
init(plugin)
local spr = Sprite(32,32,ColorMode.RGB)
cmds.BrushmeshOpenPanel()
print("opened")
local f = io.open(app.params.dir .. "/build.txt", "w"); f:write("B"); f:close()
-- the panel's timer would call this:
cmds.BrushmeshNewModel()   -- also runs checkUpdate first
print("after update cmd ok")
exit(plugin)
print("exit ok")
