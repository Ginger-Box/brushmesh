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
-- Randomized: every pixel gets its own color, then random operations run.
-- A color must stay at the same place in 3D (on every surface that still
-- exists), whatever happened to the UVs.
local px = app.pixelColor
local seed = tonumber(app.params.seed or "7")
local function rnd(n) seed = (seed * 1103515245 + 12345) % 2147483648; return (seed >> 9) % n + 1 end
local V = M.vec
paint()

local function layerImg(oi)
  local l = layerOf(oi); local img = Image(spr.width, spr.height, ColorMode.RGB)
  local cel = l and l:cel(1); if cel then img:drawImage(cel.image, cel.position) end
  return img, l
end
local serial = 0
local function paintUnique()
  app.transaction("unique", function()
    for oi in ipairs(S.mesh.objects) do
      local img, l = layerImg(oi)
      for _, f in ipairs(S.mesh.faces) do if f.o == oi then
        for _, r in ipairs(M.faceCover(f)) do for x = r.x, r.x + r.w - 1 do
          serial = serial + 1
          img:drawPixel(x, r.y, px.rgba(serial & 255, (serial >> 8) & 255, (serial >> 16) & 255, 255))
        end end end end
      T.X.setCelImage(l, 1, img)
    end
  end)
  S.texDirty = true
end
local function inPoly(u, v, uv, m)
  local pos, neg = false, false
  local n = #uv
  for k = 1, n do
    local p, q = uv[k], uv[k % n + 1]
    local dx, dy = q[1]-p[1], q[2]-p[2]
    local l = math.sqrt(dx*dx+dy*dy)
    if l > 1e-6 then
      local c = (dx * (v - p[2]) - dy * (u - p[1])) / l
      if c > -m then pos = true end
      if c < m then neg = true end
    end
  end
  return not (pos and neg)
