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
math.randomseed(7)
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
key("Home"); paint()
-- where the time goes: wrap the renderer's stages
local stage = {}
for _, name in ipairs({ "render", "toImage", "overlay" }) do
  local f = R[name]
  R[name] = function(...)
    local t0 = os.clock(); local r = f(...); stage[name] = (stage[name] or 0) + os.clock() - t0; return r
  end
end
local function stages(n)
  local s = string.format("render %.1f  image %.1f  overlay %.1f", (stage.render or 0) * 1000 / n, (stage.toImage or 0) * 1000 / n, (stage.overlay or 0) * 1000 / n)
  return s
end
local function bench(label)
  collectgarbage(); stage = {}
  local tot, n = 0, 12
  for i=1,n do S.cam.yaw = S.cam.yaw + 0.05; S.sceneDirty = true; tot = tot + paint() end
  print(string.format("%-28s %6.1f ms/frame  faces %d  ps %d buf %dx%d  (%s)", label, tot/n, #S.mesh.faces, S.ps, S.B.w, S.B.h, stages(n)))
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

-- one mouse event + its repaint
local function drag(label, n, f)
  collectgarbage(); stage = {}
  local worst, tot = 0, 0
  for i = 1, n do
    local t0 = os.clock(); f(i); paint(); local dt = (os.clock() - t0) * 1000
    tot = tot + dt; if dt > worst then worst = dt end
  end
  print(string.format("%-28s %6.1f ms/event  worst %.1f  (%s)", label, tot / n, worst, stages(n)))
end
local function paintBench(label)
  T.setMode("paint"); S.paintTool = "draw"; S.brush = 3; app.fgColor = Color { r = 200, g = 60, b = 60 }; paint()
  S.sceneDirty = true
  local cx, cy = CW // 2, CH // 2
  T.move(ev(cx, cy)); T.down(ev(cx, cy))
  drag(label .. ": stroke", 20, function(i) T.move(ev(cx + i * 4, cy + i * 2)) end)
  drag(label .. ": stroke end", 1, function() T.up(ev(cx + 80, cy + 40)) end)
  drag(label .. ": hover", 20, function(i) T.move(ev(cx + i * 4, cy)) end)
  T.setMode("object")
end
S.active = #S.mesh.objects; T.setMode("edit"); key("Home"); T.setMode("object")   -- close to one of them
paintBench("sphere up close")

-- a big model: 3000+ faces, a 256x256 texture
local function gridMesh(nu, nv, r)
  local m = M.new(); m.objects[1] = { name = "Big", uid = 1 }; m.nextUid = 2
  for j = 0, nv do for i = 0, nu - 1 do
    local a, b = i / nu * math.pi * 2, j / nv * math.pi
    local rr = r * (1 + 0.12 * math.sin(a * 5) * math.sin(b * 4))
    m.verts[#m.verts+1] = { rr * math.sin(b) * math.cos(a), r - rr * math.cos(b), rr * math.sin(b) * math.sin(a) }
  end end
  for j = 0, nv - 1 do for i = 0, nu - 1 do
    local i2 = (i + 1) % nu
    local x, y = (i % 64) * 4, (j % 64) * 4
    m.faces[#m.faces+1] = { o = 1, v = { j*nu+i+1, (j+1)*nu+i+1, (j+1)*nu+i2+1, j*nu+i2+1 },
      uv = { { x, y }, { x, y + 4 }, { x + 4, y + 4 }, { x + 4, y } } }
  end end
  return m
end
local spr2 = Sprite(256, 256, ColorMode.RGB); spr = spr2
T.buildModel(spr2, "cube", 16, app.pixelColor.rgba(180,170,150)); T.attach(spr2, true)
local keep = S.mesh.objects[1].uid
S.mesh = gridMesh(64, 50, 40); S.mesh.objects[1].uid = keep
S.active = 1; S.objSel = { [1] = true }
do
  local img = Image(256, 256, ColorMode.RGB)
  for y = 0, 255 do for x = 0, 255 do img:drawPixel(x, y, app.pixelColor.rgba(120 + (x * 7) % 90, 100 + (y * 5) % 120, 90 + (x * y) % 60)) end end
  local l = T.layerMap()[keep]; if l then spr2:newCel(l, 1, img) end
end
S.texDirty = true
key("Home"); bench("big model")
S.lowres = true; bench("big model, lowres"); S.lowres = false
S.xray = true; T.setMode("edit"); bench("big model, edit x-ray"); S.xray = false; bench("big model, edit")
drag("big model: G move", 8, function(i)
  if i == 1 then S.sel.verts = {}; for v = 1, 200 do S.sel.verts[v] = true end; T.move(ev(480, 300)); T.key({ code = "KeyG" }) end
  T.move(ev(480 + i * 3, 300))
end)
T.key({ code = "Escape" }); paint()
T.armLoopCut(); drag("big model: loop cut hover", 10, function(i) T.move(ev(440 + i * 3, 300)) end); S.loopCut = nil
drag("big model: select", 8, function(i) S.sel.verts = { [i] = true }; S.sceneDirty = true end)
T.setMode("object")
paintBench("big model")
S.texDirty = true; S.sceneDirty = true
drag("big model: texture re-read", 4, function() S.texDirty = true; S.sceneDirty = true end)
CW, CH = 1700, 1000
bench("big panel 1700x1000, 2x")
S.pixelScale = 1; bench("big panel 1700x1000, 1x")
S.lowres = true; bench("big panel 1x, lowres"); S.lowres = false
-- the camera right inside the surface
S.pixelScale = 2; S.cam.dist = 3; S.cam.target = { 0, 40, 38 }; bench("big panel, camera inside")
paint("perf_inside.png")
