-- pixel selection on the model: tools, mask, sync with the sprite, moving,
-- clipboard, undo
local L = dofile(app.params.src .. "/../tests/lib_paint.lua")
local X, M, T, check = L.X, L.M, L.T, L.check
local px = app.pixelColor
local RED, BLUE, GREEN, BASE = L.RED, L.BLUE, L.GREEN, L.BASE
local SH, AL, CT = { shiftKey = true }, { altKey = true }, { ctrlKey = true }
L.open(); local S, spr = L.S, L.spr
local front, right, top, back = L.face(0,0,1), L.face(1,0,0), L.face(0,1,0), L.face(0,0,-1)
local off = { screen = { 60, 500 } }
local function tool(t) S.paintTool = t end

-- rectangle
tool("selrect")
local n0 = L.steps()
L.drag({ -3.5, 4.5, 8 }, { 4.5, 11.5, 8 })
check(L.selCount() == 72 and L.selOn(front) == 72, "rectangle 9x8: " .. L.selCount())
check(L.steps() == n0 + 1, "one undo step")
app.undo(); L.paint(); check(L.selCount() == 0 and not X.selCells(), "undo takes it back"); app.redo(); L.paint()
check(L.selCount() == 72 and X.selCells(), "redo")
L.drag({ 6.5, 1.5, 8 }, { 7.5, 2.5, 8 }, SH); check(L.selCount() == 76, "Shift adds")
L.drag({ -3.5, 4.5, 8 }, { 4.5, 4.5, 8 }, AL); check(L.selCount() == 67, "Alt takes away: " .. L.selCount())
L.drag({ -7.5, 11.5, 8 }, { 7.5, 11.5, 8 }, { shiftKey = true, altKey = true }); check(L.selCount() == 9, "Shift+Alt = what is in both")
L.click({ -7.5, 1.5, 8 }); check(L.selCount() == 0, "click outside selects nothing")
L.drag({ 4.5, 6.5, 8 }, { 8, 9.5, 4.5 }); check(L.selOn(front) == 16 and L.selOn(right) == 16, "over the edge " .. L.selOn(front) .. "+" .. L.selOn(right))
L.key("Escape"); check(L.selCount() == 0, "Esc = none")
L.drag({ screen = { 60, 40 } }, { screen = { 700, 540 } }); check(L.selCount() == 3 * 256, "box from beside the model takes what you see: " .. L.selCount())
L.key("KeyI", CT); check(L.selCount() == 3 * 256 and L.selOn(front) == 0 and L.selOn(back) == 256, "invert")
L.key("KeyA"); check(L.selCount() == 0, "A: none"); L.key("KeyA"); check(L.selCount() == 6 * 256, "A: all"); L.key("KeyA")

-- the mask, both ways
L.fg(RED); L.brush(8)
spr.selection = Selection(M.uvRect(S.mesh.faces[front]) and (function() local x, y = L.texel(front, { 0.5, 8.5, 8 }); return Rectangle(x, y, 2, 2) end)())
L.paint(); check(X.selCells(), "a selection made on the canvas arrives on the model")
tool("draw"); L.click({ 0.5, 8.5, 8 }); check(L.count(RED) == 4, "the brush stays inside: " .. L.count(RED))
S.msg = nil; L.brush(1); L.click({ -6.5, 2.5, 8 }); check(L.count(RED) == 4 and S.msg and S.msg:find("selected pixels"), "outside nothing happens, and it says why")
tool("fill"); L.fg(BLUE); L.click({ 0.5, 8.5, 8 }); check(L.count(BLUE) == 4 and L.count(RED) == 0, "fill"); tool("erase"); L.brush(8); L.click({ 0.5, 8.5, 8 }); check(L.count(0) == 64*64 - 6*256 + 4, "eraser"); app.undo(); app.undo(); app.undo(); L.paint()
L.key("Escape")
tool("rect"); L.brush(1); L.fg(RED); spr.selection = Selection(Rectangle(0, 0, 1, 1)); L.paint(); L.drag({ -3.5, 4.5, 8 }, { 4.5, 11.5, 8 }); check(L.count(RED) == 0 or L.count(RED) == 1, "shapes stay inside"); L.key("Escape")

