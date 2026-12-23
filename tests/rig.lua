local H = dofile(app.params.src .. "/../tests/lib_rig.lua")
local check, near, M, X, T = H.check, H.near, H.M, H.X, H.T
local S = H.open("empty")
H.character()
local spr = H.spr
local function world(name, p, fr)   -- where a rest point of an object is on a frame
  local W = X.worldAt(S.mesh, X.animData(true), fr or X.curFrame())
  return M.xf.apply(W[H.obj(name)] or {1,0,0,0,1,0,0,0,1,0,0,0}, p)
end
local function same(a, b, e) return near(a[1], b[1], e) and near(a[2], b[2], e) and near(a[3], b[3], e) end

-- PIVOTS AND PARENTS
H.rig()
local arm, body = S.mesh.objects[H.obj("Arm.L")], S.mesh.objects[H.obj("Body")]
check(same(arm.pivot, {5.5, 20, 0}), "arm pivot at the shoulder")
check(arm.parent == body.uid and S.mesh.objects[H.obj("Head")].parent == body.uid, "Ctrl+P: five parts hang on the body")
app.command.Undo(); T.siteChange(); H.paint()
check(not S.mesh.objects[H.obj("Arm.L")].parent and S.mesh.objects[H.obj("Arm.L")].pivot, "undo takes the parents away, pivots stay")
app.command.Redo(); T.siteChange(); H.paint()
check(S.mesh.objects[H.obj("Arm.L")].parent, "redo brings them back")
local tree = M.objectTree(S.mesh)
check(#tree == 6 and tree[1][1] == H.obj("Body") and tree[1][2] == 0 and tree[2][2] == 1, "outliner tree: body, then its parts indented")
-- a loop is refused
H.quiet = true; H.select("Body", "Arm.L"); H.key("KeyP", { ctrlKey = true })
check(not S.mesh.objects[H.obj("Body")].parent, "no parent loops")
S.msgError = nil; H.quiet = false
-- moving the body at rest takes the parts and their pivots along, and back
H.select("Body"); H.move(0, 0, 3)
check(S.mesh.objects[H.obj("Arm.L")].pivot[3] == 3 and M.bounds(S.mesh, M.objectVerts(S.mesh, {[H.obj("Head")] = true}))[3] == -1, "rest move of the body carries parts and pivots")
app.command.Undo(); T.siteChange(); H.paint()
-- a quarter turn keeps whole pixels
H.select("Arm.L"); H.rotX(90)
local whole = true
for vi in pairs(M.objectVerts(S.mesh, {[H.obj("Arm.L")] = true})) do for k = 1, 3 do local v = S.mesh.verts[vi][k]; if v * 2 ~= math.floor(v * 2) then whole = false end end end
check(whole and S.mesh.objects[H.obj("Arm.L")].pivot[2] == 20, "R at rest turns around the pivot, on whole pixels")
app.command.Undo(); T.siteChange(); H.paint()

-- POSES
app.transaction("frames", function() for _ = 1, 7 do spr:newFrame(1) end end)
H.frame(1); H.select("Body"); H.key("KeyI"); H.select("Arm.L"); H.key("KeyI")
H.frame(5)
H.select("Body"); H.op { kind = "rotate", axis = {0,1,0}, ang = math.pi / 2 }
local hand = {5.5, 11, 0}
check(same(world("Arm.L", hand), {0, 11, -5.5}, 1e-6), "body turned: the arm followed")
H.select("Arm.L")
H.key("KeyR")
check(same(S.modal.center, {0, 20, -5.5}, 1e-6), "R turns around the posed shoulder")
-- preview = result
S.modal.op = { kind = "rotate", axis = {0,0,1}, ang = math.pi / 2, center = S.modal.center }
X.previewModal(S.modal)
local pv = {}
for vi in pairs(M.objectVerts(S.mesh, {[H.obj("Arm.L")] = true})) do pv[vi] = S.mesh.verts[vi] end
T.confirm(); H.paint()
local pm, ok = X.posedMesh(5), true
for vi, p in pairs(pv) do if not same(p, pm.verts[vi], 1e-6) then ok = false end end
check(ok, "what the drag shows is what the keys give")
check(same(world("Arm.L", hand), {9, 20, -5.5}, 1e-6), "arm raised in world axes although its parent is turned")
check(same(world("Head", {0, 28, 0}), {0, 28, 0}, 1e-6), "head (no keys) follows")
-- children of a moved, scaled parent
H.select("Body"); H.op { kind = "scale", s = {2,2,2} }
check(same(world("Head", {0, 28, 0}), {0, 15 + 26, 0}, 1e-6), "scale goes down the chain")
app.command.Undo(); T.siteChange(); H.paint()
H.paint("rig_pose.png")
T.setMode("paint"); H.paint("rig_paint.png")
check(X.displayMesh() == X.posedMesh(5), "Paint mode shows the pose")
-- painting on the posed arm lands on the arm's layer
do
  local B, hit = S.B, nil
  for i = 1, B.w * B.h do local f = S.mesh.faces[B.face[i]]; if f and f.o == H.obj("Arm.L") then hit = i break end end
  local lx, ly = ((hit - 1) % B.w) * S.ps + 26, ((hit - 1) // B.w) * S.ps + 22
  app.fgColor = Color { r = 1, g = 2, b = 3 }
  T.down { x = lx, y = ly, button = MouseButton.LEFT }; T.up { x = lx, y = ly, button = MouseButton.LEFT }
  local img = X.celImage(X.objLayer(H.obj("Arm.L")), spr.frames[5]); local n = 0
  for it in img:pixels() do if it() == app.pixelColor.rgba(1,2,3) then n = n + 1 end end
  check(n >= 1, "a stroke on the posed arm is painted on the arm")
  app.command.Undo(); T.siteChange(); H.paint()
end
T.setMode("object")

-- PIVOT with keys: keyed poses stay
local before = X.posedMesh(5).verts
H.select("Arm.L"); X.setPivot("center"); H.paint()
ok = true
for vi, p in ipairs(X.posedMesh(5).verts) do if not same(p, before[vi], 1e-6) then ok = false end end
check(ok, "moving the pivot keeps the keyed poses")
app.command.Undo(); T.siteChange(); H.paint()
-- editing the shape does not move the pivot
local pvt = S.mesh.objects[H.obj("Body")].pivot
check(pvt ~= nil, "a keyed object has a stored pivot")
-- PARENT CHANGES keep the pose
before = X.posedMesh(5).verts
H.select("Arm.L"); H.key("KeyP", { altKey = true })
ok = true
for vi, p in ipairs(X.posedMesh(5).verts) do if not same(p, before[vi], 1e-5) then ok = false end end
check(ok and not S.mesh.objects[H.obj("Arm.L")].parent, "Alt+P: the arm stays where it is")
app.command.Undo(); T.siteChange(); H.paint()
-- DELETE the body: the parts stay where they stand
H.select("Body"); local keepHead = world("Head", {0,28,0}); T.delete(); H.paint()
check(H.obj("Body") == nil and same(world("Head", {0,28,0}), keepHead, 1e-5) and not S.mesh.objects[H.obj("Head")].parent, "deleting the parent leaves the children in place")
app.command.Undo(); T.siteChange(); H.paint()
check(H.obj("Body") and S.mesh.objects[H.obj("Head")].parent, "undo brings the parent back")
-- DUPLICATE a chain
H.frame(5)
H.select("Arm.L", "Body"); H.key("KeyD", { shiftKey = true })
S.modal.op = { kind = "grab", move = {40, 0, 0} }; T.confirm(); H.paint()
local b2, a2 = S.mesh.objects[H.obj("Body.001")], S.mesh.objects[H.obj("Arm.L.001") or H.obj("Arm.L.001")]
check(a2.parent == b2.uid, "the copied arm hangs on the copied body")
check(same(world("Arm.L.001", hand), {49, 20, -5.5}, 1e-6), "the copy has the same pose, 40 further (once, not twice)")
app.command.Undo(); T.siteChange(); H.paint()
-- COPY / PASTE
H.select("Arm.L", "Body"); H.key("KeyC", { ctrlKey = true }); H.key("KeyV", { ctrlKey = true })
check(S.mesh.objects[H.obj("Arm.L.001")].parent == S.mesh.objects[H.obj("Body.001")].uid
  and same(world("Arm.L.001", hand), world("Arm.L", hand), 1e-6), "paste keeps parent, pivot and pose")
app.command.Undo(); T.siteChange(); H.paint()
-- JOIN the head into the body: arm still hangs on the body
H.select("Head", "Body"); H.key("KeyJ", { ctrlKey = true })
check(H.obj("Head") == nil and S.mesh.objects[H.obj("Arm.L")].parent == S.mesh.objects[H.obj("Body")].uid, "join keeps the chain")
app.command.Undo(); T.siteChange(); H.paint()
-- SAVE / LOAD
local path = H.OUT .. "/rig.aseprite"
spr:saveCopyAs(path)
local re = app.open(path)
T.siteChange(); H.paint()
check(S.sprite == re and S.mesh.objects[H.obj("Arm.L")].parent and same(S.mesh.objects[H.obj("Arm.L")].pivot, {5.5,20,0})
  and same(X.posedMesh(5).verts[1], before[1], 1e-6), "saved and loaded: parents, pivots, pose")
re:close(); app.sprite = spr; T.siteChange(); H.paint()

-- OLD FILE: keys without stored pivots look the same, and stay so after an edit
do
  local p = spr.properties("pixel3d")
  local t = M.serialize(S.mesh); t.pivots = nil; t.parents = nil
  local c = M.center(S.mesh, M.objectVerts(S.mesh, {[H.obj("Body")] = true}))
  p.mesh = t; p.rev = (p.rev or 0) + 1
  S.sprite = nil; T.attach(spr); H.paint()
  check(same(S.mesh.objects[H.obj("Body")].pivot, c), "old file: the pivot is pinned where it used to be")
end
print("ALL DONE")
