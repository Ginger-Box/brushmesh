-- Brushmesh: mesh data and modeling operations.
-- A mesh is { verts = { {x,y,z}, ... }, faces = { {v={i1,i2,...}, uv={{u,v},...} or nil}, ... } }
-- 1 world unit = 1 texture pixel (this is what makes the UVs pixel-perfect).
-- Y is up. Faces are wound counter-clockwise when seen from outside.

local M = {}

-------------------------------------------------------------------------------
-- small vector helpers
-------------------------------------------------------------------------------
local function sub(a, b) return { a[1]-b[1], a[2]-b[2], a[3]-b[3] } end
local function add(a, b) return { a[1]+b[1], a[2]+b[2], a[3]+b[3] } end
local function scale(a, s) return { a[1]*s, a[2]*s, a[3]*s } end
local function dot(a, b) return a[1]*b[1] + a[2]*b[2] + a[3]*b[3] end
local function cross(a, b)
  return { a[2]*b[3]-a[3]*b[2], a[3]*b[1]-a[1]*b[3], a[1]*b[2]-a[2]*b[1] }
end
local function len(a) return math.sqrt(dot(a, a)) end
local function norm(a)
  local l = len(a)
  if l < 1e-9 then return { 0, 0, 0 } end
  return { a[1]/l, a[2]/l, a[3]/l }
end
M.vec = { sub=sub, add=add, scale=scale, dot=dot, cross=cross, len=len, norm=norm }

-------------------------------------------------------------------------------
-- basics
-------------------------------------------------------------------------------
function M.new() return { verts = {}, faces = {}, objects = {} } end

function M.copy(mesh)
  local m = M.new()
  for i, v in ipairs(mesh.verts) do m.verts[i] = { v[1], v[2], v[3] } end
  for i, f in ipairs(mesh.faces) do
    local nf = { v = {}, o = f.o }
    for k, vi in ipairs(f.v) do nf.v[k] = vi end
    if f.uv then
      nf.uv = {}
      for k, uv in ipairs(f.uv) do nf.uv[k] = { uv[1], uv[2] } end
    end
    m.faces[i] = nf
  end
  for i, o in ipairs(mesh.objects or {}) do
    m.objects[i] = { name = o.name, hidden = o.hidden, uid = o.uid, parent = o.parent,
                     pivot = o.pivot and { o.pivot[1], o.pivot[2], o.pivot[3] } or nil }
  end
  m.nextUid = mesh.nextUid
  return m
end

-- Newell's method: robust normal for any (also non-planar) polygon
function M.faceNormal(mesh, f)
  local n = { 0, 0, 0 }
  local vs = mesh.verts
  local cnt = #f.v
  for k = 1, cnt do
    local a = vs[f.v[k]]
    local b = vs[f.v[k % cnt + 1]]
    n[1] = n[1] + (a[2]-b[2]) * (a[3]+b[3])
    n[2] = n[2] + (a[3]-b[3]) * (a[1]+b[1])
    n[3] = n[3] + (a[1]-b[1]) * (a[2]+b[2])
  end
  return norm(n)
end