-- brush select, lasso
tool("selbrush"); L.brush(3); L.click({ 0.5, 8.5, 8 }); check(L.selCount() == 9, "brush select"); L.drag({ 0.5, 8.5, 8 }, { 4.5, 8.5, 8 }); check(L.selCount() == 21, "adds: " .. L.selCount())
L.click({ 0.5, 8.5, 8 }, AL); check(L.selCount() == 12, "Alt takes away"); L.click(off); check(L.selCount() == 0, "click beside the model = none")
tool("lasso"); do
  local c = { { -4, 4, 8 }, { 4, 4, 8 }, { 4, 12, 8 }, { -4, 12, 8 } }
  L.down(c[1]); for i = 2, 4 do for k = 1, 8 do local a, b = c[i-1], c[i]; L.move({ a[1] + (b[1]-a[1])*k/8, a[2] + (b[2]-a[2])*k/8, 8 }) end end; L.up(c[4])
  check(L.selCount() == 64 and L.selOn(front) == 64, "lasso 8x8: " .. L.selCount())
end
L.down({ -7, 1, 8 }); L.move({ 7, 1, 8 }); L.move({ 7, 7, 8 }); L.key("Escape"); L.up({ 7, 7, 8 }); check(L.selCount() == 64, "Esc drops the lasso, the selection stays")
L.key("Escape")

-- wand
tool("line"); L.brush(1); L.drag({ 0.5, 8.5, 8 }, { 8, 8.5, 0.5 }); local red = L.count(RED); check(red == 16, "a line around the edge " .. red)
tool("draw"); L.click({ -5.5, 2.5, 8 })
tool("wand"); L.click({ 2.5, 8.5, 8 }); check(L.selCount() == 16 and L.selOn(right) == 8, "wand goes over the edge: " .. L.selCount())
L.click({ 2.5, 8.5, 8 }); check(L.selCount() == 17, "again = everywhere on the object"); L.click({ 2.5, 8.5, 8 }); check(L.selCount() == 17, "a third time changes nothing")
L.click({ -5.5, 12.5, 8 }); check(L.selCount() == 6 * 256 - 17, "the rest: " .. L.selCount())
L.click({ 2.5, 8.5, 8 }, SH); check(L.selCount() == 6 * 256 - 1, "Shift adds"); L.click(off); check(L.selCount() == 0, "none")

-- faces: a face, the flat side, the object
T.setMode("edit"); T.setSelMode("face"); S.sel.faces = { [front] = true }; X.opSubdivide(); T.setMode("paint"); L.paint()
tool("selface"); L.click({ 2.5, 12.5, 8 }); local one = L.selCount(); L.click({ 2.5, 12.5, 8 }); local side = L.selCount(); L.click({ 2.5, 12.5, 8 })
check(one == 64 and side == 256 and L.selCount() == 6 * 256, "face, flat side, object: " .. one .. " " .. side .. " " .. L.selCount())
S.sel.faces = {}; for fi in pairs(X.flatPatch(right)) do S.sel.faces[fi] = true end; X.selectEditFaces(); check(L.selCount() == 256 and L.selOn(right) == 256, "pixels of Edit Mode's faces"); S.sel.faces = {}

