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
key("KeyA", {shiftKey=true}); key("Enter")
paint()
T.add("sphere"); T.add("cylinder"); T.add("torus"); T.setMode("object")
app.transaction("frames", function() spr:newFrame(1); spr:newFrame(2); spr:newFrame(3) end)
local X = T.X
for _, light in ipairs({"Scene light (flat facets)", "Smooth light (round parts get gradients)"}) do
  local t0 = os.clock()
  local res = X.bakeSprites({ views="8 directions", anim="All frames", pitch=30, scale=3, light=light, colors="Only the model's palette",
    dither="Dither 4x4", outline="Outside, darker shade", lines=true, clean=true, trim=true })
  print(string.format("%-45s %d imgs %dx%d  %.0f ms", light, #res.images, res.w, res.h, (os.clock()-t0)*1000))
end
local t0 = os.clock()
for i = 1, 20 do X.bakeSprites({ views="8 directions", previewOnly=true, previewView=1, scale=3, light="Scene light (flat facets)", colors="Only the model's palette", outline="Outside, darker shade", lines=true, clean=true, trim=true }) end
print(string.format("preview %.1f ms", (os.clock()-t0)*1000/20))
