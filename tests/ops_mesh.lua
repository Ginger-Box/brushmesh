-- exact results of the modeling operations on known shapes
local HERE = app.params.test:match("^(.*)[/\\]")
local M = dofile(app.params.src .. "/mesh.lua")
local C = dofile(HERE .. "/lib_meshcheck.lua")(M)
local cnt, closed, volume = C.cnt, C.closed, C.volume
local function check(c, m) if not c then error("FAIL: " .. m, 2) end print("ok  " .. m) end
local function near(a, b, e) return math.abs(a - b) < (e or 1e-6) end
local function prim(kind, p, uv) local m = M.new(); M.addObject(m, "A"); M.addPrimitive(m, kind, 16, 1, nil, p); if uv then assert(M.unwrap(m, 256, 256, 1, "smart")) end return m end
local function cube(uv) return prim("cube", { w = 16, h = 16, d = 16 }, uv) end
local function edges(m, fn) local s = {} for _, k in ipairs(M.edgeList(m)) do local a, b = M.edgeVerts(k); if fn(m.verts[a], m.verts[b]) then s[k] = true end end return s end
local function faces(m, fn) local s = {} for fi, f in ipairs(m.faces) do if fn(M.faceNormal(m, f), M.faceCenter(m, f)) then s[fi] = true end end return s end
local function sound(m, what, isClosed) local p = C.problem(m, true); check(not p, what .. ": sound " .. tostring(p or "")); if isClosed ~= false then local ok, why = closed(m); check(ok and volume(m) > 0, what .. ": closed, outward " .. tostring(why or "")) end end
local function intUV(m) for fi, f in ipairs(m.faces) do if f.uv and M.isForeignUV(f) then return false, fi end end return true end
local m
-- the painting must not move: a texel's place in space is the same before and after
local function paintStays(a, b, tol)
  local worst = 0
  for _, f in ipairs(b.faces) do if f.uv then
    local u, v, p = 0, 0, M.faceCenter(b, f)
    for _, q in ipairs(f.uv) do u = u + q[1] / #f.uv; v = v + q[2] / #f.uv end
    local best = math.huge
    for _, g in ipairs(a.faces) do local r = g.uv and M.uvRect(g)
      if r and u >= r.x and v >= r.y and u <= r.x + r.w and v <= r.y + r.h then
        best = math.min(best, M.vec.len(M.vec.sub(M.frameToWorld(M.faceFrame(a, g), u, v), p))) end end
    worst = math.max(worst, best)
  end end
  return worst < (tol or 1e-6), worst
end

local function one(t) return (next(t)) end
for _, k in ipairs({ "cube", "cylinder", "sphere", "cone", "pyramid", "torus", "lathe" }) do
  for _, ends in ipairs({ 3, 4 }) do
    local p = M.primDefaults(k, 16)
    for _, sp in ipairs(M.PRIM_PARAMS[k]) do p[sp[1]] = ends == 3 and sp[3] or math.min(sp[4], 24) end
    if k == "torus" then p.R, p.tube = 24, ends == 3 and 1 or 8 end
    sound(prim(k, p), k .. " settings " .. (ends == 3 and "min" or "max"))
  end
end

