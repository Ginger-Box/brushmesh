KEEP = nil   -- the image being drawn on: made on the spot, it can be freed in use, and Aseprite crashes on Windows
-- tries to break the panel: odd sprites, undo at bad moments, tab switches in
-- the middle of an edit, errors half way. After each case the model in memory
-- must agree with the sprite.
local SRC = app.params.src .. "/"
local OUT = app.params.out or "/tmp"
NEXT_DATA = nil
ON_SHOW = nil
local FakeDlg = {}
FakeDlg.__index = function(t,k)
  if k=="data" then return rawget(t,"_data") end
  if k=="bounds" then return Rectangle(0,0,10,10) end
  if k=="show" then return function(self, o) if not (o and o.wait == false) and ON_SHOW then local f = ON_SHOW; ON_SHOW = nil; f() end return self end end
  return function(self, a) return self end
end
FakeDlg.__newindex = function(t,k,v) rawset(t,"_set_"..k, v) end
local handlers
Dialog = function(o) local d = NEXT_DATA or {}; NEXT_DATA = nil
  local dlg = setmetatable({_data=d}, FakeDlg)
  rawset(dlg, "canvas", function(self, c) if c.id == "view" then handlers = c end return self end)
  return dlg end
local timers = {}
Timer = function(o) local t = { interval=o.interval, ontick=o.ontick, isRunning=false }
  t.start=function(s) s.isRunning=true end; t.stop=function(s) s.isRunning=false end
  timers[#timers+1]=t; return t end
local M = dofile(SRC.."mesh.lua"); local R = dofile(SRC.."render.lua")
local P = dofile(SRC.."panel.lua"); local prefs = {}; P.init(M,R,{preferences=prefs})
P._flat = true
local T = P._t()
local X = T.X
local BASE = app.pixelColor.rgba(180,170,150)
local RED = app.pixelColor.rgba(255,0,0)
local S
local bad = 0
local function check(c, m) if not c then error(m, 2) end end
local function case(name, fn)
  local ok, err = pcall(fn)
  if ok then print("ok  " .. name) else bad = bad + 1; print("FAIL " .. name .. ": " .. tostring(err):gsub("^.-/tests/", "")) end
  while app.sprite do app.sprite:close() end
  if P.isOpen() then T.siteChange() end
end
local function paint(save)
  local img = Image(900,560,ColorMode.RGB)
  handlers.onpaint({context=img.context})
  if save then img:saveAs(OUT.."/"..save) end
  return img
end
local function ev(x,y,btn,extra) local e={x=x,y=y,button=btn or MouseButton.LEFT}; for k,v in pairs(extra or {}) do e[k]=v end; return e end
local function key(code, extra)
  local e={code=code, stopPropagation=function(s) s.stopped=true end}
  for k,v in pairs(extra or {}) do e[k]=v end
  handlers.onkeydown(e)
  -- like Aseprite: keys the panel lets through reach the app's own shortcuts
  if not e.stopped and code=="KeyZ" and e.ctrlKey then app.command.Undo() end
  paint(); return e
end
local function flat(m) -- a comparable text of a model
  local t = {}
  for _, v in ipairs(m.verts) do t[#t+1] = string.format("%.3f,%.3f,%.3f", v[1], v[2], v[3]) end
  for _, f in ipairs(m.faces) do
    local uv = {}
    for _, q in ipairs(f.uv or {}) do uv[#uv+1] = string.format("%.3f,%.3f", q[1], q[2]) end
    t[#t+1] = table.concat(f.v, " ") .. "@" .. f.o .. ":" .. table.concat(uv, " ")
  end
  for _, o in ipairs(m.objects) do t[#t+1] = o.uid .. "=" .. o.name end
  return table.concat(t, "\n")
end
-- what the panel holds = what the sprite holds, and nothing is half done
local function agree(what)
  what = what or ""
  check(S.sprite == app.sprite, what .. " wrong sprite attached")
  check(flat(S.mesh) == flat(M.deserialize(S.sprite.properties("pixel3d").mesh)), what .. " model in memory differs from the sprite")
  check(S.rev == (S.sprite.properties("pixel3d").rev or 0), what .. " rev differs")
  check(not S.busy, what .. " busy stuck")
  check(not S.modal and not S.slide and not S.stroke, what .. " an edit is still running")
  check(not S.afterCommit, what .. " a stale after-commit step is waiting")
  for vi in pairs(S.sel.verts) do check(S.mesh.verts[vi], what .. " stale vertex selection") end
  for fi in pairs(S.sel.faces) do check(S.mesh.faces[fi], what .. " stale face selection") end
  for fi in pairs(S.uvSel or {}) do check(S.mesh.faces[fi], what .. " stale UV selection") end
  check(not S.active or S.mesh.objects[S.active], what .. " stale active object")
end
local function model(shape, w, h, mode)
  local spr = Sprite(w or 64, h or w or 64, mode or ColorMode.RGB)
  T.buildModel(spr, shape or "cube", 16, BASE)
  if not P.isOpen() then P.open() end
  S = P._state()
  T.attach(spr, true); S.mode = "object"; S.objSel = { [1] = true }; S.active = 1
  S.autoKey = false; S.mirror = false; S.msg, S.msgError = nil, nil
  paint()
  return spr
end
local function layerPix(l, fr) local i = Image(l.sprite.width, l.sprite.height); local c = l:cel(fr or 1); if c then i:drawImage(c.image, c.position) end return i end
local function count(img, col) local n = 0; for p in img:pixels() do if p() == col then n = n + 1 end end return n end
local function edgeMid() -- screen position of a cuttable edge
  for y = 60, 500, 6 do for x = 60, 860, 6 do
    if T.pickEdge(x-26, y-22, 3) then return x, y end
  end end
end
local function startSlide()
  T.setMode("edit"); paint(); T.armLoopCut(); local x, y = edgeMid(); check(x, "no edge on screen")
  handlers.onmousedown(ev(x, y)); check(S.slide, "no slide: " .. tostring(S.msg)); return x, y
end
local function moveModal(dx)
  handlers.onmousemove(ev(400, 300)); key("KeyG"); check(S.modal, "no modal")
  handlers.onmousemove(ev(400 + (dx or 60), 300))
end

---------------------------------------------------------------- undo
case("undo key during a move cancels only the move", function()
  model(); T.add("cube"); paint(); local steps = app.sprite.undoHistory.undoSteps
  moveModal(); key("KeyZ", {ctrlKey=true})
  check(#S.mesh.objects == 2 and app.sprite.undoHistory.undoSteps == steps, "the previous step was undone")
  agree()
end)
case("Edit > Undo during a duplicate leaves nothing behind", function()
  model(); T.add("cube"); paint(); S.objSel = {[2]=true}; S.active = 2
  key("KeyD", {shiftKey=true}); check(S.modal, "no modal")
  app.command.Undo(); paint(); agree()
  T.add("cube"); paint(); check(not S.msgError, S.msg); agree()
end)
case("undo during a loop cut slide", function()
  model(); T.add("cube"); paint()
  local x, y = startSlide()
  app.command.Undo(); paint(); agree("after undo")
  handlers.onmousemove(ev(x + 30, y)); handlers.onmousedown(ev(x + 30, y)); handlers.onmouseup(ev(x+30, y)); paint()
  check(#S.mesh.objects == 1, "the undone object came back"); agree("after click")
end)
case("keys during a slide do nothing else", function()
  model(); T.add("cube"); paint(); local steps = app.sprite.undoHistory.undoSteps
  local x, y = startSlide()
  S.sel.mode = "edge"
  for _, k in ipairs{"KeyX", "KeyG", "Tab", "KeyM", "KeyU"} do key(k); check(S.slide and not S.modal and S.mode == "edit", k .. " got through") end
  check(app.sprite.undoHistory.undoSteps == steps, "something was committed")
  key("KeyZ", {ctrlKey=true}); check(not S.slide, "Ctrl+Z ends the slide"); agree()
  check(#S.mesh.objects == 2 and app.sprite.undoHistory.undoSteps == steps, "Ctrl+Z undid something else")
end)
case("undo in the UV editor keeps the selection valid", function()
  model("cube", 128); T.add("sphere"); S.active = 2; T.setMode("uvedit"); paint(); key("KeyA"); paint()
  check(next(S.uvSel), "nothing selected")
  app.command.Undo(); paint(); agree(); key("ArrowRight"); check(not S.msgError, S.msg); agree()
end)
case("undo of canvas growth, keys and layer deletion", function()
  local spr = model("cube", 64); local w, h, before = spr.width, spr.height, flat(S.mesh)
  for i = 1, 4 do T.add("cube", {w=30,h=30,d=30}); paint() end
  check(spr.width > w or spr.height > h, "did not grow"); agree("grown")
  local full = flat(S.mesh)
  S.objSel = {[1]=true,[3]=true}; T.delete(); paint(); agree("deleted"); check(#spr.layers == 3, "layers")
  app.command.Undo(); paint(); agree("undelete"); check(flat(S.mesh) == full and #spr.layers == 5, "undelete")
  for i = 1, 4 do app.command.Undo(); paint(); agree("undo " .. i) end
  check(spr.width == w and spr.height == h and flat(S.mesh) == before, "back to the start")
  for i = 1, 4 do app.command.Redo(); paint(); agree("redo " .. i) end
  check(flat(S.mesh) == full, "redo")
end)
case("adjusting a shape never undoes something else", function()
  local spr = model("cube", 128); T.add("cube"); paint(); check(S.adjust, "no adjust box")
  local l = T.layerMap()[S.mesh.objects[1].uid]
  app.transaction("draw", function() local i = layerPix(l); i:drawPixel(0, 0, RED); l:cel(1).image = i; l:cel(1).position = Point(0,0) end)
  T.adjust("w", 4); paint()
  check(layerPix(l):getPixel(0,0) == RED, "the painted pixel is gone"); agree()
  check(#S.mesh.objects == 2, "objects " .. #S.mesh.objects)
end)
case("adjust box does not act on another sprite", function()
  local a = model("cube", 128); T.add("cube"); paint(); local adj = S.adjust; check(adj, "no adjust")
  local b = model("cube", 128); T.add("sphere"); paint(); S.adjust = adj; adj.rev = S.rev
  local f = flat(S.mesh)
  app.sprite = a; T.siteChange(); app.sprite = b; T.siteChange(); paint()
  T.adjust("w", 4); check(flat(S.mesh) == f, "the other model changed"); agree()
end)

---------------------------------------------------------------- tabs, closing
case("switching tabs during a slide does not mix models", function()
  local a = model(); T.add("cube"); T.add("cube"); paint()
  local b = model(); local fb = flat(S.mesh)
  app.sprite = a; T.siteChange(); paint()
  local x, y = startSlide()
  app.sprite = b; T.siteChange(); paint()
  handlers.onmousemove(ev(x + 30, y)); handlers.onmousedown(ev(x + 30, y)); handlers.onmouseup(ev(x + 30, y)); paint()
  check(flat(M.deserialize(b.properties("pixel3d").mesh)) == fb, "model A was written into sprite B"); agree()
end)
case("switching tabs during a duplicate", function()
  local a = model(); T.add("cube"); paint(); local b = model()
  app.sprite = a; T.siteChange(); paint(); S.objSel = {[1]=true}; key("KeyD", {shiftKey=true}); check(S.modal, "modal")
  app.sprite = b; T.siteChange(); paint(); agree("b")
  T.add("cube"); paint(); check(not S.msgError, S.msg); agree("b2")
  app.sprite = a; T.siteChange(); paint(); agree("a"); check(#S.mesh.objects == 2, "a changed")
end)
case("closing the sprite during a move, slide, stroke and playback", function()
  for _, what in ipairs{"move", "slide", "stroke", "play"} do
    local spr = model()
    if what == "move" then moveModal()
    elseif what == "slide" then startSlide()
    elseif what == "stroke" then T.setMode("paint"); paint(); handlers.onmousedown(ev(450, 300)); check(S.stroke, "no stroke")
    else spr:newFrame(1); T.siteChange(); S.mode = "object"; X.togglePlay(); check(S.playTimer, "no timer") end
    local pt = S.playTimer
    spr:close(); T.siteChange(); paint()
    if pt then pt.ontick(); check(not pt.isRunning and not S.playTimer, "playback still runs") end
    handlers.onmousemove(ev(420, 310)); handlers.onmouseup(ev(420, 310)); key("KeyG"); key("Tab"); key("KeyX"); paint()
    check(not S.msgError, what .. ": " .. tostring(S.msg)); check(not S.modal and not S.slide and not S.stroke, what .. " still running")
  end
end)
case("open and close many times leaves no timers or listeners", function()
  local spr = model(); P.close(); for _, t in ipairs(timers) do check(not t.isRunning, "a timer still runs") end
  for i = 1, 20 do P.open(); S = P._state(); paint(); P.close() end
  for _, t in ipairs(timers) do check(not t.isRunning, "a timer still runs") end
  -- events after closing are ignored
  handlers.onmousemove(ev(10,10)); handlers.onpaint({context=(function() KEEP=Image(10,10); return KEEP.context end)()}); for _, t in ipairs(timers) do t.ontick() end
  P.open(); S = P._state(); agree()
end)

---------------------------------------------------------------- errors half way
case("an error in the middle of a commit restores the model", function()
  local spr = model(); local f, rev = flat(S.mesh), S.rev
  local old = X.fillNewFaces; X.fillNewFaces = function() error("boom") end
  T.setMode("object"); key("KeyA", {shiftKey=true}); key("Enter"); X.fillNewFaces = old
  check(S.msgError, "no message"); agree(); check(flat(S.mesh) == f and #spr.layers == 1, "changed")
  key("KeyA", {shiftKey=true}); key("Enter"); check(#S.mesh.objects == 2, "does not work afterwards"); agree("after")
end)
case("an error during an animated move restores the model", function()
  local spr = model(); spr:newFrame(1); app.frame = spr.frames[1]; T.siteChange(); S.autoKey = true
  local f = flat(S.mesh); moveModal()
  local old = X.finishAnimModal; X.finishAnimModal = function() error("boom") end
  handlers.onmousedown(ev(460, 300)); X.finishAnimModal = old; paint()
  agree(); check(flat(S.mesh) == f, "the posed copy stayed")
end)
case("a paint error does not repaint forever", function()
  model(); local old = X.drawAdjust; X.drawAdjust = function() error("boom") end
  local n = 0; rawset(S.dlg, "repaint", function() n = n + 1; end)
  paint(); X.drawAdjust = old; rawset(S.dlg, "repaint", nil)
  check(n == 0, "onpaint asks for another paint after an error"); paint(); agree()
end)
case("commit while another tab is active", function()
  -- (the moment before Aseprite tells the panel about the switch)
  local a = model(); local f = flat(S.mesh); app.events:off(S.siteListener)
  local b = Sprite(16,16); check(S.sprite == a, "still on a")
  handlers.onkeydown{code="KeyA", shiftKey=true, stopPropagation=function() end}; handlers.onkeydown{code="Enter", stopPropagation=function() end}
  check(S.msgError, "no message"); app.sprite = a; paint(); agree(); check(flat(S.mesh) == f, "changed")
  P.close(); P.open(); S = P._state()
end)

---------------------------------------------------------------- hidden, locked, deleted layers
case("duplicate of a hidden object", function()
  local spr = model(); spr.layers[1].isVisible = false; S.objSel = {[1]=true}; S.active = 1
  key("KeyD", {shiftKey=true}); if S.modal then key("Escape") end; agree(); check(#S.mesh.objects == 1, "ghost copy")
end)
case("layers deleted, renamed, reordered, merged in the timeline", function()
  local spr = model(); T.add("cube"); T.add("cube"); paint()
  spr:deleteLayer(T.layerMap()[S.mesh.objects[2].uid]); T.siteChange(); paint(); agree("deleted")
  T.setMode("paint"); paint(); T.setMode("object")
  S.objSel = {[2]=true}; S.active = 2; moveModal(); handlers.onmousedown(ev(460,300)); paint(); check(not S.msgError, S.msg); agree("moved")
  key("KeyD", {shiftKey=true}); if S.modal then T.confirm() end; paint(); check(not S.msgError, S.msg); agree("dup")
  spr.layers[1].stackIndex = #spr.layers; T.siteChange(); paint()
  spr.layers[1].name = "Renamed"; T.siteChange(); X.pullLayers(); paint()
  local oi = X.objectOfLayer(spr.layers[1]); check(oi and S.mesh.objects[oi].name == "Renamed", "name")
  spr:flatten(); T.siteChange(); paint(); check(not S.msgError, S.msg)
  T.add("cube"); paint(); check(not S.msgError, S.msg); agree("flattened")
  while #spr.layers > 0 do spr:deleteLayer(spr.layers[1]) end; T.siteChange(); paint(); check(not S.msgError, S.msg)
  T.add("cube"); paint(); check(not S.msgError, S.msg); agree("no layers")
end)
case("a layer renamed while the panel is closed keeps its name", function()
  local spr = model(); P.close(); spr.layers[1].name = "Hat"; P.open(); S = P._state(); paint()
  check(S.mesh.objects[1].name == "Hat", "the panel shows " .. S.mesh.objects[1].name)
  T.add("cube"); paint(); check(spr.layers[1].name == "Hat", "renamed back to " .. spr.layers[1].name); agree()
end)
case("undo of an added frame", function() -- used to crash Aseprite (Image:resize with a dead frame)
  local spr = model(); spr:newFrame(1); T.siteChange(); paint(); app.command.Undo(); paint(); T.siteChange(); paint()
  check(not S.msgError, S.msg); check(app.frame.frameNumber == 1, "frame " .. app.frame.frameNumber); agree()
end)
case("painting on a locked layer", function()
  local spr = model(); spr.layers[1].isEditable = false; T.setMode("paint"); paint(); app.fgColor = Color(RED)
  local before = count(layerPix(spr.layers[1]), RED)
  handlers.onmousedown(ev(450, 300)); handlers.onmouseup(ev(450,300)); paint(); agree()
  check(S.msgError and S.msg:find("locked"), "no message"); check(count(layerPix(spr.layers[1]), RED) == before, "painted")
  S.msgError = nil
end)
case("groups", function()
  local spr = model(); T.add("cube"); paint(); local g = spr:newGroup(); g.name = "G"
  for _, l in ipairs{spr.layers[1], spr.layers[2]} do l.parent = g end
  T.siteChange(); paint(); check(X.objLayer(1) and X.objLayer(2), "layers lost in the group")
  T.add("cube"); paint(); agree(); S.objSel = {[1]=true}; T.delete(); paint(); agree("deleted"); check(#g.layers == 1, "layer in group")
end)

---------------------------------------------------------------- color modes, tilemaps, backgrounds
for _, md in ipairs{ {"indexed", ColorMode.INDEXED, "indexed"}, {"grayscale", ColorMode.GRAY, "gray"} } do
  case("model whose sprite became " .. md[1], function()
    local spr = model("cube", 128)
    app.command.ChangePixelFormat { ui = false, format = md[3] }
    check(spr.colorMode == md[2], "not converted"); T.siteChange(); paint()
    local function sane() for _, c in ipairs(spr.cels) do check(c.image.colorMode == md[2], "an image of the wrong color mode was put into the sprite") end end
    key("KeyA", {shiftKey=true}); key("Enter"); sane(); agree("add"); check(S.msg:find("RGB"), "no hint: " .. tostring(S.msg)); S.msg, S.msgError = nil, nil
    S.objSel = {[1]=true}; S.active = 1; moveModal(); handlers.onmousedown(ev(460,300)); paint(); sane(); agree("move")
    check(not S.msgError, "a plain move must work: " .. tostring(S.msg))
    T.setMode("paint"); paint(); handlers.onmousedown(ev(450,300)); handlers.onmouseup(ev(450,300)); paint(); sane(); agree("paint")
    pcall(X.opFillEmpty); sane(); S.mode = "object"
    S.objSel = {[1]=true}; key("KeyD", {shiftKey=true}); if S.modal then key("Enter") end; sane(); agree("dup")
    pcall(T.unwrap, "tight"); paint(); sane()
  end)
end
case("tilemap layers are never written to", function()
  local spr = Sprite(64, 64); app.command.NewLayer { tilemap = true }
  local tl = app.layer; check(tl.isTilemap, "no tilemap")
  spr:deleteLayer(spr.layers[1])
  T.buildModel(spr, "cube", 16, nil); T.attach(spr, true); S.mode = "object"; paint()
  T.add("cube"); paint(); check(not S.msgError, S.msg)
  check(not X.layerUid(tl), "the tilemap was taken as an object's layer")
  for _, c in ipairs(spr.cels) do if c.layer.isTilemap then check(c.image.colorMode == ColorMode.TILEMAP, "RGB image in a tilemap") end end
  agree()
end)
case("a background layer as the texture", function()
  local spr = Sprite(64, 64); app.command.BackgroundFromLayer()
  T.buildModel(spr, "cube", 16, nil); T.attach(spr, true); S.mode = "object"; paint()
  for i = 1, 3 do T.add("cube", {w=30,h=30,d=30}); paint() end
  check(not S.msgError, S.msg); agree(); S.objSel = {[1]=true}; T.delete(); paint(); check(not S.msgError, S.msg); agree("deleted")
end)

---------------------------------------------------------------- cels and frames
case("repacking keeps the painting on linked cels", function()
  local spr = model("cube", 128); local l = spr.layers[1]
  app.transaction("p", function() local i = layerPix(l)
    for _, f in ipairs(S.mesh.faces) do local r = M.uvRect(f); i:drawPixel(r.x + 2, r.y + 3, RED) end
    l:cel(1).image = i; l:cel(1).position = Point(0,0) end)
  spr:newFrame(1); app.range.layers = {l}; app.range.frames = {1,2}; app.command.LinkCels()
  check(l:cel(1).image.id == l:cel(2).image.id, "not linked"); T.siteChange(); paint()
  -- shift everything by hand so the repack has to move it
  S.uvSel = {}; S.mode = "uvedit"; paint(); key("KeyA"); local r = X.uvSelRect(S.uvSel); X.uvApply("move", 128 - r.x - r.w, 3); paint()
  check(not S.msgError, S.msg); check(count(layerPix(l, 1), RED) == 6, "move: " .. count(layerPix(l,1), RED) .. " of 6 pixels left")
  T.unwrap("all"); paint(); check(count(layerPix(l, 1), RED) == 6, "repack: " .. count(layerPix(l,1), RED) .. " of 6 pixels left")
  agree()
end)
case("copying and separating on linked cels", function()
  local spr = model("cube", 128); local l = spr.layers[1]
  app.transaction("p", function() local i = layerPix(l)
    for _, f in ipairs(S.mesh.faces) do local r = M.uvRect(f); i:drawPixel(r.x + 2, r.y + 3, RED) end
    l:cel(1).image = i; l:cel(1).position = Point(0,0) end)
  spr:newFrame(1); app.range.layers = {l}; app.range.frames = {1,2}; app.command.LinkCels(); T.siteChange(); paint()
  T.setMode("edit"); T.setSelMode("face"); S.sel.faces = {[1]=true,[3]=true}; T.separate(); paint(); check(not S.msgError, S.msg)
  local n = 0; for _, x in ipairs(spr.layers) do n = n + count(layerPix(x, 2), RED) end
  check(n == 6, n .. " of 6 pixels left"); agree()
end)
case("cels with an offset and opacity", function()
  local spr = model("cube", 64); local l = spr.layers[1]; local c = l:cel(1); local before = count(layerPix(l), BASE)
  local cut = Image(c.image, Rectangle(0,0,40,40)); c.image = cut; c.opacity = 100
  T.siteChange(); T.add("cube"); paint(); agree(); check(l:cel(1).opacity == 100, "opacity lost")
end)
case("frames deleted under keys, playback and a running edit", function()
  local spr = model(); for i = 1, 4 do spr:newFrame(1) end
  app.frame = spr.frames[5]; T.siteChange(); S.objSel = {[1]=true}; key("KeyI"); app.frame = spr.frames[3]; T.siteChange(); key("KeyI")
  X.togglePlay(); local pt = S.playTimer
  spr:deleteFrame(5); spr:deleteFrame(4); T.siteChange(); pt.ontick(); pt.ontick(); paint(); check(not S.msgError, S.msg)
  while #spr.frames > 1 do spr:deleteFrame(#spr.frames); T.siteChange(); if S.playTimer then S.playTimer.ontick() end; paint() end
  X.togglePlay(); if S.playTimer then X.togglePlay() end
  check(not S.msgError, S.msg)
  T.scene = nil; local res, err = T.bake { views = X.BAKE_VIEWS[1], scale = 1, pitch = 30, anim = "All frames", trim = true }
  check(res, err); agree()
end)
case("the frame changes while an animated object is moved", function()
  local spr = model(); for i = 1, 3 do spr:newFrame(1) end
  app.frame = spr.frames[1]; T.siteChange(); S.objSel = {[1]=true}; key("KeyI")
  moveModal(); app.frame = spr.frames[3]; T.siteChange(); paint(); handlers.onmousedown(ev(460,300)); paint(); agree()
  local keys = X.animData().objs[tostring(S.mesh.objects[1].uid)]
  check(#keys == 1 and keys[1].f == 1, "the key landed on another frame than the one that was edited")
end)
case("canvas cropped and resized by the user", function()
  local spr = model("cube", 64); T.add("cube"); paint()
  spr:crop(0, 0, 30, 30); T.siteChange(); paint(); check(not S.msgError, S.msg); T.add("cube"); paint(); check(not S.msgError, S.msg); agree("crop")
  T.setMode("paint"); paint(); handlers.onmousedown(ev(450,300)); handlers.onmousemove(ev(470,320))
  spr:crop(0, 0, 20, 20); handlers.onmousemove(ev(480,330)); handlers.onmouseup(ev(480,330)); paint(); agree("crop in a stroke")
  T.siteChange(); T.setMode("uvedit"); paint(); T.setMode("object"); spr:resize(7, 5); T.siteChange(); paint(); check(not S.msgError, S.msg)
  T.unwrap("smart"); paint(); check(not S.msgError, S.msg); agree("resize")
end)
case("a tiny sprite turned into a model", function()
  local spr = Sprite(8, 8); if not P.isOpen() then P.open() end; S = P._state(); T.siteChange()
  local size = 16
  if T.buildModel(spr, "cube", size, nil) == false then
    assert(spr.properties("pixel3d").mesh == nil, "a cube that does not fit leaves the sprite alone")
    repeat size = size // 2 until size < 1 or T.buildModel(spr, "cube", size, nil)
  end
  T.attach(spr, true)
  paint(); check(S.mesh, "not a model"); check(not S.msgError, S.msg); agree()
  T.setMode("uvedit"); paint(); T.setMode("paint"); paint(); handlers.onmousedown(ev(450,300)); handlers.onmouseup(ev(450,300)); check(not S.msgError, S.msg)
  S.mode = "object"; moveModal(); handlers.onmousedown(ev(460,300)); paint(); check(not S.msgError, S.msg); agree("moved")
  local un = 0; for _, f in ipairs(S.mesh.faces) do if not f.uv then un = un + 1 end end
  check(un == 0, un .. " faces have no place on the texture")
end)

---------------------------------------------------------------- files
case("save, close, reopen", function()
  local spr = model("sphere", 128); T.add("cube"); spr:newFrame(1); app.frame = spr.frames[2]; T.siteChange()
  S.objSel = {[2]=true}; S.active = 2; key("KeyI"); app.frame = spr.frames[1]; T.siteChange(); key("KeyI"); moveModal(); handlers.onmousedown(ev(460,300)); paint()
  local f, a = flat(S.mesh), X.animData(); local file = OUT .. "/round.aseprite"
  spr:saveAs(file); spr:close(); T.siteChange(); paint()
  local o = app.open(file); T.siteChange(); paint(); agree()
  check(flat(S.mesh) == f, "the model changed"); check(X.objLayer(1) and X.objLayer(2), "layers lost")
  local b = X.animData(); local uid = tostring(S.mesh.objects[2].uid)
  check(#b.objs[uid] == 2 and math.abs(b.objs[uid][1].t[1] - a.objs[uid][1].t[1]) < 1e-6, "keys changed")
  check(not o.isModified, "opening it marked the file as changed"); T.add("cube"); paint(); agree("edit after")
end)
case("corrupted and missing properties", function()
  local cases = { false, 5, "x", {}, {verts=3, faces={}}, {verts={1,2}, faces={{3,0,1,2,9}}}, {verts={"a","b","c"}, faces={{3,0,1,1,1,1}}},
    {verts={0,0,0,1,0,0,0,1,0}, faces={5, "x", {}, {3}, {3,1,1,2,3}, {3,0,1,2,3,99}, {3,0,1,2,3,-1}, {3,0,1,2,3}}, objects={{}, 7}, hidden=4, uids="q", nextUid="z"} }
  for i, m in ipairs(cases) do
    local spr = Sprite(32,32); app.transaction("c", function() local p = spr.properties("pixel3d"); p.mesh = m; p.rev = 1
      p.anim = ({ 5, {objs=3}, {objs={["1"]=4}}, {objs={["1"]={3, {f=1}, {f="a",t=2}}}}, {objs={["1"]={{f=1,t={1},q={},s={}}}}} })[i % 5 + 1]
      p.scene = ({ 3, {az="x", ambient={}}, {bg="r", light=4} })[i % 3 + 1] end)
    S.msg, S.msgError = nil, nil; T.siteChange(); paint(); spr:newFrame(1); T.siteChange(); paint()
    check(S.sprite == spr, i .. ": not attached"); check(not S.msgError, i .. ": " .. tostring(S.msg))
    T.setMode("object"); T.add("cube"); paint(); check(not S.msgError, i .. ": " .. tostring(S.msg)); agree(i)
  end
end)
case("old file: layers without object ids", function()
  local spr = Sprite(64,64); T.buildModel(spr, "cube", 16, BASE)
  app.transaction("strip", function() spr.layers[1].properties("pixel3d").obj = nil; local p = spr.properties("pixel3d"); local m = p.mesh; m.uids = nil; m.nextUid = nil; m.version = 2; p.mesh = m end)
  T.attach(spr, true); paint(); check(not S.msgError, S.msg); check(X.objLayer(1) == spr.layers[1], "not linked"); agree()
end)

---------------------------------------------------------------- the rest
case("deleting an animated object", function()
  local spr = model(); T.add("cube"); spr:newFrame(1); T.siteChange(); S.objSel = {[2]=true}; S.active = 2; key("KeyI"); check(X.hasAnim(), "no key")
  T.delete(); paint(); check(not X.hasAnim(), "still counts as animated"); app.command.Undo(); paint(); check(X.hasAnim(), "keys lost after undo"); agree()
end)
case("leaving Edit Mode drops an armed loop cut", function()
  model(); T.setMode("edit"); T.armLoopCut(); key("Tab"); check(S.mode == "object" and not S.loopCut, "still armed"); agree()
end)
case("very big shapes stay responsive", function()
  model(); local t = os.clock(); T.add("cube", {w=256,h=256,d=256}); paint(); local dt = os.clock() - t
  print(string.format("   256 cube: %.2f s, %dx%d", dt, S.sprite.width, S.sprite.height)); agree()
end)
if bad > 0 then error(bad .. " cases failed") end
print("ALL DONE")
