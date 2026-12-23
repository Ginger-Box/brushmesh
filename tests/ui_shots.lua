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
local spr = Sprite(64,64,ColorMode.RGB)
assert(pcall(P.open)); S = P._state()
paint("empty")
T.buildModel(spr, "cube", 16, app.pixelColor.rgba(180,170,150)); T.attach(spr, true)
paint("object")
T.setMode("edit"); paint("edit")
T.openMenu("view", 200, 22); paint("edit_view"); S.menu=nil
T.setMode("paint"); paint("paint")
T.setMode("uvedit"); paint("uv")
CW,CH=380,260
for _,m in ipairs{"object","edit","paint","uvedit"} do T.setMode(m); paint("s_"..m) end