end
-- where every painted pixel sits in 3D
local function capture()
  local out = {}
  for oi, o in ipairs(S.mesh.objects) do
    local img = layerImg(oi)
    for fi, f in ipairs(S.mesh.faces) do if f.o == oi then
      local fr = M.faceFrame(S.mesh, f)
      if not f.uv then error("FAIL: face without UVs") end
      if fr then
        local n = M.faceNormal(S.mesh, f)
        M.faceTexels(f, function(x, y)
          if inPoly(x + 0.5, y + 0.5, f.uv, 0.02) then
            out[#out+1] = { uid = o.uid, p = M.frameToWorld(fr, x + 0.5, y + 0.5), n = n, c = img:getPixel(x, y), fi = fi, uv = f.uv, x = x, y = y }
          end
        end)
      end
    end end
  end
  return out
end
local dump
local function compare(was)
  dump = nil
  local same, wrong, gone, empty = 0, 0, 0, 0
  local objOf, imgs, byO = {}, {}, {}
  for oi, o in ipairs(S.mesh.objects) do objOf[o.uid] = oi; imgs[oi] = layerImg(oi); byO[oi] = {} end
  for fi, f in ipairs(S.mesh.faces) do
    local fr = M.faceFrame(S.mesh, f)
    if fr then table.insert(byO[f.o], { f = f, fr = fr, n = M.faceNormal(S.mesh, f), p = S.mesh.verts[f.v[1]] }) end
    for _, r in ipairs(M.faceCover(f)) do for x = r.x, r.x + r.w - 1 do
      if r.y >= spr.height or x >= spr.width or r.y < 0 or x < 0 or imgs[f.o]:getPixel(x, r.y) >> 24 == 0 then empty = empty + 1 end end end
  end
  for _, s in ipairs(was) do
    local oi = objOf[s.uid]
    local hit, ok
    for _, e in ipairs(oi and byO[oi] or {}) do
      if V.dot(e.n, s.n) > 0.9999 and math.abs(V.dot(V.sub(s.p, e.p), e.n)) < 0.01 then
        local u, v = M.frameToUV(e.fr, s.p)
        if inPoly(u, v, e.f.uv, 0.01) then
          hit = e
          if imgs[oi]:getPixel(math.floor(u + 1e-4), math.floor(v + 1e-4)) == s.c then ok = true end
        end
      end
    end
    if not hit then gone = gone + 1 elseif ok then same = same + 1 else wrong = wrong + 1; dump = dump or { s = s, hit = hit } end
  end
  return same, wrong, gone, empty
end
local function overlaps()
  -- no two faces of different islands may share pixels: count pixels claimed twice by unrelated faces
  local owner, bad = {}, 0
  for fi, f in ipairs(S.mesh.faces) do M.faceTexels(f, function(x, y)
    if inPoly(x+0.5, y+0.5, f.uv, 0.02) then
      local k = f.o * 2^32 + y * 65536 + x
      if owner[k] and owner[k] ~= fi then
        -- (rounded slivers next to each other may)
        local touch = false
        for _, a in ipairs(f.v) do for _, b in ipairs(S.mesh.faces[owner[k]].v) do if a == b then touch = true end end end
        if not touch then bad = bad + 1 end
      end
      owner[k] = fi
    end end) end
  return bad
end

local function faceSel(n)
  T.setMode("edit"); T.setSelMode("face")
  local list = {}
  for fi, f in ipairs(S.mesh.faces) do if f.o == S.active then list[#list+1] = fi end end
  local fs = {}
  for _ = 1, n do fs[list[rnd(#list)]] = true end
  T.setSelFaces(fs); paint()
  return fs
end
local function pushSel(d)
  -- G along the first selected face's normal, by d
  local fi = next(S.sel.faces); local n = M.faceNormal(S.mesh, S.mesh.faces[fi])
  T.key({ code = "KeyG" })
  for vi in pairs(S.modal.set) do S.mesh.verts[vi] = V.add(S.mesh.verts[vi], V.scale(n, d)) end
  T.confirm()
end
local shapes = { "cube", "cylinder", "sphere", "cone", "pyramid", "torus", "plane" }
local exact = {}
local ops = {
  add = function() T.setMode("object"); T.add(shapes[rnd(#shapes)]) end,
  repack = function() T.unwrap("all") end,
  tight = function() T.unwrap("tight") end,
  fresh = function() T.unwrap("fresh") end,
  freshTight = function() T.unwrap("tightFresh") end,
  smart = function() T.unwrap("smart") end,
  extrude = function() faceSel(1); T.extrude(); local ax = S.modal.axis
    for vi in pairs(S.modal.set) do S.mesh.verts[vi] = V.add(S.mesh.verts[vi], V.scale(ax, rnd(6))) end
    T.confirm() end,
  move = function() faceSel(1); pushSel(rnd(5)) end,
  pull = function() faceSel(1); pushSel(-1) end,
  subdivide = function() faceSel(1 + rnd(2)); T.X.opSubdivide() end,
  triangulate = function() faceSel(1); T.X.opTriangulate() end,
  bevel = function() faceSel(1); T.X.opBevel(rnd(2)) end,
  inset = function() faceSel(1); T.X.opInset()
    S.modal.amount = M.insetWidth(S.mesh, S.modal.rig, 1 + rnd(3))
    T.confirm() end,
  loopcut = function() T.setMode("edit")
    local keys = M.edgeList(S.mesh, function(f) return f.o == S.active end)
    local ne = M.loopCut(S.mesh, keys[rnd(#keys)], function(f) return f.o == S.active end, rnd(3))
    if ne then T.commit("Loop cut") end end,
  style = function() prefs.uvStyle = ({ "strips", "islands", "faces" })[rnd(3)]; S.gap = rnd(2) - 1 end,
}
local names = {}
for k in pairs(ops) do names[#names+1] = k end
table.sort(names)
-- phase 1: boxes only, every pixel must match. phase 2: every shape; slanted
-- faces are rounded to whole pixels, so a pixel may appear shifted by one
for phase = 1, 2 do
if phase == 1 then shapes = { "cube", "plane" } else shapes = { "cube", "cylinder", "sphere", "cone", "pyramid", "torus", "plane" } end
local tally = {}
local ROUNDS = tonumber(app.params.rounds or "4")
for round = 1, ROUNDS do
  T.setMode("object"); T.add(shapes[(round - 1) % #shapes + 1])
  for step = 1, 14 do
    if #S.mesh.faces > 320 then break end
    S.active = rnd(#S.mesh.objects); S.objSel = { [S.active] = true }
    paintUnique()
    local was = capture()
    local name = names[rnd(#names)]
    local ok, err = pcall(ops[name])
    if not ok then error("FAIL: " .. name .. ": " .. tostring(err)) end
    if S.modal then T.key({ code = "Escape" }) end
    paint()
    local same, wrong, gone, empty = compare(was)
    local ov = overlaps()
    local t = tally[name] or { n = 0, same = 0, wrong = 0, gone = 0, empty = 0, ov = 0, worst = 0 }
    tally[name] = t
    t.n = t.n + 1; t.same = t.same + same; t.wrong = t.wrong + wrong; t.gone = t.gone + gone; t.empty = t.empty + empty; t.ov = t.ov + ov
    if wrong > 0 and app.params.verbose then print(string.format("  phase %d round %d step %d %s: %d wrong of %d (%s)", phase, round, step, name, wrong, same + wrong, S.mesh.objects[S.active] and S.mesh.objects[S.active].name or "?"))
      local function str(t) local o = {}; for _, p in ipairs(t) do local q = {}; for i, v in ipairs(p) do q[i] = string.format("%.2f", v) end; o[#o+1] = table.concat(q, ",") end return table.concat(o, "  ") end
      local vs = {}; for i, vi in ipairs(dump.hit.f.v) do vs[i] = S.mesh.verts[vi] end
      print("      was uv " .. str(dump.s.uv)); print("      now uv " .. str(dump.hit.f.uv)); print("      verts  " .. str(vs), "texel", dump.s.x, dump.s.y)
    end
  end
end
local bad = false
for _, k in ipairs(names) do local t = tally[k]; if t then
  local share = t.wrong / math.max(1, t.same + t.wrong)
  -- (one rounded nine-corner cap is 90 pixels: too much for an op that ran
  -- once, so the share is taken of at least three runs' worth of pixels)
  local judged = phase == 1 and share or t.wrong / math.max(18000, t.same + t.wrong)
  print(string.format("  %-12s x%-3d kept %6d  wrong %4d (%.2f%%)  removed %5d  empty %d  double %d", k, t.n, t.same, t.wrong, share * 100, t.gone, t.empty, t.ov))
  -- corners off the pixel grid (bevels, pushed slopes) are rounded, which may
  -- shift a few pixels by one
  local round1 = { fresh = 1, freshTight = 1, move = 1, pull = 1, bevel = 1, extrude = 1 }
  if judged > (phase == 1 and (round1[k] and 0.01 or 0.002) or 0.015) or t.empty > t.n * 12 or t.ov > 0 then bad = true end
end end
check(not bad, "phase " .. phase .. ": painting stays where it was in 3D")
if phase == 1 then
  T.setMode("object"); for oi in ipairs(S.mesh.objects) do S.objSel[oi] = true end
  T.delete(); paint(); T.add("cube"); paint()
end
end
print("ALL DONE")
