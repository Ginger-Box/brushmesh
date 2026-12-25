-- Every dialog of the panel: drawn (tests/out/dlg_*.png), each control used,
-- cancelled, fed wrong files and huge pictures.
local SRC = app.params.src .. "/"
local OUT = app.params.out or "/tmp"
local UI = dofile(SRC .. "../tests/lib_ui.lua"); local DLG = dofile(SRC .. "../tests/lib_dialog.lua")
DLG.install(UI)
local M = dofile(SRC.."mesh.lua"); local R = dofile(SRC.."render.lua")
local P = dofile(SRC.."panel.lua"); local prefs = {}; P.init(M,R,{preferences=prefs})
local T = P._t(); local X = T.X
local function check(c, m) if not c then error("FAIL: "..m, 2) end print("ok  "..m) end
local alerts = {}
local answer = 1
rawset(app, "alert", function(o) alerts[#alerts+1] = type(o) == "table" and table.concat(o.text, " ") or o; return answer end)
local S
local CW, CH = 640, 400
local function paint(name)
  local img = Image(CW, CH, ColorMode.RGB); T.onPaint({ context = UI.wrap(img.context) })
  if name then img:resize(CW*2, CH*2); img:saveAs(OUT.."/dlg_"..name..".png") end
end
local function see(name, max) return function(d) local w, h = d:draw(OUT.."/dlg_"..name..".png"); print("     "..name, w.."x"..h); if w > (max or 330) then print("FAIL "..name.." is "..w.." wide") end end end
local function props() return app.sprite.properties("pixel3d") end
local function err() local e = S.msgError and S.msg; S.msg, S.msgError = nil, nil; return e end

-- new model: cancel, then a sphere
P.open(); S = P._state()
local n = #app.sprites
DLG.next = function(d) see("newmodel", 600)(d); d:press("cancel") end; P.newModelDialog(); check(#app.sprites == n, "new model: cancel makes nothing")
DLG.next = function(d) d:set("size", 5000); d:press("ok") end; P.newModelDialog(); check(#app.sprites == n and #alerts == 1, "too big: said, nothing left behind: "..tostring(alerts[1]))
DLG.next = function(d) d:set("size", 16); d:press("ok") end; P.newModelDialog(); check(#app.sprites == n + 1 and S.mesh and #S.mesh.objects == 1, "new model")
local spr = app.sprite; paint()

-- render sprites
DLG.next = function(d)
  see("render", 360)(d); check(DLG.running() >= 0, "preview"); d:canvasEvent("pv", "onmousedown", { button = MouseButton.LEFT }); d:set("pitch", 60); d:set("size", X.BAKE_SIZE[4]); d:set("preset", X.BAKE_PRESETS[3][1])
  check(d.data.views == X.BAKE_VIEWS[2] and d.byId.pvlabel.o.text:find("32x32"), "preset, size: "..d.byId.pvlabel.o.text); d:press("cancel") end
n = #app.sprites; X.renderSprites(); check(#app.sprites == n and not err(), "render: cancel")

-- base color
DLG.next = function(d) see("basecolor")(d); d:set("color", Color{ r=1, g=2, b=3 }); d:press("cancel") end; X.baseColorDialog(); check(X.baseColor() ~= Color{ r=1, g=2, b=3 }.rgbaPixel, "base color: cancel")
DLG.next = function(d) d:set("color", Color{ r=1, g=2, b=3 }); d:press("ok") end; X.baseColorDialog(); check(X.baseColor() == Color{ r=1, g=2, b=3 }.rgbaPixel, "base color")
app.command.Undo(); T.siteChange()

-- scene: live preview, cancel puts everything back
paint(); local bg0 = R.BG
DLG.next = function(d) see("scene")(d); d:set("bg", Color{ r=10, g=20, b=30 }); check(d.data.useBg and R.BG & 0xffffff == Color{ r=10, g=20, b=30 }.rgbaPixel & 0xffffff, "scene: color shows at once")
  d:set("light", d.byId.light.o.options[2]); d:set("az", -90); check(S.sceneSun and S.sceneSun[1] < 0, "sun moves at once"); paint("scene_live"); d:press("cancel") end
X.sceneDialog(); check(R.BG == bg0 and not S.sceneSun and not props().scene, "scene: cancel")
DLG.next = function(d) d:set("light", d.byId.light.o.options[2]); d:set("bands", 3); d:press("ok") end; X.sceneDialog(); check(props().scene.light == "sun" and S.scene.bands == 3, "scene: OK")
app.command.Undo(); T.siteChange(); check(not S.sceneSun, "scene: undo")

-- panel position: nonsense numbers do not lose the panel
DLG.next = function(d) see("position")(d); d:set("l", 90000); d:set("t", -500); d:press("ok") end
X.positionDialog(); local b = X.panelBounds()
check(b.x >= 0 and b.y >= 0 and b.x + b.width <= 1480 and b.width >= 200, "position: panel stays on screen "..b.x..","..b.y.." "..b.width)
DLG.next = function(d) d:press("reset") end; X.positionDialog(); check(not prefs.margins, "position: defaults")
DLG.next = function(d) d:set("l", 77); d:press("cancel") end; X.positionDialog(); check(not prefs.margins, "position: cancel")

-- rename
DLG.next = function(d) see("rename")(d); d:set("name", "Hero"); d:press("ok") end; X.renameObject(1); check(S.mesh.objects[1].name == "Hero" and X.objLayer(1).name == "Hero", "rename, layer too")
DLG.next = function(d) d:set("name", ""); d:press("ok") end; X.renameObject(1); check(S.mesh.objects[1].name == "Hero", "empty name: nothing")

-- lathe: click, drag, insert, delete; canvas wider than asked
local no = #S.mesh.objects
DLG.next = function(d)
  see("lathe")(d)
  local W, H = 400, 216
  local c = Image(W, H, ColorMode.RGB); d.byId.c.o.onpaint({ context = UI.wrap(c.context) })
  local green = 0; for x = 0, W - 1 do local p = c:getPixel(x, 2); if app.pixelColor.rgbaG(p) > 180 and app.pixelColor.rgbaR(p) < 120 then green = x end end
  check(math.abs(green - W // 2) <= 1, "lathe: axis in the middle of a wide canvas")
  c:resize(W*2, H*2); c:saveAs(OUT.."/dlg_lathe_wide.png")
  d:canvasEvent("c", "onmousedown", { x = green + 90, y = 30, button = MouseButton.LEFT }); d:canvasEvent("c", "onmousemove", { x = green + 5000, y = -300, button = MouseButton.LEFT }); d:canvasEvent("c", "onmouseup", {})
  d.byId.c.o.onpaint({ context = UI.wrap(c.context) })
  d:set("preset", X.LATHE_PRESETS[2][1]); for i = 1, 20 do d:canvasEvent("c", "onmousedown", { x = green + 9 * i, y = 200, button = MouseButton.RIGHT }) end
  d:set("seg", 6); d:press("ok")
end
X.latheDialog(); check(#S.mesh.objects == no + 1 and not err(), "lathe made"); paint("lathe_made")
DLG.next = function(d) check(d.data.seg == 6 and d.data.preset:find("last"), "lathe: opens with your last outline"); d:press("cancel") end; X.latheDialog(); check(#S.mesh.objects == no + 1, "lathe: cancel")
DLG.next = function(d) d:canvasEvent("c", "onmousedown", { x = 0, y = 0, button = MouseButton.LEFT }); for i = 1, 60 do d:canvasEvent("c", "onmousemove", { x = -50, y = i * 4 }) end; d:set("seg", 9999); d:press("ok") end; X.latheDialog(); local e = err(); print("     odd outline:", e); check(not (e and e:find("attempt")), "lathe: odd outline")

-- reference pictures
local small, big, bad = OUT.."/ref small.png", OUT.."/ref_big.png", OUT.."/ref_bad.png"
local im = Image(48, 32, ColorMode.RGB); for it in im:pixels() do it(app.pixelColor.rgba(it.x * 5, it.y * 7, 120)) end; for y = 0, 31 do im:drawPixel(0, y, app.pixelColor.rgba(255,0,0)) end; im:saveAs(small)
local bi = Image(5000, 4000, ColorMode.RGB); bi:clear(app.pixelColor.rgba(90,160,90)); bi:saveAs(big)
do local f = io.open(bad, "wb"); f:write("not a picture"); f:close() end
T.setMode("object")
for _, v in ipairs({ "front", "side", "top" }) do
  DLG.next = function(d) see("ref_"..v)(d); d:set("path", small); check(d.data.size == 32, v..": small picture 1:1"); paint("ref_"..v.."_live"); d:press("ok") end
  X.refDialog(v); check(props().refs[v] and not err(), v.." reference kept"); paint("ref_"..v)
end
T.setView(180, 0); paint("ref_back"); T.setView(30, 20); paint(); check(not S.refNow, "no picture from an angle")
DLG.next = function(d) d:set("path", bad); check(d.byId.info.o.text:find("ot a picture") or d.byId.info.o.text:find("an't"), "wrong file: "..d.byId.info.o.text); paint(); d:press("cancel") end
X.refDialog("front"); err(); paint(); check(props().refs.front.path == small and S.refNow == nil or S.refNow.ref.path == small, "cancel keeps the old picture")
DLG.next = function(d) d:set("path", OUT.."/none.png"); im:saveAs(OUT.."/none.png"); d:set("path", OUT.."/none.png"); check(d.byId.info.o.text:find("48"), "a file that appeared later is found: "..d.byId.info.o.text); d:press("cancel") end; os.remove(OUT.."/none.png"); X.refDialog("front"); os.remove(OUT.."/none.png"); err()
DLG.next = function(d) d:set("path", big); d:press("ok") end; X.refDialog("front"); T.setView(0, 0); paint("ref_big")
local t0 = os.clock(); for i = 1, 10 do paint() end; print(string.format("     paint with a 5000x4000 reference: %.1f ms", (os.clock() - t0) * 100))
local e = X.refImage(props().refs.front); check(e.img.width <= 1024, "huge picture is shrunk in memory")
DLG.next = function(d) d:press("remove") end; X.refDialog("front"); check(not props().refs.front, "removed")
DLG.next = function(d) d:press("ok") end; X.refDialog("front"); check(S.msg and S.msg:find("icture"), "OK without a picture says so: "..tostring(S.msg)); err()
app.command.Undo(); app.command.Undo(); T.siteChange()

-- export
local function files(b, ...) for _, x in ipairs({...}) do os.remove(b..x) end end
local base = OUT.."/exp model v1.2"
files(base, ".obj", ".mtl", ".png", ".glb", ".gltf", ".stl", ".ply")
DLG.next = function(d) see("export")(d); d:set("path", base..".obj"); d:press("cancel") end; T.export(); check(not app.fs.isFile(base..".obj"), "export: cancel")
for i, x in ipairs({ "glb", "gltf", "obj", "stl", "ply" }) do
  DLG.next = function(d) d:set("fmt", d.byId.fmt.o.options[i]); d:set("path", base); d:press("ok") end; T.export()
  local e1 = err(); if e1 then print("     "..e1) end; check(app.fs.isFile(base.."."..x) and not e1, "export "..x.." (a dot in the name stays)")
end
local before = #alerts; answer = 2
local mark = io.open(base..".png", "wb"); mark:write("mine"); mark:close(); X.exported = {}
DLG.next = function(d) d:set("fmt", d.byId.fmt.o.options[3]); d:set("path", base..".obj"); d:press("ok") end; T.export()
mark = io.open(base..".png", "rb"); check(mark:read("a") == "mine" and #alerts == before + 1, "asks before it replaces files: "..tostring(alerts[#alerts])); mark:close(); answer = 1
DLG.next = function(d) d:set("path", base..".obj"); d:press("ok") end; T.export(); err()
DLG.next = function(d) d:set("path", OUT.."/no such folder/x.obj"); d:press("ok") end; T.export(); e = err(); check(e and e:find("rite"), "folder that is not there: "..tostring(e))

-- import: what was exported, with spaces in the names
n = #S.mesh.faces
local objs = #S.mesh.objects
DLG.next = function(d) see("import")(d); d:press("cancel") end; P.importOBJ(); check(#S.mesh.faces == n, "import: cancel")
DLG.next = function(d) d:set("path", base..".obj"); d:press("ok") end; P.importOBJ(); check(#S.mesh.faces == 2 * n and not err(), "import into the open model: "..tostring(S.msg))
paint("import_second"); T.setView(0, 0)
local iso = app.sprite.width; check(iso == 128, "its picture sits next to the old one: "..iso)
app.command.Undo(); T.siteChange(); check(#S.mesh.faces == n and app.sprite.width == 64, "one undo takes it back")
app.sprite = nil; while #app.sprites > 0 do app.sprites[1]:close() end; T.siteChange()
DLG.next = function(d) d:set("path", base..".obj"); d:press("ok") end; P.importOBJ(); check(app.sprite and #S.mesh.objects == objs and not err(), "import without a sprite")
local img = Image(app.sprite.width, app.sprite.height); img:drawSprite(app.sprite, 1); local cnt = 0; for it in img:pixels() do if it() >> 24 > 0 then cnt = cnt + 1 end end; check(cnt > 100, "its texture came along ("..cnt.." px)"); paint("imported")
for _, bad in ipairs({ "nonsense", "v 1 2\nf 1 2 3\n", "v a b c\nv 0 0 0\nv 1 0 0\nf 1 2 3\n", "f 1 2 3", "v 0 0 0\nv 1 0 0\nv 0 1 0\nvt 0 0\nf 1/9 2/9 3/9\n", "v 0 0 0\nv 1 0 0\nv 0 1 0\nf -1 -2 -9\n", "", ("\0\1\2"):rep(500) }) do
  local f = io.open(OUT.."/bad.obj", "wb"); f:write(bad); f:close()
  DLG.next = function(d) d:set("path", OUT.."/bad.obj"); d:press("ok") end
  local ok, e2 = pcall(P.importOBJ); check(ok, "broken file is no crash: "..tostring(e2 or alerts[#alerts]):sub(1, 80)); err(); paint()
end
DLG.next = function(d) d:set("path", OUT.."/nowhere.obj"); d:press("ok") end; before = #alerts; P.importOBJ(); check(#alerts == before + 1, "missing file: "..alerts[#alerts])

-- a big render: bar, cancel, no timers left
T.buildModel(X.newSprite(64, 64), "sphere", 24, app.pixelColor.rgba(200,80,80)); T.attach(app.sprite, true)
n = #app.sprites
local o = { views = X.BAKE_VIEWS[4], frames = 64, scale = 8, light = X.BAKE_LIGHT[1], smooth = true, colors = X.BAKE_COLORS[3], outline = X.BAKE_OUTLINE[2], lines = true, clean = true, trim = true }
DLG.next = function(d) check(d.opts.title == "Rendering...", "progress window"); DLG.tick(3); see("progress")(d); d:press("cancel") end
X.renderSprites(o); check(#app.sprites == n and S.msg:find("ancel"), "render cancelled")
DLG.next = function(d) for i = 1, 5000 do if not d.open then break end DLG.tick(1) end; check(not d.open, "window closes by itself") end
X.renderSprites(o); check(#app.sprites == n + 1 and #app.sprite.frames == 64, "render finished")
P.close(); check(DLG.running() == 0, "no timer left")
print("ALL DONE")
