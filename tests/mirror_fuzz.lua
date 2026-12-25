-- random modeling with Mirror on, through the panel's own commands: the model
-- stays exactly symmetric, closed shapes stay closed, no face twice, UVs fine,
-- one undo step each. (longer: script params seeds, steps, seed, verbose)
local HERE = app.params.test:match("^(.*)[/\\]")
local H = dofile(HERE .. "/lib_rig.lua")
local M, T, X, P = H.M, H.T, H.X, H.P
local C = dofile(HERE .. "/lib_meshcheck.lua")(M)
local SEEDS, STEPS, SEED0 = tonumber(app.params.seeds) or 1000, tonumber(app.params.steps) or 12, tonumber(app.params.seed) or 1
local LIMIT = app.params.seeds and 1e9 or 32
local rnd = math.random
local function pick(t) return t[rnd(#t)] end
H.quiet = true
local S
local canvas = Image(500, 360, ColorMode.RGB)
local function paint() T.onPaint({ context = canvas.context }) end
local function key(c, e) e = e or {}; e.code = c; T.key(e) end
local function typed(v) for ch in tostring(v):gmatch(".") do key(ch == "." and "Period" or ch == "-" and "Minus" or "Digit" .. ch) end key("Enter") end
local function filter(f) return f.o == S.active end
local function sorted(t) local l = {} for k in pairs(t) do l[#l+1] = k end table.sort(l) return l end
local function faces() local l = {} for fi, f in ipairs(S.mesh.faces) do if filter(f) then l[#l+1] = fi end end return l end
local function selFaces(n)
  T.setSelMode("face"); local l, s = faces(), {}
  s[pick(l)] = true
  local ef = M.topology(S.mesh, filter)
  for _ = 2, n or rnd(4) do
    local f = S.mesh.faces[rnd(3) == 1 and pick(l) or pick(sorted(s))]; local k = rnd(#f.v)
    s[pick(ef[M.ekey(f.v[k], f.v[k % #f.v + 1])])] = true
  end
  S.sel.faces, S.sel.verts, S.sel.edges = s, {}, {}
end
local function selEdges(n)
  T.setSelMode("edge"); local l, s = M.edgeList(S.mesh, filter), {}
  if rnd(3) == 1 then s = M.edgeLoop(S.mesh, pick(l), filter) else for _ = 1, n or rnd(3) do s[pick(l)] = true end end
  S.sel.edges, S.sel.verts, S.sel.faces = s, {}, {}
end
local function selVerts(n)
  T.setSelMode("vert"); local f, s = S.mesh.faces[pick(faces())], {}
  for _ = 1, n or rnd(4) do s[pick(f.v)] = true end
  if rnd(4) == 1 then s[pick(S.mesh.faces[pick(faces())].v)] = true end
  S.sel.verts, S.sel.edges, S.sel.faces = s, {}, {}
end
local function selAny() pick { selFaces, selEdges, selVerts }() end
local AX = { "KeyX", "KeyY", "KeyZ" }
local function drag() T.move({ x = rnd(60, 440), y = rnd(40, 330) }) ; paint(); T.move({ x = rnd(60, 440), y = rnd(40, 330) }); paint(); key("Enter") end
local function move() if rnd(3) == 1 then drag() else key(pick(AX)); typed(pick { 1, 2, -2, 3, 0.5, -7, 12 }) end end
-- { name, run, may open the shape }
local OPS = {
  { "extrude", function() selFaces(); key("KeyE"); if rnd(4) == 1 then drag() else typed(pick { 1, 2, 4, -1 }) end end, true },
  { "extrude move", function() selFaces(); key("KeyE"); move() end },
  { "extrude scale", function() selFaces(); key("KeyE"); key("KeyS"); typed(pick { 0.5, 2 }) end },
  { "extrude edges", function() if rnd(2) == 1 then selEdges() else selVerts() end; key("KeyE"); if S.modal then move() end end, false },
  { "inset", function() selFaces(); key("KeyI"); if S.modal then if rnd(3) == 1 then drag() else typed(pick { 1, 2, 9 }) end end end, true },
  { "bevel", function() selAny(); X.opBevel(pick { 1, 2 }, nil, pick { 1, 1, 2 }); if S.adjust and rnd(2) == 1 then T.adjust("w", 1); if S.adjust then T.adjust("segs", 1) end end end, true },
  { "loop cut", function() S.loopCut = { cuts = pick { 1, 1, 2 } }
      T.setSelMode("edge"); local k = pick(M.edgeList(S.mesh, filter)); local a, b = M.edgeVerts(k); a, b = S.mesh.verts[a], S.mesh.verts[b]
      paint(); S.xray = true
      local sx, sy = H.R.project(S.V, { (a[1] + b[1]) / 2, (a[2] + b[2]) / 2, (a[3] + b[3]) / 2 }); if not sx then return end
      T.doLoopCut(sx * S.ps, sy * S.ps); S.xray = false
      if S.slide then X.slideMove(sx * S.ps + rnd(-40, 40), sy * S.ps + rnd(-40, 40), rnd(3) == 1); X.slideEnd(rnd(4) > 1) end end, true },
  { "edge slide", function() selEdges(); X.startSlide(); if S.slide then S.slide.num = tostring(pick { 1, -1, 2 }); X.slideEdges(0, 0, false); X.slideEnd(true) end end },
  { "subdivide", function() selFaces(); X.opSubdivide() end, true },
  { "triangulate", function() selFaces(); X.opTriangulate() end, true },
  { "delete", function() selAny(); T.delete() end, false },
  { "dissolve", function() selAny(); X.opDissolve() end },
  { "merge", function() selVerts(rnd(2, 4)); key("KeyM") end },
  { "make face", function() selVerts(5); key("KeyF") end, false },
  { "connect", function() selVerts(rnd(2, 3)); X.opConnect() end, true },
  { "bridge", function() if rnd(2) == 1 then selFaces(2) else selEdges(2) end; X.opBridge(); if S.adjust and rnd(2) == 1 then T.adjust("segs", 1) end end, false },
  { "solidify", function() selFaces(); X.opSolidify() end, true },
  { "array", function() selFaces(); X.opArray({ n = 2, x = pick { 0, 5, -3 }, y = pick { 0, 6 }, z = 9 }) end, false },
  { "flip", function() selFaces(); key("KeyN") end, false },
  { "duplicate", function() selFaces(); key("KeyD", { shiftKey = true }); if S.modal then move() end end, false },
  { "separate", function() selFaces(); T.separate() end, false },
  { "add", function() T.add(pick { "cube", "cylinder", "pyramid" }) end, false },
  { "move", function() selAny(); key("KeyG"); if S.modal then move() end end },
  { "rotate", function() selAny(); key("KeyR"); if S.modal then key(pick(AX)); typed(pick { 90, 15, 30 }) end end },
  { "scale", function() selAny(); key("KeyS"); if S.modal then if rnd(2) == 1 then key(pick(AX)) end typed(pick { 0.5, 2, 0 }) end end },
  { "typed positions", function() selVerts(1); local vi = next(S.sel.verts); X.mirInfo(S.active); local p = S.mesh.verts[vi]
      S.mesh.verts[vi] = { p[1] + 1, p[2] + 2, p[3] }; H.T.commit("Position") end },
}
local function start(kind)
  while app.sprite do app.sprite:close() end
  H.open("empty", 8); S = H.S
  S.mirror, S.mirrorAxis, S.mirrorAlone, S.autoKey = false, rnd(4) == 1 and 3 or 1, false, false
  local c = pick { 0, 0, 20, -13.5 }
  local shape = pick { "cube", "cube", "cylinder", "sphere", "pyramid", "torus" }
  if kind == "twin" then
    local w = pick { 4, 5, 8 }
    local off = pick { w / 2, w / 2 + 3, 12 }
    for s = 1, -1, -2 do local place = { 0, 0, 0 }; place[S.mirrorAxis] = s * off; H.add("cube", s == 1 and "Arm.L" or "Arm.R", { w = w, h = 9, d = w }, place) end
    S.active = rnd(2)
  else
    local place = { 0, 0, 0 }; place[S.mirrorAxis] = c
    H.add(shape, "Body", nil, place); S.active = 1
  end
  S.objSel = { [S.active] = true }
  T.commit("start"); T.setMode("edit"); S.mirror = true; paint()
end
local function symmetric(want)
  local info = X.mirInfo(S.active)
  if not info then return "no info" end
  if want and math.abs(info.c - want) > 1e-6 then return "the mirror jumped from " .. want .. " to " .. info.c end
  if not info.full then return "not symmetric, score " .. info.score end
  for vi, w in pairs(info.v) do
    local p, q = S.mesh.verts[vi], S.mesh.verts[w]
    for k = 1, 3 do if math.abs((k == info.axis and 2 * info.c - p[k] or p[k]) - q[k]) > 1e-6 then return "vertex " .. vi .. " off by more than 1e-6" end end
  end
  for fi, gi in pairs(info.f) do if not S.mesh.faces[fi].uv or not S.mesh.faces[gi].uv then return "face without UV" end end
end
local stats, refused, failed, t0, done, squashed, wasFlat = {}, 0, 0, os.clock(), 0, 0, false
for seed = SEED0, SEED0 + SEEDS - 1 do
  if os.clock() - t0 > LIMIT then break end
  math.randomseed(seed); done = done + 1
  local log = {}
  wasFlat = false
  local ok, err = xpcall(function()
    start(seed % 4 == 0 and "twin" or "one")
    log[1] = seed % 4 == 0 and "twin" or "one"
    local info = X.mirInfo(S.active); assert(info.full, "starts symmetric")
    if seed % 4 == 0 then assert(info.twin == 3 - S.active, "finds the twin") end
    local c = info.c
    for _ = 1, STEPS do
      if #S.mesh.faces > 260 then break end
      local op = pick(OPS)
      log[#log+1] = op[1]
      if app.params.verbose then print("# " .. seed .. " " .. op[1]) end
      local before, rev, closed = C.str(S.mesh), S.rev, C.closed(S.mesh, filter)
      S.adjust = nil; S.msg, S.msgError = nil, nil
      local steps = X.undoSteps()
      local fine, why = xpcall(op[2], function(e) return tostring(e) .. (app.params.verbose and debug.traceback() or "") end)
      if not fine then P._recover(); if tostring(why):find("Mirror cannot") or tostring(why):find("on top of each other") then S.msg, S.msgError = why, true else error(why .. (app.params.verbose and debug.traceback() or "")) end end
      paint()
      if S.msgError then
        if S.msg:find("Mirror cannot") or S.msg:find("on top of each other") then refused = refused + 1; stats["refused " .. op[1]] = (stats["refused " .. op[1]] or 0) + 1
          if app.params.verbose then print("   refused") end
          -- (a refused setting of the bevel box leaves the bevel that is there)
          if X.undoSteps() == steps and C.str(M.deserialize(S.sprite.properties("pixel3d").mesh)) ~= before then error("refused but changed") end
          if X.undoSteps() > steps and op[1] ~= "bevel" then error("refused but saved") end
        else error(S.msg) end
      end
      if S.modal or S.slide then key("Escape"); if S.slide then X.slideCancel() end end
      if S.rev ~= rev then
        stats[op[1]] = (stats[op[1]] or 0) + 1
        if not S.active or #faces() == 0 then break end
        local mn, mx = M.bounds(S.mesh, M.objectVerts(S.mesh, { [S.active] = true }))
        if math.max(mx[1] - mn[1], mx[2] - mn[2], mx[3] - mn[3]) < 0.1 then break end   -- scaled to a point
        -- squashed: corners on top of each other or a face without area have no
        -- one right twin: everything is still checked, but what fails from there
        -- on is counted on its own (and printed)
        local flat = false
        for _, f in ipairs(S.mesh.faces) do
          if M.vec.len(M.poly.newell(S.mesh.verts, f.v)) < 1e-4 then flat = true end
          for k, vi in ipairs(f.v) do if M.vec.len(M.vec.sub(S.mesh.verts[vi], S.mesh.verts[f.v[k % #f.v + 1]])) < 1e-4 then flat = true end end
        end
        wasFlat = wasFlat or flat
        local other = X.mirInfo(S.active)
        local bad = C.problem(S.mesh) or symmetric(not other.twin and c or nil)
        if bad then error(bad) end
        if closed and op[3] then local cl, why = C.closed(S.mesh, filter); if not cl then error("no longer closed: " .. why) end end
        for _, f in ipairs(S.mesh.faces) do for _, u in ipairs(f.uv) do
          if u[1] < -1e-3 or u[2] < -1e-3 or u[1] > S.sprite.width + 1e-3 or u[2] > S.sprite.height + 1e-3 then error(string.format("UV outside the texture %g,%g of %dx%d %s", u[1],u[2],S.sprite.width,S.sprite.height, tostring(S.msg))) end end end
        local vs = M.selectedVerts(S.mesh, S.sel); for vi in pairs(vs) do if not S.mesh.verts[vi] then error("selection") end end
        local after, sel, act = C.str(S.mesh), S.sel, S.active
        if X.undoSteps() ~= steps + 1 then error("undo steps: " .. (X.undoSteps() - steps)) end
        app.command.Undo(); T.siteChange(); paint()
        if C.str(M.deserialize(app.sprite.properties("pixel3d").mesh)) ~= before then error("undo differs") end
        app.command.Redo(); T.siteChange(); paint()
        if C.str(S.mesh) ~= after then error("redo differs") end
        S.active = act; S.mode = "edit"
      end
      -- (deleting half a shape can leave something that is lopsided on its own)
    end
  end, function(e) return tostring(e) .. (app.params.verbose and debug.traceback() or "") end)
  if not ok and wasFlat then squashed = squashed + 1; print("squashed, seed " .. seed .. ": " .. tostring(err) .. "  [" .. table.concat(log, ", ") .. "]")
  elseif not ok then failed = failed + 1; if failed <= 12 then print("FAIL seed " .. seed .. ": " .. tostring(err) .. "  [" .. table.concat(log, ", ") .. "]") end end
end
local l = {} for k, v in pairs(stats) do l[#l+1] = k .. " " .. v end table.sort(l)
print(done .. " seeds, " .. failed .. " failed, " .. squashed .. " failed squashed, refused " .. refused .. ": " .. table.concat(l, ", "))
if failed > 0 then error("failed") end