-- moving
L.open(); S, spr = L.S, L.spr
front, right, top = L.face(0,0,1), L.face(1,0,0), L.face(0,1,0)
tool("draw"); L.fg(RED); L.click({ 0.5, 8.5, 8 }); L.fg(BLUE); L.click({ 1.5, 8.5, 8 }); L.fg(GREEN); L.click({ 0.5, 9.5, 8 })
L.fg(px.rgba(10,10,10)); L.click({ 4.5, 8.5, 8 }); local DARK = px.rgba(10,10,10)
local clean = L.bytes()
tool("selrect"); L.drag({ 0.5, 8.5, 8 }, { 1.5, 9.5, 8 }); check(L.selCount() == 4, "2x2")
n0 = L.steps()
L.drag({ 0.5, 8.5, 8 }, { 4.5, 8.5, 8 })
check(L.steps() == n0 + 1, "a move is one undo step: " .. L.steps() - n0)
check(L.colorAt(front, { 4.5, 8.5, 8 }) == RED and L.colorAt(front, { 5.5, 8.5, 8 }) == BLUE and L.colorAt(front, { 4.5, 9.5, 8 }) == GREEN and L.colorAt(front, { 0.5, 8.5, 8 }) == 0, "moved")
check(L.selCount() == 4 and X.selCells()[(function() local x, y = L.texel(front, { 5.5, 9.5, 8 }); return y * 65536 + x end)()], "the selection goes along")
L.drag({ 4.5, 8.5, 8 }, { 4.5, 12.5, 8 }); check(L.colorAt(front, { 4.5, 8.5, 8 }) == DARK and L.colorAt(front, { 4.5, 12.5, 8 }) == RED, "moving on gives back what was covered")
L.drag({ 4.5, 12.5, 8 }, { 0.5, 8.5, 8 }); check(L.bytes() == clean, "back home: nothing changed")
app.undo(); L.paint(); app.undo(); L.paint(); app.undo(); L.paint(); check(L.bytes() == clean and L.selCount() == 4, "three undos")
L.key("ArrowRight"); L.key("ArrowUp"); check(L.colorAt(front, { 1.5, 9.5, 8 }) == RED, "arrows"); L.key("ArrowLeft"); L.key("ArrowDown"); check(L.bytes() == clean, "and back")
for i = 1, 4 do X.turnPixels("cw"); L.paint() end; check(L.bytes() == clean, "four turns")
X.turnPixels("h"); L.paint(); check(L.colorAt(front, { 1.5, 8.5, 8 }) == RED and L.colorAt(front, { 0.5, 8.5, 8 }) == BLUE and L.colorAt(front, { 1.5, 9.5, 8 }) == GREEN, "flip left-right"); X.turnPixels("h"); L.paint(); check(L.bytes() == clean, "twice = as before")
X.turnPixels("cw"); L.paint(); check(L.colorAt(front, { 0.5, 9.5, 8 }) == RED and L.colorAt(front, { 0.5, 8.5, 8 }) == BLUE and L.colorAt(front, { 1.5, 9.5, 8 }) == GREEN, "a turn goes clockwise"); X.turnPixels("ccw"); L.paint()
-- to another side, upright, and over the edge
L.drag({ 0.5, 8.5, 8 }, { 8, 8.5, 2.5 }); check(L.colorAt(right, { 8, 8.5, 2.5 }) == RED and L.colorAt(right, { 8, 8.5, 1.5 }) == BLUE and L.colorAt(right, { 8, 9.5, 2.5 }) == GREEN, "upright on the next side")
app.undo(); L.paint(); L.drag({ 0.5, 8.5, 8 }, { 7.5, 8.5, 8 }); check(L.colorAt(front, { 7.5, 8.5, 8 }) == RED and L.colorAt(right, { 8, 8.5, 7.5 }) == BLUE, "lies over the edge")
app.undo(); L.paint(); L.drag({ 0.5, 8.5, 8 }, { 0.5, 16, 0.5 }); check(L.colorAt(top, { 0.5, 16, 0.5 }) == RED and L.colorAt(top, { 1.5, 16, 0.5 }) == BLUE and L.colorAt(top, { 0.5, 16, -0.5 }) == GREEN, "on top"); app.undo(); L.paint()
L.down({ 0.5, 8.5, 8 }); L.move({ 5.5, 5.5, 8 }); L.key("Escape"); L.up({ 5.5, 5.5, 8 }); check(L.bytes() == clean and not S.float, "Esc drops the move")
n0 = L.steps(); L.down({ 0.5, 8.5, 8 }); L.move({ 5.5, 5.5, 8 }); L.move({ 0.5, 8.5, 8 }); L.up({ 0.5, 8.5, 8 }); check(L.steps() == n0 and L.selCount() == 4, "put back where it was: no undo step")
L.down({ 0.5, 8.5, 8 }); L.move({ 5.5, 8.5, 8 }); L.key("KeyH"); L.up({ 5.5, 8.5, 8 }); check(L.inFace(front, RED) == 1 and L.inFace(front, BLUE) == 1 and L.bytes() ~= clean, "H flips while dragging"); app.undo(); L.paint()
tool("movepix"); L.drag({ 0.5, 8.5, 8 }, { 0.5, 3.5, 8 }, AL); check(L.colorAt(front, { 0.5, 3.5, 8 }) == RED and L.colorAt(front, { 0.5, 8.5, 8 }) == RED, "Alt+drag copies")
L.drag({ 0.5, 3.5, 8 }, { 4.5, 3.5, 8 }); check(L.colorAt(front, { 0.5, 3.5, 8 }) == BASE and L.colorAt(front, { 4.5, 3.5, 8 }) == RED, "the copy moves on without a trace"); app.undo(); app.undo(); L.paint()

