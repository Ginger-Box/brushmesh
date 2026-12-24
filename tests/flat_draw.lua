-- drawing on the model in 2D: what is drawn in the flat picture lands on the
-- right texels, exactly, once, without holes, and nothing else changes
local SRC = app.params.src .. "/"
local OUT = app.params.out or "/tmp"
local FakeDlg = {}
FakeDlg.__index = function(t,k) if k=="data" then return {} end if k=="bounds" then return Rectangle(0,0,10,10) end return function(self) return self end end
FakeDlg.__newindex = function(t,k,v) rawset(t,"_set_"..k, v) end
Dialog = function() return setmetatable({}, FakeDlg) end
Timer = function() return { start=function() end, stop=function() end } end
local M = dofile(SRC.."mesh.lua"); local R = dofile(SRC.."render.lua")
local P = dofile(SRC.."panel.lua"); local prefs = { stepsDone = true }; P.init(M,R,{preferences=prefs}); P._flat = true
local UI = dofile(SRC .. "../tests/lib_ui.lua")
local T = P._t(); local X = T.X; local F = X.flat
local px = app.pixelColor
local RED, BLUE, GREEN, BASE = px.rgba(255,0,0), px.rgba(0,0,255), px.rgba(0,255,0), px.rgba(180,170,150)
local S
local function check(c, m) if not c then error("FAIL: "..m, 2) end print("ok  "..m) end
local CW, CH = 900, 520
local function paint(save)
  P._flat = not save
  local img = Image(CW,CH,ColorMode.RGB)
  T.onPaint({context=save and UI.wrap(img.context) or img.context})
  if save then img:resize(CW*2, CH*2); img:saveAs(OUT.."/flat_"..save..".png")
    for _, p in ipairs(UI.problems(CW, CH)) do print("  "..save.." "..p) end end
  if S and S.msg and S.msgError then print("  MSG:", S.msg) end
end
local function ev(x,y,btn,extra) local e={x=x,y=y,button=btn or MouseButton.LEFT}; for k,v in pairs(extra or {}) do e[k]=v end; return e end
local function key(code, extra) local e={code=code}; for k,v in pairs(extra or {}) do e[k]=v end; T.key(e); paint() end
local function img(oi) local l = T.layerMap()[S.mesh.objects[oi or 1].uid]; local im = Image(S.sprite.width, S.sprite.height, ColorMode.RGB)
  local c = l:cel(X.curFrame()); if c then im:drawImage(c.image, c.position) end return im end
local function all() local t = {}; for oi in ipairs(S.mesh.objects) do t[oi] = img(oi).bytes end return table.concat(t) end
local function faceBy(nx, ny, nz, oi) for fi, f in ipairs(S.mesh.faces) do local n = M.faceNormal(S.mesh, f)
  if f.o == (oi or 1) and n[1]*nx + n[2]*ny + n[3]*nz > 0.99 then return fi end end end
