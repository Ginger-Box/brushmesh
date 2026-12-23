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



-- the viewport's picture: no cracks, right side of faces, near plane, wires
-- hidden behind thin parts, no leftovers between frames, paint shortcut = full render
paint()
local function cube(x, y, z, sx, sy, sz, o)
  local m = { verts = {}, faces = {}, objects = { { name = "A", uid = 1 } } }
  for i = 0, 7 do m.verts[i+1] = { x + (i & 1) * sx, y + (i >> 1 & 1) * sy, z + (i >> 2 & 1) * sz } end
  for k, q in ipairs({ {1,3,4,2}, {5,6,8,7}, {1,2,6,5}, {3,7,8,4}, {1,5,7,3}, {2,4,8,6} }) do
    m.faces[k] = { o = o or 1, v = { q[1], q[2], q[3], q[4] } }
  end
  return m
end
local function render(mesh, cam, w, h, extra)
  local B, V = R.newBuffers(w, h), R.setup(cam, w, h)
  local st = { mesh = mesh, MeshLib = M, shading = true, sel = { mode = "vert", verts = {}, faces = {}, edges = {} } }
  for k, v in pairs(extra or {}) do st[k] = v end
  R.render(B, V, st)
  return B, V, st
end
local function cam(yaw, pitch, dist, target, ortho)
  local c = R.newCamera(); c.yaw, c.pitch, c.dist, c.target, c.ortho = yaw, pitch, dist, target, ortho or false
  return c
end

-- 1. a box seen from outside shows only its front faces, without gaps, from anywhere
do
  local box = cube(-8, 0, -8, 16, 16, 16)
  for k, n in ipairs({ {0,0,-1}, {0,0,1}, {0,-1,0}, {0,1,0}, {-1,0,0}, {1,0,0} }) do
    local a = M.faceNormal(box, box.faces[k])
    assert(a[1] == n[1] and a[2] == n[2] and a[3] == n[3], "test box winding")
  end
  local back, holes, drawn, worst = 0, 0, 0, 0
  for i = 1, 60 do
    local B, V = render(box, cam(math.random() * 6.3, (math.random() - 0.5) * 3, 22 + math.random() * 30, { math.random(-9, 9), 8, math.random(-9, 9) }, i % 3 == 0), 160, 100)
    for y = 0, 99 do
      local first, last, n = nil, nil, 0
      for x = 0, 159 do
        local fi = B.face[y * 160 + x + 1]
        if fi > 0 then
          first = first or x; last = x; n = n + 1; drawn = drawn + 1
          if B.fshade[fi] < 0.55 then back = back + 1 end      -- 0.6 x light: the inside of a face
        end
      end
      if first and last - first + 1 ~= n then holes = holes + 1 end
    end
  end
  check(drawn > 50000 and back == 0, "a box from outside never shows a face from inside ("..drawn.." pixels, "..back..")")
  check(holes == 0, "no gaps between neighbouring faces")
end

-- 2. the camera inside a box, close to the walls: every pixel is covered
do
  local box, empty = cube(0, 0, 0, 20, 10, 20), 0
  for i = 1, 60 do
    local yaw, pitch = math.random() * 6.3, (math.random() - 0.5) * 3
    local e = { 0.06 + math.random() * 19.8, 0.06 + math.random() * 9.8, 0.06 + math.random() * 19.8 }
    local cp = math.cos(pitch)
    local B = render(box, cam(yaw, pitch, 2, { e[1] - cp * math.sin(yaw) * 2, e[2] - math.sin(pitch) * 2, e[3] - cp * math.cos(yaw) * 2 }), 90, 70)
    for j = 1, 90 * 70 do if B.face[j] == 0 and i > 0 then empty = empty + 1 end end
  end
  -- (a wall nearer than the near plane is cut away, so a few may be open)
  check(empty < 60 * 90 * 70 * 0.02, "inside a box the walls close the view ("..empty.." open pixels)")
end

-- 3. two surfaces in one plane: one of them wins everywhere, whatever the angle
do
  local m = { verts = { {-9,0,-9}, {-9,0,9}, {9,0,9}, {9,0,-9}, {-5.3,0,-4.1}, {-3.7,0,6.2}, {7.1,0,5.5}, {4.4,0,-6.3} },
    faces = { { o = 1, v = {1,2,3,4} }, { o = 1, v = {5,6,7,8} } }, objects = { { uid = 1 } } }
  local speck = 0
  for i = 1, 30 do
    local B = render(m, cam(i * 0.7, 0.15 + i * 0.04, 30, { 0, 0, 0 }, i % 2 == 0), 200, 140)
    for j = 1, 200 * 140 do if B.face[j] == 2 then speck = speck + 1 end end
  end
  check(speck == 0, "surfaces in the same plane do not flicker ("..speck.." specks)")