function M.faceCenter(mesh, f)
  local c = { 0, 0, 0 }
  for _, vi in ipairs(f.v) do c = add(c, mesh.verts[vi]) end
  return scale(c, 1 / #f.v)
end

-- edges are keyed by their two vertex indices (smaller first)
local EK = 1048576
function M.ekey(a, b) if a < b then return a * EK + b end return b * EK + a end
function M.edgeVerts(key) return key // EK, key % EK end

-- vertices touched by the selection (vertex mode: the vertices; edge / face mode: their vertices)
function M.selectedVerts(mesh, sel)
  local set = {}
  if sel.mode == "edge" then
    for key in pairs(sel.edges or {}) do
      local a, b = key // EK, key % EK
      if mesh.verts[a] and mesh.verts[b] then set[a] = true; set[b] = true end
    end
  elseif sel.mode == "face" then
    for fi in pairs(sel.faces) do
      local f = mesh.faces[fi]
      if f then for _, vi in ipairs(f.v) do set[vi] = true end end
    end
  else
    for vi in pairs(sel.verts) do
      if mesh.verts[vi] then set[vi] = true end
    end
  end
  return set
end

function M.center(mesh, set)
  local c, n = { 0, 0, 0 }, 0
  for vi in pairs(set) do c = add(c, mesh.verts[vi]); n = n + 1 end
  if n == 0 then return { 0, 0, 0 } end
  return scale(c, 1 / n)
end

-- drop vertices that no face uses and renumber
function M.cleanup(mesh)
  local used = {}
  for _, f in ipairs(mesh.faces) do
    for _, vi in ipairs(f.v) do used[vi] = true end
  end
  local remap, nv = {}, {}
  for i, v in ipairs(mesh.verts) do
    if used[i] then nv[#nv+1] = v; remap[i] = #nv end
  end
  mesh.verts = nv
  for _, f in ipairs(mesh.faces) do
    for k, vi in ipairs(f.v) do f.v[k] = remap[vi] end
  end
  return remap
end

-------------------------------------------------------------------------------
-- polygon helpers used by the modeling operations
-------------------------------------------------------------------------------
-- Newell vector of a list of vertex ids (length = 2 * area)
local function newell(vs, ids)
  local x, y, z = 0, 0, 0
  local cnt = #ids
  for k = 1, cnt do
    local a, b = vs[ids[k]], vs[ids[k % cnt + 1]]
    x = x + (a[2]-b[2]) * (a[3]+b[3])
    y = y + (a[3]-b[3]) * (a[1]+b[1])
    z = z + (a[1]-b[1]) * (a[2]+b[2])
  end
  return { x, y, z }
end

local function triCross(vs, a, b, c)
  local A = vs[a]
  return cross(sub(vs[b], A), sub(vs[c], A))
end

local function lerp2(u, v, t) return { u[1] + (v[1]-u[1])*t, u[2] + (v[2]-u[2])*t } end

-- painted corners stay on whole texels: removes the float noise of cuts
local function cleanUV(u)
  for k = 1, 2 do
    local r = math.floor(u[k] + 0.5)
    if math.abs(u[k] - r) < 1e-6 then u[k] = r end
  end
  return u
end

-- Faces are drawn and exported as triangle fans from their first corner. This
-- finds a corner from which the fan is right for a concave polygon too.
local function fanStart(vs, ids)
  local n = #ids
  local N = newell(vs, ids)
  local eps = -1e-6 * (dot(N, N) + 1e-12)
  for s = 1, n do
    local ok = true
    for k = 1, n - 2 do
      local t = triCross(vs, ids[s], ids[(s + k - 1) % n + 1], ids[(s + k) % n + 1])
      if dot(t, N) < eps then ok = false break end
    end
    if ok then return s end
  end
  return nil
end

local function rotated(list, s)
  if s == 1 then return list end
  local out, n = {}, #list
  for k = 1, n do out[k] = list[(s + k - 2) % n + 1] end
  return out
end

-- ear clipping: list of { i, j, k } positions in `ids`. Prefers well shaped
-- triangles and never makes a flat one while something better is left.
-- avoid(a, b): true when an edge between two vertices exists already.
local function earClip(vs, ids, avoid)
  local N = norm(newell(vs, ids))
  local left, tris = {}, {}
  for k = 1, #ids do left[k] = k end
  while #left > 3 do
    local n = #left
    local best, bestQ
    for k = 1, n do
      local p, c, q = left[(k - 2) % n + 1], left[k], left[k % n + 1]
      local P, C, Q = vs[ids[p]], vs[ids[c]], vs[ids[q]]
      local e1, e2, e3 = sub(C, P), sub(Q, C), sub(P, Q)
      local area = dot(cross(e1, e2), N)
      local longest = math.max(dot(e1, e1), dot(e2, e2), dot(e3, e3), 1e-12)
      local quality = area / longest
      if quality > 1e-6 and (not bestQ or quality > bestQ + 1e-9) then
        local clear = true
        for _, o in ipairs(left) do
          if o ~= p and o ~= c and o ~= q then
            local O = vs[ids[o]]
            if dot(cross(e1, sub(O, P)), N) >= -1e-9 and dot(cross(e2, sub(O, C)), N) >= -1e-9
              and dot(cross(e3, sub(O, Q)), N) >= -1e-9 and ids[o] ~= ids[p] and ids[o] ~= ids[c] and ids[o] ~= ids[q] then
              clear = false break
            end
          end
        end
        -- the rest must not be left flat (three corners on one line)
        if clear and n == 4 then
          local r = {}
          for _, o in ipairs(left) do if o ~= c then r[#r+1] = ids[o] end end
          local a2 = dot(newell(vs, r), N)
          if a2 <= 1e-6 * longest then clear = false end
        end
        if clear and avoid and avoid(ids[p], ids[q]) then quality = quality * 1e-5 end
        if clear and (not bestQ or quality > bestQ) then best, bestQ = k, quality end
      end
    end
    best = best or 2
    local n2 = #left
    tris[#tris+1] = { left[(best - 2) % n2 + 1], left[best], left[best % n2 + 1] }
    table.remove(left, best)
  end
  tris[#tris+1] = { left[1], left[2], left[3] }
  return tris
end

-- adds a polygon as one face (its first corner chosen so it draws right), or
-- as triangles when no single fan can draw it. Returns the new face indices.
local function addPoly(mesh, ids, uv, o)
  local s = #ids == 3 and 1 or fanStart(mesh.verts, ids)
  if s then
    mesh.faces[#mesh.faces+1] = { v = rotated(ids, s), uv = uv and rotated(uv, s), o = o }
    return { #mesh.faces }
  end
  local out = {}
  for _, t in ipairs(earClip(mesh.verts, ids)) do
    local g = { v = { ids[t[1]], ids[t[2]], ids[t[3]] }, o = o }
    if uv then g.uv = { { uv[t[1]][1], uv[t[1]][2] }, { uv[t[2]][1], uv[t[2]][2] }, { uv[t[3]][1], uv[t[3]][2] } } end
    mesh.faces[#mesh.faces+1] = g
    out[#out+1] = #mesh.faces
  end
  return out
end

-- a polygon that runs through the same vertex twice falls apart into loops;
-- returns a list of { v, uv } with three or more corners each
local function splitRepeats(ids, uv)
  local out = {}
  local st, su, at = {}, {}, {}
  for k = 1, #ids do
    local vi = ids[k]
    if at[vi] then
      local lv, lu = {}, uv and {} or nil
      for i = at[vi], #st do
        lv[#lv+1] = st[i]
        if lu then lu[#lu+1] = su[i] end
      end
      if #lv >= 3 then out[#out+1] = { v = lv, uv = lu } end
      for i = #st, at[vi] + 1, -1 do at[st[i]] = nil; st[i] = nil; su[i] = nil end
    else
      st[#st+1] = vi
      if uv then su[#st] = uv[k] end
      at[vi] = #st
    end
  end
  if #st >= 3 then
    local lu
    if uv then lu = {}; for i = 1, #st do lu[i] = su[i] end end
    out[#out+1] = { v = st, uv = lu }
  end
  return out
end

-- (for src/x_mirror.lua)
M.poly = { newell = newell, lerp2 = lerp2, cleanUV = cleanUV, fanStart = fanStart, rotated = rotated, splitRepeats = splitRepeats }

-- Repairs the faces listed in `touched` after vertices were joined: splits
-- polygons that pinch, drops the ones without area, and removes faces that
-- ended up on top of each other (back to back: both; twice the same: one).
function M.tidyFaces(mesh, touched)
  local faces, mark = {}, {}
  for fi, f in ipairs(mesh.faces) do
    if not touched[fi] then faces[#faces+1] = f
    else
      for _, p in ipairs(splitRepeats(f.v, f.uv)) do
        local g = { v = p.v, uv = p.uv, o = f.o }
        faces[#faces+1] = g
        mark[g] = true
      end
    end
  end
  local groups = {}
  for _, f in ipairs(faces) do
    local ids = {}
    for k, vi in ipairs(f.v) do ids[k] = vi end
    table.sort(ids)
    local key = table.concat(ids, ",")
    groups[key] = groups[key] or {}
    table.insert(groups[key], f)
  end
  local drop = {}
  local function follows(f, a, b)
    for k, vi in ipairs(f.v) do if vi == a then return f.v[k % #f.v + 1] == b end end
  end
  for _, g in pairs(groups) do
    for i = 1, #g do
      for j = i + 1, #g do
        local A, B = g[i], g[j]
        if not drop[A] and not drop[B] and (mark[A] or mark[B]) then
          if follows(B, A.v[2], A.v[1]) and not follows(B, A.v[1], A.v[2]) then drop[A] = true; drop[B] = true
          else drop[mark[B] and B or A] = true end
        end
      end
    end
  end
  local keep = {}
  for _, f in ipairs(faces) do if not drop[f] then keep[#keep+1] = f end end
  mesh.faces = keep
end

-------------------------------------------------------------------------------
-- primitives (centered on origin, sitting on the floor y=0)
-------------------------------------------------------------------------------
local function addFace(mesh, base, idx)
  local f = { v = {} }
  for k, i in ipairs(idx) do f.v[k] = base + i end
  mesh.faces[#mesh.faces+1] = f
  return #mesh.faces
end

function M.addCube(mesh, sx, sy, sz)
  local hx, hz = sx / 2, sz / 2
  local base = #mesh.verts
  local p = {
    { -hx, 0, -hz }, { hx, 0, -hz }, { hx, 0, hz }, { -hx, 0, hz },     -- bottom 1..4
    { -hx, sy, -hz }, { hx, sy, -hz }, { hx, sy, hz }, { -hx, sy, hz }, -- top 5..8
  }
  for _, v in ipairs(p) do mesh.verts[#mesh.verts+1] = v end
  local added = {}
  added[#added+1] = addFace(mesh, base, { 4, 3, 7, 8 }) -- front  +Z
  added[#added+1] = addFace(mesh, base, { 2, 1, 5, 6 }) -- back   -Z
  added[#added+1] = addFace(mesh, base, { 3, 2, 6, 7 }) -- right  +X
  added[#added+1] = addFace(mesh, base, { 1, 4, 8, 5 }) -- left   -X
  added[#added+1] = addFace(mesh, base, { 8, 7, 6, 5 }) -- top    +Y
  added[#added+1] = addFace(mesh, base, { 1, 2, 3, 4 }) -- bottom -Y
  return added
end

function M.addPlane(mesh, sx, sz)
  local hx, hz = sx / 2, sz / 2
  local base = #mesh.verts
  local p = { { -hx, 0, hz }, { hx, 0, hz }, { hx, 0, -hz }, { -hx, 0, -hz } }
  for _, v in ipairs(p) do mesh.verts[#mesh.verts+1] = v end
  return { addFace(mesh, base, { 1, 2, 3, 4 }) }
end

function M.addCylinder(mesh, radius, height, segments)
  segments = segments or 8
  local base = #mesh.verts
  for i = 0, segments - 1 do
    -- offset by half a step so a side faces straight forward
    local a = (i + 0.5) / segments * math.pi * 2
    local x, z = math.sin(a) * radius, math.cos(a) * radius
    mesh.verts[#mesh.verts+1] = { x, 0, z }      -- bottom ring: base + 2i+1
    mesh.verts[#mesh.verts+1] = { x, height, z } -- top ring:    base + 2i+2
  end
  local added = {}
  local top, bottom = {}, {}
  for i = 0, segments - 1 do
    local j = (i + 1) % segments
    local b0, t0, b1, t1 = 2*i+1, 2*i+2, 2*j+1, 2*j+2
    added[#added+1] = addFace(mesh, base, { b0, b1, t1, t0 })
    top[#top+1] = t0
    table.insert(bottom, 1, b0)
  end
  added[#added+1] = addFace(mesh, base, top)
  added[#added+1] = addFace(mesh, base, bottom)
  return added
end

-- low-poly UV sphere: quads around, triangle fans at the poles
function M.addSphere(mesh, radius, segments, rings)
  segments, rings = segments or 8, rings or 6
  local base = #mesh.verts
  local function vid(r, i) return base + 3 + (r - 1) * segments + (i % segments) end
  mesh.verts[#mesh.verts+1] = { 0, 0, 0 }                 -- bottom pole: base+1
  mesh.verts[#mesh.verts+1] = { 0, radius * 2, 0 }        -- top pole:    base+2
  for r = 1, rings - 1 do
    local phi = math.pi * r / rings
    local y = radius - math.cos(phi) * radius
    local rr = math.sin(phi) * radius
    for i = 0, segments - 1 do
      local a = (i + 0.5) / segments * math.pi * 2
      mesh.verts[#mesh.verts+1] = { math.sin(a) * rr, y, math.cos(a) * rr }
    end
  end
  local added = {}
  local function face(t) mesh.faces[#mesh.faces+1] = { v = t }; added[#added+1] = #mesh.faces end
  for i = 0, segments - 1 do
    face({ base + 1, vid(1, i + 1), vid(1, i) })
    face({ base + 2, vid(rings - 1, i), vid(rings - 1, i + 1) })
  end
  for r = 1, rings - 2 do
    for i = 0, segments - 1 do
      face({ vid(r, i), vid(r, i + 1), vid(r + 1, i + 1), vid(r + 1, i) })
    end
  end
  return added
end

function M.addCone(mesh, radius, height, segments)
  segments = segments or 8
  local base = #mesh.verts
  for i = 0, segments - 1 do
    local a = (i + 0.5) / segments * math.pi * 2
    mesh.verts[#mesh.verts+1] = { math.sin(a) * radius, 0, math.cos(a) * radius }
  end
  mesh.verts[#mesh.verts+1] = { 0, height, 0 }
  local tip = base + segments + 1
  local added, bottom = {}, {}
  for i = 0, segments - 1 do
    local j = (i + 1) % segments
    mesh.faces[#mesh.faces+1] = { v = { base + i + 1, base + j + 1, tip } }
    added[#added+1] = #mesh.faces
    table.insert(bottom, 1, base + i + 1)
  end
  mesh.faces[#mesh.faces+1] = { v = bottom }
  added[#added+1] = #mesh.faces
  return added
end

function M.addTorus(mesh, radius, tube, segments, sides)
  segments, sides = segments or 8, sides or 4
  local base = #mesh.verts
  for i = 0, segments - 1 do
    local a = (i + 0.5) / segments * math.pi * 2
    for j = 0, sides - 1 do
      local b = (j + 0.5) / sides * math.pi * 2
      local r = radius + math.cos(b) * tube
      mesh.verts[#mesh.verts+1] = { math.sin(a) * r, tube + math.sin(b) * tube, math.cos(a) * r }
    end
  end
  local function vid(i, j) return base + (i % segments) * sides + (j % sides) + 1 end
  local added = {}
  for i = 0, segments - 1 do
    for j = 0, sides - 1 do
      mesh.faces[#mesh.faces+1] = { v = { vid(i, j), vid(i + 1, j), vid(i + 1, j + 1), vid(i, j + 1) } }
      added[#added+1] = #mesh.faces
    end
  end
  return added
end

function M.addPyramid(mesh, size, height)
  local h = size / 2
  local base = #mesh.verts
  for _, p in ipairs({ { -h, 0, -h }, { h, 0, -h }, { h, 0, h }, { -h, 0, h }, { 0, height, 0 } }) do
    mesh.verts[#mesh.verts+1] = p
  end
  local added = {}
  for _, t in ipairs({ { 4, 3, 5 }, { 3, 2, 5 }, { 2, 1, 5 }, { 1, 4, 5 }, { 1, 2, 3, 4 } }) do
    local f = { v = {} }
    for k, i in ipairs(t) do f.v[k] = base + i end
    mesh.faces[#mesh.faces+1] = f
    added[#added+1] = #mesh.faces
  end
  return added
end

M.SHAPES = { "cube", "plane", "cylinder", "sphere", "cone", "pyramid", "torus" }

-- adds a primitive to object `oi`, moved by `offset` ({x,y,z}); returns the new face indices
-- settings of each shape (Blender's "Adjust Last Operation"):
-- { key, label, min, max } ; values are whole pixels / counts
M.PRIM_PARAMS = {
  cube = { { "w", "Width", 1, 256 }, { "h", "Height", 1, 256 }, { "d", "Depth", 1, 256 } },
  plane = { { "w", "Width", 1, 256 }, { "d", "Depth", 1, 256 } },
  cylinder = { { "seg", "Sides", 3, 64 }, { "r", "Radius", 1, 128 }, { "h", "Height", 1, 256 } },
  sphere = { { "seg", "Segments", 3, 64 }, { "rings", "Rings", 2, 32 }, { "r", "Radius", 1, 128 } },
  cone = { { "seg", "Sides", 3, 64 }, { "r", "Radius", 1, 128 }, { "h", "Height", 1, 256 } },
  pyramid = { { "w", "Width", 1, 256 }, { "h", "Height", 1, 256 } },
  torus = { { "seg", "Segments", 3, 64 }, { "sides", "Ring sides", 3, 32 }, { "R", "Radius", 2, 128 }, { "tube", "Thickness", 1, 64 } },
  lathe = { { "seg", "Sides", 3, 64 }, { "wpct", "Width %", 10, 400, 10 }, { "hpct", "Height %", 10, 400, 10 } },
}

-- a vase; profile points are { radius, height }, from the bottom up
M.LATHE_DEFAULT = { { 0, 0 }, { 4, 0 }, { 6, 2 }, { 7, 6 }, { 5, 11 }, { 3, 13 }, { 3, 15 }, { 4, 16 } }

function M.primDefaults(kind, size)
  size = size or 16
  local h = math.max(1, size // 2)
  if kind == "cube" then return { w = size, h = size, d = size }
  elseif kind == "plane" then return { w = size, d = size }
  elseif kind == "cylinder" or kind == "cone" then return { seg = 8, r = h, h = size }
  elseif kind == "sphere" then return { seg = 8, rings = 6, r = h }
  elseif kind == "pyramid" then return { w = size, h = size }
  elseif kind == "lathe" then
    local pr = {}
    for i, q in ipairs(M.LATHE_DEFAULT) do pr[i] = { q[1], q[2] } end
    return { seg = 8, wpct = 100, hpct = 100, profile = pr }
  elseif kind == "torus" then return { seg = 8, sides = 4, R = math.max(2, h - size // 8), tube = math.max(1, size // 6) }
  end
  return {}
end

function M.addPrimitive(mesh, kind, size, oi, offset, params)
  size = size or 16
  local p = params or M.primDefaults(kind, size)
  local firstV = #mesh.verts + 1
  local added = {}
  if kind == "cube" then added = M.addCube(mesh, p.w, p.h, p.d)
  elseif kind == "plane" then added = M.addPlane(mesh, p.w, p.d)
  elseif kind == "cylinder" then added = M.addCylinder(mesh, p.r, p.h, p.seg)
  elseif kind == "sphere" then added = M.addSphere(mesh, p.r, p.seg, p.rings)
  elseif kind == "cone" then added = M.addCone(mesh, p.r, p.h, p.seg)
  elseif kind == "pyramid" then added = M.addPyramid(mesh, p.w, p.h)
  elseif kind == "torus" then added = M.addTorus(mesh, p.R, p.tube, p.seg, p.sides)
  elseif kind == "lathe" then added = M.addLathe(mesh, p.profile, p.seg, (p.wpct or 100) / 100, (p.hpct or 100) / 100)
  end
  for _, fi in ipairs(added) do mesh.faces[fi].o = oi or 1 end
  if offset then
    for i = firstV, #mesh.verts do
      local v = mesh.verts[i]
      mesh.verts[i] = { v[1] + offset[1], v[2] + offset[2], v[3] + offset[3] }
    end
  end
  return added
end


-------------------------------------------------------------------------------
-- lathe: spins a profile { {radius, height}, ... } around the Y axis.
-- Points on the axis (radius 0) become poles; open ends get a cap.
-------------------------------------------------------------------------------
function M.addLathe(mesh, profile, segments, wk, hk)
  segments = math.max(3, math.floor(segments or 8))
  wk, hk = wk or 1, hk or 1
  local pts = {}
  for _, q in ipairs(profile or {}) do
    local r, y = math.max(0, q[1] * wk), q[2] * hk
    local last = pts[#pts]
    if not last or math.abs(last[1] - r) > 1e-6 or math.abs(last[2] - y) > 1e-6 then pts[#pts+1] = { r, y } end
  end
  local off = false
  for _, q in ipairs(pts) do if q[1] > 1e-6 then off = true end end
  if #pts < 2 or not off then return {} end
  -- an outline that ends where it starts is a ring: no caps
  local round = #pts >= 4 and pts[1][1] > 1e-6 and math.abs(pts[1][1] - pts[#pts][1]) < 1e-6 and math.abs(pts[1][2] - pts[#pts][2]) < 1e-6
  local rings = {}
  for i, q in ipairs(pts) do
    local ring = {}
    if round and i == #pts then ring = rings[1]
    elseif q[1] < 1e-6 then
      mesh.verts[#mesh.verts+1] = { 0, q[2], 0 }
      for j = 1, segments do ring[j] = #mesh.verts end
      ring.pole = true
    else
      for j = 0, segments - 1 do
        local a = (j + 0.5) / segments * math.pi * 2
        mesh.verts[#mesh.verts+1] = { math.sin(a) * q[1], q[2], math.cos(a) * q[1] }
        ring[j + 1] = #mesh.verts
      end
    end
    rings[i] = ring
  end
  local faces = {}
  local function face(list)
    local out = {}
    for _, vi in ipairs(list) do if out[#out] ~= vi and out[1] ~= vi then out[#out+1] = vi end end
    if #out >= 3 then faces[#faces+1] = out end
  end
  for i = 1, #rings - 1 do
    local A, B = rings[i], rings[i + 1]
    if not (A.pole and B.pole) then
      for j = 1, segments do
        local k = j % segments + 1
        face({ A[j], A[k], B[k], B[j] })
      end
    end
  end
  local capFaces = {}
  local first, last = rings[1], rings[#rings]
  if not first.pole and not round then
    local c = {}
    for j = segments, 1, -1 do c[#c+1] = first[j] end
    capFaces[#capFaces+1] = c
  end
  if not last.pole and not round then
    local c = {}
    for j = 1, segments do c[#c+1] = last[j] end
    capFaces[#capFaces+1] = c
  end
  for _, c in ipairs(capFaces) do faces[#faces+1] = c end
  -- the whole thing is closed now: its volume says which way is out
  local vol = 0
  for _, f in ipairs(faces) do
    local p0 = mesh.verts[f[1]]
    for k = 2, #f - 1 do
      vol = vol + dot(p0, cross(mesh.verts[f[k]], mesh.verts[f[k + 1]]))
    end
  end
  local added = {}
  for _, f in ipairs(faces) do
    if vol < 0 then
      local r = {}
      for k = #f, 1, -1 do r[#r+1] = f[k] end
      f = r
    end
    mesh.faces[#mesh.faces+1] = { v = f }
    added[#added+1] = #mesh.faces
  end
  return added
end

-------------------------------------------------------------------------------
-- bevel: cuts selected edges off with a strip `width` wide (measured from the
-- edge, on both faces). segs > 1 rounds it. edgeSet = { [ekey] = true }.
-- Returns the set of new faces and the width that was possible (or nil).
--
-- Around each vertex the faces are walked in order (a "fan"). Every corner
-- gets one or two new points: on the unselected edges they slide along the
-- edge, between two selected edges they sit inside the face. The strips and
-- the corner patch are then built from those points.
-------------------------------------------------------------------------------
function M.bevel(mesh, edgeSet, width, faceFilter, segs)
  segs = math.max(1, math.floor(segs or 1))
  local backup = M.copy(mesh)
  local verts, faces = mesh.verts, mesh.faces
  local ef = {}
  for fi, f in ipairs(faces) do
    if not faceFilter or faceFilter(f, fi) then
      local n = #f.v
      for k = 1, n do
        local key = M.ekey(f.v[k], f.v[k % n + 1])
        ef[key] = ef[key] or {}
        table.insert(ef[key], { fi = fi, k = k })
      end
    end
  end
  -- the face corner on the other side of an edge, only where exactly two
  -- faces meet with matching winding
  local function partner(key, fi)
    local e = ef[key]
    if not e or #e ~= 2 or e[1].fi == e[2].fi then return nil end
    if faces[e[1].fi].v[e[1].k] == faces[e[2].fi].v[e[2].k] then return nil end
    return e[1].fi == fi and e[2] or e[1]
  end
  local sel, touched, order = {}, {}, {}
  for key in pairs(edgeSet) do
    if ef[key] and partner(key, ef[key][1].fi) then
      sel[key] = true
      order[#order+1] = key
      local a, b = M.edgeVerts(key)
      touched[a] = true; touched[b] = true
    end
  end
  if #order == 0 then return nil end
  table.sort(order)
  local cornersAt, vlist = {}, {}
  for fi, f in ipairs(faces) do
    if not faceFilter or faceFilter(f, fi) then
      for k, vi in ipairs(f.v) do
        if touched[vi] then
          if not cornersAt[vi] then cornersAt[vi] = {}; vlist[#vlist+1] = vi end
          table.insert(cornersAt[vi], { fi = fi, k = k })
        end
      end
    end
  end

  -- cor[fi][k] = { point towards the previous corner, point towards the next };
  -- a point is { a = vertex, d = move per unit of width, edge = neighbour or nil }
  local cor, fans = {}, {}
  for _, A in ipairs(vlist) do
    local pA = verts[A]
    local seen, still = {}, { a = A, d = { 0, 0, 0 } }
    for _, c0 in ipairs(cornersAt[A]) do
      if not seen[c0.fi] then
        -- step to the neighbour corner across the edge to the previous / next vertex
        local function step(c, back)
          local v = faces[c.fi].v
          local n = #v
          local other = back and v[c.k % n + 1] or v[(c.k - 2) % n + 1]
          local e = partner(M.ekey(A, other), c.fi)
          if not e then return nil end
          local w = faces[e.fi].v
          if w[e.k] == A then return e end
          return { fi = e.fi, k = e.k % #w + 1 }
        end
        local first, closed = c0, false
        for _ = 1, #cornersAt[A] do
          local p = step(first, true)
          if not p then break end
          if p.fi == c0.fi then closed = true; first = c0 break end
          first = p
        end
        local fan, c = {}, first
        while c and not seen[c.fi] do
          seen[c.fi] = true
          fan[#fan+1] = c
          c = step(c, false)
        end
        local nsel, m = 0, #fan
        for _, q in ipairs(fan) do
          local v = faces[q.fi].v
          local n = #v
          q.p, q.n = v[(q.k - 2) % n + 1], v[q.k % n + 1]
          q.sp, q.sn = sel[M.ekey(A, q.p)], sel[M.ekey(A, q.n)]
          q.dp, q.dn = norm(sub(verts[q.p], pA)), norm(sub(verts[q.n], pA))
          q.cos = dot(q.dp, q.dn)
          if q.sn then nsel = nsel + 1 end
        end
        if nsel > 0 then
          -- how far each unselected edge's point slides per unit of width
          local slide = {}
          for _, q in ipairs(fan) do
            if (q.sp or q.sn) and not (q.sp and q.sn) and q.cos > -0.94 then
              local e = q.sp and q.n or q.p
              local s = 1 / math.max(0.5, math.sqrt(math.max(0, 1 - q.cos * q.cos)))
              slide[e] = math.min(slide[e] or math.huge, s)
            end
          end
          local pts = {}
          local function onEdge(e, dir)
            if not pts[e] then
              local s = slide[e] or (nsel >= 2 and 1 or 0)
              pts[e] = s > 0 and { a = A, d = scale(dir, s), edge = e } or still
            end
            return pts[e]
          end
          local seq = {}
          for _, q in ipairs(fan) do
            local a, b
            local N = M.faceNormal(mesh, faces[q.fi])
            if q.sp and q.sn then
              local i1, i2 = norm(cross(N, q.dn)), norm(cross(q.dp, N))
              a = { a = A, d = scale(add(i1, i2), 1 / math.max(0.35, 1 + dot(i1, i2))) }
              b = a
            elseif q.sp or q.sn then
              local on = q.sp and onEdge(q.n, q.dn) or onEdge(q.p, q.dp)
              a, b = on, on
              if q.cos <= -0.94 then
                -- the edge runs straight on: step into the face instead
                local inner = { a = A, d = q.sn and norm(cross(N, q.dn)) or norm(cross(q.dp, N)) }
                if q.sp then a = inner else b = inner end
              end
            else
              a, b = onEdge(q.p, q.dp), onEdge(q.n, q.dn)
            end
            cor[q.fi] = cor[q.fi] or {}
            cor[q.fi][q.k] = { a, b, q = q }
            seq[#seq+1] = b
            if a ~= b then seq[#seq+1] = a end
          end
          fans[#fans+1] = { a = A, seq = seq, nsel = nsel, o = faces[fan[1].fi].o }
          for _, q in ipairs(fan) do q.fan = fans[#fans] end
        end
      end
    end
  end

  -- the widest strip that leaves something of every edge it shortens
  local zero = { 0, 0, 0 }
  local w = width
  local flist = {}
  for fi in pairs(cor) do flist[#flist+1] = fi end
  table.sort(flist)
  for _, fi in ipairs(flist) do
    local v, cs = faces[fi].v, cor[fi]
    local n = #v
    for k = 1, n do
      local j = k % n + 1
      local d = sub(verts[v[j]], verts[v[k]])
      local l = len(d)
      if l > 1e-9 and (cs[k] or cs[j]) then
        local rate = dot(sub(cs[k] and cs[k][2].d or zero, cs[j] and cs[j][1].d or zero), d) / l
        if rate > 1e-9 then w = math.min(w, 0.98 * l / rate) end
      end
    end
  end
  if w < width and w > 0.5 then w = math.floor(w * 2 + 1e-6) / 2 end
  if w <= 1e-3 then return nil end

  local function id(p)
    if not p.id then
      if len(p.d) < 1e-9 then p.id = p.a
      else
        verts[#verts+1] = add(verts[p.a], scale(p.d, w))
        p.id = #verts
      end
    end
    return p.id
  end
  -- new corners of the faces; painted pixels stay where they are
  local oldUV = {}
  for _, fi in ipairs(flist) do
    local f, cs = faces[fi], cor[fi]
    local n = #f.v
    local frame = f.uv and M.faceFrame(mesh, f)
    local nv, nuv = {}, f.uv and {} or nil
    for k = 1, n do
      local c = cs[k]
      if not c then
        nv[#nv+1] = f.v[k]
        if nuv then nuv[#nuv+1] = f.uv[k] end
      else
        for i = 1, (c[1] == c[2]) and 1 or 2 do
          local p = c[i]
          nv[#nv+1] = id(p)
          if nuv then
            local u, q = f.uv[k], c.q
            local s = 1 - q.cos * q.cos
            if p.id == p.a then nuv[#nuv+1] = { u[1], u[2] }
            elseif s > 0.02 or p.edge then
              -- p.d = x * dp + y * dn
              local x, y = 0, 0
              if p.edge == q.p then x = dot(p.d, q.dp)
              elseif p.edge == q.n then y = dot(p.d, q.dn)
              else
                local a, b = dot(p.d, q.dp), dot(p.d, q.dn)
                x, y = (a - b * q.cos) / s, (b - a * q.cos) / s
              end
              local up, un = f.uv[(k - 2) % n + 1], f.uv[k % n + 1]
              x = x * w / len(sub(verts[q.p], verts[p.a]))
              y = y * w / len(sub(verts[q.n], verts[p.a]))
              nuv[#nuv+1] = cleanUV { u[1] + (up[1] - u[1]) * x + (un[1] - u[1]) * y,
                                      u[2] + (up[2] - u[2]) * x + (un[2] - u[2]) * y }
            elseif frame then
              local a, b = M.frameToUV(frame, verts[p.id])
              nuv[#nuv+1] = cleanUV { a, b }
            else nuv[#nuv+1] = { u[1], u[2] } end
          end
        end
      end
    end
    oldUV[fi] = frame
    f.v, f.uv = nv, nuv
  end

  -- rounded: the points between two strip corners, shared by everything there
  local arcs = {}
  local function arcKey(x, y) return x < y and x .. ":" .. y or y .. ":" .. x end
  local function arc(x, y)   -- the points between x and y, in that order
    local r = arcs[arcKey(x, y)]
    if not r or x < y then return r or {} end
    local t = {}
    for i = #r, 1, -1 do t[#t+1] = r[i] end
    return t
  end
  local function makeArc(x, y, A, along, mitre)
    if segs < 2 or x == y or arcs[arcKey(x, y)] then return end
    if x > y then x, y = y, x end
    local P, Q, O = verts[x], verts[y], verts[A]
    if not mitre then
      -- the tip of the profile: straight above the middle, on the old edge
      O = add(O, scale(along, dot(sub(scale(add(P, Q), 0.5), O), along)))
    end
    local r = {}
    for i = 1, segs - 1 do
      local t = i / segs * math.pi / 2
      verts[#verts+1] = add(O, add(scale(sub(P, O), 1 - math.sin(t)), scale(sub(Q, O), 1 - math.cos(t))))
      r[i] = #verts
    end
    arcs[arcKey(x, y)] = r
  end

  local added = {}
  local function face(ids, o)
    for _, p in ipairs(splitRepeats(ids)) do
      for _, fi in ipairs(addPoly(mesh, p.v, nil, o)) do added[fi] = true end
    end
  end
  local function patchSize(fan)
    if not fan.count then
      local s, c = {}, 0
      for _, p in ipairs(fan.seq) do if not s[id(p)] then s[id(p)] = true; c = c + 1 end end
      fan.count = c
    end
    return fan.count
  end
  -- a strip that ends in the middle of a straight line needs no patch: its end
  -- runs through the old vertex
  for _, fan in ipairs(fans) do
    if fan.nsel == 1 and patchSize(fan) == 3 then
      local ids = {}
      for _, p in ipairs(fan.seq) do if ids[#ids] ~= id(p) and ids[1] ~= id(p) then ids[#ids+1] = id(p) end end
      fan.flat = #ids == 3 and len(newell(verts, ids)) < 0.02 * w * w
    end
  end
  -- the strips
  for _, key in ipairs(order) do
    local F, G = ef[key][1], ef[key][2]
    local cF, cG = cor[F.fi], cor[G.fi]
    -- F runs a -> b along the edge, G runs b -> a
    local cfa, cga = cF[F.k], cG[G.k]
    local a = cfa[1].a
    local b = cga[1].a
    local cfb, cgb
    for _, c in pairs(cF) do if c[1].a == b then cfb = c end end
    for _, c in pairs(cG) do if c[1].a == a then cgb = c end end
    local aF, bF, bG, aG = id(cfa[2]), id(cfb[1]), id(cga[2]), id(cgb[1])
    local along = norm(sub(verts[b], verts[a]))
    local fa, fb = cfa.q.fan, cga.q.fan
    if not fa.flat then makeArc(aF, aG, a, along, fa.nsel == 2 and patchSize(fa) == 2) end
    if not fb.flat then makeArc(bF, bG, b, along, fb.nsel == 2 and patchSize(fb) == 2) end
    local RA, RB = { aF }, { bF }
    local ma, mb = arc(aF, aG), arc(bF, bG)
    for i = 1, segs - 1 do RA[i + 1] = fa.flat and a or ma[i] or aF; RB[i + 1] = fb.flat and b or mb[i] or bF end
    RA[segs + 1], RB[segs + 1] = aG, bG
    if segs == 1 and (fa.flat or fb.flat) then
      local ids = { bF, aF }
      if fa.flat then ids[#ids+1] = a end
      ids[#ids+1] = aG; ids[#ids+1] = bG
      if fb.flat then ids[#ids+1] = b end
      face(ids, faces[F.fi].o)
    else
      for i = 1, segs do face({ RB[i], RA[i], RA[i + 1], RB[i + 1] }, faces[F.fi].o) end
    end
  end
  local function withArcs(ids)
    local out = {}
    for k, x in ipairs(ids) do
      out[#out+1] = x
      for _, m in ipairs(arc(x, ids[k % #ids + 1])) do out[#out+1] = m end
    end
    return out
  end
  -- faces at the end of a rounded strip follow its outline
  if segs > 1 then
    for _, fi in ipairs(flist) do
      local f = faces[fi]
      local n = #f.v
      local nv, nuv = {}, f.uv and {} or nil
      for k = 1, n do
        nv[#nv+1] = f.v[k]
        if nuv then nuv[#nuv+1] = f.uv[k] end
        for _, m in ipairs(arc(f.v[k], f.v[k % n + 1])) do
          nv[#nv+1] = m
          if nuv then
            local x, y = f.uv[k][1], f.uv[k][2]
            if oldUV[fi] then x, y = M.frameToUV(oldUV[fi], verts[m]) end
            nuv[#nuv+1] = cleanUV { x, y }
          end
        end
      end
      if #nv > n then
        local s = fanStart(verts, nv) or 1
        f.v, f.uv = rotated(nv, s), nuv and rotated(nuv, s)
      end
    end
  end
  -- the patches where strips meet or end
  for _, fan in ipairs(fans) do
    local ids = {}
    for _, p in ipairs(fan.seq) do if ids[#ids] ~= id(p) then ids[#ids+1] = id(p) end end
    while #ids > 1 and ids[1] == ids[#ids] do table.remove(ids) end
    if patchSize(fan) >= 3 and not fan.flat then
      if segs > 1 and fan.nsel >= 3 and #ids == patchSize(fan) then
        -- a rounded corner: a cap around a point pulled towards the old corner
        local mid = { 0, 0, 0 }
        for _, x in ipairs(ids) do mid = add(mid, verts[x]) end
        mid = scale(mid, 1 / #ids)
        verts[#verts+1] = add(mid, scale(sub(verts[fan.a], mid), 0.366))
        local c = #verts
        local ring = withArcs(ids)
        local n = #ring
        if segs == 2 and n == #ids * 2 then
          for k = 1, n, 2 do face({ ring[(k - 2) % n + 1], ring[k], ring[k + 1], c }, fan.o) end
        else
          for k = 1, n do face({ ring[k], ring[k % n + 1], c }, fan.o) end
        end
      else
        face(withArcs(ids), fan.o)
      end
    end
  end
  -- tangled input can leave flat or pinched faces: then rather no bevel at all
  local check = {}
  for fi in pairs(added) do check[fi] = true end
  for _, fi in ipairs(flist) do check[fi] = true end
  for fi in pairs(check) do
    local ids, seen = faces[fi].v, {}
    local bad = #ids < 3 or len(newell(verts, ids)) < 1e-7
    for _, vi in ipairs(ids) do bad = bad or seen[vi]; seen[vi] = true end
    if bad then
      mesh.verts, mesh.faces = backup.verts, backup.faces
      return nil
    end
  end
  M.cleanup(mesh)
  return added, w
end

-------------------------------------------------------------------------------
-- animation: an object's pose is { t = {x,y,z}, q = {w,x,y,z}, s = {x,y,z} }
-- around its pivot c: p' = c + t + q * (s * (p - c))
-------------------------------------------------------------------------------
M.quat = {}
local Q = M.quat
function Q.identity() return { 1, 0, 0, 0 } end
function Q.mul(a, b)
  return { a[1]*b[1] - a[2]*b[2] - a[3]*b[3] - a[4]*b[4],
           a[1]*b[2] + a[2]*b[1] + a[3]*b[4] - a[4]*b[3],
           a[1]*b[3] - a[2]*b[4] + a[3]*b[1] + a[4]*b[2],
           a[1]*b[4] + a[2]*b[3] - a[3]*b[2] + a[4]*b[1] }
end
function Q.axisAngle(ax, ang)
  local s = math.sin(ang / 2)
  return { math.cos(ang / 2), ax[1] * s, ax[2] * s, ax[3] * s }
end
function Q.rotate(q, v)
  local w, x, y, z = q[1], q[2], q[3], q[4]
  local tx = 2 * (y * v[3] - z * v[2])
  local ty = 2 * (z * v[1] - x * v[3])
  local tz = 2 * (x * v[2] - y * v[1])
  return { v[1] + w * tx + (y * tz - z * ty), v[2] + w * ty + (z * tx - x * tz), v[3] + w * tz + (x * ty - y * tx) }
end
function Q.slerp(a, b, t)
  local d = a[1]*b[1] + a[2]*b[2] + a[3]*b[3] + a[4]*b[4]
  local bb = b
  if d < 0 then d = -d; bb = { -b[1], -b[2], -b[3], -b[4] } end
  local k0, k1
  if d > 0.9995 then k0, k1 = 1 - t, t
  else
    local th = math.acos(d)
    local sn = math.sin(th)
    k0, k1 = math.sin((1 - t) * th) / sn, math.sin(t * th) / sn
  end
  local r = { a[1]*k0 + bb[1]*k1, a[2]*k0 + bb[2]*k1, a[3]*k0 + bb[3]*k1, a[4]*k0 + bb[4]*k1 }
  local l = math.sqrt(r[1]^2 + r[2]^2 + r[3]^2 + r[4]^2)
  return { r[1]/l, r[2]/l, r[3]/l, r[4]/l }
end

function M.poseIdentity() return { t = { 0, 0, 0 }, q = { 1, 0, 0, 0 }, s = { 1, 1, 1 } } end

function M.posePoint(pose, c, p)
  local d = { (p[1] - c[1]) * pose.s[1], (p[2] - c[2]) * pose.s[2], (p[3] - c[3]) * pose.s[3] }
  local r = Q.rotate(pose.q, d)
  return { c[1] + pose.t[1] + r[1], c[2] + pose.t[2] + r[2], c[3] + pose.t[3] + r[3] }
end

-- keys = { {f = frame, t, q, s}, ... } sorted by frame
-- mode: false = straight, true = ease in/out, "step" = hold until the next key
-- clip (optional) = { from, to, loop }: only the keys inside it count, and
-- with loop the last one flows back into the first
function M.poseAt(keys, frame, mode, clip)
  if not keys or #keys == 0 then return nil end
  local i0, i1 = 1, #keys
  if clip then
    while i0 <= #keys and keys[i0].f < clip.from do i0 = i0 + 1 end
    while i1 >= 1 and keys[i1].f > clip.to do i1 = i1 - 1 end
    if i0 > i1 then i0, i1, clip = 1, #keys, nil end   -- no key in the clip
  end
  local first, last = keys[i0], keys[i1]
  local a, b, fa, fb
  if frame < first.f or frame > last.f then
    if not (clip and clip.loop) or i0 == i1 then return frame < first.f and first or last end
    local n = clip.to - clip.from + 1
    a, b, fa, fb = last, first, last.f, first.f + n
    if frame < first.f then frame = frame + n end
  else
    for i = i0, i1 do
      if keys[i].f == frame then return keys[i] end
      if keys[i].f > frame then a, b = keys[i - 1], keys[i]; fa, fb = a.f, b.f break end
    end
  end
  if mode == "step" then return a end
  local t = (frame - fa) / (fb - fa)
  if mode then t = t * t * (3 - 2 * t) end
  local function lerp3(u, v) return { u[1] + (v[1]-u[1])*t, u[2] + (v[2]-u[2])*t, u[3] + (v[3]-u[3])*t } end
  return { t = lerp3(a.t, b.t), q = Q.slerp(a.q, b.q, t), s = lerp3(a.s, b.s) }
end

-- after transforming the posed object around center `q`:
-- kind "grab" { move }, "rotate" { axis, ang }, "scale" { s = {sx,sy,sz} }
function M.poseCompose(pose, c, op)
  local P = { t = { pose.t[1], pose.t[2], pose.t[3] }, q = { pose.q[1], pose.q[2], pose.q[3], pose.q[4] },
              s = { pose.s[1], pose.s[2], pose.s[3] } }
  if op.kind == "grab" then
    P.t = add(P.t, op.move)
  elseif op.kind == "rotate" then
    local R = Q.axisAngle(op.axis, op.ang)
    local cur = add(c, P.t)
    local moved = add(op.center, Q.rotate(R, sub(cur, op.center)))
    P.t = sub(moved, c)
    P.q = Q.mul(R, P.q)
  elseif op.kind == "scale" then
    local cur = add(c, P.t)
    local d = sub(cur, op.center)
    P.t = sub(add(op.center, { d[1] * op.s[1], d[2] * op.s[2], d[3] * op.s[3] }), c)
    -- in the object's own axes (exact when it is not rotated)
    for k = 1, 3 do
      local ax = { 0, 0, 0 }; ax[k] = 1
      local w = Q.rotate(P.q, ax)   -- local axis k in world
      local f = math.abs(w[1]) * op.s[1] + math.abs(w[2]) * op.s[2] + math.abs(w[3]) * op.s[3]
      local tot = math.abs(w[1]) + math.abs(w[2]) + math.abs(w[3])
      P.s[k] = P.s[k] * (tot > 0 and f / tot or 1)
    end
  end
  return P
end

-------------------------------------------------------------------------------
-- parents. object.parent = uid of another object; object.pivot = the point it
-- turns around (rest space). A pose is relative to the parent: an object's
-- world matrix is parent's world * its own pose, both in rest coordinates, so
-- an object without keys simply follows its parent.
-- matrix = { 9 numbers row by row, then the translation }
-------------------------------------------------------------------------------
M.xf = {}
local XF = M.xf
function XF.mul(A, B)
  local o = {}
  for r = 0, 2 do
    local a1, a2, a3 = A[r*3+1], A[r*3+2], A[r*3+3]
    for c = 1, 3 do o[r*3+c] = a1 * B[c] + a2 * B[3+c] + a3 * B[6+c] end
    o[10+r] = a1 * B[10] + a2 * B[11] + a3 * B[12] + A[10+r]
  end
  return o
end
function XF.apply(A, p)
  local x, y, z = p[1], p[2], p[3]
  return { A[1]*x + A[2]*y + A[3]*z + A[10], A[4]*x + A[5]*y + A[6]*z + A[11], A[7]*x + A[8]*y + A[9]*z + A[12] }
end
function XF.dir(A, p)
  local x, y, z = p[1], p[2], p[3]
  return { A[1]*x + A[2]*y + A[3]*z, A[4]*x + A[5]*y + A[6]*z, A[7]*x + A[8]*y + A[9]*z }
end
function XF.det(A)
  return A[1]*(A[5]*A[9]-A[6]*A[8]) - A[2]*(A[4]*A[9]-A[6]*A[7]) + A[3]*(A[4]*A[8]-A[5]*A[7])
end
function XF.inverse(A)
  local d = XF.det(A)
  if math.abs(d) < 1e-12 then d = 1e-12 end
  local o = { (A[5]*A[9]-A[6]*A[8])/d, (A[3]*A[8]-A[2]*A[9])/d, (A[2]*A[6]-A[3]*A[5])/d,
              (A[6]*A[7]-A[4]*A[9])/d, (A[1]*A[9]-A[3]*A[7])/d, (A[3]*A[4]-A[1]*A[6])/d,
              (A[4]*A[8]-A[5]*A[7])/d, (A[2]*A[7]-A[1]*A[8])/d, (A[1]*A[5]-A[2]*A[4])/d, 0, 0, 0 }
  local t = XF.dir(o, { A[10], A[11], A[12] })
  o[10], o[11], o[12] = -t[1], -t[2], -t[3]
  return o
end
function XF.fromTRS(t, q, s, c)
  local X, Y, Z = Q.rotate(q, { s[1], 0, 0 }), Q.rotate(q, { 0, s[2], 0 }), Q.rotate(q, { 0, 0, s[3] })
  local o = { X[1], Y[1], Z[1], X[2], Y[2], Z[2], X[3], Y[3], Z[3], 0, 0, 0 }
  local d = XF.dir(o, c)
  o[10], o[11], o[12] = c[1] + t[1] - d[1], c[2] + t[2] - d[2], c[3] + t[3] - d[3]
  return o
end
function M.poseMatrix(pose, c) return XF.fromTRS(pose.t, pose.q, pose.s, c) end

function M.isIdentity(A)
  if not A then return true end
  for i = 1, 12 do
    local want = (i == 1 or i == 5 or i == 9) and 1 or 0
    if math.abs(A[i] - want) > 1e-6 then return false end
  end
  return true
end

-- the pose around pivot c that equals matrix A (a skew, which a pose can't
-- hold, is dropped)
function M.matrixPose(A, c)
  local w = XF.apply(A, c)
  local cx, cy = { A[1], A[4], A[7] }, { A[2], A[5], A[8] }
  local cz = { A[3], A[6], A[9] }
  local s = { len(cx), len(cy), len(cz) }
  if XF.det(A) < 0 then s[1] = -s[1] end
  local x = norm(scale(cx, 1 / (s[1] ~= 0 and s[1] or 1)))
  local y = norm(sub(cy, scale(x, dot(x, cy))))
  local z = cross(x, y)
  -- rotation matrix (columns x y z) -> quaternion
  local tr = x[1] + y[2] + z[3]
  local q
  if tr > 0 then
    local k = math.sqrt(tr + 1) * 2
    q = { k / 4, (y[3] - z[2]) / k, (z[1] - x[3]) / k, (x[2] - y[1]) / k }
  elseif x[1] > y[2] and x[1] > z[3] then
    local k = math.sqrt(1 + x[1] - y[2] - z[3]) * 2
    q = { (y[3] - z[2]) / k, k / 4, (y[1] + x[2]) / k, (z[1] + x[3]) / k }
  elseif y[2] > z[3] then
    local k = math.sqrt(1 + y[2] - x[1] - z[3]) * 2
    q = { (z[1] - x[3]) / k, (y[1] + x[2]) / k, k / 4, (z[2] + y[3]) / k }
  else
    local k = math.sqrt(1 + z[3] - x[1] - y[2]) * 2
    q = { (x[2] - y[1]) / k, (z[1] + x[3]) / k, (z[2] + y[3]) / k, k / 4 }
  end
  return { t = sub(w, c), q = q, s = s }
end

-- where an object turns: its own pivot, or the middle of its vertices
function M.pivotOf(mesh, oi)
  local o = mesh.objects[oi]
  if o and o.pivot then return o.pivot end
  local set = M.objectVerts(mesh, { [oi] = true })
  if next(set) == nil then return { 0, 0, 0 } end
  return M.center(mesh, set)
end

function M.parentOf(mesh, oi)
  local uid = mesh.objects[oi] and mesh.objects[oi].parent
  if not uid then return nil end
  for i, o in ipairs(mesh.objects) do if o.uid == uid then return i end end
  return nil
end

function M.isAncestor(mesh, anc, oi)
  local p, guard = M.parentOf(mesh, oi), 0
  while p and guard < 999 do
    if p == anc then return true end
    p = M.parentOf(mesh, p); guard = guard + 1
  end
  return false
end

-- objs (set) plus everything below them
function M.withChildren(mesh, objs)
  local out = {}
  for oi in pairs(objs) do out[oi] = true end
  for oi in ipairs(mesh.objects) do
    if not out[oi] then
      for anc in pairs(objs) do if M.isAncestor(mesh, anc, oi) then out[oi] = true break end end
    end
  end
  return out
end

-- list order for the outliner: { { oi, depth }, ... } children under parents
function M.objectTree(mesh)
  local byUid, kids, roots = {}, {}, {}
  for i, o in ipairs(mesh.objects) do byUid[o.uid or -i] = i end
  for i, o in ipairs(mesh.objects) do
    local p = o.parent and byUid[o.parent]
    if p then kids[p] = kids[p] or {}; table.insert(kids[p], i) else roots[#roots+1] = i end
  end
  local out = {}
  local function add(i, d)
    out[#out+1] = { i, d }
    for _, k in ipairs(kids[i] or {}) do add(k, d + 1) end
  end
  for _, i in ipairs(roots) do add(i, 0) end
  return out
end

-- world matrices from the poses ({ [oi] = pose }); nil = stays at rest
function M.worldMatrices(mesh, poses)
  local W, done, byUid = {}, {}, {}
  for i, o in ipairs(mesh.objects) do byUid[o.uid or -i] = i end
  local function calc(i)
    if done[i] then return W[i] end
    done[i] = true
    local o = mesh.objects[i]
    local p = o.parent and byUid[o.parent]
    local up = p and calc(p) or nil
    local own = poses[i] and M.poseMatrix(poses[i], M.pivotOf(mesh, i)) or nil
    W[i] = (up and own) and XF.mul(up, own) or up or own
    return W[i]
  end
  for i in ipairs(mesh.objects) do calc(i) end
  return W
end

-- vertices of the model with every object moved by its world matrix
function M.poseVerts(mesh, W)
  local verts = {}
  for i, v in ipairs(mesh.verts) do verts[i] = v end
  if next(W) == nil then return verts end
  local seen = {}
  for _, f in ipairs(mesh.faces) do
    local A = W[f.o]
    if A then
      for _, vi in ipairs(f.v) do
        if not seen[vi] then seen[vi] = true; verts[vi] = XF.apply(A, mesh.verts[vi]) end
      end
    end
  end
  return verts
end

function M.opMatrix(op)
  if op.kind == "grab" then return { 1,0,0, 0,1,0, 0,0,1, op.move[1], op.move[2], op.move[3] } end
  if op.kind == "rotate" then
    return XF.fromTRS({ 0, 0, 0 }, Q.axisAngle(op.axis, op.ang), { 1, 1, 1 }, op.center)
  end
  return XF.fromTRS({ 0, 0, 0 }, { 1, 0, 0, 0 }, op.s, op.center)
end

-- scale factors along the world axes, seen along the rotated axes of q
local function axisFactors(q, s)
  local out = {}
  for k = 1, 3 do
    local ax = { 0, 0, 0 }; ax[k] = 1
    local w = Q.rotate(q, ax)
    local a, b, c = math.abs(w[1]), math.abs(w[2]), math.abs(w[3])
    out[k] = (a * s[1] + b * s[2] + c * s[3]) / (a + b + c)
  end
  return out
end

-- a world-space operation as seen by the children of an object with matrix W
function M.opInside(op, W)
  if M.isIdentity(W) then return op end
  local inv = XF.inverse(W)
  if op.kind == "grab" then return { kind = "grab", move = XF.dir(inv, op.move) } end
  local center = XF.apply(inv, op.center)
  local q = M.matrixPose(W, { 0, 0, 0 }).q
  if op.kind == "rotate" then
    return { kind = "rotate", axis = norm(Q.rotate({ q[1], -q[2], -q[3], -q[4] }, op.axis)), ang = op.ang, center = center }
  end
  return { kind = "scale", s = axisFactors(q, op.s), center = center }
end

-- moves the rest shape of the objects in `set` (their pivots too, and their
-- keys, so the animation keeps its look). keysOf(oi) -> list of keys or nil
function M.transformRest(mesh, set, op, keysOf)
  local A = M.opMatrix(op)
  for vi in pairs(M.objectVerts(mesh, set)) do
    local p = XF.apply(A, mesh.verts[vi])
    for k = 1, 3 do   -- quarter turns land exactly on whole pixels again
      local r = math.floor(p[k] + 0.5)
      if math.abs(p[k] - r) < 1e-9 then p[k] = r end
    end
    mesh.verts[vi] = p
  end
  for oi in pairs(set) do
    local o = mesh.objects[oi]
    if o.pivot then o.pivot = XF.apply(A, o.pivot) end
    if op.kind ~= "grab" then
      for _, k in ipairs(keysOf and keysOf(oi) or {}) do
        k.t = XF.dir(A, k.t)
        if op.kind == "rotate" then
          local r = Q.axisAngle(op.axis, op.ang)
          local ri = { r[1], -r[2], -r[3], -r[4] }
          k.q = Q.mul(Q.mul(r, k.q), ri)
          k.s = axisFactors(ri, k.s)
        end
      end
    end
  end
end

-- a pose seen in a mirror across axis 1 (x) or 3 (z)
function M.mirrorPose(p, axis)
  if axis == 3 then
    return { t = { p.t[1], p.t[2], -p.t[3] }, q = { p.q[1], -p.q[2], -p.q[3], p.q[4] }, s = { p.s[1], p.s[2], p.s[3] } }
  end
  return { t = { -p.t[1], p.t[2], p.t[3] }, q = { p.q[1], p.q[2], -p.q[3], -p.q[4] }, s = { p.s[1], p.s[2], p.s[3] } }
end

-------------------------------------------------------------------------------
-- modeling operations. They all mutate `mesh` and return the new selection.
-------------------------------------------------------------------------------

-- Extrude selected faces as one region. Returns new face selection + extrude
-- direction (nil when the faces point in opposite directions).
function M.extrude(mesh, sel)
  local faces = {}
  for fi in pairs(sel.faces) do if mesh.faces[fi] then faces[#faces+1] = fi end end
  if #faces == 0 then return nil end
  table.sort(faces)

  -- undirected edges inside the region -> { face, corner } uses
  local uses = {}
  for _, fi in ipairs(faces) do
    local f = mesh.faces[fi]
    for k = 1, #f.v do
      local kk = M.ekey(f.v[k], f.v[k % #f.v + 1])
      uses[kk] = uses[kk] or {}
      table.insert(uses[kk], { fi, k })
    end
  end

  -- duplicate region vertices. Where two parts of the region touch in a single
  -- vertex each part gets its own copy, so the walls stay apart.
  local parent = {}
  local function find(x)
    while parent[x] and parent[x] ~= x do x = parent[x] end
    return x
  end
  for _, u in pairs(uses) do
    for i = 2, #u do
      for e = 0, 1 do
        local f, g = mesh.faces[u[1][1]].v, mesh.faces[u[i][1]].v
        local k1 = (u[1][2] - 1 + e) % #f + 1
        local vi, k2 = f[k1], nil
        for k, x in ipairs(g) do if x == vi then k2 = k end end
        local a, b = find(u[1][1] * 4096 + k1), find(u[i][1] * 4096 + k2)
        if a ~= b then parent[b] = a end
      end
    end
  end
  local dup, cap = {}, {}
  for _, fi in ipairs(faces) do
    cap[fi] = {}
    for k, vi in ipairs(mesh.faces[fi].v) do
      local r = find(fi * 4096 + k)
      if not dup[r] then
        local v = mesh.verts[vi]
        mesh.verts[#mesh.verts+1] = { v[1], v[2], v[3] }
        dup[r] = #mesh.verts
      end
      cap[fi][k] = dup[r]
    end
  end

  -- side walls along boundary edges (direction taken from the face winding)
  local dir = { 0, 0, 0 }
  for _, fi in ipairs(faces) do
    local f = mesh.faces[fi]
    dir = add(dir, M.faceNormal(mesh, f))
    for k = 1, #f.v do
      local j = k % #f.v + 1
      if #uses[M.ekey(f.v[k], f.v[j])] == 1 then
        mesh.faces[#mesh.faces+1] = { v = { f.v[k], f.v[j], cap[fi][j], cap[fi][k] }, o = f.o }
      end
    end
  end
  -- move the cap onto the new vertices (UVs stay: the painting moves with the cap)
  for _, fi in ipairs(faces) do mesh.faces[fi].v = cap[fi] end

  local nsel = {}
  for _, fi in ipairs(faces) do nsel[fi] = true end
  -- vertices inside the region have no wall and are not used any more
  M.cleanup(mesh)
  return nsel, len(dir) > 1e-3 and norm(dir) or nil
end

-- Duplicate selected faces (new independent vertices). Returns new face selection.
function M.duplicate(mesh, sel)
  local faces = {}
  for fi in pairs(sel.faces) do if mesh.faces[fi] then faces[#faces+1] = fi end end
  table.sort(faces)
  local dup, nsel = {}, {}
  for _, fi in ipairs(faces) do
    local f = mesh.faces[fi]
    local nf = { v = {}, o = f.o }
    for k, vi in ipairs(f.v) do
      if not dup[vi] then
        local v = mesh.verts[vi]
        mesh.verts[#mesh.verts+1] = { v[1], v[2], v[3] }
        dup[vi] = #mesh.verts
      end
      nf.v[k] = dup[vi]
    end
    if f.uv then
      nf.uv = {}
      for k, uv in ipairs(f.uv) do nf.uv[k] = { uv[1], uv[2] } end
    end
    mesh.faces[#mesh.faces+1] = nf
    nsel[#mesh.faces] = true
  end
  return nsel
end

-- Delete: face mode deletes faces; edge mode faces using a selected edge;
-- vertex mode faces that use a selected vertex.
function M.delete(mesh, sel)
  local keep = {}
  for fi, f in ipairs(mesh.faces) do
    local kill = false
    if sel.mode == "face" then
      kill = sel.faces[fi] == true
    elseif sel.mode == "edge" then
      local n = #f.v
      for k = 1, n do
        if sel.edges[M.ekey(f.v[k], f.v[k % n + 1])] then kill = true break end
      end
    else
      for _, vi in ipairs(f.v) do if sel.verts[vi] then kill = true break end end
    end
    if not kill then keep[#keep+1] = f end
  end
  mesh.faces = keep
  M.cleanup(mesh)
end

-- splits the given faces (set of face indices) into triangles (also concave
-- ones); UVs are kept, so the texture does not move. taken = { [edge] = true }:
-- more edges that must not be made
function M.triangulate(mesh, faceSet, taken)
  local out = {}
  local add = {}
  local list = {}
  for fi in pairs(faceSet) do if mesh.faces[fi] then list[#list+1] = fi end end
  -- faces with a dent have less choice where to cut: they go first
  local dent = {}
  for _, fi in ipairs(list) do
    local v = mesh.faces[fi].v
    local N, n = newell(mesh.verts, v), #v
    for k = 1, n do
      if n > 3 and dot(triCross(mesh.verts, v[k], v[k % n + 1], v[(k + 1) % n + 1]), N) <= 1e-9 then dent[fi] = true break end
    end
  end
  table.sort(list, function(a, b)
    if (dent[a] or false) ~= (dent[b] or false) then return dent[a] or false end
    return a < b
  end)
  local exists = {}
  for _, key in ipairs(M.edgeList(mesh)) do exists[key] = true end
  for key in pairs(taken or {}) do exists[key] = true end
  local function avoid(a, b) return exists[M.ekey(a, b)] end
  for _, fi in ipairs(list) do
    local f = mesh.faces[fi]
    out[fi] = true
    if #f.v > 3 then
      local v, uv = f.v, f.uv
      for i, t in ipairs(earClip(mesh.verts, v, avoid)) do
        for k = 1, 3 do exists[M.ekey(v[t[k]], v[t[k % 3 + 1]])] = true end
        local nf = { v = { v[t[1]], v[t[2]], v[t[3]] }, o = f.o }
        if uv then
          nf.uv = {}
          for k = 1, 3 do nf.uv[k] = { uv[t[k]][1], uv[t[k]][2] } end
        end
        for key, val in pairs(f) do if nf[key] == nil and key ~= "v" and key ~= "uv" then nf[key] = val end end
        if i == 1 then mesh.faces[fi] = nf else add[#add+1] = nf end
      end
    end
  end
  for _, nf in ipairs(add) do mesh.faces[#mesh.faces+1] = nf; out[#mesh.faces] = true end
  return out
end

function M.flip(mesh, sel)
  local any = next(sel.faces) ~= nil
  for fi, f in ipairs(mesh.faces) do
    if (not any) or sel.faces[fi] then
      local nv, nuv = {}, f.uv and {} or nil
      for k = #f.v, 1, -1 do
        nv[#nv+1] = f.v[k]
        if f.uv then nuv[#nuv+1] = f.uv[k] end
      end
      f.v, f.uv = nv, nuv
    end
  end
end

-- Merge selected vertices at their center. Returns true and the vertex they
-- became (nil when no face uses it any more).
function M.merge(mesh, set)
  local ids = {}
  for vi in pairs(set) do if mesh.verts[vi] then ids[#ids+1] = vi end end
  if #ids < 2 then return false end
  table.sort(ids)
  local target = ids[1]
  mesh.verts[target] = M.center(mesh, set)
  local touched = {}
  for fi, f in ipairs(mesh.faces) do
    local hitF = false
    for _, vi in ipairs(f.v) do if set[vi] then hitF = true break end end
    if hitF then
      touched[fi] = true
      local nv, nuv = {}, f.uv and {} or nil
      for k, vi in ipairs(f.v) do
        local t = set[vi] and target or vi
        if nv[#nv] ~= t then
          nv[#nv+1] = t
          if nuv then nuv[#nuv+1] = f.uv[k] end
        end
      end
      if #nv > 1 and nv[1] == nv[#nv] then
        table.remove(nv)
        if nuv then table.remove(nuv) end
      end
      f.v, f.uv = nv, nuv
    end
  end
  M.tidyFaces(mesh, touched)
  return true, M.cleanup(mesh)[target]
end

-- Make a face from selected vertices. Open edges between them give the order
-- (also around a corner); otherwise they are sorted around their center. The
-- new face continues the winding of its neighbours, or faces `viewDir`.
function M.makeFace(mesh, set, viewDir, oi)
  local ids = {}
  for vi in pairs(set) do ids[#ids+1] = vi end
  if #ids < 3 then return nil end
  table.sort(ids)
  -- half edges between the selected vertices
  local half, uses, deg = {}, {}, {}
  for _, f in ipairs(mesh.faces) do
    local n, inside = #f.v, 0
    for k = 1, n do
      local a, b = f.v[k], f.v[k % n + 1]
      if set[a] then inside = inside + 1 end
      if set[a] and set[b] then
        half[a * EK + b] = true
        uses[M.ekey(a, b)] = (uses[M.ekey(a, b)] or 0) + 1
      end
    end
    if inside == #ids and n == #ids then return nil, "There is a face already" end
  end
  local link = {}
  for key, c in pairs(uses) do
    if c == 1 then
      local a, b = M.edgeVerts(key)
      link[a] = link[a] or {}; table.insert(link[a], b)
      link[b] = link[b] or {}; table.insert(link[b], a)
    end
  end
  local loop
  do
    local ok = true
    for _, vi in ipairs(ids) do if not link[vi] or #link[vi] ~= 2 then ok = false end end
    if ok then
      loop = { ids[1] }
      local prev, cur = ids[1], link[ids[1]][1]
      while cur ~= ids[1] and #loop <= #ids do
        loop[#loop+1] = cur
        local nx = link[cur][1] == prev and link[cur][2] or link[cur][1]
        prev, cur = cur, nx
      end
      if #loop ~= #ids then loop = nil end
    end
  end
  if loop then ids = loop
  else
    local c = M.center(mesh, set)
    -- plane normal: largest cross product among spokes
    local n = { 0, 0, 0 }
    for i = 1, #ids do
      for j = i + 1, #ids do
        local cr = cross(sub(mesh.verts[ids[i]], c), sub(mesh.verts[ids[j]], c))
        if dot(cr, cr) > dot(n, n) + 1e-9 then n = cr end
      end
    end
    n = norm(n)
    if len(n) < 0.5 then return nil, "Those vertices are on one line" end
    local u
    for _, vi in ipairs(ids) do
      local d = sub(mesh.verts[vi], c)
      if not u or len(d) > len(u) then u = d end
    end
    u = norm(u)
    local v = cross(n, u)
    local ang = {}
    for _, vi in ipairs(ids) do
      local p = sub(mesh.verts[vi], c)
      ang[vi] = math.atan(dot(p, v), dot(p, u))
    end
    table.sort(ids, function(a, b)
      if ang[a] ~= ang[b] then return ang[a] < ang[b] end
      return a < b
    end)
  end
  if len(newell(mesh.verts, ids)) < 1e-6 then return nil, "Those vertices are on one line" end
  -- which way round: against the faces next to it, or towards the camera
  local vote = 0
  for k = 1, #ids do
    local a, b = ids[k], ids[k % #ids + 1]
    if half[a * EK + b] then vote = vote - 1 end
    if half[b * EK + a] then vote = vote + 1 end
  end
  if vote == 0 and viewDir and dot(newell(mesh.verts, ids), viewDir) > 0 then vote = -1 end
  if vote < 0 then
    local r = {}
    for k = #ids, 1, -1 do r[#r+1] = ids[k] end
    ids = r
  end
  addPoly(mesh, ids, nil, oi or 1)
  return #mesh.faces
end

-------------------------------------------------------------------------------
-- UV: pixel-perfect per-face islands, 1 unit = 1 texel
-------------------------------------------------------------------------------

-- project a face to its own plane; returns local 2D coords (min at 0,0) and size
function M.projectFace(mesh, f)
  local n = M.faceNormal(mesh, f)
  local ua, va
  local steep = math.abs(n[2])
  -- how much of the outline runs along the pixel grid with this u axis
  local function aligned(u, v)
    local sum, c = 0, #f.v
    for k = 1, c do
      local e = sub(mesh.verts[f.v[k % c + 1]], mesh.verts[f.v[k]])
      local l = len(e)
      if l > 1e-6 and math.min(math.abs(dot(e, u)), math.abs(dot(e, v))) < 2e-3 * l then sum = sum + l end
    end
    return sum
  end
  -- walls and slopes: "up" on the texture is up the face
  local function slope()
    local u = norm(cross({ 0, 1, 0 }, n))
    return u, scale(norm(cross(n, u)), -1)
  end
  if steep > 0.95 then
    -- floors and ceilings: like seen from above (world X to the right)
    ua = norm(sub({ 1, 0, 0 }, scale(n, n[1])))
    va = scale(cross(n, ua), -1)
    if aligned(ua, va) < 1e-3 then
      local su, sv
      if steep < 0.9999 then su, sv = slope() end
      if su and aligned(su, sv) > 0 then ua, va = su, sv
      elseif steep >= 0.9999 then
        -- turned in the plane: line up with the longest edge
        local best, bl = nil, 1e-3
        for k = 1, #f.v do
          local e = sub(mesh.verts[f.v[k % #f.v + 1]], mesh.verts[f.v[k]])
          if len(e) > bl + 1e-3 then best, bl = e, len(e) end
        end
        if best then
          local a, b = dot(best, ua), dot(best, va)
          -- by the smallest turn
          while math.abs(b) > math.abs(a) + 1e-6 or a < 0 do a, b = b, -a end
          local l = math.sqrt(a * a + b * b)
          a, b = a / l, b / l
          ua, va = add(scale(ua, a), scale(va, b)), add(scale(ua, -b), scale(va, a))
        end
      end
    end
  else
    ua, va = slope()
  end
  local pts = {}
  local minu, minv, maxu, maxv = math.huge, math.huge, -math.huge, -math.huge
  for k, vi in ipairs(f.v) do
    local p = mesh.verts[vi]
    local u, v = dot(p, ua), dot(p, va)
    pts[k] = { u, v }
    minu, minv = math.min(minu, u), math.min(minv, v)
    maxu, maxv = math.max(maxu, u), math.max(maxv, v)
  end
  -- seen from outside the face the texture must not be mirrored: faces
  -- wound counter-clockwise have a negative area with the image's y down
  local area = 0
  for k = 1, #pts do
    local p, q = pts[k], pts[k % #pts + 1]
    area = area + p[1] * q[2] - q[1] * p[2]
  end
  if area > 0 then
    for _, p in ipairs(pts) do p[1] = -p[1] end
    minu, maxu = -maxu, -minu
    ua = scale(ua, -1)
  end
  for _, p in ipairs(pts) do p[1] = p[1] - minu; p[2] = p[2] - minv end
  local w = math.max(1, math.ceil(maxu - minu - 1e-4))
  local h = math.max(1, math.ceil(maxv - minv - 1e-4))
  return pts, w, h, ua, va
end

-- integer bounds of the UVs a face already has
function M.isForeignUV(f)
  for _, uv in ipairs(f.uv or {}) do
    if math.abs(uv[1] - math.floor(uv[1] + 0.5)) > 1e-3 or math.abs(uv[2] - math.floor(uv[2] + 0.5)) > 1e-3 then
      return true
    end
  end
  return false
end

function M.uvRect(f)
  if not f.uv then return nil end
  local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
  for _, uv in ipairs(f.uv) do
    x0, y0 = math.min(x0, uv[1]), math.min(y0, uv[2])
    x1, y1 = math.max(x1, uv[1]), math.max(y1, uv[2])
  end
  x0, y0 = math.floor(x0 + 1e-4), math.floor(y0 + 1e-4)
  x1, y1 = math.ceil(x1 - 1e-4), math.ceil(y1 - 1e-4)
  return { x = x0, y = y0, w = math.max(1, x1 - x0), h = math.max(1, y1 - y0) }
end

-------------------------------------------------------------------------------
-- Unwrap: faces of a box-like object are unfolded into connected islands
-- (a cube becomes a cross), then all islands are packed tightly.
--   1 unit = 1 texel, every island stays on whole pixels.
-------------------------------------------------------------------------------
local floor, abs = math.floor, math.abs

local function isInt(x) return abs(x - floor(x + 0.5)) < 1e-3 end

local function signedArea(pts)
  local a = 0
  for k = 1, #pts do
    local p, q = pts[k], pts[k % #pts + 1]
    a = a + p[1] * q[2] - q[1] * p[2]
  end
  return a / 2
end

local function ptsRect(pts)
  local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
  for _, p in ipairs(pts) do
    x0, y0 = math.min(x0, p[1]), math.min(y0, p[2])
    x1, y1 = math.max(x1, p[1]), math.max(y1, p[2])
  end
  x0, y0 = floor(x0 + 1e-4), floor(y0 + 1e-4)
  x1, y1 = math.ceil(x1 - 1e-4), math.ceil(y1 - 1e-4)
  return { x = x0, y = y0, w = math.max(1, x1 - x0), h = math.max(1, y1 - y0) }
end

-- texels a polygon touches, as one run per row: { {x, y, w, h = 1}, ... }
function M.cover(pts)
  local y0, y1 = math.huge, -math.huge
  for _, p in ipairs(pts) do y0 = math.min(y0, p[2]); y1 = math.max(y1, p[2]) end
  y0, y1 = floor(y0 + 1e-4), math.ceil(y1 - 1e-4) - 1
  if y1 < y0 then y1 = y0 end
  local runs = {}
  local n = #pts
  for y = y0, y1 do
    local lo, hi = y + 1e-4, y + 1 - 1e-4
    local xmin, xmax = math.huge, -math.huge
    for k = 1, n do
      local p, q = pts[k], pts[k % n + 1]
      -- clip the edge to the row band
      local ay, by = p[2], q[2]
      local t0, t1 = 0, 1
      if math.abs(by - ay) < 1e-9 then
        if ay < lo - 1e-4 or ay > hi + 1e-4 then t0, t1 = 1, 0 end
      else
        local ta, tb = (lo - ay) / (by - ay), (hi - ay) / (by - ay)
        if ta > tb then ta, tb = tb, ta end
        t0, t1 = math.max(0, ta), math.min(1, tb)
      end
      if t0 <= t1 then
        local xa = p[1] + (q[1] - p[1]) * t0
        local xb = p[1] + (q[1] - p[1]) * t1
        xmin = math.min(xmin, xa, xb); xmax = math.max(xmax, xa, xb)
      end
    end
    if xmin <= xmax then
      local x0, x1 = floor(xmin + 1e-4), math.ceil(xmax - 1e-4)
      if x1 <= x0 then x1 = x0 + 1 end
      runs[#runs+1] = { x = x0, y = y, w = x1 - x0, h = 1 }
    end
  end
  return runs
end

-- (remembered per face; the result is shared: do not change it)
local coverCache = setmetatable({}, { __mode = "k" })
function M.faceCover(f)
  local uv = f.uv
  if not uv then return {} end
  local c = coverCache[uv]
  local n = #uv
  if c and #c.key == 2 * n then
    local key, same = c.key, true
    for k = 1, n do
      if key[2 * k - 1] ~= uv[k][1] or key[2 * k] ~= uv[k][2] then same = false break end
    end
    if same then return c.runs end
  end
  c = { key = {}, runs = M.cover(uv) }
  for k = 1, n do c.key[2 * k - 1], c.key[2 * k] = uv[k][1], uv[k][2] end
  coverCache[uv] = c
  return c.runs
end

-- the 2D transform that puts edge (a2 -> b2) of a new face onto (a1 -> b1);
-- only quarter turns (keeps pixels on the grid). nil if impossible.
-- Returns the function and the turn (0..3); `free` also allows slanted edges.
local QUARTER = { { 1, 0 }, { 0, 1 }, { -1, 0 }, { 0, -1 } }
local function edgeXform(a1, b1, a2, b2, free)
  local d1x, d1y = b1[1] - a1[1], b1[2] - a1[2]
  local d2x, d2y = b2[1] - a2[1], b2[2] - a2[2]
  if not free and not ((abs(d1x) < 1e-4 or abs(d1y) < 1e-4) and (abs(d2x) < 1e-4 or abs(d2y) < 1e-4)) then return nil end
  -- rotations by 0/90/180/270: (x,y) -> (c*x - s*y, s*x + c*y)
  for q = 1, 4 do
    local c, sn = QUARTER[q][1], QUARTER[q][2]
    local rx, ry = c * d2x - sn * d2y, sn * d2x + c * d2y
    if abs(rx - d1x) < 1e-3 and abs(ry - d1y) < 1e-3 then
      local ax, ay = c * a2[1] - sn * a2[2], sn * a2[1] + c * a2[2]
      local tx, ty = a1[1] - ax, a1[2] - ay
      return function(p) return { c * p[1] - sn * p[2] + tx, sn * p[1] + c * p[2] + ty } end, q - 1
    end
  end
  return nil
end

-- A face laid flat on whole pixels: corners are rounded so that every edge
-- along the pixel grid is as long as its 3D length rounded (faces sharing an
-- edge then agree on it, and equal faces come out equal).
-- Returns pts (min corner at 0,0; never mirrored), w, h.
function M.snapFace(mesh, f)
  local raw = M.projectFace(mesh, f)
  local n = #raw
  -- points in the middle of a straight edge (left by cuts next door) are not
  -- rounded: they stay in proportion between the corners
  if n > 3 then
    local corner, count = {}, 0
    for k = 1, n do
      local a, b, c = raw[(k - 2) % n + 1], raw[k], raw[k % n + 1]
      local ux, uy, wx, wy = b[1] - a[1], b[2] - a[2], c[1] - b[1], c[2] - b[2]
      local cr = ux * wy - uy * wx
      corner[k] = abs(cr) > 1e-3 * math.sqrt((ux * ux + uy * uy) * (wx * wx + wy * wy)) or ux * wx + uy * wy < 0
      if corner[k] then count = count + 1 end
    end
    if count < n and count >= 3 then
      local g, at = { v = {} }, {}
      for k = 1, n do if corner[k] then g.v[#g.v+1] = f.v[k]; at[#at+1] = k end end
      -- (the reduced polygon has the same plane, so the same axes)
      local pts, w, h = M.snapFace(mesh, g)
      local out = {}
      for i, k in ipairs(at) do
        local k2 = at[i % #at + 1]
        out[k] = pts[i]
        local P, Q = pts[i], pts[i % #at + 1]
        local dx, dy = raw[k2][1] - raw[k][1], raw[k2][2] - raw[k][2]
        local ll = dx * dx + dy * dy
        local j = k % n + 1
        while j ~= k2 do
          local t = ll > 1e-12 and ((raw[j][1] - raw[k][1]) * dx + (raw[j][2] - raw[k][2]) * dy) / ll or 0
          out[j] = { P[1] + (Q[1] - P[1]) * t, P[2] + (Q[2] - P[2]) * t }
          j = j % n + 1
        end
      end
      return out, w, h
    end
  end
  local out = {}
  for k = 1, n do out[k] = {} end
  for ax = 1, 2 do
    local other = 3 - ax
    -- corners at the same height (or column) move together
    local level, vals = {}, {}
    for k = 1, n do
      local v = raw[k][ax]
      for i, q in ipairs(vals) do if abs(q - v) < 2e-3 then level[k] = i break end end
      if not level[k] then vals[#vals+1] = v; level[k] = #vals end
    end
    local edges = {}
    for k = 1, n do
      local j = k % n + 1
      local d = raw[j][ax] - raw[k][ax]
      if abs(raw[j][other] - raw[k][other]) < 2e-3 and abs(d) > 2e-3 then
        edges[#edges+1] = d > 0 and { level[k], level[j], d, k } or { level[j], level[k], -d, k }
      end
    end
    table.sort(edges, function(a, b) if abs(a[3] - b[3]) > 1e-3 then return a[3] > b[3] end return a[4] < b[4] end)
    local pos = {}
    for _, e in ipairs(edges) do
      local L = math.max(1, floor(e[3] + 0.5 - 1e-4))
      local a, b = e[1], e[2]
      if not pos[a] and not pos[b] then
        pos[a] = floor((vals[a] + vals[b]) / 2 - L / 2 + 0.5 - 1e-3)
        pos[b] = pos[a] + L
      elseif pos[a] and not pos[b] then pos[b] = pos[a] + L
      elseif pos[b] and not pos[a] then pos[a] = pos[b] - L end
    end
    local lo, hi, hiV = math.huge, -math.huge, -math.huge
    for i, v in ipairs(vals) do
      pos[i] = pos[i] or floor(v + 0.5 - 1e-3)
      lo, hi, hiV = math.min(lo, pos[i]), math.max(hi, pos[i]), math.max(hiV, v)
    end
    if hi == lo then
      -- thinner than a pixel: gets one anyway, so it can be painted
      for i, v in ipairs(vals) do if v >= hiV - 1e-9 and #vals > 1 then pos[i] = hi + 1 end end
    end
    for k = 1, n do out[k][ax] = pos[level[k]] - lo end
  end
  local ok = signedArea(out) <= -0.5 + 1e-9
  if ok then
    -- a convex face must stay convex
    local convex = true
    for pass = 1, 2 do
      local p = pass == 1 and raw or out
      for k = 1, n do
        local a, b, c = p[k], p[k % n + 1], p[(k + 1) % n + 1]
        local cr = (b[1] - a[1]) * (c[2] - b[2]) - (b[2] - a[2]) * (c[1] - b[1])
        if cr > 1e-6 then if pass == 1 then convex = false elseif convex then ok = false end end
      end
    end
  end
  if not ok then out = raw end
  local w, h = 1, 1
  for _, p in ipairs(out) do w = math.max(w, math.ceil(p[1] - 1e-4)); h = math.max(h, math.ceil(p[2] - 1e-4)) end
  return out, w, h
end

-- do the UVs still show the face at 1 pixel per unit? (edge and diagonal
-- lengths, give or take the rounding to whole pixels)
-- pos: other positions for some vertices ({ [vi] = {x, y, z} })
function M.uvFits(mesh, f, pos)
  local n = #f.v
  pos = pos or {}
  if not f.uv or #f.uv ~= n then return false end
  for i = 1, n - 1 do
    for j = i + 1, n do
      local a, b = f.v[i], f.v[j]
      local p, q = pos[a] or mesh.verts[a], pos[b] or mesh.verts[b]
      local l3 = len(sub(p, q))
      local du, dv = f.uv[j][1] - f.uv[i][1], f.uv[j][2] - f.uv[i][2]
      local e = abs(math.sqrt(du * du + dv * dv) - l3)
      local tol = 1.45
      if abs(du) < 1e-3 or abs(dv) < 1e-3 then
        tol = isInt(l3) and 0.02 or 0.98
        if l3 < 1 then tol = 1.02 end
      end
      if e > tol then return false end
    end
  end
  return true
end

-- rows of pixels as few runs as possible (sorted, no overlaps)
local function mergeRuns(runs)
  table.sort(runs, function(a, b) if a.y ~= b.y then return a.y < b.y end return a.x < b.x end)
  local out, cur = {}, nil
  for _, r in ipairs(runs) do
    if cur and cur.y == r.y and r.x <= cur.x + cur.w then
      cur.w = math.max(cur.w, r.x + r.w - cur.x)
    else
      cur = { x = r.x, y = r.y, w = r.w, h = 1 }
      out[#out+1] = cur
    end
  end
  return out
end

-- pixel cells of a list of polygons: conservative cover, or (core) only the
-- pixels whose center is inside
local function addCells(cells, pts, core)
  for _, r in ipairs(M.cover(pts)) do
    if core then
      local n, cy = #pts, r.y + 0.5
      for x = r.x, r.x + r.w - 1 do
        local cx, neg, pos = x + 0.5, false, false
        for k = 1, n do
          local p, q = pts[k], pts[k % n + 1]
          local c = (q[1] - p[1]) * (cy - p[2]) - (q[2] - p[2]) * (cx - p[1])
          if c > -1e-6 and c < 1e-6 then pos, neg = true, true
          elseif c > 0 then pos = true else neg = true end
        end
        if not (pos and neg) then cells[r.y * 65536 + x] = true end
      end
    else
      for x = r.x, r.x + r.w - 1 do cells[r.y * 65536 + x] = true end
    end
  end
end

-- finishes an island: corner at (0, 0), cover runs, size
local function finishIsland(isl)
  table.sort(isl.faces)
  local runs = {}
  local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
  for _, fi in ipairs(isl.faces) do
    for _, r in ipairs(M.cover(isl.pts[fi])) do
      runs[#runs+1] = r
      x0, y0 = math.min(x0, r.x), math.min(y0, r.y)
      x1, y1 = math.max(x1, r.x + r.w), math.max(y1, r.y + 1)
    end
  end
  for _, r in ipairs(runs) do r.x, r.y = r.x - x0, r.y - y0 end
  for fi, pts in pairs(isl.pts) do
    local t = {}
    for k, p in ipairs(pts) do t[k] = { p[1] - x0, p[2] - y0 } end
    isl.pts[fi] = t
  end
  isl.rects = mergeRuns(runs)
  isl.w, isl.h = x1 - x0, y1 - y0
  isl.x0, isl.y0 = x0, y0
  return isl
end

-- Unfolds the given faces (all of one object) into islands.
-- Neighbours are joined in order of how flat their shared edge is (Kruskal):
-- a cylinder's side becomes one strip, a sphere becomes gores, a cube a cross.
-- Joins only quarter-turn (keeps pixels square) and never overlap.
-- opt: separate = no joins, minDot = sharpest edge to join over,
--      wallCap = also join upright walls side by side up to this width
-- Returns a list of islands: { faces = {fi...}, pts = {fi -> pts}, rects = runs, w, h }
local function buildIslands(mesh, fis, maxSize, opt)
  local minDot = opt.minDot or -0.5
  local islOf = {}
  local normal, wall = {}, {}
  local edgeFaces, edgeList = {}, {}
  for _, fi in ipairs(fis) do
    local f = mesh.faces[fi]
    local pts, w, h
    if opt.given and opt.given[fi] then
      pts = opt.given[fi]
      local r = ptsRect(pts)
      w, h = r.w, r.h
    else pts, w, h = M.snapFace(mesh, f) end
    local nrm = M.faceNormal(mesh, f)
    normal[fi] = nrm
    wall[fi] = abs(nrm[2]) < 0.3
    islOf[fi] = { faces = { fi }, pts = { [fi] = pts }, up = w * h * (1.01 - abs(nrm[2])), flat = abs(nrm[2]) > 0.95 }
    local n = #f.v
    for k = 1, n do
      local key = M.ekey(f.v[k], f.v[k % n + 1])
      local l = edgeFaces[key]
      if not l then l = {}; edgeFaces[key] = l; edgeList[#edgeList+1] = l end
      l[#l+1] = fi; l[#l+1] = k
    end
  end

  -- a flat surface cut into several faces (loop cuts, subdivide, triangles)
  -- is laid out as one: its outline is whole pixels, the cuts fall where they
  -- are, so no row or column of pixels is lost between the parts
  if not opt.separate then
    local plane = {}
    for _, l in ipairs(edgeList) do
      if #l == 4 and l[1] ~= l[3] and dot(normal[l[1]], normal[l[3]]) > 0.99999 then
        for q = 1, 3, 2 do
          local t = plane[l[q]]
          if not t then t = {}; plane[l[q]] = t end
          t[#t+1] = l[4 - q]
        end
      end
    end
    local done = {}
    for _, root in ipairs(fis) do
      if plane[root] and not done[root] and not opt.given then
        local list, i = { root }, 1
        done[root] = true
        while list[i] do
          for _, gi in ipairs(plane[list[i]] or {}) do
            if not done[gi] then done[gi] = true; list[#list+1] = gi end
          end
          i = i + 1
        end
        -- the axes of the biggest part
        local bestA, ua, va, sum = 0, nil, nil, 0
        local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
        for _, fi in ipairs(list) do
          local pts, _, _, u, v = M.projectFace(mesh, mesh.faces[fi])
          local a = abs(signedArea(pts))
          sum = sum + a
          if a > bestA + 1e-6 then bestA, ua, va = a, u, v end
        end
        if ua then
          local all = {}
          for _, fi in ipairs(list) do
            local pts = {}
            for k, vi in ipairs(mesh.faces[fi].v) do
              local p = mesh.verts[vi]
              local x, y = dot(p, ua), dot(p, va)
              pts[k] = { x, y }
              x0, y0, x1, y1 = math.min(x0, x), math.min(y0, y), math.max(x1, x), math.max(y1, y)
            end
            all[fi] = pts
          end
          local w, h = x1 - x0, y1 - y0
          -- (other flat shapes too, when their size is whole pixels anyway)
          local whole = isInt(w) and isInt(h) and sum < w * h * 1.001
          if w > 1e-3 and h > 1e-3 and (whole or abs(w * h - sum) < 0.004 * w * h)
            and w <= maxSize and h <= maxSize then
            local W = math.max(1, floor(w + 0.5 - 1e-3))
            local H = math.max(1, floor(h + 0.5 - 1e-3))
            local isl = { faces = list, pts = all, up = W * H * (1.01 - abs(normal[root][2])), flat = islOf[root].flat }
            for _, pts in pairs(all) do
              for _, p in ipairs(pts) do
                p[1], p[2] = (p[1] - x0) * W / w, (p[2] - y0) * H / h
                -- (float noise on the grid lines)
                for ax = 1, 2 do if isInt(p[ax]) then p[ax] = floor(p[ax] + 0.5) end end
              end
            end
            for _, fi in ipairs(list) do islOf[fi] = isl end
          end
        end
      end
    end
  end

  local function join(c, wallsOnly)
    local A, B = islOf[c.fa], islOf[c.fb]
    if A == B then return end
    local fa, fb, ka, kb = c.fa, c.fb, c.ka, c.kb
    -- the more upright part keeps its orientation
    if B.up > A.up + 1e-6 then A, B, fa, fb, ka, kb = B, A, fb, fa, kb, ka end
    local va, vb = mesh.faces[fa].v, mesh.faces[fb].v
    local ap, bp = A.pts[fa], B.pts[fb]
    local a2, b2 = kb, kb % #vb + 1
    if vb[a2] == va[ka] then a2, b2 = kb, kb % #vb + 1 else a2, b2 = b2, a2 end
    -- slanted edges only match between coplanar faces (a split quad)
    local flat = c.d > 0.9999
    local xf, turn = edgeXform(ap[ka], ap[ka % #va + 1], bp[a2], bp[b2], flat)
    if not xf or (wallsOnly and turn ~= 0) then return end
    local p, q = ap[ka], ap[ka % #va + 1]
    local core = abs(p[1] - q[1]) > 1e-3 and abs(p[2] - q[2]) > 1e-3
    local moved = {}
    local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
    local function grow(pts)
      for _, u in ipairs(pts) do
        x0, y0 = math.min(x0, u[1]), math.min(y0, u[2])
        x1, y1 = math.max(x1, u[1]), math.max(y1, u[2])
      end
    end
    for _, fi in ipairs(B.faces) do
      local t = {}
      for k, u in ipairs(B.pts[fi]) do t[k] = xf(u) end
      moved[fi] = t
      grow(t)
    end
    for _, fi in ipairs(A.faces) do grow(A.pts[fi]) end
    if x1 - x0 > maxSize or y1 - y0 > maxSize then return end
    if wallsOnly and x1 - x0 > opt.wallCap then return end
    local slot = core and "core" or "cells"
    if not A[slot] then
      A[slot] = {}
      for _, fi in ipairs(A.faces) do addCells(A[slot], A.pts[fi], core) end
    end
    local cb = {}
    for _, fi in ipairs(B.faces) do addCells(cb, moved[fi], core) end
    local ca = A[slot]
    for key in pairs(cb) do if ca[key] then return end end
    for _, fi in ipairs(B.faces) do
      A.pts[fi] = moved[fi]
      A.faces[#A.faces+1] = fi
      islOf[fi] = A
    end
    for key in pairs(cb) do ca[key] = true end
    A[core and "cells" or "core"] = nil
    A.up = A.up + (turn == 0 and B.up or 0)
    A.flat = A.flat and B.flat
  end

  if not opt.separate then
    local cand = {}
    for _, l in ipairs(edgeList) do
      if #l == 4 and l[1] ~= l[3] then
        local n1, n2 = normal[l[1]], normal[l[3]]
        cand[#cand+1] = { fa = l[1], ka = l[2], fb = l[3], kb = l[4], d = dot(n1, n2),
          lo = math.min(l[1], l[3]), hi = math.max(l[1], l[3]) }
      end
    end
    table.sort(cand, function(p, q)
      if abs(p.d - q.d) > 1e-6 then return p.d > q.d end
      if p.lo ~= q.lo then return p.lo < q.lo end
      return p.hi < q.hi
    end)
    for _, c in ipairs(cand) do if c.d > minDot then join(c) end end
    -- the walls around a box: front, sides and back in one upright band
    if opt.wallCap then
      for _, c in ipairs(cand) do
        if c.d <= minDot and c.d > -0.5 and wall[c.fa] and wall[c.fb] then
          opt.banded = true
          join(c, true)
        end
      end
    end
  end
  local out, seen = {}, {}
  for _, fi in ipairs(fis) do
    local isl = islOf[fi]
    if not seen[isl] then
      seen[isl] = true
      isl.cells, isl.core = nil, nil
      out[#out+1] = finishIsland(isl)
    end
  end
  return out
end

-- islands that already sit on the texture: faces linked by shared UV edges or
-- lying on the same pixels (split, mirrored and stacked faces)
local function existingIslands(mesh, fis)
  local parent = {}
  local function find(x)
    while parent[x] ~= x do parent[x] = parent[parent[x]]; x = parent[x] end
    return x
  end
  local byEdge, byCell = {}, {}
  for _, fi in ipairs(fis) do parent[fi] = fi end
  for _, fi in ipairs(fis) do
    local f = mesh.faces[fi]
    local n = #f.v
    for k = 1, n do
      local j = k % n + 1
      local key = M.ekey(f.v[k], f.v[j])
      local ua, ub = f.uv[k], f.uv[j]
      if f.v[k] > f.v[j] then ua, ub = ub, ua end
      local l = byEdge[key]
      if not l then l = {}; byEdge[key] = l end
      for _, e in ipairs(l) do
        if abs(e[2][1] - ua[1]) < 0.01 and abs(e[2][2] - ua[2]) < 0.01
          and abs(e[3][1] - ub[1]) < 0.01 and abs(e[3][2] - ub[2]) < 0.01 then
          parent[find(fi)] = find(e[1])
        end
      end
      l[#l+1] = { fi, ua, ub }
    end
    for _, r in ipairs(M.cover(f.uv)) do
      for x = r.x, r.x + r.w - 1 do
        local c = r.y * 65536 + x
        if byCell[c] then parent[find(fi)] = find(byCell[c]) else byCell[c] = fi end
      end
    end
  end
  local islands, of = {}, {}
  for _, fi in ipairs(fis) do
    local root = find(fi)
    local isl = of[root]
    if not isl then isl = { faces = {}, pts = {}, kept = true }; of[root] = isl; islands[#islands+1] = isl end
    isl.faces[#isl.faces+1] = fi
    isl.pts[fi] = mesh.faces[fi].uv
  end
  for _, isl in ipairs(islands) do finishIsland(isl) end
  return islands
end

-------------------------------------------------------------------------------
-- packing: an occupancy grid that knows how much room is left in every row
-------------------------------------------------------------------------------
-- rows[y][x] = free pixels from x to the right (0 or less = taken, and -v
-- more taken ones follow); a missing row is empty
local function newGrid(w, h, base)
  return { w = w, h = h, rows = {}, base = base and base.rows or {} }
end
local emptyRows = {}
local function gridRow(g, y)
  local row = g.rows[y]
  if row then return row end
  row = {}
  local b = g.base[y]
  if not b then
    b = emptyRows[g.w]
    if not b then
      b = {}
      for x = 0, g.w - 1 do b[x] = g.w - x end
      emptyRows[g.w] = b
    end
  end
  table.move(b, 0, g.w - 1, 0, row)
  g.rows[y] = row
  return row
end
local function gridMark(g, y, x0, x1)
  if y < 0 or y >= g.h then return end
  if x0 < 0 then x0 = 0 end
  if x1 >= g.w then x1 = g.w - 1 end
  if x1 < x0 then return end
  local row = gridRow(g, y)
  local v = x1 + 1 < g.w and row[x1 + 1] or 1
  v = v < 0 and v or (v == 0 and 0 or 1)
  -- taken cells count down to the right: 0 = last one of the block
  local c = (v <= 0) and v - 1 or 0
  for x = x1, x0, -1 do row[x] = c; c = c - 1 end
  local x = x0 - 1
  while x >= 0 and row[x] <= 0 do row[x] = c; c = c - 1; x = x - 1 end
  c = 1
  while x >= 0 and row[x] > 0 do row[x] = c; c = c + 1; x = x - 1 end
end
local function gridMarkRuns(g, runs, x, y)
  for _, r in ipairs(runs) do gridMark(g, y + r.y, x + r.x, x + r.x + r.w - 1) end
end
-- runs with `gap` pixels of padding all around (runs are sorted and merged)
local function padded(runs, gap)
  if gap <= 0 then return runs end
  local byRow, lo, hi = {}, math.huge, -math.huge
  for _, r in ipairs(runs) do
    for y = r.y - gap, r.y + gap do
      local l = byRow[y]
      if not l then l = {}; byRow[y] = l; lo = math.min(lo, y); hi = math.max(hi, y) end
      l[#l+1] = r
    end
  end
  local out = {}
  for y = lo, hi do
    local l = byRow[y]
    if l then
      table.sort(l, function(a, b) return a.x < b.x end)
      local x0, x1 = l[1].x - gap, l[1].x + l[1].w + gap
      for i = 2, #l do
        local a, b = l[i].x - gap, l[i].x + l[i].w + gap
        if a <= x1 then x1 = math.max(x1, b)
        else out[#out+1] = { x = x0, y = y, w = x1 - x0, h = 1 }; x0, x1 = a, b end
      end
      out[#out+1] = { x = x0, y = y, w = x1 - x0, h = 1 }
    end
  end
  return out
end
-- the lowest row, then the leftmost spot where the shape fits
local function gridFind(g, runs, bw, bh, yFrom, yMax)
  local rows, base, gw = g.rows, g.base, g.w
  local n = #runs
  local last = math.min(g.h - bh, yMax or math.huge)
  local hot = 1        -- the run that failed last is the likeliest to fail again
  for y = yFrom or 0, last do
    local x, lim = 0, gw - bw
    while x <= lim do
      local k, tries, skip = hot, 0, nil
      while tries < n do
        local r = runs[k]
        local row = rows[y + r.y] or base[y + r.y]
        if row then
          local v = row[x + r.x]
          if v < r.w then
            skip = v > 0 and v or 1 - v
            hot = k
            break
          end
        end
        k = k % n + 1
        tries = tries + 1
      end
      if not skip then return x, y end
      x = x + skip
    end
  end
  return nil
end
local function gridFitsAt(g, runs, x, y)
  for _, r in ipairs(runs) do
    local rx, ry = x + r.x, y + r.y
    if rx < 0 or ry < 0 or rx + r.w > g.w or ry >= g.h then return false end
    local row = g.rows[ry] or g.base[ry]
    if row and row[rx] < r.w then return false end
  end
  return true
end

-- an island turned by q quarters clockwise: { pts, rects, w, h }
local function turned(isl, q)
  if q == 0 then return isl end
  isl.turns = isl.turns or {}
  local t = isl.turns[q]
  if t then return t end
  t = { faces = isl.faces, pts = {}, w = isl.w, h = isl.h }
  if q % 2 == 1 then t.w, t.h = isl.h, isl.w end
  local runs = {}
  for _, fi in ipairs(isl.faces) do
    local pts = {}
    for k, p in ipairs(isl.pts[fi]) do
      -- (y points down)
      if q == 1 then pts[k] = { isl.h - p[2], p[1] }
      elseif q == 2 then pts[k] = { isl.w - p[1], isl.h - p[2] }
      else pts[k] = { p[2], isl.w - p[1] } end
    end
    t.pts[fi] = pts
    for _, r in ipairs(M.cover(pts)) do runs[#runs+1] = r end
  end
  -- (corners off the pixel grid may cover other pixels when turned)
  local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
  for _, r in ipairs(runs) do
    x0, y0, x1, y1 = math.min(x0, r.x), math.min(y0, r.y), math.max(x1, r.x + r.w), math.max(y1, r.y + 1)
  end
  if x0 ~= 0 or y0 ~= 0 then
    for _, r in ipairs(runs) do r.x, r.y = r.x - x0, r.y - y0 end
    for _, pts in pairs(t.pts) do for _, p in ipairs(pts) do p[1], p[2] = p[1] - x0, p[2] - y0 end end
  end
  t.w, t.h = x1 - x0, y1 - y0
  t.rects = mergeRuns(runs)
  isl.turns[q] = t
  return t
end

-- how far right of A (at the same height) B must start to stay `gap` apart
local function pitch(A, B, gap)
  local right, left = {}, {}
  for _, r in ipairs(A.rects) do right[r.y] = math.max(right[r.y] or -1, r.x + r.w) end
  for _, r in ipairs(B.rects) do left[r.y] = math.min(left[r.y] or math.huge, r.x) end
  local d = 1
  for y, e in pairs(right) do
    for yy = y - gap, y + gap do
      if left[yy] then d = math.max(d, e + gap - left[yy]) end
    end
  end
  return d
end

local function signature(isl)
  if isl.sig then return isl.sig end
  local t = { #isl.faces, isl.w, isl.h }
  for _, r in ipairs(isl.rects) do t[#t+1] = r.x; t[#t+1] = r.w end
  isl.sig = table.concat(t, ",")
  return isl.sig
end

-- Pieces of a floor or ceiling have no "up" of their own: a ring of them
-- (torus, lathe, bevel) is turned to one orientation, the wide side down.
local function standing(isl)
  if isl.stand then return isl.stand end
  local best, bestV = isl, -math.huge
  local full = true
  for _, r in ipairs(isl.rects) do if r.w ~= isl.w then full = false break end end
  if isl.flat and not full then
    for q = 0, 3 do
      local t = turned(isl, q)
      local v = t.w >= t.h and 1e6 or 0
      for _, r in ipairs(t.rects) do v = v + (r.y - (t.h - 1) / 2) * r.w end
      if v > bestV + 1e-6 then best, bestV = t, v end
    end
  end
  isl.stand = best
  return best
end

-- Equal islands of one object (gores of a sphere, sides of a cone, torus
-- pieces, a box's other sides) are laid out as neat rows that travel as one
-- piece. width = wanted row width, flip = every second one may stand on its
-- head when that nests better.
-- A piece: { parts = { {isl, x, y}, ... }, rects, w, h, o, n = faces }
local function rowsOf(list, o, gap, width, flip)
  local isl, n = list[1], #list
  local a = isl
  local b = flip and turned(isl, 2) or isl
  local ab, ba = pitch(a, b, gap), pitch(b, a, gap)
  local aa = flip and pitch(a, a, gap) or ab
  if flip and ab + ba >= 1.7 * aa then b, ab, ba, flip = a, aa, aa, false end
  local step = (ab + ba) / 2
  local cols = math.max(1, math.min(n, floor((width - isl.w) / step + 1e-6) + 1))
  -- full rows look better than one long and one short
  if n % cols ~= 0 then
    for c = cols - 1, math.max(1, math.ceil(cols * 0.6)), -1 do if n % c == 0 then cols = c break end end
  end
  local piece = { parts = {}, rects = {}, w = 0, h = 0, o = o, n = 0, first = isl.faces[1] }
  local y, col, x, rowH = 0, 0, 0, math.max(a.h, b.h)
  for i, it in ipairs(list) do
    if col == cols then col = 0; x = 0; y = y + rowH + gap end
    local v = (flip and col % 2 == 1) and turned(it, 2) or it
    piece.parts[i] = { v, x, y }
    for _, r in ipairs(v.rects) do piece.rects[#piece.rects+1] = { x = r.x + x, y = r.y + y, w = r.w, h = 1 } end
    piece.w = math.max(piece.w, x + v.w); piece.h = math.max(piece.h, y + v.h)
    piece.n = piece.n + #it.faces
    x = x + (col % 2 == 0 and ab or ba)
    col = col + 1
  end
  piece.rects = mergeRuns(piece.rects)
  return piece
end

local function single(isl, o)
  return { parts = { { isl, 0, 0 } }, rects = isl.rects, w = isl.w, h = isl.h, o = o, n = #isl.faces, first = isl.faces[1] }
end

-- a whole piece turned a quarter (only when it packs better)
local function turnPiece(p)
  if p.turn ~= nil then return p.turn end
  local t = { parts = {}, rects = {}, w = p.h, h = p.w, o = p.o, n = p.n, first = p.first }
  for i, e in ipairs(p.parts) do
    local v = turned(e[1], 1)
    if v.w ~= e[1].h or v.h ~= e[1].w then
      -- (off the pixel grid: it covers other pixels when turned, so the parts
      -- of a row would not fit next to each other any more)
      if #p.parts > 1 then p.turn = p; return p end
      t.w, t.h = v.w, v.h
    end
    t.parts[i] = { v, t.w - e[3] - v.w, e[2] }
    for _, r in ipairs(v.rects) do
      t.rects[#t.rects+1] = { x = r.x + t.parts[i][2], y = r.y + e[2], w = r.w, h = 1 }
    end
  end
  t.rects = mergeRuns(t.rects)
  p.turn = t
  return t
end

local ORDERS = {
  -- high pieces first
  height = function(a, b)
    if a.h ~= b.h then return a.h > b.h end
    if a.w ~= b.w then return a.w > b.w end
    return a.first < b.first
  end,
  area = function(a, b)
    if a.area ~= b.area then return a.area > b.area end
    return a.first < b.first
  end,
  side = function(a, b)
    local ma, mb = math.max(a.w, a.h), math.max(b.w, b.h)
    if ma ~= mb then return ma > mb end
    if a.area ~= b.area then return a.area > b.area end
    return a.first < b.first
  end,
  -- object by object, the biggest first
  object = function(a, b)
    if a.o ~= b.o then
      if a.oArea ~= b.oArea then return a.oArea > b.oArea end
      return a.o < b.o
    end
    if a.h ~= b.h then return a.h > b.h end
    if a.w ~= b.w then return a.w > b.w end
    return a.first < b.first
  end,
}

-- Ways to lay the pieces out, the tidiest first. pen: how much more texture a
-- tidier layout may cost before a messier one wins.
--   rows = equal pieces stay together in rows, wide = row / band width as a
--   part of the ideal texture side (nil: as wide as the texture),
--   flip = rows may nest upside down, turn = pieces may lie on their side,
--   cut = islands are no longer than this part of the texture side
local VARIANTS = {
  { rows = true, order = "object", pen = 0 },
  { rows = true, wide = 1.3, order = "object", pen = 0 },
  { rows = true, wide = 1.3, order = "height", pen = 0.02 },
  { rows = true, wide = 0.7, order = "object", pen = 0.02 },
  { rows = true, flip = true, order = "object", pen = 0.05 },
  { rows = true, wide = 1.05, flip = true, order = "height", pen = 0.06 },
  { rows = true, wide = 0.7, flip = true, order = "area", pen = 0.06 },
  { rows = true, wide = 0.7, flip = true, turn = true, order = "area", pen = 0.1 },
  { rows = true, wide = 1.05, flip = true, turn = true, order = "side", pen = 0.1 },
  { wide = 0.7, order = "height", pen = 0.12 },
  { wide = 0.7, turn = true, order = "side", pen = 0.17 },
  { wide = 0.7, turn = true, order = "area", pen = 0.17 },
  { wide = 1.05, turn = true, order = "height", pen = 0.17 },
  { wide = 0.35, turn = true, order = "side", pen = 0.18 },
  { wide = 0.35, turn = true, order = "area", pen = 0.18 },
  { rows = true, wide = 1.05, flip = true, turn = true, cut = 1.1, order = "area", pen = 0.18 },
  { wide = 0.7, turn = true, cut = 0.8, order = "side", pen = 0.22 },
}

-- Before the texture grows: ways to squeeze new pieces into the gaps between
-- the old ones, every island for itself and cut shorter from step to step
local GAPS = {
  { turn = true, order = "side" }, { turn = true, order = "area" }, { turn = true, order = "height" },
  { rows = true, wide = 0.7, flip = true, turn = true, order = "side" },
  { turn = true, cut = 1.1, order = "side" }, { turn = true, cut = 0.8, order = "area" },
  { turn = true, cut = 0.6, order = "side" }, { turn = true, cut = 0.6, order = "area" },
  -- (these take shapes apart that the Islands style wants in one piece)
  { turn = true, cut = 0.4, order = "side", apart = true }, { turn = true, cut = 0.4, order = "area", apart = true },
  { turn = true, cut = 0.25, order = "side", apart = true }, { turn = true, cut = 0.25, order = "area", apart = true },
  { turn = true, cut = 0, order = "side", apart = true }, { turn = true, cut = 0, order = "area", apart = true },
}

local DENSE_FIRST = { 1, 2, 7, 11, 9, 12, 14, 3, 4, 5, 6, 8, 10, 13, 15, 16, 17 }

-- Sorts the faces into those that stay and those that need a spot, and returns
-- a job that can be packed into any texture size: job.pack(w, h, variant).
local function newJob(mesh, inW, inH, gap, mode, opts)
  local todo, keep, order = {}, {}, {}
  local job = { nTodo = 0, area = 0, keepW = 0, keepH = 0 }
  local redo = opts.redo or {}
  for fi, f in ipairs(mesh.faces) do
    local o = f.o or 1
    if not todo[o] then todo[o] = {}; order[#order+1] = o end
    local r = f.uv and #f.uv == #f.v and M.uvRect(f) or nil
    local stay = false
    if r and mode ~= "fresh" and mode ~= "all" then
      stay = r.x >= 0 and r.y >= 0 and r.x + r.w <= inW and r.y + r.h <= inH and not redo[fi]
      if stay and mode == "smart" and not M.isForeignUV(f) then stay = M.uvFits(mesh, f) end
    end
    if stay then keep[#keep+1] = fi
    else table.insert(todo[o], fi); job.nTodo = job.nTodo + 1 end
  end
  table.sort(order)
  local keepRuns = {}
  for _, fi in ipairs(keep) do
    for _, r in ipairs(M.faceCover(mesh.faces[fi])) do
      keepRuns[#keepRuns+1] = r
      job.keepW, job.keepH = math.max(job.keepW, r.x + r.w), math.max(job.keepH, r.y + 1)
    end
  end
  for _, r in ipairs(keepRuns) do job.area = job.area + r.w end
  if job.area > inW * inH then
    -- (faces lying on the same pixels count once)
    keepRuns, job.area = mergeRuns(keepRuns), 0
    for _, r in ipairs(keepRuns) do job.area = job.area + r.w end
  end

  -- stacked faces: equal faces of an object share one spot
  local twins = {}
  local function stackFaces(fis)
    local reps, out = {}, {}
    for _, fi in ipairs(fis) do
      local pts = M.snapFace(mesh, mesh.faces[fi])
      local n, w = #pts, 0
      for _, p in ipairs(pts) do w = math.max(w, p[1]) end
      -- the corner list from its smallest corner on; a mirrored face runs the
      -- other way round
      local function sigOf(q, dir)
        local best, at
        for s = 1, n do
          local t = {}
          for i = 0, n - 1 do local p = q[(s - 1 + dir * i) % n + 1]; t[#t+1] = string.format("%.2f,%.2f", p[1], p[2]) end
          local str = table.concat(t, ";")
          if not best or str < best then best, at = str, s end
        end
        return best, at
      end
      local flipped = {}
      for k, p in ipairs(pts) do flipped[k] = { w - p[1], p[2] } end
      local s1, a1 = sigOf(pts, 1)
      local s2, a2 = sigOf(flipped, -1)
      local rep = reps[s1]
      if rep then twins[#twins+1] = { fi = fi, rep = rep.fi, at = a1, repAt = rep.at, dir = 1, n = n }
      elseif reps[s2] then
        rep = reps[s2]
        twins[#twins+1] = { fi = fi, rep = rep.fi, at = a2, repAt = rep.at, dir = -1, n = n }
      else reps[s1] = { fi = fi, at = a1 }; out[#out+1] = fi end
    end
    return out
  end

  local style = opts.style or (opts.separate and "faces") or "strips"
  local fixed, unfold = {}, {}
  for _, o in ipairs(order) do
    local fis = todo[o]
    if #fis > 0 and mode == "all" then
      local old, raw = {}, {}
      for _, fi in ipairs(fis) do
        local f = mesh.faces[fi]
        if f.uv and #f.uv == #f.v then old[#old+1] = fi else raw[#raw+1] = fi end
      end
      fixed[o] = existingIslands(mesh, old)
      fis = raw
    end
    if opts.stack and #fis > 0 then fis = stackFaces(fis) end
    unfold[o] = fis
  end
  job.twins = twins

  -- islands for a band width (cached: few widths differ in practice)
  local cache = {}
  local function islandsFor(o, cap, maxSize)
    local list = cache[o]
    if not list then list = {}; cache[o] = list end
    for _, e in ipairs(list) do
      if e.max == maxSize and (e.cap == cap or not e.banded or (e.widest and e.widest <= cap and e.cap >= cap)) then return e.islands end
    end
    local islands = {}
    for _, isl in ipairs(fixed[o] or {}) do islands[#islands+1] = isl end
    local widest = 0
    local bo = { separate = style == "faces", minDot = style == "islands" and -0.5 or 0.45,
      wallCap = style == "strips" and cap or nil, given = opts.given }
    if #unfold[o] > 0 then
      for _, isl in ipairs(buildIslands(mesh, unfold[o], maxSize, bo)) do
        islands[#islands+1] = isl
        widest = math.max(widest, isl.w)
      end
    end
    list[#list+1] = { cap = cap, max = maxSize, islands = islands, widest = widest, banded = bo.banded }
    return islands
  end
  for _, o in ipairs(order) do
    for _, isl in ipairs(islandsFor(o, math.huge, 2048)) do
      for _, r in ipairs(isl.rects) do job.area = job.area + r.w end
      job.widest = math.max(job.widest or 0, math.min(isl.w, isl.h))
    end
  end

  local bases, basePad = {}, nil
  local function baseGrid(w, h)
    local key = w * 8192 + h
    if not bases[key] then
      local g = newGrid(w, h)
      -- whole rows at once, from the right (runs are sorted)
      basePad = basePad or (gap > 0 and padded(keepRuns, gap) or mergeRuns(keepRuns))
      local i = #basePad
      while i > 0 do
        local y = basePad[i].y
        local row, x = {}, w - 1
        local free = 1
        while i > 0 and basePad[i].y == y do
          local a = math.max(0, basePad[i].x)
          local b = math.min(w - 1, basePad[i].x + basePad[i].w - 1)
          while x > b do row[x] = free; free = free + 1; x = x - 1 end
          local c = 0
          while x >= a do row[x] = c; c = c - 1; x = x - 1 end
          if b >= a then free = 1 end
          i = i - 1
        end
        while x >= 0 do row[x] = free; free = free + 1; x = x - 1 end
        if y >= 0 and y < h then g.rows[y] = row end
      end
      bases[key] = g
    end
    return bases[key]
  end

  -- lays everything out in a w x h texture; nil if it does not fit
  -- limit: give up once a piece ends below this row
  -- shake: random numbers that disturb the order a little (Pack Tight)
  function job.pack(w, h, V, limit, maxSize, shake)
    local canTurn = opts.rotate ~= false
    local side = math.sqrt(job.area) * 1.05
    local width = V.wide and math.max(4, floor(side * V.wide)) or w
    width = math.min(width, math.ceil(side * 4), w)
    if V.cut then maxSize = V.cut == 0 and 1 or math.max(8, floor(side * V.cut)) end
    local pieces = {}
    for _, o in ipairs(order) do
      local islands = islandsFor(o, width, maxSize or 2048)
      local oArea, first = 0, #pieces + 1
      local groups, seen = {}, {}
      for _, isl in ipairs(islands) do
        if V.rows and canTurn then isl = standing(isl) end
        local key = V.rows and signature(isl) or isl
        if not seen[key] then seen[key] = {}; groups[#groups+1] = seen[key] end
        table.insert(seen[key], isl)
      end
      for _, list in ipairs(groups) do
        -- (made once for every row width; most layouts share them)
        local first1 = list[1]
        local key = #list == 1 and 0 or #list * 8192 + width + (V.flip and canTurn and 0.5 or 0)
        first1.pieces = first1.pieces or {}
        local p = first1.pieces[key]
        if not p then
          if #list > 1 then p = rowsOf(list, o, gap, width, V.flip and canTurn)
          else p = single(first1, o) end
          first1.pieces[key] = p
        end
        p.area = p.w * p.h
        oArea = oArea + p.area
        pieces[#pieces+1] = p
      end
      for i = first, #pieces do pieces[i].oArea = oArea end
    end
    table.sort(pieces, ORDERS[V.order])
    if shake then
      for _ = 1, 1 + #pieces // 12 do
        local a = shake(#pieces)
        local b = math.max(1, math.min(#pieces, a + shake(9) - 5))
        table.insert(pieces, b, table.remove(pieces, a))
      end
    end
    local g = newGrid(w, h, baseGrid(w, h))
    local out = { spots = {}, w = 0, h = 0, sumY = 0 }
    local from = {}
    for _, p in ipairs(pieces) do
      local x, y, v = nil, nil, p
      -- a refitted piece stays where it was if there is room
      local home = opts.home and #p.parts == 1 and opts.home[p.first]
      if home and gridFitsAt(g, p.rects, home[1], home[2]) then x, y = home[1], home[2] end
      if not x then
        local key = p.w * 8192 + p.h + #p.rects * 67108864
        x, y = gridFind(g, p.rects, p.w, p.h, from[key], limit and limit - p.h)
        if x and from[key] == nil and #p.rects == p.h then
          -- full rectangles never find room above an equal one
          local full = true
          for _, r in ipairs(p.rects) do if r.w ~= p.w then full = false break end end
          if full then from[key] = y end
        end
        if V.turn and canTurn and p.w ~= p.h then
          local t = turnPiece(p)
          local tx, ty = gridFind(g, t.rects, t.w, t.h, 0, x and y + p.h - t.h - 1 or limit and limit - t.h)
          if tx then x, y, v = tx, ty, t end
        end
      end
      if not x then return nil, p.n end
      out.spots[#out.spots+1] = { v, x, y }
      v.mark = v.mark or padded(v.rects, gap)
      gridMarkRuns(g, v.mark, x, y)
      out.w, out.h = math.max(out.w, x + v.w), math.max(out.h, y + v.h)
      out.sumY = out.sumY + (y + v.h) * p.n
    end
    return out
  end

  -- writes a layout into the mesh; returns the info table
  function job.apply(out, srcW, srcH)
    local info = { placed = 0, failed = 0, placedFaces = {}, remap = {}, moves = {} }
    local function put(fi, uv, quiet)
      local f = mesh.faces[fi]
      local old = f.uv and #f.uv == #f.v and f.uv or nil
      local r = old and M.uvRect(f)
      f.uv = uv
      info.placed = info.placed + 1
      if quiet then return end
      if r and r.x >= 0 and r.y >= 0 and r.x + r.w <= srcW and r.y + r.h <= srcH then
        for k, p in ipairs(uv) do
          if abs(p[1] - old[k][1]) > 1e-4 or abs(p[2] - old[k][2]) > 1e-4 then
            info.remap[#info.remap+1] = { fi = fi, old = old }
            break
          end
        end
      else
        info.placedFaces[#info.placedFaces+1] = fi
      end
    end
    for _, s in ipairs(out.spots) do
      for _, e in ipairs(s[1].parts) do
        local dx, dy = s[2] + e[2], s[3] + e[3]
        for _, fi in ipairs(e[1].faces) do
          local uv = {}
          for k, p in ipairs(e[1].pts[fi]) do uv[k] = { p[1] + dx, p[2] + dy } end
          put(fi, uv)
        end
      end
    end
    for _, t in ipairs(twins) do
      local uv, src = {}, mesh.faces[t.rep].uv
      for i = 0, t.n - 1 do
        local p = src[(t.repAt - 1 + i) % t.n + 1]
        uv[(t.at - 1 + t.dir * i) % t.n + 1] = { p[1], p[2] }
      end
      put(t.fi, uv, true)
    end
    return info
  end
  return job
end

-- tries the layouts until the time is up; score(out) = lower is better
local function bestLayout(job, w, h, opts, score, best, deadline, maxSize)
  for i = 1, #VARIANTS do
    -- does not fit neatly: the dense layouts are the ones that may
    local V = VARIANTS[opts.canGrow and not best and DENSE_FIRST[i] or i]
    -- (the texture can grow: no point in trying everything to avoid it)
    if (best or opts.canGrow) and os.clock() > deadline then break end
    local out = job.pack(w, h, V, nil, maxSize)
    if out then
      out.score = score(out) * (1 + V.pen)
      if not best or out.score < best.score - 1e-6 then best = out; out.texW, out.texH = w, h end
    end
  end
  return best
end

--[[
  Unwrap.
  mode "new":    only faces without UVs (or outside the texture) are unwrapped,
                 plus opts.redo = { [fi] = true } (opts.given = { [fi] = pts }
                 their new shape, opts.home = { [fi] = {x, y} } where to stay).
  mode "smart":  also faces whose size changed.
  mode "all":    repack: islands that exist keep their shape but are packed
                 again tightly together with the new ones.
  mode "fresh":  everything is unfolded again from scratch.
  opts: style, rotate (false = everything stays upright), stack (equal faces of
        an object share a spot), srcW/srcH (size of the canvas now), budget (s),
        canGrow (give up early: the caller takes a bigger texture instead)
  Nothing is changed when it does not fit. The caller carries painted pixels
  with info.remap = { {fi = , old = {old uv list}} } (an affine map per face).
  Returns: ok, info (info.placed, info.failed, info.placedFaces, info.remap)
]]
function M.unwrap(mesh, texW, texH, gap, mode, opts)
  gap = gap or 1
  opts = opts or {}
  local job = newJob(mesh, texW, texH, gap, mode, opts)
  if job.nTodo == 0 then return true, { placed = 0, failed = 0, placedFaces = {}, remap = {}, moves = {} } end
  local function score(out)
    local w, h = math.max(out.w, job.keepW), math.max(out.h, job.keepH)
    return w * h + 0.05 * math.max(w, h) ^ 2 + 0.2 * w * out.sumY / job.nTodo
  end
  local deadline = os.clock() + (opts.budget or 0.012)
  local best
  if job.area <= texW * texH then
    best = bestLayout(job, texW, texH, opts, score, nil, deadline)
    -- bands longer than the texture are cut
    if not best and not opts.canGrow then best = bestLayout(job, texW, texH, opts, score, nil, deadline, math.max(texW, texH)) end
    if not best and not opts.canGrow then best = bestLayout(job, texW, texH, opts, score, nil, deadline, math.min(texW, texH)) end
  end
  -- a bigger texture is rarely wanted: look into every gap first
  if not best and opts.canGrow and job.area <= texW * texH * 0.97 then
    local limit = os.clock() + (opts.squeeze or 0.05)
    local seed, i = 4711, 0
    local function shake(n) seed = (seed * 1103515245 + 12345) % 2147483648; return (seed >> 8) % n + 1 end
    while not best and os.clock() < limit and i < 200 do
      i = i + 1
      local V = GAPS[(i - 1) % #GAPS + 1]
      if not (V.apart and opts.style == "islands") then
        best = job.pack(texW, texH, V, nil, nil, i > #GAPS and shake or nil)
      end
    end
  end
  if not best then
    return false, { placed = 0, failed = job.nTodo, placedFaces = {}, remap = {}, moves = {}, job = job }
  end
  return true, job.apply(best, opts.srcW or texW, opts.srcH or texH)
end

-- Like unwrap, but picks the texture size: at least minW x minH, in steps.
-- Returns ok, info, w, h.
function M.unwrapSized(mesh, minW, minH, step, gap, mode, opts)
  gap = gap or 1
  opts = opts or {}
  local MAX = 2048
  -- opts.job: the work a failed M.unwrap already did (same mesh and options)
  local job = opts.job or newJob(mesh, opts.srcW or minW, opts.srcH or minH, gap, mode, opts)
  minW, minH = math.max(minW, job.keepW), math.max(minH, job.keepH)
  local function up(v, m) return m + math.max(0, math.ceil((v - m) / step)) * step end
  local function cost(w, h) return w * h * math.sqrt(math.max(w, h) / math.min(w, h)) end
  -- widths around the ideal side first, then further away
  local side = math.sqrt(math.max(job.area * 1.12, minW * minH))
  local widths, seen = {}, {}
  local function add(w)
    w = up(w, minW)
    if w <= MAX and not seen[w] then seen[w] = true; widths[#widths+1] = w end
  end
  add(minW); add(side)
  for k = 1, 10 do add(side + k * step); add(math.max(minW, side - k * step)) end
  add(side * 1.5); add(side * 2); add(job.widest or 0); add(MAX)
  -- the most promising widths first, each with the first few layouts, then
  -- the rest while there is time
  local tries = {}
  local function ideal(w) return cost(w, up(math.max(job.area * 1.35 / w, job.widest or 0, minH), minH)) end
  local order = {}
  for j, w in ipairs(widths) do order[j] = { w, ideal(w) } end
  table.sort(order, function(a, b) if a[2] ~= b[2] then return a[2] < b[2] end return a[1] > b[1] end)
  for i in ipairs(VARIANTS) do
    for j in ipairs(order) do tries[#tries+1] = { i, j, (i - 1) * 2 + j } end
  end
  table.sort(tries, function(a, b) if a[3] ~= b[3] then return a[3] < b[3] end return a[1] < b[1] end)
  local deadline = os.clock() + (opts.budget or 0.03)
  local best
  for _, t in ipairs(tries) do
    if best and os.clock() > deadline then break end
    local V, w = VARIANTS[t[1]], order[t[2]][1]
    if not best or cost(w, up(math.max(minH, math.ceil(job.area / w)), minH)) * (1 + V.pen) < best.score then
      -- no use going lower than the best texture so far allows
      local limit = best and math.min(MAX, up(best.score / (1 + V.pen) / w, minH)) or MAX
      local out = job.pack(w, MAX, V, limit)
      if out then
        local tw, th = up(math.max(out.w, job.keepW), minW), up(math.max(out.h, job.keepH), minH)
        out.score = cost(tw, th) * (1 + V.pen) + out.w * out.h * 1e-3
        if not best or out.score < best.score - 1e-6 then best = out; out.texW, out.texH = tw, th end
      end
    end
  end
  if best and opts.shake then
    -- time left: the best layouts again with the pieces in slightly other
    -- orders, only looking for textures that beat the best one
    local seed = 12345
    local function shake(n) seed = (seed * 1103515245 + 12345) % 2147483648; return (seed >> 8) % n + 1 end
    local idle = 0
    while os.clock() < deadline and idle < 400 do
      idle = idle + 1
      local V = VARIANTS[shake(#VARIANTS)]
      local w = order[shake(math.min(#order, 6))][1]
      local ideal1 = cost(w, up(math.max(minH, math.ceil(job.area / w)), minH)) * (1 + V.pen)
      if ideal1 < best.score * 0.999 then
        local out = job.pack(w, MAX, V, math.min(MAX, up(best.score / (1 + V.pen) / w, minH)), nil, shake)
        if out then
          local tw, th = up(math.max(out.w, job.keepW), minW), up(math.max(out.h, job.keepH), minH)
          out.score = cost(tw, th) * (1 + V.pen) + out.w * out.h * 1e-3
          if out.score < best.score * 0.995 then best = out; out.texW, out.texH = tw, th; idle = 0 end
        end
      end
    end
  end
  if not best then
    return false, { placed = 0, failed = job.nTodo, placedFaces = {}, remap = {}, moves = {} }
  end
  return true, job.apply(best, opts.srcW or minW, opts.srcH or minH), best.texW, best.texH
end

-- packs everything into the smallest texture (multiples of 8, roughly square).
-- mode "all" keeps the pieces, "fresh" unfolds again. Returns ok, info, w, h
function M.packTight(mesh, gap, mode, opts)
  local o = {}
  for k, v in pairs(opts or {}) do o[k] = v end
  o.budget = o.budget or 0.35
  o.shake = true
  return M.unwrapSized(mesh, 8, 8, 8, gap, mode, o)
end

-- affine map from one face's new UVs to its old UVs: returns fn(u, v) -> ou, ov
function M.uvAffine(newUV, oldUV)
  local n = #newUV
  for k = 2, n - 1 do
    local a, b, c = newUV[1], newUV[k], newUV[k + 1]
    local A, B, C = oldUV[1], oldUV[k], oldUV[k + 1]
    local x1, y1 = b[1] - a[1], b[2] - a[2]
    local x2, y2 = c[1] - a[1], c[2] - a[2]
    local det = x1 * y2 - x2 * y1
    if abs(det) > 1e-6 then
      local X1, Y1 = B[1] - A[1], B[2] - A[2]
      local X2, Y2 = C[1] - A[1], C[2] - A[2]
      return function(u, v)
        local du, dv = u - a[1], v - a[2]
        local s = (du * y2 - x2 * dv) / det
        local t = (x1 * dv - du * y1) / det
        return A[1] + X1 * s + X2 * t, A[2] + Y1 * s + Y2 * t
      end
    end
  end
  return nil
end

-- For a face that changed its size: fn(u, v) from the new UVs to the old ones
-- that never scales. The corners listed in `anchors` did not move in 3D, so
-- the painting stays put there; the rest is cut off or shows new space.
function M.uvAnchored(newUV, oldUV, anchors)
  local bestF, bestE
  for q = 1, 4 do
    local c, sn = QUARTER[q][1], QUARTER[q][2]
    local tx, ty = 0, 0
    for _, k in ipairs(anchors) do
      local p = newUV[k]
      tx = tx + oldUV[k][1] - (c * p[1] - sn * p[2])
      ty = ty + oldUV[k][2] - (sn * p[1] + c * p[2])
    end
    tx, ty = floor(tx / #anchors + 0.5), floor(ty / #anchors + 0.5)
    local e = 0
    for k, p in ipairs(newUV) do
      local dx = c * p[1] - sn * p[2] + tx - oldUV[k][1]
      local dy = sn * p[1] + c * p[2] + ty - oldUV[k][2]
      e = e + math.sqrt(dx * dx + dy * dy)
    end
    for _, k in ipairs(anchors) do
      local p = newUV[k]
      e = e + 20 * (abs(c * p[1] - sn * p[2] + tx - oldUV[k][1]) + abs(sn * p[1] + c * p[2] + ty - oldUV[k][2]))
    end
    if not bestE or e < bestE - 1e-6 then
      bestE = e
      bestF = function(u, v) return c * u - sn * v + tx, sn * u + c * v + ty end
    end
  end
  return bestF
end

-- New UVs for a face that changed its size while some corners stayed: those
-- keep their pixels exactly, the moved ones go to whole pixels. nil when the
-- face has to be laid out from scratch. Returns pts (relative, as snapFace).
function M.growFace(mesh, f, anchors)
  if #anchors < 2 then return nil end
  local raw = M.projectFace(mesh, f)
  local old, n = f.uv, #raw
  -- the turn that puts the projection onto the old UVs, from the two corners
  -- furthest apart
  local a, b, far = nil, nil, 0.5
  for i = 1, #anchors - 1 do
    for j = i + 1, #anchors do
      local p, q = raw[anchors[i]], raw[anchors[j]]
      local d = (p[1] - q[1]) ^ 2 + (p[2] - q[2]) ^ 2
      if d > far then a, b, far = anchors[i], anchors[j], d end
    end
  end
  if not a then return nil end
  local x1, y1 = raw[b][1] - raw[a][1], raw[b][2] - raw[a][2]
  local x2, y2 = old[b][1] - old[a][1], old[b][2] - old[a][2]
  local l1, l2 = math.sqrt(x1 * x1 + y1 * y1), math.sqrt(x2 * x2 + y2 * y2)
  if l2 < 0.5 then return nil end
  local c, sn = (x1 * x2 + y1 * y2) / (l1 * l2), (x1 * y2 - y1 * x2) / (l1 * l2)
  local isAnchor, out = {}, {}
  for _, k in ipairs(anchors) do isAnchor[k] = true end
  for k = 1, n do
    if isAnchor[k] then out[k] = { old[k][1], old[k][2] }
    else
      local dx, dy = raw[k][1] - raw[a][1], raw[k][2] - raw[a][2]
      local p = { old[a][1] + c * dx - sn * dy, old[a][2] + sn * dx + c * dy }
      for ax = 1, 2 do
        -- on the same row / column as an old corner: stays on it
        local v
        for j = 1, n do if abs(old[j][ax] - p[ax]) < 0.02 then v = old[j][ax] break end end
        if not v then
          local kept = abs(old[k][ax] - p[ax]) < 0.5 and old[k][ax]
          v = kept or floor(p[ax] + 0.5)
        end
        p[ax] = v
      end
      out[k] = p
    end
  end
  if signedArea(out) > -0.5 then return nil end
  local function turnsBack(pts)
    for k = 1, n do
      local p, q, r = pts[k], pts[k % n + 1], pts[(k + 1) % n + 1]
      if (q[1] - p[1]) * (r[2] - q[2]) - (q[2] - p[2]) * (r[1] - q[1]) > 1e-6 then return true end
    end
    return false
  end
  if turnsBack(out) and not turnsBack(raw) then return nil end
  return out
end

-- texel centers of a face's UV polygon (rect texels whose center is inside
-- or on the outline)
function M.faceTexels(f, cb)
  local r = M.uvRect(f)
  local pts = f.uv
  local n = #pts
  for y = r.y, r.y + r.h - 1 do
    for x = r.x, r.x + r.w - 1 do
      local px, py = x + 0.5, y + 0.5
      local pos, neg = false, false
      for k = 1, n do
        local p, q = pts[k], pts[k % n + 1]
        local c = (q[1] - p[1]) * (py - p[2]) - (q[2] - p[2]) * (px - p[1])
        if c > 1e-6 then pos = true elseif c < -1e-6 then neg = true end
      end
      if not (pos and neg) then cb(x, y) end
    end
  end
end

-------------------------------------------------------------------------------
-- objects: every face has f.o = index into mesh.objects ({name, hidden}).
-- Vertices are stored in world space; an object is simply a group of faces.
-------------------------------------------------------------------------------
function M.uniqueName(mesh, base)
  local used = {}
  for _, o in ipairs(mesh.objects) do used[o.name] = true end
  if not used[base] then return base end
  for i = 1, 999 do
    local n = string.format("%s.%03d", base, i)
    if not used[n] then return n end
  end
  return base
end

function M.addObject(mesh, name)
  local uid = mesh.nextUid or 1
  for _, o in ipairs(mesh.objects) do if (o.uid or 0) >= uid then uid = o.uid + 1 end end
  mesh.nextUid = uid + 1
  mesh.objects[#mesh.objects+1] = { name = M.uniqueName(mesh, name or "Object"), hidden = false, uid = uid }
  return #mesh.objects
end

-- every face gets a valid object; a model from v0.1/v0.2 becomes one object
function M.normalize(mesh)
  mesh.objects = mesh.objects or {}
  local need = false
  for _, f in ipairs(mesh.faces) do
    if type(f.o) ~= "number" or not mesh.objects[f.o] then need = true end
  end
  if need and #mesh.objects == 0 then M.addObject(mesh, "Model") end
  for _, f in ipairs(mesh.faces) do
    if type(f.o) ~= "number" or not mesh.objects[f.o] then f.o = 1 end
  end
  -- every object gets a stable id (it links the object to its Aseprite layer)
  local maxUid, seen = 0, {}
  for _, o in ipairs(mesh.objects) do
    if type(o.uid) == "number" and not seen[o.uid] then seen[o.uid] = true; maxUid = math.max(maxUid, o.uid)
    else o.uid = nil end
  end
  for _, o in ipairs(mesh.objects) do
    if not o.uid then maxUid = maxUid + 1; o.uid = maxUid end
  end
  mesh.nextUid = math.max(mesh.nextUid or 1, maxUid + 1)
  -- parents that are gone or form a loop are dropped
  for i, o in ipairs(mesh.objects) do
    if o.parent and (not M.parentOf(mesh, i) or M.isAncestor(mesh, i, i)) then o.parent = nil end
  end
end

function M.objectVerts(mesh, objs)
  local set = {}
  for _, f in ipairs(mesh.faces) do
    if objs[f.o] then for _, vi in ipairs(f.v) do set[vi] = true end end
  end
  return set
end

function M.objectFaceCount(mesh)
  local n = {}
  for _, f in ipairs(mesh.faces) do n[f.o] = (n[f.o] or 0) + 1 end
  return n
end

-- drop objects without faces; returns old index -> new index
function M.pruneObjects(mesh)
  local cnt = M.objectFaceCount(mesh)
  local remap, list = {}, {}
  for i, o in ipairs(mesh.objects) do
    if cnt[i] then list[#list+1] = o; remap[i] = #list end
  end
  mesh.objects = list
  for _, f in ipairs(mesh.faces) do f.o = remap[f.o] or 1 end
  return remap
end

function M.bounds(mesh, vset)
  local mn = { math.huge, math.huge, math.huge }
  local mx = { -math.huge, -math.huge, -math.huge }
  local any = false
  for vi, v in ipairs(mesh.verts) do
    if not vset or vset[vi] then
      any = true
      for k = 1, 3 do
        if v[k] < mn[k] then mn[k] = v[k] end
        if v[k] > mx[k] then mx[k] = v[k] end
      end
    end
  end
  if not any then return nil end
  return mn, mx
end

-- copies whole objects (new vertices, same UVs); returns the new object indices
function M.duplicateObjects(mesh, objs)
  local ids = {}
  for oi in pairs(objs) do if mesh.objects[oi] then ids[#ids+1] = oi end end
  table.sort(ids)
  local newIds, faceMap, srcOf = {}, {}, {}
  for _, oi in ipairs(ids) do
    local no = M.addObject(mesh, mesh.objects[oi].name)
    newIds[#newIds+1] = no
    srcOf[no] = oi
    local dup = {}
    local nf = #mesh.faces
    for fi = 1, nf do
      local f = mesh.faces[fi]
      if f.o == oi then
        local g = { v = {}, o = no }
        for k, vi in ipairs(f.v) do
          if not dup[vi] then
            local v = mesh.verts[vi]
            mesh.verts[#mesh.verts+1] = { v[1], v[2], v[3] }
            dup[vi] = #mesh.verts
          end
          g.v[k] = dup[vi]
        end
        -- pixel-aligned UVs get a fresh spot (the pixels are copied over by
        -- the panel); imported free-form UVs keep pointing at the same image
        if f.uv and M.isForeignUV(f) then
          g.uv = {}
          for k, uv in ipairs(f.uv) do g.uv[k] = { uv[1], uv[2] } end
        end
        mesh.faces[#mesh.faces+1] = g
        faceMap[#mesh.faces] = fi
      end
    end
  end
  -- a copy hangs on the copy of its parent, or on the same parent
  local copyOf = {}
  for no, oi in pairs(srcOf) do copyOf[mesh.objects[oi].uid] = mesh.objects[no].uid end
  for no, oi in pairs(srcOf) do
    local o, n = mesh.objects[oi], mesh.objects[no]
    n.parent = o.parent and (copyOf[o.parent] or o.parent) or nil
    n.pivot = o.pivot and { o.pivot[1], o.pivot[2], o.pivot[3] } or nil
  end
  return newIds, faceMap, srcOf
end

function M.deleteObjects(mesh, objs)
  local keep = {}
  for _, f in ipairs(mesh.faces) do if not objs[f.o] then keep[#keep+1] = f end end
  mesh.faces = keep
  M.cleanup(mesh)
  return M.pruneObjects(mesh)
end

-- move faces (set of face indices) into object `no`; vertices they share with
-- faces that stay behind are duplicated so the two objects are independent
function M.separateFaces(mesh, faceSet, no)
  local stay = {}
  for fi, f in ipairs(mesh.faces) do
    if not faceSet[fi] then for _, vi in ipairs(f.v) do stay[vi] = true end end
  end
  local dup = {}
  for fi in pairs(faceSet) do
    local f = mesh.faces[fi]
    if f then
      f.o = no
      for k, vi in ipairs(f.v) do
        if stay[vi] then
          if not dup[vi] then
            local v = mesh.verts[vi]
            mesh.verts[#mesh.verts+1] = { v[1], v[2], v[3] }
            dup[vi] = #mesh.verts
          end
          f.v[k] = dup[vi]
        end
      end
    end
  end
end

-- split an object into its connected pieces; returns the new object indices
function M.separateLoose(mesh, oi)
  local parent = {}
  local function find(x)
    while parent[x] ~= x do parent[x] = parent[parent[x]]; x = parent[x] end
    return x
  end
  local firstFace = {}
  for fi, f in ipairs(mesh.faces) do
    if f.o == oi then
      parent[fi] = fi
      for _, vi in ipairs(f.v) do
        local other = firstFace[vi]
        if other then
          local a, b = find(fi), find(other)
          if a ~= b then parent[a] = b end
        else
          firstFace[vi] = fi
        end
      end
    end
  end
  local groups, order = {}, {}
  for fi, f in ipairs(mesh.faces) do
    if f.o == oi then
      local r = find(fi)
      if not groups[r] then groups[r] = {}; order[#order+1] = r end
      groups[r][fi] = true
    end
  end
  local newIds = {}
  for i = 2, #order do
    local no = M.addObject(mesh, mesh.objects[oi].name)
    for fi in pairs(groups[order[i]]) do mesh.faces[fi].o = no end
    newIds[#newIds+1] = no
  end
  return newIds
end

function M.joinObjects(mesh, objs, target)
  for _, f in ipairs(mesh.faces) do if objs[f.o] then f.o = target end end
  local remap = M.pruneObjects(mesh)
  return remap[target]
end

-------------------------------------------------------------------------------
-- edges
-------------------------------------------------------------------------------
-- unique edges of the faces that pass `faceFilter(f)` (or all): list of keys
function M.edgeList(mesh, faceFilter)
  local seen, list = {}, {}
  for _, f in ipairs(mesh.faces) do
    if not faceFilter or faceFilter(f) then
      local n = #f.v
      for k = 1, n do
        local key = M.ekey(f.v[k], f.v[k % n + 1])
        if not seen[key] then seen[key] = true; list[#list+1] = key end
      end
    end
  end
  return list
end

-- edge key -> list of faces, vertex -> list of edge keys
function M.topology(mesh, faceFilter)
  local edgeFaces, vertEdges = {}, {}
  for fi, f in ipairs(mesh.faces) do
    if not faceFilter or faceFilter(f) then
      local n = #f.v
      for k = 1, n do
        local a, b = f.v[k], f.v[k % n + 1]
        local key = M.ekey(a, b)
        local ef = edgeFaces[key]
        if not ef then
          ef = {}; edgeFaces[key] = ef
          vertEdges[a] = vertEdges[a] or {}; table.insert(vertEdges[a], key)
          vertEdges[b] = vertEdges[b] or {}; table.insert(vertEdges[b], key)
        end
        ef[#ef+1] = fi
      end
    end
  end
  return edgeFaces, vertEdges
end

local function shareFace(edgeFaces, k1, k2)
  for _, a in ipairs(edgeFaces[k1] or {}) do
    for _, b in ipairs(edgeFaces[k2] or {}) do if a == b then return true end end
  end
  return false
end

-- edge loop (Alt+click in Blender): straight on through vertices with four
-- edges, along open borders, and around the rim of a cap (a face with 5+ sides)
function M.edgeLoop(mesh, start, faceFilter)
  local edgeFaces, vertEdges = M.topology(mesh, faceFilter)
  local res = { [start] = true }
  if not edgeFaces[start] then return res end
  local a, b = M.edgeVerts(start)
  local border = #edgeFaces[start] == 1
  local cap
  for _, fi in ipairs(edgeFaces[start]) do
    if #mesh.faces[fi].v > 4 then cap = cap or fi end
  end
  for _, from in ipairs({ { start, b }, { start, a } }) do
    local cur, v = from[1], from[2]
    for _ = 1, 10000 do
      local es = vertEdges[v]
      if not es then break end
      local nextE
      if border then
        for _, e in ipairs(es) do
          if e ~= cur and #edgeFaces[e] == 1 then nextE = nextE == nil and e or false end
        end
      elseif cap and #es == 3 then
        for _, e in ipairs(es) do
          if e ~= cur then
            for _, fi in ipairs(edgeFaces[e]) do if fi == cap then nextE = e end end
          end
        end
      elseif #es == 4 then
        for _, e in ipairs(es) do
          if e ~= cur and not shareFace(edgeFaces, e, cur) then nextE = e break end
        end
      end
      if not nextE or res[nextE] then break end
      res[nextE] = true
      local x, y = M.edgeVerts(nextE)
      v = (x == v) and y or x
      cur = nextE
    end
  end
  return res
end

-- edge ring across quads; also returns the faces it crosses (a face loop)
function M.edgeRing(mesh, start, faceFilter)
  local edgeFaces = M.topology(mesh, faceFilter)
  local edges, faces = { [start] = true }, {}
  local function opposite(f, key)
    if #f.v ~= 4 then return nil end
    for k = 1, 4 do
      if M.ekey(f.v[k], f.v[k % 4 + 1]) == key then
        return M.ekey(f.v[(k + 1) % 4 + 1], f.v[(k + 2) % 4 + 1])
      end
    end
    return nil
  end
  for _, fi0 in ipairs(edgeFaces[start] or {}) do
    local cur, fi = start, fi0
    for _ = 1, 10000 do
      if faces[fi] then break end
      local f = mesh.faces[fi]
      local opp = opposite(f, cur)
      if not opp then break end
      faces[fi] = true
      edges[opp] = true
      local nextF
      for _, g in ipairs(edgeFaces[opp] or {}) do if g ~= fi then nextF = g break end end
      if not nextF then break end
      cur, fi = opp, nextF
    end
  end
  return edges, faces
end

-- extrude edges into new quads; returns the new edge keys, their vertices and
-- { [old vertex] = its copy }
function M.extrudeEdges(mesh, keys, defaultObj)
  local dup, nedges, nverts = {}, {}, {}
  local function d(vi)
    if not dup[vi] then
      local v = mesh.verts[vi]
      mesh.verts[#mesh.verts+1] = { v[1], v[2], v[3] }
      dup[vi] = #mesh.verts
      nverts[dup[vi]] = true
    end
    return dup[vi]
  end
  local list = {}
  for key in pairs(keys) do list[#list+1] = key end
  table.sort(list)
  local nf = #mesh.faces
  for _, key in ipairs(list) do
    local a, b = M.edgeVerts(key)
    if mesh.verts[a] and mesh.verts[b] then
      -- find a face using the edge to get its winding and object
      local order, o = nil, defaultObj or 1
      for fi = 1, nf do
        local f = mesh.faces[fi]
        local n = #f.v
        for k = 1, n do
          local p, q = f.v[k], f.v[k % n + 1]
          if p == a and q == b then order = "ab" elseif p == b and q == a then order = "ba" end
        end
        if order then o = f.o break end
      end
      local da, db = d(a), d(b)
      if order == "ba" then
        mesh.faces[#mesh.faces+1] = { v = { a, b, db, da }, o = o }
      else
        mesh.faces[#mesh.faces+1] = { v = { b, a, da, db }, o = o }
      end
      nedges[M.ekey(da, db)] = true
    end
  end
  return nedges, nverts, dup
end

-- Loop cut: split the ring of quads that crosses edge `start` in the middle.
-- UVs are split too, so painted pixels stay exactly where they were.
-- Returns the new loop's edge keys (or nil).
-- slide (0..1, single cut only): where the cut sits between the two sides
-- of the loop; 0.5 = middle. Every rung is measured from the same side.
-- (a list: one cut at each of these places, smallest first)
function M.loopCut(mesh, start, faceFilter, cuts, slide)
  cuts = type(slide) == "table" and #slide or math.max(1, math.floor(cuts or 1))
  local ringEdges, ringFaces = M.edgeRing(mesh, start, faceFilter)
  if not next(ringFaces) then return nil end
  local function orient(f)
    for k = 1, 4 do
      if ringEdges[M.ekey(f.v[k], f.v[k % 4 + 1])] and ringEdges[M.ekey(f.v[(k + 1) % 4 + 1], f.v[(k + 2) % 4 + 1])] then
        local v = {}
        for i = 0, 3 do v[i + 1] = f.v[(k - 1 + i) % 4 + 1] end
        return k, v
      end
    end
  end
  -- origin side of every rung, spread from the start edge across the ring
  local origin = {}
  local byEdge = {}
  for fi in pairs(ringFaces) do
    local f = mesh.faces[fi]
    if #f.v == 4 then
      local k0, v = orient(f)
      if k0 then
        for _, key in ipairs({ M.ekey(v[1], v[2]), M.ekey(v[4], v[3]) }) do
          byEdge[key] = byEdge[key] or {}
          table.insert(byEdge[key], v)
        end
      end
    end
  end
  do
    local lo = M.edgeVerts(start)
    origin[start] = lo
    local queue = { start }
    while #queue > 0 do
      local e = table.remove(queue, 1)
      local o = origin[e]
      for _, v in ipairs(byEdge[e] or {}) do
        local k12, k43 = M.ekey(v[1], v[2]), M.ekey(v[4], v[3])
        if e == k12 and not origin[k43] then
          origin[k43] = (o == v[1]) and v[4] or v[3]; queue[#queue+1] = k43
        elseif e == k43 and not origin[k12] then
          origin[k12] = (o == v[4]) and v[1] or v[2]; queue[#queue+1] = k12
        end
      end
    end
  end
  local fracs = {}
  for k = 1, cuts do fracs[k] = type(slide) == "table" and slide[k] or (cuts == 1 and slide) and slide or k / (cuts + 1) end
  -- pts[key] = { {vid, frac from the origin}, ... } in order from the origin
  local pts = {}
  local function along(a, b)
    local key = M.ekey(a, b)
    if not pts[key] then
      local lo, hi = M.edgeVerts(key)
      local o = origin[key] or lo
      local other = (o == lo) and hi or lo
      local p, q = mesh.verts[o], mesh.verts[other]
      local list = {}
      for k = 1, cuts do
        local t = fracs[k]
        mesh.verts[#mesh.verts+1] = { p[1] + (q[1]-p[1])*t, p[2] + (q[2]-p[2])*t, p[3] + (q[3]-p[3])*t }
        list[k] = { #mesh.verts, t }
      end
      pts[key] = { o = o, list = list }
    end
    local e = pts[key]
    local r = {}
    if a == e.o then
      for k = 1, #e.list do r[k] = { e.list[k][1], e.list[k][2] } end
    else
      for k = #e.list, 1, -1 do r[#r+1] = { e.list[k][1], 1 - e.list[k][2] } end
    end
    return r   -- from a to b: { vid, fraction from a }
  end
  local newEdges = {}
  local nf = #mesh.faces
  for fi = 1, nf do
    local f = mesh.faces[fi]
    if ringFaces[fi] and #f.v == 4 then
      local k0, v = orient(f)
      if k0 then
        local uv
        if f.uv then
          uv = {}
          for i = 0, 3 do uv[i + 1] = f.uv[(k0 - 1 + i) % 4 + 1] end
        end
        local la, lb = along(v[1], v[2]), along(v[4], v[3])
        local A, B = { v[1] }, { v[4] }
        local UA, UB
        if uv then UA, UB = { uv[1] }, { uv[4] } end
        for k = 1, cuts do
          A[#A+1] = la[k][1]; B[#B+1] = lb[k][1]
          if uv then
            UA[#UA+1] = cleanUV(lerp2(uv[1], uv[2], la[k][2]))
            UB[#UB+1] = cleanUV(lerp2(uv[4], uv[3], lb[k][2]))
          end
        end
        A[#A+1] = v[2]; B[#B+1] = v[3]
        if uv then UA[#UA+1] = uv[2]; UB[#UB+1] = uv[3] end
        for k = 1, cuts + 1 do
          local g = { v = { A[k], A[k + 1], B[k + 1], B[k] }, o = f.o }
          if uv then g.uv = { UA[k], UA[k + 1], UB[k + 1], UB[k] } end
          if k == 1 then f.v, f.uv = g.v, g.uv else mesh.faces[#mesh.faces+1] = g end
          if k <= cuts then newEdges[M.ekey(A[k + 1], B[k + 1])] = true end
        end
      end
    end
  end
  -- faces that touch a cut edge without being split get the new vertices too
  -- (also cut ones, where the ring crosses itself)
  for fi = 1, #mesh.faces do
    local f = mesh.faces[fi]
    do
      local nv, nuv = {}, f.uv and {} or nil
      local n = #f.v
      local changed = false
      for k = 1, n do
        local a, b = f.v[k], f.v[k % n + 1]
        nv[#nv+1] = a
        if nuv then nuv[#nuv+1] = f.uv[k] end
        if pts[M.ekey(a, b)] then
          changed = true
          for _, x in ipairs(along(a, b)) do
            nv[#nv+1] = x[1]
            if nuv then nuv[#nuv+1] = cleanUV(lerp2(f.uv[k], f.uv[k % n + 1], x[2])) end
          end
        end
      end
      if changed then f.v, f.uv = nv, nuv end
    end
  end
  return newEdges
end

-- the segments a loop cut would add (for the preview): list of {p, q}
function M.loopCutPreview(mesh, start, faceFilter, cuts)
  cuts = math.max(1, math.floor(cuts or 1))
  local ringEdges, ringFaces = M.edgeRing(mesh, start, faceFilter)
  local segs = {}
  for fi in pairs(ringFaces) do
    local f = mesh.faces[fi]
    local k0
    for k = 1, 4 do
      if ringEdges[M.ekey(f.v[k], f.v[k % 4 + 1])] and ringEdges[M.ekey(f.v[(k + 1) % 4 + 1], f.v[(k + 2) % 4 + 1])] then k0 = k break end
    end
    if k0 then
      local v = {}
      for i = 0, 3 do v[i + 1] = mesh.verts[f.v[(k0 - 1 + i) % 4 + 1]] end
      for k = 1, cuts do
        local t = k / (cuts + 1)
        local p = { v[1][1] + (v[2][1]-v[1][1])*t, v[1][2] + (v[2][2]-v[1][2])*t, v[1][3] + (v[2][3]-v[1][3])*t }
        local q = { v[4][1] + (v[3][1]-v[4][1])*t, v[4][2] + (v[3][2]-v[4][2])*t, v[4][3] + (v[3][3]-v[4][3])*t }
        segs[#segs+1] = { p, q }
      end
    end
  end
  return segs
end

-------------------------------------------------------------------------------
-- subdivide / inset / symmetry
-------------------------------------------------------------------------------
-- Splits each selected face into smaller ones (quads into 4). UVs are split
-- too, so the painted pixels stay. Returns the new face set.
function M.subdivide(mesh, faceSet)
  local mids = {}
  local function mid(a, b)
    local key = M.ekey(a, b)
    if not mids[key] then
      local p, q = mesh.verts[a], mesh.verts[b]
      mesh.verts[#mesh.verts+1] = { (p[1]+q[1])/2, (p[2]+q[2])/2, (p[3]+q[3])/2 }
      mids[key] = #mesh.verts
    end
    return mids[key]
  end
  local function avg2(u, v) return { (u[1]+v[1])/2, (u[2]+v[2])/2 } end
  local list = {}
  for fi in pairs(faceSet) do if mesh.faces[fi] then list[#list+1] = fi end end
  table.sort(list)
  local out = {}
  for _, fi in ipairs(list) do
    local f = mesh.faces[fi]
    local n = #f.v
    local m, mu = {}, {}
    for k = 1, n do
      m[k] = mid(f.v[k], f.v[k % n + 1])
      if f.uv then mu[k] = avg2(f.uv[k], f.uv[k % n + 1]) end
    end
    local pieces = {}
    if n == 3 then
      pieces = { { { f.v[1], m[1], m[3] }, f.uv and { f.uv[1], mu[1], mu[3] } },
                 { { m[1], f.v[2], m[2] }, f.uv and { mu[1], f.uv[2], mu[2] } },
                 { { m[3], m[2], f.v[3] }, f.uv and { mu[3], mu[2], f.uv[3] } },
                 { { m[1], m[2], m[3] }, f.uv and { mu[1], mu[2], mu[3] } } }
    else
      local c = M.faceCenter(mesh, f)
      mesh.verts[#mesh.verts+1] = c
      local ci = #mesh.verts
      local cu
      if f.uv then
        cu = { 0, 0 }
        for _, u in ipairs(f.uv) do cu[1] = cu[1] + u[1] / n; cu[2] = cu[2] + u[2] / n end
      end
      for k = 1, n do
        local prev = (k - 2) % n + 1
        pieces[#pieces+1] = { { f.v[k], m[k], ci, m[prev] }, f.uv and { f.uv[k], mu[k], cu, mu[prev] } }
      end
    end
    for i, pc in ipairs(pieces) do
      local g = { v = pc[1], o = f.o }
      if pc[2] then
        g.uv = {}
        for k, u in ipairs(pc[2]) do g.uv[k] = { u[1], u[2] } end
      end
      if i == 1 then mesh.faces[fi] = g; out[fi] = true
      else mesh.faces[#mesh.faces+1] = g; out[#mesh.faces] = true end
    end
  end
  -- neighbours that share a split edge get the midpoint as well
  for fi, f in ipairs(mesh.faces) do
    if not out[fi] then
      local nv, nuv = {}, f.uv and {} or nil
      local changed = false
      local n = #f.v
      for k = 1, n do
        nv[#nv+1] = f.v[k]
        if nuv then nuv[#nuv+1] = f.uv[k] end
        local mk = mids[M.ekey(f.v[k], f.v[k % n + 1])]
        if mk then
          changed = true
          nv[#nv+1] = mk
          if nuv then nuv[#nuv+1] = avg2(f.uv[k], f.uv[k % n + 1]) end
        end
      end
      if changed then f.v, f.uv = nv, nuv end
    end
  end
  return out
end

-- Inset each selected face: an inner copy plus a ring of side faces. The ring
-- and the inner face share the old face's spot on the texture, so painted
-- pixels stay where they are. Returns the inner faces and a rig for
-- M.insetWidth, which moves the inner corners.
function M.inset(mesh, faceSet)
  local list = {}
  for fi in pairs(faceSet) do if mesh.faces[fi] then list[#list+1] = fi end end
  table.sort(list)
  local inner, rig = {}, {}
  for _, fi in ipairs(list) do
    local f = mesh.faces[fi]
    local n = #f.v
    local N = M.faceNormal(mesh, f)
    local frame = f.uv and M.faceFrame(mesh, f)
    local r = { fi = fi, outer = f.v, v = {}, d = {}, uv = f.uv, du = f.uv and {}, ring = {}, max = math.huge }
    for k = 1, n do
      local P = mesh.verts[f.v[k]]
      local kp, kn = (k - 2) % n + 1, k % n + 1
      local ep, en = sub(mesh.verts[f.v[kp]], P), sub(mesh.verts[f.v[kn]], P)
      local lp, ln = len(ep), len(en)
      local dp, dn = norm(ep), norm(en)
      local i1, i2 = norm(cross(N, dn)), norm(cross(dp, N))
      local D = scale(add(i1, i2), 1 / math.max(0.35, 1 + dot(i1, i2)))
      r.d[k] = D
      if f.uv then
        local c = dot(dp, dn)
        local s = 1 - c * c
        local u = f.uv[k]
        if s > 0.02 and lp > 1e-9 and ln > 1e-9 then
          local a, b = dot(D, dp), dot(D, dn)
          local x, y = (a - b * c) / s / lp, (b - a * c) / s / ln
          local up, un = f.uv[kp], f.uv[kn]
          r.du[k] = { (up[1] - u[1]) * x + (un[1] - u[1]) * y, (up[2] - u[2]) * x + (un[2] - u[2]) * y }
        elseif frame then
          local a, b = M.frameToUV(frame, add(P, D))
          local a0, b0 = M.frameToUV(frame, P)
          r.du[k] = { a - a0, b - b0 }
        else r.du[k] = { 0, 0 } end
      end
      mesh.verts[#mesh.verts+1] = { P[1], P[2], P[3] }
      r.v[k] = #mesh.verts
    end
    -- the widest inset that leaves a tenth of every side
    for k = 1, n do
      local j = k % n + 1
      local d = sub(mesh.verts[f.v[j]], mesh.verts[f.v[k]])
      local l = len(d)
      if l > 1e-9 then
        local rate = dot(sub(r.d[k], r.d[j]), d) / l
        if rate > 1e-9 then r.max = math.min(r.max, 0.9 * l / rate) end
      end
    end
    for k = 1, n do
      local j = k % n + 1
      local g = { v = { r.outer[k], r.outer[j], r.v[j], r.v[k] }, o = f.o }
      mesh.faces[#mesh.faces+1] = g
      r.ring[k] = #mesh.faces
    end
    f.v = r.v
    inner[fi] = true
    rig[#rig+1] = r
  end
  M.insetWidth(mesh, rig, 0)
  return inner, rig
end

-- sets the width of the ring in units; returns the width that was possible
function M.insetWidth(mesh, rig, w)
  local used = 0
  for _, r in ipairs(rig) do
    local ww = math.min(math.max(0, w), r.max)
    used = math.max(used, ww)
    local n = #r.v
    local iu = r.uv and {}
    for k = 1, n do
      mesh.verts[r.v[k]] = add(mesh.verts[r.outer[k]], scale(r.d[k], ww))
      if iu then iu[k] = cleanUV { r.uv[k][1] + r.du[k][1] * ww, r.uv[k][2] + r.du[k][2] * ww } end
    end
    if iu then
      mesh.faces[r.fi].uv = iu
      for k = 1, n do
        local j = k % n + 1
        local a, b, c, d = r.uv[k], r.uv[j], iu[j], iu[k]
        mesh.faces[r.ring[k]].uv = { { a[1], a[2] }, { b[1], b[2] }, { c[1], c[2] }, { d[1], d[2] } }
      end
    end
  end
  return used
end

-- vertex -> its mirror across x = 0 (only for vertices that have one)
function M.mirrorMap(mesh, vset, axis)
  axis = axis or 1
  local function key(p)
    local q = { p[1], p[2], p[3] }
    q[axis] = -q[axis]
    return string.format("%d,%d,%d", math.floor(q[1] * 64 + 0.5), math.floor(q[2] * 64 + 0.5), math.floor(q[3] * 64 + 0.5))
  end
  local function own(p) return string.format("%d,%d,%d", math.floor(p[1] * 64 + 0.5), math.floor(p[2] * 64 + 0.5), math.floor(p[3] * 64 + 0.5)) end
  local index = {}
  for vi in pairs(vset) do index[own(mesh.verts[vi])] = vi end
  local map = {}
  for vi in pairs(vset) do
    local m = index[key(mesh.verts[vi])]
    if m then map[vi] = m end
  end
  return map
end

-- Symmetrize object oi: everything on the -X side is replaced by a mirror of
-- the +X side. Faces that cross the middle are cut there, unless they are
-- symmetric already. Mirrored faces share the UVs (paint one side, both change).
-- Returns the number of mirrored faces (nil: nothing on the +X side).
function M.symmetrize(mesh, oi, axis)
  axis = axis or 1
  local eps = 1e-4
  local verts = mesh.verts
  local vset, plus = {}, false
  for _, f in ipairs(mesh.faces) do
    if f.o == oi then
      for _, vi in ipairs(f.v) do
        vset[vi] = true
        if verts[vi][axis] > 0.01 then plus = true end
      end
    end
  end
  if not plus then return nil end
  for vi in pairs(vset) do
    local p = verts[vi]
    if math.abs(p[axis]) < 0.01 then p[axis] = 0 end
  end
  local twin = M.mirrorMap(mesh, vset, axis)
  -- several vertices in one place: no telling which one is the twin
  local claimed = {}
  for vi, t in pairs(twin) do claimed[t] = (claimed[t] or 0) + 1 end
  local keep, src, whole = {}, {}, {}
  local cuts = {}      -- edge -> new vertex in the middle
  local plusEdge = {}  -- edges of the + side that lie in the middle plane
  local flat = {}
  for _, f in ipairs(mesh.faces) do
    if f.o ~= oi then keep[#keep+1] = f
    else
      local pos, neg = false, false
      for _, vi in ipairs(f.v) do
        local x = verts[vi][axis]
        if x > eps then pos = true elseif x < -eps then neg = true end
      end
      if pos and neg then
        local has, sym = {}, true
        for _, vi in ipairs(f.v) do has[vi] = true end
        for _, vi in ipairs(f.v) do
          local x = verts[vi][axis]
          if math.abs(x) > eps and not (twin[vi] and has[twin[vi]] and claimed[twin[vi]] == 1 and claimed[vi] == 1) then sym = false break end
        end
        for k = 1, sym and #f.v or 0 do
          -- edges mirror onto edges, and one across the middle onto itself
          local a, b = f.v[k], f.v[k % #f.v + 1]
          local xa, xb = verts[a][axis], verts[b][axis]
          if xa * xb < 0 and math.abs(xa) > eps and math.abs(xb) > eps and twin[a] ~= b then sym = false break end
          local ta, tb = math.abs(xa) > eps and twin[a] or a, math.abs(xb) > eps and twin[b] or b
          local ok = false
          for j = 1, #f.v do if f.v[j] == tb and f.v[j % #f.v + 1] == ta then ok = true break end end
          if not ok then sym = false break end
        end
        if sym then keep[#keep+1] = f; whole[#whole+1] = f
        else
          -- keep the + part of the face
          local n = #f.v
          local nv, nuv = {}, f.uv and {} or nil
          for k = 1, n do
            local a, b = f.v[k], f.v[k % n + 1]
            local xa, xb = verts[a][axis], verts[b][axis]
            if xa >= -eps then
              nv[#nv+1] = a
              if nuv then nuv[#nuv+1] = f.uv[k] end
            end
            if (xa > eps and xb < -eps) or (xa < -eps and xb > eps) then
              local key = M.ekey(a, b)
              local lo, hi = M.edgeVerts(key)
              if not cuts[key] then
                local P, Q = verts[lo], verts[hi]
                local t = P[axis] / (P[axis] - Q[axis])
                local p = add(P, scale(sub(Q, P), t))
                p[axis] = 0
                verts[#verts+1] = p
                cuts[key] = #verts
              end
              nv[#nv+1] = cuts[key]
              if nuv then nuv[#nuv+1] = cleanUV(lerp2(f.uv[k], f.uv[k % n + 1], xa / (xa - xb))) end
            end
          end
          for _, p in ipairs(splitRepeats(nv, nuv)) do
            if len(newell(verts, p.v)) > 1e-6 then
              local s = fanStart(verts, p.v) or 1
              local g = { v = rotated(p.v, s), uv = p.uv and rotated(p.uv, s), o = oi }
              keep[#keep+1] = g; src[#src+1] = g
            end
          end
        end
      elseif pos then
        keep[#keep+1] = f; src[#src+1] = f
        for k, vi in ipairs(f.v) do plusEdge[M.ekey(vi, f.v[k % #f.v + 1])] = true end
      elseif not neg then
        flat[#flat+1] = f   -- lies in the middle plane
      end
    end
  end
  -- a wall in the middle would end up inside the model
  for _, f in ipairs(flat) do
    local inner = false
    for k, vi in ipairs(f.v) do if plusEdge[M.ekey(vi, f.v[k % #f.v + 1])] then inner = true end end
    if not inner then keep[#keep+1] = f end
  end
  -- faces kept in one piece still border on cut ones
  for _, f in ipairs(whole) do
    local n = #f.v
    local nv, nuv = {}, f.uv and {} or nil
    for k = 1, n do
      local a, b = f.v[k], f.v[k % n + 1]
      nv[#nv+1] = a
      if nuv then nuv[#nuv+1] = f.uv[k] end
      local c = cuts[M.ekey(a, b)]
      if c then
        nv[#nv+1] = c
        if nuv then
          local xa, xb = verts[a][axis], verts[b][axis]
          nuv[#nuv+1] = cleanUV(lerp2(f.uv[k], f.uv[k % n + 1], xa / (xa - xb)))
        end
      end
    end
    f.v, f.uv = nv, nuv
  end
  mesh.faces = keep
  -- the kept faces reach over to the -X side: use their vertices there
  local mv = {}
  for _, f in ipairs(whole) do
    for _, vi in ipairs(f.v) do if verts[vi][axis] > eps then mv[vi] = twin[vi] end end
  end
  local function mirrored(vi)
    local p = verts[vi]
    if math.abs(p[axis]) < eps then return vi end
    if not mv[vi] then
      local q = { p[1], p[2], p[3] }
      q[axis] = -q[axis]
      verts[#verts+1] = q
      mv[vi] = #verts
    end
    return mv[vi]
  end
  for _, f in ipairs(src) do
    local g = { v = {}, o = f.o }
    local n = #f.v
    for k = n, 1, -1 do g.v[#g.v+1] = mirrored(f.v[k]) end
    if f.uv then
      g.uv = {}
      for k = n, 1, -1 do g.uv[#g.uv+1] = { f.uv[k][1], f.uv[k][2] } end
    end
    -- the same first corner: a concave face still draws right
    g.v = rotated(g.v, n)
    if g.uv then g.uv = rotated(g.uv, n) end
    mesh.faces[#mesh.faces+1] = g
  end
  M.cleanup(mesh)
  return #src
end

-------------------------------------------------------------------------------
-- more modeling operations (v0.8): bridge, dissolve, connect, solidify,
-- array, edge slide, grow / shrink selection
-------------------------------------------------------------------------------
-- faces that share an edge with faces of `set` (or a vertex, by = "vert")
function M.growSelection(mesh, sel, filter)
  local vs = M.selectedVerts(mesh, sel)
  local out = { verts = {}, edges = {}, faces = {} }
  for vi in pairs(vs) do out.verts[vi] = true end
  for fi, f in ipairs(mesh.faces) do
    if not filter or filter(f) then
      local n = #f.v
      for k = 1, n do
        local a, b = f.v[k], f.v[k % n + 1]
        if vs[a] then out.faces[fi] = true end
        if vs[a] or vs[b] then
          out.verts[a] = true; out.verts[b] = true
          out.edges[M.ekey(a, b)] = true
        end
      end
    end
  end
  return out
end

-- drops everything that touches something unselected (or an open border)
function M.shrinkSelection(mesh, sel, filter)
  local out = { verts = {}, edges = {}, faces = {} }
  local bad, use = {}, {}
  for fi, f in ipairs(mesh.faces) do
    if not filter or filter(f) then
      local n = #f.v
      for k = 1, n do
        local a, b = f.v[k], f.v[k % n + 1]
        local key = M.ekey(a, b)
        use[key] = (use[key] or 0) + 1
        if sel.mode == "vert" then
          if not sel.verts[a] then bad[b] = true end
          if not sel.verts[b] then bad[a] = true end
        elseif sel.mode == "edge" then
          if not sel.edges[key] then bad[a] = true; bad[b] = true end
        elseif not sel.faces[fi] then bad[a] = true end
      end
    end
  end
  for key, c in pairs(use) do
    if c == 1 then local a, b = M.edgeVerts(key); bad[a] = true; bad[b] = true end
  end
  for vi in pairs(sel.verts) do if not bad[vi] then out.verts[vi] = true end end
  for key in pairs(sel.edges) do
    local a, b = M.edgeVerts(key)
    if not bad[a] and not bad[b] then out.edges[key] = true end
  end
  for fi in pairs(sel.faces) do
    local ok = mesh.faces[fi] ~= nil
    if ok then for _, vi in ipairs(mesh.faces[fi].v) do if bad[vi] then ok = false break end end end
    if ok then out.faces[fi] = true end
  end
  return out
end

-- directed edges (list of {a, b}) joined into chains; every chain is
-- { v = {...}, closed = bool }. nil when they branch or clash.
local function chainsOf(dirs)
  local nxt, prev, order = {}, {}, {}
  for _, e in ipairs(dirs) do
    if nxt[e[1]] or prev[e[2]] then return nil end
    nxt[e[1]] = e[2]; prev[e[2]] = e[1]
    order[#order+1] = e[1]
  end
  table.sort(order)
  local seen, chains = {}, {}
  for pass = 1, 2 do
    for _, s in ipairs(order) do
      if not seen[s] and (pass == 2 or not prev[s]) then
        local c = { v = {}, closed = false }
        local cur = s
        while cur and not seen[cur] do
          seen[cur] = true
          c.v[#c.v+1] = cur
          cur = nxt[cur]
        end
        c.closed = cur == s
        chains[#chains+1] = c
      end
    end
  end
  return chains
end

-- Bridge: joins two open edge loops (or two open edge chains) with faces, or
-- two separate patches of faces, which become the ends of a tunnel / tube.
-- opts = { segs, twist }. Returns the new faces, or nil and the reason.
function M.bridge(mesh, sel, filter, opts)
  opts = opts or {}
  local segs = math.max(1, math.floor(opts.segs or 1))
  local dirs, o = {}, nil
  local remove
  local half = {}
  for fi, f in ipairs(mesh.faces) do
    if not filter or filter(f) then
      local n = #f.v
      for k = 1, n do
        local a, b = f.v[k], f.v[k % n + 1]
        local key = a * EK + b
        half[key] = half[key] or {}
        table.insert(half[key], fi)
      end
    end
  end
  local function fromFaces(set)
    local hs = {}
    for fi in pairs(set) do
      local f = mesh.faces[fi]
      for k = 1, #f.v do hs[f.v[k] * EK + f.v[k % #f.v + 1]] = true end
    end
    local list = {}
    for key in pairs(hs) do list[#list+1] = key end
    table.sort(list)
    for _, key in ipairs(list) do
      local a, b = key // EK, key % EK
      if not hs[b * EK + a] then dirs[#dirs+1] = { a, b } end
    end
    remove = set
  end
  if sel.mode == "face" then
    local set = {}
    for fi in pairs(sel.faces) do if mesh.faces[fi] then set[fi] = true; o = mesh.faces[fi].o end end
    if not next(set) then return nil, "Select two faces (or two open edge loops) to bridge" end
    fromFaces(set)
  else
    local open, solid = {}, false
    local list = {}
    for key in pairs(sel.edges) do list[#list+1] = key end
    table.sort(list)
    for _, key in ipairs(list) do
      local a, b = M.edgeVerts(key)
      local h1, h2 = half[a * EK + b], half[b * EK + a]
      if h1 and h2 then solid = true
      elseif h1 and #h1 == 1 then open[#open+1] = { b, a }; o = mesh.faces[h1[1]].o
      elseif h2 and #h2 == 1 then open[#open+1] = { a, b }; o = mesh.faces[h2[1]].o end
    end
    if solid then
      -- loops around faces of a closed shape: those faces make way
      local set, covered = {}, {}
      for fi, f in ipairs(mesh.faces) do
        if not filter or filter(f) then
          local all = true
          for k = 1, #f.v do if not sel.edges[M.ekey(f.v[k], f.v[k % #f.v + 1])] then all = false break end end
          if all then
            set[fi] = true; o = f.o
            for k = 1, #f.v do covered[M.ekey(f.v[k], f.v[k % #f.v + 1])] = true end
          end
        end
      end
      for _, key in ipairs(list) do if not covered[key] then return nil, "Bridge needs open edges, or the outlines of two faces" end end
      local c = 0
      for _ in pairs(set) do c = c + 1 end
      if c ~= 2 then return nil, "Bridge needs open edges, or the outlines of two faces" end
      fromFaces(set)
    else dirs = open end
  end
  local chains = chainsOf(dirs)
  if not chains then return nil, "The two parts touch each other or branch" end
  if #chains ~= 2 then return nil, "Select exactly two loops to bridge (found " .. #chains .. ")" end
  local A, B = chains[1], chains[2]
  if A.closed ~= B.closed then return nil, "One loop is closed, the other is not" end
  -- the second loop runs the other way in the new faces
  local bv = {}
  for k = #B.v, 1, -1 do bv[#bv+1] = B.v[k] end
  local av = A.v
  local na, nb = #av, #bv
  local verts = mesh.verts
  local off = 0
  if A.closed then
    -- start where the two loops are closest to each other
    local best = math.huge
    for s = 0, nb - 1 do
      local d = 0
      for i = 0, math.max(na, nb) - 1 do
        local p = verts[av[(na >= nb and i or i * na // nb) % na + 1]]
        local q = verts[bv[((nb > na and i or i * nb // na) + s) % nb + 1]]
        local e = sub(p, q)
        d = d + dot(e, e)
      end
      if d < best - 1e-6 then best, off = d, s end
    end
    off = off + math.floor(opts.twist or 0)
  end
  local ea, eb = A.closed and na or na - 1, A.closed and nb or nb - 1
  local function a(i) return av[i % na + 1] end
  local function b(j) return bv[(j + off) % nb + 1] end
  local nv0 = #verts
  -- rows of vertices between the two loops (same number of corners only)
  local rows = {}
  if ea == eb then
    rows[0], rows[segs] = {}, {}
    for i = 0, na - 1 do rows[0][i] = a(i); rows[segs][i] = b(i) end
    for r = 1, segs - 1 do
      rows[r] = {}
      for i = 0, na - 1 do
        local p, q = verts[a(i)], verts[b(i)]
        verts[#verts+1] = add(p, scale(sub(q, p), r / segs))
        rows[r][i] = #verts
      end
    end
  end
  local oldFaces = mesh.faces
  if remove then
    local keep = {}
    for fi, f in ipairs(mesh.faces) do if not remove[fi] then keep[#keep+1] = f end end
    mesh.faces = keep
  else
    mesh.faces = {}
    for fi, f in ipairs(oldFaces) do mesh.faces[fi] = f end
  end
  local added = {}
  local function face(ids)
    for _, fi in ipairs(addPoly(mesh, ids, nil, o or 1)) do added[fi] = true end
  end
  if ea == eb then
    for i = 0, ea - 1 do
      local j = (i + 1) % na
      for r = 0, segs - 1 do face({ rows[r][i], rows[r][j], rows[r + 1][j], rows[r + 1][i] }) end
    end
  else
    local i, j = 0, 0
    while i < ea or j < eb do
      local ti, tj = (i + 1) * eb, (j + 1) * ea
      if ti == tj then face({ a(i), a(i + 1), b(j + 1), b(j) }); i, j = i + 1, j + 1
      elseif ti < tj then face({ a(i), a(i + 1), b(j) }); i = i + 1
      else face({ a(i), b(j + 1), b(j) }); j = j + 1 end
    end
  end
  -- loops that sit on each other's faces leave no room for new ones
  local dirUse, clash = {}, false
  for fi, f in ipairs(mesh.faces) do
    if not filter or filter(f) then
      for k = 1, #f.v do
        local key = f.v[k] * EK + f.v[k % #f.v + 1]
        if dirUse[key] and (added[fi] or added[dirUse[key]]) then clash = true end
        dirUse[key] = fi
      end
      if added[fi] and len(newell(verts, f.v)) < 1e-6 then clash = true end
    end
  end
  if clash then
    mesh.faces = oldFaces
    for vi = #verts, nv0 + 1, -1 do verts[vi] = nil end
    return nil, "Those loops are joined by faces already (for a tunnel, inset the faces first)"
  end
  M.cleanup(mesh)
  return added
end

-- signed area of a UV polygon
local function uvArea(uv)
  local a = 0
  for k = 1, #uv do
    local p, q = uv[k], uv[k % #uv + 1]
    a = a + p[1] * q[2] - q[1] * p[2]
  end
  return a / 2
end

-- joins all faces of a group (list of face indices) into one polygon.
-- Returns ids, uv (nil when the pieces do not continue each other on the
-- texture), or nothing when the outline is not one simple loop.
local function groupOutline(mesh, group)
  local hs, uvAt, sameUV = {}, {}, true
  local area = 0
  local total = { 0, 0, 0 }
  for _, fi in ipairs(group) do
    local f = mesh.faces[fi]
    local n = #f.v
    total = add(total, newell(mesh.verts, f.v))
    if not f.uv then sameUV = false else area = area + uvArea(f.uv) end
    for k = 1, n do
      local a, b = f.v[k], f.v[k % n + 1]
      if hs[a * EK + b] then return nil end
      hs[a * EK + b] = true
      if f.uv then
        local u = uvAt[a]
        if not u then uvAt[a] = f.uv[k]
        elseif math.abs(u[1] - f.uv[k][1]) > 1e-3 or math.abs(u[2] - f.uv[k][2]) > 1e-3 then sameUV = false end
      end
    end
  end
  local dirs = {}
  for key in pairs(hs) do
    local a, b = key // EK, key % EK
    if not hs[b * EK + a] then dirs[#dirs+1] = { a, b } end
  end
  table.sort(dirs, function(p, q) if p[1] ~= q[1] then return p[1] < q[1] end return p[2] < q[2] end)
  local chains = chainsOf(dirs)
  if not chains or #chains ~= 1 or not chains[1].closed or #chains[1].v < 3 then return nil end
  local ids = chains[1].v
  -- folded onto itself: no sensible polygon
  if dot(newell(mesh.verts, ids), total) <= 1e-9 then return nil end
  local uv
  if sameUV then
    uv = {}
    for k, vi in ipairs(ids) do uv[k] = { uvAt[vi][1], uvAt[vi][2] } end
    if math.abs(uvArea(uv) - area) > 1e-3 * math.max(1, math.abs(area)) then uv = nil end
  end
  return ids, uv
end

-- Dissolve edges: the faces on both sides become one; vertices that are left
-- in the middle of a straight edge go too. Returns how many edges went.
-- `corners` (optional set of vertices): these are removed as well.
function M.dissolve(mesh, edgeSet, filter, corners)
  local backup = M.copy(mesh)
  local edgeFaces = M.topology(mesh, filter)
  local parent = {}
  local function find(x)
    while parent[x] and parent[x] ~= x do x = parent[x] end
    return x
  end
  local ends, list = {}, {}
  for key in pairs(edgeSet) do list[#list+1] = key end
  table.sort(list)
  for _, key in ipairs(list) do
    local fs = edgeFaces[key]
    if fs and #fs == 2 and fs[1] ~= fs[2] then
      local a, b = find(fs[1]), find(fs[2])
      if a ~= b then parent[b] = a end
      parent[a] = parent[a] or a
      local x, y = M.edgeVerts(key)
      ends[x] = true; ends[y] = true
    end
  end
  local groups, roots = {}, {}
  for fi = 1, #mesh.faces do
    if parent[fi] then
      local r = find(fi)
      if not groups[r] then groups[r] = {}; roots[#roots+1] = r end
      table.insert(groups[r], fi)
    end
  end
  local gone, new, done = {}, {}, 0
  for _, r in ipairs(roots) do
    local ids, uv = groupOutline(mesh, groups[r])
    if ids and fanStart(mesh.verts, ids) then
      for _, fi in ipairs(groups[r]) do gone[fi] = true end
      new[#new+1] = { ids = ids, uv = uv, o = mesh.faces[r].o }
      done = done + 1
    end
  end
  local before = 0
  for _ in pairs(edgeFaces) do before = before + 1 end
  -- vertices with two edges left: on a straight line (or asked for)
  local keep = {}
  for fi, f in ipairs(mesh.faces) do if not gone[fi] then keep[#keep+1] = f end end
  local polys = {}
  for _, f in ipairs(keep) do if not filter or filter(f) then polys[#polys+1] = { ids = f.v, uv = f.uv, f = f } end end
  for _, g in ipairs(new) do polys[#polys+1] = g end
  local nb, exists = {}, {}
  for _, p in ipairs(polys) do
    local n = #p.ids
    for k = 1, n do
      local vi = p.ids[k]
      exists[M.ekey(vi, p.ids[k % n + 1])] = true
      if ends[vi] or (corners and corners[vi]) then
        nb[vi] = nb[vi] or { n = 0, list = {}, polys = {} }
        local t = nb[vi]
        for _, x in ipairs({ p.ids[(k - 2) % n + 1], p.ids[k % n + 1] }) do
          if not t[x] then t[x] = true; t.n = t.n + 1; t.list[#t.list+1] = x end
        end
        t.polys[#t.polys+1] = p
      end
    end
  end
  local cand = {}
  for vi in pairs(nb) do cand[#cand+1] = vi end
  table.sort(cand)
  local removed = 0
  for _, vi in ipairs(cand) do
    local t = nb[vi]
    if t.n == 2 then
      local d1 = norm(sub(mesh.verts[t.list[1]], mesh.verts[vi]))
      local d2 = norm(sub(mesh.verts[t.list[2]], mesh.verts[vi]))
      local straight = dot(d1, d2) < -0.9999
      local ok = straight or (corners and corners[vi]) or (ends[vi] and not corners)
      for _, p in ipairs(t.polys) do
        if #p.ids <= 3 then ok = false
        elseif ok then
          local rest = {}
          for _, x in ipairs(p.ids) do if x ~= vi then rest[#rest+1] = x end end
          if dot(newell(mesh.verts, rest), newell(mesh.verts, p.ids)) <= 1e-9 then ok = false end
        end
      end
      -- the two neighbours must not be joined already
      if ok and exists[M.ekey(t.list[1], t.list[2])] then ok = false end
      if ok then
        exists[M.ekey(t.list[1], t.list[2])] = true
        for _, p in ipairs(t.polys) do
          for k, x in ipairs(p.ids) do
            if x == vi then
              table.remove(p.ids, k)
              if p.uv then table.remove(p.uv, k) end
              break
            end
          end
        end
        -- the neighbours now see each other
        for i = 1, 2 do
          local q, other = nb[t.list[i]], t.list[3 - i]
          if q then
            q[vi] = nil
            q[other] = true
            for j, x in ipairs(q.list) do if x == vi then q.list[j] = other end end
          end
        end
        removed = removed + 1
      end
    end
  end
  if done == 0 and removed == 0 then return 0 end
  -- two faces on the same corners would be left: rather leave it all alone
  local sets = {}
  for _, p in ipairs(polys) do
    local ids = {}
    for k, vi in ipairs(p.ids) do ids[k] = vi end
    table.sort(ids)
    local key = table.concat(ids, ",")
    if sets[key] then mesh.faces = backup.faces; return 0 end
    sets[key] = true
  end
  mesh.faces = {}
  for _, f in ipairs(keep) do
    if (not filter or filter(f)) and #f.v > 3 then
      local s = fanStart(mesh.verts, f.v)
      if s and s ~= 1 then f.v, f.uv = rotated(f.v, s), f.uv and rotated(f.uv, s) end
    end
    mesh.faces[#mesh.faces+1] = f
  end
  local out = {}
  for _, g in ipairs(new) do
    local s = fanStart(mesh.verts, g.ids) or 1
    mesh.faces[#mesh.faces+1] = { v = rotated(g.ids, s), uv = g.uv and rotated(g.uv, s), o = g.o }
    out[#mesh.faces] = true
  end
  M.cleanup(mesh)
  return done + removed, out
end

-- Dissolve vertices: the faces around each become one face
function M.dissolveVerts(mesh, set, filter)
  local edges = {}
  for _, key in ipairs(M.edgeList(mesh, filter)) do
    local a, b = M.edgeVerts(key)
    if set[a] or set[b] then edges[key] = true end
  end
  -- a vertex with two edges only leaves the outline; the others take their edges along
  local edgeFaces, vertEdges = M.topology(mesh, filter)
  for vi in pairs(set) do
    if vertEdges[vi] and #vertEdges[vi] == 2 then
      for _, key in ipairs(vertEdges[vi]) do
        local a, b = M.edgeVerts(key)
        local other = a == vi and b or a
        if not (set[other] and vertEdges[other] and #vertEdges[other] > 2) then edges[key] = nil end
      end
    end
  end
  return M.dissolve(mesh, edges, filter, set)
end

-- cuts face fi from corner i to corner j; the new face goes to the end.
-- Returns nil when the cut would not lie inside the face.
local function splitFace(mesh, fi, i, j)
  local f = mesh.faces[fi]
  local n = #f.v
  if i > j then i, j = j, i end
  if j - i < 2 or (i == 1 and j == n) then return nil end
  local P, Q = { v = {}, uv = f.uv and {}, o = f.o }, { v = {}, uv = f.uv and {}, o = f.o }
  for k = i, j do P.v[#P.v+1] = f.v[k]; if P.uv then P.uv[#P.uv+1] = { f.uv[k][1], f.uv[k][2] } end end
  for k = j, i + n do
    local m = (k - 1) % n + 1
    Q.v[#Q.v+1] = f.v[m]; if Q.uv then Q.uv[#Q.uv+1] = { f.uv[m][1], f.uv[m][2] } end
  end
  local N = newell(mesh.verts, f.v)
  local small = 1e-6 * dot(N, N)
  for _, g in ipairs({ P, Q }) do
    if dot(newell(mesh.verts, g.v), N) <= small then return nil end
    local s = fanStart(mesh.verts, g.v)
    if not s then return nil end
    g.v, g.uv = rotated(g.v, s), g.uv and rotated(g.uv, s)
  end
  mesh.faces[fi] = P
  mesh.faces[#mesh.faces+1] = Q
  return #mesh.faces
end

local function indexOf(list, x) for k, v in ipairs(list) do if v == x then return k end end end

-- Connect vertices (J): a new edge between selected vertices of the same
-- face. Two vertices further apart are joined by a straight cut across the
-- faces between them. UVs are cut too: painted pixels stay.
-- Returns the set of new edges, or nil and the reason.
function M.connect(mesh, set, filter)
  local ids = {}
  for vi in pairs(set) do if mesh.verts[vi] then ids[#ids+1] = vi end end
  table.sort(ids)
  if #ids < 2 then return nil, "Select two or more vertices to connect" end
  local new, exists = {}, {}
  for _, key in ipairs(M.edgeList(mesh, filter)) do exists[key] = true end
  local nf = #mesh.faces
  local stack = {}
  for fi = 1, nf do if not filter or filter(mesh.faces[fi]) then stack[#stack+1] = fi end end
  while #stack > 0 do
    local fi = table.remove(stack)
    local f = mesh.faces[fi]
    local at = {}
    for k, vi in ipairs(f.v) do if set[vi] then at[#at+1] = k end end
    if #at >= 2 then
      for i = 1, #at do
        local p, q = at[i], at[i % #at + 1]
        local a, b = f.v[p], f.v[q]
        if not exists[M.ekey(a, b)] then
          local gi = splitFace(mesh, fi, p, q)
          if gi then
            new[M.ekey(a, b)] = true; exists[M.ekey(a, b)] = true
            stack[#stack+1] = fi; stack[#stack+1] = gi
            break
          end
        end
      end
    end
  end
  if next(new) then return new end
  if #ids > 2 then return nil, "No face has two of those vertices with room for an edge" end

  -- a cut across several faces, along the plane through both vertices
  local a, b = ids[1], ids[2]
  local pa, pb = mesh.verts[a], mesh.verts[b]
  local nsum = { 0, 0, 0 }
  for _, f in ipairs(mesh.faces) do
    if not filter or filter(f) then
      for _, vi in ipairs(f.v) do if vi == a or vi == b then nsum = add(nsum, M.faceNormal(mesh, f)) end end
    end
  end
  if exists[M.ekey(a, b)] then return nil, "Those vertices are connected already" end
  local pn = cross(sub(pb, pa), nsum)
  if len(pn) < 1e-6 then return nil, "No clear way between those vertices" end
  pn = norm(pn)
  local function side(p) return dot(sub(p, pa), pn) end
  local work = M.copy(mesh)
  local cur, seenF = a, {}
  local dir = norm(sub(pb, pa))
  for _ = 1, 400 do
    local best
    for fi, f in ipairs(work.faces) do
      if (not filter or filter(f)) and not seenF[fi] then
        local at = indexOf(f.v, cur)
        if at then
          local n = #f.v
          local goal = indexOf(f.v, b)
          if goal then best = { fi = fi, at = at, to = goal, score = math.huge } break end
          for k = 1, n do
            local j = k % n + 1
            local p, q = work.verts[f.v[k]], work.verts[f.v[j]]
            local d1, d2 = side(p), side(q)
            local c
            if math.abs(d1) < 1e-4 then
              if k ~= at then c = { fi = fi, at = at, to = k, p = p } end
            elseif math.abs(d2) >= 1e-4 and d1 * d2 < 0 and k ~= at and j ~= at then
              local t = d1 / (d1 - d2)
              c = { fi = fi, at = at, edge = { f.v[k], f.v[j] }, t = t, p = add(p, scale(sub(q, p), t)) }
            end
            if c then
              local step = sub(c.p, work.verts[cur])
              c.score = dot(norm(step), dir)
              -- the first step heads for the target, later ones just go on
              if (cur ~= a or c.score > 1e-3) and (not best or c.score > best.score + 1e-9) then best = c end
            end
          end
        end
      end
    end
    if not best then return nil, "No clear way between those vertices" end
    local target = best.to and work.faces[best.fi].v[best.to]
    if best.edge then
      work.verts[#work.verts+1] = { best.p[1], best.p[2], best.p[3] }
      target = #work.verts
      for _, f in ipairs(work.faces) do
        local n = #f.v
        for k = 1, n do
          local x, y = f.v[k], f.v[k % n + 1]
          local t = (x == best.edge[1] and y == best.edge[2]) and best.t
            or (x == best.edge[2] and y == best.edge[1]) and 1 - best.t
          if t then
            table.insert(f.v, k + 1, target)
            if f.uv then table.insert(f.uv, k + 1, cleanUV(lerp2(f.uv[k], f.uv[k % n + 1], t))) end
            break
          end
        end
      end
    end
    local f = work.faces[best.fi]
    local i, j = indexOf(f.v, cur), indexOf(f.v, target)
    local n = #f.v
    seenF[best.fi] = true
    if math.abs(i - j) ~= 1 and math.abs(i - j) ~= n - 1 then
      local gi = not exists[M.ekey(cur, target)] and splitFace(work, best.fi, i, j)
      if not gi then return nil, "No clear way between those vertices" end
      seenF[gi] = true
    end
    new[M.ekey(cur, target)] = true
    cur = target
    if cur == b then
      mesh.verts, mesh.faces = work.verts, work.faces
      return new
    end
  end
  return nil, "No clear way between those vertices"
end

-- Solidify: gives open surfaces a thickness. Works on every connected piece
-- that contains one of the faces and has open edges; the outside stays where
-- it is (with its painting), the inside is new. Returns the new faces.
function M.solidify(mesh, faceSet, t, filter)
  local edgeFaces = M.topology(mesh, filter)
  local list = {}
  for fi in pairs(faceSet) do if mesh.faces[fi] then list[#list+1] = fi end end
  table.sort(list)
  local seen, added, why = {}, {}, "Those faces are closed already: Solidify is for open surfaces"
  for _, root in ipairs(list) do
    if not seen[root] and (not filter or filter(mesh.faces[root])) then
      local piece, stack = {}, { root }
      seen[root] = true
      local open, bad = {}, false
      while #stack > 0 do
        local fi = table.remove(stack)
        piece[#piece+1] = fi
        local f = mesh.faces[fi]
        for k = 1, #f.v do
          local a, b = f.v[k], f.v[k % #f.v + 1]
          local fs = edgeFaces[M.ekey(a, b)]
          if #fs == 1 then open[#open+1] = { a, b }
          elseif #fs > 2 then bad = true
          else
            local gi = fs[1] == fi and fs[2] or fs[1]
            local g = mesh.faces[gi]
            local i = indexOf(g.v, a)
            if g.v[i % #g.v + 1] == b then bad = true end
            if not seen[gi] then seen[gi] = true; stack[#stack+1] = gi end
          end
        end
      end
      if bad then why = "Some faces there are flipped or overlap: fix the normals first (N)"
      elseif #open > 0 then
        table.sort(piece)
        -- every vertex moves so that all its faces end up t further in
        local normals = {}
        for _, fi in ipairs(piece) do
          local N = M.faceNormal(mesh, mesh.faces[fi])
          for _, vi in ipairs(mesh.faces[fi].v) do
            local l = normals[vi] or {}
            normals[vi] = l
            local known = false
            for _, m in ipairs(l) do if dot(m, N) > 0.999 then known = true end end
            if not known and len(N) > 0.5 then l[#l+1] = N end
          end
        end
        local inner = {}
        for vi, l in pairs(normals) do inner[#inner+1] = vi end
        table.sort(inner)
        local dup = {}
        for _, vi in ipairs(inner) do
          local s = { 0, 0, 0 }
          for _, m in ipairs(normals[vi]) do s = add(s, m) end
          s = norm(s)
          local d = 0
          for _, m in ipairs(normals[vi]) do d = d + dot(s, m) / #normals[vi] end
          local q = add(mesh.verts[vi], scale(s, -t / math.max(0.35, d)))
          for k = 1, 3 do
            local r = math.floor(q[k] * 2 + 0.5) / 2
            if math.abs(q[k] - r) < 1e-6 then q[k] = r end
          end
          mesh.verts[#mesh.verts+1] = q
          dup[vi] = #mesh.verts
        end
        for _, fi in ipairs(piece) do
          local f = mesh.faces[fi]
          local g = { v = {}, o = f.o }
          -- same first corner, other way round
          g.v[1] = dup[f.v[1]]
          for k = #f.v, 2, -1 do g.v[#g.v+1] = dup[f.v[k]] end
          mesh.faces[#mesh.faces+1] = g
          added[#mesh.faces] = true
        end
        local o = mesh.faces[piece[1]].o
        for _, e in ipairs(open) do
          mesh.faces[#mesh.faces+1] = { v = { e[2], e[1], dup[e[1]], dup[e[2]] }, o = o }
          added[#mesh.faces] = true
        end
      end
    end
  end
  if not next(added) then return nil, why end
  return added
end

-- Array: count - 1 more copies of the faces, each moved by `off` from the one
-- before. The copies share the texture spots (paint one, all change).
-- Returns the set of new faces.
function M.array(mesh, faceSet, count, off)
  local list = {}
  for fi in pairs(faceSet) do if mesh.faces[fi] then list[#list+1] = fi end end
  table.sort(list)
  local added = {}
  for i = 1, count - 1 do
    local dup = {}
    for _, fi in ipairs(list) do
      local f = mesh.faces[fi]
      local g = { v = {}, o = f.o }
      for k, vi in ipairs(f.v) do
        if not dup[vi] then
          local v = mesh.verts[vi]
          mesh.verts[#mesh.verts+1] = { v[1] + off[1] * i, v[2] + off[2] * i, v[3] + off[3] * i }
          dup[vi] = #mesh.verts
        end
        g.v[k] = dup[vi]
      end
      if f.uv then
        g.uv = {}
        for k, uv in ipairs(f.uv) do g.uv[k] = { uv[1], uv[2] } end
      end
      mesh.faces[#mesh.faces+1] = g
      added[#mesh.faces] = true
    end
  end
  return added
end

-- Edge slide (G G): selected edges move along the edges that lead away from
-- them on either side. Returns a rig for M.slideTo, or nil and the reason.
-- rig.items[vertex] = { p, [1] = left target, [2] = right target }, where a
-- target is { p = position, uvs = { { from = uv, d = shift }, ... } }.
function M.slideRig(mesh, edgeSet, filter)
  local edgeFaces, vertEdges = M.topology(mesh, filter)
  local at, list = {}, {}
  for key in pairs(edgeSet) do if edgeFaces[key] then list[#list+1] = key end end
  table.sort(list)
  if #list == 0 then return nil, "Select edges to slide" end
  for _, key in ipairs(list) do
    local a, b = M.edgeVerts(key)
    for _, vi in ipairs({ a, b }) do
      at[vi] = at[vi] or {}
      table.insert(at[vi], key)
      if #at[vi] > 2 then return nil, "Edge Slide needs a simple chain of edges, not a crossing" end
    end
  end
  local dirOf = {}
  for _, s in ipairs(list) do
    if not dirOf[s] then
      local a, b = M.edgeVerts(s)
      dirOf[s] = { a, b }
      local queue = { s }
      while #queue > 0 do
        local e = table.remove(queue)
        local d = dirOf[e]
        for side = 1, 2 do
          for _, g in ipairs(at[d[side]]) do
            if not dirOf[g] then
              local x, y = M.edgeVerts(g)
              local other = x == d[side] and y or x
              dirOf[g] = side == 2 and { d[2], other } or { other, d[1] }
              queue[#queue+1] = g
            end
          end
        end
      end
    end
  end
  local items = {}
  local function offer(vi, side, f, kn)
    local x = f.v[kn]
    if edgeSet[M.ekey(vi, x)] then return end
    local it = items[vi]
    if it[side] then return end
    local t = { p = { mesh.verts[x][1], mesh.verts[x][2], mesh.verts[x][3] }, uvs = {} }
    -- the faces along that edge say which way the painting moves
    for _, gi in ipairs(edgeFaces[M.ekey(vi, x)]) do
      local g = mesh.faces[gi]
      if g.uv then
        local a, b = g.uv[indexOf(g.v, vi)], g.uv[indexOf(g.v, x)]
        t.uvs[#t.uvs+1] = { from = { a[1], a[2] }, d = { b[1] - a[1], b[2] - a[2] } }
      end
    end
    it[side] = t
  end
  for vi in pairs(at) do local p = mesh.verts[vi]; items[vi] = { p = { p[1], p[2], p[3] } } end
  for _, key in ipairs(list) do
    local a, b = dirOf[key][1], dirOf[key][2]
    for _, fi in ipairs(edgeFaces[key]) do
      local f = mesh.faces[fi]
      local n = #f.v
      for k = 1, n do
        local j = k % n + 1
        if f.v[k] == a and f.v[j] == b then
          offer(a, 1, f, (k - 2) % n + 1); offer(b, 1, f, j % n + 1)
        elseif f.v[k] == b and f.v[j] == a then
          offer(b, 2, f, (k - 2) % n + 1); offer(a, 2, f, j % n + 1)
        end
      end
    end
  end
  local rig = { items = items, uvs = {}, can = { false, false } }
  for _, it in pairs(items) do
    for s = 1, 2 do if it[s] then rig.can[s] = true end end
  end
  if not rig.can[1] and not rig.can[2] then return nil, "Those edges have nothing to slide along" end
  -- texture corners that move along: all that sit on the reference corner
  for fi, f in ipairs(mesh.faces) do
    if f.uv then
      for k, vi in ipairs(f.v) do
        if items[vi] then rig.uvs[#rig.uvs+1] = { fi = fi, k = k, vi = vi, uv = { f.uv[k][1], f.uv[k][2] } } end
      end
    end
  end
  return rig
end

-- t from -1 (all the way right) to 1 (left); px (optional): the same distance
-- in units for every vertex instead of the same fraction
function M.slideTo(mesh, rig, t, px)
  local side = t >= 0 and 1 or 2
  local frac = {}
  for vi, it in pairs(rig.items) do
    local g = it[side]
    local u = 0
    if g then
      u = math.abs(t)
      if px then
        local l = len(sub(g.p, it.p))
        u = l > 1e-9 and math.min(1, px / l) or 0
      end
      u = math.min(u, 0.98)
      mesh.verts[vi] = add(it.p, scale(sub(g.p, it.p), u))
    else
      mesh.verts[vi] = { it.p[1], it.p[2], it.p[3] }
    end
    frac[vi] = u
  end
  for _, c in ipairs(rig.uvs) do
    local g = rig.items[c.vi][side]
    local uv = { c.uv[1], c.uv[2] }
    for _, r in ipairs(g and g.uvs or {}) do
      if math.abs(r.from[1] - uv[1]) < 1e-3 and math.abs(r.from[2] - uv[2]) < 1e-3 then
        uv = cleanUV { uv[1] + r.d[1] * frac[c.vi], uv[2] + r.d[2] * frac[c.vi] }
        break
      end
    end
    mesh.faces[c.fi].uv[c.k] = uv
  end
end

-- texel <-> 3D mapping of a face (affine, from its first non-degenerate
-- triangle): used for mirrored painting
function M.faceFrame(mesh, f)
  if not f.uv or #f.uv < 3 then return nil end
  local n = #f.v
  for k = 2, n - 1 do
    local P0, P1, P2 = mesh.verts[f.v[1]], mesh.verts[f.v[k]], mesh.verts[f.v[k + 1]]
    local U0, U1, U2 = f.uv[1], f.uv[k], f.uv[k + 1]
    local du1, dv1 = U1[1] - U0[1], U1[2] - U0[2]
    local du2, dv2 = U2[1] - U0[1], U2[2] - U0[2]
    local det = du1 * dv2 - du2 * dv1
    if math.abs(det) > 1e-6 then
      local e1, e2 = sub(P1, P0), sub(P2, P0)
      -- Gram matrix for 3D -> (a, b)
      local g11, g12, g22 = dot(e1, e1), dot(e1, e2), dot(e2, e2)
      local gd = g11 * g22 - g12 * g12
      if math.abs(gd) > 1e-9 then
        return { P0 = P0, e1 = e1, e2 = e2, U0 = U0, du1 = du1, dv1 = dv1, du2 = du2, dv2 = dv2, det = det,
                 g11 = g11, g12 = g12, g22 = g22, gd = gd }
      end
    end
  end
  return nil
end

function M.frameToWorld(fr, u, v)
  local du, dv = u - fr.U0[1], v - fr.U0[2]
  local a = (du * fr.dv2 - fr.du2 * dv) / fr.det
  local b = (fr.du1 * dv - du * fr.dv1) / fr.det
  return { fr.P0[1] + fr.e1[1]*a + fr.e2[1]*b, fr.P0[2] + fr.e1[2]*a + fr.e2[2]*b, fr.P0[3] + fr.e1[3]*a + fr.e2[3]*b }
end

function M.frameToUV(fr, p)
  local d = sub(p, fr.P0)
  local r1, r2 = dot(d, fr.e1), dot(d, fr.e2)
  local a = (r1 * fr.g22 - r2 * fr.g12) / fr.gd
  local b = (fr.g11 * r2 - fr.g12 * r1) / fr.gd
  return fr.U0[1] + fr.du1 * a + fr.du2 * b, fr.U0[2] + fr.dv1 * a + fr.dv2 * b
end

-- the face of the same object that mirrors face fi across x = 0 (or nil)
function M.mirrorFace(mesh, fi, axis)
  axis = axis or 1
  local f = mesh.faces[fi]
  local c = M.faceCenter(mesh, f)
  c[axis] = -c[axis]
  local best, bd = nil, 0.25
  for gi, g in ipairs(mesh.faces) do
    if g.o == f.o and #g.v == #f.v then
      local d = M.faceCenter(mesh, g)
      local dd = math.abs(d[1] - c[1]) + math.abs(d[2] - c[2]) + math.abs(d[3] - c[3])
      if dd < bd then best, bd = gi, dd end
    end
  end
  return best
end

-------------------------------------------------------------------------------
-- serialization-------------------------------------------------------------------------------
-- serialization into sprite properties (plain nested number arrays: no
-- 64K string limit, survives save/load, and is undoable by Aseprite)
-------------------------------------------------------------------------------
function M.serialize(mesh)
  local verts = {}
  for _, v in ipairs(mesh.verts) do
    verts[#verts+1] = v[1]; verts[#verts+1] = v[2]; verts[#verts+1] = v[3]
  end
  local faces = {}
  for _, f in ipairs(mesh.faces) do
    local a = { #f.v, f.uv and 1 or 0 }
    for _, vi in ipairs(f.v) do a[#a+1] = vi end
    if f.uv then
      for _, uv in ipairs(f.uv) do a[#a+1] = uv[1]; a[#a+1] = uv[2] end
    end
    a[#a+1] = f.o or 1
    faces[#faces+1] = a
  end
  local names, hidden, uids, parents, pivots = {}, {}, {}, {}, {}
  for i, o in ipairs(mesh.objects or {}) do
    names[i] = o.name; hidden[i] = o.hidden and 1 or 0; uids[i] = o.uid or 0
    parents[i] = o.parent or 0
    -- { 1, x, y, z } = own pivot, { 0 } = the middle of the vertices
    pivots[i] = o.pivot and { 1, o.pivot[1], o.pivot[2], o.pivot[3] } or { 0 }
  end
  return { version = 3, verts = verts, faces = faces, objects = names, hidden = hidden, uids = uids,
           parents = parents, pivots = pivots, nextUid = mesh.nextUid or 1 }
end

function M.deserialize(t)
  local mesh = M.new()
  if type(t) ~= "table" or type(t.verts) ~= "table" or type(t.faces) ~= "table" then
    return mesh
  end
  for i = 1, #t.verts, 3 do
    mesh.verts[#mesh.verts+1] = { tonumber(t.verts[i]) or 0, tonumber(t.verts[i+1]) or 0, tonumber(t.verts[i+2]) or 0 }
  end
  if type(t.objects) == "table" then
    for i, name in ipairs(t.objects) do
      mesh.objects[i] = { name = tostring(name), hidden = type(t.hidden) == "table" and t.hidden[i] == 1,
                          uid = type(t.uids) == "table" and tonumber(t.uids[i]) or nil }
      local par = type(t.parents) == "table" and tonumber(t.parents[i]) or 0
      if par > 0 then mesh.objects[i].parent = par end
      local pv = type(t.pivots) == "table" and t.pivots[i]
      if type(pv) == "table" and pv[1] == 1 and pv[2] and pv[3] and pv[4] then mesh.objects[i].pivot = { pv[2], pv[3], pv[4] } end
    end
  end
  mesh.nextUid = tonumber(t.nextUid) or 1
  local nv = #mesh.verts
  for _, a in ipairs(t.faces) do
    if type(a) ~= "table" then a = {} end
    local n, hasUV = a[1], a[2] == 1
    local f = { v = {} }
    local ok = type(n) == "number" and n >= 3
    if ok then
      for k = 1, n do
        local vi = a[2 + k]
        if type(vi) ~= "number" or vi < 1 or vi > nv then ok = false break end
        f.v[k] = math.floor(vi)
      end
    end
    if ok and hasUV then
      f.uv = {}
      for k = 1, n do
        local u, v = a[2 + n + (k-1)*2 + 1], a[2 + n + (k-1)*2 + 2]
        if type(u) ~= "number" or type(v) ~= "number" then f.uv = nil break end
        f.uv[k] = { u, v }
      end
    end
    if ok then
      local o = a[2 + n + (hasUV and 2 * n or 0) + 1]
      if type(o) == "number" then f.o = math.floor(o) end
      mesh.faces[#mesh.faces+1] = f
    end
  end
  M.normalize(mesh)
  return mesh
end

-------------------------------------------------------------------------------
-- OBJ export (one "o" block per object) and import
-------------------------------------------------------------------------------
local function objName(s) return (tostring(s):gsub("%s", "_")) end

function M.toOBJ(mesh, texW, texH, mtlName, unitScale)
  unitScale = unitScale or (1 / 16)
  local out = { "# Brushmesh export", "mtllib " .. mtlName .. ".mtl" }
  for _, v in ipairs(mesh.verts) do
    out[#out+1] = string.format("v %.5f %.5f %.5f", v[1]*unitScale, v[2]*unitScale, v[3]*unitScale)
  end
  local vt, vn = 0, 0
  local blocks = {}
  for _, f in ipairs(mesh.faces) do
    local n = M.faceNormal(mesh, f)
    out[#out+1] = string.format("vn %.5f %.5f %.5f", n[1], n[2], n[3])
    vn = vn + 1
    local parts = { "f" }
    for k, vi in ipairs(f.v) do
      local uv = f.uv and f.uv[k] or { 0, 0 }
      out[#out+1] = string.format("vt %.6f %.6f", uv[1] / texW, 1 - uv[2] / texH)
      vt = vt + 1
      parts[#parts+1] = vi .. "/" .. vt .. "/" .. vn
    end
    local o = f.o or 1
    blocks[o] = blocks[o] or {}
    table.insert(blocks[o], table.concat(parts, " "))
  end
  for oi = 1, math.max(1, #mesh.objects) do
    if blocks[oi] then
      local o = mesh.objects[oi]
      out[#out+1] = "o " .. objName(o and o.name or "model")
      out[#out+1] = "usemtl texture"
      out[#out+1] = "s off"
      for _, l in ipairs(blocks[oi]) do out[#out+1] = l end
    end
  end
  return table.concat(out, "\n") .. "\n"
end

-- faces as triangle fans, per object: { [oi] = { {p1,p2,p3, uv1,uv2,uv3, n} } }
local function trianglesByObject(mesh, unitScale, texW, texH, pivots)
  local out = {}
  for _, f in ipairs(mesh.faces) do
    local o = f.o or 1
    out[o] = out[o] or {}
    local n = M.faceNormal(mesh, f)
    local c = pivots and pivots[o] or { 0, 0, 0 }
    local function P(k) local v = mesh.verts[f.v[k]]; return { (v[1]-c[1])*unitScale, (v[2]-c[2])*unitScale, (v[3]-c[3])*unitScale } end
    local function U(k) local uv = f.uv and f.uv[k] or { 0, 0 }; return { uv[1] / texW, uv[2] / texH } end
    for k = 2, #f.v - 1 do
      table.insert(out[o], { P(1), P(k), P(k + 1), U(1), U(k), U(k + 1), n })
    end
  end
  return out
end

function M.toSTL(mesh, name, unitScale)
  local out = { "solid " .. objName(name) }
  for _, tris in pairs(trianglesByObject(mesh, unitScale or 1/16, 1, 1)) do
    for _, t in ipairs(tris) do
      out[#out+1] = string.format("facet normal %.5f %.5f %.5f", t[7][1], t[7][2], t[7][3])
      out[#out+1] = "outer loop"
      for k = 1, 3 do out[#out+1] = string.format("vertex %.5f %.5f %.5f", t[k][1], t[k][2], t[k][3]) end
      out[#out+1] = "endloop"
      out[#out+1] = "endfacet"
    end
  end
  out[#out+1] = "endsolid " .. objName(name)
  return table.concat(out, "\n") .. "\n"
end

function M.toPLY(mesh, texW, texH, texName, unitScale)
  local verts, faces = {}, {}
  for _, f in ipairs(mesh.faces) do
    local idx = {}
    for k, vi in ipairs(f.v) do
      local v = mesh.verts[vi]
      local uv = f.uv and f.uv[k] or { 0, 0 }
      local s = unitScale or 1/16
      verts[#verts+1] = string.format("%.5f %.5f %.5f %.6f %.6f", v[1]*s, v[2]*s, v[3]*s, uv[1] / texW, 1 - uv[2] / texH)
      idx[#idx+1] = #verts - 1
    end
    faces[#faces+1] = #idx .. " " .. table.concat(idx, " ")
  end
  local head = { "ply", "format ascii 1.0", "comment Brushmesh export", "comment TextureFile " .. texName,
    "element vertex " .. #verts, "property float x", "property float y", "property float z",
    "property float s", "property float t",
    "element face " .. #faces, "property list uchar int vertex_indices", "end_header" }
  return table.concat(head, "\n") .. "\n" .. table.concat(verts, "\n") .. "\n" .. table.concat(faces, "\n") .. "\n"
end

local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
function M.base64(data)
  local out = {}
  for i = 1, #data, 3 do
    local a, b, c = data:byte(i, i + 2)
    local n = a * 65536 + (b or 0) * 256 + (c or 0)
    local c1 = (n >> 18) & 63; local c2 = (n >> 12) & 63; local c3 = (n >> 6) & 63; local c4 = n & 63
    out[#out+1] = B64:sub(c1 + 1, c1 + 1) .. B64:sub(c2 + 1, c2 + 1)
      .. (b and B64:sub(c3 + 1, c3 + 1) or "=") .. (c and B64:sub(c4 + 1, c4 + 1) or "=")
  end
  return table.concat(out)
end

local function jstr(s)
  return '"' .. tostring(s):gsub('[%c"\\]', function(c) return string.format("\\u%04x", c:byte()) end) .. '"'
end
local function num(x)
  if x ~= x or x == math.huge or x == -math.huge then x = 0 end
  return (string.format("%.7g", x))
end
local function nums(t)
  local o = {}
  for i, x in ipairs(t) do o[i] = num(x) end
  return "[" .. table.concat(o, ",") .. "]"
end

-- glTF 2.0, one file: buffers and the texture (PNG bytes) embedded as data
-- URIs; nearest-neighbour sampling keeps pixels crisp. One node per object,
-- placed at its pivot and hung on its parent's node, so the parts can be
-- posed further in the game engine.
-- anim (optional) = { step = bool, clips = { { name, times = { seconds },
--   poses = { { [oi] = pose }, ... one per time } } } }: one animation per clip
-- glb = true: the same as one binary .glb (smaller; the texture and the
-- numbers are stored as they are instead of as text)
function M.toGLTF(mesh, texW, texH, pngBytes, unitScale, anim, glb)
  unitScale = unitScale or 1/16
  local pivots, parent, used = {}, {}, {}
  for oi in ipairs(mesh.objects) do pivots[oi] = M.pivotOf(mesh, oi); parent[oi] = M.parentOf(mesh, oi) end
  for _, f in ipairs(mesh.faces) do used[f.o or 1] = true end
  -- a parent without visible faces still needs its node
  for oi in ipairs(mesh.objects) do
    if used[oi] then local p = parent[oi]; while p do used[p] = true; p = parent[p] end end
  end
  local tris = trianglesByObject(mesh, unitScale, texW, texH, pivots)
  local bin, binLen = {}, 0
  local bufferViews, accessors, meshes, nodes = {}, {}, {}, {}
  -- one float array = one buffer view = one accessor; returns its index
  local function addAccessor(list, size, kind, target, withRange)
    local mn, mx, parts = {}, {}, {}
    for k = 1, size do mn[k], mx[k] = math.huge, -math.huge end
    for i, x in ipairs(list) do
      parts[i] = string.pack("<f", x)
      if withRange then
        local v = string.unpack("<f", parts[i])   -- as stored: 32 bit
        local k = (i - 1) % size + 1
        if v < mn[k] then mn[k] = v end
        if v > mx[k] then mx[k] = v end
      end
    end
    local bytes = table.concat(parts)
    bin[#bin+1] = bytes
    bufferViews[#bufferViews+1] = string.format('{"buffer":0,"byteOffset":%d,"byteLength":%d%s}', binLen, #bytes,
      target and (',"target":' .. target) or "")
    binLen = binLen + #bytes
    local range = ""
    if withRange then
      local a, b = {}, {}
      for k = 1, size do a[k], b[k] = string.format("%.9g", mn[k]), string.format("%.9g", mx[k]) end
      range = ',"min":[' .. table.concat(a, ",") .. '],"max":[' .. table.concat(b, ",") .. "]"
    end
    accessors[#accessors+1] = string.format('{"bufferView":%d,"componentType":5126,"count":%d,"type":"%s"%s}',
      #bufferViews - 1, #list // size, kind, range)
    return #accessors - 1
  end
  local oids, nodeOf = {}, {}
  for oi in ipairs(mesh.objects) do if used[oi] then nodeOf[oi] = #oids; oids[#oids+1] = oi end end
  local function place(oi, pose)
    local c, p = pivots[oi], parent[oi] and pivots[parent[oi]] or { 0, 0, 0 }
    local t = pose and pose.t or { 0, 0, 0 }
    return { (c[1] + t[1] - p[1]) * unitScale, (c[2] + t[2] - p[2]) * unitScale, (c[3] + t[3] - p[3]) * unitScale }
  end
  local first = anim and anim.clips[1] and anim.clips[1].poses[1] or {}
  local roots = {}
  for _, oi in ipairs(oids) do
    local name = jstr(objName(mesh.objects[oi].name or "Object"))
    local meshRef = ""
    if tris[oi] then
      local pos, nrm, tex = {}, {}, {}
      for _, t in ipairs(tris[oi]) do
        local n = t[7]
        if n[1]^2 + n[2]^2 + n[3]^2 < 0.5 then n = { 0, 1, 0 } end
        for k = 1, 3 do
          for a = 1, 3 do pos[#pos+1] = t[k][a]; nrm[#nrm+1] = n[a] end
          tex[#tex+1] = t[k + 3][1]; tex[#tex+1] = t[k + 3][2]
        end
      end
      local ap = addAccessor(pos, 3, "VEC3", 34962, true)
      local an = addAccessor(nrm, 3, "VEC3", 34962)
      local at = addAccessor(tex, 2, "VEC2", 34962)
      meshes[#meshes+1] = string.format('{"name":%s,"primitives":[{"attributes":{"POSITION":%d,"NORMAL":%d,"TEXCOORD_0":%d},"material":0}]}',
        name, ap, an, at)
      meshRef = ',"mesh":' .. (#meshes - 1)
    end
    local kids = {}
    for _, k in ipairs(oids) do if parent[k] == oi then kids[#kids+1] = nodeOf[k] end end
    if not parent[oi] then roots[#roots+1] = nodeOf[oi] end
    local pose = first[oi]
    local s = '{"name":' .. name .. meshRef .. ',"translation":' .. nums(place(oi, pose))
    if pose then s = s .. ',"rotation":' .. nums({ pose.q[2], pose.q[3], pose.q[4], pose.q[1] }) .. ',"scale":' .. nums(pose.s) end
    if #kids > 0 then s = s .. ',"children":[' .. table.concat(kids, ",") .. "]" end
    nodes[#nodes+1] = s .. "}"
  end
  local animations = {}
  for _, clip in ipairs(anim and anim.clips or {}) do
    if #clip.times > 1 then
      local samplers, channels = {}, {}
      local ain = addAccessor(clip.times, 1, "SCALAR", nil, true)
      for _, oi in ipairs(oids) do
        local moves, scaled = false, false
        for _, ps in ipairs(clip.poses) do
          if ps[oi] then
            moves = true
            for k = 1, 3 do if math.abs(ps[oi].s[k] - 1) > 1e-6 then scaled = true end end
          end
        end
        if moves then
          local tr, ro, sc, last = {}, {}, {}, nil
          for _, ps in ipairs(clip.poses) do
            local p = ps[oi] or M.poseIdentity()
            local at, q = place(oi, p), p.q
            -- neighbouring rotations on the same side, so nothing spins the long way
            if last and q[1]*last[1] + q[2]*last[2] + q[3]*last[3] + q[4]*last[4] < 0 then q = { -q[1], -q[2], -q[3], -q[4] } end
            last = q
            for k = 1, 3 do tr[#tr+1] = at[k]; sc[#sc+1] = p.s[k] end
            ro[#ro+1] = q[2]; ro[#ro+1] = q[3]; ro[#ro+1] = q[4]; ro[#ro+1] = q[1]
          end
          for _, ch in ipairs({ { "translation", tr, 3, "VEC3" }, { "rotation", ro, 4, "VEC4" }, { "scale", sc, 3, "VEC3" } }) do
            if ch[1] ~= "scale" or scaled then
              samplers[#samplers+1] = string.format('{"input":%d,"output":%d,"interpolation":"%s"}', ain,
                addAccessor(ch[2], ch[3], ch[4]), anim.step and "STEP" or "LINEAR")
              channels[#channels+1] = string.format('{"sampler":%d,"target":{"node":%d,"path":"%s"}}', #samplers - 1, nodeOf[oi], ch[1])
            end
          end
        end
      end
      if #channels > 0 then
        animations[#animations+1] = '{"name":' .. jstr(clip.name) .. ',"samplers":[' .. table.concat(samplers, ",")
          .. '],"channels":[' .. table.concat(channels, ",") .. "]}"
      end
    end
  end
  local image = '"uri":"data:image/png;base64,' .. (glb and "" or M.base64(pngBytes or "")) .. '"'
  if glb then
    bin[#bin+1] = pngBytes or ""
    bufferViews[#bufferViews+1] = string.format('{"buffer":0,"byteOffset":%d,"byteLength":%d}', binLen, #(pngBytes or ""))
    image = '"bufferView":' .. (#bufferViews - 1)
  end
  local data = table.concat(bin)
  -- empty lists are not allowed in glTF: leave them out
  local function list(key, t) return #t > 0 and ('"' .. key .. '":[' .. table.concat(t, ",") .. '],') or "" end
  local json = '{"asset":{"version":"2.0","generator":"Brushmesh for Aseprite"},"scene":0,'
    .. '"scenes":[{' .. (#roots > 0 and '"nodes":[' .. table.concat(roots, ",") .. "]" or "") .. '}],'
    .. list("nodes", nodes) .. list("meshes", meshes)
    .. '"materials":[{"name":"texture","pbrMetallicRoughness":{"baseColorTexture":{"index":0},"metallicFactor":0,"roughnessFactor":1},"alphaMode":"MASK","alphaCutoff":0.5,"doubleSided":false}],'
    .. '"textures":[{"sampler":0,"source":0}],'
    .. '"samplers":[{"magFilter":9728,"minFilter":9728,"wrapS":33071,"wrapT":33071}],'
    .. list("animations", animations) .. list("accessors", accessors) .. list("bufferViews", bufferViews)
    .. (#data > 0 and '"buffers":[{"byteLength":' .. #data
      .. (glb and "" or ',"uri":"data:application/octet-stream;base64,' .. M.base64(data) .. '"') .. '}],' or "")
    .. '"images":[{"mimeType":"image/png",' .. image .. '}]}'
  if not glb then return json end
  -- header, then two chunks, each filled up to a multiple of 4 bytes
  json = json .. (" "):rep(-#json % 4)
  data = data .. ("\0"):rep(-#data % 4)
  return string.pack("<c4I4I4", "glTF", 2, 12 + 8 + #json + 8 + #data)
    .. string.pack("<I4c4", #json, "JSON") .. json .. string.pack("<I4c4", #data, "BIN\0") .. data
end

--[[
  Parse OBJ text. Returns { objects = { {name, faces = { {v={xyz...}, uv={{u,v}}|nil} } } },
  mtllib = name or nil }. Coordinates are raw (caller scales).
]]
function M.parseOBJ(text)
  local V, VT = {}, {}
  local objects = {}
  local cur
  local mtllib
  local function num(x)
    x = tonumber(x) or 0
    return x == x and math.abs(x) < 1e7 and x or 0
  end
  local function begin(name)
    cur = { name = name, faces = {} }
    objects[#objects+1] = cur
  end
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do
    line = line:gsub("\r", "")
    local tag, rest = line:match("^%s*(%S+)%s*(.*)$")
    if tag == "v" then
      local x, y, z = rest:match("^(%S+)%s+(%S+)%s+(%S+)")
      V[#V+1] = { num(x), num(y), num(z) }
    elseif tag == "vt" then
      local u, v = rest:match("^(%S+)%s*(%S*)")
      VT[#VT+1] = { num(u), num(v) }
    elseif tag == "o" or (tag == "g" and (not cur or #cur.faces > 0)) then
      begin(rest ~= "" and rest or "Object")
    elseif tag == "mtllib" then
      mtllib = rest:gsub("%s+$", "")
    elseif tag == "f" then
      if not cur then begin("Object") end
      local fv, fuv, okUV = {}, {}, true
      for tok in rest:gmatch("%S+") do
        local a, b = tok:match("^(-?%d+)/?(-?%d*)")
        local vi = tonumber(a)
        if vi then
          if vi < 0 then vi = #V + 1 + vi end
          local p = V[vi]
          if p then
            fv[#fv+1] = p
            local ti = tonumber(b)
            if ti then
              if ti < 0 then ti = #VT + 1 + ti end
              if VT[ti] then fuv[#fuv+1] = VT[ti] else okUV = false end
            else
              okUV = false
            end
          end
        end
      end
      if #fv >= 3 then
        cur.faces[#cur.faces+1] = { v = fv, uv = (okUV and #fuv == #fv) and fuv or nil }
      end
    end
  end
  local list = {}
  for _, o in ipairs(objects) do if #o.faces > 0 then list[#list+1] = o end end
  return { objects = list, mtllib = mtllib }
end

--[[
  Add parsed OBJ objects to `mesh`. opts: scale (units -> pixels), texW, texH,
  useUV, floor (put on y=0 and center in x/z). Returns the new object indices.
]]
function M.addOBJ(mesh, parsed, opts)
  local s = opts.scale or 16
  -- bounds for placement
  local mn = { math.huge, math.huge, math.huge }
  local mx = { -math.huge, -math.huge, -math.huge }
  for _, o in ipairs(parsed.objects) do
    for _, f in ipairs(o.faces) do
      for _, p in ipairs(f.v) do
        for k = 1, 3 do
          mn[k] = math.min(mn[k], p[k] * s); mx[k] = math.max(mx[k], p[k] * s)
        end
      end
    end
  end
  local off = { 0, 0, 0 }
  if opts.floor and mn[1] < math.huge then
    -- (opts.x = where its left side goes; else it stands in the middle)
    off = { opts.x and opts.x - mn[1] or -(mn[1] + mx[1]) / 2, -mn[2], -(mn[3] + mx[3]) / 2 }
  end
  local ids = {}
  for _, o in ipairs(parsed.objects) do
    local oi = M.addObject(mesh, o.name)
    ids[#ids+1] = oi
    local map = {}
    for _, f in ipairs(o.faces) do
      local nf = { v = {}, o = oi }
      for k, p in ipairs(f.v) do
        if not map[p] then
          mesh.verts[#mesh.verts+1] = { p[1] * s + off[1], p[2] * s + off[2], p[3] * s + off[3] }
          map[p] = #mesh.verts
        end
        nf.v[k] = map[p]
      end
      if opts.useUV and f.uv then
        nf.uv = {}
        for k, t in ipairs(f.uv) do nf.uv[k] = { t[1] * opts.texW, (1 - t[2]) * opts.texH } end
      end
      mesh.faces[#mesh.faces+1] = nf
    end
  end
  return ids
end

return M