-- clipboard
n0 = L.steps()
L.key("KeyC", CT); check(L.clipImg.width == 2 and L.clipImg:getPixel(0, 1) == RED and L.clipImg:getPixel(0, 0) == GREEN and L.steps() == n0, "copy")
L.key("KeyV", CT); check(S.float and S.paintTool == "movepix", "paste is in the hand"); L.hover({ 8, 4.5, 4.5 }); check(L.bytes() == clean, "hovering changes nothing")
L.key("KeyR"); L.click({ 8, 4.5, 4.5 }); check(not S.float and L.steps() == n0 + 1 and L.inFace(right, RED) == 1 and L.inFace(right, BLUE) == 1, "a click puts it down, one step"); check(L.selOn(right) == 4, "pasted pixels are selected")
app.undo(); L.paint(); L.key("KeyX", CT); check(L.count(RED) == 0 and L.inFace(front, 0) == 4, "cut")
L.key("KeyV", CT); L.click({ 8, 4.5, 4.5 }, SH); L.click({ 8, 10.5, 4.5 }, SH); check(S.float and L.inFace(right, RED) == 2, "Shift+click stamps on"); L.key("Escape"); check(not S.float, "Esc ends")
app.undo(); app.undo(); app.undo(); L.paint(); check(L.bytes() == clean, "undone")
-- from another sprite, with colors of a palette, wrapped around the corner
do local im = Image(6, 6, ColorMode.INDEXED); im:clear(0); for i = 0, 5 do im:drawPixel(i, 2, 3) end; L.clipImg = im
  spr.palettes[1]:setColor(3, L.color(GREEN)); L.key("Escape"); L.key("KeyV", CT); L.click({ 7.5, 8.5, 8 }); check(L.inFace(front, GREEN) >= 3 and L.inFace(right, GREEN) >= 2, "an indexed picture wraps around: " .. L.inFace(front, GREEN) .. "+" .. L.inFace(right, GREEN)); app.undo(); L.paint() end
L.clipImg = nil; L.key("KeyV", CT); check(not S.float, "empty clipboard"); L.clipImg = Image(3, 3); L.key("KeyV", CT); check(not S.float, "transparent clipboard")
L.clipImg = Image(200, 200); L.clipImg:clear(Color{ r=1, g=2, b=3 }); L.key("KeyV", CT); L.hover({ 0.5, 8.5, 8 }); L.click({ 0.5, 8.5, 8 }); check(L.count(px.rgba(1,2,3)) == 3 * 256, "a huge picture covers what you see "..L.count(px.rgba(1,2,3)).." "..tostring(S.float)); app.undo(); L.paint()
L.key("Escape"); L.key("KeyV", CT); T.setMode("object"); L.paint(); check(not S.float, "another mode lets go"); T.setMode("paint"); L.paint()
L.key("Escape"); L.key("Delete"); check(L.bytes() == clean, "Delete without a selection does nothing")
tool("selrect"); L.drag({ -7.5, 1.5, 8 }, { -6.5, 2.5, 8 }); L.fg(RED); local r0 = L.count(RED); L.key("KeyF"); check(L.count(RED) == r0 + 4, "F fills"); L.key("Delete"); check(L.count(RED) == r0 and L.inFace(front, 0) == 4, "Del clears"); app.undo(); app.undo(); L.paint()

