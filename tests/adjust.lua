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
local nObj0, nL0 = #S.mesh.objects, #spr.layers
T.add("sphere"); paint("adj.png")
check(S.adjust and S.adjust.kind == "sphere", "adjust panel open after Add")
local nf = #S.mesh.faces
T.adjust("seg", 4); paint()
check(#S.mesh.faces == nf + 4*6, "segments 8->12: faces "..nf.."->"..#S.mesh.faces)
check(#S.mesh.objects == nObj0 + 1 and #spr.layers == nL0 + 1, "still one new object/layer")
T.adjust("rings", -2); paint()
check(S.adjust.params.rings == 4, "rings 6->4")
T.adjust("r", 4); paint()
local mn, mx = M.bounds(S.mesh, M.objectVerts(S.mesh, {[#S.mesh.objects]=true}))
check(math.abs((mx[2]-mn[2]) - 24) < 0.01, "radius 8->12 => height 24")
-- wheel over the number
local hitN; for _,h in ipairs(S.hits) do if h.id == "adj:seg" then hitN = h end end
check(hitN ~= nil, "seg number hit area")
T.wheel(ev(hitN.x+2, hitN.y+2, nil, {deltaY=-1})); paint()
check(S.adjust.params.seg == 13, "wheel +1 -> 13")
app.command.Undo(); paint()
check(#S.mesh.objects == nObj0 and #spr.layers == nL0, "one undo removes the shape")
-- other op closes the panel
T.add("torus"); paint(); check(S.adjust ~= nil, "torus panel")
T.adjust("sides", 2); paint(); check(S.adjust.params.sides == 6, "torus sides 6")
key("KeyG"); T.move(ev(400,300)); key("Enter"); paint()
check(S.adjust == nil, "moving closes the panel")
for _, k in ipairs(M.SHAPES) do T.add(k); paint(); for _, sp in ipairs(M.PRIM_PARAMS[k]) do T.adjust(sp[1], 1); paint() end end
check(true, "every shape and setting adjusts")
print("ALL DONE")
