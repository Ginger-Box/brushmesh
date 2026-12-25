-- The sprite baker against the slower one it replaced (lib_bake_ref.lua):
-- every pixel must be the same, with any options.
local SRC = app.params.src .. "/"
local HERE = app.params.test:match("^(.*[/\\])")
local M = dofile(SRC.."mesh.lua"); local R = dofile(SRC.."render.lua"); local Ref = dofile(HERE.."lib_bake_ref.lua")
math.randomseed(5)
local TW, TH = 48, 48
local tex = { w = TW, h = TH, pix = {} }
for i = 1, TW * TH do
  local c = math.random(3) == 1 and R.rgba(math.random(0, 255), math.random(0, 255), math.random(0, 255)) or R.rgba(180, 90, 60)
  tex.pix[i] = math.random(12) == 1 and 0 or c
end
local function model()
  local m = { verts = {}, faces = {}, objects = { { name = "A", uid = 1 }, { name = "B", uid = 2 }, { name = "C", uid = 3 } } }
  for o = 1, 3 do
    local nu, nv, r = math.random(4, 12), math.random(2, 6), math.random(2, 12)
    local cx, cy, cz, sx = math.random(-10, 10), math.random(-10, 10), math.random(-10, 10), math.random() < 0.4 and 0.08 or 1
    local n0 = #m.verts
    for j = 0, nv do for i = 0, nu - 1 do
      local a, b = i / nu * math.pi * 2, j / nv * math.pi
      m.verts[#m.verts+1] = { cx + sx * r * math.sin(b) * math.cos(a), cy - r * math.cos(b), cz + r * math.sin(b) * math.sin(a) }
    end end
    for j = 0, nv - 1 do for i = 0, nu - 1 do
      local i2 = (i + 1) % nu
      local x, y, w = math.random(0, 40), math.random(0, 40), math.random(1, 7)
      m.faces[#m.faces+1] = { o = o, v = { n0+j*nu+i+1, n0+j*nu+i2+1, n0+(j+1)*nu+i2+1, n0+(j+1)*nu+i+1 },
        uv = math.random(9) > 1 and { {x,y}, {x,y+w}, {x+w,y+w}, {x+w,y} } or nil }
    end end
  end
  return m
end
local pal = { {0,0,0}, {60,20,20}, {120,50,40}, {180,90,60}, {230,150,90}, {255,255,255}, {40,60,120}, {90,130,200}, {120,120,120} }
local function pick(...) local t = { ... }; return t[math.random(select("#", ...))] end
local bad, n, tr, tn = 0, 0, 0, 0
for round = 1, 60 do
  local mesh = model()
  local w, h, k = math.random(40, 110), math.random(40, 110), pick(0.5, 1, 1.7, 3)
  local mode, ss, smooth = pick("pal", "ramp", "none"), pick(2, 4, 4), math.random(2) == 1
  local function opts(L) return { ss = ss, smooth = smooth,
    match = mode == "pal" and L.paletteMatcher(pal) or mode == "ramp" and L.rampMatcher() or nil } end
  local oa, ob = opts(Ref), opts(R)
  -- several frames through one buffer: nothing of the last may be left
  for f = 1, 3 do
    local V = R.setup({ yaw = math.random() * 6.3, pitch = math.random() * 1.5, target = {0,0,0}, dist = 100, fov = 1, ortho = true }, 2, 2)
    V.k, V.w, V.h, V.ox, V.oy = k, w, h, math.random(0, w) + 0.5, math.random(0, h)
    local set = { dither = pick(0, 2, 4), clean = pick(true, false), lines = pick(true, false), corners = pick(true, false),
      outline = pick("outside", "inside", false, "outside"), outlineColor = pick(false, false, 0xff0000ff),
      anchor = { {3, 4}, {1, 9}, {0, 0} }, light = math.random(5) > 1 and R.spriteLight(V, 1) or false }
    for key, v in pairs(set) do oa[key] = v or nil; ob[key] = v or nil end
    local st = { mesh = mesh, MeshLib = M, hidden = pick({}, { [2] = true }), texOf = function() return tex end }
    local t0 = os.clock(); local a, ax0, ay0, ax1, ay1 = Ref.bakeFrame(st, V, oa)
    local t1 = os.clock(); local b, bx0, by0, bx1, by1 = R.bakeFrame(st, V, ob)
    tr, tn = tr + t1 - t0, tn + os.clock() - t1
    n = n + 1
    local diff = (a == nil) ~= (b == nil) or ax0 ~= bx0 or ay0 ~= by0 or ax1 ~= bx1 or ay1 ~= by1
    if a and b then for i = 1, w * h do if (a[i] or 0) ~= (b[i] or 0) then diff = true break end end end
    if diff then bad = bad + 1; print("FAIL round", round, f, ss, smooth, mode, set.outline) end
  end
end
print(string.format("     %d pictures: %.0f ms before, %.0f ms now", n, tr * 1000, tn * 1000))
if bad > 0 then error(bad .. " pictures differ") end
print("ALL DONE")
