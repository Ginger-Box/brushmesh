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
function M.new() return { verts = {}, faces = {} } end

function M.copy(mesh)
  local m = M.new()
  for i, v in ipairs(mesh.verts) do m.verts[i] = { v[1], v[2], v[3] } end
  for i, f in ipairs(mesh.faces) do
    local nf = { v = {} }
    for k, vi in ipairs(f.v) do nf.v[k] = vi end
    if f.uv then
      nf.uv = {}
      for k, uv in ipairs(f.uv) do nf.uv[k] = { uv[1], uv[2] } end
    end
    m.faces[i] = nf
  end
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

-- vertices touched by the selection (vertex mode: the vertices; face mode: the faces' vertices)
function M.selectedVerts(mesh, sel)
  local set = {}
  if sel.mode == "face" then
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

function M.addPrimitive(mesh, kind, size)
  size = size or 16
  if kind == "cube" then return M.addCube(mesh, size, size, size)
  elseif kind == "plane" then return M.addPlane(mesh, size, size)
  elseif kind == "cylinder" then return M.addCylinder(mesh, size / 2, size, 8)
  end
  return {}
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
        mesh.faces[#mesh.faces+1] = { v = { a, b, dup[b], dup[a] } }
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
    local nf = { v = {} }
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

-- Delete: face mode deletes faces; vertex mode deletes faces that use a selected vertex.
function M.delete(mesh, sel)
  local keep = {}
  for fi, f in ipairs(mesh.faces) do
    local kill = false
    if sel.mode == "face" then
      kill = sel.faces[fi] == true
    else
      for _, vi in ipairs(f.v) do if sel.verts[vi] then kill = true break end end
    end
    if not kill then keep[#keep+1] = f end
  end
  mesh.faces = keep
  M.cleanup(mesh)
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
function M.makeFace(mesh, set, viewDir)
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
  mesh.faces[#mesh.faces+1] = { v = ids }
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
  for _, p in ipairs(pts) do p[1] = p[1] - minu; p[2] = p[2] - minv end
  local w = math.max(1, math.ceil(maxu - minu - 1e-4))
  local h = math.max(1, math.ceil(maxv - minv - 1e-4))
  return pts, w, h
end

-- integer bounds of the UVs a face already has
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

-- Occupancy grid helper for packing
local function newGrid(w, h)
  local g = { w = w, h = h, cells = {} }
  return g
end
local function gridMark(g, x, y, w, h, gap)
  for yy = math.max(0, y - gap), math.min(g.h - 1, y + h - 1 + gap) do
    local row = yy * g.w
    for xx = math.max(0, x - gap), math.min(g.w - 1, x + w - 1 + gap) do
      g.cells[row + xx] = true
    end
  end
end
local function gridFree(g, x, y, w, h)
  if x < 0 or y < 0 or x + w > g.w or y + h > g.h then return false end
  for yy = y, y + h - 1 do
    local row = yy * g.w
    for xx = x, x + w - 1 do
      if g.cells[row + xx] then return false end
    end
  end
  return true
end
local function gridFind(g, w, h)
  for y = 0, g.h - h do
    for x = 0, g.w - w do
      if gridFree(g, x, y, w, h) then return x, y end
    end
  end
  return nil
end

--[[
  Unwrap.
  mode "smart": faces that already have UVs of the right size keep them (their
                painting stays where it is); new or resized faces get placed in
                free space.
  mode "all":   everything is packed again from scratch. Returns a list of
                moves {from=rect, to=rect} so the caller can carry pixels along.
  Returns: ok, info  (info.moves, info.placed, info.failed)
]]
function M.unwrap(mesh, texW, texH, gap, mode)
  gap = gap or 2
  local grid = newGrid(texW, texH)
  local todo = {}
  local moves = {}

  for fi, f in ipairs(mesh.faces) do
    local pts, w, h = M.projectFace(mesh, f)
    local r = M.uvRect(f)
    local keep = mode == "smart" and r and r.w == w and r.h == h
      and r.x >= 0 and r.y >= 0 and r.x + r.w <= texW and r.y + r.h <= texH
      and #f.uv == #f.v
    if keep then
      gridMark(grid, r.x, r.y, r.w, r.h, gap)
    else
      todo[#todo+1] = { fi = fi, pts = pts, w = w, h = h, old = r }
    end
  end

  -- big islands first packs tighter
  table.sort(todo, function(a, b)
    if a.h ~= b.h then return a.h > b.h end
    if a.w ~= b.w then return a.w > b.w end
    return a.fi < b.fi
  end)

  local failed = 0
  for _, t in ipairs(todo) do
    local x, y = gridFind(grid, t.w, t.h)
    if not x then
      failed = failed + 1
    else
      gridMark(grid, x, y, t.w, t.h, gap)
      local f = mesh.faces[t.fi]
      f.uv = {}
      for k, p in ipairs(t.pts) do f.uv[k] = { p[1] + x, p[2] + y } end
      if t.old and t.old.w == t.w and t.old.h == t.h then
        moves[#moves+1] = { from = t.old, to = { x = x, y = y, w = t.w, h = t.h } }
      end
    end
  end
  return failed == 0, { moves = moves, placed = #todo - failed, failed = failed }
end

-------------------------------------------------------------------------------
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
    faces[#faces+1] = a
  end
  return { version = 1, verts = verts, faces = faces }
end

function M.deserialize(t)
  local mesh = M.new()
  if type(t) ~= "table" or type(t.verts) ~= "table" or type(t.faces) ~= "table" then
    return mesh
  end
  for i = 1, #t.verts, 3 do
    mesh.verts[#mesh.verts+1] = { t.verts[i] or 0, t.verts[i+1] or 0, t.verts[i+2] or 0 }
  end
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
    if ok then mesh.faces[#mesh.faces+1] = f end
  end
  return mesh
end

-------------------------------------------------------------------------------
-- OBJ export
-------------------------------------------------------------------------------
function M.toOBJ(mesh, texW, texH, mtlName, unitScale)
  unitScale = unitScale or (1 / 16)
  local out = { "# Pixel 3D export", "mtllib " .. mtlName .. ".mtl", "o model" }
  for _, v in ipairs(mesh.verts) do
    out[#out+1] = string.format("v %.5f %.5f %.5f", v[1]*unitScale, v[2]*unitScale, v[3]*unitScale)
  end
  local vt, vn = 0, 0
  local faceLines = {}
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
    faceLines[#faceLines+1] = table.concat(parts, " ")
  end
  out[#out+1] = "usemtl texture"
  out[#out+1] = "s off"
  for _, l in ipairs(faceLines) do out[#out+1] = l end
  return table.concat(out, "\n") .. "\n"
end

return M
