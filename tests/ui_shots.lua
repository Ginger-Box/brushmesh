-- Draws the panel in every mode and size to tests/out/ui_*.png (with text and
-- theme) and checks that nothing is cut or drawn over something else.
local SRC = app.params.src .. "/"
local OUT = app.params.out or "/tmp"
NEXT_DATA = nil
local FakeDlg = {}
FakeDlg.__index = function(t,k) if k=="data" then return rawget(t,"_data") end if k=="bounds" then return Rectangle(0,0,10,10) end return function(self, a) return self end end
FakeDlg.__newindex = function(t,k,v) rawset(t,"_set_"..k, v) end
Dialog = function(o) local d = NEXT_DATA or {}; NEXT_DATA = nil; return setmetatable({_data=d}, FakeDlg) end
Timer = function(o) return { start=function() end, stop=function() end } end
local M = dofile(SRC.."mesh.lua"); local R = dofile(SRC.."render.lua")
local P = dofile(SRC.."panel.lua"); local prefs = {}; P.init(M,R,{preferences=prefs})
local UI = dofile(SRC .. "../tests/lib_ui.lua")
local T = P._t()
local S
local CW, CH = 900, 520
local function paint(save)
  local img = Image(CW,CH,ColorMode.RGB)
  T.onPaint({context=UI.wrap(img.context)})
  if save then img:resize(CW*2, CH*2); img:saveAs(OUT.."/ui_"..save..".png")
    for _, p in ipairs(UI.problems(CW, CH)) do print("  "..save.." "..p) end end
  if S and S.msg and S.msgError then print("  ERR:", S.msg); S.msg=nil end
end
local function check(c, m) if not c then error("FAIL: "..m, 2) end print("ok  "..m) end
local function ev(x,y,btn,extra) local e={x=x,y=y,button=btn or MouseButton.LEFT}; for k,v in pairs(extra or {}) do e[k]=v end; return e end
local function key(code, extra) local e={code=code}; for k,v in pairs(extra or {}) do e[k]=v end; T.key(e) end

prefs.pixelScale = 2
assert(pcall(P.open)); S = P._state()
if app.sprite then app.sprite:close() end
paint("empty_nosprite")
local spr = Sprite(64,64,ColorMode.RGB); T.attach(spr, true)
paint("empty"); CW,CH=380,260; paint("empty_s"); CW,CH=200,160; paint("empty_xs")
T.buildModel(spr, "empty", 16); T.attach(spr, true)
CW,CH=640,400; paint("noobjects")
T.add("cube"); paint("object_steps")
S.msg = nil; prefs.stepsDone = true; S.adjust = nil

local names = { "Cube", "Left hand with a very long name", "Hat", "Sword", "Shield", "Boots", "Belt", "Hair", "Eye", "Eye 2", "Cape", "Scarf", "Lamp", "Rope", "Bag" }
local sizes = { {380,260}, {640,400}, {1200,700}, {260,200}, {300,600} }
for _, sz in ipairs(sizes) do
  CW,CH = sz[1],sz[2]
  local id = CW.."x"..CH
  for _,m in ipairs{"object","edit","paint","uvedit"} do T.setMode(m); S.adjust=nil; S.msg=nil; paint(id.."_"..m)
    for _, name in ipairs(T.X.MENUS[m]) do T.openMenu(name:lower(), 100, 22); paint(id.."_"..m.."_m"..name); S.menu=nil end
  end
  T.setMode("object"); T.openMenu("main", CW, 22); paint(id.."_main"); S.menu=nil
  key("F1"); paint(id.."_help"); key("Escape")
  key("F3"); paint(id.."_find"); key("KeyD"); key("KeyI"); key("KeyT"); paint(id.."_find_dit"); key("Escape")
end
CW,CH=640,400
for i = 2, #names do T.add(i % 2 == 0 and "sphere" or "cube"); S.mesh.objects[#S.mesh.objects].name = names[i] end
paint("many"); CW,CH=380,260; paint("many_s"); T.setMode("uvedit"); paint("many_uv_s"); CW,CH=640,400; S.uvView=nil; paint("many_uv")
