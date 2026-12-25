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
-- transforms by keyboard and the modeling operations through the panel
local C = dofile(app.params.test:match("^(.*)[/\\]") .. "/lib_meshcheck.lua")(M)
local X = T.X
local function near(a, b, e) return math.abs(a - b) < (e or 1e-6) end
local function screenOf(p) local sx, sy = R.project(S.V, p); return 26 + sx * S.ps, 22 + sy * S.ps end
local function keys(str) for k in str:gmatch("%S+") do
  local shift = k:match("^S%-") ~= nil; k = k:gsub("^S%-", "")
  local code = #k == 1 and (k:match("%d") and "Digit" .. k or k == "." and "Period" or k == "-" and "Minus" or "Key" .. k:upper()) or k
  key(code, { shiftKey = shift }) end end
local function selFaces(fn) T.setMode("edit"); T.setSelMode("face"); S.sel.verts, S.sel.edges, S.sel.faces = {}, {}, {}
  for fi, f in ipairs(S.mesh.faces) do if f.o == S.active and fn(M.faceNormal(S.mesh, f), M.faceCenter(S.mesh, f)) then S.sel.faces[fi] = true end end end
local function selEdges(fn) T.setMode("edit"); T.setSelMode("edge"); S.sel.verts, S.sel.edges, S.sel.faces = {}, {}, {}
  for _, k in ipairs(M.edgeList(S.mesh)) do local a, b = M.edgeVerts(k); if fn(S.mesh.verts[a], S.mesh.verts[b]) then S.sel.edges[k] = true end end end
local function bounds() return M.bounds(S.mesh) end
local function fresh() while #S.mesh.objects > 0 do T.setMode("object"); S.objSel = {}; for i in ipairs(S.mesh.objects) do S.objSel[i] = true end; T.delete() end
  T.setMode("object"); T.add("cube", nil, { 0, 0, 0 }); S.adjust = nil; S.gridStep = 1; key("Home"); S.cam.yaw, S.cam.pitch = 0.6, 0.45; S.sceneDirty = true; paint()
  T.move(ev(500, 300)) end
local function up(n) return n[2] > 0.9 end
-- runs fn, checks the mesh, then one undo must give back exactly what was there, and redo the result
local function step(name, fn, bad)
  local before, rev = C.str(S.mesh), S.rev
  fn(); paint()
  check(S.rev == rev + 1, name .. ": one undo step (" .. tostring(S.msg) .. ")")
  local p = C.problem(S.mesh, true); check(not p, name .. ": sound " .. tostring(p or ""))
  for _, f in ipairs(S.mesh.faces) do if not f.uv then error("FAIL " .. name .. ": a face has no texture") end end
  local after, adj, sel = C.str(S.mesh), S.adjust, S.sel
  S.sel = { mode = sel.mode, obj = sel.obj, verts = {}, edges = {}, faces = {} }
  app.command.Undo(); paint(); check(C.str(S.mesh) == before, name .. ": undo gives the exact old model")
  app.command.Redo(); paint(); check(C.str(S.mesh) == after, name .. ": redo")
  S.adjust, S.sel = adj, sel
end

fresh()
-- typed numbers
local mn = bounds(); step("G X 5", function() keys("g x 5 Enter") end); check(near(bounds()[1], mn[1] + 5), "G X 5 moves by 5")
step("G Y -2.5", function() keys("g y - 2 . 5 Enter") end); check(near(bounds()[2], mn[2] - 2.5), "G Y -2.5")
keys("g x 1 2 Backspace"); check(S.modal.num == "1" and near(bounds()[1], mn[1] + 6), "Backspace edits the number"); keys("Backspace"); check(S.modal.num == nil, "and gives the mouse back"); keys("Escape")
check(near(bounds()[1], mn[1] + 5), "Escape puts it back")
keys("g z z"); check(S.modal.axis == nil, "Object Mode: axis on, off"); keys("Escape")
fresh(); step("R Y 45", function() keys("r y 4 5 Enter") end); mn = bounds(); check(near(mn[1], -8 * math.sqrt(2)), "R Y 45: corner at " .. mn[1])
fresh(); step("S 2", function() keys("s 2 Enter") end); local a, b = bounds(); check(near(b[1] - a[1], 32), "S 2 doubles")
fresh(); step("S Shift+Y 0.5", function() keys("s S-y 0 . 5 Enter") end); a, b = bounds(); check(near(b[1] - a[1], 8) and near(b[2] - a[2], 16) and near(b[3] - a[3], 8), "S Shift+Y: X and Z only")
-- whole pixels when scaling with the mouse
fresh(); keys("s"); for x = 520, 700, 13 do T.move(ev(x, 300)); a, b = bounds(); local w = b[1] - a[1]; if not near(w, math.floor(w + 0.5)) then error("FAIL scale to " .. w) end end; check(b[1] - a[1] > 17, "scaling snaps to whole pixels, now " .. b[1] - a[1]); keys("Escape")
-- plane: the mouse moves it on the floor
keys("g S-y"); T.move(ev(560, 330)); paint("model_plane.png"); a = bounds(); check(near(a[2], 0) and (not near(a[1], -8) or not near(a[3], -8)) and near(a[1], math.floor(a[1] + 0.5)), "G Shift+Y slides on the floor in whole pixels " .. a[1] .. " " .. a[3]); keys("S-y"); check(not S.modal.plane, "again: free"); keys("Escape")
-- under the mouse: the grabbed point stays there
S.snap = false; keys("g S-y"); local c0 = S.modal.center; local x0, y0 = screenOf(c0); T.move(ev(500, 300)); keys("Escape"); T.move(ev(x0, y0)); keys("g S-y"); T.move(ev(x0 + 40, y0 + 10)); local moved = V3 or M.vec; local now = M.center(S.mesh, S.modal.set); local nx, ny = screenOf(now); check(math.abs(nx - x0 - 40) < 5 and math.abs(ny - y0 - 10) < 5, string.format("plane move follows the mouse (%.1f %.1f)", nx - x0, ny - y0)); keys("Escape"); S.snap = true
-- clicking without moving makes no undo step
local rev = S.rev; keys("g Enter"); check(S.rev == rev and not S.modal, "G Enter without moving: nothing saved")
-- switch
keys("g r"); check(S.modal.kind == "rotate", "G then R rotates"); keys("Escape"); check(near(bounds()[1], -8), "and Escape puts it back")

