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
  for i, o in ipairs(mesh.objects or {}) do m.objects[i] = { name = o.name, hidden = o.hidden, uid = o.uid } end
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

-- adds a primitive to object `oi`, moved by `offset` ({x,y,z}); returns the new face indices
function M.addPrimitive(mesh, kind, size, oi, offset)
  size = size or 16
  local firstV = #mesh.verts + 1
  local added = {}
  if kind == "cube" then added = M.addCube(mesh, size, size, size)
  elseif kind == "plane" then added = M.addPlane(mesh, size, size)
  elseif kind == "cylinder" then added = M.addCylinder(mesh, size / 2, size, 8)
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
    -- imported (non pixel-aligned) UVs are kept as they are in smart mode
    local foreign = false
    if r and #f.uv == #f.v then
      for _, uv in ipairs(f.uv) do
        if math.abs(uv[1] - math.floor(uv[1] + 0.5)) > 1e-3 or math.abs(uv[2] - math.floor(uv[2] + 0.5)) > 1e-3 then
          foreign = true break
        end
      end
    end
    -- "new" only places faces that have no UVs yet; "smart" also re-places
    -- faces whose size changed; "all" re-places everything
    local inside = r and #f.uv == #f.v and r.x >= 0 and r.y >= 0 and r.x + r.w <= texW and r.y + r.h <= texH
    local keep = (mode == "smart" and inside and (foreign or (r.w == w and r.h == h)))
      or (mode == "new" and inside)
    if keep then
      gridMark(grid, r.x, r.y, r.w, r.h, gap)
    else
      todo[#todo+1] = { fi = fi, pts = pts, w = w, h = h, old = r }
    end
  end

  -- Faces are packed per object as one block: a new cube's six faces end up
  -- next to each other on the texture instead of scattered into old gaps.
  local groups, order = {}, {}
  for _, t in ipairs(todo) do
    local o = mesh.faces[t.fi].o or 1
    if not groups[o] then groups[o] = {}; order[#order+1] = o end
    table.insert(groups[o], t)
  end
  table.sort(order)

  local failed, placedFaces = 0, {}
  for _, o in ipairs(order) do
    local items = groups[o]
    -- big islands first packs tighter
    table.sort(items, function(a, b)
      if a.h ~= b.h then return a.h > b.h end
      if a.w ~= b.w then return a.w > b.w end
      return a.fi < b.fi
    end)
    -- shelf-pack the group into a roughly square block
    local area, widest = 0, 0
    for _, t in ipairs(items) do
      area = area + (t.w + gap) * (t.h + gap)
      widest = math.max(widest, t.w)
    end
    local rowW = math.min(texW, math.max(widest, math.ceil(math.sqrt(area) * 1.25)))
    local x, y, rowH, bw = 0, 0, 0, 0
    for _, t in ipairs(items) do
      if x > 0 and x + t.w > rowW then x = 0; y = y + rowH + gap; rowH = 0 end
      t.lx, t.ly = x, y
      x = x + t.w + gap
      rowH = math.max(rowH, t.h)
      bw = math.max(bw, t.lx + t.w)
    end
    local bh = y + rowH
    local bx, by = gridFind(grid, bw, bh)
    if not bx then
      failed = failed + #items
    else
      for _, t in ipairs(items) do
        local px, py = bx + t.lx, by + t.ly
        gridMark(grid, px, py, t.w, t.h, gap)
        local f = mesh.faces[t.fi]
        f.uv = {}
        for k, p in ipairs(t.pts) do f.uv[k] = { p[1] + px, p[2] + py } end
        if t.old and t.old.w == t.w and t.old.h == t.h then
          moves[#moves+1] = { from = t.old, to = { x = px, y = py, w = t.w, h = t.h } }
        else
          placedFaces[#placedFaces+1] = t.fi   -- needs fresh pixels
        end
      end
    end
  end
  return failed == 0, { moves = moves, placed = #todo - failed, failed = failed, placedFaces = placedFaces }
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
function M.loopCut(mesh, start, faceFilter)
  local ringEdges, ringFaces = M.edgeRing(mesh, start, faceFilter)
  if not next(ringFaces) then return nil end
  local mid = {}
  local function midpoint(key)
    if not mid[key] then
      local a, b = M.edgeVerts(key)
      local p, q = mesh.verts[a], mesh.verts[b]
      mesh.verts[#mesh.verts+1] = { (p[1]+q[1])/2, (p[2]+q[2])/2, (p[3]+q[3])/2 }
      mid[key] = #mesh.verts
    end
    return mid[key]
  end
  local function avg(u, v) return { (u[1]+v[1])/2, (u[2]+v[2])/2 } end
  local newEdges = {}
  local nf = #mesh.faces
  for fi = 1, nf do
    local f = mesh.faces[fi]
    local n = #f.v
    if ringFaces[fi] and n == 4 then
      -- rotate so the ring edges are (1,2) and (3,4)
      local k0
      for k = 1, 4 do
        if ringEdges[M.ekey(f.v[k], f.v[k % 4 + 1])] and ringEdges[M.ekey(f.v[(k + 1) % 4 + 1], f.v[(k + 2) % 4 + 1])] then k0 = k break end
      end
      if k0 then
        local v, uv = {}, f.uv and {} or nil
        for i = 0, 3 do
          v[i + 1] = f.v[(k0 - 1 + i) % 4 + 1]
          if uv then uv[i + 1] = f.uv[(k0 - 1 + i) % 4 + 1] end
        end
        local m12, m34 = midpoint(M.ekey(v[1], v[2])), midpoint(M.ekey(v[3], v[4]))
        f.v = { v[1], m12, m34, v[4] }
        local g = { v = { m12, v[2], v[3], m34 }, o = f.o }
        if uv then
          local u12, u34 = avg(uv[1], uv[2]), avg(uv[3], uv[4])
          f.uv = { uv[1], u12, u34, uv[4] }
          g.uv = { { u12[1], u12[2] }, uv[2], uv[3], { u34[1], u34[2] } }
        end
        mesh.faces[#mesh.faces+1] = g
        newEdges[M.ekey(m12, m34)] = true
      end
    end
  end
  -- faces that touch a cut edge without being split get the new vertex too
  for fi = 1, nf do
    local f = mesh.faces[fi]
    if not ringFaces[fi] then
      local nv, nuv = {}, f.uv and {} or nil
      local n = #f.v
      for k = 1, n do
        local a, b = f.v[k], f.v[k % n + 1]
        nv[#nv+1] = a
        if nuv then nuv[#nuv+1] = f.uv[k] end
        local key = M.ekey(a, b)
        if mid[key] then
          nv[#nv+1] = mid[key]
          if nuv then nuv[#nuv+1] = avg(f.uv[k], f.uv[k % n + 1]) end
        end
      end
      f.v, f.uv = nv, nuv
    end
  end
  return newEdges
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
    a[#a+1] = f.o or 1
    faces[#faces+1] = a
  end
  local names, hidden, uids = {}, {}, {}
  for i, o in ipairs(mesh.objects or {}) do names[i] = o.name; hidden[i] = o.hidden and 1 or 0; uids[i] = o.uid or 0 end
  return { version = 3, verts = verts, faces = faces, objects = names, hidden = hidden, uids = uids,
           nextUid = mesh.nextUid or 1 }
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
