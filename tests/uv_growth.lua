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
local function countHoles()
  local holes = 0
  for fi, f in ipairs(S.mesh.faces) do
    local l = layerOf(f.o); local img = l:cel(1).image; local pos = l:cel(1).position
    local any = false
    M.faceTexels(f, function(x,y) local px,py = x-pos.x, y-pos.y
      if px>=0 and py>=0 and px<img.width and py<img.height and (img:getPixel(px,py)>>24)>0 then any=true end end)
    if not any then holes = holes + 1; local rr=M.uvRect(f); print("  hole face", fi, "obj", f.o, S.mesh.objects[f.o].name, #f.v, rr.x, rr.y, rr.w, rr.h)
      local t={} for _,uv in ipairs(f.uv) do t[#t+1]=string.format("(%.2f,%.2f)",uv[1],uv[2]) end print("   uv", table.concat(t," "), "cel", pos, img.width, img.height)
      local c=0 for _,r in ipairs(M.faceCover(f)) do for x=r.x,r.x+r.w-1 do if (img:getPixel(x-pos.x,r.y-pos.y)>>24)>0 then c=c+1 end end end print("   cover px", c) end
  end
  return holes
end
local holes = 0
for i, sh in ipairs({"cube","cylinder","sphere","cube","torus","cone","pyramid","cube","cube","cylinder"}) do
  local t0=os.clock(); T.add(sh); local dt=(os.clock()-t0)*1000; paint(); print(string.format("  add %s %.0f ms", sh, dt)); local h = countHoles();
  if i == 1 then for fi,f in ipairs(S.mesh.faces) do local r=M.uvRect(f); io.write(f.o,":",r.x,",",r.y,",",r.w,"x",r.h," ") end print() 
    local mn,mx=M.bounds(S.mesh); print("  bounds", mn[1],mn[2],mn[3], mx[1],mx[2],mx[3]) end print("  after", sh, spr.width, spr.height, "holes", h, S.msg); holes = holes + h
end
check(spr.width <= 256 and spr.height <= 256, "texture stays compact: "..spr.width.."x"..spr.height)
check(holes == 0, "every face has base color (holes "..holes..")")
-- paint a red dot on object 1 front face, then unwrap everything again: color stays on the same 3D spot
local f1; for fi,f in ipairs(S.mesh.faces) do if f.o==1 then local n=M.faceNormal(S.mesh,f); if n[3]>0.9 then f1=fi end end end
local f = S.mesh.faces[f1]; local fr = M.faceFrame(S.mesh,f); local r = M.uvRect(f)
local P = M.frameToWorld(fr, r.x+3.5, r.y+5.5)
app.transaction("dot", function() local l=layerOf(1); local img=Image(l:cel(1).image); local pos=l:cel(1).position
  img:drawPixel(r.x+3-pos.x, r.y+5-pos.y, app.pixelColor.rgba(255,0,0)); l:cel(1).image=img end)
local W0,H0 = spr.width, spr.height
T.unwrap("fresh"); paint()
local f2 = S.mesh.faces[f1]; local u,v = M.frameToUV(M.faceFrame(S.mesh,f2), P)
local l = layerOf(1); local pos = l:cel(1).position
local c = l:cel(1).image:getPixel(math.floor(u)-pos.x, math.floor(v)-pos.y)
check(c == app.pixelColor.rgba(255,0,0), string.format("painted dot follows the face (%d,%d -> %d,%d)", r.x+3, r.y+5, math.floor(u), math.floor(v)))
print("  dot before tight at", math.floor(u), math.floor(v))
T.unwrap("tight"); paint(); print("  msg", S.msg)
check(spr.width * spr.height <= W0 * H0, "pack tight: "..W0.."x"..H0.." -> "..spr.width.."x"..spr.height)
local f3 = S.mesh.faces[f1]; local u3,v3 = M.frameToUV(M.faceFrame(S.mesh,f3), P)
print("  dot after tight at", math.floor(u3), math.floor(v3))
do local l=layerOf(1); local img=l:cel(1).image; local p=l:cel(1).position; local red=app.pixelColor.rgba(255,0,0)
  for y=0,img.height-1 do for x=0,img.width-1 do if img:getPixel(x,y)==red then print("  red at", x+p.x, y+p.y) end end end end
local l3 = layerOf(1); local pos3 = l3:cel(1).position
check(l3:cel(1).image:getPixel(math.floor(u3)-pos3.x, math.floor(v3)-pos3.y) == app.pixelColor.rgba(255,0,0), "dot survives pack tight")
app.command.Undo(); paint(); check(spr.width == W0, "undo pack tight restores size")
paint("p6.png")
print("ALL DONE")
