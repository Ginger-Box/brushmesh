-- the first minute: a sprite becomes 3D, ready models, the New dialog, Shift+A
local SRC = app.params.src .. "/"
local OUT = app.params.out or "/tmp"
-- dialogs that remember their widgets, so a test can press them
local DLG, ONSHOW, ALERTS = nil, nil, {}
local function newDialog(o)
  local d = { data = {}, w = {}, order = {}, title = o and o.title }
  local meta = { __index = function(t, k)
    if k == "bounds" then return Rectangle(0, 0, 10, 10) end
    return function(self, a)
      if k == "show" then DLG = self; if ONSHOW and self.w.view and self.title ~= "Brushmesh" then local f = ONSHOW; ONSHOW = nil; f(self) end return self end
      if k == "close" then self.closed = true; return self end
      if k == "modify" then
        local w = self.w[a.id]; assert(w, "no widget " .. tostring(a.id))
        for q, v in pairs(a) do w[q] = v end
        if a.value ~= nil then self.data[a.id] = a.value elseif a.option then self.data[a.id] = a.option elseif a.text and w.kind == "number" then self.data[a.id] = tonumber(a.text) end
        return self
      end
      if type(a) == "table" and a.id then
        a.kind = k; self.w[a.id] = a; self.order[#self.order+1] = a.id
        if k == "check" then self.data[a.id] = a.selected == true elseif k == "slider" then self.data[a.id] = a.value
        elseif k == "combobox" then self.data[a.id] = a.option elseif k == "number" then self.data[a.id] = tonumber(a.text)
        elseif k == "color" then self.data[a.id] = a.color end
      end
      return self
    end
  end }
  return setmetatable(d, meta)
end
Dialog = newDialog
Timer = function() return { start = function() end, stop = function() end } end
local M, R = dofile(SRC .. "mesh.lua"), dofile(SRC .. "render.lua")
local P = dofile(SRC .. "panel.lua")
local prefs = {}
P.init(M, R, { preferences = prefs })
local UI = dofile(SRC .. "../tests/lib_ui.lua")
local C = dofile(SRC .. "../tests/lib_meshcheck.lua")(M)
local T = P._t(); local X = T.X
local S
local rgb = app.pixelColor.rgba
local function check(c, m) if not c then error("FAIL: " .. m, 2) end print("ok  " .. m) end
local CW, CH = 760, 440
local function paint(save)
  local img = Image(CW, CH, ColorMode.RGB)
  T.onPaint({ context = UI.wrap(img.context) })
  if save then img:resize(CW * 2, CH * 2); img:saveAs(OUT .. "/start_" .. save .. ".png")
    for _, p in ipairs(UI.problems(CW, CH)) do print("  " .. save .. " " .. p) end end
  if S and S.msg and S.msgError then error("panel error: " .. S.msg, 2) end
end
local function shot(d, name)
  local w = d.w.view
  local img = Image(w.width, w.height, ColorMode.RGB)
  w.onpaint { context = UI.wrap(img.context) }
  for _, p in ipairs(UI.problems(w.width, w.height)) do error("dialog text " .. p) end
  img:resize(w.width * 2, w.height * 2); img:saveAs(OUT .. "/start_" .. name .. ".png")
end
local function key(code, extra) local e = { code = code }; for k, v in pairs(extra or {}) do e[k] = v end; T.key(e); paint() end
local function choose(d, id, v) d.data[id] = v; local w = d.w[id]; (w.onchange or w.onclick or function() end)() end
local function closed(mesh, what) local ok, why = C.closed(mesh); check(ok and not C.problem(mesh, true), what .. " is watertight" .. (ok and "" or ": " .. why)) end

---------------------------------------------------------------- drawings
local pal = { ["."] = 0, k = rgb(34, 32, 52), y = rgb(251, 242, 54), r = rgb(172, 50, 50), b = rgb(99, 155, 255), w = rgb(255, 255, 255) }
local KEYPIC = { -- a hole, a diagonal touch, an odd size
  "..kkkk.......",
  ".kyyyyk......",
  "kyy..yyk.....",
  "ky....ykkkkkk",
  "ky....yyyyyyk",
  "kyy..yykkykyk",
  ".kyyyyk..k.k.",
  "..kkkk......k" }
local function draw(rows, mode, x0, y0, w, h)
  local s = Sprite(w or #rows[1], h or #rows, ColorMode.RGB)
  local img = Image(s.width, s.height, ColorMode.RGB)
  for y, r in ipairs(rows) do for x = 1, #r do local c = pal[r:sub(x, x)]; if c ~= 0 then img:drawPixel(x - 1 + (x0 or 0), y - 1 + (y0 or 0), c) end end end
  s.cels[1].image = img
  return s, img
end
local function bytesOf(s) local t = {} for _, c in ipairs(s.cels) do t[#t+1] = c.image.bytes .. c.position.x .. "," .. c.position.y end return table.concat(t, "|") .. #s.layers .. s.undoHistory.undoSteps end

local key1, keyImg = draw(KEYPIC, nil, 2, 3, 20, 16)
local before = bytesOf(key1)
local solids = 0
for _, r in ipairs(KEYPIC) do for ch in r:gmatch("[^.]") do solids = solids + 1 end end

-- what the flat front and back show, pixel by pixel, whatever the UVs are
local function looks(mesh, texel, z, sign)
  local out = {}
  for _, f in ipairs(mesh.faces) do
    local n = M.faceNormal(mesh, f)
    if n[3] * sign > 0.9 and (z == nil or math.abs(mesh.verts[f.v[1]][3] - z) < 0.01) then
      local fr = M.faceFrame(mesh, f)
      for _, r in ipairs(M.faceCover(f)) do for x = r.x, r.x + r.w - 1 do
        local p = M.frameToWorld(fr, x + 0.5, r.y + 0.5)
        out[math.floor(p[1]) .. "," .. math.floor(p[2])] = texel(x, r.y)
      end end
    end
  end
  return out
end
for _, shape in ipairs { "flat", "edges", "puffy" } do
  for _, depth in ipairs { 1, 2, 5, 8 } do
    local kit = X.pictureKit(X.readPicture(key1, 1), { take = "whole", depth = depth, shape = shape, back = "copy" }, 1)
    local ok, why = C.closed(kit.mesh)
    if not ok or C.problem(kit.mesh, true) then error("FAIL: " .. shape .. depth .. " " .. tostring(why) .. tostring(C.problem(kit.mesh, true))) end
    if shape == "flat" and C.volume(kit.mesh) ~= solids * depth then error("FAIL: volume") end
    local function tx(x, y) return kit.pix[y * kit.w + x + 1] end
    for _, sg in ipairs { 1, -1 } do
      local l = looks(kit.mesh, tx, nil, sg)
      local n = 0
      for y, r in ipairs(KEYPIC) do for x = 1, #r do
        local c = pal[r:sub(x, x)]
        local got = l[(x - 1 - 6) .. "," .. (#KEYPIC - y)]
        if (c ~= 0 or got) and got ~= c then error("FAIL: pixel " .. x .. "," .. y .. " " .. shape .. depth .. " side " .. sg) end
        if got then n = n + 1 end
      end end
      if n ~= solids then error("FAIL: count") end
    end
    -- walls: the color of the drawing's pixel behind them
    for _, f in ipairs(kit.mesh.faces) do
      local nn = M.faceNormal(kit.mesh, f)
      if math.abs(nn[3]) < 0.1 then
        local fr = M.faceFrame(kit.mesh, f)
        for _, r in ipairs(M.faceCover(f)) do for x = r.x, r.x + r.w - 1 do
          local p = M.frameToWorld(fr, x + 0.5, r.y + 0.5)
          local px, py = math.floor(p[1] - nn[1] * 0.5) + 6, #KEYPIC - 1 - math.floor(p[2] - nn[2] * 0.5)
          local want = pal[KEYPIC[py + 1]:sub(px + 1, px + 1)]
          if tx(x, r.y) ~= want then error("FAIL: wall color") end
        end end
      end
    end
  end
end
print("ok  front, back and walls show the drawing exactly, closed at every thickness and shape")

-- UVs: whole pixels, no two faces on the same spot
do
  local kit = X.pictureKit(X.readPicture(key1, 1), { take = "whole", depth = 5, shape = "edges", back = "copy" }, 1)
  local seen, clash = {}, false
  for _, f in ipairs(kit.mesh.faces) do
    if not M.uvFits(kit.mesh, f) or M.isForeignUV(f) then error("FAIL: not 1 px per unit") end
    for _, r in ipairs(M.faceCover(f)) do for x = r.x, r.x + r.w - 1 do local k = r.y * 4096 + x; if seen[k] or x >= kit.w or r.y >= kit.h then clash = true end; seen[k] = true end end
  end
  check(not clash, "every face has its own pixels at 1 px per unit")
  local share = X.pictureKit(X.readPicture(key1, 1), { take = "whole", depth = 5, shape = "flat", back = "share" }, 1)
  check(share.w * share.h <= kit.w * kit.h, "shared back needs no texture of its own")
end

---------------------------------------------------------------- the dialog
-- from the File menu, with the panel never opened yet
check(P._state() == nil, "the panel is closed")
ONSHOW = function(d) shot(d, "new_dialog_closed"); d.data.cancel = true end
P.newModelDialog(); app.sprite = key1
ONSHOW = function(d) shot(d, "sprite_dialog_closed"); d.data.ok = true end
P.spriteDialog()
check(P._state() ~= nil and P._state().sprite == app.sprite and app.sprite ~= key1 and bytesOf(key1) == before, "the File menu command opens the panel with the object")
app.sprite:close()
S = P._state()
app.sprite = key1; T.siteChange(); paint("empty")
ONSHOW = function(d)
  check(d.title == "Make 3D from a Sprite" and not d.w.take.visible and not d.w.sel.visible and not d.w.bg.visible, "only options that matter are shown")
  shot(d, "sprite_dialog")
  local v = d.w.view
  v.onmousedown { x = 100, y = 80 }; v.onmousemove { x = 140, y = 60 }; v.onmouseup {}; v.onwheel { deltaY = -1 }
  choose(d, "depth", 6); choose(d, "shape", d.w.shape.options[2]); shot(d, "sprite_dialog2")
  d.data.ok = true
end
P.spriteDialog(); paint("sprite")
local spr = app.sprite
check(spr ~= key1 and bytesOf(key1) == before and #key1.layers == 1, "the drawing is untouched, the model is a new sprite")
check(S.sprite == spr and S.mode == "paint" and #S.mesh.objects == 1 and #spr.layers == 1, "straight to Paint")
closed(S.mesh, "the object")
-- painting on it works, front and side; the pencil goes over the pixels
local vx, vy = T.outlinerRect and 26 or 26, 22
app.fgColor = Color { r = 255, g = 0, b = 200 }
local hits = 0; prefs.stepsDone = true; paint()
for x = 200, 560, 24 do for y = 80, 380, 24 do
  local e = { x = x, y = y, button = MouseButton.LEFT }
  T.down(e); T.up(e)
end end
paint()
local pinked = Image(spr.width, spr.height, ColorMode.RGB); pinked:drawSprite(spr, 1)
for it in pinked:pixels() do if it() == rgb(255, 0, 200) then hits = hits + 1 end end
check(hits > 5, "painting on the new object: " .. hits .. " pixels")
-- modelling on: edit mode, extrude, undo
key("Tab"); check(S.mode == "edit", "Edit Mode"); T.setSelMode("face")
local n0 = #S.mesh.faces
S.sel.faces = { [1] = true }; S.mouse = { x = 400, y = 200, lx = 374, ly = 178 }; key("KeyE"); key("Digit3"); key("Enter")
check(#S.mesh.faces > n0, "its faces extrude"); app.command.Undo(); T.siteChange(); paint(); check(#S.mesh.faces == n0, "undo")
T.unwrap("tight"); paint(); check(#S.mesh.faces == n0, "Pack Tight works on it")

---------------------------------------------------------------- layers, own thickness; into the open model
local lay = draw(KEYPIC, nil, 0, 0, 16, 12); lay.layers[1].name = "Body"
local l2 = lay:newLayer(); l2.name = "Badge"
local im = Image(16, 12, ColorMode.RGB); for y = 3, 5 do for x = 1, 3 do im:drawPixel(x, y, pal.r) end end; lay:newCel(l2, 1, im, Point(0, 0))
local l3 = lay:newLayer(); l3.name = "Secret"; lay:newCel(l3, 1, im, Point(6, 6)); l3.isVisible = false
app.sprite = lay
local steps = spr.undoHistory.undoSteps
local model, nobj = spr, 1
ONSHOW = function(d)
  check(d.w.take.visible and not d.w.d1.visible and d.w.into, "layers and the open model can be chosen")
  choose(d, "take", d.w.take.options[2])
  check(d.w.d1.visible and d.w.d2.visible and not d.w.d3.visible and d.data.d2 == d.data.d1 + 2, "a thickness per visible layer")
  choose(d, "depth", 4); check(d.data.d1 == 4 and d.data.d2 == 6, "the slider moves them together")
  choose(d, "d2", 2); choose(d, "z2", 3); shot(d, "layers_dialog")
  d.data.into = d.w.into.options[2]; d.data.ok = true
end
X.spriteDialog(); paint("added")
check(app.sprite == model and #S.mesh.objects == 3 and S.mode == "object", "two objects added to the open model")
check(S.mesh.objects[2].name == "Body" and S.mesh.objects[3].name == "Badge", "named after their layers")
local mn, mx = M.bounds(S.mesh, M.objectVerts(S.mesh, { [3] = true }))
check(mn[3] == 2 and mx[3] == 4, "own thickness 2, moved 3 to the front")
local a1 = select(2, M.bounds(S.mesh, M.objectVerts(S.mesh, { [1] = true }))); local b0 = M.bounds(S.mesh, M.objectVerts(S.mesh, { [2] = true }))
check(b0[1] > a1[1], "stands beside the first object")
local one = model.undoHistory.undoSteps - steps
local seen, clash = {}, false
for _, f in ipairs(S.mesh.faces) do for _, r in ipairs(M.faceCover(f)) do for x = r.x, r.x + r.w - 1 do
  local k = r.y * 4096 + x; if (seen[k] and seen[k] ~= f.o) or x >= model.width or r.y >= model.height then clash = true end; seen[k] = f.o end end end
check(not clash, "no object lies on another's pixels, all inside the canvas " .. model.width .. "x" .. model.height)
app.command.Undo(); T.siteChange(); paint()
check(#S.mesh.objects == 1 and #model.layers == 1, "one undo takes it all back (" .. one .. " step)")
check(one == 1, "one step"); app.command.Redo(); T.siteChange(); paint(); check(#S.mesh.objects == 3 and #model.layers == 3, "redo")

---------------------------------------------------------------- selection, background, indexed, faint, empty, tilemap
app.sprite = key1; key1.selection = Selection(Rectangle(2, 3, 7, 16))
local e = X.start.readEntry({ sprite = key1 })
local kit = X.pictureKit(e, { take = "whole", depth = 1, shape = "flat", back = "copy", sel = e.sel }, 1)
mn, mx = M.bounds(kit.mesh); check(mx[1] - mn[1] == 7, "only the selection"); key1.selection:deselect()
local bgs = Sprite(16, 16, ColorMode.RGB); local bi = Image(16, 16, ColorMode.RGB); bi:clear(pal.w)
for y = 4, 11 do for x = 4, 11 do bi:drawPixel(x, y, (x > 5 and x < 10 and y > 5 and y < 10) and pal.w or pal.k) end end; bgs.cels[1].image = bi
e = X.start.readEntry({ sprite = bgs })
kit = X.pictureKit(e, { take = "whole", depth = 2, noBg = true, shape = "flat", back = "copy" }, 1)
check(C.volume(kit.mesh) == 128, "a plain background is left out, the same color inside stays")
local pl = Palette(4); pl:setColor(0, Color { r = 0, g = 0, b = 0, a = 0 }); pl:setColor(1, Color(pal.k)); pl:setColor(2, Color(pal.w)); pl:setColor(3, Color(pal.r)); bgs:setPalette(pl)
app.sprite = bgs; app.command.ChangePixelFormat { ui = false, format = "indexed" }; check(bgs.colorMode == ColorMode.INDEXED, "converted")
e = X.start.readEntry({ sprite = bgs }); kit = X.pictureKit(e, { take = "layers", depth = 2, noBg = true }, 1)
check(kit and C.volume(kit.mesh) == 128 and kit.pix[1] == pal.k, "an indexed sprite reads the same")
local blank = Sprite(8, 8, ColorMode.RGB); check(X.pictureKit(X.readPicture(blank, 1), { take = "whole" }, 1) == nil, "an empty picture makes nothing")
check(not X.makeFromPicture(X.readPicture(blank, 1), { take = "whole" }), "and says so"); S.msg, S.msgError = nil, nil
local px = Sprite(1, 1, ColorMode.RGB); px.cels[1].image:drawPixel(0, 0, pal.r); kit = X.pictureKit(X.readPicture(px, 1), { take = "whole", depth = 1 }, 1)
check(#kit.mesh.faces == 6, "a single pixel is a cube")
-- blank back: the outline stays
kit = X.pictureKit(X.readPicture(key1, 1), { take = "whole", depth = 3, back = "blank" }, 1); closed(kit.mesh, "blank back")
-- 128 px is quick
do
  local W = 128; local p = {}
  for y = 0, W - 1 do for x = 0, W - 1 do local d = (x - 64) ^ 2 + (y - 64) ^ 2 + 700 * math.sin(x / 7) * math.cos(y / 9); p[#p+1] = d < 3000 and d > 300 and rgb(x * 2, y * 2, 90) or 0 end end
  local t = os.clock(); kit = X.pictureKit({ w = W, h = W, whole = p, layers = {}, title = "Big" }, { take = "whole", depth = 12, shape = "edges" }, 1)
  local big = X.kitSprite(kit); t = os.clock() - t
  check(t < 1, string.format("128 px, rounded: %d faces in %.2f s", #kit.mesh.faces, t)); big:close()
end

---------------------------------------------------------------- ready models
for _, m in ipairs(X.READY) do
  local k = X.readyKit(m.id, true)
  local ok, why = C.closed(k.mesh)
  if not ok or C.problem(k.mesh, true) then error("FAIL: " .. m.id .. " " .. tostring(why)) end
  for _, f in ipairs(k.mesh.faces) do
    if M.isForeignUV(f) then error("FAIL: uv " .. m.id) end
    for _, r in ipairs(M.faceCover(f)) do for x = r.x, r.x + r.w - 1 do
      if x < 0 or r.y < 0 or x >= k.w or r.y >= k.h or k.pix[r.y * k.w + x + 1] == 0 then error("FAIL: unpainted " .. m.id) end end end
  end
  local lo = M.bounds(k.mesh); if math.abs(lo[2]) > 0.01 then error("FAIL: " .. m.id .. " does not stand on the floor: " .. lo[2]) end
  for i, o in ipairs(k.mesh.objects) do if not o.pivot or (i > 1 and not o.parent) then error("FAIL: joints of " .. m.id) end end
end
print("ok  ready models: closed, whole pixels, painted, on the floor, with joints")

-- the gallery: a click on a picture makes it
local function card(d, id)   -- cards are 60 px apart
  local list = { "character", "animal", "tree", "house", "sword", "chest", "car", "potion" }
  for i, n in ipairs(list) do if n == id then return 2 + (i - 1) * 60 + 20, 40 end end
  return 2 + 20, 110
end
ONSHOW = function(d)
  shot(d, "new_dialog"); d.data.walk = true
  local x, y = card(d, "character"); d.w.view.onmousemove { x = x, y = y }; shot(d, "new_dialog_hover")
  d.w.view.onmouseup { x = x, y = y, button = MouseButton.LEFT }; check(d.closed, "one click closes the dialog")
end
P.newModelDialog(); paint("character")
spr = app.sprite
check(#S.mesh.objects == 7 and S.mode == "paint" and #spr.frames == 8 and spr.tags[1].name == "Walk", "Character with a walk, straight to Paint")
check(X.hasAnim() and S.mesh.objects[2].parent == S.mesh.objects[1].uid, "keys and parents")
-- a stroke on one frame is on all of them
app.frame = spr.frames[3]; T.siteChange(); paint()
app.fgColor = Color { r = 1, g = 200, b = 3 }
for y = 100, 380, 20 do T.down { x = 393, y = y, button = MouseButton.LEFT }; T.up { x = 393, y = y, button = MouseButton.LEFT } end
paint("character_f3")
for _, f in ipairs { 1, 8 } do
  local i = Image(spr.width, spr.height, ColorMode.RGB); i:drawSprite(spr, f); local n = 0
  for it in i:pixels() do if it() == rgb(1, 200, 3) then n = n + 1 end end
  check(n > 3, "paint from frame 3 shows on frame " .. f)
end
-- so do objects added later
T.setMode("object"); steps = spr.undoHistory.undoSteps; T.add("cube"); paint()
local cl = T.layerMap()[S.mesh.objects[8].uid]; check(#cl.cels == 8 and cl:cel(1).image.id == cl:cel(8).image.id and spr.undoHistory.undoSteps == steps + 1, "a new object shares its paint between frames too")
S.mouse = { x = 400, y = 200, lx = 374, ly = 178 }; T.duplicate(); paint(); if S.modal then key("KeyX"); key("Digit9"); key("Enter") end; cl = T.layerMap()[S.mesh.objects[9].uid]; check(cl:cel(1).image.id == cl:cel(8).image.id, "and its copy")
-- Enter on the dialog: the plain shape, in Object Mode as in Blender
prefs.startModel = nil
ONSHOW = function(d) d.data.ok = true; d.data.size = 8; d.data.tex = "32x32" end
P.newModelDialog(); paint("cube")
check(S.mode == "object" and #S.mesh.objects == 1 and app.sprite.width == 32 and #S.mesh.faces == 6, "Create = a cube in Object Mode")
ONSHOW = function(d) d.data.ok = true; d.data.size = 60; d.data.tex = "32x32" end
P.newModelDialog(); check(app.sprite.width > 32, "a big shape gets a bigger texture")

---------------------------------------------------------------- Shift+A
local cube = app.sprite
S.mouse = { x = 400, y = 200, lx = 374, ly = 178 }
key("KeyA", { shiftKey = true }); paint("shift_a")
check(S.menu and S.menu.name == "add" and S.menu.sel == 1 and S.menu.items[1].text == "Cube" and #S.mesh.objects == 1, "Shift+A opens the menu at the mouse, Cube first")
key("Enter"); check(#S.mesh.objects == 2 and not S.menu, "Enter adds it")
key("KeyA", { shiftKey = true }); key("ArrowDown"); key("ArrowDown"); key("ArrowDown"); key("Enter")
check(S.mesh.objects[3].name == "Sphere", "arrows pick the sphere")
key("KeyA", { shiftKey = true }); check(S.menu.items[1].text == "Sphere", "used last: on top"); key("Enter"); check(#S.mesh.objects == 4, "again at once")
key("KeyA", { shiftKey = true }); key("Escape"); check(not S.menu and #S.mesh.objects == 4, "Esc closes it")
T.setMode("edit"); key("KeyA", { shiftKey = true }); check(S.menu.items[1].text:find("into"), "in Edit Mode: into the object"); key("Enter")
check(#S.mesh.objects == 4, "no new object"); prefs.lastShape = nil
-- Add > Ready Models into an open model
T.setMode("object"); steps = cube.undoHistory.undoSteps
for _, it in ipairs(T.menuItems("ready")) do if it.text == "Chest" then it.action() end end
paint("chest_added")
check(#S.mesh.objects == 7 and #cube.layers == 7 and cube.undoHistory.undoSteps == steps + 1, "Chest added in one step")
local lid = S.mesh.objects[6]; check(lid.name == "Lid" and lid.parent == S.mesh.objects[5].uid and lid.pivot[2] == 10 and lid.pivot[1] ~= 0, "the lid keeps its joint")
-- G moves the whole chest
local lidX = M.bounds(S.mesh, M.objectVerts(S.mesh, { [6] = true }))[1]
key("KeyG"); key("KeyX"); key("Digit5"); key("Enter")
local shown = X.displayMesh(); check(math.abs(M.bounds(shown, M.objectVerts(shown, { [6] = true }))[1] - lidX - 5) < 0.01, "G moves it with its parts")
app.command.Undo(); T.siteChange(); app.command.Undo(); T.siteChange(); paint(); check(#S.mesh.objects == 4, "undo")
-- found by the search
local found = {}; for _, c in ipairs(X.commands()) do found[c.text] = c.tip or true end
for _, n in ipairs { "Make 3D from a Sprite...", "New 3D Model...", "Character", "Potion", "From a Sprite..." } do check(found[n] and found[n] ~= true, "search finds " .. n) end
check(X.findMatches(X.commands(), "extrude drawing")[1].c.text:find("Sprite"), "search: extrude drawing")
-- the empty page
local e1 = Sprite(16, 16, ColorMode.RGB); T.siteChange(); paint("empty_blank")
check(X.emptyRows()[1][1]:find("New 3D Model"), "a blank sprite: New 3D Model first")
app.sprite = key1; T.siteChange(); check(X.emptyRows()[1][1]:find("Make 3D from This"), "a drawing: Make 3D first")
for _, s in ipairs { { 380, 260 }, { 200, 160 } } do CW, CH = s[1], s[2]; paint("empty_" .. s[1]) end
