-- Test helper for painting tools: a panel with a model, mouse by 3D points.
-- local L = dofile(<tests>/lib_paint.lua)
local SRC = app.params.src .. "/"
local L = { OUT = app.params.out or "/tmp", W = 900, H = 560 }
local FakeDlg = {}
FakeDlg.__index = function(t,k) if k=="data" then return {} end if k=="bounds" then return Rectangle(0,0,10,10) end return function(self) return self end end
Dialog = function() return setmetatable({}, FakeDlg) end
Timer = function() return { start=function() end, stop=function() end } end
local M = dofile(SRC.."mesh.lua"); local R = dofile(SRC.."render.lua")
local P = dofile(SRC.."panel.lua"); L.prefs = { stepsDone = true }
P.init(M, R, { preferences = L.prefs })
local UI = dofile(SRC.."../tests/lib_ui.lua")
local T = P._t(); local X = T.X
L.M, L.R, L.P, L.T, L.X, L.UI = M, R, P, T, X, UI
-- never touch the real clipboard
X.clip = { get = function() return L.clipImg, L.clipSel end, set = function(i) L.clipImg, L.clipSel = i, nil end }
local px = app.pixelColor
L.RED, L.BLUE, L.GREEN, L.BASE = px.rgba(230,60,70), px.rgba(50,90,220), px.rgba(80,190,80), px.rgba(180,170,150)
function L.check(c, m) if not c then error("FAIL: "..m, 2) end print("ok  "..m) end
function L.color(c) return Color { r = c & 255, g = (c>>8)&255, b = (c>>16)&255, a = c>>24 } end
function L.fg(c) app.fgColor = L.color(c) end
function L.bg(c) app.bgColor = L.color(c) end
function L.brush(size, kind) P._brush = { type = kind or BrushType.SQUARE, size = size }; L.S.brush = size end
function L.open(w, h, shape, size)
  local spr = X.newSprite(w or 64, h or 64)
  T.buildModel(spr, shape or "cube", size or 16, L.BASE)
  if not P._state() then P.open() else T.attach(spr, true) end
  L.spr, L.S = spr, P._state()
  L.S.cam.yaw, L.S.cam.pitch, L.S.cam.ortho = 0.7, 0.5, true
  T.setMode("paint"); L.S.sceneDirty = true
  L.brush(1); L.paint()
  return spr
end
function L.paint(name)
  local img = Image(L.W, L.H, ColorMode.RGB)
  local t0 = os.clock()
  if name then T.onPaint({ context = UI.wrap(img.context) }) else P._flat = true; T.onPaint({ context = img.context }); P._flat = false end
  L.ms = (os.clock() - t0) * 1000
  if name then img:saveAs(L.OUT .. "/" .. name .. ".png") end
  if L.S.msg and L.S.msgError then error("panel error: " .. L.S.msg, 2) end
end
function L.ev(x, y, extra) local e = { x = x, y = y, button = MouseButton.LEFT }; for k, v in pairs(extra or {}) do e[k] = v end; return e end
function L.key(code, extra) local e = { code = code }; for k, v in pairs(extra or {}) do e[k] = v end; T.key(e); L.paint() end
-- a point in the view: a 3D point, or { screen = {x, y} }
function L.at(p) if p.screen then return p.screen[1], p.screen[2] end
  local x, y = R.project(L.S.V, p); return 26 + x * L.S.ps, 22 + y * L.S.ps end
function L.hover(p, extra) local x, y = L.at(p); T.move(L.ev(x, y, extra)); L.paint() end
function L.down(p, extra) local x, y = L.at(p); T.move(L.ev(x, y, extra)); T.down(L.ev(x, y, extra)); L.paint() end
function L.move(p, extra) local x, y = L.at(p); T.move(L.ev(x, y, extra)); L.paint() end
function L.up(p, extra) local x, y = L.at(p); T.up(L.ev(x, y, extra)); L.paint() end
function L.click(p, extra) L.down(p, extra); L.up(p, extra) end
function L.drag(a, b, extra) L.down(a, extra)
  if not a.screen and not b.screen then L.move({ (a[1]+b[1])/2, (a[2]+b[2])/2, (a[3]+b[3])/2 }, extra) end
  L.move(b, extra); L.up(b, extra) end
function L.face(nx, ny, nz, oi) for fi, f in ipairs(L.S.mesh.faces) do local n = M.faceNormal(L.S.mesh, f)
  if f.o == (oi or 1) and n[1]*nx + n[2]*ny + n[3]*nz > 0.99 then return fi end end end
function L.img(oi) local l = X.objLayer(oi or 1); return X.celImage(l, X.frameNow()) end
-- the texel under a 3D point of a face
function L.texel(fi, p) local u, v = M.frameToUV(M.faceFrame(L.S.mesh, L.S.mesh.faces[fi]), p); return math.floor(u), math.floor(v) end
function L.colorAt(fi, p) local x, y = L.texel(fi, p); return L.img(L.S.mesh.faces[fi].o):getPixel(x, y) end
function L.count(c, oi) local n = 0; for it in L.img(oi):pixels() do if it() == c then n = n + 1 end end return n end
function L.inFace(fi, c) local n, im = 0, L.img(L.S.mesh.faces[fi].o); for k in pairs(X.faceCells(fi)) do if im:getPixel(k % 65536, k // 65536) == c then n = n + 1 end end return n end
function L.selCount() local s, n = L.spr.selection, 0; if s.isEmpty then return 0 end
  for y = 0, L.spr.height-1 do for x = 0, L.spr.width-1 do if s:contains(x, y) then n = n + 1 end end end return n end
function L.selOn(fi) local n = 0; for k in pairs(X.faceCells(fi)) do if L.spr.selection:contains(k % 65536, k // 65536) then n = n + 1 end end return n end
function L.steps() return L.spr.undoHistory.undoSteps end
function L.bytes(oi) return L.img(oi).bytes end
return L