-- a texture piece that lies turned, mirrored, twice as fine; rest upright
local function reUV(fi, fn) local f = S.mesh.faces[fi]; for _, uv in ipairs(f.uv) do uv[1], uv[2] = fn(uv[1], uv[2]) end; T.commit("uv"); L.paint() end
local r = M.uvRect(S.mesh.faces[right])
reUV(right, function(u, v) return r.x + (v - r.y), r.y + (u - r.x) end)     -- turned and mirrored
X.setPixelSel(nil); L.paint(); tool("selrect"); L.drag({ 0.5, 8.5, 8 }, { 1.5, 9.5, 8 }); L.drag({ 0.5, 8.5, 8 }, { 8, 8.5, 2.5 })
check(L.colorAt(right, { 8, 8.5, 2.5 }) == RED and L.colorAt(right, { 8, 8.5, 1.5 }) == BLUE and L.colorAt(right, { 8, 9.5, 2.5 }) == GREEN, "upright on a turned piece")
L.drag({ 8, 8.5, 2.5 }, { 7.5, 8.5, 8 }); check(L.colorAt(front, { 7.5, 8.5, 8 }) == RED and L.colorAt(right, { 8, 8.5, 7.5 }) == BLUE, "and over its edge")
app.undo(); L.paint(); app.undo(); L.paint()

-- mirror: both sides move; a selection of both halves moves as one
S.mirror = true; X.setPixelSel(nil); tool("draw"); L.brush(1); L.fg(RED); L.click({ 5.5, 2.5, 8 }); tool("selrect"); L.drag({ 5.5, 2.5, 8 }, { 6.5, 2.5, 8 }); L.drag({ 5.5, 2.5, 8 }, { 3.5, 2.5, 8 })
check(L.colorAt(front, { 3.5, 2.5, 8 }) == RED and L.colorAt(front, { -3.5, 2.5, 8 }) == RED and L.colorAt(front, { -5.5, 2.5, 8 }) == 0, "mirrored move")
X.setPixelSel(nil); L.drag({ -7.5, 2.5, 8 }, { 7.5, 2.5, 8 }); L.key("ArrowUp"); check(L.colorAt(front, { 3.5, 3.5, 8 }) == RED and L.colorAt(front, { -3.5, 3.5, 8 }) == RED, "both halves selected"); S.mirror = false
X.setPixelSel(nil)

-- two objects: the active layer follows, Aseprite's commands hit the selection
T.setMode("object"); T.add("cube"); X.dropEdits(); S.adjust = nil; do local vs = {} for _, f in ipairs(S.mesh.faces) do if f.o == 2 then for _, v in ipairs(f.v) do vs[v] = true end end end for v in pairs(vs) do S.mesh.verts[v][1] = S.mesh.verts[v][1] + 4 end end; T.commit("m"); T.frame(); S.active = 1; T.setMode("paint"); L.paint()
local f2 = L.face(0,0,1,2); tool("selface"); L.click({ 24, 8.5, 8 }); check(L.selOn(f2) == 256 and S.active == 2 and app.layer == X.objLayer(2), "the other object's layer is active")
local b1, b2 = L.bytes(1), L.bytes(2); X.runOnSelection("HueSaturation", { ui = false, hue = 90, channels = FilterChannels.RGB }); L.paint()
check(L.bytes(1) == b1 and L.bytes(2) ~= b2 and L.colorAt(L.face(1,0,0,2), { 32, 8.5, 0 }) == BASE, "Hue / Saturation changes only the selected pixels")
L.click({ 0.5, 8.5, 8 }, SH); b1, b2 = L.bytes(1), L.bytes(2); X.runOnSelection("HueSaturation", { ui = false, hue = 90, channels = FilterChannels.RGB }); L.paint(); check(L.bytes(1) ~= b1 and L.bytes(2) ~= b2, "on both objects")

