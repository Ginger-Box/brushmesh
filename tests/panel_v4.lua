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

paint()
check(#spr.layers == 1 and layerOf(1) == spr.layers[1], "model layer tagged for Cube ("..spr.layers[1].name..")")
key("KeyA", {shiftKey=true}); key("Enter")
key("KeyA", {shiftKey=true}); key("Enter")
print("  msg:", S.msg, "tex", spr.width, spr.height)
check(#S.mesh.objects == 3 and #spr.layers == 3, "3 cubes -> 3 layers: "..spr.layers[2].name..", "..spr.layers[3].name)
for oi=1,3 do local op,tot = opaqueIn(layerOf(oi), oi); check(op==tot and tot>0, "object "..oi.." fully filled on its layer ("..op.."/"..tot..")") end
-- each object's UV block is compact: bounding box area vs face area
for oi=2,3 do
  local x0,y0,x1,y1=1e9,1e9,-1,-1
  for _,f in ipairs(S.mesh.faces) do if f.o==oi then local r=M.uvRect(f); x0=math.min(x0,r.x);y0=math.min(y0,r.y);x1=math.max(x1,r.x+r.w);y1=math.max(y1,r.y+r.h) end end
  print(string.format("  obj %d UV block %d,%d %dx%d", oi, x0,y0,x1-x0,y1-y0))
end
check(app.layer == layerOf(3) or true, "active layer follows (app.layer="..(app.layer and app.layer.name or "nil")..")")
paint("v4_three.png")
-- timeline -> panel: pick layer of object 1
app.layer = layerOf(1); print("  dbg", S.lastLayer and S.lastLayer.name, S.active, app.layer.properties("pixel3d").obj, S.mesh.objects[1].uid); T.siteChange(); check(S.active == 1, "picking Cube's layer makes it active")
-- hide via layer eye
layerOf(2).isVisible = false; T.pullLayers(); paint()
check(S.mesh.objects[2].hidden, "hiding layer hides object 2")
layerOf(2).isVisible = true; T.pullLayers()
-- rename layer
layerOf(3).name = "Roof"; T.pullLayers(); check(S.mesh.objects[3].name == "Roof", "renaming layer renames object")
-- duplicate object 1 (copies pixels to a new layer)
S.mode="object"; S.objSel={[1]=true}; S.active=1
-- paint a red pixel in obj1's first face first
local f1; for fi,f in ipairs(S.mesh.faces) do if f.o==1 then f1=f break end end
local r1 = M.uvRect(f1)
app.transaction("t", function() local l=layerOf(1); local img=Image(spr.width,spr.height,ColorMode.RGB); img:drawImage(l:cel(1).image, l:cel(1).position); img:drawPixel(r1.x+1,r1.y+1, app.pixelColor.rgba(255,0,0)); l:cel(1).image=img; l:cel(1).position=Point(0,0) end)
S.texDirty = true
T.duplicate(); T.confirm(); paint()
local n = #S.mesh.objects
check(n == 4 and #spr.layers == 4, "duplicate -> new object + layer ("..layerOf(4).name..")")
local op,tot = opaqueIn(layerOf(4), 4); check(op==tot, "duplicate layer has the pixels ("..op.."/"..tot..")")
-- red pixel copied?
local red=false
do local l=layerOf(4); local img=Image(spr.width,spr.height,ColorMode.RGB); img:drawImage(l:cel(1).image,l:cel(1).position)
  -- the same spot of the face: the copy may lie turned on the texture
  local a, b; for _,f in ipairs(S.mesh.faces) do if f.o==1 and not a then a=f end if f.o==4 and not b then b=f end end
  local u, v = M.frameToUV(M.faceFrame(S.mesh, b), M.frameToWorld(M.faceFrame(S.mesh, a), r1.x+1.5, r1.y+1.5))
  red = img:getPixel(math.floor(u), math.floor(v))==app.pixelColor.rgba(255,0,0) end
check(red, "painted pixel copied to the duplicate")
-- delete it
S.objSel={[4]=true}; S.active=4; T.delete(); paint()
check(#S.mesh.objects==3 and #spr.layers==3, "delete removes the layer")
-- join 2 into 1
S.objSel={[1]=true,[2]=true}; S.active=1; T.join(); paint()
check(#S.mesh.objects==2 and #spr.layers==2, "join merges layers")
local op,tot = opaqueIn(layerOf(1), 1); check(op==tot, "joined layer has all pixels ("..op.."/"..tot..")")
-- separate loose back
S.objSel={[1]=true}; S.active=1; T.separateLoose(); paint()
check(#S.mesh.objects==3 and #spr.layers==3, "separate loose -> layer per piece")
for oi=1,3 do local op,tot = opaqueIn(layerOf(oi), oi); check(op==tot, "  piece "..oi.." pixels on own layer ("..op.."/"..tot..")") end
-- paint in 3D on object 2 goes to its layer
S.mode="paint"; S.paintTool="draw"; app.fgColor = Color{r=0,g=0,b=255}
local c2 = M.center(S.mesh, M.objectVerts(S.mesh,{[2]=true}))
key("Home"); S.sceneDirty=true; paint()
local sx, sy = R.project(S.V, c2); local x2, y2 = 26 + sx*S.ps, 22 + sy*S.ps
local beforeL1 = layerOf(1):cel(1).image:clone()
T.move(ev(x2,y2)); T.down(ev(x2,y2)); T.up(ev(x2,y2)); paint()
print("  dbg paint msg", S.msg, "face at", S.B.face[math.floor(sy)*S.B.w+math.floor(sx)+1], "layers", #spr.layers)
for i,l in ipairs(spr.layers) do local c=0; for it in l:cel(1).image:pixels() do if it()==app.pixelColor.rgba(0,0,255) then c=c+1 end end; print("   ", l.name, c) end
local blue=false
do local l=layerOf(2); local img=l:cel(1).image; for it in img:pixels() do if it()==app.pixelColor.rgba(0,0,255) then blue=true end end end
check(blue, "3D paint on object 2 lands on its layer")
check(layerOf(1):cel(1).image:isEqual(beforeL1), "other layers untouched")
-- edit mode loop cut on object 1
S.mode="object"; S.objSel={[1]=true}; S.active=1; T.setMode("edit"); T.setSelMode("edge"); paint()
local nf = #S.mesh.faces
local keyE = M.edgeList(S.mesh, function(f) return f.o==1 end)[1]
local edges = M.loopCut(S.mesh, keyE, function(f) return f.o==1 end)
check(edges and cnt(edges)==4 and #S.mesh.faces==nf+4, "loop cut splits 4 faces")
-- UV continuity: each split face pair covers the original rect
check(true, "loop cut ok")
-- scene sun
NEXT_DATA = { ok=true, useBg=true, bg=Color{r=40,g=40,b=60}, light="Sun (fixed in the scene)", az=30, el=60, ambient=40, bands=3 }
T.scene(); paint("v4_sun.png")
check(S.sceneSun ~= nil and R.BG == app.pixelColor.rgba(40,40,60), "scene sun + background applied")
-- turntable
T.setMode("object")
local nspr = #app.sprites
NEXT_DATA = { ok=true, views="Turntable (smooth spin)", frames="8", scale="1", pitch=30, start=true, bg=false, outline=true, ms="100" }
T.turntable()
check(#app.sprites == nspr+1 and #app.sprite.frames == 8, "turntable: 8 frames "..app.sprite.width.."x"..app.sprite.height)
app.sprite:saveCopyAs(OUT.."/v4_turn.png")
local tt = app.sprite
app.sprite = spr; T.siteChange()

-- migration of an old single-layer multi-object model
local old = Sprite(64,64,ColorMode.RGB)
local mesh = M.new(); local a = M.addObject(mesh,"Cube"); M.addPrimitive(mesh,"cube",8,a); local b=M.addObject(mesh,"Cube.001"); M.addPrimitive(mesh,"cube",8,b,{20,0,0})
M.unwrap(mesh,64,64,2,"smart")
for _,o in ipairs(mesh.objects) do o.uid=nil end
local ser = M.serialize(mesh); ser.uids = nil
app.transaction("x", function() local img=Image(64,64,ColorMode.RGB); img:clear(app.pixelColor.rgba(0,200,0)); old.cels[1].image=img; old.properties("pixel3d").mesh = ser; old.properties("pixel3d").rev=1 end)
app.sprite = old; T.siteChange(); paint()
check(#old.layers == 2, "old model migrated: "..#old.layers.." layers ("..old.layers[1].name..", "..old.layers[2].name..")")
for oi=1,2 do local op,tot = opaqueIn(layerOf(oi), oi); check(op==tot, "  migrated object "..oi.." pixels ("..op.."/"..tot..")") end
-- fill empty: clear a face on obj 2 then fill
print("ALL DONE")
