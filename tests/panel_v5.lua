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
local function screenOf(p) local sx, sy = R.project(S.V, p); return 26 + sx*S.ps, 22 + sy*S.ps end
paint()
key("Home"); paint()
-- front face center for painting
local function faceAt(cond) for fi,f in ipairs(S.mesh.faces) do local c=M.faceCenter(S.mesh,f) if cond(c) then return fi,c end end end
S.cam.yaw = 0.6; S.cam.pitch = 0.4; S.sceneDirty=true; paint()
local fFront, cFront = faceAt(function(c) return c[3] > 7 end)
local fx, fy = screenOf(cFront)
-- set brush to circle size 3 via Aseprite
P._brush = Brush{ type = BrushType.CIRCLE, size = 3 }
T.setMode("paint"); S.paintTool = "draw"; app.fgColor = Color{r=255,g=0,b=0}
T.move(ev(fx,fy)); local hh = T.pickAt and T.pickAt(fx-26, fy-22); T.down(ev(fx,fy));
local nn=0 for k,o in pairs(S.stroke.orig) do nn=nn+1; print("  dbg px",o.x,o.y) end print("  dbg mask", #S.stroke.mask, nn)
T.up(ev(fx,fy)); paint()
local function countColor(c) local n=0; for _,l in ipairs(spr.layers) do if l:cel(1) then for it in l:cel(1).image:pixels() do if it()==c then n=n+1 end end end end return n end
local red = app.pixelColor.rgba(255,0,0)
do local l=layerOf(1); local img=l:cel(1).image; print("  dbg after", img:getPixel(7,8), img:getPixel(8,8), red, l:cel(1).position, img.width) end
check(countColor(red) >= 5 and countColor(red) <= 9, "circle brush size 3 painted "..countColor(red))
-- shift+click line
T.move(ev(fx+30,fy)); T.down(ev(fx+30,fy,nil,{shiftKey=true})); T.up(ev(fx+30,fy)); paint()
check(countColor(red) > 15, "shift+click line "..countColor(red))
-- rectangle tool
app.fgColor = Color{r=0,g=255,b=0}; local green = app.pixelColor.rgba(0,255,0)
S.paintTool = "rect"
T.move(ev(fx-20,fy-20)); T.down(ev(fx-20,fy-20)); T.move(ev(fx-5,fy-10)); T.move(ev(fx+10,fy+10)); T.up(ev(fx+10,fy+10)); paint()
local g = countColor(green); check(g > 8, "rectangle outline "..g)
-- undo restores
app.command.Undo(); S.texDirty=true; paint(); check(countColor(green)==0, "undo rect")
-- ellipse
S.paintTool = "ellipse"; T.down(ev(fx-20,fy-20)); T.move(ev(fx+15,fy+15)); T.up(ev(fx+15,fy+15)); paint()
check(countColor(green) > 8, "ellipse "..countColor(green))
-- blur & spray run
S.paintTool = "blur"; T.down(ev(fx,fy)); T.move(ev(fx+5,fy)); T.up(ev(fx+5,fy)); paint(); check(true,"blur ran")
S.paintTool = "spray"; T.down(ev(fx,fy)); T.up(ev(fx,fy)); paint(); check(true,"spray ran")
-- mirror painting: paint on +X face, mirror lands on -X face
layerOf(2).isVisible = false; T.pullLayers(); S.sceneDirty = true; paint()
local fR, cR = faceAt(function(c) return c[1] > 7 and c[1] < 9 end)
local fL, cL = faceAt(function(c) return c[1] < -7 end)
do local x,y = screenOf(cR); local B=S.B; local bx,by=math.floor((x-26)/S.ps),math.floor((y-22)/S.ps)
  if B.face[by*B.w+bx+1] ~= fR then fR,fL = fL,fR; cR = cL end end
S.mirror = true; S.paintTool = "draw"; app.fgColor = Color{r=0,g=0,b=255}; local blue=app.pixelColor.rgba(0,0,255)
local rx, ry = screenOf(cR); T.move(ev(rx,ry)); T.down(ev(rx,ry)); T.up(ev(rx,ry)); paint()
local function colorIn(fi, c) local r=M.uvRect(S.mesh.faces[fi]); local img=layerOf(1):cel(1).image; local n=0
  for y=r.y,r.y+r.h-1 do for x=r.x,r.x+r.w-1 do if img:getPixel(x,y)==c then n=n+1 end end end return n end
check(colorIn(fR,blue)>0 and colorIn(fL,blue)==colorIn(fR,blue), "mirror paint R="..colorIn(fR,blue).." L="..colorIn(fL,blue))
S.mirror = false
-- fill shift = replace whole face
S.paintTool="fill"; app.fgColor = Color{r=10,g=20,b=30}
T.down(ev(fx,fy,nil,{shiftKey=true})); paint(); check(true, "fill global ran")
-- EDIT: loop cut with 2 cuts via arm + wheel + click
T.setMode("object"); S.objSel={[1]=true}; S.active=1; T.setMode("edit"); T.setSelMode("edge"); paint()
T.armLoopCut(); local nf=#S.mesh.faces
-- find an edge on screen: use vertical edge of front face midpoint
local a,b
for _,k in ipairs(M.edgeList(S.mesh,function(f) return f.o==1 end)) do local p,q=M.edgeVerts(k); local P,Q=S.mesh.verts[p],S.mesh.verts[q]; if P[3]>7 and Q[3]>7 and math.abs(P[2]-Q[2])>1 and P[1]>7 then a,b=P,Q end end
local ex, ey = screenOf({(a[1]+b[1])/2,(a[2]+b[2])/2,(a[3]+b[3])/2})
print("  dbg lc", ex, ey, S.mode, S.active); T.move(ev(ex,ey)); print("  dbg key", S.loopCut and S.loopCut.key); T.wheel(ev(ex,ey,nil,{deltaY=-1})); paint()
check(S.loopCut and S.loopCut.cuts==2 and #S.loopCut.segs>0, "loop cut preview 2 cuts segs="..(S.loopCut and #S.loopCut.segs or -1))
T.down(ev(ex,ey)); T.up(ev(ex,ey)); paint()
check(#S.mesh.faces == nf + 8, "loop cut x2 faces "..nf.."->"..#S.mesh.faces)
-- inset top face
T.setSelMode("face"); local fTop = faceAt(function(c) return c[2] > 15 end); S.sel.faces = {[fTop]=true}
local nf2=#S.mesh.faces; local tx,ty = screenOf(M.faceCenter(S.mesh,S.mesh.faces[fTop]))
T.move(ev(tx+60,ty)); key("KeyI"); T.move(ev(tx+30,ty)); T.down(ev(tx+30,ty)); T.up(ev(tx+30,ty)); paint()
check(#S.mesh.faces == nf2+4, "inset faces "..nf2.."->"..#S.mesh.faces)
-- subdivide selected
T.sub = nil
-- mirror modeling: select verts on +X side and move along X
S.mirror = true; T.setSelMode("vert"); S.sel.verts = {}
for vi,v in ipairs(S.mesh.verts) do if v[1] > 7 and v[1] < 9 then S.sel.verts[vi]=true end end
local before = {}; for vi,v in ipairs(S.mesh.verts) do before[vi]={v[1],v[2],v[3]} end
key("KeyG"); key("KeyX"); T.move(ev(S.mouse.lx+26+40, S.mouse.ly+22)); key("Enter")
local mn,mx = M.bounds(S.mesh, M.objectVerts(S.mesh,{[1]=true})); check(math.abs(mn[1]+mx[1])<0.01 and mx[1]>8.5, string.format("mirror move keeps symmetry %.1f %.1f", mn[1], mx[1]))
S.mirror = false
-- triangulate
T.setMode("edit"); T.setSelMode("face"); S.sel.faces = { [fFront] = true }
local nft = #S.mesh.faces; key("KeyT", {ctrlKey=true})
check(#S.mesh.faces == nft + 1, "triangulate quad -> 2 tris")
-- trackpad orbit
prefs.trackpad = true; local y0 = S.cam.yaw
T.wheel(ev(300,200,nil,{deltaX=5, deltaY=0})); check(S.cam.yaw ~= y0, "trackpad orbit")
prefs.trackpad = false
-- UV editor
T.setMode("uvedit"); paint()
check(S.uvView ~= nil, "uv view fit zoom "..S.uvView.zoom)
local fi0 = fFront
local f0 = S.mesh.faces[fi0]; local r0 = M.uvRect(f0)
local img0 = layerOf(1):cel(1).image
local px0 = img0:getPixel(r0.x+1, r0.y+1)
local sx = 26 + S.uvView.ox + (r0.x + r0.w/2) * S.uvView.zoom
local sy = 22 + S.uvView.oy + (r0.y + r0.h/2) * S.uvView.zoom
T.move(ev(sx,sy)); T.down(ev(sx,sy)); paint()
check(S.uvSel[fi0], "uv click selects face")
-- drag 3 px right, 0 down (but the texture may be full: move into free space downwards instead)
local z = S.uvView.zoom
T.move(ev(sx + 3*z, sy)); paint(); T.up(ev(sx + 3*z, sy)); paint()
local r1 = M.uvRect(S.mesh.faces[fi0])
if r1.x == r0.x then print("  (move refused: "..tostring(S.msg)..")") end
check(r1.x == r0.x + 3 or (S.msg or ""):find("leave"), "uv drag moved face "..r0.x.."->"..r1.x)
if r1.x == r0.x + 3 then
  local img1 = layerOf(1):cel(1).image
  check(img1:getPixel(r1.x+1, r1.y+1) == px0, "pixels moved with the face")
end
app.command.Undo(); S.texDirty = true; S.sceneDirty = true; paint()
-- rotate a non-square face
local fRot; for _,fi in ipairs(T.uvFaces and T.uvFaces() or {}) do end
S.uvSel = { [fi0] = true }; key("KeyR")
check(true, "uv rotate ran: "..tostring(S.msg))
key("KeyX"); key("KeyY"); check(true, "flips ran")
S.uvSel = { [fi0] = true }; key("KeyL"); check(cnt(S.uvSel) >= 1, "linked select "..cnt(S.uvSel))
key("KeyA"); key("KeyA"); check(cnt(S.uvSel) > 1, "select all "..cnt(S.uvSel))
T.wheel(ev(300,200,nil,{deltaY=-1})); paint(); check(S.uvView.zoom > z, "uv zoom "..S.uvView.zoom)
paint("uvedit.png")
T.setMode("object"); paint()
print("ALL DONE")
