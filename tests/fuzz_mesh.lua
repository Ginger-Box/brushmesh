-- random sequences of all mesh operations on random selections of random shapes
local HERE = app.params.test:match("^(.*)[/\\]")
local M = dofile(app.params.src .. "/mesh.lua")
local C = dofile(HERE .. "/lib_meshcheck.lua")(M)
local SEEDS = tonumber(app.params.seeds) or 600
local STEPS = 7
local rnd = math.random
local function pick(t) return t[rnd(#t)] end
local function sorted(t) local l = {} for k in pairs(t) do l[#l+1] = k end table.sort(l) return l end

local function shape(kind)
  local m = M.new(); M.addObject(m, "A")
  local p = M.primDefaults(kind, pick { 8, 16, 24 })
  if p.seg then p.seg = pick { 3, 4, 5, 6, 8, 12 } end
  if p.rings then p.rings = pick { 2, 3, 6 } end
  if p.profile then p.profile = pick { M.LATHE_DEFAULT, { { 3, 0 }, { 3, 8 } }, { { 0, 0 }, { 3, 0 }, { 4, 1 }, { 4, 8 }, { 3, 8 }, { 3, 1 }, { 0, 1 } } } end
  M.addPrimitive(m, kind, 16, 1, nil, p)
  return m
end
local function randFaces(m, connected)
  local s = {}
  local n = rnd(1, math.max(1, math.min(6, #m.faces)))
  if connected then
    local ef = M.topology(m)
    local cur = rnd(#m.faces); s[cur] = true
    for _ = 2, n do
      local f = m.faces[pick(sorted(s))]
      local k = rnd(#f.v)
      s[pick(ef[M.ekey(f.v[k], f.v[k % #f.v + 1])])] = true
    end
  else for _ = 1, n do s[rnd(#m.faces)] = true end end
  return s
end
local function randEdges(m)
  local l = M.edgeList(m)
  local how = rnd(5)
  if how == 1 then local s = {} for _, k in ipairs(l) do s[k] = true end return s end
  if how == 2 then return M.edgeLoop(m, pick(l)) end
  if how == 3 then
    local s = {}
    for fi in pairs(randFaces(m, true)) do local f = m.faces[fi]
      for k = 1, #f.v do s[M.ekey(f.v[k], f.v[k % #f.v + 1])] = true end end
    return s
  end
  if how == 4 then return (M.edgeRing(m, pick(l))) end
  local s = {} for _ = 1, rnd(1, 6) do s[pick(l)] = true end return s
end
local function randVerts(m) local s = {} for _ = 1, rnd(2, 5) do s[rnd(#m.verts)] = true end return s end

-- each: name, function(mesh) -> did something, keeps closed, may leave flat faces
local OPS = {
  { "extrude", function(m)
    local s = randFaces(m, true)
    local ns, d = M.extrude(m, { faces = s }); d = M.vec.add(d or { 0, 1, 0 }, { 0.13, 0.07, 0.11 })
    local vs = M.selectedVerts(m, { mode = "face", faces = ns })
    for vi in pairs(vs) do m.verts[vi] = M.vec.add(m.verts[vi], M.vec.scale(d, pick { 2, 4, 5 })) end
    return true end, true },
  { "inset", function(m) local _, rig = M.inset(m, randFaces(m)); return M.insetWidth(m, rig, pick { 0.5, 1, 2, 30 }) > 0 end, true },
  { "bevel", function(m) return M.bevel(m, randEdges(m), pick { 0.5, 1, 2, 50 }) end, true },
  { "bevel round", function(m) return M.bevel(m, randEdges(m), pick { 1, 2, 3 }, nil, pick { 2, 3, 4 }) end, true },
  { "loopcut", function(m) local n = pick { 1, 1, 2, 3 }; return M.loopCut(m, pick(M.edgeList(m)), nil, n, n == 1 and pick { 0.25, 0.5 } or nil) end, true },
  { "subdivide", function(m) if #m.faces > 150 then return false end M.subdivide(m, randFaces(m)); return true end, true },
  { "triangulate", function(m) M.triangulate(m, randFaces(m)); return true end, true },
  { "duplicate", function(m) local s = M.duplicate(m, { faces = randFaces(m) })
    for vi in pairs(M.selectedVerts(m, { mode = "face", faces = s })) do m.verts[vi][1] = m.verts[vi][1] + 40 end return true end, false },
  { "delete", function(m) if #m.faces < 6 then return false end
    local mode = pick { "face", "edge", "vert" }
    local keep = M.copy(m)
    M.delete(m, { mode = mode, faces = randFaces(m), edges = { [pick(M.edgeList(m))] = true }, verts = { [rnd(#m.verts)] = true } })
    if #m.faces == 0 then m.verts, m.faces = keep.verts, keep.faces end
    return true end, false },
  { "merge", function(m) if #m.faces < 6 then return false end
    local keep = M.copy(m)
    local e = pick(M.edgeList(m)); local a, b = M.edgeVerts(e)
    M.merge(m, rnd(2) == 1 and { [a] = true, [b] = true } or randVerts(m))
    if #m.faces == 0 then m.verts, m.faces = keep.verts, keep.faces return false end
    return true end, false, true },
  { "makeface", function(m) return M.makeFace(m, randVerts(m), { 0, 0, 1 }, 1) end, false, true },
  { "extrudeEdges", function(m) local off = { rnd() * 4 + 0.1, 3, rnd() * 4 }
    local _, nv = M.extrudeEdges(m, { [pick(M.edgeList(m))] = true }, 1)
    for vi in pairs(nv) do m.verts[vi] = M.vec.add(m.verts[vi], off) end return true end, false },
  { "symmetrize", function(m) local n = M.symmetrize(m, 1, pick { 1, 1, 3 })
    return n end, true, true },
  { "dissolve", function(m) return M.dissolve(m, randEdges(m)) > 0 end, true },
  { "dissolveVerts", function(m) return M.dissolveVerts(m, { [rnd(#m.verts)] = true, [rnd(#m.verts)] = true }) > 0 end, true, true },
  { "connect", function(m) return M.connect(m, randVerts(m)) end, true },
  { "connect far", function(m) return M.connect(m, { [rnd(#m.verts)] = true, [rnd(#m.verts)] = true }) end, true },
  { "solidify", function(m) return M.solidify(m, randFaces(m), pick { 1, 2 }) end, false, true },
  { "array", function(m) if #m.faces > 60 then return false end return M.array(m, randFaces(m), 3, { 40, 0, 0 }) end, false },
  { "bridge", function(m) return M.bridge(m, { mode = "face", faces = { [rnd(#m.faces)] = true, [rnd(#m.faces)] = true } }, nil, { segs = pick { 1, 3 } }) end, true },
  { "slide", function(m) local r = M.slideRig(m, rnd(2) == 1 and M.edgeLoop(m, pick(M.edgeList(m))) or { [pick(M.edgeList(m))] = true })
    if r then M.slideTo(m, r, pick { -0.5, 0.25, 0.9 }, pick { false, 1 } or nil) end return r end, true, true },
  { "separate", function(m) local no = M.addObject(m, "B"); M.separateFaces(m, randFaces(m), no); M.pruneObjects(m)
    M.joinObjects(m, (function() local t = {} for i in ipairs(m.objects) do t[i] = true end return t end)(), 1) return true end, false },
}
local only = app.params.only
local fails, runs, kinds = {}, {}, { "cube", "plane", "cylinder", "sphere", "cone", "pyramid", "torus", "lathe" }
local nfail = 0
for seed = tonumber(app.params.from) or 1, SEEDS do
  math.randomseed(seed)
  local kind = kinds[seed % #kinds + 1]
  local m = shape(kind)
  if seed % 3 > 0 then M.unwrap(m, 512, 512, 1, "smart") end
  local trail = kind
  local flatOK = false     -- once an op that may leave flat faces ran, stop asking
  for step = 1, STEPS do
    if #m.faces > 700 then break end
    local op = pick(OPS)
    trail = trail .. " > " .. op[1]
    -- (two faces back to back are closed, but have no inside)
    local wasClosed = C.closed(m) and not C.lens(m)
    local vol = wasClosed and C.volume(m)
    local before = M.copy(m)
    local ok, r = pcall(op[2], m)
    local bad
    if not ok then bad = r
    else
      if op[4] and r then flatOK = true end
      bad = C.problem(m, not flatOK)
      if not bad and wasClosed and op[3] and not C.lens(m) then
        local c, why = C.closed(m)
        -- (closed shapes of a few faces can have every diagonal taken already)
        if op[1] == "triangulate" and #before.faces <= 6 then c = true end
        if not c and not (op[1] == "symmetrize" and why:find("twice")) then bad = "was closed: " .. why end
        if not bad and not flatOK and not trail:find("bridge") and kind ~= "torus" and vol > 0 and C.volume(m) < -1e-6 then bad = "turned inside out" end
      end
      if not bad and not r and C.str(m) ~= C.str(before) then bad = "said no but changed the mesh" end
      if not bad and C.str(M.deserialize(M.serialize(m))) ~= C.str(m) then bad = "round trip" end
    end
    runs[op[1]] = (runs[op[1]] or 0) + ((ok and r) and 1 or 0)
    if bad then
      if app.params.dump then for fi, f in ipairs(m.faces) do print("    f" .. fi, table.concat(f.v, ",")) end for vi, v in ipairs(m.verts) do print("    v" .. vi, table.concat(v, " ")) end end
      if app.params.dump then local fo = io.open(app.params.out.."/fail.txt","a"); fo:write(seed," ",op[1],"\n"); for fi,f in ipairs(before.faces) do fo:write("f"..fi.." ",table.concat(f.v,","),"\n") end for vi,v in ipairs(before.verts) do fo:write("v"..vi.." ",table.concat(v," "),"\n") end fo:close() end
      nfail = nfail + 1
      fails[op[1]] = (fails[op[1]] or 0) + 1
      if fails[op[1]] <= 3 then print("  FAIL seed " .. seed .. " " .. trail .. ": " .. bad) end
      break
    end
  end
end
local parts = {}
for _, op in ipairs(OPS) do parts[#parts+1] = op[1] .. " " .. (runs[op[1]] or 0) .. (fails[op[1]] and ("(" .. fails[op[1]] .. " BAD)") or "") end
print("runs: " .. table.concat(parts, ", "))
assert(nfail == 0, nfail .. " failures")
for _, op in ipairs(OPS) do assert((runs[op[1]] or 0) > 0, op[1] .. " never did anything") end
print("ALL DONE")
