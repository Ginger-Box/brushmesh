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
P._flat = true
local T = P._t()
local function cnt(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
local function check(c, m) if not c then error("FAIL: "..m, 2) end print("ok  "..m) end

local spr = Sprite(64,64,ColorMode.RGB)
T.buildModel(spr, "cube", 16, app.pixelColor.rgba(180,170,150))
assert(pcall(P.open))
local S = P._state()
local CW, CH = 900, 560
local function paint(save)
  local img = Image(CW,CH,ColorMode.RGB)
  local t0=os.clock(); T.onPaint({context=img.context}); local dt=(os.clock()-t0)*1000
  if save then img:saveAs(OUT.."/"..save) end
  if S.msg and S.msgError then print("  ERR:", S.msg) end
  return dt
end
local function ev(x,y,btn,extra) local e={x=x,y=y,button=btn or MouseButton.LEFT}; for k,v in pairs(extra or {}) do e[k]=v end; return e end
local function key(code, extra) local e={code=code}; for k,v in pairs(extra or {}) do e[k]=v end; T.key(e); paint() end
local function layerOf(oi) return T.layerMap()[S.mesh.objects[oi].uid] end
local function opaqueIn(layer, oi)
  local cel = layer:cel(1); if not cel then return 0, 0 end
  local img = Image(spr.width, spr.height, ColorMode.RGB); img:drawImage(cel.image, cel.position)
  local op, tot = 0, 0
  for _, f in ipairs(S.mesh.faces) do if f.o == oi then local r = M.uvRect(f)
    for y=r.y,r.y+r.h-1 do for x=r.x,r.x+r.w-1 do tot=tot+1; if (img:getPixel(x,y)>>24)>0 then op=op+1 end end end end end
  return op, tot
end


check(#spr.layers == 1 and layerOf(1) == spr.layers[1], "model layer tagged for Cube ("..spr.layers[1].name..")")
key("KeyA", {shiftKey=true})
key("Home"); paint()
local function bench(label)
  local tot, n = 0, 12
  for i=1,n do S.cam.yaw = S.cam.yaw + 0.05; S.sceneDirty = true; tot = tot + paint() end
  print(string.format("%-28s %6.1f ms/frame  faces %d  ps %d buf %dx%d", label, tot/n, #S.mesh.faces, S.ps, S.B.w, S.B.h))
end
bench("cube")
for _, sh in ipairs({"sphere","torus","cylinder","cone"}) do T.add(sh); paint() end
bench("5 shapes")
for i=1,3 do S.objSel = {}; for oi=1,#S.mesh.objects do S.objSel[oi]=true end; key("KeyD",{shiftKey=true}); key("Escape") end
key("Home"); bench("many objects")
for i=1,15 do T.add("sphere"); end paint(); key("Home"); bench("16 spheres")
S.lowres = true; bench("lowres (while orbiting)")
S.lowres = false
-- idle cost: paint with no change
local t0=os.clock(); for i=1,20 do paint() end; print(string.format("idle repaint %.1f ms", (os.clock()-t0)*50))