-- locked and hidden layers
local safeKey = X.E.safe(T.key)
X.objLayer(2).isEditable = false; L.fg(RED); b1, b2 = L.bytes(1), L.bytes(2)
safeKey({ code = "KeyF" }); check(S.msgError and S.msg:find("locked") and L.bytes(1) == b1 and L.bytes(2) == b2 and not S.stroke, "a locked layer: nothing half done, says why"); S.msgError = false
X.setPixelSel(nil); L.click({ 24, 8.5, 8 }); safeKey({ code = "KeyC", ctrlKey = true }); check(not S.msgError and L.clipImg.width == 16, "copying from a locked layer works"); safeKey({ code = "KeyX", ctrlKey = true }); check(S.msgError and L.bytes(2) == b2, "cutting does not"); S.msgError = false; S.msg = nil
X.objLayer(2).isEditable = true; X.objLayer(2).isVisible = false; X.pullLayers(); L.key("Escape"); L.key("KeyA"); check(L.selOn(f2) == 0, "hidden objects are left out"); L.key("KeyA")

-- a posed frame of an animation, a canvas that is not square
L.open(96, 48); S, spr = L.S, L.spr; front = L.face(0,0,1)
T.setMode("object"); S.objSel = { [1] = true }; X.insertKey(); spr:newFrame(1); app.frame = spr.frames[2]; T.siteChange()
do local d = X.animData(); X.setKey(d.objs[tostring(S.mesh.objects[1].uid)], 2, { t = { 10, 0, 0 }, q = { 1, 0, 0, 0 }, s = { 1, 1, 1 } }); X.commitWithAnim("k", d) end
T.setMode("paint"); S.texDirty = true; S.sceneDirty = true; L.paint()
tool("selrect"); L.drag({ 6.5, 4.5, 8 }, { 13.5, 11.5, 8 }); check(L.selCount() == 64 and L.selOn(front) == 64, "rectangle on the posed model: " .. L.selCount())
do local a = { screen = { 40, 60 } }; L.key("Escape"); L.drag(a, { screen = { 760, 520 } }); check(L.selCount() == 768, "box on the posed model " .. L.selCount()) end
L.key("Escape"); L.fg(RED); tool("draw"); L.click({ 10.5, 8.5, 8 }); tool("wand"); L.click({ 10.5, 8.5, 8 }); L.key("ArrowRight"); check(L.count(RED) == 1, "moves on this frame")
local im1 = X.celImage(X.objLayer(1), 1); local any = false; for it in im1:pixels() do if it() == RED then any = true end end; check(not any, "the other frame stays")
X.copyPixels(); X.pastePixels(); L.hover({ 10.5, 4.5, 8 }); app.frame = spr.frames[1]; T.siteChange(); L.paint(); check(not S.float, "another frame lets go")

-- triangles, tiny faces, a round shape: nothing breaks, moves keep every pixel
for _, sh in ipairs({ "sphere", "cone", "cylinder" }) do
  L.open(128, 128, sh, 16); S, spr = L.S, L.spr; S.cam.dist = 40; S.sceneDirty = true; L.paint()
  tool("wand"); L.click({ screen = { 440, 300 } }); check(L.selCount() > 100, sh .. ": wand " .. L.selCount())
  tool("selrect"); L.key("Escape"); L.drag({ screen = { 430, 270 } }, { screen = { 480, 320 } }); local n = L.selCount(); check(n > 4, sh .. ": rectangle " .. n)
  L.fg(RED); L.key("KeyF"); local r1 = L.count(RED); check(r1 == n, "filled " .. r1); L.drag({ screen = { 440, 290 } }, { screen = { 500, 330 } }); L.paint()
  local r2 = L.count(RED); check(r2 >= n * 0.8, sh .. ": moved " .. r1 .. " -> " .. r2); app.undo(); L.paint(); check(L.count(RED) == r1, "undo")
end
