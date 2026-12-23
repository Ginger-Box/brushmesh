-- shared by the animation and sprite tests: the panel headless, and models
-- built through it (a character of parented boxes, a sphere, a vase, a sword)
local H = {}
H.SRC = app.params.src .. "/"
H.OUT = app.params.out or "/tmp"
NEXT_DATA = nil
local FakeDlg = {}
FakeDlg.__index = function(t,k) if k=="data" then return rawget(t,"_data") end if k=="bounds" then return Rectangle(0,0,10,10) end return function(self, a) return self end end
FakeDlg.__newindex = function(t,k,v) rawset(t,"_set_"..k, v) end
Dialog = function(o) local d = NEXT_DATA or {}; NEXT_DATA = nil; return setmetatable({_data=d}, FakeDlg) end
Timer = function(o) return { start=function() end, stop=function() end } end
local M, R = dofile(H.SRC.."mesh.lua"), dofile(H.SRC.."render.lua")
local P = dofile(H.SRC.."panel.lua")
H.M, H.R, H.P, H.prefs = M, R, P, {}
P.init(M, R, { preferences = H.prefs })
P._flat = true
H.T = P._t()
H.X = H.T.X

function H.check(c, m) if not c then error("FAIL: "..m, 2) end print("ok  "..m) end
function H.near(a, b, e) return math.abs(a - b) < (e or 1e-6) end

function H.open(shape, size)
  local spr = Sprite(64, 64, ColorMode.RGB)
  H.T.buildModel(spr, shape or "empty", size or 8, app.pixelColor.rgba(180,170,150))
  assert(pcall(P.open))
  H.T.attach(spr)
  H.spr, H.S = spr, P._state()
  H.S.active = H.S.mesh.objects[1] and 1 or nil
  return H.S
end

function H.paint(save, w, h)
  local img = Image(w or 900, h or 560, ColorMode.RGB)
  H.T.onPaint({ context = img.context })
  if save then img:saveAs(H.OUT .. "/" .. save) end
  if H.S.msg and H.S.msgError and not H.quiet then print("  ERR:", H.S.msg) end
end
function H.key(code, extra)
  local e = { code = code }
  for k, v in pairs(extra or {}) do e[k] = v end
  H.T.key(e); H.paint()
end
function H.frame(f) app.frame = H.spr.frames[f]; H.T.siteChange(); H.paint() end
function H.obj(name) for i, o in ipairs(H.S.mesh.objects) do if o.name == name then return i end end end
function H.select(...)
  H.S.objSel = {}
  for _, n in ipairs({ ... }) do local oi = H.obj(n); H.S.objSel[oi] = true; H.S.active = oi end
  H.paint()
end
-- a confirmed G / R / S with a given operation
function H.op(op)
  H.key(({ grab = "KeyG", rotate = "KeyR", scale = "KeyS" })[op.kind])
  local m = H.S.modal
  op.center = op.center or m.center
  m.op = op
  H.T.confirm(); H.paint()
end
function H.rotX(deg) H.op { kind = "rotate", axis = { 1, 0, 0 }, ang = math.rad(deg) } end
function H.move(x, y, z) H.op { kind = "grab", move = { x, y, z } } end

function H.fill(oi, color, dots)
  local layer = H.T.layerMap()[H.S.mesh.objects[oi].uid]
  app.transaction("paint", function()
    for _, cel in ipairs(layer.cels) do
      local img = H.X.celImage(layer, cel.frame)
      for it in img:pixels() do if it() >> 24 ~= 0 then it(color) end end
      for _, d in ipairs(dots or {}) do
        for _, f in ipairs(H.S.mesh.faces) do
          if f.o == oi then
            local n = M.faceNormal(H.S.mesh, f)
            if n[1]*d.n[1] + n[2]*d.n[2] + n[3]*d.n[3] > 0.99 then
              local fr = M.faceFrame(H.S.mesh, f)
              for _, p in ipairs(d.p) do
                local u, v = M.frameToUV(fr, p)
                img:drawPixel(math.floor(u), math.floor(v), d.c)
              end
            end
          end
        end
      end
      H.X.setCelImage(layer, cel.frame, img)
    end
  end)
  H.S.texDirty = true
end

function H.add(kind, name, params, place, color, dots)
  H.T.setMode("object")
  H.T.add(kind, params, place)
  local oi = #H.S.mesh.objects
  H.S.mesh.objects[oi].name = name
  H.T.layerMap()[H.S.mesh.objects[oi].uid].name = name
  if color then H.fill(oi, color, dots) end
  return oi
end

