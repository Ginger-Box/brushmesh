-- paint layers: several Aseprite layers on one 3D object
local SRC = app.params.src .. "/"
local OUT = app.params.out or "/tmp"
NEXT_DATA = nil
local FakeDlg = {}
FakeDlg.__index = function(t,k) if k=="data" then return rawget(t,"_data") end if k=="bounds" then return Rectangle(0,0,10,10) end return function(self, a) return self end end
FakeDlg.__newindex = function(t,k,v) rawset(t,"_set_"..k, v) end
Dialog = function(o) local d = NEXT_DATA or {}; NEXT_DATA = nil; return setmetatable({_data=d}, FakeDlg) end
Timer = function(o) return { start=function() end, stop=function() end } end
local M = dofile(SRC.."mesh.lua"); local R = dofile(SRC.."render.lua")
local P = dofile(SRC.."panel.lua"); local prefs = { stepsDone = true }; P.init(M,R,{preferences=prefs})
local UI = dofile(SRC .. "../tests/lib_ui.lua")
local T = P._t(); local X = T.X; local E = X.E
local px = app.pixelColor
local RED, BLUE, GREEN, BASE = px.rgba(255,0,0), px.rgba(0,0,255), px.rgba(0,255,0), px.rgba(180,170,150)
local CW, CH = 900, 560
local S, spr
local function paint(save)
  local img = Image(CW,CH,ColorMode.RGB)
  if save then T.onPaint({context=UI.wrap(img.context)}); img:resize(CW*2, CH*2); img:saveAs(OUT.."/pl_"..save..".png")
  else P._flat = true; T.onPaint({context=img.context}); P._flat = nil end
end
local function check(c, m) if not c then error("FAIL: "..tostring(m)..(S and S.msg and (" ["..S.msg.."]") or ""), 2) end print("ok  "..tostring(m)) end
local function noErr(m) if S.msgError then error("FAIL: "..m..": "..tostring(S.msg), 2) end end
local function ev(x,y,extra) local e={x=x,y=y,button=MouseButton.LEFT}; for k,v in pairs(extra or {}) do e[k]=v end; return e end
local function key(code, extra) local e={code=code}; for k,v in pairs(extra or {}) do e[k]=v end; T.key(e); paint() end
local function fg(c) app.fgColor = Color{ r = c & 255, g = (c>>8)&255, b = (c>>16)&255, a = c>>24 } end
local function brush(n) P._brush = { type = BrushType.SQUARE, size = n }; S.brush = n end
local function at(p) local x, y = R.project(S.V, p); return 26 + x * S.ps, 22 + y * S.ps end
local function drag(a, b, extra) local x, y = at(a); local u, v = at(b)
  T.move(ev(x,y)); T.down(ev(x,y,extra)); T.move(ev((x+u)/2,(y+v)/2,extra)); T.move(ev(u,v,extra)); T.up(ev(u,v,extra)); paint() end
local function click(p, extra) drag(p, p, extra) end
local function model(kind, w, h, size)
  spr = X.newSprite(w or 64, h or 64); T.buildModel(spr, kind or "cube", size or 16, BASE)
  if not P.isOpen() then P.open() end
  S = P._state(); T.attach(spr, true); S.msg, S.msgError = nil, nil
  S.cam.yaw, S.cam.pitch, S.cam.ortho = 0.7, 0.5, true; S.grid = false
  T.setMode("object"); paint(); return spr
end
local function count(l, c, fr) local cel, n = l:cel(fr or 1), 0; if cel then for it in cel.image:pixels() do if it() == c then n = n + 1 end end end return n end
local function faceBy(nx,ny,nz,oi) for fi,f in ipairs(S.mesh.faces) do local n=M.faceNormal(S.mesh,f); if f.o==(oi or 1) and n[1]*nx+n[2]*ny+n[3]*nz>0.99 then return fi end end end
-- what the model shows on its faces = what Aseprite's canvas shows there
local function agree(m)
  paint(); noErr(m)
  local ref = Image(spr.width, spr.height, ColorMode.RGB); ref:drawSprite(spr, X.curFrame())
  local bad, n, hid = 0, 0, E.hiddenSet()
  for fi, f in ipairs(S.mesh.faces) do if f.uv and not hid[f.o] then
    for k in pairs(X.faceCells(fi)) do local x, y = k%65536, k//65536
      n = n + 1
      if (S.texByObj[f.o].pix[y*spr.width+x+1] or 0) ~= ref:getPixel(x,y) then bad = bad + 1 end end end end
  check(bad == 0 and n > 0, m .. ": model = canvas (" .. bad .. " of " .. n .. " differ)")