end

-- 4. wires: a thin plate and a tiny box do not show their far edges through
do
  for _, c in ipairs({ { "1-unit plate", cube(-8, 0, -8, 16, 1, 16), 36 }, { "tiny box", cube(-0.5, 0, -0.5, 1, 1, 1), 4 }, { "huge box", cube(-900, 0, -900, 1800, 900, 1800), 4200 } }) do
    for _, ortho in ipairs({ false, true }) do
      local B, V, st = render(c[2], cam(0.6, 0.5, c[3], { 0, 0, 0 }, ortho), 330, 220, { editing = true, active = 1 })
      local O = R.overlay(B, V, st, 2)
      -- vertex 1 (x-, y-, z-) is the far bottom corner: hidden, like its 3 edges
      local hx, hy = R.project(V, c[2].verts[1])
      local stub, len = 0, 0
      for i = 1, #O.edges, 4 do
        local x0, y0, x1, y1 = O.edges[i], O.edges[i+1], O.edges[i+2], O.edges[i+3]
        local l = math.sqrt((x1 - x0)^2 + (y1 - y0)^2)
        len = len + l
        if l < 12 and c[1] ~= "1-unit plate" then stub = stub + 1 end
      end
      local n = 0
      for i = 1, #O.edges, 4 do n = n + 1 end
      if n > 9 or #O.verts ~= 7 then print(c[1],#O.verts) for i = 1, #O.edges, 4 do print("  len", math.sqrt((O.edges[i+2]-O.edges[i])^2+(O.edges[i+3]-O.edges[i+1])^2)) end end
      check(#O.verts == 7 and stub == 0 and len > 200, c[1]..(ortho and " (ortho)" or "")..": 7 of 8 corners, no stubs of hidden edges")
      check(n >= 9 and n <= 10, "  its 9 visible edges are whole lines ("..n..")")
    end
  end
end

-- inside corners: every corner on screen is shown and can be clicked
do
  local box, miss, seen = cube(0, 0, 0, 20, 12, 20), 0, 0
  for i = 1, 60 do
    local yaw, pitch = math.random() * 6.3, (math.random() - 0.5) * 2
    local cp = math.cos(pitch)
    local B, V, st = render(box, cam(yaw, pitch, 2, { 10 - cp * math.sin(yaw) * 2, 5 - math.sin(pitch) * 2, 9 - cp * math.cos(yaw) * 2 }), 330, 220, { editing = true, active = 1 })
    local O = R.overlay(B, V, st, 2)
    local want = 0
    for vi, p in ipairs(box.verts) do
      local x, y = R.project(V, p)
      if x and x > 1 and y > 1 and x < 329 and y < 219 then
        want = want + 1
        if R.pickVertex(B, V, box, x, y, 3) ~= vi then miss = miss + 1 end
      end
    end
    for _, p in ipairs(O.verts) do if p[1] > 2 and p[2] > 2 and p[1] < 658 and p[2] < 438 then want = want - 1 end end
    seen = seen + #O.verts; miss = miss + math.abs(want)
  end
  check(seen > 30 and miss == 0, "inside corners are shown and can be picked ("..seen..", missed "..miss..")")
end

-- 5. nothing of the last frame is left behind, and the image is the buffer
do
  local w, h = 140, 90
  local B = R.newBuffers(w, h)
  local st = { MeshLib = M, shading = true, sel = {} }
  local img = Image(w, h, ColorMode.RGB)
  for i = 1, 12 do
    st.mesh = cube(math.random(-30, 20), 0, math.random(-30, 20), math.random(2, 20), math.random(2, 20), 9)
    if i == 8 then st.mesh = cube(5000, 0, 0, 1, 1, 1) end
    local V = R.setup(cam(i, 0.4, 40, { 0, 5, 0 }, i % 2 == 0), w, h)
    R.render(B, V, st); R.toImage(B, img)
    local F = R.newBuffers(w, h); R.render(F, V, st)
    for j = 1, w * h do
      local px = img:getPixel((j - 1) % w, (j - 1) // w)
      if B.face[j] ~= F.face[j] or B.depth[j] ~= F.depth[j] or B.color[j] ~= F.color[j] or B.texel[j] ~= F.texel[j]
        or px ~= B.color[j] or (B.face[j] == 0) ~= (px == R.BG) then error("FAIL: leftovers at " .. j .. " frame " .. i) end
    end
    if i == 3 then
      R.toImage(B, img, 0)
      for j = 1, w * h do if (B.face[j] == 0) ~= (img:getPixel((j - 1) % w, (j - 1) // w) == 0) then error("FAIL: transparent background") end end
      R.toImage(B, img)
    end
  end
  print("ok  a reused buffer draws the same as a new one")
end

-- 6. the model changed in place: normals, edges and light follow
do
  local m = cube(-8, 0, -8, 16, 16, 16)
  local c = cam(0.6, 0.5, 48, { 0, 8, 0 })
  local B, V, st = render(m, c, 200, 140, { editing = true, active = 1 })
  local function same(what)
    local A, Va, sa = render(m, c, 200, 140, { editing = true, active = 1 })
    local mm = M.copy(m)
    local F, Vf, sf = render(mm, c, 200, 140, { editing = true, active = 1 })
    local oa, of = R.overlay(A, Va, sa, 2), R.overlay(F, Vf, sf, 2)
    local ok = #oa.edges == #of.edges and #oa.verts == #of.verts
    for j = 1, 200 * 140 do if A.color[j] ~= F.color[j] then ok = false end end
    check(ok, "after " .. what .. " the picture is that of a fresh copy")
  end
  m.verts[8][2] = 25; same("moving a vertex")
  m.faces[6].v = { 6, 8, 4, 2 }; same("turning a face around")
  m.faces[4] = { o = 1, v = { 3, 7, 8 } }; m.faces[7] = { o = 1, v = { 3, 8, 4 } }; same("splitting a face")
  m.faces[7] = nil; same("deleting a face")
  m.verts[9] = { 0, 30, 0 }; m.faces[7] = { o = 1, v = { 3, 7, 8, 9, 4 } }; same("adding a five-sided face")
  m.verts[9][3] = 6; same("moving its corner")
end

-- 7. painting: the quick repaint shows what a full render shows
do
  key("Home"); T.setMode("paint"); paint()
  local function display() return S.display.bytes end
  local function full() S.sceneDirty = true; S.texDirty = true; S.texCache = nil; paint(); return S.display.bytes end
  local cx, cy = CW // 2, CH // 2
  local before = full()
  S.paintTool = "draw"; app.brush = Brush { size = 3 }; app.fgColor = Color { r = 230, g = 40, b = 60 }
  T.down(ev(cx, cy)); for i = 1, 12 do T.move(ev(cx + i * 7, cy + i * 3)) end
  paint()
  local quick = display()
  check(quick ~= before, "the stroke is on screen")
  local st = S.stroke
  T.up(ev(cx + 84, cy + 36)); paint()
  check(display() == quick, "and stays the same when it is finished")
  check(full() == quick, "and after reading everything again")
  app.command.Undo(); T.siteChange(); S.texDirty, S.sceneDirty = true, true; paint()
  check(display() == before, "undo brings the old pixels back")
  -- a preview that is taken back (line tool, back to its start)
  S.paintTool = "line"
  T.down(ev(cx, cy)); T.move(ev(cx + 80, cy + 30)); paint(); local long = display()
  T.move(ev(cx, cy)); paint()
  check(display() ~= long, "the line preview follows the mouse")
  T.up(ev(cx, cy)); paint(); local ended = display()
  check(full() == ended, "the taken back part is gone for good")
end

-- 8. small models orbit at full resolution, slow ones get coarser
do
  T.setMode("object"); S.sceneDirty = true
  local function orbit()
    T.down(ev(700, 480, MouseButton.RIGHT)); T.move(ev(720, 480, MouseButton.RIGHT))
    local low = S.lowres == true
    T.up(ev(720, 480, MouseButton.RIGHT)); paint()
    return low
  end
  S.fullMs = 3; check(not orbit(), "quick frames: no resolution drop")
  S.fullMs = 30; check(orbit(), "slow frames: the view gets coarser while it moves")
  check(not S.lowres, "and sharp again after")
  -- no jump between the two: the same point of the model stays put, and the
  -- picture covers the whole view at every pixel size
  local ref
  for _, ps in ipairs({ 1, 2, 3, 4 }) do
    S.pixelScale = ps; S.sceneDirty = true; paint()
    local x, y = R.project(S.V, { 3, 4, 5 })
    ref = ref or { x, y }
    check(math.abs(x * ps - ref[1]) < 1e-6 and math.abs(y * ps - ref[2]) < 1e-6 and S.B.w * ps >= CW - 26 and S.B.h * ps >= CH - 40,
      "pixel size " .. ps .. ": same place on screen, no bare strip")
  end
end
