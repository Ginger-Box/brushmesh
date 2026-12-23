-- UV layouts of many models: a contact sheet (tests/out/uv_gallery_*.png),
-- fill rate and time. Look at the pictures: the layout is painted on by hand.
local SRC = app.params.src .. "/"
local OUT = app.params.out or "/tmp"
local FakeDlg = {}
FakeDlg.__index = function(t,k) if k=="data" then return {} end return function(self) return self end end
Dialog = function() return setmetatable({}, FakeDlg) end
Timer = function() return { start=function() end, stop=function() end } end
local M = dofile(SRC.."mesh.lua"); local R = dofile(SRC.."render.lua")
local P = dofile(SRC.."panel.lua"); local prefs = {}; P.init(M,R,{preferences=prefs})
local T = P._t()

local function prim(kind, size, params) return function(m, at)
  local o = M.addObject(m, kind)
  return M.addPrimitive(m, kind, size or 16, o, at or {0,0,0}, params), o
end end
local function box(m, name, w, h, d, at)
  local o = M.addObject(m, name)
  local p = M.primDefaults("cube", 16); p.w, p.h, p.d = w, h, d
  M.addPrimitive(m, "cube", 16, o, at or {0,0,0}, p); return o
end
local function character(m)
  box(m, "Head", 8, 8, 8, {0,24,0}); box(m, "Body", 8, 12, 4, {0,12,0})
  box(m, "ArmL", 4, 12, 4, {6,12,0}); box(m, "ArmR", 4, 12, 4, {-6,12,0})
  box(m, "LegL", 4, 12, 4, {2,0,0}); box(m, "LegR", 4, 12, 4, {-2,0,0})
end
local function bevelBox(w) return function(m)
  local o = box(m, "Bevel", 16, 16, 16)
  local keys = {}
  for _, f in ipairs(m.faces) do for k = 1, #f.v do keys[M.ekey(f.v[k], f.v[k % #f.v + 1])] = true end end
  M.bevel(m, keys, w)
end end
local function lathe(profile, seg) return function(m)
  local o = M.addObject(m, "Lathe"); M.addPrimitive(m, "lathe", 16, o, {0,0,0}, { profile = profile, seg = seg, hpct = 100, wpct = 100 })
end end
local mixed = { "sphere","cylinder","torus","cone","pyramid","cube","plane" }

local models = {
  { "cube8", { prim("cube", 8) } }, { "cube16", { prim("cube") } }, { "cube32", { prim("cube", 32) } },
  { "plane", { prim("plane") } },
  { "cyl8", { prim("cylinder", 8) } }, { "cyl16", { prim("cylinder") } }, { "cyl32", { prim("cylinder", 32) } },
  { "sph8", { prim("sphere", 8) } }, { "sph16", { prim("sphere") } }, { "sph32", { prim("sphere", 32) } },
  { "cone16", { prim("cone") } }, { "cone32", { prim("cone", 32) } },
  { "pyr16", { prim("pyramid") } }, { "pyr32", { prim("pyramid", 32) } },
  { "tor16", { prim("torus") } }, { "tor32", { prim("torus", 32) } },
  { "vase", { lathe({{4,0},{7,4},{7,10},{3,16},{5,20}}, 8) } }, { "bottle", { lathe({{6,0},{6,14},{2,18},{2,24}}, 12) } },
  { "bevel2", { bevelBox(2) } }, { "bevel4", { bevelBox(4) } },
  { "character", { character }, whole = true },
  { "char_incr", { function(m) box(m,"Head",8,8,8,{0,24,0}) end, function(m) box(m,"Body",8,12,4,{0,12,0}) end,
     function(m) box(m,"ArmL",4,12,4,{6,12,0}) end, function(m) box(m,"ArmR",4,12,4,{-6,12,0}) end,
     function(m) box(m,"LegL",4,12,4,{2,0,0}) end, function(m) box(m,"LegR",4,12,4,{-2,0,0}) end } },
  { "mixed_incr", (function() local t = {}; for i, k in ipairs(mixed) do t[i] = function(m) prim(k)(m, {i*40,0,0}) end end return t end)() },
  { "mixed_new", { function(m) for i, k in ipairs(mixed) do prim(k)(m, {i*40,0,0}) end end } },
  { "house", { function(m) box(m,"Walls",32,20,24); box(m,"Roof",36,4,28,{0,20,0}); box(m,"Chimney",4,10,4,{10,24,0}); box(m,"Door",6,12,1,{0,0,12}); box(m,"Win",5,5,1,{8,8,12}); box(m,"Win",5,5,1,{-8,8,12}) end } },
  { "tower", { function(m) prim("cylinder",24)(m); prim("cone",28)(m,{0,24,0}); box(m,"Door",6,10,2,{0,0,12}) end } },
}
local lab = {}
local function draw(m, W, H, z)
  local img = Image(W*z, H*z, ColorMode.RGB)
  local gc = img.context
  gc.antialias = false
  gc.color = Color{r=30,g=30,b=36}; gc:fillRect(Rectangle(0,0,W*z,H*z))
  local nO = #m.objects
  for fi, f in ipairs(m.faces) do
    local hue = ((f.o-1) * 137) % 360
    local n = M.faceNormal(m, f)
    local lum = 0.45 + 0.2 * n[2] + 0.12 * n[1] + 0.05 * n[3]
    for _, r in ipairs(M.faceCover(f)) do gc.color = Color{h=hue,s=0.45,l=lum*0.62}; gc:fillRect(Rectangle(r.x*z,r.y*z,r.w*z,r.h*z)) end
  end
  for fi, f in ipairs(m.faces) do
    gc.color = Color{r=235,g=235,b=235}; gc:beginPath()
    for k, uv in ipairs(f.uv) do if k==1 then gc:moveTo(uv[1]*z,uv[2]*z) else gc:lineTo(uv[1]*z,uv[2]*z) end end
    gc:closePath(); gc:stroke()
  end
  return img