local rgb = app.pixelColor.rgba
-- feet on y = 0, looks toward +z ("S" faces you); the left side is +x
function H.character()
  local skin, shirt, pants, shoe, hair, eye = rgb(238,195,154), rgb(91,110,225), rgb(89,86,82), rgb(69,40,60), rgb(102,57,49), rgb(34,32,52)
  local face = { n = {0,0,1}, c = eye, p = { {-1.5,24.5,4}, {1.5,24.5,4}, {-1.5,23.5,4}, {1.5,23.5,4} } }
  local hairs = { { n = {0,1,0}, c = hair, p = {} }, { n = {0,0,-1}, c = hair, p = {} }, { n = {1,0,0}, c = hair, p = {} }, { n = {-1,0,0}, c = hair, p = {} }, { n = {0,0,1}, c = hair, p = {} } }
  for a = -3.5, 3.5 do for b = -3.5, 3.5 do
    table.insert(hairs[1].p, { a, 28, b }); table.insert(hairs[2].p, { a, 24 + b, -4 })
    if b > 0 then table.insert(hairs[3].p, { 4, 24 + b, a }); table.insert(hairs[4].p, { -4, 24 + b, a }) end
    if b > 1 then table.insert(hairs[5].p, { a, 24 + b, 4 }) end
  end end
  table.insert(hairs, face)
  local function shoes(x)
    local d = {}
    for _, n in ipairs({ {0,0,1}, {0,0,-1}, {1,0,0}, {-1,0,0} }) do
      local e = { n = n, c = shoe, p = {} }
      for u = -2, 2, 0.5 do for y = 0.5, 1.5 do table.insert(e.p, { x + (n[1] ~= 0 and n[1] * 1.5 or u * 0.7), y, n[3] ~= 0 and n[3] * 2 or u * 0.9 }) end end
      d[#d+1] = e
    end
    return d
  end
  H.add("cube", "Body", { w = 8, h = 10, d = 5 }, { 0, 10, 0 }, shirt)
  H.add("cube", "Head", { w = 8, h = 8, d = 8 }, { 0, 20, 0 }, skin, hairs)
  H.add("cube", "Arm.L", { w = 3, h = 9, d = 3 }, { 5.5, 11, 0 }, skin)
  H.add("cube", "Arm.R", { w = 3, h = 9, d = 3 }, { -5.5, 11, 0 }, skin)
  H.add("cube", "Leg.L", { w = 3, h = 10, d = 4 }, { 2.5, 0, 0 }, pants, shoes(2.5))
  H.add("cube", "Leg.R", { w = 3, h = 10, d = 4 }, { -2.5, 0, 0 }, pants, shoes(-2.5))
  H.paint()
end

-- parts hang on the body and turn at neck, shoulders and hips
function H.rig()
  H.select("Arm.L", "Arm.R", "Leg.L", "Leg.R"); H.X.setPivot("top")
  H.select("Head"); H.X.setPivot("bottom")
  H.select("Head", "Arm.L", "Arm.R", "Leg.L", "Leg.R", "Body"); H.key("KeyP", { ctrlKey = true })
end

-- 8 frames: contact pose, passing pose, mirrored second half
function H.walk()
  app.transaction("frames", function() for _ = 1, 7 do H.spr:newFrame(1) end end)
  H.frame(1)
  H.S.autoKey = true
  for _, e in ipairs({ { "Leg.L", 30 }, { "Leg.R", -30 }, { "Arm.L", -30 }, { "Arm.R", 30 } }) do H.select(e[1]); H.rotX(e[2]) end
  H.select("Body"); H.move(0, -1, 0)
  H.frame(3)
  H.select("Body"); H.move(0, 1, 0)
  H.S.autoKey = false
  H.X.mirrorCycle()
  H.frame(1)
end

function H.palette(list)
  local pal = Palette(#list + 1)
  pal:setColor(0, Color { r = 0, g = 0, b = 0, a = 0 })
  for i, c in ipairs(list) do pal:setColor(i, Color { r = c >> 16, g = (c >> 8) & 255, b = c & 255 }) end
  H.spr:setPalette(pal)
end
H.PALETTES = {
  db16 = { 0x140c1c, 0x442434, 0x30346d, 0x4e4a4e, 0x854c30, 0x346524, 0xd04648, 0x757161, 0x597dce, 0xd27d2c, 0x8595a1, 0x6daa2c, 0xd2aa99, 0x6dc2ca, 0xdad45e, 0xdeeed6 },
  db32 = { 0x000000, 0x222034, 0x45283c, 0x663931, 0x8f563b, 0xdf7126, 0xd9a066, 0xeec39a, 0xfbf236, 0x99e550, 0x6abe30, 0x37946e, 0x4b692f, 0x524b24, 0x323c39, 0x3f3f74, 0x306082, 0x5b6ee1, 0x639bff, 0x5fcde4, 0xcbdbfc, 0xffffff, 0x9badb7, 0x847e87, 0x696a6a, 0x595652, 0x76428a, 0xac3232, 0xd95763, 0xd77bba, 0x8f974a, 0x8a6f30 },
  pico8 = { 0x000000, 0x1D2B53, 0x7E2553, 0x008751, 0xAB5236, 0x5F574F, 0xC2C3C7, 0xFFF1E8, 0xFF004D, 0xFFA300, 0xFFEC27, 0x00E436, 0x29ADFF, 0x83769C, 0xFF77A8, 0xFFCCAA },
  sweet8 = { 0x1a1c2c, 0x5d275d, 0xb13e53, 0xef7d57, 0x38b764, 0x3b5dc9, 0x94b0c2, 0xf4f4f4 },
}

-- frames of a sprite (or a list of images) side by side, enlarged
function H.sheet(images, name, zoom, cols, bg)
  local w, h = images[1].width, images[1].height
  cols = cols or #images
  local rows = math.ceil(#images / cols)
  local img = Image(w * cols, h * rows, ColorMode.RGB)
  img:clear(bg or rgb(90, 100, 110))
  for i, im in ipairs(images) do img:drawImage(im, Point(((i - 1) % cols) * w, ((i - 1) // cols) * h)) end
  img:resize(img.width * zoom, img.height * zoom)
  img:saveAs(H.OUT .. "/" .. name)
end
return H