end
-- colors the model shows, by 3D place: { ["x,y,z"] = color } (independent of UVs)
local function looks(oi)
  if S.texDirty then E.refreshTexture() end
  local t = {}
  for _, f in ipairs(S.mesh.faces) do if (not oi or f.o == oi) and f.uv then
    local fr, tex = M.faceFrame(S.mesh, f), S.texByObj[f.o]
    local nn = M.faceNormal(S.mesh, f)
    M.faceTexels(f, function(x, y) local p = M.frameToWorld(fr, x+.5, y+.5)
      t[string.format("%.1f,%.1f,%.1f,%.0f%.0f%.0f", p[1]+1e-6, p[2]+1e-6, p[3]+1e-6, nn[1], nn[2], nn[3])] = tex.pix[y*spr.width+x+1] end)
  end end
  return t
end
local function sameLooks(a, b) local d, n = 0, 0 for k, v in pairs(a) do n = n + 1; if b[k] ~= v then d = d + 1 end end return d == 0 and n > 0, d.." of "..n.." differ" end
local function place(oi, x) local vs = M.objectVerts(S.mesh, {[oi]=true}); local mn, mx = M.bounds(S.mesh, vs); for vi in pairs(vs) do S.mesh.verts[vi][1] = S.mesh.verts[vi][1] + x - (mn[1]+mx[1])/2 end T.commit('move'); paint() end
local function names() local t = {} for _, l in ipairs(X.allLayers(spr)) do t[#t+1] = l.name end return table.concat(t, " ") end

---- the basics: add, paint, erase, pick, fill
model(); T.setMode("paint"); paint()
local base = spr.layers[1]
key("KeyN"); noErr("add")
local l1 = X.activePaintLayer(1)
check(#spr.layers == 2 and l1.name == "Paint 1" and app.layer == l1 and #X.paintLayersOf(1) == 1, "N adds a paint layer and selects it: " .. names())
local before = Image(base:cel(1).image)
brush(3); fg(RED); drag({ -4, 8, 8 }, { 4, 8, 8 })
check(count(l1, RED) > 20 and before:isEqual(base:cel(1).image), "the stroke is on the paint layer, the base is untouched")
agree("painted")
l1.opacity = 128; T.siteChange(); agree("opacity from the timeline")
S.paintTool = "draw"; fg(BLUE); drag({ -4, 5, 8 }, { 4, 12, 8 }); agree("painting on a see-through layer")
local cb = l1:cel(1); cb.opacity = 200; agree("cel opacity")
l1.blendMode = BlendMode.MULTIPLY; fg(GREEN); brush(4); drag({ 7.9, 4, 4 }, { 7.9, 12, -4 }); agree("multiply")
-- live colors during a stroke are the final ones, whatever the tool
for _, tool in ipairs({ "draw", "erase", "blur", "spray", "line", "rect", "ellipse" }) do
  S.paintTool = tool; S.mirror = tool == "draw" or tool == "rect"; brush(tool == "spray" and 5 or 2)
  local x, y = at({ -5, 4, 8 }); local u, v = at({ 5, 13, 8 })
  T.down(ev(x,y)); T.move(ev((x+u)/2+6,(y+v)/2)); T.move(ev(u,v))
  local live = { table.unpack(S.texByObj[1].pix) }
  T.up(ev(u,v)); S.texCache = nil; S.texDirty = true; E.refreshTexture()
  local d = 0 for i, p in ipairs(S.texByObj[1].pix) do if p ~= live[i] then d = d + 1 end end
  check(d == 0, tool .. ": live view = result (" .. d .. ")"); noErr(tool)
end
S.mirror = false
l1.blendMode = BlendMode.NORMAL; l1.opacity = 255; cb = l1:cel(1); cb.opacity = 255; T.siteChange(); paint()
-- Esc puts everything back
local shot = { table.unpack(S.texByObj[1].pix) }
S.paintTool = "draw"; do local x, y = at({ 0, 8, 8 }); T.down(ev(x,y)); T.move(ev(x+30,y)); T.key({ code = "Escape" }); T.up(ev(x,y)); paint() end
do local d = 0 for i, p in ipairs(S.texByObj[1].pix) do if p ~= shot[i] then d = d + 1 end end check(d == 0, "Esc during a stroke") end

-- pick takes the shown color, fill finds the shown area
model(); T.setMode("paint"); S.paintTool = "draw"
base = spr.layers[1]
brush(6); fg(RED); click({ 0, 8, 8 }); local nred = count(base, RED)
X.newPaintLayer(); l1 = X.activePaintLayer(1); paint()
S.paintTool = "fill"; fg(BLUE); click({ 0, 8, 8 })
check(count(l1, BLUE) == nred and count(base, RED) == nred, "fill on an empty layer fills the area painted below (" .. nred .. ")")
l1.opacity = 128; T.siteChange(); paint(); S.paintTool = "pick"; click({ 0, 8, 8 })
check(app.fgColor.red > 100 and app.fgColor.blue > 100, "pick takes the mixed color")
l1.opacity = 255; X.setPaintLayer(base); paint()
S.paintTool = "fill"; fg(GREEN); click({ 0, 8, 8 }); check(count(base, GREEN) == nred, "fill below a covering layer fills its own area")
check(S.msg and S.msg:find("covers it"), "told that it is covered")
X.setPaintLayer(l1); S.paintTool = "erase"; brush(20); drag({ -6, 8, 8 }, { 6, 8, 8 })
check(count(l1, BLUE) == 0 and count(base, GREEN) == nred, "eraser opens the paint below")
agree("erased")
-- one undo per stroke
app.command.Undo(); paint(); check(count(l1, BLUE) == nred, "one undo brings the stroke back"); agree("undo"); app.command.Redo(); agree("redo")

---- hidden / locked
l1.isVisible = false; X.pullLayers(); agree("hidden paint layer")
S.paintTool = "draw"; fg(RED); do local n = count(l1, RED); click({ 0, 8, 8 }); check(S.msgError and S.msg:find("hidden") and count(l1, RED) == n, "no paint on a hidden layer: " .. S.msg) end
S.msg, S.msgError = nil, nil; l1.isVisible = true; l1.isEditable = false; click({ 0, 8, 8 }); check(S.msgError and S.msg:find("locked"), "no paint on a locked one")
S.msg, S.msgError = nil, nil; l1.isEditable = true; paint()

---- layers made by hand in the timeline
model("cube", 96, 64); T.add("cube"); S.adjust = nil; place(2, 24); paint()
app.layer = spr.layers[1]; T.siteChange()
app.command.NewLayer { name = "by hand" }; T.siteChange(); paint(); noErr("NewLayer")
local lh = app.layer
check(lh.name == "by hand" and X.objectOfLayer(lh) == 1 and S.active == 1, "a new layer above the cube is its paint layer: " .. names())
T.setMode("paint"); S.paintTool = "draw"; brush(3); fg(RED); click({ 0, 8, 8 })
check(count(lh, RED) == 9 and lh.properties("pixel3d").over == S.mesh.objects[1].uid, "painting there tags it")
agree("by hand")
click({ 24, 8, 8 })
check(S.active == 2 and app.layer == spr.layers[3] and count(spr.layers[3], RED) == 9 and count(lh, RED) == 9, "painting the other object goes to its own layer")
click({ 0, 6, 8 }); check(app.layer == lh and count(lh, RED) > 9, "and back to the layer used last on the first")
app.layer = spr.layers[1]; T.siteChange(); click({ 5, 13, 8 }); check(count(spr.layers[1], RED) > 0, "the timeline's layer decides")
app.layer = lh; T.siteChange(); app.command.DuplicateLayer(); T.siteChange(); paint(); check(#X.paintLayersOf(1) == 2, "Duplicate Layer"); agree("duplicated layer")
app.layer = spr.layers[1]; app.command.DuplicateLayer(); T.siteChange(); paint(); check(#X.paintLayersOf(1) == 3 and #X.paintLayersOf(2) == 0, "duplicate of the object's own layer"); agree("duplicated base")
-- groups
local g = spr:newGroup(); g.name = "G"; for _, l in ipairs(X.layerStack(1)) do l.parent = g end
local loose = spr:newLayer(); loose.parent = g; loose.name = "in group"; loose.stackIndex = 1; T.siteChange(); paint()
check(X.objectOfLayer(loose) == 1 and #X.layerStack(1) == 5, "a plain layer in the object's group, also under it"); agree("grouped")
g.isVisible = false; X.pullLayers(); paint(); check(E.hiddenSet()[1] and not E.hiddenSet()[2], "hiding the group hides the object")
S.mode = "object"; S.objSel = { [2] = true }; T.hide(false); paint(); check(E.hiddenSet()[2], "hide"); T.hide(true); paint()
check(not E.hiddenSet()[1] and not E.hiddenSet()[2] and g.isVisible, "Unhide All opens the group"); agree("shown again")
local g2 = spr:newGroup(); g2.parent = g; g2.name = "sub"; local ls = spr:newLayer(); ls.parent = g2; ls.name = "deep"; T.siteChange(); paint()
check(X.objectOfLayer(ls) == 1, "a layer in a subgroup"); T.setMode("paint"); app.layer = ls; T.siteChange(); fg(GREEN); click({ -4, 4, 8 }); check(count(ls, GREEN) > 0, "takes paint")
g2.isVisible = false; X.pullLayers(); agree("subgroup hidden"); click({ -4, 8, 8 }); check(S.msgError, "no paint in a hidden group"); S.msg, S.msgError = nil, nil
g2.isVisible = true; ls:cel(1).zIndex = -3; T.siteChange(); S.texDirty = true; S.sceneDirty = true; agree("cel z-index")

---- UV changes carry every layer
local function layered(w, h, kind)
  model(kind, w, h); T.setMode("paint"); S.paintTool = "draw"; brush(3)
  fg(RED); drag({ -5, 12, 8 }, { 5, 12, 8 }); drag({ 8, 3, 5 }, { 8, 12, -5 })
  X.newPaintLayer(); fg(BLUE); drag({ -5, 8, 8 }, { 5, 14, 8 }); drag({ -4, 16, 4 }, { 4, 16, -4 })
  local m = X.addPaintLayer(1, "Tint", { blend = BlendMode.MULTIPLY, opacity = 180, top = true })
  fg(px.rgba(200, 180, 255)); brush(6); drag({ 8, 4, 0 }, { 8, 12, 4 }); drag({ 0, 5, 8 }, { 0, 14, 8 })
  T.setMode("object"); paint(); noErr("layered")
end
for _, how in ipairs({ "all", "fresh", "tight" }) do
  layered(80, 48); local was = looks(); T.unwrap(how); paint(); noErr(how)
  local ok, m = sameLooks(was, looks()); check(ok, "repack " .. how .. ": " .. m .. ", " .. spr.width .. "x" .. spr.height); agree(how)
end
layered(64, 48); do
  local was = looks(1); for _ = 1, 3 do T.add("sphere") end; S.adjust = nil; paint(); noErr("grow"); check(spr.width * spr.height > 64 * 48, "canvas grew to " .. spr.width .. "x" .. spr.height)
  local ok, m = sameLooks(was, looks(1)); check(ok, "growth: " .. m); agree("growth") end
-- UV editor: turn, flip and move all pieces
layered(128, 128); do
  T.setMode("uvedit"); X.uvKey("a"); for _, op in ipairs({ { "rot" }, { "flipx" }, { "move", 9, 7 }, { "flipy" } }) do X.uvApply(op[1], op[2], op[3]); noErr(op[1]) end
  T.setMode("object"); agree("UV editor")
  local n = 0 for _, l in ipairs(X.layerStack(1)) do if count(l, BLUE) > 0 then n = n + 1 end end check(n == 1, "layers stay apart")
end
-- per-frame cels
layered(64, 64); do
  X.newFrame(); paint(); local l = X.paintLayersOf(1)[1]; app.frame = spr.frames[2]; T.siteChange(); T.setMode("paint"); X.setPaintLayer(l); brush(2); fg(GREEN); click({ 0, 4, 8 })
  check(count(l, GREEN, 2) == 4 and count(l, GREEN, 1) == 0, "paint on frame 2 only"); agree("frame 2")
  T.setMode("object"); local w2 = looks(); app.frame = spr.frames[1]; T.siteChange(); paint(); local w1 = looks()
  T.unwrap("tight"); paint(); local ok, m = sameLooks(w1, looks()); check(ok, "frame 1 after repack: " .. m)
  app.frame = spr.frames[2]; T.siteChange(); paint(); ok, m = sameLooks(w2, looks()); check(ok, "frame 2 after repack: " .. m); agree("frames")
end
-- a face that is gone leaves nothing for new faces on the paint layers
layered(64, 64); do
  T.setMode("edit"); T.setSelMode("face"); S.sel.faces = { [faceBy(0,0,1)] = true }; T.delete(); T.unwrap("smart")
  T.add("plane"); S.adjust = nil; paint(); noErr("new faces")
  local n = 0; for fi, f in ipairs(S.mesh.faces) do if fi > 5 then for k in pairs(X.faceCells(fi)) do for _, l in ipairs(X.paintLayersOf(1)) do local im = X.celImage(l, spr.frames[1]); if im:getPixel(k%65536, k//65536)>>24 > 0 then n = n + 1 end end end end end
  check(n == 0, "new faces are clean on the paint layers"); agree("new faces")
end

---- objects: duplicate, separate, join, delete, copy and paste, rename
layered(96, 96); do
  local was = looks(1); S.objSel = { [1] = true }; S.active = 1; T.duplicate(); T.confirm(); paint(); noErr("duplicate")
  check(#X.paintLayersOf(2) == 2 and #spr.layers == 6, "duplicate copies the layers: " .. names())
  local a, b = X.paintLayersOf(1)[2], X.paintLayersOf(2)[2]; check(b.name == "Tint" and b.opacity == a.opacity and b.blendMode == a.blendMode, "with their look")
  local ok, m = sameLooks(was, looks(2)); check(ok, "duplicate: " .. m); agree("duplicate")
  app.command.Undo(); paint(); check(#spr.layers == 3, "one undo"); app.command.Redo(); paint(); agree("redo")
  -- join: move the copy aside first so that places differ
  place(2, 24); paint()
  X.paintLayersOf(2)[1].name = "Other"; T.siteChange(); paint()
  was = looks(); S.objSel = { [1] = true, [2] = true }; S.active = 1; T.join(); paint(); noErr("join")
  check(#S.mesh.objects == 1 and #X.paintLayersOf(1) == 3 and #spr.layers == 4, "join: same names go together, others come along: " .. names())
  ok, m = sameLooks(was, looks()); check(ok, "join: " .. m); agree("join")
  T.setMode("object"); T.separateLoose(); paint(); noErr("separate"); check(#S.mesh.objects == 2 and #X.paintLayersOf(2) >= 1, "separate: " .. names())
  ok, m = sameLooks(was, looks()); check(ok, "separate: " .. m); agree("separate")
  -- joined the other way round (target above the source)
  S.objSel = { [1] = true, [2] = true }; S.active = 2; T.join(); paint(); noErr("join 2"); ok, m = sameLooks(was, looks()); check(ok, "join into the upper: " .. m); agree("join 2")
  local n = #spr.layers; S.objSel = { [1] = true }; T.delete(); paint(); noErr("delete"); check(#spr.layers == 0 and #S.mesh.objects == 0, "delete takes all layers along")
  app.command.Undo(); paint(); check(#spr.layers == n, "undo brings them back"); agree("undelete")
end
layered(96, 96); do
  local was = looks(1); S.objSel = { [1] = true }; X.copyObjects(); X.pasteObjects(); paint(); noErr("paste")
  local ok, m = sameLooks(was, looks(2)); check(ok and #X.paintLayersOf(2) == 2, "paste: " .. m); agree("paste")
  local s2 = X.newSprite(64, 64); T.buildModel(s2, "empty", 16); spr = s2; T.attach(s2, true); X.pasteObjects(); paint(); noErr("paste over")
  ok, m = sameLooks(was, looks(1)); check(ok and #X.paintLayersOf(1) == 2, "into another model: " .. m .. " " .. names()); agree("other model")
end

---- merge, delete, opacity, eye
layered(64, 64); do
  T.setMode("paint"); X.newFrame(); app.frame = spr.frames[1]; T.siteChange(); paint()
  local was = looks(); X.setPaintLayer(X.paintLayersOf(1)[2]); X.mergePaintLayer(); paint(); noErr("merge")
  X.setPaintLayer(X.paintLayersOf(1)[1]); X.mergePaintLayer(); paint(); noErr("merge 2"); check(#spr.layers == 1, "merged: " .. names()); agree("merged")
  app.command.Undo(); app.command.Undo(); paint(); check(#spr.layers == 3, "two undos"); local ok = sameLooks(was, looks()); check(ok, "back")
  -- multiply straight into the opaque base is exact
  X.setPaintLayer(X.paintLayersOf(1)[1]); X.mergePaintLayer(); X.setPaintLayer(X.paintLayersOf(1)[1]); X.mergePaintLayer(); paint()
  local ok2, m2 = sameLooks(was, looks()); check(ok2, "merged from below, frame 1: " .. m2)
  app.frame = spr.frames[2]; T.siteChange(); paint(); ok2, m2 = sameLooks(was, looks()); check(ok2, "frame 2: " .. m2)
  X.mergePaintLayer(); check(S.msg:find("paint layer") and #spr.layers == 1, "nothing to merge: " .. S.msg); X.deletePaintLayer(); check(#spr.layers == 1, "the base can't be deleted here")
  X.newPaintLayer(); X.setLayerOpacity(128); check(X.activePaintLayer(1).opacity == 128, "opacity"); X.toggleLayerEye(X.activePaintLayer(1)); agree("eye")
  X.deletePaintLayer(); paint(); check(#spr.layers == 1 and app.layer == spr.layers[1], "deleted")
end

---- the object's own layer is thrown away in the timeline
layered(64, 64); spr:deleteLayer(spr.layers[1]); T.siteChange(); paint(); noErr("no base"); T.attach(spr, true); paint(); noErr("no base 2")
check(X.objLayer(1) and X.layerStack(1)[1] == X.objLayer(1) and #spr.layers == 3, "a new one goes under the paint layers: " .. names())
---- loose drawings stay when the object goes
model(); do local l = spr:newLayer(); l.name = "sketch"; spr:newCel(l, 1, Image(8, 8), Point(1, 1)); T.siteChange(); paint(); S.objSel = { [1] = true }; T.delete(); paint()
  check(#spr.layers == 1 and spr.layers[1].name == "sketch" and l.properties("pixel3d").over == 0, "an untagged drawing stays"); T.add("cube"); paint(); check(#X.paintLayersOf(1) == 0, "and is nobody's") end

---- exports and sprites
layered(64, 64); do
  T.setMode("object"); local tex = X.exportTexture(S.mesh, spr.frames[1]); local ref = Image(64,64,ColorMode.RGB); ref:drawSprite(spr, 1); check(tex:isEqual(ref), "export = canvas")
  local was = looks(); spr.layers[1].isVisible = false; X.pullLayers(); tex = X.exportTexture(S.mesh, spr.frames[1])
  local bad = 0 for fi in ipairs(S.mesh.faces) do for k in pairs(X.faceCells(fi)) do if tex:getPixel(k%65536,k//65536) ~= ref:getPixel(k%65536,k//65536) then bad = bad + 1 end end end
  check(bad == 0, "a hidden object still has its texture in the file"); spr.layers[1].isVisible = true; X.pullLayers()
  local _, by = X.texturesAt(spr.frames[1]); bad = 0; paint(); for i, v in ipairs(S.texByObj[1].pix) do if by[1].pix[i] ~= v then bad = bad + 1 end end check(bad == 0, "sprites use the same texture")
  for _, fmt in ipairs({ "OBJ (+ MTL + PNG)", "PLY (+ PNG)", "glTF (one file, texture inside)" }) do NEXT_DATA = { ok = true, path = OUT .. "/pl_export.obj", fmt = fmt, unit = 16 }; T.export(); noErr(fmt) end
  local f = Image { fromFile = OUT .. "/pl_export.png" }; check(f:isEqual(ref), "the PNG has all layers")
end

---- the panel: list, menu, status
prefs.pixelScale = 2; model("cube", 64, 64); T.add("sphere"); S.adjust = nil; place(2, 20); S.mesh.objects[2].name = "Ball"; T.commit("r")
S.objSel = {[1]=true}; S.active = 1; T.setMode("paint"); X.newPaintLayer(); X.addPaintLayer(1, "Shading", { blend = BlendMode.MULTIPLY, opacity = 153 }); X.addPaintLayer(1, "Scratches")
CW, CH = 640, 400; S.brush = 1; S.msg = nil; paint("list")
local rows = X.outRows(); check(#rows == 6 and rows[2].layer.name == "Scratches" and rows[5].base, "rows of the list")
local ox, oy = T.outlinerRect()
local function rowClick(i, dx, b) local e = ev(ox + (dx or 50), oy + (i - 1) * 16 + 8); if b then e.button = b end T.move(e); T.down(e); T.up(e); paint() end
rowClick(3); check(app.layer.name == "Shading" and X.activePaintLayer(1).name == "Shading", "a click picks the layer"); rowClick(3, 5); check(not app.layer.isVisible, "its eye"); paint("list2"); rowClick(3, 5); check(app.layer.isVisible, "and back")
rowClick(1, 114); check(#X.paintLayersOf(1) == 4, "+ adds one"); rowClick(4, 50, MouseButton.RIGHT); check(S.menu and S.menu.name == "layer", "right click"); paint("menu"); S.menu = nil
rowClick(7); check(S.active == 2 and #X.outRows() == 2, "another object")
rowClick(1); T.openMenu("layer", 100, 22); paint("menu2"); S.menu = nil
CW, CH = 380, 260; S.msg = nil; paint("small"); CW, CH = 640, 400
local found = 0; for _, c in ipairs(X.commands()) do if c.text == "Add Paint Layer" or c.text == "Merge Down" then found = found + 1 end end check(found == 2, "found by the search")
X.openHelp(); paint("help"); S.help = nil

---- speed: 5 layers, one mouse step
model("sphere", 256, 256, 60); T.setMode("paint"); S.cam.dist = 150; S.sceneDirty = true; for i = 1, 5 do X.newPaintLayer() end paint(); brush(12); S.paintTool = "draw"; fg(RED)
do local x, y = CW/2, CH/2; T.down(ev(x-40,y)); local t = os.clock(); for i = 1, 40 do T.move(ev(x-40+i*2,y+i%5)) end; t = (os.clock()-t)*1000/40; T.up(ev(x,y)); local t2 = os.clock(); paint(); t2 = (os.clock()-t2)*1000
  print(string.format("  5 layers 256x256: %.2f ms a mouse step, %.1f ms after the stroke", t, t2)); check(count(app.layer, RED) > 200 and t < 8, "painting on 5 layers is fluid") end
