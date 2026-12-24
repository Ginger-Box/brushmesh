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
-- a little scene: cube + sphere + cylinder, palette with ramps
key("KeyA", {shiftKey=true}); key("Enter")
T.add("sphere"); T.add("cylinder")
T.setMode("object")
local function strip(spr, name, zoom)
  local n = #spr.frames
  local img = Image(spr.width * n, spr.height, ColorMode.RGB)
  for i = 1, n do local cel = spr.layers[1]:cel(i); if cel then img:drawImage(cel.image, Point((i-1)*spr.width + cel.position.x, cel.position.y)) end end
  local big = Image(img); big:resize(img.width*zoom, img.height*zoom)
  local bg = Image(big.width, big.height, ColorMode.RGB); bg:clear(app.pixelColor.rgba(60,60,80)); bg:drawImage(big, Point(0,0))
  bg:saveAs(OUT.."/"..name)
end
-- palette: 4-step ramps
local P = Palette(17)
P:setColor(0, Color{r=0,g=0,b=0,a=0})
local ramps = { {200,170,130}, {120,160,200}, {200,90,90}, {110,180,110} }
local idx = 1
for _, r in ipairs(ramps) do for s = 1, 4 do local k = ({0.35,0.6,0.8,1})[s]
  P:setColor(idx, Color{r=math.floor(r[1]*k), g=math.floor(r[2]*k), b=math.floor(r[3]*k)}); idx = idx + 1 end end
spr:setPalette(P)
-- paint every object in the 0.8 step of its own ramp
app.transaction("paint", function()
  for oi = 1, #S.mesh.objects do
    local l = layerOf(oi); local cel = l:cel(1); local img = Image(cel.image)
    local r = ramps[(oi-1) % 4 + 1]
    local col = app.pixelColor.rgba(math.floor(r[1]*0.8), math.floor(r[2]*0.8), math.floor(r[3]*0.8))
    for it in img:pixels() do if it() >> 24 ~= 0 then it(col) end end
    cel.image = img
  end
end)
S.texDirty = true; paint()
local base = {}
local n0 = #app.sprites
NEXT_DATA = { ok=true, views="8 directions", pitch=30, scale="2", light="Scene light (flat facets)", colors="Only the model's palette",
  dither="No dithering", outline="Outside, darker shade", corners=false, lines=true, clean=true, trim=true, bg=false, ms="100" }
local okR, errR = pcall(T.renderSprites); if not okR then print("ERR", errR) end; if S.msg then print("MSG", S.msg) end
local out = app.sprite
check(#app.sprites == n0 + 1 and #out.frames == 8 and #out.tags == 8, "8 directions -> 8 frames, 8 tags ("..out.width.."x"..out.height..")")
check(out.tags[1].name == "S" and out.tags[3].name == "W", "tags named S.. W..")
-- every opaque pixel is a palette color
local inPal = {}
for i = 0, #P-1 do local c = P:getColor(i); inPal[app.pixelColor.rgba(c.red,c.green,c.blue)] = true end
local bad, opq = 0, 0
for i = 1, 8 do local im = out.layers[1]:cel(i).image
  for it in im:pixels() do local p = it(); if p >> 24 ~= 0 then opq = opq + 1; if not inPal[p] then bad = bad + 1 end end end end
check(bad == 0 and opq > 100, "all "..opq.." pixels from the palette")
strip(out, "p9_dirs.png", 3)
app.sprite = spr; T.siteChange(); paint()
NEXT_DATA = { ok=true, views="4 directions", pitch=35, scale="2", light="Smooth light (round parts get gradients)", colors="Only the model's palette",
  dither="Dither 4x4", outline="Outside, foreground color", corners=true, lines=true, clean=true, trim=true, bg=false, ms="100" }
local okR, errR = pcall(T.renderSprites); if not okR then print("ERR", errR) end; if S.msg then print("MSG", S.msg) end
check(#app.sprite.frames == 4, "4 directions dithered")
strip(app.sprite, "p9_dither.png", 3)
app.sprite = spr; T.siteChange(); paint()
NEXT_DATA = { ok=true, views="Current view", pitch=30, scale="3", light="Scene light (flat facets)", colors="Any colors",
  dither="No dithering", outline="Inside, darker shade", lines=true, clean=true, trim=true, bg=true, ms="100" }
local okR, errR = pcall(T.renderSprites); if not okR then print("ERR", errR) end; if S.msg then print("MSG", S.msg) end
check(#app.sprite.frames == 1 and #app.sprite.tags == 0, "current view: 1 frame")
strip(app.sprite, "p9_one.png", 3)
-- preferences remembered
app.sprite = spr; T.siteChange(); paint()
check(prefs.bake_views == "Current view" and prefs.bake_scale == 3, "dialog choices remembered")
print("ALL DONE")
