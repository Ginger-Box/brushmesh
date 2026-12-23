-- Pixel 3D: mesh data and modeling operations.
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
  if #pts < 2 then return {} end
  local rings = {}
  for i, q in ipairs(pts) do
    local ring = {}
    if q[1] < 1e-6 then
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
  if not first.pole then
    local c = {}
    for j = segments, 1, -1 do c[#c+1] = first[j] end
    capFaces[#capFaces+1] = c
  end
  if not last.pole then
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
-- bevel: cuts selected edges off with a flat strip `width` wide.
-- edgeSet = { [ekey] = true }. Returns the set of new faces (or nil).
-------------------------------------------------------------------------------
function M.bevel(mesh, edgeSet, width, faceFilter)
  local edgeFaces = {}
  for fi, f in ipairs(mesh.faces) do
    if not faceFilter or faceFilter(f, fi) then
      local n = #f.v
      for k = 1, n do
        local key = M.ekey(f.v[k], f.v[k % n + 1])
        edgeFaces[key] = edgeFaces[key] or {}
        table.insert(edgeFaces[key], fi)
      end
    end
  end
  local sel = {}
  local any = false
  for key in pairs(edgeSet) do
    if edgeFaces[key] and #edgeFaces[key] == 2 then sel[key] = true; any = true end
  end
  if not any then return nil end
  local selAt = {}
  for key in pairs(sel) do
    local a, b = M.edgeVerts(key)
    selAt[a] = (selAt[a] or 0) + 1
    selAt[b] = (selAt[b] or 0) + 1
  end
  -- keep the strip narrower than half of every edge it slides along
  local w = width
  for key in pairs(edgeFaces) do
    local a, b = M.edgeVerts(key)
    if selAt[a] or selAt[b] then
      local l = len(sub(mesh.verts[a], mesh.verts[b]))
      if not sel[key] then w = math.min(w, l * 0.49) end
    end
  end
  for fi, f in ipairs(mesh.faces) do
    if (not faceFilter or faceFilter(f, fi)) then
      local n = #f.v
      for k = 1, n do
        local a = f.v[k]
        if selAt[a] then
          for _, nb in ipairs({ f.v[(k - 2) % n + 1], f.v[k % n + 1] }) do
            local l = len(sub(mesh.verts[a], mesh.verts[nb]))
            if sel[M.ekey(a, nb)] then
              -- a selected edge that shares the face with another: room for both
            else
              w = math.min(w, l * 0.49)
            end
          end
        end
      end
    end
  end
  if w <= 1e-4 then return nil end
  -- new vertices, shared by position around each original vertex
  local byPos = {}
  local function vertAt(a, p)
    local key = a .. ":" .. math.floor(p[1] * 1000 + 0.5) .. "," .. math.floor(p[2] * 1000 + 0.5) .. "," .. math.floor(p[3] * 1000 + 0.5)
    local vi = byPos[key]
    if not vi then
      mesh.verts[#mesh.verts+1] = p
      vi = #mesh.verts
      byPos[key] = vi
    end
    return vi
  end
  local newAt = {}     -- newAt[fi][a] = list of new vertex ids replacing a in face fi
  local nf = #mesh.faces
  for fi = 1, nf do
    local f = mesh.faces[fi]
    if not faceFilter or faceFilter(f, fi) then
      local n = #f.v
      local nv, nuv = {}, f.uv and {} or nil
      local changed = false
      for k = 1, n do
        local a = f.v[k]
        local pk, nk = (k - 2) % n + 1, k % n + 1
        if selAt[a] then
          changed = true
          local p, q = f.v[pk], f.v[nk]
          local A = mesh.verts[a]
          local dp = norm(sub(mesh.verts[p], A))
          local dn = norm(sub(mesh.verts[q], A))
          local lp = len(sub(mesh.verts[p], A))
          local ln = len(sub(mesh.verts[q], A))
          local sp, sn = sel[M.ekey(p, a)], sel[M.ekey(a, q)]
          local list = {}
          local uvA = f.uv and f.uv[k]
          local function uvAlong(tp, tn)
            if not uvA then return nil end
            local up, un = f.uv[pk], f.uv[nk]
            return { uvA[1] + (up[1] - uvA[1]) * tp + (un[1] - uvA[1]) * tn,
                     uvA[2] + (up[2] - uvA[2]) * tp + (un[2] - uvA[2]) * tn }
          end
          if sp and sn then
            list[1] = { add(A, add(scale(dp, w), scale(dn, w))), uvAlong(w / lp, w / ln) }
          elseif sn then
            list[1] = { add(A, scale(dp, w)), uvAlong(w / lp, 0) }
          elseif sp then
            list[1] = { add(A, scale(dn, w)), uvAlong(0, w / ln) }
          else
            list[1] = { add(A, scale(dp, w)), uvAlong(w / lp, 0) }
            list[2] = { add(A, scale(dn, w)), uvAlong(0, w / ln) }
          end
          newAt[fi] = newAt[fi] or {}
          newAt[fi][a] = {}
          for _, e in ipairs(list) do
            local vi = vertAt(a, e[1])
            table.insert(newAt[fi][a], vi)
            nv[#nv+1] = vi
            if nuv then nuv[#nuv+1] = e[2] end
          end
        else
          nv[#nv+1] = a
          if nuv then nuv[#nuv+1] = f.uv[k] end
        end
      end
      if changed then f.v, f.uv = nv, nuv end
    end
  end
  local added = {}
  local o = nil
  -- the strips
  for key in pairs(sel) do
    local F, G = edgeFaces[key][1], edgeFaces[key][2]
    local a, b = M.edgeVerts(key)
    -- orient: in the original F the edge ran a -> b or b -> a
    local f = mesh.faces[F]
    local aF, bF = newAt[F][a][1], newAt[F][b][1]
    local aG, bG = newAt[G][a][1], newAt[G][b][1]
    -- in F the new verts keep the old order; find which way the edge ran
    local runsAB = false
    for k = 1, #f.v do
      if f.v[k] == aF and f.v[k % #f.v + 1] == bF then runsAB = true end
    end
    local quad = runsAB and { bF, aF, aG, bG } or { aF, bF, bG, aG }
    local clean = {}
    for _, vi in ipairs(quad) do if clean[#clean] ~= vi and clean[1] ~= vi then clean[#clean+1] = vi end end
    if #clean >= 3 then
      mesh.faces[#mesh.faces+1] = { v = clean, o = f.o }
      added[#mesh.faces] = true
    end
  end
  -- corners where several bevelled edges meet
  local around = {}
  for fi, byA in pairs(newAt) do
    for a, list in pairs(byA) do
      around[a] = around[a] or {}
      table.insert(around[a], fi)
    end
  end
  for a, fis in pairs(around) do
    if (selAt[a] or 0) >= 2 then
      -- walk the faces around `a` (and the strips) through shared edges:
      -- collect the edges among the new vertices of a that have only one face
      local verts = {}
      for _, fi in ipairs(fis) do for _, vi in ipairs(newAt[fi][a]) do verts[vi] = true end end
      local count = 0
      for _ in pairs(verts) do count = count + 1 end
      if count >= 3 then
        local half = {}   -- directed edges used by faces, among `verts`
        for fi, f in ipairs(mesh.faces) do
          local n = #f.v
          for k = 1, n do
            local x, y = f.v[k], f.v[k % n + 1]
            if verts[x] and verts[y] then half[x .. ">" .. y] = { x, y } end
          end
        end
        -- the hole's boundary runs opposite to the faces' edges
        local nextOf = {}
        for _, e in pairs(half) do
          if not half[e[2] .. ">" .. e[1]] then nextOf[e[2]] = e[1] end
        end
        local start = next(nextOf)
        if start then
          local poly, cur, guard = {}, start, 0
          repeat
            poly[#poly+1] = cur
            cur = nextOf[cur]
            guard = guard + 1
          until not cur or cur == start or guard > 64
          if cur == start and #poly >= 3 then
            mesh.faces[#mesh.faces+1] = { v = poly, o = mesh.faces[fis[1]].o }
            added[#mesh.faces] = true
          end
        end
      end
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

-- Extrude selected faces as one region. Returns new face selection + extrude direction.
function M.extrude(mesh, sel)
  local faces = {}
  for fi in pairs(sel.faces) do if mesh.faces[fi] then faces[#faces+1] = fi end end
  if #faces == 0 then return nil end
  table.sort(faces)

  -- count undirected edges inside the region
  local count = {}
  local function key(a, b) if a < b then return a .. "_" .. b else return b .. "_" .. a end end
  for _, fi in ipairs(faces) do
    local f = mesh.faces[fi]
    for k = 1, #f.v do
      local kk = key(f.v[k], f.v[k % #f.v + 1])
      count[kk] = (count[kk] or 0) + 1
    end
  end

  -- duplicate region vertices
  local dup = {}
  for _, fi in ipairs(faces) do
    for _, vi in ipairs(mesh.faces[fi].v) do
      if not dup[vi] then
        local v = mesh.verts[vi]
        mesh.verts[#mesh.verts+1] = { v[1], v[2], v[3] }
        dup[vi] = #mesh.verts
      end
    end
  end

  -- side walls along boundary edges (direction taken from the face winding)
  local dir = { 0, 0, 0 }
  for _, fi in ipairs(faces) do
    local f = mesh.faces[fi]
    dir = add(dir, M.faceNormal(mesh, f))
    for k = 1, #f.v do
      local a, b = f.v[k], f.v[k % #f.v + 1]
      if count[key(a, b)] == 1 then
        mesh.faces[#mesh.faces+1] = { v = { a, b, dup[b], dup[a] }, o = f.o }
      end
    end
  end
  -- move the cap onto the new vertices (UVs stay: the painting moves with the cap)
  for _, fi in ipairs(faces) do
    local f = mesh.faces[fi]
    for k, vi in ipairs(f.v) do f.v[k] = dup[vi] end
  end

  local nsel = {}
  for _, fi in ipairs(faces) do nsel[fi] = true end
  return nsel, norm(dir)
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

-- splits the given faces (set of face indices) into triangles (fan);
-- UVs are kept, so the texture does not move
function M.triangulate(mesh, faceSet)
  local out = {}
  local add = {}
  for fi in pairs(faceSet) do
    local f = mesh.faces[fi]
    if f and #f.v > 3 then
      local v, uv = f.v, f.uv
      for k = 2, #v - 1 do
        local nf = { v = { v[1], v[k], v[k + 1] }, o = f.o }
        if uv then nf.uv = { { uv[1][1], uv[1][2] }, { uv[k][1], uv[k][2] }, { uv[k+1][1], uv[k+1][2] } } end
        for key, val in pairs(f) do if nf[key] == nil and key ~= "v" and key ~= "uv" then nf[key] = val end end
        if k == 2 then mesh.faces[fi] = nf; out[fi] = true else add[#add+1] = nf end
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

-- Merge selected vertices at their center.
function M.merge(mesh, set)
  local ids = {}
  for vi in pairs(set) do ids[#ids+1] = vi end
  if #ids < 2 then return false end
  table.sort(ids)
  local target = ids[1]
  mesh.verts[target] = M.center(mesh, set)
  local keep = {}
  for _, f in ipairs(mesh.faces) do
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
    if #nv >= 3 then
      f.v, f.uv = nv, nuv
      keep[#keep+1] = f
    end
  end
  mesh.faces = keep
  M.cleanup(mesh)
  return true
end

-- Make a face from selected vertices (sorted around their center, facing `viewDir`).
function M.makeFace(mesh, set, viewDir, oi)
  local ids = {}
  for vi in pairs(set) do ids[#ids+1] = vi end
  if #ids < 3 then return nil end
  local c = M.center(mesh, set)
  -- plane normal: largest cross product among spokes
  local n = { 0, 0, 0 }
  for i = 1, #ids do
    local a = sub(mesh.verts[ids[i]], c)
    local b = sub(mesh.verts[ids[i % #ids + 1]], c)
    local cr = cross(a, b)
    if dot(cr, n) < 0 then cr = scale(cr, -1) end
    n = add(n, cr)
  end
  n = norm(n)
  if len(n) < 0.5 then return nil end
  local u = norm(sub(mesh.verts[ids[1]], c))
  local v = cross(n, u)
  table.sort(ids, function(a, b)
    local pa, pb = sub(mesh.verts[a], c), sub(mesh.verts[b], c)
    return math.atan(dot(pa, v), dot(pa, u)) < math.atan(dot(pb, v), dot(pb, u))
  end)
  mesh.faces[#mesh.faces+1] = { v = ids, o = oi or 1 }
  -- make it face the camera
  if viewDir and dot(M.faceNormal(mesh, mesh.faces[#mesh.faces]), viewDir) > 0 then
    M.flip(mesh, { faces = { [#mesh.faces] = true } })
  end
  return #mesh.faces
end

-------------------------------------------------------------------------------
-- UV: pixel-perfect per-face islands, 1 unit = 1 texel
-------------------------------------------------------------------------------

-- project a face to its own plane; returns local 2D coords (min at 0,0) and size
function M.projectFace(mesh, f)
  local n = M.faceNormal(mesh, f)
  local ua, va
  if math.abs(n[2]) > 0.7071 then
    ua = { 1, 0, 0 }
    va = n[2] > 0 and { 0, 0, 1 } or { 0, 0, -1 }
  else
    ua = norm(cross({ 0, 1, 0 }, n))
    va = { 0, -1, 0 }
    -- tilted walls: keep v perpendicular to u inside the face plane
    va = norm(cross(n, ua)); va = scale(va, -1)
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
  end
  for _, p in ipairs(pts) do p[1] = p[1] - minu; p[2] = p[2] - minv end
  local w = math.max(1, math.ceil(maxu - minu - 1e-4))
  local h = math.max(1, math.ceil(maxv - minv - 1e-4))
  return pts, w, h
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

function M.faceCover(f)
  if not f.uv then return {} end
  return M.cover(f.uv)
end

-- occupancy bitmap: rows of booleans
local function newGrid(w, h)
  return { w = w, h = h, cells = {} }
end
local function gridMarkRect(g, r, gap)
  local cells, gw = g.cells, g.w
  for yy = math.max(0, r.y - gap), math.min(g.h - 1, r.y + r.h - 1 + gap) do
    local row = yy * gw
    for xx = math.max(0, r.x - gap), math.min(gw - 1, r.x + r.w - 1 + gap) do
      cells[row + xx] = true
    end
  end
end
-- can the shape (list of rects, relative) sit at (x, y)?
local function gridFits(g, rects, x, y)
  local cells, gw = g.cells, g.w
  for _, r in ipairs(rects) do
    local rx, ry = x + r.x, y + r.y
    if rx < 0 or ry < 0 or rx + r.w > gw or ry + r.h > g.h then return false end
    for yy = ry, ry + r.h - 1 do
      local row = yy * gw
      for xx = rx, rx + r.w - 1 do
        if cells[row + xx] then return false end
      end
    end
  end
  return true
end
-- bottom-left placement: the lowest row first, then the leftmost spot
local function gridFind(g, rects, bw, bh)
  local cells, gw = g.cells, g.w
  local r1 = rects[1]
  for y = 0, g.h - bh do
    local x = 0
    while x <= gw - bw do
      -- fast reject on the first rect's top-left cell
      if cells[(y + r1.y) * gw + x + r1.x] then
        x = x + 1
      elseif gridFits(g, rects, x, y) then
        return x, y
      else
        x = x + 1
      end
    end
  end
  return nil
end

-- the 2D transform that puts edge (a2 -> b2) of a new face onto (a1 -> b1);
-- only quarter turns (keeps pixels on the grid). nil if impossible.
local function edgeXform(a1, b1, a2, b2)
  local d1x, d1y = b1[1] - a1[1], b1[2] - a1[2]
  local d2x, d2y = b2[1] - a2[1], b2[2] - a2[2]
  if abs(abs(d1x) + abs(d1y) - (abs(d2x) + abs(d2y))) > 1e-3 then return nil end
  if not ((abs(d1x) < 1e-4 or abs(d1y) < 1e-4) and (abs(d2x) < 1e-4 or abs(d2y) < 1e-4)) then return nil end
  -- rotations by 0/90/180/270: (x,y) -> (c*x - s*y, s*x + c*y)
  for _, cs in ipairs({ { 1, 0 }, { 0, 1 }, { -1, 0 }, { 0, -1 } }) do
    local c, sn = cs[1], cs[2]
    local rx, ry = c * d2x - sn * d2y, sn * d2x + c * d2y
    if abs(rx - d1x) < 1e-3 and abs(ry - d1y) < 1e-3 then
      local ax, ay = c * a2[1] - sn * a2[2], sn * a2[1] + c * a2[2]
      local tx, ty = a1[1] - ax, a1[2] - ay
      return function(p) return { c * p[1] - sn * p[2] + tx, sn * p[1] + c * p[2] + ty } end
    end
  end
  return nil
end

local function rectsOverlap(a, b)
  return a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h
end

-- Unfolds the given faces (all of one object) into islands.
-- Neighbours are joined in order of how flat their shared edge is (Kruskal):
-- a cylinder's side becomes one strip, a sphere becomes gores, a cube a cross.
-- Joins only quarter-turn (keeps pixels square) and never overlap.
-- Returns a list of islands: { faces = {fi...}, pts = {fi -> pts}, rects = runs, w, h }
local function buildIslands(mesh, fis, maxSize, separate, minDot)
  minDot = minDot or -0.5
  local proj, inSet, normal = {}, {}, {}
  local edgeFaces = {}
  for _, fi in ipairs(fis) do
    local f = mesh.faces[fi]
    local pts = M.projectFace(mesh, f)
    -- one handedness for every face so nothing comes out mirrored
    -- (faces wound counter-clockwise from outside have a negative area with
    -- the image's y going down)
    if signedArea(pts) > 0 then
      for _, p in ipairs(pts) do p[1] = -p[1] end
    end
    proj[fi] = pts
    inSet[fi] = true
    normal[fi] = M.faceNormal(mesh, f)
    local n = #f.v
    for k = 1, n do
      local a, b = f.v[k], f.v[k % n + 1]
      local key = a < b and (a .. ":" .. b) or (b .. ":" .. a)
      edgeFaces[key] = edgeFaces[key] or {}
      table.insert(edgeFaces[key], { fi = fi, k = k })
    end
  end
  -- every face starts as its own island
  local islOf, islands = {}, {}
  local function rounded(pts)
    local out = {}
    for k, p in ipairs(pts) do out[k] = { floor(p[1] + 0.5), floor(p[2] + 0.5) } end
    -- a face too thin to survive rounding (or that would twist) keeps its
    -- exact corners
    if signedArea(out) > -0.5 then return pts end
    local n = #out
    for k = 1, n do
      local a, b, c = out[k], out[k % n + 1], out[(k + 1) % n + 1]
      local cr = (b[1] - a[1]) * (c[2] - b[2]) - (b[2] - a[2]) * (c[1] - b[1])
      if cr > 1e-9 then return pts end
    end
    return out
  end
  for _, fi in ipairs(fis) do
    local isl = { faces = { fi }, pts = { [fi] = proj[fi] } }
    islands[fi] = isl
    islOf[fi] = isl
  end
  local function cellsOf(isl, xf)
    local cells = {}
    local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
    for _, fi in ipairs(isl.faces) do
      local pts = isl.pts[fi]
      if xf then local t = {}; for k, p in ipairs(pts) do t[k] = xf(p) end; pts = t end
      for _, r in ipairs(M.cover(rounded(pts))) do
        for x = r.x, r.x + r.w - 1 do cells[r.y * 65536 + x] = true end
        x0, y0 = math.min(x0, r.x), math.min(y0, r.y)
        x1, y1 = math.max(x1, r.x + r.w), math.max(y1, r.y + r.h)
      end
    end
    return cells, x0, y0, x1, y1
  end
  if not separate then
    local cand = {}
    for _, list in pairs(edgeFaces) do
      if #list == 2 and list[1].fi ~= list[2].fi then
        local n1, n2 = normal[list[1].fi], normal[list[2].fi]
        local d = n1[1] * n2[1] + n1[2] * n2[2] + n1[3] * n2[3]
        cand[#cand+1] = { a = list[1], b = list[2], d = d }
      end
    end
    table.sort(cand, function(p, q)
      if math.abs(p.d - q.d) > 1e-6 then return p.d > q.d end
      local pa, qa = math.min(p.a.fi, p.b.fi), math.min(q.a.fi, q.b.fi)
      if pa ~= qa then return pa < qa end
      return math.max(p.a.fi, p.b.fi) < math.max(q.a.fi, q.b.fi)
    end)
    for _, c in ipairs(cand) do
      local A, B = islOf[c.a.fi], islOf[c.b.fi]
      if A ~= B and c.d > minDot then
        local fa, fb = mesh.faces[c.a.fi], mesh.faces[c.b.fi]
        local na, nb = #fa.v, #fb.v
        local ka, kb = c.a.k, c.b.k
        local va, vb = fa.v[ka], fa.v[ka % na + 1]
        local ap, bp = A.pts[c.a.fi], B.pts[c.b.fi]
        local pa1, pb1 = ap[ka], ap[ka % na + 1]
        local pa2, pb2
        if fb.v[kb] == vb and fb.v[kb % nb + 1] == va then pa2, pb2 = bp[kb % nb + 1], bp[kb]
        elseif fb.v[kb] == va and fb.v[kb % nb + 1] == vb then pa2, pb2 = bp[kb], bp[kb % nb + 1] end
        local xf = pa2 and edgeXform(pa1, pb1, pa2, pb2)
        if xf then
          local ca, ax0, ay0, ax1, ay1 = A.cells, A.x0, A.y0, A.x1, A.y1
          if not ca then ca, ax0, ay0, ax1, ay1 = cellsOf(A) end
          local cb, bx0, by0, bx1, by1 = cellsOf(B, xf)
          local ok = math.max(ax1, bx1) - math.min(ax0, bx0) <= maxSize
            and math.max(ay1, by1) - math.min(ay0, by0) <= maxSize
          if ok then
            for key in pairs(cb) do if ca[key] then ok = false break end end
          end
          if ok then
            for _, fi in ipairs(B.faces) do
              local t = {}
              for k, p in ipairs(B.pts[fi]) do t[k] = xf(p) end
              A.pts[fi] = t
              A.faces[#A.faces+1] = fi
              islOf[fi] = A
            end
            for key in pairs(cb) do ca[key] = true end
            A.cells, A.x0, A.y0 = ca, math.min(ax0, bx0), math.min(ay0, by0)
            A.x1, A.y1 = math.max(ax1, bx1), math.max(ay1, by1)
          else
            A.cells, A.x0, A.y0, A.x1, A.y1 = ca, ax0, ay0, ax1, ay1
          end
        end
      end
    end
  end
  -- collect, round to whole pixels and move every island to (0, 0)
  local out, seen = {}, {}
  for _, fi in ipairs(fis) do
    local isl = islOf[fi]
    if not seen[isl] then
      seen[isl] = true
      table.sort(isl.faces)
      for _, f2 in ipairs(isl.faces) do isl.pts[f2] = rounded(isl.pts[f2]) end
      local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
      local runs = {}
      for _, f2 in ipairs(isl.faces) do
        for _, r in ipairs(M.cover(isl.pts[f2])) do
          runs[#runs+1] = r
          x0, y0 = math.min(x0, r.x), math.min(y0, r.y)
          x1, y1 = math.max(x1, r.x + r.w), math.max(y1, r.y + r.h)
        end
      end
      for _, r in ipairs(runs) do r.x, r.y = r.x - x0, r.y - y0 end
      for _, pts in pairs(isl.pts) do
        for _, p in ipairs(pts) do p[1], p[2] = p[1] - x0, p[2] - y0 end
      end
      isl.rects = runs
      isl.w, isl.h = x1 - x0, y1 - y0
      isl.cells = nil
      out[#out+1] = isl
    end
  end
  return out
end

-- islands that already sit on the texture (faces linked by shared UV edges)
local function existingIslands(mesh, fis)
  local function ek(f, k)
    local n = #f.v
    local a, b = f.v[k], f.v[k % n + 1]
    local ua, ub = f.uv[k], f.uv[k % n + 1]
    if a > b then a, b, ua, ub = b, a, ub, ua end
    return string.format("%d:%d:%.2f,%.2f:%.2f,%.2f", a, b, ua[1], ua[2], ub[1], ub[2])
  end
  local byEdge, inSet = {}, {}
  for _, fi in ipairs(fis) do
    inSet[fi] = true
    local f = mesh.faces[fi]
    for k = 1, #f.v do
      local key = ek(f, k)
      byEdge[key] = byEdge[key] or {}
      table.insert(byEdge[key], fi)
    end
  end
  local done, islands = {}, {}
  for _, root in ipairs(fis) do
    if not done[root] then
      done[root] = true
      local list, stack = { root }, { root }
      while #stack > 0 do
        local cur = table.remove(stack)
        local f = mesh.faces[cur]
        for k = 1, #f.v do
          for _, gi in ipairs(byEdge[ek(f, k)]) do
            if not done[gi] then done[gi] = true; list[#list+1] = gi; stack[#stack+1] = gi end
          end
        end
      end
      local isl = { faces = list, pts = {}, rects = {} }
      local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
      for _, fi in ipairs(list) do
        local r = M.uvRect(mesh.faces[fi])
        x0, y0 = math.min(x0, r.x), math.min(y0, r.y)
        x1, y1 = math.max(x1, r.x + r.w), math.max(y1, r.y + r.h)
      end
      for _, fi in ipairs(list) do
        local pts = {}
        for k, uv in ipairs(mesh.faces[fi].uv) do pts[k] = { uv[1] - x0, uv[2] - y0 } end
        isl.pts[fi] = pts
        for _, r in ipairs(M.cover(pts)) do isl.rects[#isl.rects+1] = r end
      end
      isl.w, isl.h = x1 - x0, y1 - y0
      islands[#islands+1] = isl
    end
  end
  return islands
end

-- packs islands into one block (for one object): returns rects (relative),
-- width, height, and sets isl.ox / isl.oy
local function packBlock(islands, gap, maxW)
  table.sort(islands, function(a, b)
    if a.h ~= b.h then return a.h > b.h end
    if a.w ~= b.w then return a.w > b.w end
    return a.faces[1] < b.faces[1]
  end)
  local area, widest = 0, 0
  for _, isl in ipairs(islands) do
    for _, r in ipairs(isl.rects) do area = area + (r.w + gap) * (r.h + gap) end
    widest = math.max(widest, isl.w)
  end
  -- try a few block widths, keep the most compact (closest to square, least area)
  local best
  local base = math.max(widest, math.ceil(math.sqrt(area)))
  for _, mul in ipairs({ 1.0, 1.15, 1.35, 1.6, 2.0 }) do
    local bw = math.min(maxW, math.max(widest, math.ceil(base * mul)))
    local g = newGrid(bw, 4096)
    local maxY, maxX = 0, 0
    local spots = {}
    local okAll = true
    for i, isl in ipairs(islands) do
      local x, y = gridFind(g, isl.rects, isl.w, isl.h)
      if not x then okAll = false break end
      spots[i] = { x, y }
      for _, r in ipairs(isl.rects) do gridMarkRect(g, { x = r.x + x, y = r.y + y, w = r.w, h = r.h }, gap) end
      maxY = math.max(maxY, y + isl.h)
      maxX = math.max(maxX, x + isl.w)
    end
    if okAll then
      local score = maxX * maxY + math.abs(maxX - maxY) * 2
      if not best or score < best.score then best = { score = score, spots = spots, w = maxX, h = maxY } end
    end
  end
  local rects = {}
  for i, isl in ipairs(islands) do
    isl.ox, isl.oy = best.spots[i][1], best.spots[i][2]
    for _, r in ipairs(isl.rects) do
      rects[#rects+1] = { x = r.x + isl.ox, y = r.y + isl.oy, w = r.w, h = r.h }
    end
  end
  return rects, best.w, best.h
end

--[[
  Unwrap.
  mode "new":    only faces without UVs (or outside the texture) are unwrapped.
  mode "smart":  also faces whose size changed.
  mode "all":    repack: islands that exist keep their shape but are packed
                 again tightly together with the new ones.
  mode "fresh":  everything is unfolded again from scratch.
  Nothing is changed when it does not fit. The caller carries painted pixels
  with info.remap = { {fi = , old = {old uv list}} } (an affine map per face).
  Returns: ok, info (info.placed, info.failed, info.placedFaces, info.remap)
]]
function M.unwrap(mesh, texW, texH, gap, mode, opts)
  gap = gap or 1
  opts = opts or {}
  local grid = newGrid(texW, texH)
  local todoByObj, keepByObj, objOrder = {}, {}, {}
  local function bucket(t, o)
    if not t[o] then
      t[o] = {}
      if not todoByObj[o] and not keepByObj[o] then end
    end
    return t[o]
  end
  local seenObj = {}
  for fi, f in ipairs(mesh.faces) do
    local o = f.o or 1
    if not seenObj[o] then seenObj[o] = true; objOrder[#objOrder+1] = o end
    local r = M.uvRect(f)
    local hasUV = r and f.uv and #f.uv == #f.v
    local inside = hasUV and r.x >= 0 and r.y >= 0 and r.x + r.w <= texW and r.y + r.h <= texH
    local foreign = hasUV and M.isForeignUV(f)
    local keep
    if mode == "fresh" then keep = false
    elseif mode == "all" then keep = false
    elseif mode == "smart" then
      if inside and not foreign then
        local _, w, h = M.projectFace(mesh, f)
        keep = (r.w == w and r.h == h) or (r.w == h and r.h == w)
      else
        keep = inside and foreign
      end
    else
      keep = inside
    end
    if keep then
      table.insert(bucket(keepByObj, o), fi)
    else
      table.insert(bucket(todoByObj, o), fi)
    end
  end
  table.sort(objOrder)
  -- kept faces block their space
  for _, o in ipairs(objOrder) do
    for _, fi in ipairs(keepByObj[o] or {}) do
      for _, r in ipairs(M.faceCover(mesh.faces[fi])) do gridMarkRect(grid, r, gap) end
    end
  end

  local maxIsl = math.max(texW, texH)
  -- styles: "strips" joins smooth surfaces only (cylinder sides, sphere gores),
  -- "islands" also unfolds boxes (a cube becomes a cross), "faces" = no joins
  local style = opts.style or (opts.separate and "faces") or "strips"
  local sep = style == "faces"
  local minDot = style == "islands" and -0.5 or 0.45
  local blocks = {}
  local nTodo = 0
  for _, o in ipairs(objOrder) do
    local fis = todoByObj[o]
    if fis and #fis > 0 then
      nTodo = nTodo + #fis
      local islands = {}
      if mode == "all" then
        -- keep the shape of islands that are already pixel-aligned
        local old, raw = {}, {}
        for _, fi in ipairs(fis) do
          local f = mesh.faces[fi]
          if f.uv and #f.uv == #f.v and not M.isForeignUV(f) then old[#old+1] = fi else raw[#raw+1] = fi end
        end
        for _, isl in ipairs(existingIslands(mesh, old)) do islands[#islands+1] = isl end
        for _, isl in ipairs(buildIslands(mesh, raw, maxIsl, sep, minDot)) do islands[#islands+1] = isl end
      else
        islands = buildIslands(mesh, fis, maxIsl, sep, minDot)
      end
      -- every island is placed on its own: small pieces fill the holes
      -- between big ones
      for _, isl in ipairs(islands) do
        isl.ox, isl.oy = 0, 0
        blocks[#blocks+1] = { o = o, isl = isl, w = isl.w, h = isl.h, n = #isl.faces }
      end
    end
  end

  -- a quarter-turned copy of an island (used when it fits better that way)
  local allowRot = opts.rotate ~= false
  local function rotated(isl)
    if isl.rot ~= nil then return isl.rot end
    if isl.w == isl.h and #isl.faces == 1 and #mesh.faces[isl.faces[1]].v == 4 then isl.rot = false; return false end
    local r = { faces = isl.faces, pts = {}, rects = {}, w = isl.h, h = isl.w, ox = 0, oy = 0, rot = false }
    for _, fi in ipairs(isl.faces) do
      local t = {}
      -- 90 degrees clockwise with y down: (x, y) -> (H - y, x)
      for k, p in ipairs(isl.pts[fi]) do t[k] = { isl.h - p[2], p[1] } end
      r.pts[fi] = t
      for _, run in ipairs(M.cover(t)) do r.rects[#r.rects+1] = run end
    end
    isl.rot = r
    return r
  end

  local orders = {
    function(a, b) if a.h ~= b.h then return a.h > b.h end if a.w ~= b.w then return a.w > b.w end return a.isl.faces[1] < b.isl.faces[1] end,
    function(a, b) local aa, bb = a.w * a.h, b.w * b.h if aa ~= bb then return aa > bb end return a.isl.faces[1] < b.isl.faces[1] end,
    function(a, b) local ma, mb = math.max(a.w, a.h), math.max(b.w, b.h) if ma ~= mb then return ma > mb end
      if a.w * a.h ~= b.w * b.h then return a.w * a.h > b.w * b.h end return a.isl.faces[1] < b.isl.faces[1] end,
  }
  -- with many pieces one ordering is enough (keeps it fast)
  local nOrders = (#blocks <= 120 and (opts.thorough or mode ~= "new")) and #orders or 1
  local baseCells = grid.cells
  local best, failed
  for oiN = 1, nOrders do
    local list = {}
    for k, b in ipairs(blocks) do list[k] = b end
    table.sort(list, orders[oiN])
    local cells = {}
    for k, v in pairs(baseCells) do cells[k] = v end
    local g = { w = grid.w, h = grid.h, cells = cells }
    local placements, nFail = {}, 0
    local maxX, maxY = 0, 0
    for _, b in ipairs(list) do
      -- lowest bottom edge wins, then the leftmost; upright first
      local bestP
      local variants = { b.isl }
      if allowRot then local r = rotated(b.isl); if r then variants[2] = r end end
      for _, v in ipairs(variants) do
        local x, y = gridFind(g, v.rects, v.w, v.h)
        if x and (not bestP or y + v.h < bestP.y + bestP.v.h or (y + v.h == bestP.y + bestP.v.h and x < bestP.x)) then
          bestP = { x = x, y = y, v = v }
        end
      end
      if not bestP then
        nFail = nFail + b.n
        break
      end
      placements[#placements+1] = { isl = bestP.v, x = bestP.x, y = bestP.y }
      for _, r in ipairs(bestP.v.rects) do gridMarkRect(g, { x = r.x + bestP.x, y = r.y + bestP.y, w = r.w, h = r.h }, gap) end
      maxX = math.max(maxX, bestP.x + bestP.v.w)
      maxY = math.max(maxY, bestP.y + bestP.v.h)
    end
    if nFail == 0 then
      local score = maxX * maxY
      if not best or score < best.score then best = { score = score, placements = placements } end
    else
      failed = nFail
    end
  end
  failed = best and 0 or math.max(1, failed or 1)
  local placements = best and best.placements or {}
  local info = { placed = 0, failed = failed, placedFaces = {}, remap = {}, moves = {} }
  if failed > 0 then return false, info end
  -- apply
  for _, pl in ipairs(placements) do
    for _, isl in ipairs({ pl.isl }) do
      local dx, dy = pl.x, pl.y
      for _, fi in ipairs(isl.faces) do
        local f = mesh.faces[fi]
        local old
        if f.uv and #f.uv == #f.v then
          old = {}
          for k, uv in ipairs(f.uv) do old[k] = { uv[1], uv[2] } end
        end
        local oldR = old and M.uvRect(f)
        -- (old pixels live on the canvas as it is now, which may be bigger
        -- than the target when packing tight)
        local srcW, srcH = opts.srcW or texW, opts.srcH or texH
        local oldInside = oldR and oldR.x >= 0 and oldR.y >= 0 and oldR.x + oldR.w <= srcW and oldR.y + oldR.h <= srcH
        f.uv = {}
        for k, p in ipairs(isl.pts[fi]) do f.uv[k] = { p[1] + dx, p[2] + dy } end
        if old and oldInside then
          local same = true
          for k, uv in ipairs(f.uv) do
            if abs(uv[1] - old[k][1]) > 1e-4 or abs(uv[2] - old[k][2]) > 1e-4 then same = false break end
          end
          if not same then info.remap[#info.remap+1] = { fi = fi, old = old } end
        else
          info.placedFaces[#info.placedFaces+1] = fi
        end
        info.placed = info.placed + 1
      end
    end
  end
  return true, info
end

-- the smallest texture (multiples of 8, roughly square) that holds every
-- face; used by "Pack Tight"
function M.tightSize(mesh, gap, mode)
  local area = 0
  for _, f in ipairs(mesh.faces) do
    local r = f.uv and M.uvRect(f)
    local w, h
    if r and mode ~= "fresh" then w, h = r.w, r.h else local _; _, w, h = M.projectFace(mesh, f) end
    area = area + (w + gap) * (h + gap)
  end
  local side = math.max(8, math.ceil(math.sqrt(area) / 8) * 8)
  return side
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

-- edge loop through 4-valence vertices (Alt+click in Blender)
function M.edgeLoop(mesh, start, faceFilter)
  local edgeFaces, vertEdges = M.topology(mesh, faceFilter)
  local res = { [start] = true }
  local a, b = M.edgeVerts(start)
  for _, from in ipairs({ { start, b }, { start, a } }) do
    local cur, v = from[1], from[2]
    for _ = 1, 10000 do
      local es = vertEdges[v]
      if not es or #es ~= 4 then break end
      local nextE
      for _, e in ipairs(es) do
        if e ~= cur and not shareFace(edgeFaces, e, cur) then nextE = e break end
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

-- extrude edges into new quads; returns the new edge keys and their vertices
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
  return nedges, nverts
end

-- Loop cut: split the ring of quads that crosses edge `start` in the middle.
-- UVs are split too, so painted pixels stay exactly where they were.
-- Returns the new loop's edge keys (or nil).
-- slide (0..1, single cut only): where the cut sits between the two sides
-- of the loop; 0.5 = middle. Every rung is measured from the same side.
function M.loopCut(mesh, start, faceFilter, cuts, slide)
  cuts = math.max(1, math.floor(cuts or 1))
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
  for k = 1, cuts do fracs[k] = (cuts == 1 and slide) and slide or k / (cuts + 1) end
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
  local function lerp2(u, v, t) return { u[1] + (v[1]-u[1])*t, u[2] + (v[2]-u[2])*t } end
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
            UA[#UA+1] = lerp2(uv[1], uv[2], la[k][2])
            UB[#UB+1] = lerp2(uv[4], uv[3], lb[k][2])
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
  for fi = 1, nf do
    local f = mesh.faces[fi]
    if not ringFaces[fi] then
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
            if nuv then nuv[#nuv+1] = lerp2(f.uv[k], f.uv[k % n + 1], x[2]) end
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

-- Inset each selected face: an inner copy plus a ring of side faces.
-- Returns the inner faces and, per inner vertex, {outer vertex, face center}
-- so the panel can change the inset amount interactively.
function M.inset(mesh, faceSet)
  local list = {}
  for fi in pairs(faceSet) do if mesh.faces[fi] then list[#list+1] = fi end end
  table.sort(list)
  local inner, rig = {}, {}
  for _, fi in ipairs(list) do
    local f = mesh.faces[fi]
    local c = M.faceCenter(mesh, f)
    local n = #f.v
    local iv = {}
    for k = 1, n do
      local p = mesh.verts[f.v[k]]
      mesh.verts[#mesh.verts+1] = { p[1], p[2], p[3] }
      iv[k] = #mesh.verts
      rig[iv[k]] = { outer = f.v[k], center = c }
    end
    for k = 1, n do
      local j = k % n + 1
      mesh.faces[#mesh.faces+1] = { v = { f.v[k], f.v[j], iv[j], iv[k] }, o = f.o }
    end
    f.v = iv           -- the inner face keeps its UVs (and its painting)
    inner[fi] = true
  end
  return inner, rig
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
-- the +X side. Mirrored faces share the UVs (paint one side, both change).
function M.symmetrize(mesh, oi, axis)
  axis = axis or 1
  local eps = 1e-4
  local keep, mirrorSrc = {}, {}
  for fi, f in ipairs(mesh.faces) do
    if f.o == oi then
      local c = M.faceCenter(mesh, f)
      if c[axis] < -eps then
        -- dropped
      else
        keep[#keep+1] = f
        if c[axis] > eps then mirrorSrc[#mirrorSrc+1] = f end
      end
    else
      keep[#keep+1] = f
    end
  end
  mesh.faces = keep
  -- snap near-center vertices onto the plane
  for _, f in ipairs(mirrorSrc) do
    for _, vi in ipairs(f.v) do
      local p = mesh.verts[vi]
      if math.abs(p[axis]) < 0.01 then p[axis] = 0 end
    end
  end
  local mv = {}
  local function mirrored(vi)
    local p = mesh.verts[vi]
    if math.abs(p[axis]) < eps then return vi end
    if not mv[vi] then
      local q = { p[1], p[2], p[3] }
      q[axis] = -q[axis]
      mesh.verts[#mesh.verts+1] = q
      mv[vi] = #mesh.verts
    end
    return mv[vi]
  end
  local added = 0
  for _, f in ipairs(mirrorSrc) do
    local g = { v = {}, o = f.o }
    local n = #f.v
    for k = n, 1, -1 do g.v[#g.v+1] = mirrored(f.v[k]) end
    if f.uv then
      g.uv = {}
      for k = n, 1, -1 do g.uv[#g.uv+1] = { f.uv[k][1], f.uv[k][2] } end
    end
    mesh.faces[#mesh.faces+1] = g
    added = added + 1
  end
  M.cleanup(mesh)
  return added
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
    mesh.verts[#mesh.verts+1] = { t.verts[i] or 0, t.verts[i+1] or 0, t.verts[i+2] or 0 }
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
  local out = { "# Pixel 3D export", "mtllib " .. mtlName .. ".mtl" }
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
  local head = { "ply", "format ascii 1.0", "comment Pixel 3D export", "comment TextureFile " .. texName,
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
function M.toGLTF(mesh, texW, texH, pngBytes, unitScale, anim)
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
  local data = table.concat(bin)
  -- empty lists are not allowed in glTF: leave them out
  local function list(key, t) return #t > 0 and ('"' .. key .. '":[' .. table.concat(t, ",") .. '],') or "" end
  return '{"asset":{"version":"2.0","generator":"Pixel 3D for Aseprite"},"scene":0,'
    .. '"scenes":[{' .. (#roots > 0 and '"nodes":[' .. table.concat(roots, ",") .. "]" or "") .. '}],'
    .. list("nodes", nodes) .. list("meshes", meshes)
    .. '"materials":[{"name":"texture","pbrMetallicRoughness":{"baseColorTexture":{"index":0},"metallicFactor":0,"roughnessFactor":1},"alphaMode":"MASK","alphaCutoff":0.5,"doubleSided":false}],'
    .. '"textures":[{"sampler":0,"source":0}],'
    .. '"samplers":[{"magFilter":9728,"minFilter":9728,"wrapS":33071,"wrapT":33071}],'
    .. list("animations", animations) .. list("accessors", accessors) .. list("bufferViews", bufferViews)
    .. (#data > 0 and '"buffers":[{"byteLength":' .. #data .. ',"uri":"data:application/octet-stream;base64,' .. M.base64(data) .. '"}],' or "")
    .. '"images":[{"mimeType":"image/png","uri":"data:image/png;base64,' .. M.base64(pngBytes or "") .. '"}]}'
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
  local function begin(name)
    cur = { name = name, faces = {} }
    objects[#objects+1] = cur
  end
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do
    line = line:gsub("\r", "")
    local tag, rest = line:match("^%s*(%S+)%s*(.*)$")
    if tag == "v" then
      local x, y, z = rest:match("^(%S+)%s+(%S+)%s+(%S+)")
      V[#V+1] = { tonumber(x) or 0, tonumber(y) or 0, tonumber(z) or 0 }
    elseif tag == "vt" then
      local u, v = rest:match("^(%S+)%s*(%S*)")
      VT[#VT+1] = { tonumber(u) or 0, tonumber(v) or 0 }
    elseif tag == "o" or (tag == "g" and (not cur or #cur.faces > 0)) then
      begin(rest ~= "" and rest or "Object")
    elseif tag == "mtllib" then
      mtllib = rest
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
    off = { -(mn[1] + mx[1]) / 2 + (opts.x or 0), -mn[2], -(mn[3] + mx[3]) / 2 }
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