local function inFace(fi, c) local n, tot, im = 0, 0, img(S.mesh.faces[fi].o); for k in pairs(X.faceCells(fi)) do tot = tot + 1; if im:getPixel(k % 65536, k // 65536) == c then n = n + 1 end end return n, tot end
local function count(c, oi) local n = 0 for it in img(oi):pixels() do if it() == c then n = n + 1 end end return n end
local function at(p) local x, y = R.project(S.V, p); return 26 + x * S.ps, 22 + y * S.ps end
local function model(shape, tex, size)
  local spr = X.newSprite(tex or 64, tex or 64)
  T.buildModel(spr, shape or "cube", size or 16, BASE); P.open(); T.attach(spr, true); S = P._state()
  T.setMode("paint"); S.pixelScale = 2; paint()
  return spr
end
-- every texel gets its own color
local function rainbow()
  app.transaction("colors", function()
    for oi in ipairs(S.mesh.objects) do
      local im = Image(S.sprite.width, S.sprite.height, ColorMode.RGB)
      for fi, f in ipairs(S.mesh.faces) do if f.o == oi then for k in pairs(X.faceCells(fi)) do
        local x, y = k % 65536, k // 65536; im:drawPixel(x, y, px.rgba(x * 3 % 250, y * 3 % 250, oi * 20)) end end end
      X.setCelImage(T.layerMap()[S.mesh.objects[oi].uid], X.curFrame(), im)
    end
  end)
  S.texDirty = true; paint()
end
local function draw(spr, fn, li)   -- fn(image) on the drawing layer
  app.transaction("draw", function()
    local l = spr.layers[li or 2]
    local im = Image(spr.width, spr.height, ColorMode.RGB)
    local c = l:cel(1); if c then im:drawImage(c.image, c.position) end
    fn(im)
    if c then c.image = im; c.position = Point(0, 0) else spr:newCel(l, 1, im, Point(0, 0)) end
  end)
end
local function view(yaw, pitch) S.cam.yaw, S.cam.pitch = math.rad(yaw), math.rad(pitch); S.sceneDirty = true; paint() end
local function open(fn) local spr = (fn or F.drawView)(); assert(spr, S.msg); return spr, S.flatLink end
local function put() F.apply(S.flatLink); paint() end
local function drop(link) F.links[link.id] = nil; link.spr:close() end

-- 1:1 on a cube, from near the front (snaps to it)
local spr = model(); rainbow(); view(6, 5)
local before, undo = all(), X.undoSteps and X.undoSteps() or 0
local flat, link = open()
check(app.sprite == flat and S.sprite == spr and S.page, "the drawing is open, the panel stays on its model")
check(link.title == "Front" and link.V.straight and flat.width == 24 and flat.height == 24, "straight front view, 16x16 and the margin: " .. flat.width .. "x" .. flat.height)
check(not flat.layers[1].isEditable and app.layer.name == "Draw here", "the model is locked, an empty layer is on top")
local front, pic = faceBy(0, 0, 1), flat.cels[1].image
do local seen, n, colors, im = {}, 0, {}, img()
  for k in pairs(X.faceCells(front)) do colors[im:getPixel(k % 65536, k // 65536)] = true end
  for it in pic:pixels() do local v = it(); if v ~= 0 then n = n + 1; assert(colors[v], "a color of the front"); assert(not seen[v], "twice"); seen[v] = true end end
  check(n == 256, "every texel of the front is exactly one pixel of the picture") end
paint("front")
put(); check(all() == before and app.sprite == spr and not S.page, "putting on nothing changes nothing")
app.sprite = flat; T.siteChange(); check(S.page and S.flatLink == link, "back to the drawing's tab")
-- a pattern: every pixel arrives on the texel that had its color
local tex0, expect = img(), {}
draw(flat, function(im) for y = 0, 23 do for x = 0, 23 do if (x * 7 + y * 3) % 5 == 0 then
  local v = px.rgba(x * 10, y * 10, 255); im:drawPixel(x, y, v)
  if pic:getPixel(x, y) ~= 0 then expect[pic:getPixel(x, y)] = v end end end end end)
paint("front_drawn")
check(all() == before, "while drawing, the model's sprite is untouched")
local shown = 0; for ti, v in pairs(X.texOf(1).pix) do if (v >> 16 & 255) == 255 then shown = shown + 1 end end
check(shown > 40, "but the 3D view shows the drawing (" .. shown .. " px)")
put()
do local im, bad, n = img(), 0, 0
  for it in tex0:pixels() do local want = expect[it()] or it(); if expect[it()] then n = n + 1 end; if im:getPixel(it.x, it.y) ~= want then bad = bad + 1 end end
  check(bad == 0 and n > 40, "exact round trip: " .. n .. " texels changed, " .. bad .. " wrong") end
local done = all()
put = put; F.apply(link); check(all() == done and S.msg:match("already"), "putting it on twice changes nothing")
app.command.Undo(); paint(); check(all() == before, "one Ctrl+Z takes the whole drawing off")
app.command.Redo(); paint(); check(all() == done, "and Ctrl+Shift+Z brings it back")
-- taking something back in the drawing takes it off the model
app.sprite = flat; T.siteChange(); draw(flat, function(im) im:clear() end); paint()
app.sprite = spr; T.siteChange(); X.runDeferred(); paint()
check(all() == before, "a cleared drawing leaves the model as it was; it lands just by going back to the tab")
-- painted on the model in between: only drawn pixels change
app.sprite = flat; T.siteChange(); draw(flat, function(im) im:drawPixel(10, 10, RED) end); paint(); app.sprite = spr; T.siteChange(); X.runDeferred(); paint()
check(count(RED) == 1, "one pixel is one texel")
-- cancel
app.sprite = flat; T.siteChange(); draw(flat, function(im) im:drawPixel(12, 12, RED) end); paint(); F.cancel(link); T.siteChange(); X.runDeferred(); paint()
check(count(RED) == 1 and app.sprite == spr and #app.sprites >= 2, "Back Without Changes keeps the model, and the drawing's tab")
drop(link)

-- erasing: on the unlocked Model layer; hiding or dimming it changes nothing
local flat, link = open(); local before = all()
flat.layers[1].isVisible = false; flat.layers[1].opacity = 90; put(); check(all() == before, "hiding or dimming the picture is not erasing")
app.sprite = flat; T.siteChange(); draw(flat, function(im) for x = 6, 8 do im:drawPixel(x, 6, 0) end end, 1); put()
check(count(0) == 64 * 64 - 16 * 16 * 6 + 3, "erased on the Model layer = transparent on the model"); drop(link)
-- half see-through ink, a hidden layer, a group and a changed canvas
app.command.Undo(); paint()
local flat, link = open()
draw(flat, function(im) im:drawPixel(5, 5, px.rgba(255, 0, 0, 128)) end)
app.transaction("l", function() local h = flat:newLayer(); flat:newCel(h, 1, Image(flat.width, flat.height), Point(0, 0)); h:cel(1).image:clear(GREEN); h.isVisible = false
  local g = flat:newGroup(); local l = flat:newLayer(); l.parent = g; local im = Image(2, 1, ColorMode.RGB); im:clear(BLUE); flat:newCel(l, 1, im, Point(9, 9)) end)
put()
check(count(BLUE) == 2 and count(GREEN) == 0, "layers in groups count, hidden ones do not")
app.sprite = flat; T.siteChange(); flat:crop(0, 0, 10, 10); paint(); local b4 = all(); F.apply(link); check(all() == b4 and S.msgError and S.msg:match("size"), "a cropped drawing is refused with a reason")
app.command.Undo(); paint(); app.sprite = spr; T.siteChange(); X.runDeferred(); S.msg = nil; drop(link)

-- every side and mirrored / turned UVs, 1:1
for _, s in ipairs({ { 0, 0, "Front" }, { 90, 0, "Right" }, { 180, 0, "Back" }, { -90, 0, "Left" }, { 0, 89, "Top" }, { 90, 88, "Top" }, { 0, -89, "Bottom" } }) do
  view(s[1], s[2]); local flat, link = open()
  local b = all(); draw(flat, function(im) im:clear(GREEN) end); put()
  local fi = ({ Front = faceBy(0,0,1), Right = faceBy(1,0,0), Back = faceBy(0,0,-1), Left = faceBy(-1,0,0), Top = faceBy(0,1,0), Bottom = faceBy(0,-1,0) })[s[3]]
  local n = inFace(fi, GREEN); assert(link.title == s[3], link.title)
  check(n == 256 and count(GREEN) == 256, s[3] .. ": all of it and nothing else (" .. n .. ")")
  app.command.Undo(); paint(); assert(all() == b); drop(link)
end
T.setMode("uvedit"); S.uvSel = { [front] = true }; X.uvApply("rot"); X.uvApply("flipx"); T.setMode("paint"); rainbow(); view(0, 0)
local flat, link = open(); local tex0, pic = img(), flat.cels[1].image
draw(flat, function(im) im:drawPixel(7, 5, RED); im:drawPixel(12, 19, BLUE) end); put()
do local im, ok = img(), 0; for it in tex0:pixels() do if it() == pic:getPixel(7, 5) and im:getPixel(it.x, it.y) == RED then ok = ok + 1 elseif it() == pic:getPixel(12, 19) and im:getPixel(it.x, it.y) == BLUE then ok = ok + 1 end end
  check(ok == 2 and count(RED) == 1 and count(BLUE) == 1, "turned and mirrored UVs: the right texels") end
drop(link)

-- angled views: no holes, the hidden sides stay clean
for _, v in ipairs({ { 45, 30, true }, { 35, 25, true }, { 20, 50, true }, { 35, 25, false }, { 60, -40, false } }) do
  for _, detail in ipairs({ false, true }) do
    prefs.flatPersp = not v[3]; prefs.flatDetail = detail; S.cam.ortho = v[3]; T.frame(); view(v[1], v[2])
    local flat, link = open(); local b = all()
    draw(flat, function(im) for it in im:pixels() do if flat.cels[1].image:getPixel(it.x, it.y) ~= 0 then it(GREEN) end end end); put()
    local vis, hid = 0, 0
    for fi, f in ipairs(S.mesh.faces) do local n, tot = inFace(fi, GREEN)
      local d = v[3] and V or nil
      if S.B.fbox[fi] and M.vec.dot(M.faceNormal(S.mesh, f), M.vec.sub(link.V.eye, M.faceCenter(S.mesh, f))) > 0 then
        vis = vis + 1; if n ~= tot then error("FAIL: hole in face " .. fi .. ": " .. n .. "/" .. tot) end
      else hid = hid + n end end
    check(vis == 3 and hid == 0, string.format("%d/%d %s%s: three sides filled to the last texel, none behind", v[1], v[2], v[3] and "flat" or "perspective", detail and " x2" or ""))
    app.command.Undo(); paint(); assert(all() == b, "undo"); app.sprite = flat; T.siteChange()
    draw(flat, function(im) im:clear() end); put(); check(all() == b, "  an empty drawing changes nothing"); drop(link)
  end
end
-- each drawn pixel arrives
prefs.flatPersp, prefs.flatDetail = nil, nil; S.cam.ortho = true; view(33, 28)
for _, d in ipairs({ 1, 2 }) do prefs.flatDetail = d == 2
  local flat, link = open(); local map, lost, hits = F.build(link).map, 0, 0
  for p = 1, link.w * link.h do local fi = F.build(link).G.B.face[p]; if fi > 0 then hits = hits + 1; if not map.land[p] then lost = lost + 1 end end end
  check(lost == 0 and hits > 200, "x" .. d .. ": no pixel of the model is dead (" .. hits .. ")"); F.cancel(link); X.runDeferred() end
prefs.flatDetail = nil

-- paint through, mirror, mask, only selected objects, occlusion
view(0, 0); prefs.flatThrough = true; local flat, link = open(); draw(flat, function(im) im:clear(RED) end); put()
check(inFace(faceBy(0,0,-1), RED) == 256 and inFace(front, RED) == 256 and count(RED) == 512, "through the model: front and back, not the sides"); app.command.Undo(); paint(); prefs.flatThrough = nil; drop(link)
rainbow(); S.mirror = true; local flat, link = open(); draw(flat, function(im) im:drawPixel(6, 9, RED) end); paint(); put(); check(count(RED) == 2, "Mirror X: both halves"); S.mirror = false; drop(link)
S.sel.faces = { [faceBy(1,0,0)] = true }; S.paintMask = true; view(45, 0); local flat, link = open(); draw(flat, function(im) im:clear(BLUE) end); put()
check(inFace(front, BLUE) == 0 and inFace(faceBy(1,0,0), BLUE) == 256, "only the selected faces take paint"); S.paintMask = false; S.sel.faces = {}; drop(link)

T.setMode("object"); T.add("cube"); paint(); local two = #S.mesh.objects
for vi in pairs(M.objectVerts(S.mesh, { [two] = true })) do local p = S.mesh.verts[vi]; p[1] = p[1] * 0.5; p[2] = p[2] * 0.5; p[3] = p[3] * 0.5 end
local m0 = M.bounds(S.mesh, M.objectVerts(S.mesh, { [two] = true })); for vi in pairs(M.objectVerts(S.mesh, { [two] = true })) do local p = S.mesh.verts[vi]; p[1] = p[1] - m0[1] + 3; p[2] = p[2] - m0[2] + 4; p[3] = p[3] - m0[3] + 10 end
local mn, mx = M.bounds(S.mesh, M.objectVerts(S.mesh, { [two] = true }))
M.unwrap(S.mesh, 64, 64, 1, "fresh"); T.commit("move", nil, "fresh"); T.setMode("paint"); paint(); rainbow(); view(0, 0)
local flat, link = open(); draw(flat, function(im) im:clear(RED) end); put()
local wide, high = mx[1] - mn[1], mx[2] - mn[2]; local f1, f2 = inFace(faceBy(0,0,1,1), RED), inFace(faceBy(0,0,1,two), RED)
local ov = math.max(0, math.min(8, mx[1]) - math.max(-8, mn[1])) * math.max(0, math.min(16, mx[2]) - math.max(0, mn[2]))
if f1 ~= 256 - ov then local im, fi = img(), faceBy(0,0,1,1); local r = M.uvRect(S.mesh.faces[fi]); for y = r.y, r.y+r.h-1 do local t = {}; for x = r.x, r.x+r.w-1 do t[#t+1] = im:getPixel(x,y) == RED and "#" or "." end print(table.concat(t)) end end
check(f2 == wide * high and f1 == 256 - ov, "what stands in front takes the paint, what it hides does not (" .. f1 .. " + " .. f2 .. ")"); drop(link); app.command.Undo(); paint()
prefs.flatOnlySel = true; S.objSel = { [1] = true }; local flat, link = open(); draw(flat, function(im) im:clear(RED) end); put()
check(count(RED, two) == 0 and count(RED, 1) == 256, "only the selected object"); prefs.flatOnlySel = nil; drop(link); app.command.Undo(); paint()
-- a locked layer is skipped and named; nothing is lost
T.layerMap()[S.mesh.objects[two].uid].isEditable = false; local flat, link = open(); draw(flat, function(im) im:clear(RED) end); put()
check(count(RED, two) == 0 and count(RED, 1) > 0 and S.msg:match("Locked"), "locked object: skipped, with a word"); T.layerMap()[S.mesh.objects[two].uid].isEditable = true
F.apply(link); paint(); check(count(RED, two) == f2, "after unlocking it lands"); app.command.Undo(); app.command.Undo(); paint()
-- the shape changes meanwhile
app.sprite = flat; T.siteChange(); draw(flat, function(im) im:clear(BLUE) end); paint(); link.skip = link.state; app.sprite = spr; T.siteChange(); X.runDeferred(); link.skip = nil
S.mesh.verts[1][1] = S.mesh.verts[1][1] - 2; T.commit("move"); paint(); local b = all()
app.sprite = flat; T.siteChange(); paint(); check(link.problem and next(link.want) == nil, "the panel says that the shape changed")
app.sprite = spr; T.siteChange(); X.runDeferred(); paint(); check(all() == b and S.msg:match("shape changed"), "changed model: not by itself")
F.apply(link); paint(); check(count(BLUE) > 0, "but with the button"); drop(link)
-- a third tab, the panel closed, the model closed
local flat, link = open(); local other = Sprite(8, 8); T.siteChange(); check(not S.page and not S.mesh, "another sprite: the usual page")
app.sprite = flat; T.siteChange(); check(S.page and S.sprite == spr, "back: linked again"); P.close(); P.open(); S = P._state(); check(S.page and S.sprite == spr, "panel opened on the drawing")
F.links = {}; X.flat.links = F.links; T.attach(other, true); T.attach(flat, true); paint(); check(S.page and S.flatLink and S.flatLink ~= link, "found again from what is stored in the drawing")
S.pixelScale = 2; draw(flat, function(im) im:drawPixel(12, 9, GREEN) end); put(); check(count(GREEN) + count(GREEN, two) == 1, "and still lands")
other:close()
-- closing the drawing's tab does not lose what the 3D view showed
app.sprite = flat; T.siteChange(); draw(flat, function(im) im:drawPixel(13, 9, GREEN) end); paint(); flat:close(); app.sprite = spr; T.siteChange(); X.runDeferred(); paint()
check(count(GREEN) + count(GREEN, two) == 2, "a drawing closed without putting it on still lands")

-- animated pose: painted where it stands on that frame, on that frame's cel
local spr = model(); spr:newFrame(1); app.frame = spr.frames[2]; paint(); T.setMode("object"); S.objSel = { [1] = true }
X.setKey = X.setKey; local data = X.animData(); data.objs[tostring(S.mesh.objects[1].uid)] = { { f = 1, t = {0,0,0}, q = {1,0,0,0}, s = {1,1,1} }, { f = 2, t = {5,0,0}, q = M.quat.axisAngle({0,1,0}, math.pi/2), s = {1,1,1} } }
app.transaction("a", function() X.animWrite(data) end); S.animCache = nil; T.setMode("paint"); view(0, 0)
local flat, link = open(); draw(flat, function(im) im:clear(RED) end); app.sprite = flat; T.siteChange(); paint(); put()
local n1 = 0; for it in spr.layers[1]:cel(1).image:pixels() do if it() == RED then n1 = n1 + 1 end end
check(app.frame.frameNumber == 2 and inFace(faceBy(-1,0,0), RED) + inFace(faceBy(1,0,0), RED) == 256 and count(RED) == 256 and n1 == 0, "posed model: the side that faces you there, only on that frame"); drop(link)

-- a surface by itself
local spr = model("cylinder", 64, 16); rainbow(); view(0, 0)
local b = all(); local side = faceBy(0, 0, 1) or S.B.face[(S.B.h // 2) * S.B.w + S.B.w // 2]
local flat, link = open(function() return F.drawFaces(F.surface(side)) end)
do local r, n = M.uvRect(S.mesh.faces[side]), 0; for it in flat.cels[1].image:pixels() do if it() ~= 0 then n = n + 1 end end
  local _, tot = inFace(side, RED); check(n == tot, "surface: a pixel for each of its " .. tot .. " texels") end
put(); check(all() == b, "unchanged surface changes nothing"); app.sprite = flat; T.siteChange(); draw(flat, function(im) im:clear(RED) end); put()
local n, tot = inFace(side, RED); check(n == tot and count(RED) == tot, "all of the surface, only the surface"); drop(link)
-- several faces fold out together
local cube = model(); rainbow(); local set = { faceBy(0,0,1), faceBy(1,0,0), faceBy(0,1,0), faceBy(-1,0,0) }
S.sel.faces = {}; for _, fi in ipairs(set) do S.sel.faces[fi] = true end; T.setMode("edit"); S.sel.mode = "face"; S.sel.faces = {}; for _, fi in ipairs(set) do S.sel.faces[fi] = true end
local flat, link = open(F.drawSurface); paint("unfolded"); flat:saveCopyAs(OUT .. "/flat_unfolded_sprite.png")
do local seen, n = {}, 0; for it in flat.cels[1].image:pixels() do if it() ~= 0 then n = n + 1; assert(not seen[it()], "twice"); seen[it()] = true end end
  check(n == 1024, "four sides folded out: every texel once (" .. flat.width .. "x" .. flat.height .. ")") end
local tex0, pic = img(), flat.cels[1].image; draw(flat, function(im) for it in im:pixels() do if (it.x + it.y) % 2 == 0 and pic:getPixel(it.x, it.y) ~= 0 then it(px.rgba(it.x, it.y, 255)) end end end)
local back = {}; for it in pic:pixels() do if (it.x + it.y) % 2 == 0 and it() ~= 0 then back[it()] = px.rgba(it.x, it.y, 255) end end; put()
do local im, bad = img(), 0; for it in tex0:pixels() do if im:getPixel(it.x, it.y) ~= (back[it()] or it()) then bad = bad + 1 end end; check(bad == 0, "and back, exactly") end
S.sel.faces = {}; drop(link)
-- a turned object: its surface is still 1:1; slanted triangles keep all texels
local spr = model(); for _, p in ipairs(S.mesh.verts) do local a = math.rad(30); p[1], p[3] = p[1] * math.cos(a) + p[3] * math.sin(a), -p[1] * math.sin(a) + p[3] * math.cos(a) end
T.commit("turn"); paint(); rainbow(); view(27, 3); local flat, link = open()
check(link.V.straight, "looking nearly straight at a turned side snaps to it"); draw(flat, function(im) im:clear(RED) end); put(); check(count(RED) == 256, "turned object: its side, 1:1 (" .. count(RED) .. ")"); drop(link)
for _, shape in ipairs({ "cone", "pyramid", "sphere", "torus" }) do
  local spr = model(shape, 128, 16); rainbow(); local bad = 0
  for fi = 1, math.min(#S.mesh.faces, 24) do local b, tw = all(), S.tex.w
    local flat, link = open(function() return F.drawFaces({ fi }) end); local map = F.build(link).map
    local got = {}; for i = 1, map.m do got[map.y[i] * 65536 + map.x[i]] = true end
    for k in pairs(X.faceCells(fi)) do if not got[k] then bad = bad + 1 end end; F.cancel(link); X.runDeferred() end
  check(bad == 0, shape .. ": every texel of every face has a pixel")
  view(30, 20); local flat, link = open(); local b = all(); draw(flat, function(im) for it in im:pixels() do if flat.cels[1].image:getPixel(it.x, it.y) ~= 0 then it(GREEN) end end end); put()
  -- all texels the 3D view shows are painted
  local bad, tot = 0, 0; local V = link.V; local B = R.newBuffers(link.w * 4, link.h * 4); local V4 = {}; for k, v in pairs(V) do V4[k] = v end; V4.k, V4.cx, V4.cy = V.k * 4, V.cx * 4, V.cy * 4
  R.render(B, V4, { mesh = S.mesh, tex = S.tex, texByObj = S.texByObj, shading = false, sel = S.sel, hidden = {} })
  local cnt = {}; for p = 1, B.w * B.h do local fi = B.face[p]; if fi > 0 and math.abs(M.vec.dot(M.faceNormal(S.mesh, S.mesh.faces[fi]), V.f)) > 0.2 then local k = B.texel[p]; cnt[k] = (cnt[k] or 0) + 1 end end
  local im = img(); for k, n in pairs(cnt) do if n >= 6 then tot = tot + 1; if im:getPixel(k % S.tex.w, k // S.tex.w) ~= GREEN then bad = bad + 1 end end end
  check(bad <= tot * 0.01, shape .. ": filled without holes (" .. bad .. " of " .. tot .. " missing)"); view(30, 20); paint("fill_" .. shape); drop(link)
end
-- a non-square sprite, stretched and tiny faces
local spr = X.newSprite(96, 40); T.buildModel(spr, "cube", 8, BASE); T.attach(spr, true); T.setMode("paint"); paint()
local fr = faceBy(0, 0, 1); for _, uv in ipairs(S.mesh.faces[fr].uv) do local r = M.uvRect(S.mesh.faces[fr]); uv[1] = uv[1] * 1 end
rainbow(); view(0, 0); local flat, link = open(); draw(flat, function(im) im:clear(RED) end); put(); check(count(RED) == 64, "non-square texture"); drop(link)
for _, p in ipairs(S.mesh.verts) do p[1], p[2], p[3] = p[1] * 0.05, p[2] * 0.05, p[3] * 0.05 end; prefs.uvRefit = false; T.commit("small"); T.frame(); paint(); rainbow(); view(0, 0)
local flat, link = open(); check(flat.width == 16, "a tiny model still gets a pixel per texel (" .. flat.width .. ")"); draw(flat, function(im) im:clear(RED) end); put(); check(count(RED) == 64, "tiny model"); drop(link)
prefs.uvRefit = nil

-- the page: buttons, sizes, menus
local spr = model(); rainbow(); T.frame(); view(30, 25); CW, CH = 620, 420; paint("paint_mode"); key("KeyD"); check(S.page, "D opens it"); flat = app.sprite
draw(flat, function(im) for i = 6, 14 do im:drawPixel(i, 14, RED); im:drawPixel(i, 15, RED) end end); paint("page"); CW, CH = 230, 200; paint("page_small")
CW, CH = 420, 420; paint(); prefs.flatSmall = true; CH = 26; paint("bar"); prefs.flatSmall = nil; CH = 420; paint()
T.move(ev(200, 200)); T.down(ev(200, 200)); T.move(ev(230, 210)); T.up(ev(230, 210)); T.wheel({ x = 200, y = 200, deltaY = 1 }); paint(); check(S.page, "the model turns in the page")
key("KeyZ", { metaKey = true }); check(S.page, "undo there undoes the drawing"); app.command.Redo(); key("Enter"); check(not S.page and app.sprite == spr and count(RED) > 10, "Enter puts it on")
CW, CH = 900, 520; paint("after")
F.closeFinished(); local n = 0; for _, s in ipairs(app.sprites) do if s == flat then n = 1 end end; check(n == 0 and app.sprite == spr, "finished drawings close")
for _, m in ipairs({ "view", "brush", "mesh", "object", "context", "picture", "flatoptions" }) do assert(#T.menuItems(m) > 0) end
T.openMenu("brush", 200, 22); paint("menu"); S.menu = nil
do -- pixels selected on the texture before do not cut the drawing
  local spr = model("cube"); T.frame(); view(0, 0); paint()
  spr.selection:select(Rectangle(0, 0, 1, 1))
  local flat = F.drawView(); paint(); draw(flat, function(im) im:clear(RED) end); paint(); put()
  check(count(RED) > 100, "an old selection does not cut the drawing: " .. count(RED)); check(not S.pxFree, "painting stays masked after")
  spr.selection:deselect()
end
print("speed"); local spr = X.newSprite(256, 256); T.buildModel(spr, "sphere", 60, BASE); T.attach(spr, true); T.setMode("paint"); T.frame(); view(30, 20)
local t0 = os.clock(); local flat = F.drawView(); paint(); local t1 = os.clock(); draw(flat, function(im) im:clear(RED) end); local t2 = os.clock(); paint(); local t3 = os.clock(); put()
print(string.format("  open %.0f ms, a stroke shows after %.0f ms, put on %.0f ms (%dx%d, %d faces)", (t1-t0)*1000, (t3-t2)*1000, (os.clock()-t3)*1000, flat.width, flat.height, #S.mesh.faces))
print("ALL DONE")