end
local function fill(m, W, H)
  local c, n = {}, 0
  for _, f in ipairs(m.faces) do for _, r in ipairs(M.faceCover(f)) do for x = r.x, r.x+r.w-1 do
    local k = r.y*4096+x; if not c[k] then c[k] = true; n = n + 1 end end end end
  return n / (W*H), n
end
local Z = 3
for _, variant in ipairs({ { "", {} }, { "_isl", { uvStyle = "islands" } }, M.packTight and { "_tight", {}, true } or nil }) do
  prefs.uvStyle = variant[2].uvStyle
  local sheets, x, y, rowH = {}, 4, 4, 0
  local sheet = Image(1400, 1500, ColorMode.RGB); sheet:clear(app.pixelColor.rgba(90,90,100))
  print("== variant " .. (variant[1] == "" and "default (add to a 64x64 texture)" or variant[1]))
  local sumF, nF = 0, 0
  for _, e in ipairs(models) do
    local m = M.new(); local W, H = 64, 64
    local tmax = 0
    local ok = true
    for _, step in ipairs(e[2]) do
      step(m)
      local t0 = os.clock()
      local o, info, nw, nh = T.fitUnwrap(m, { width = W, height = H }, 1, "new")
      tmax = math.max(tmax, (os.clock()-t0)*1000)
      ok = ok and o; if nw then W, H = nw, nh end
    end
    if variant[3] then
      local t0 = os.clock()
      local o, _, w, h = M.packTight(m, 1, "fresh")
      tmax = (os.clock()-t0)*1000
      if o then W, H = w, h end
    end
    local fr, n = fill(m, W, H)
    sumF, nF = sumF + fr, nF + 1
    print(string.format("  %-11s %4d faces  %3dx%-3d  fill %3.0f%%  %6.1f ms%s", e[1], #m.faces, W, H, fr*100, tmax, ok and "" or "  DID NOT FIT"))
    if ok then
      local img = draw(m, W, H, Z)
      if x + img.width > sheet.width then x = 4; y = y + rowH + 6; rowH = 0 end
      sheet:drawImage(img, Point(x, y)); x = x + img.width + 6; rowH = math.max(rowH, img.height)
    end
  end
  print(string.format("  average fill %.1f%%", sumF/nF*100))
  sheet:saveAs(OUT .. "/uv_gallery" .. variant[1] .. ".png")
end
-- big models
prefs.uvStyle = nil
print("== speed on big models")
for _, n in ipairs({ 5, 20, 60 }) do
  local m, W, H, worst, sum = M.new(), 64, 64, 0, 0
  for i = 1, n do
    prim(mixed[(i - 1) % #mixed + 1], 16)(m, { i * 20, 0, 0 })
    local t0 = os.clock()
    local ok, info, nw, nh = T.fitUnwrap(m, { width = W, height = H }, 1, "new")
    local dt = (os.clock() - t0) * 1000
    if nw then W, H = nw, nh end
    worst, sum = math.max(worst, dt), sum + dt
  end
  local f1 = fill(m, W, H)
  local t0 = os.clock(); local ok, _, w, h = M.packTight(m, 1, "all"); local t1 = os.clock()
  local ok2, _, w2, h2 = M.packTight(m, 1, "fresh"); local t2 = os.clock()
  print(string.format("  %2d objects %5d faces: add avg %.1f worst %.1f ms, %dx%d fill %.0f%% | pack tight %.0f ms %dx%d | unfold again tight %.0f ms %dx%d fill %.0f%%",
    n, #m.faces, sum / n, worst, W, H, f1 * 100, (t1 - t0) * 1000, w, h, (t2 - t1) * 1000, w2, h2, fill(m, w2, h2) * 100))
end