-- edit mode: extrude
selFaces(up); step("E 4", function() keys("e 4 Enter") end); a, b = bounds(); check(near(b[2], 20) and #S.mesh.faces == 10, "E 4 Enter")
rev = S.rev; keys("e Enter"); check(S.rev == rev and #S.mesh.faces == 10, "E Enter without a distance adds nothing")
step("E S 0.5", function() keys("e s 0 . 5 Enter") end); check(#S.mesh.faces == 14, "E then S: an inset by scaling")
keys("e z"); check(S.modal.axisName == "z", "extrude: Z"); keys("z"); check(S.modal.axisName == "normal" and near(S.modal.axis[2], 1), "Z Z: along the normal"); T.move(ev(500, 240)); paint("model_normal.png"); keys("z"); check(not S.modal.axis, "third time: free"); keys("Escape")
check(#S.mesh.faces == 14, "Escape removes the extrusion")
-- scale along the normal of a slanted face
fresh(); selEdges(function(p, q) return p[2] > 15 and q[2] > 15 and p[1] > 7 and q[1] > 7 end); keys("g y - 8 Enter")
selFaces(function(n) return n[2] > 0.1 end); keys("g x x 2 Enter"); check(S.modal == nil and not C.problem(S.mesh), "move along a slanted normal")
-- inset
fresh(); selFaces(up); step("I 3", function() keys("i 3 Enter") end); a, b = M.bounds(S.mesh, M.selectedVerts(S.mesh, S.sel)); check(near(b[1] - a[1], 10), "I 3: 16 -> 10")
rev = S.rev; keys("i Enter"); check(S.rev == rev and #S.mesh.faces == 10, "I Enter: nothing added")
-- vertex snap
fresh(); T.setMode("edit"); T.setSelMode("vert"); local vi, vt; for i, v in ipairs(S.mesh.verts) do if v[1] > 0 and v[2] > 15 and v[3] > 0 then vi = i elseif v[1] < 0 and v[2] > 15 and v[3] > 0 then vt = i end end
S.sel.verts = { [vi] = true }; paint(); local vx, vy = screenOf(S.mesh.verts[vi]); T.move(ev(vx, vy)); keys("g v"); local tx, ty = screenOf(S.mesh.verts[vt]); T.move(ev(tx + 3, ty + 2)); paint("model_vsnap.png")
check(near(S.mesh.verts[vi][1], -8) and near(S.mesh.verts[vi][3], 8) and S.modal.target, "V: jumps onto the vertex"); keys("Escape")
-- G G
fresh(); S.mirror = false; local ring = M.loopCut(S.mesh, M.edgeList(S.mesh, function() return true end)[2]); T.setMode("edit"); T.setSelMode("edge"); S.sel.edges = ring; T.confirm(); keys("g x 0 Enter"); T.X.opDissolve(); check(#S.mesh.faces == 6, "a loop cut dissolves again")
T.setMode("edit"); T.setSelMode("edge"); selEdges(function(p, q) return not near(p[2], q[2]) end); local e1 = next(S.sel.edges); S.sel.edges = { [e1] = true }; paint()
local p, q = M.edgeVerts(e1); p, q = S.mesh.verts[p], S.mesh.verts[q]; local ex, ey = screenOf({ (p[1] + q[1]) / 2, (p[2] + q[2]) / 2, (p[3] + q[3]) / 2 }); T.move(ev(ex, ey))
S.xray = true; T.doLoopCut(ex - 26, ey - 22); S.xray = false; T.down(ev(ex, ey)); paint(); check(C.cnt(S.sel.edges) == 4 and not S.slide, "loop cut placed")
rev = S.rev; keys("g g"); check(S.slide and S.slide.rig, "G G starts the slide"); T.move(ev(ex, ey - 40)); paint("model_slide.png"); check(S.slide.t ~= 0, "follows the mouse " .. S.slide.t); keys("i"); check(S.slide ~= nil, "other keys do nothing during the slide"); keys("Escape"); check(S.rev == rev, "Escape: no change")
step("G G 3", function() keys("g g 3 Enter") end)
local h = {}; for k in pairs(S.sel.edges) do local v = M.edgeVerts(k); h[#h+1] = S.mesh.verts[v][2] end; check(near(math.abs(h[1] - 8), 3) and near(h[1], h[4]), "slid 3 px, level: " .. h[1])

-- operations
fresh(); selEdges(function(p1, q1) return near(p1[2], 16) and near(q1[2], 16) end)
step("bevel", function() key("KeyB", { ctrlKey = true }) end); check(S.adjust and #S.mesh.faces == 10, "bevel, box open")
end_faces = #S.mesh.faces; T.adjust("segs", 2); paint("model_bevel.png"); check(#S.mesh.faces > end_faces and not C.problem(S.mesh, true) and C.closed(S.mesh), "segments 3: round, " .. #S.mesh.faces .. " faces"); T.adjust("w", 4); paint(); check(near(S.adjust.params.w, 4) and S.adjust.params.segs == 3, "width 4 keeps the segments")
T.adjust("segs", -2); S.bevelSegs = 1; S.bevelWidth = 2
app.command.Undo(); paint(); check(#S.mesh.faces == 6, "one undo removes the adjusted bevel")
selFaces(function(n) return math.abs(n[2]) > 0.9 end); keys("i 4 Enter")
step("bridge", function() X.opBridge() end); check(C.closed(S.mesh) and near(C.volume(S.mesh), 4096 - 8 * 8 * 16), "bridge: a tunnel"); T.adjust("segs", 2); check(S.adjust.params.segs == 3 and C.closed(S.mesh), "bridge: 3 segments"); paint("model_tunnel.png")
fresh(); S.objSel = { [1] = true }; step("array", function() X.opArray() end); check(#S.mesh.faces == 18 and #S.mesh.objects == 1, "array x3 in Object Mode"); T.adjust("n", 2); T.adjust("x", 4); a, b = bounds(); check(#S.mesh.faces == 30 and near(b[1], 8 + 4 * 20), "array: 5 copies 20 px apart"); key("Home"); paint("model_array.png")
fresh(); selFaces(function(n) return n[2] < 0.9 end); T.delete(); check(#S.mesh.faces == 1, "a lone face"); T.setMode("object"); S.objSel = { [1] = true }
step("solidify", function() X.opSolidify() end); check(C.closed(S.mesh) and #S.mesh.faces == 6, "solidify: a slab"); T.adjust("t", 2); a, b = bounds(); check(near(b[2] - a[2], 2), "thickness 2")
fresh(); T.setMode("edit"); T.setSelMode("vert"); local f = S.mesh.faces[5].v; S.sel.verts = { [f[1]] = true, [f[3]] = true }; step("connect", function() keys("j") end); check(#S.mesh.faces == 7, "J cuts the face")
selFaces(up); step("dissolve", function() key("KeyX", { ctrlKey = true }) end); check(#S.mesh.faces == 6, "Ctrl+X joins the two triangles")
selFaces(up); key("Equal", { ctrlKey = true }); check(C.cnt(S.sel.faces) == 5, "Ctrl+= grows"); key("Minus", { ctrlKey = true }); check(C.cnt(S.sel.faces) == 1, "Ctrl+- shrinks"); check(S.gridStep == 1, "the snap step is left alone")
T.setSelMode("vert"); step("merge", function() keys("m") end); check(#S.mesh.faces == 5, "merge: pyramid")
fresh(); selFaces(up); step("triangulate", function() X.opTriangulate() end); step("subdivide", function() X.opSubdivide() end)
fresh(); keys("g x 3 Enter"); step("symmetrize", function() X.opSymmetrize() end); check(C.closed(S.mesh), "symmetrize: closed")
-- mirror editing with both sides selected
fresh(); S.mirror = true; selFaces(up); keys("g x 2 Enter"); a, b = M.bounds(S.mesh, M.selectedVerts(S.mesh, S.sel)); check(near(a[1], -10) and near(b[1], 10), "Mirror X, both sides selected: stays symmetric"); S.mirror = false
-- menus
for _, name in ipairs({ "mesh", "edge", "object", "select", "add" }) do T.openMenu(name, 60, 22); paint("model_menu_" .. name .. ".png"); check(S.menu.rect.y + S.menu.rect.h <= CH, "menu " .. name .. " fits"); S.menu = nil end
T.setMode("edit"); key("KeyE", { ctrlKey = true }); check(S.menu and S.menu.name == "edge", "Ctrl+E: edge menu"); key("Escape")
print("ALL DONE")
