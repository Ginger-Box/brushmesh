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
-- painting in the 3D view: seams, fast strokes, fill, shapes, mask, mirror
local px = app.pixelColor
local RED, BLUE, GREEN = px.rgba(255,0,0), px.rgba(0,0,255), px.rgba(0,255,0)
local function fg(c) app.fgColor = Color{ r = c & 255, g = (c>>8)&255, b = (c>>16)&255, a = c>>24 } end
local function img(oi) local l = layerOf(oi or 1); local im = Image(spr.width, spr.height, ColorMode.RGB); local c = l:cel(1); im:drawImage(c.image, c.position); return im end
local function count(c, oi) local im, n = img(oi), 0; for it in im:pixels() do if it() == c then n = n + 1 end end return n end
local function brush(size, kind) P._brush = { type = kind or BrushType.SQUARE, size = size }; S.brush = size end
-- viewport coordinates of a point in 3D
local function at(p) local x, y = R.project(S.V, p); return 26 + x * S.ps, 22 + y * S.ps end
local function faceBy(nx, ny, nz, oi) for fi, f in ipairs(S.mesh.faces) do local n = M.faceNormal(S.mesh, f)
  if f.o == (oi or 1) and n[1]*nx + n[2]*ny + n[3]*nz > 0.99 then return fi end end end
