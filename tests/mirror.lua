-- Mirror: where it stands, twin objects, meeting in the middle, own pixels per
-- side, painting, Copy to Other Side, Symmetrize, Object Mode. Pictures: mir_*.png
local HERE = app.params.test:match("^(.*)[/\\]")
local H = dofile(HERE .. "/lib_rig.lua")
local M, T, X, P = H.M, H.T, H.X, H.P
local C = dofile(HERE .. "/lib_meshcheck.lua")(M)
local UI = dofile(HERE .. "/lib_ui.lua")
local check, near = H.check, H.near
local S
local function shot(name, w, h)
  if not UI.ok then return H.paint() end
  P._flat = false
  local img = Image(w or 640, h or 420, ColorMode.RGB)
  T.onPaint({ context = UI.wrap(img.context) })
  P._flat = true
  if name then img:resize(img.width * 2, img.height * 2); img:saveAs(H.OUT .. "/mir_" .. name .. ".png") end
end
local function key(c, e) e = e or {}; e.code = c; T.key(e) end
local function keys(str) for k in str:gmatch("%S+") do
  if k:match("^%-?[%d%.]+$") then for ch in k:gmatch(".") do key(ch == "-" and "Minus" or ch == "." and "Period" or "Digit" .. ch) end
  elseif #k == 1 then key("Key" .. k:upper()) else key(k) end end end
local function fresh(kind, params, place)
  while app.sprite do app.sprite:close() end
  H.open("empty", 8); S = H.S; H.prefs.stepsDone = true
  S.mirror, S.mirrorAxis, S.mirrorAlone, S.autoKey = false, 1, false, false
  if kind then H.add(kind, "Body", params, place); S.active = 1; S.objSel = { [1] = true }; T.commit("start") end
  T.setMode("edit"); H.paint()
end
local function facing(x, y, z, keep)
  T.setSelMode("face"); if not keep then S.sel.faces = {} end
  local n = 0
  for fi, f in ipairs(S.mesh.faces) do
    if f.o == S.active and M.vec.dot(M.faceNormal(S.mesh, f), { x, y, z }) > 0.99 then S.sel.faces[fi] = true; n = n + 1 end
  end
  return n
end
local function pickFace(at)
  T.setSelMode("face"); local best, bd
  for fi, f in ipairs(S.mesh.faces) do if f.o == S.active then
    local d = M.vec.len(M.vec.sub(M.faceCenter(S.mesh, f), at)); if not bd or d < bd then best, bd = fi, d end end end
  S.sel.faces = { [best] = true }; return best
end
local function sym(what) local i = X.mirInfo(S.active); check(i.full, what .. ": both sides equal"); local p = C.problem(S.mesh); check(not p, what .. ": sound " .. tostring(p or "")); return i end
local function closed(what) local ok, why = C.closed(S.mesh); check(ok, what .. ": closed " .. tostring(why or "")) end
local function rect(fi) local r = M.uvRect(S.mesh.faces[fi]); return r.x .. "," .. r.y end

-- where the mirror stands
fresh("cube", { w = 8, h = 8, d = 8 }, { 20, 0, 0 }); S.mirror = true
check(X.mirInfo(1).c == 20 and X.mirInfo(1).full, "an object off the middle: its own middle")
fresh("cube", { w = 8, h = 8, d = 8 }, { 0, 0, 0 }); S.mirror = true; check(X.mirInfo(1).c == 0, "in the middle: x = 0")