m = prim("lathe", { seg = 8, wpct = 100, hpct = 100, profile = { { 5, 0 }, { 8, 0 }, { 8, 3 }, { 5, 3 }, { 5, 0 } } }); sound(m, "lathe: a closed outline is a ring"); check(#m.faces == 32, "ring: no caps")
check(#M.addPrimitive(M.new(), "lathe", 16, 1, nil, { seg = 8, profile = { { 0, 0 }, { 0, 5 } } }) == 0, "lathe: a line on the axis makes nothing")
-- extrude: one face, a region with an inner vertex, everything
m = cube(true)
local ns, d = M.extrude(m, { faces = faces(m, function(n) return n[2] > 0.9 end) })
for vi in pairs(M.selectedVerts(m, { mode = "face", faces = ns })) do m.verts[vi][2] = m.verts[vi][2] + 4 end
sound(m, "extrude top"); check(near(volume(m), 16 * 16 * 20) and d[2] == 1, "extrude volume")
m = cube(); local all = {}; for i = 1, #m.faces do all[i] = true end
M.subdivide(m, all); M.extrude(m, { faces = faces(m, function(n) return n[2] > 0.9 end) })
check(not C.problem(m), "extrude a 2x2 region leaves no loose vertex")
m = cube(); all = {}; for i = 1, 6 do all[i] = true end
local _, dd = M.extrude(m, { faces = all }); check(#m.verts == 8 and dd == nil, "extrude everything: no spare vertices, no direction")

-- merge
m = cube(true); local top = {}; for i, v in ipairs(m.verts) do if v[2] > 15 then top[i] = true end end
M.merge(m, top); sound(m, "merge top"); check(#m.faces == 5 and near(volume(m), 16 * 16 * 16 / 3), "merge top: a pyramid")
m = cube(); local f5 = m.faces[5].v; M.merge(m, { [f5[1]] = true, [f5[3]] = true })
check(not C.problem(m) and closed(m), "merge two opposite corners: still closed")

-- make face: fills the hole with the right winding from any side; no doubles
m = cube(); local hole = m.faces[3].v; local keep = {}; for _, vi in ipairs(hole) do keep[vi] = true end
check(not M.makeFace(m, keep, { 0, 0, 1 }, 1), "make face: refuses a face that is there")
table.remove(m.faces, 3)
check(M.makeFace(m, keep, { 1, 0, 0 }, 1) and closed(m), "make face: closes the hole seen from outside")
table.remove(m.faces); check(M.makeFace(m, keep, { -1, 0, 0 }, 1) and closed(m), "make face: and seen from inside")
m = M.new(); M.addObject(m, "L"); m.verts = { { 0, 0, 0 }, { 8, 0, 0 }, { 8, 8, 0 }, { 4, 8, 0 }, { 4, 4, 0 }, { 0, 4, 0 } }
local tri = {}; for i = 1, 6 do m.verts[i + 6] = { m.verts[i][1], m.verts[i][2], -4 }; m.faces[i] = { v = { i % 6 + 1, i, i + 6, i % 6 + 7 }, o = 1 } end
local set = {}; for i = 1, 6 do set[i] = true end
check(M.makeFace(m, set, { 0, 0, 1 }, 1), "make face: L shape")
local area = 0; local lf = m.faces[#m.faces]; for k = 2, #lf.v - 1 do local t = M.vec.cross(M.vec.sub(m.verts[lf.v[k]], m.verts[lf.v[1]]), M.vec.sub(m.verts[lf.v[k + 1]], m.verts[lf.v[1]])); area = area + M.vec.len(t) / 2 end
check(near(area, 48), "make face: concave outline follows the open edges and draws right, area " .. area)
local lt = M.triangulate(m, { [#m.faces] = true }); area = 0
for fi in pairs(lt) do local f = m.faces[fi]; local t = M.vec.cross(M.vec.sub(m.verts[f.v[2]], m.verts[f.v[1]]), M.vec.sub(m.verts[f.v[3]], m.verts[f.v[1]])); area = area + M.vec.len(t) / 2 end
check(cnt(lt) == 4 and near(area, 48), "triangulate concave: 4 triangles, area " .. area)

-- inset: exact pixels, painting stays
m = cube(true); local b4 = M.copy(m)
local inner, rig = M.inset(m, { [1] = true, [5] = true }); check(M.insetWidth(m, rig, 3) == 3, "inset 3")
sound(m, "inset"); check(intUV(m), "inset: whole texels"); check(paintStays(b4, m), "inset: painting stays")
local mn, mx = M.bounds(m, M.selectedVerts(m, { mode = "face", faces = { [1] = true } })); check(near(mx[1] - mn[1], 10), "inset 3 px on both sides: 16 -> 10")
check(near(M.insetWidth(m, rig, 99), 7.2), "inset stops before it collapses"); sound(m, "inset limit")

-- bevel
local function bev(name, mm, es, w, segs, nf)
  local before = M.copy(mm)
  local added, used = M.bevel(mm, es, w, nil, segs)
  check(added, name .. ": bevelled " .. tostring(used)); sound(mm, name)
  check(volume(mm) <= volume(before) + 1e-6, name .. ": only takes away")
  if nf then check(#mm.faces == nf, name .. ": faces " .. #mm.faces) end
  return before, used
end
local function rim(y) return function(p, q) return near(p[2], y) and near(q[2], y) end end
for segs = 1, 4 do
  local s = " x" .. segs
  m = cube(true); local before = bev("cube, all edges" .. s, m, edges(m, function() return true end), 2, segs)
  check(intUV(m) and paintStays(before, m), "cube, all edges" .. s .. ": painting stays on whole texels")
  m = cube(true); bev("cube, one edge" .. s, m, { [M.edgeList(m)[1]] = true }, 3, segs, 6 + segs)
  m = cube(true); bev("cube, three edges of a corner" .. s, m, edges(m, function(p, q) return (p[1] > 7 and p[2] > 15 and p[3] > 7) or (q[1] > 7 and q[2] > 15 and q[3] > 7) end), 3, segs)
  m = prim("cylinder", { r = 8, h = 16, seg = 8 }, true); bev("cylinder rim" .. s, m, edges(m, rim(16)), 2, segs, 10 + 8 * segs)
  m = prim("cylinder", { r = 8, h = 16, seg = 8 }, true); local part = {}; for i, k in ipairs((function() local l = {} for k in pairs(edges(m, rim(16))) do l[#l+1] = k end table.sort(l) return l end)()) do if i <= 3 then part[k] = true end end
  bev("cylinder, part of the rim" .. s, m, part, 2, segs)
  m = prim("cylinder", { r = 8, h = 16, seg = 8 }); bev("cylinder, all" .. s, m, edges(m, function() return true end), 1, segs)
  m = prim("cone", { r = 8, h = 16, seg = 8 }); bev("cone base" .. s, m, edges(m, rim(0)), 1, segs, 9 + 8 * segs)
  m = prim("cone", { r = 8, h = 16, seg = 6 }); bev("cone, all" .. s, m, edges(m, function() return true end), 1, segs)
  m = prim("sphere", { r = 8, seg = 8, rings = 6 }); local l = edges(m, rim(8)); bev("sphere equator" .. s, m, l, 1, segs, 48 + 8 * segs)
  m = prim("sphere", { r = 8, seg = 8, rings = 6 }); bev("sphere, one edge" .. s, m, { [one(edges(m, rim(8)))] = true }, 1, segs)
  m = prim("sphere", { r = 8, seg = 8, rings = 6 }); bev("sphere, all" .. s, m, edges(m, function() return true end), 0.5, segs)
  m = cube(); local nn = M.extrude(m, { faces = { [5] = true } }); for vi in pairs(M.selectedVerts(m, { mode = "face", faces = nn })) do m.verts[vi][2] = 24 end
  bev("extruded cube, middle loop" .. s, m, edges(m, rim(16)), 2, segs)
  bev("bevel again" .. s, m, edges(m, rim(24)), 2, segs)
  -- an L profile: the inner corner is concave
  m = cube(); M.loopCut(m, one(edges(m, function(p, q) return not near(p[1], q[1]) end)), nil, 1, 0.5)
  nn = M.extrude(m, { faces = faces(m, function(n, c) return n[2] > 0.9 and c[1] > 0 end) }); for vi in pairs(M.selectedVerts(m, { mode = "face", faces = nn })) do m.verts[vi][2] = 24 end
  local concave = edges(m, function(p, q) return near(p[1], 0) and near(q[1], 0) and near(p[2], 16) and near(q[2], 16) end)
  check(cnt(concave) == 1, "L shape: one inner edge"); local v0 = volume(m); local a = M.bevel(m, concave, 2, nil, segs); sound(m, "L shape, inner edge" .. s); check(a and volume(m) > v0, "L shape, inner edge fills" .. s)
  -- grid: an edge in the middle of a flat side (4 edges at both ends)
  m = cube(true); all = {}; for i = 1, 6 do all[i] = true end; M.subdivide(m, all); before = M.copy(m); all = {}; for i = 1, #m.faces do all[i] = true end; M.subdivide(m, all)
  local mid = edges(m, function(p, q) return near(p[2], 16) and near(q[2], 16) and near(p[1], 0) and near(q[1], 0) and math.abs(p[3] + q[3]) < 5 end)
  local v1 = volume(m); check(M.bevel(m, mid, 1, nil, segs), "grid edge" .. s); sound(m, "grid edge" .. s); check(near(volume(m), v1), "grid edge" .. s .. ": flat stays flat")
  -- next to an open border
  m = prim("plane", { w = 16, d = 16 }, true); M.loopCut(m, M.edgeList(m)[1]); mid = edges(m, function(p, q) local x = near(p[1], 0) and near(q[1], 0); local z = near(p[3], 0) and near(q[3], 0); return x or z end)
  check(M.bevel(m, mid, 2, nil, segs), "plane, middle edge" .. s); sound(m, "plane, middle edge" .. s, false)
  mn, mx = M.bounds(m); check(near(mx[1] - mn[1], 16) and near(mx[3] - mn[3], 16), "plane keeps its outline" .. s)
end
m = cube(true); local _, used = bev("huge width", m, edges(m, function() return true end), 50); check(used == 7.5, "huge width stops at 7.5, got " .. used)
m = prim("cylinder", { r = 8, h = 16, seg = 8 }); M.bevel(m, edges(m, rim(16)), 2); -- the strip is as wide on the cap as on the side
local r2 = 0; for _, v in ipairs(m.verts) do if near(v[2], 16) then r2 = math.max(r2, math.sqrt(v[1] ^ 2 + v[3] ^ 2)) end end
check(near(8 * math.cos(math.pi / 8) - r2 * math.cos(math.pi / 8), 2), "cylinder cap: 2 px in from the side")

-- loops
m = prim("cylinder", { r = 8, h = 16, seg = 8 }); check(cnt(M.edgeLoop(m, one(edges(m, rim(16))))) == 8, "loop: rim of a cylinder")
m = prim("sphere", { r = 8, seg = 8, rings = 6 }); check(cnt(M.edgeLoop(m, one(edges(m, rim(8))))) == 8, "loop: equator")
m = cube(); table.remove(m.faces, 5); check(cnt(M.edgeLoop(m, one(edges(m, rim(16))))) == 4, "loop: open border")
m = cube(); check(cnt(M.edgeRing(m, one(edges(m, function(p, q) return not near(p[2], q[2]) end)))) == 4, "ring: 4 side edges")
-- a ring that crosses itself still leaves a closed mesh
m = cube(); M.subdivide(m, { [1] = true }); for _, k in ipairs(M.edgeList(m)) do local c = M.copy(m); if M.loopCut(c, k, nil, 2) then local ok, why = closed(c); if not ok then error("FAIL loop cut " .. tostring(why)) end end end
check(true, "loop cut next to a subdivided face: closed")

-- symmetrize
m = prim("cube", { w = 16, h = 16, d = 16 }, true); for _, v in ipairs(m.verts) do v[1] = v[1] + 3 end
check(M.symmetrize(m, 1, 1) == 5, "symmetrize an uneven cube"); sound(m, "symmetrize"); mn, mx = M.bounds(m); check(near(mn[1], -11) and near(mx[1], 11) and near(volume(m), 22 * 256), "symmetrize: no overlap, -11..11")
m = cube(true); before = M.copy(m); M.symmetrize(m, 1, 1); check(#m.faces == 6 and near(volume(m), 4096), "symmetrize a symmetric cube: stays 6 faces")
m = cube(); for _, v in ipairs(m.verts) do v[1] = v[1] - 20 end; check(M.symmetrize(m, 1, 1) == nil and #m.faces == 6, "symmetrize: nothing on +X, nothing lost")
m = cube(); for _, v in ipairs(m.verts) do v[1] = v[1] + 8 end; M.symmetrize(m, 1, 1); sound(m, "symmetrize against the middle"); check(#m.faces == 10, "no wall left inside")

-- bridge
m = cube(true); M.inset(m, { [5] = true, [6] = true }); m = cube(true); inner, rig = M.inset(m, { [5] = true, [6] = true }); M.insetWidth(m, rig, 4)
local br = M.bridge(m, { mode = "face", faces = inner }, nil, { segs = 1 }); check(br and cnt(br) == 4, "bridge: a tunnel"); sound(m, "tunnel"); check(near(volume(m), 4096 - 8 * 8 * 16), "tunnel volume")
m = cube(true); inner, rig = M.inset(m, { [5] = true, [6] = true }); M.insetWidth(m, rig, 4); br = M.bridge(m, { mode = "face", faces = inner }, nil, { segs = 4, twist = 1 }); check(cnt(br) == 16, "bridge: 4 segments, twisted"); sound(m, "twisted tunnel")
m = cube(); local s = M.copy(m); check(not M.bridge(m, { mode = "face", faces = { [5] = true, [6] = true } }, nil) and C.str(m) == C.str(s), "bridge: opposite sides of a plain cube refused, untouched")
check(not M.bridge(m, { mode = "face", faces = { [5] = true, [1] = true } }, nil), "bridge: neighbours refused")
m = prim("cylinder", { r = 8, h = 4, seg = 8 }); M.addPrimitive(m, "cylinder", 16, 1, { 0, 20, 0 }, { r = 5, h = 4, seg = 6 })
br = M.bridge(m, { mode = "face", faces = faces(m, function(n, c) return (n[2] > 0.9 and near(c[2], 4)) or (n[2] < -0.9 and near(c[2], 20)) end) }); check(br and cnt(br) == 12, "bridge: 8 to 6 corners: " .. cnt(br)); sound(m, "bridge 8-6")
m = prim("cylinder", { r = 8, h = 4, seg = 8 }); M.addPrimitive(m, "cylinder", 16, 1, { 0, 20, 0 }, { r = 5, h = 4, seg = 8 })
M.delete(m, { mode = "face", faces = faces(m, function(n, c) return (n[2] > 0.9 and near(c[2], 4)) or (n[2] < -0.9 and near(c[2], 20)) end) })
br = M.bridge(m, { mode = "edge", edges = edges(m, function(p, q) return (near(p[2], 4) and near(q[2], 4)) or (near(p[2], 20) and near(q[2], 20)) end) }); check(br and cnt(br) == 8, "bridge: two open loops"); sound(m, "bridge loops")
m = prim("plane", { w = 16, d = 16 }); M.addPrimitive(m, "plane", 16, 1, { 24, 0, 0 }, { w = 16, d = 16 })
br = M.bridge(m, { mode = "edge", edges = edges(m, function(p, q) return (near(p[1], 8) and near(q[1], 8)) or (near(p[1], 16) and near(q[1], 16)) end) }); check(br and cnt(br) == 1 and M.faceNormal(m, m.faces[next(br)])[2] > 0.9, "bridge: two single edges, facing up")

-- dissolve
m = cube(true); local ring = M.loopCut(m, one(edges(m, function(p, q) return not near(p[2], q[2]) end)), nil, 1, 0.25); local n, out = M.dissolve(m, ring)
sound(m, "dissolve a loop cut"); check(#m.faces == 6 and #m.verts == 8, "dissolve undoes a loop cut"); check(intUV(m) and m.faces[1].uv, "dissolve keeps the painting")
m = cube(true); M.subdivide(m, { [5] = true }); local c5; for i, v in ipairs(m.verts) do if near(v[1], 0) and near(v[2], 16) and near(v[3], 0) then c5 = i end end
M.dissolveVerts(m, { [c5] = true }); sound(m, "dissolve a vertex"); check(#m.faces == 6, "dissolve vertex: 4 faces become 1")

-- connect
m = cube(true); before = M.copy(m); f5 = m.faces[5].v; local e = M.connect(m, { [f5[1]] = true, [f5[3]] = true }); check(e and #m.faces == 7, "connect: across a face"); sound(m, "connect"); check(paintStays(before, m, 6), "connect keeps the UVs")
check(not M.connect(m, { [f5[1]] = true, [f5[2]] = true }), "connect: refuses connected ones")
m = cube(true); all = {}; for i = 1, 6 do all[i] = true end; M.subdivide(m, all); local va, vb
for i, v in ipairs(m.verts) do if near(v[2], 16) and near(v[1], 0) and near(v[3], 0) then va = i elseif near(v[3], 8) and near(v[1], 8) and near(v[2], 8) then vb = i end end
e = M.connect(m, { [va] = true, [vb] = true }); check(e and cnt(e) >= 2, "connect: far apart, cut across " .. (e and cnt(e) or 0) .. " faces"); sound(m, "connect far")

-- solidify, array
m = prim("plane", { w = 16, d = 16 }, true); local so = M.solidify(m, { [1] = true }, 2); check(so and #m.faces == 6 and near(volume(m), 512), "solidify a plane: a slab"); sound(m, "slab")
check(not M.solidify(m, { [1] = true }, 2), "solidify: closed shapes refused")
m = cube(); table.remove(m.faces, 5); M.solidify(m, { [1] = true }, 1); sound(m, "solidify an open box"); mn, mx = M.bounds(m); check(near(mx[1] - mn[1], 16) and near(volume(m), 4096 - 14 * 14 * 15), "open box: walls 1 px, outside unchanged " .. volume(m))
m = cube(true); local ar = M.array(m, { [1] = true, [2] = true, [3] = true, [4] = true, [5] = true, [6] = true }, 4, { 20, 0, 0 }); check(#m.faces == 24 and #m.verts == 32, "array: 4 cubes"); sound(m, "array"); mn, mx = M.bounds(m); check(mx[1] == 68, "array: end at 68")

-- slide
m = cube(true); ring = M.loopCut(m, one(edges(m, function(p, q) return not near(p[2], q[2]) end))); before = M.copy(m); local sr = M.slideRig(m, ring)
M.slideTo(m, sr, 1, 3); sound(m, "slide"); local ys = {}; for i, v in ipairs(m.verts) do if v[2] > 0.1 and v[2] < 15.9 then ys[#ys+1] = v[2] end end
check(#ys == 4 and near(ys[1], ys[4]) and near(math.abs(ys[1] - 8), 3), "slide 3 px, level"); check(intUV(m) and paintStays(before, m), "slide: painting stays on whole texels")
M.slideTo(m, sr, 0); check(C.str(m) == C.str(before), "slide back to 0 = as before")

-- grow / shrink
m = prim("sphere", { r = 8, seg = 8, rings = 6 }); local g = M.growSelection(m, { mode = "face", verts = {}, edges = {}, faces = { [20] = true } }); check(cnt(g.faces) == 9, "grow a face: 9 faces")
g = M.shrinkSelection(m, { mode = "face", verts = {}, edges = {}, faces = g.faces }); check(cnt(g.faces) == 1 and g.faces[20], "shrink: back to one")
print("ALL DONE")