local function inFace(fi, c) local n, im = 0, img(S.mesh.faces[fi].o); for k in pairs(T.X.faceCells(fi)) do if im:getPixel(k % 65536, k // 65536) == c then n = n + 1 end end return n end
local function click(p, extra) local x, y = at(p); T.move(ev(x, y, nil, extra)); T.down(ev(x, y, nil, extra)); T.up(ev(x, y, nil, extra)); paint() end
local function clean() app.transaction("clean", function() local im = Image(spr.width, spr.height, ColorMode.RGB); for _, f in ipairs(S.mesh.faces) do for _, r in ipairs(M.faceCover(f)) do T.X.fillRect(im, r, px.rgba(180,170,150)) end end; T.X.setCelImage(layerOf(1), 1, im) end); S.texDirty = true; S.sceneDirty = true; paint() end
paint(); T.setMode("paint"); S.cam.yaw, S.cam.pitch, S.cam.ortho = 0.7, 0.5, true; S.sceneDirty = true; paint()
local front, right, top, back = faceBy(0,0,1), faceBy(1,0,0), faceBy(0,1,0), faceBy(0,0,-1)

-- a 4 px brush on the edge between front and right
brush(4); fg(RED); click({ 7.5, 8.5, 8 })
check(count(RED) == 16 and inFace(front, RED) > 0 and inFace(right, RED) > 0, "brush goes over the edge: "..inFace(front, RED).."+"..inFace(right, RED).." of 16")
clean(); click({ 7.5, 15.5, 8 })
check(inFace(top, RED) > 0 and inFace(front, RED) > 0 and inFace(right, RED) > 0, "corner dab reaches three faces")
check(inFace(back, RED) == 0, "a face you cannot see stays clean")
paint("paint_seam.png")

-- a fast stroke, zoomed far out: no holes
clean(); brush(1); S.cam.dist = S.cam.dist * 6; S.sceneDirty = true; paint()
local x0, y0 = at({ -7, 2.5, 8 }); local x1, y1 = at({ 7, 13.5, 8 })
T.move(ev(x0, y0)); T.down(ev(x0, y0)); T.move(ev(x1, y1)); T.up(ev(x1, y1)); paint()
local im, r, cols = img(), M.uvRect(S.mesh.faces[front]), 0
for x = r.x, r.x + r.w - 1 do local any = false; for y = r.y, r.y + r.h - 1 do if im:getPixel(x, y) == RED then any = true end end; if any then cols = cols + 1 end end
check(cols >= 13, "fast stroke far away has no gaps ("..cols.." columns)")
S.cam.dist = S.cam.dist / 6; S.sceneDirty = true; paint()

-- Shift+click after turning the view: line between the texels, over the edge
clean(); click({ -3.5, 8.5, 8 }); S.cam.yaw = 0.9; S.sceneDirty = true; paint()
click({ 8, 8.5, 3.5 }, { shiftKey = true })
check(count(RED) == 17 and inFace(right, RED) == 5, "Shift line across the edge: "..inFace(front, RED).."+"..inFace(right, RED))

-- shapes: thick, across the edge, Shift = square, filled, Esc
local function drag(a, b, extra, stop) local ax, ay = at(a); local bx, by = at(b); T.move(ev(ax, ay)); T.down(ev(ax, ay)); T.move(ev(bx, by, nil, extra)); if not stop then T.up(ev(bx, by, nil, extra)) end; paint() end
clean(); S.paintTool = "rect"; drag({ 3.5, 10.5, 8 }, { 8, 5.5, 4.5 })
check(count(RED) == 26 and inFace(right, RED) > 0, "rectangle around the edge: "..count(RED).." px")
clean(); drag({ -5.5, 10.5, 8 }, { -1.5, 9.5, 8 }, { shiftKey = true }); check(count(RED) == 16, "Shift = square ("..count(RED)..")")
clean(); S.shapeFilled = true; drag({ -5.5, 10.5, 8 }, { -1.5, 8.5, 8 }); check(count(RED) == 15, "filled rectangle ("..count(RED)..")"); S.shapeFilled = false
clean(); brush(2); S.paintTool = "line"; drag({ -5.5, 5.5, 8 }, { 0.5, 5.5, 8 }); check(count(RED) == 16, "line as thick as the brush ("..count(RED)..")"); brush(1)
clean(); S.paintTool = "ellipse"; drag({ -5.5, 5.5, 8 }, { 0.5, 11.5, 8 }, nil, true); T.key({ code = "Escape" }); paint(); check(count(RED) == 0 and not S.stroke, "Esc drops the stroke")

-- pixel-perfect pencil: a staircase loses its corners
clean(); S.paintTool = "draw"; S.pixelPerfect = true
do local x, y = at({ -5.5, 5.5, 8 }); T.move(ev(x, y)); T.down(ev(x, y))
  for i = 1, 5 do x, y = at({ -5.5 + i, 4.5 + i, 8 }); T.move(ev(x, y)); x, y = at({ -5.5 + i, 5.5 + i, 8 }); T.move(ev(x, y)) end
  T.up(ev(x, y)); paint() end
check(count(RED) == 6, "pixel-perfect diagonal: "..count(RED).." px instead of 11"); S.pixelPerfect = false

-- erase and blur stay clean
clean(); S.paintTool = "erase"; brush(3); click({ 0.5, 8.5, 8 }); check(inFace(front, 0) == 9, "erase 3x3")
clean(); S.paintTool = "blur"; click({ 0.5, 8.5, 8 }); check(count(px.rgba(180,170,150)) == 16*16*6, "blur of a flat color changes nothing"); brush(1)

-- mirror: both halves at once
clean(); S.paintTool = "draw"; S.mirror = true; click({ -5.5, 8.5, 8 }); check(inFace(front, RED) == 2, "mirror paints both sides"); 
brush(4); clean(); click({ 7.5, 8.5, 8 }); check(inFace(faceBy(-1,0,0), RED) == inFace(right, RED) and inFace(right, RED) > 0, "mirror over the edge"); brush(1); S.mirror = false

-- mask
clean(); T.setMode("edit"); T.setSelMode("face"); T.setSelFaces({ [right] = true }); T.setMode("paint"); paint()
key("KeyM"); check(S.paintMask, "M: mask on"); brush(4); click({ 7.5, 8.5, 8 })
check(inFace(front, RED) == 0 and inFace(right, RED) > 0, "only the selected face takes paint"); key("KeyM"); brush(1)

-- fill: selection only when it was clicked, flat surfaces as one, no leaks
clean(); S.paintTool = "fill"; click({ 0.5, 8.5, 8 }); check(inFace(front, RED) == 256 and inFace(right, RED) == 0, "fill takes the clicked face, not the selected one")
T.setMode("edit"); T.setSelFaces({})
M.loopCut(S.mesh, M.ekey(S.mesh.faces[front].v[1], S.mesh.faces[front].v[2]), function(f) return f.o == 1 end, 2); T.commit("Loop cut")
T.setMode("paint"); paint(); clean(); fg(BLUE); click({ 0.5, 8.5, 8 })
local blue = 0; for fi, f in ipairs(S.mesh.faces) do if M.faceNormal(S.mesh, f)[3] > 0.99 then blue = blue + inFace(fi, BLUE) end end
check(count(BLUE) == 256, "fill runs over loop cuts on a flat side ("..count(BLUE)..")")
S.paintTool = "draw"; clean(); fg(RED); for y = 0, 15 do click({ 0.5, y + 0.5, 8 }) end; S.paintTool = "fill"; fg(GREEN); click({ -5, 8.5, 8 })
check(count(GREEN) == 8 * 16, "a line stops the fill ("..count(GREEN)..")")

-- triangle faces: the fill does not leak through the space around them
T.setMode("object"); T.add("cone"); paint(); key("Home"); T.setMode("paint"); S.cam.yaw = 0; S.sceneDirty = true; paint()
local oi = #S.mesh.objects; local tri; for fi, f in ipairs(S.mesh.faces) do if f.o == oi and #f.v == 3 and M.faceNormal(S.mesh, f)[3] > 0.8 then tri = fi end end
local before = {}; local im0 = img(oi); for fi, f in ipairs(S.mesh.faces) do if f.o == oi and fi ~= tri then for k in pairs(T.X.faceCells(fi)) do before[k] = im0:getPixel(k % 65536, k // 65536) end end end
click(M.faceCenter(S.mesh, S.mesh.faces[tri])); local im1, leak = img(oi), 0
for k, c in pairs(before) do if im1:getPixel(k % 65536, k // 65536) ~= c then leak = leak + 1 end end
check(leak == 0 and inFace(tri, GREEN) > 40, "fill stays in its triangle")

-- speed of a stroke on a bigger model
T.setMode("object"); for i = 1, 8 do T.add("sphere") end; paint(); key("Home"); paint(); T.setMode("paint"); paint(); S.paintTool = "draw"; brush(5)
local x, y = at(M.faceCenter(S.mesh, S.mesh.faces[#S.mesh.faces])); T.move(ev(x, y)); T.down(ev(x, y))
local t0 = os.clock(); for i = 1, 40 do T.move(ev(x - i * 4, y + i % 7)) end; local dt = (os.clock() - t0) * 1000 / 40; T.up(ev(x, y))
print(string.format("  stroke step %.1f ms (%d faces)", dt, #S.mesh.faces)); check(dt < 12, "strokes stay quick")

-- UV editor: a piece dropped on another does not eat its pixels
T.setMode("object"); for i = 1, #S.mesh.objects do S.objSel[i] = true end; T.delete(); paint(); T.add("cube"); paint()
S.active = 1; clean(); T.setMode("uvedit"); paint()
app.transaction("paint", function() local im = img(1); for i, fi in ipairs({ 1, 2 }) do for _, r in ipairs(M.faceCover(S.mesh.faces[fi])) do T.X.fillRect(im, r, i == 1 and RED or BLUE) end end; T.X.setCelImage(layerOf(1), 1, im) end)
local a, b = M.uvRect(S.mesh.faces[1]), M.uvRect(S.mesh.faces[2]); S.uvSel = { [1] = true }
T.X.uvApply("move", b.x - a.x, b.y - a.y); check(count(BLUE) == 256 and count(RED) == 256, "dropping a piece on another keeps both paintings")
local r4 = M.uvRect(S.mesh.faces[2]); S.uvSel = { [2] = true }; for _ = 1, 4 do T.X.uvApply("rot") end; local r5 = M.uvRect(S.mesh.faces[2]); check(r4.x == r5.x and r4.y == r5.y, "four turns come back")

-- stacking
local m = M.new(); local o = M.addObject(m, "C"); M.addPrimitive(m, "cylinder", 16, o)
M.unwrap(m, 64, 64, 1, "new", { stack = true }); local r1 = M.uvRect(m.faces[1]); local same = true
for i = 2, 8 do local q = M.uvRect(m.faces[i]); if q.x ~= r1.x or q.y ~= r1.y then same = false end end
check(same, "stacked: the sides of a cylinder share one spot")
print("ALL DONE")
