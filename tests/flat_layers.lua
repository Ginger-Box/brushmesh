-- drawing in 2D on a model with paint layers: it lands on the active layer only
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


local spr = model(); view(0, 0)
local base0 = img(1).bytes
local top = X.addPaintLayer(1, "Details")
paint()
local function layerCount(l, c) local n, cel = 0, l:cel(X.curFrame()); if cel then for it in cel.image:pixels() do if it() == c then n = n + 1 end end end return n end
local flat, link = open()
draw(flat, function(im) for x = 6, 9 do im:drawPixel(x, 8, RED) end end); put()
check(layerCount(top, RED) == 4, "the drawing is on the paint layer: " .. layerCount(top, RED))
check(img(1).bytes == base0, "the object's own layer is untouched")
draw(flat, function(im) im:drawPixel(6, 8, 0) end); F.apply(link); paint()
check(layerCount(top, RED) == 3 and img(1).bytes == base0, "taking a pixel back in the drawing")
drop(link)
-- shading on top, then a new drawing under it: the flat picture shows both, the paint goes under
local n0 = #X.layerStack(1)
for _, c in ipairs(X.commands()) do if c.text == "Shade for Me" then c.action(); break end end
paint(); check(#X.layerStack(1) == n0 + 1, "Shading layer added")
X.setPaintLayer(top); paint()
local flat, link = open()
draw(flat, function(im) im:drawPixel(12, 12, BLUE) end); put()
check(layerCount(top, BLUE) == 1 and img(1).bytes == base0, "under the shading, on the active layer")
app.command.Undo(); paint(); check(layerCount(top, BLUE) == 0, "one undo")
