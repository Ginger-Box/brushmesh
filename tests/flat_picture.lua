-- pictures as stickers on the model, drawings saved to files, menus and search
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
  if save then img:resize(CW*2, CH*2); img:saveAs(OUT.."/sticker_"..save..".png")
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

local function view(yaw, pitch) S.cam.yaw, S.cam.pitch = math.rad(yaw), math.rad(pitch); S.sceneDirty = true; paint() end
local function click(p, extra) local x, y = at(p); T.move(ev(x, y, nil, extra)); paint(); T.down(ev(x, y, nil, extra)); T.up(ev(x, y, nil, extra)); paint() end
-- an "F" of its own colors: 5 wide, 7 high, no symmetry
local rows = { "#####", "#....", "#....", "###..", "#....", "#....", "#...." }
local pic = Image(9, 9, ColorMode.RGB); local ink = 0
for j, r in ipairs(rows) do for i = 1, 5 do if r:sub(i, i) == "#" then pic:drawPixel(i + 1, j, px.rgba(250, i * 20, j * 20)); ink = ink + 1 end end end
-- what is seen on a face in front view, as rows of "#" (colors not of the base)
local function seen(k)
  local V, pts, x0, y0, x1, y1 = S.V, {}, 1e9, 1e9, -1e9, -1e9; k = k or 1
  local C = S.cam; for fi, f in ipairs(S.mesh.faces) do if M.vec.dot(M.faceNormal(S.mesh, f), V.f) < -0.9 then local fr, im = M.faceFrame(S.mesh, f), img(f.o)
    for c in pairs(X.faceCells(fi)) do local x, y = c % 65536, c // 65536; if im:getPixel(x, y) & 255 == 250 then
      local p = M.frameToWorld(fr, x + 0.5, y + 0.5); local a, b = math.floor(M.vec.dot(p, V.r) / k), math.floor(-M.vec.dot(p, V.u) / k)
      pts[b * 1000 + a] = true; x0, y0, x1, y1 = math.min(x0, a), math.min(y0, b), math.max(x1, a), math.max(y1, b) end end end end
  local out = {}; for b = y0, y1 do local t = {}; for a = x0, x1 do t[#t+1] = pts[b * 1000 + a] and "#" or "." end; out[#out+1] = table.concat(t) end
  return table.concat(out, "/")
end
local F0 = table.concat(rows, "/")

local spr = model("cube", 96, 24); view(0, 0)
F.setPicture(pic, "Letter F"); check(S.paintTool == "picture" and S.decal.w == 5 and S.decal.h == 7 and S.decal.scale == 1, "empty borders are cut off, 1:1")
local b = all(); local x, y = at({ 0.5, 12.5, 12 }); T.move(ev(x, y)); paint("hover"); check(all() == b, "only a preview before the click")
click({ 0.5, 12.5, 12 }); check(seen() == F0 and count(BASE) == 24*24*6 - ink, "upright, exact: " .. seen()); app.command.Undo(); paint(); check(all() == b, "one undo step")
for _, s in ipairs({ { 90, 0, { 12, 12.5, 0.5 } }, { 180, 0, { 0.5, 12.5, -12 } }, { -90, 0, { -12, 12.5, 0.5 } }, { 0, 89.9, { 0.5, 24, 0.5 } }, { 0, -89.9, { 0.5, 0, 0.5 } }, { 180, 89.9, { 0.5, 24, 0.5 } } }) do
  T.setView(s[1], s[2]); paint(); click(s[3]); check(seen() == F0, "upright from " .. s[1] .. "/" .. s[2]); app.command.Undo(); paint() end
-- turned and mirrored UVs
T.setMode("uvedit"); S.uvSel = { [faceBy(0,0,1)] = true }; X.uvApply("rot"); X.uvApply("flipx"); T.setMode("paint"); S.paintTool = "picture"; T.setView(0, 0); paint()
click({ 0.5, 12.5, 12 }); check(seen() == F0, "turned and mirrored texture: still upright"); app.command.Undo(); paint()
-- keys
key("KeyR"); click({ 0.5, 12.5, 12 }); check(seen() == "#######/...#..#/...#..#/......#/......#", "R turns to the right: " .. seen()); app.command.Undo(); key("KeyR"); key("KeyR"); key("KeyR")
key("KeyX"); click({ 0.5, 12.5, 12 }); check(seen() == "#####/....#/....#/..###/....#/....#/....#", "X flips"); app.command.Undo(); key("KeyX")
key("BracketRight"); check(S.decal.scale == 2 and S.brush == 1, "] doubles the picture, not the brush"); click({ 0.5, 12.5, 12 }); check(seen(2) == F0 or #seen() > 60, "twice as big"); 
local n = 0; for it in img():pixels() do if it() & 255 == 250 then n = n + 1 end end; check(n == ink * 4, "4 px for each (" .. n .. ")"); app.command.Undo()
T.wheel({ x = 300, y = 200, deltaY = 1, ctrlKey = true }); key("BracketLeft"); check(S.decal.scale == -2 and X.sizeNow() == "1/2", "Ctrl+wheel and [ make it smaller"); click({ 0.5, 12.5, 12 }); check(count(BASE) < 24*24*6, "half size lands"); app.command.Undo(); key("BracketRight")
-- over an edge, mirrored, see-through, from the view
view(45, 0); click({ 12, 12.5, 11.5 }); local n1, n2 = 0, 0; for _, fi in ipairs({ faceBy(0,0,1), faceBy(1,0,0) }) do local n = 0; for k in pairs(X.faceCells(fi)) do if img():getPixel(k % 65536, k // 65536) & 255 == 250 then n = n + 1 end end; if n1 == 0 then n1 = n else n2 = n end end
check(n1 > 0 and n2 > 0 and n1 + n2 == ink, "bends over the edge: " .. n1 .. "+" .. n2); paint("edge"); app.command.Undo(); T.setView(0, 0); paint()
S.mirror = true; click({ 6.5, 12.5, 12 }); local n = 0; for it in img():pixels() do if it() & 255 == 250 then n = n + 1 end end; check(n == ink * 2, "Mirror X: twice"); S.mirror = false; app.command.Undo(); paint()
key("KeyV"); check(prefs.decalView, "V: from the view"); click({ 0.5, 12.5, 12 }); check(seen() == F0, "projected straight on: the same pixels: " .. seen()); app.command.Undo(); view(30, 30); local x, y = at({ 3, 14, 12 }); T.move(ev(x, y)); S.decal.scale = 3; paint("view"); S.decal.scale = 1; key("KeyV")
local half = Image(2, 2, ColorMode.RGB); half:clear(px.rgba(255, 0, 0, 128)); T.setView(0, 0); F.setPicture(half, "Half"); click({ 0.5, 12.5, 12 }); check(count(px.rgba(218, 85, 75)) == 4, "see-through pictures cover, the model stays solid"); app.command.Undo(); paint()
local big = Image(300, 200, ColorMode.RGB); big:clear(RED); F.setPicture(big, "Photo"); check(S.decal.scale < -5, "a photo starts small (1/" .. -S.decal.scale .. ")")
key("Escape"); check(S.paintTool == "draw", "Esc: back to the pencil")
F.setPicture(Image(4, 4, ColorMode.RGB), "Nothing"); check(S.msg:match("nothing in this picture") and S.paintTool == "draw", "an empty picture is refused")
-- sources: a file, an open sprite and its selection, the texture's selection
pic:saveAs(OUT .. "/sticker_src.png"); local tabs = #app.sprites; F.loadFile(OUT .. "/sticker_src.png"); check(S.decal.name == "sticker_src.png" and S.decal.w == 5 and app.sprite == spr and #app.sprites == tabs and S.sprite == spr, "from a file, no tab left behind")
F.loadFile(OUT .. "/none.png"); check(S.msgError and app.sprite == spr, "a missing file only says so"); S.msg = nil
local other = Sprite(8, 8, ColorMode.RGB); other.cels[1].image:clear(BLUE); other.filename = "eye"; other.selection:select(Rectangle(1, 1, 3, 2)); app.sprite = spr; T.siteChange(); paint()
local function item(t) for _, it in ipairs(T.menuItems("picture")) do if it ~= "-" and it.text:sub(1, #t) == t then return it end end end
item("Open: eye").action(); check(S.decal.w == 3 and S.decal.h == 2 and S.decal.name == "eye", "the selected part of another sprite")
spr.selection:select(M.uvRect(S.mesh.faces[1]).x, M.uvRect(S.mesh.faces[1]).y, 4, 4); item("The Selected Part").action(); check(S.decal.w == 4 and S.decal.pix[1] == BASE, "a part of the texture"); spr.selection:deselect(); other:close()
-- the brush, the click tool, the search
key("KeyT"); check(S.menu and S.menu.name == "picture", "T: where from"); paint("menu"); key("Escape"); S.paintTool = "draw"
local cmds = {}; for _, c in ipairs(X.commands()) do cmds[c.text] = c end
for _, t in ipairs({ "Draw This View in 2D", "Draw a Surface Flat", "Draw Selected Faces Flat", "Picture from a File...", "Paint Through to the Back", "Close Finished Drawings" }) do check(cmds[t] and cmds[t].tip, "found by the search: " .. t) end
local hits = X.findMatches(X.commands(), "decal"); check(#hits > 0, "search: decal"); check(#X.findMatches(X.commands(), "project") > 0, "search: project")
S.hover = nil; F.drawSurface(); check(S.paintTool == "flatface", "nothing under the mouse: click a surface"); T.setView(0, 0); paint(); local x, y = at({ 0.5, 12.5, 12 }); T.down(ev(x, y)); check(S.page and app.sprite.width == 32, "click opens it (" .. app.sprite.width .. ")")
-- a drawing in a file finds its model again
local flat, link = app.sprite, S.flatLink; local b = X.boundsNow(0); check(b > 0.3, "the panel moves aside")
app.transaction("d", function() local im = Image(32, 32, ColorMode.RGB); im:drawPixel(9, 9, GREEN); flat:newCel(flat.layers[2], 1, im, Point(0, 0)) end)
spr:saveAs(OUT .. "/sticker_model.aseprite"); app.sprite = flat; flat:saveAs(OUT .. "/sticker_drawing.aseprite"); prefs.flatAuto = false; app.sprite = spr; T.siteChange(); X.runDeferred(); check(count(GREEN) == 0, "with the option off, coming back changes nothing"); prefs.flatAuto = nil
flat:close(); spr:close(); X.flat.links = {}; T.siteChange()
flat = Sprite { fromFile = OUT .. "/sticker_drawing.aseprite" }; T.siteChange(); paint("no_model"); check(not S.page and not S.mesh, "model closed: says so")
spr = Sprite { fromFile = OUT .. "/sticker_model.aseprite" }; app.sprite = flat; T.siteChange(); T.attach(flat, true)
paint(); check(S.page and S.sprite == spr, "model open: linked"); F.apply(S.flatLink); paint(); check(count(GREEN) == 1, "and lands")
flat:close(); spr:close()
-- speed: a 64x64 sticker following the mouse over many faces, both ways
model("sphere", 256, 64); T.frame(); view(30, 20); local im = Image(64, 64, ColorMode.RGB); im:clear(RED); F.setPicture(im, "Big"); S.decal.scale = 1
for _, v in ipairs({ false, true }) do prefs.decalView = v; paint(); T.move(ev(400, 250)); paint()
  local t0 = os.clock(); for i = 1, 20 do T.move(ev(400 + i * 6, 250)); paint() end; local ms = (os.clock() - t0) * 50
  print(string.format("  %.1f ms", ms)); check(ms < (app.os.windows and 120 or 40), (v and "from the view" or "sticker") .. string.format(": follows the mouse (%.0f ms, 64x64)", ms)) end
print("ALL DONE")
