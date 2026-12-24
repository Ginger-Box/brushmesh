-- the paint features together: layers, shading, selection, stickers; draws the UI at three sizes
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
  if save then img:resize(CW*2, CH*2); img:saveAs(OUT.."/comb_"..save..".png")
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


local spr = model("cube", 64, 16)
T.setMode("object"); T.add("sphere"); X.dropEdits(); S.adjust = nil; T.setMode("paint")
for _, c in ipairs(X.commands()) do if c.text == "Shade for Me" then c.action(); break end end
X.setPaintLayer(X.addPaintLayer(1, "Details")); S.active = 1; T.frame(); paint("a")
X.useTool("selrect"); X.selectAllPixels(); paint("b")
key("Escape"); X.useTool("gradient"); paint("c")
CW, CH = 640, 330; paint("small"); CW, CH = 420, 300; paint("tiny"); CW, CH = 900, 520
T.openMenu("brush", 200, 22); paint("menu_brush"); S.menu = nil
T.openMenu("layer", 200, 22); paint("menu_layer"); S.menu = nil
check(not S.msgError, "no error on the way")
-- every key of Paint does one thing, and nothing breaks
for _, k in ipairs({ "A","B","C","D","E","F","G","H","I","J","K","L","M","N","O","P","Q","R","S","T","U","V","W","X","Y","Z" }) do
  for _, sh in ipairs({ false, true }) do
    T.setMode("paint"); S.msgError = nil; key("Key"..k, { shiftKey = sh or nil }); 
    if S.msgError then error("FAIL key "..k) end
    S.menu, S.find, S.help, S.msg = nil, nil, nil, nil; S.paintTool = "draw"
    if app.sprite ~= spr then local l = S.flatLink; F.cancel(l); pcall(drop, l); app.sprite = spr; T.siteChange(); paint() end
  end
end
print("ok  every letter key of Paint")