-- one side pulled out, the other one follows; own texels, highlight
facing(1, 0, 0); keys("e 4"); shot("extrude_live")
check(S.modal and S.modal.mir, "the twin moves while typing"); keys("Enter")
local mn, mx = M.bounds(S.mesh); check(near(mn[1], -8) and near(mx[1], 8), "side extruded on both sides"); local i = sym("extrude"); closed("extrude")
local f1 = next(S.sel.faces); check(C.cnt(S.sel.faces) == 1 and M.faceCenter(S.mesh, S.mesh.faces[f1])[1] > 7, "only the side I work on is selected")
check(rect(f1) ~= rect(i.f[f1]), "each side has its own pixels")
shot("extrude")
app.command.Undo(); T.siteChange(); H.paint(); check(#S.mesh.faces == 6, "one undo")
-- the left side leads when I work on the left
facing(-1, 0, 0); keys("e 3 Enter"); check(M.faceCenter(S.mesh, S.mesh.faces[next(S.sel.faces)])[1] < -6.9, "works from the left side, selection stays left")

-- next to the plane: no walls inside, the seam stays in the middle
fresh("cube", { w = 8, h = 8, d = 8 }, { 0, 0, 0 }); S.mirror = true
T.setSelMode("edge"); S.V = S.V or nil; H.paint()
for _, k in ipairs(M.edgeList(S.mesh)) do local a, b = M.edgeVerts(k); if S.mesh.verts[a][1] ~= S.mesh.verts[b][1] then
  X.setSel("edge", X.MM.loopCut(S.mesh, k, nil, 1, 0.5)); T.commit("Loop cut"); break end end
sym("cut in the middle"); check(#S.mesh.faces == 10, "one cut in the middle")
H.paint(); pickFace({ 2, 8, 0 }); keys("e 5 Enter"); sym("extrude at the middle"); closed("extrude at the middle")
check(#S.mesh.faces == 10 + 6, "no walls inside: " .. #S.mesh.faces)
shot("middle")
-- a cut off the middle comes twice
local n0 = #S.mesh.faces
fresh("cube", { w = 8, h = 8, d = 8 }, { 0, 0, 0 }); S.mirror = true; T.setSelMode("edge"); H.paint()
for _, k in ipairs(M.edgeList(S.mesh)) do local a, b = M.edgeVerts(k); if S.mesh.verts[a][1] ~= S.mesh.verts[b][1] then
  X.MM.loopCut(S.mesh, k, nil, 1, 0.25); T.commit("Loop cut"); break end end
check(#S.mesh.faces == 14, "a cut on one side comes on both"); sym("two cuts"); closed("two cuts")

-- two halves that meet grow together
fresh("cube", { w = 4, h = 8, d = 8 }, { 6, 0, 0 }); T.setMode("edit"); S.sel.faces = {}
facing(1, 0, 0); S.mirror = false
T.setSelMode("face"); for fi in ipairs(S.mesh.faces) do S.sel.faces[fi] = true end
key("KeyD", { shiftKey = true }); keys("x -12 Enter"); S.mirror = true; S.mirCache = nil; H.paint()
check(#S.mesh.faces == 12 and X.mirInfo(1).full and X.mirInfo(1).c == 0, "two legs in one object")
pickFace({ 4, 4, 0 }); keys("e 9 Enter"); H.paint(); sym("met"); closed("met")
mn, mx = M.bounds(S.mesh); check(#S.mesh.faces == 10 + 8 and near(C.volume(S.mesh), 16 * 64), "extruded past the middle: they stop and join, " .. #S.mesh.faces .. " faces")
shot("met")

-- an operation that would leave the sides different
fresh("cube", { w = 8, h = 8, d = 8 }, { 0, 0, 0 }); S.mirror = true; facing(0, 1, 0); key("KeyT", { ctrlKey = true }); H.paint()
sym("triangulate the top"); closed("triangulate the top")
fresh("cube", { w = 8, h = 8, d = 8 }, { 20, 0, 0 }); S.mirror = true; T.setSelMode("vert")
for vi, v in ipairs(S.mesh.verts) do if v[1] > 20 and v[2] > 7 then S.sel.verts[vi] = true end end
key("KeyM"); sym("merge"); check(#S.mesh.faces == 5 and next(S.sel.verts) and S.mesh.verts[next(S.sel.verts)][1] == 24, "merged once per side, the new corner is selected")
X.opBevel(1); T.setMode("edit"); key("Digit2"); S.sel.edges = {}

-- the bevel box
fresh("cube", { w = 8, h = 8, d = 8 }, { 0, 0, 0 }); S.mirror = true; T.setSelMode("edge")
for _, k in ipairs(M.edgeList(S.mesh)) do local a, b = M.edgeVerts(k); a, b = S.mesh.verts[a], S.mesh.verts[b]; if a[1] > 0 and b[1] > 0 and a[2] > 7 and b[2] > 7 then S.sel.edges = { [k] = true } end end
X.opBevel(1); H.paint(); T.adjust("w", 2); T.adjust("segs", 1); H.paint(); sym("bevel"); closed("bevel"); check(S.adjust.params.w == 2 and #S.mesh.faces == 10, "bevel box works on both sides: " .. #S.mesh.faces); shot("bevel")
-- a refused setting: the bevel stays as it was and the box goes on working
local kept, real = C.str(S.mesh), X.MM.bevel
X.MM.bevel = function() error("Mirror cannot", 0) end
local fine, why = pcall(T.adjust, "segs", 1); X.MM.bevel = real
if not fine then P._recover() end; H.paint()
check(not fine and C.str(S.mesh) == kept, "refused: the bevel stays")
check(S.adjust and S.adjust.params.segs == 2, "refused: the box keeps its number")
T.adjust("segs", 1); H.paint(); check(S.adjust and S.adjust.params.segs == 3 and C.str(S.mesh) ~= kept, "the box still works"); sym("bevel, 3 segments")

-- Z
X.toggleMirror(3); check(S.mirror and S.mirrorAxis == 3 and X.mirInfo(1).axis == 3, "X -> Z"); pickFace({ 0, 4, 4 }); keys("e 2 Enter"); mn, mx = M.bounds(S.mesh); check(near(mn[3], -6) and near(mx[3], 6), "front and back"); X.toggleMirror(3); check(not S.mirror, "off"); S.mirrorAxis = 1

-- lopsided: said once, nothing broken
fresh("cube", { w = 8, h = 8, d = 8 }, { 0, 0, 0 }); facing(1, 0, 0); keys("e 4 Enter"); X.toggleMirror(); check(S.msg:find("not the same on both sides"), "lopsided: " .. S.msg)
local nf = #S.mesh.faces; facing(0, 1, 0); keys("g y 2 Enter"); check(#S.mesh.faces == nf and not C.problem(S.mesh), "still sound"); shot("partly")
X.opSymmetrize(1); H.paint(); sym("Symmetrize +X"); closed("Symmetrize")
fresh("cube", { w = 8, h = 8, d = 8 }, { 20, 0, 0 }); facing(-1, 0, 0); keys("e 4 Enter"); X.opSymmetrize(-1); H.paint(); mn, mx = M.bounds(S.mesh); check(near(mx[1] - mn[1], 16) or near(mx[1] - mn[1], 12), "Symmetrize -X off the middle " .. mn[1] .. ".." .. mx[1]); closed("Symmetrize -X")

-- twin objects
while app.sprite do app.sprite:close() end
H.open("empty", 8); S = H.S; H.character(); S.mirror, S.mirrorAxis, S.mirrorAlone = true, 1, false
local AL, AR, BO = H.obj("Arm.L"), H.obj("Arm.R"), H.obj("Body")
check(X.mirInfo(AL).twin == AR and X.mirInfo(AR).twin == AL and not X.mirInfo(BO).twin, "arms are twins, the body mirrors in itself")
H.select("Arm.L"); T.setMode("edit"); H.paint(); facing(0, -1, 0); keys("e 3 Enter"); H.paint()
i = X.mirInfo(AL); check(i.full and i.twin == AR, "Arm.R got the same hand"); closed("both arms")
check(M.faceCenter(S.mesh, S.mesh.faces[next(S.sel.faces)])[1] > 0, "selection stays on Arm.L")
shot("twin", 640, 420)
app.command.Undo(); T.siteChange(); H.paint(); check(#S.mesh.faces == 36, "one undo for both arms")
-- painting one arm paints the other
T.setMode("paint"); H.paint()
local function face(oi, nx) for fi, f in ipairs(S.mesh.faces) do if f.o == oi and M.faceNormal(S.mesh, f)[1] * nx > 0.9 then return fi end end end
local a, b = face(AL, 1), face(AR, -1)
local red = app.pixelColor.rgba(255, 0, 0)
H.X.E.beginStroke(); local r = M.uvRect(S.mesh.faces[a]); local ch = {}
H.X.E.strokePixel(r.x, r.y, red, ch, a); H.X.E.strokePixel(r.x + 2, r.y + 4, red, ch, a); H.X.E.endStroke(); H.paint()
local function reds(oi) local img, n = X.celImage(T.layerMap()[S.mesh.objects[oi].uid], app.sprite.frames[1]), 0; for it in img:pixels() do if it() == red then n = n + 1 end end return n end
check(reds(AL) == 2 and reds(AR) == 2, "painted on both arms")
-- "only selected faces" with one side selected
S.paintMask = true; S.sel.faces = { [a] = true }; check(X.canPaint(a) and X.canPaint(b), "mask: the twin of a selected face takes paint"); S.paintMask = false; S.sel.faces = {}
local sx, sy = H.R.project(S.V, M.faceCenter(S.mesh, S.mesh.faces[pickFace({ 5.5, 15, 1.5 })])); S.active = AL; T.move({ x = sx * S.ps + 26, y = sy * S.ps + 22 }); shot("paint")
S.mirrorAlone = true; check(X.mirInfo(AL).c == 5.5 and not X.mirInfo(AL).twin, "Twin Object Follows off: the arm's own middle"); S.mirrorAlone = false

-- Object Mode: the twin makes the same move
T.setMode("object"); H.select("Arm.L"); H.move(2, 1, 0); check(near(X.mirInfo(AL).c, 0) and X.mirInfo(AL).full and near(M.bounds(S.mesh, M.objectVerts(S.mesh, { [AR] = true }))[1], -9), "Object Mode: Arm.R follows a move")
H.op { kind = "rotate", axis = { 0, 0, 1 }, ang = math.rad(90) }; check(X.mirInfo(AL).full, "and a turn"); shot("object")
H.select("Arm.L", "Arm.R"); local z0 = M.bounds(S.mesh, M.objectVerts(S.mesh, { [AR] = true }))[1]; H.move(1, 0, 0); check(near(M.bounds(S.mesh, M.objectVerts(S.mesh, { [AR] = true }))[1], z0 + 1), "both selected: both go the same way")

-- Copy to Other Side
while app.sprite do app.sprite:close() end
H.open("empty", 8); S = H.S; S.mirror = false
H.add("cube", "Body", { w = 8, h = 10, d = 5 }, { 0, 10, 0 }); H.add("cube", "Wing", { w = 6, h = 3, d = 5 }, { 7, 14, 1 }); T.commit("x"); H.paint()
a = nil; for fi, f in ipairs(S.mesh.faces) do if f.o == 2 and M.faceNormal(S.mesh, f)[3] > 0.9 then a = fi end end
H.X.E.beginStroke(); r = M.uvRect(S.mesh.faces[a]); H.X.E.strokePixel(r.x, r.y, red, {}, a); H.X.E.strokePixel(r.x + 1, r.y, red, {}, a); H.X.E.endStroke(); H.paint()
H.select("Wing"); H.prefs.uvStack = nil; local layers0 = #app.sprite.layers; local steps = X.undoSteps(); X.opMirrorCopy(); H.paint()
check(#S.mesh.objects == 3 and S.mesh.objects[2].name == "Wing.L" and S.mesh.objects[3].name == "Wing.R" and X.undoSteps() == steps + 1, "Wing.L and Wing.R in one step")
S.mirror = true; i = X.mirInfo(2); check(i.twin == 3 and i.full, "they are twins now")
check(reds(2) == 2 and reds(3) == 2, "the painting came along"); b = i.f[a]
local fa, fb = M.faceFrame(S.mesh, S.mesh.faces[a]), M.faceFrame(S.mesh, S.mesh.faces[b])
local im = X.celImage(T.layerMap()[S.mesh.objects[3].uid], app.sprite.frames[1])
for k = 0, 1 do local p = M.frameToWorld(fa, r.x + k + 0.5, r.y + 0.5); p[1] = -p[1]; local u, v = M.frameToUV(fb, p); check(im:getPixel(math.floor(u), math.floor(v)) == red, "pixel " .. k .. " mirrored exactly") end
shot("copy"); X.opMirrorCopy(); H.paint(); check(#S.mesh.objects == 3, "again: the twin is replaced, not doubled")
app.command.Undo(); T.siteChange(); app.command.Undo(); T.siteChange(); H.paint(); check(#S.mesh.objects == 2 and #app.sprite.layers == layers0, "undone")

-- Separate: two hands, two objects
fresh("cube", { w = 8, h = 8, d = 8 }, { 0, 0, 0 }); S.mirror = true; facing(1, 0, 0); T.separate(); H.paint()
check(#S.mesh.objects == 3 and X.mirInfo(2).twin == 3, "separate: " .. S.mesh.objects[2].name .. " and " .. S.mesh.objects[3].name)

-- a dissolve that cannot be equal on both sides leaves the model alone
fresh("cube", { w = 8, h = 8, d = 8 }, { 0, 0, 0 }); S.mirror = true; facing(0, 0, 1); facing(1, 0, 0, true)
local was = C.str(S.mesh); fine, why = pcall(X.opDissolve); P._recover(); H.paint()
check(C.str(S.mesh) == was and not fine and tostring(why):find("Mirror cannot"), "dissolve never makes more faces")
-- ... and the next step is mirrored as usual
for vi, v in ipairs(S.mesh.verts) do if v[1] == 4 and v[2] == 8 and v[3] == 4 then S.mesh.verts[vi] = { 5, 10, 4 }; break end end
T.commit("Position"); H.paint(); sym("typed position after a refusal"); check(M.bounds(S.mesh)[1] == -5, "the other corner moved too")

-- Duplicate an object whose texture lies turned: the pixels turn with it
fresh("cube", { w = 8, h = 8, d = 8 }, { 0, 0, 0 })
local f = S.mesh.faces[1]; f.uv = { f.uv[2], f.uv[3], f.uv[4], f.uv[1] }; H.X.E.commitMesh("turn"); H.paint(); f = S.mesh.faces[1]
r = M.uvRect(f); H.X.E.beginStroke(); ch = {}
for y = 0, 7 do for x = 0, 7 do H.X.E.strokePixel(r.x + x, r.y + y, app.pixelColor.rgba(x * 30, y * 30, 99), ch, 1) end end
H.X.E.endStroke(); H.paint()
local function corners(fi)
  local g = S.mesh.faces[fi]; local img, t, q = X.celImage(T.layerMap()[S.mesh.objects[g.o].uid], app.sprite.frames[1]), {}, M.uvRect(g)
  for k = 1, 4 do t[k] = img:getPixel(math.floor(g.uv[k][1] + (q.x + q.w / 2 - g.uv[k][1]) * 0.1), math.floor(g.uv[k][2] + (q.y + q.h / 2 - g.uv[k][2]) * 0.1)) end
  return table.concat(t, " ")
end
local src = corners(1); T.setMode("object"); H.select("Body"); key("KeyD", { shiftKey = true }); keys("x 1 9 Enter"); H.paint()
check(S.mesh.faces[7].o == 2 and corners(7) == src, "duplicate: a turned texture is not turned back")

-- V: a corner moved onto another corner, the other side does the same
fresh("cube", { w = 8, h = 8, d = 8 }, { 0, 0, 0 }); S.mirror = true; T.setSelMode("vert"); S.xray = true
local va, vb
for vi, v in ipairs(S.mesh.verts) do if v[1] == 4 and v[2] == 8 then if v[3] == 4 then va = vi else vb = vi end end end
S.sel.verts = { [va] = true }; H.paint(); keys("g v")
sx, sy = H.R.project(S.V, S.mesh.verts[vb]); T.move({ x = sx * S.ps + 26, y = sy * S.ps + 22 }); H.paint(); keys("Enter"); H.paint(); S.xray = false
i = X.mirInfo(1); check(i.full, "vertex snap: both sides equal")
mn, mx = M.bounds(S.mesh); n0 = 0; for _, v in ipairs(S.mesh.verts) do if v[2] == 8 and v[3] == 4 then n0 = n0 + 1 end end
check(n0 == 0, "vertex snap: both front corners went back")

-- a sprite that is not square; nothing selected; a posed (animated) twin
while app.sprite do app.sprite:close() end
H.open("empty", 8); S = H.S; app.sprite:resize(96, 48); T.siteChange(); H.character(); H.paint(); S.mirror, S.mirrorAxis, S.mirrorAlone = true, 1, false
AL, AR = H.obj("Arm.L"), H.obj("Arm.R"); H.select("Arm.L"); T.setMode("edit"); H.paint(); T.setSelMode("face"); S.sel.faces = {}
was = C.str(S.mesh); keys("e"); if S.modal then keys("Escape") end; X.opSubdivide()
check(X.mirInfo(AL).full and #S.mesh.faces == 36 + 2 * 18, "nothing selected = the whole arm, and its twin")
app.command.Undo(); T.siteChange(); H.paint(); check(C.str(S.mesh) == was, "undone")
T.setMode("object"); H.select("Arm.L"); S.autoKey = true; app.sprite:newEmptyFrame(); app.frame = app.sprite.frames[1]; T.siteChange(); H.paint()
H.op { kind = "rotate", axis = { 1, 0, 0 }, ang = math.rad(40) }; S.autoKey = false; H.paint()
T.setMode("edit"); H.paint(); facing(0, -1, 0); keys("e 2 Enter"); H.paint(); i = X.mirInfo(AL); check(i.full and i.twin == AR, "posed arm: both get the hand"); check(not C.problem(S.mesh), "sound"); shot("posed")

-- a locked or hidden twin layer: the stroke must not half fail
T.setMode("paint"); a = face(AL, 1); H.paint()
local lr = T.layerMap()[S.mesh.objects[AR].uid]
for _, how in ipairs { "isEditable", "isVisible" } do
  lr[how] = false; T.pullLayers(); H.paint(); r = M.uvRect(S.mesh.faces[a])
  local r0, l0 = reds(AR), reds(AL)
  local good, msg = pcall(function() H.X.E.beginStroke(); H.X.E.strokePixel(r.x + 1, r.y + (how == "isVisible" and 5 or 3), red, {}, a); H.X.E.endStroke(); H.paint() end)
  local text = X.mirText(AL)
  if how == "isEditable" then check(good and reds(AL) == l0 + 1 and reds(AR) == r0 and text:find("locked"), "locked twin: the arm is painted, the twin is not: " .. text)
  else check(good and reds(AL) == l0 + 1 and reds(AR) == r0 + 1, "a hidden twin follows") end
  P._recover(); lr[how] = true; T.pullLayers(); H.paint()
end

-- paint layers: the twin is painted on the layer of the same name, never on what lies below
do
  local function dots(l) local n = 0; for _, c in ipairs(l.cels) do for it in c.image:pixels() do if it() == red then n = n + 1 end end end return n end
  local function named(oi, name) for _, l in ipairs(X.paintLayersOf(oi)) do if l.name == name then return l end end end
  H.select("Arm.L"); X.addPaintLayer(AL, "Details"); H.paint(); r = M.uvRect(S.mesh.faces[a])
  local bl, br, layers = dots(X.objLayer(AL)), dots(X.objLayer(AR)), #app.sprite.layers
  local function dot(dx, dy) X.E.beginStroke(); X.E.strokePixel(r.x + dx, r.y + (dy or 2), red, {}, a); X.E.endStroke(); H.paint() end
  dot(1); dot(2)
  local dl, dr = named(AL, "Details"), named(AR, "Details")
  check(dr and #app.sprite.layers == layers + 1, "the twin got a layer Details, once")
  check(dots(dl) == 2 and dots(dr) == 2 and dots(X.objLayer(AL)) == bl and dots(X.objLayer(AR)) == br, "both Details layers painted, nothing below them")
  -- Copy to Other Side takes the layers along
  S.mirror = false; dot(1, 4); H.select("Arm.L"); X.opMirrorCopy(); H.paint(); AR = H.obj("Arm.R")
  local n = 0; for _, l in ipairs(X.paintLayersOf(AR)) do if l.name == "Details" then n = n + 1 end end
  check(n == 1 and dots(named(AR, "Details")) == 3 and dots(named(AL, "Details")) == 3, "Copy to Other Side: one Details layer with all its pixels")
  S.mirror = true; AL = H.obj("Arm.L")
end

-- menus and search
T.openMenu("mirror", 60, 22); shot("menu"); check(#S.menu.items >= 6, "Mirror menu"); S.menu = nil
for _, m in ipairs { "mesh", "brush", "object" } do local has; for _, it in ipairs(T.menuItems(m)) do if it ~= "-" and it.sub == "mirror" then has = true end end; check(has, "Mirror in the " .. m .. " menu") end
for _, c in ipairs(X.commands()) do if c.text == "Copy to Other Side" then check(c.tip, "found by the search, with a tip") end end
T.setSelMode("face"); S.sel.faces = { [1] = true }; T.setMode("paint"); H.paint(); T.setMode("edit")
local want = { face = { "Extrude", "Bridge", "Dissolve", "Solidify", "Array", "Mirror", "Set Pivot" }, edge = { "Edge Slide", "Bridge", "Dissolve" }, vert = { "Extrude", "Connect", "Merge", "Dissolve" } }
for m, l in pairs(want) do T.setSelMode(m); for _, t in ipairs(l) do local has; for _, it in ipairs(X.contextItems()) do if it ~= "-" and it.text:sub(1, #t) == t then has = true end end; check(has, "right click, " .. m .. ": " .. t) end end
T.setSelMode("face"); S.sel.faces = { [1] = true }; H.paint()
S.menu = { items = X.contextItems(), x = 200, y = 60 }; shot("context"); S.menu = nil
print("ALL DONE")
