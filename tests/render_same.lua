-- The viewport rasterizer against the one it replaced (lib_render_ref.lua):
-- the same faces, texels, depth and colors, except where the old one was wrong.
local SRC = app.params.src .. "/"
local HERE = app.params.test:match("^(.*[/\\])")
local OUT = app.params.out or "/tmp"
local M = dofile(SRC.."mesh.lua"); local R = dofile(SRC.."render.lua"); local Ref = dofile(HERE.."lib_render_ref.lua")
local function check(c, m) if not c then error("FAIL: "..m, 2) end print("ok  "..m) end
math.randomseed(11)

local TW, TH = 64, 64
local tex = { w = TW, h = TH, pix = {} }
for i = 1, TW * TH do
  local a = i % 97 == 0 and 0 or (i % 53 == 0 and 128 or 255)     -- some see-through texels too
  tex.pix[i] = R.rgba(math.random(0, 255), math.random(0, 255), math.random(0, 255), a)
end
-- a bumpy ball of quads, a box and a loose triangle; whole-pixel UVs
local function model(size)
  local m = M.new(); m.objects = { { name = "A", uid = 1 }, { name = "B", uid = 2 } }
  local nu, nv = 14, 9
  for j = 0, nv do for i = 0, nu - 1 do
    local a, b = i / nu * math.pi * 2, j / nv * math.pi
    local r = size * (0.45 + 0.05 * math.sin(a * 3) * math.sin(b * 2))
    m.verts[#m.verts+1] = { r * math.sin(b) * math.cos(a), size * 0.5 - r * math.cos(b), r * math.sin(b) * math.sin(a) }
  end end
  local function face(o, v, x, y, w, h)
    local uv = { { x, y }, { x, y + h }, { x + w, y + h }, { x + w, y } }
    if #v == 3 then uv[4] = nil end
    m.faces[#m.faces+1] = { o = o, v = v, uv = uv }
  end
  for j = 0, nv - 1 do for i = 0, nu - 1 do
    local i2 = (i + 1) % nu
    face(1, { j*nu+i+1, j*nu+i2+1, (j+1)*nu+i2+1, (j+1)*nu+i+1 }, i * 4, j * 4, 4, 4)
  end end
  local n = #m.verts
  local s = size * 0.3
  for i = 0, 7 do m.verts[#m.verts+1] = { (i & 1) * s + size * 0.55, (i >> 1 & 1) * s, (i >> 2 & 1) * s } end
  for k, q in ipairs({ {1,2,6,5}, {3,7,8,4}, {1,3,4,2}, {5,6,8,7}, {1,5,7,3}, {2,4,8,6} }) do
    face(2, { n+q[1], n+q[2], n+q[3], n+q[4] }, (k - 1) * 10, 40, 10, 10)
  end
  m.verts[#m.verts+1] = { -size, 0, 0 }; m.verts[#m.verts+1] = { -size, size, size * 0.2 }; m.verts[#m.verts+1] = { -size * 0.6, 0, size * 0.4 }
  face(2, { #m.verts - 2, #m.verts - 1, #m.verts }, 0, 50, 12, 12)
  return m
end

local W, H = 180, 130
local A, B = Ref.newBuffers(W, H), R.newBuffers(W, H)
local function chan(p, q) local d = 0; for s = 0, 16, 8 do d = math.max(d, math.abs((p >> s & 255) - (q >> s & 255))) end return d end
-- compares the two pictures; returns the share of pixels that differ
local function compare(V, st)
  Ref.render(A, V, st); R.render(B, V, st)
  local bad, drawn, depthBad, colorBad, crack = 0, 0, 0, 0, 0
  for i = 1, W * H do
    if A.face[i] ~= 0 or B.face[i] ~= 0 then
      drawn = drawn + 1
      if A.face[i] ~= B.face[i] or A.texel[i] ~= B.texel[i] then
        bad = bad + 1
        if B.face[i] == 0 then crack = crack + 1 end
      else
        if math.abs(A.depth[i] - B.depth[i]) > 1e-6 * math.abs(A.depth[i]) + 1e-6 then depthBad = depthBad + 1 end
        if chan(A.color[i], B.color[i]) > 1 then colorBad = colorBad + 1 end
      end
    end
  end
  return bad, drawn, depthBad, colorBad, crack
end

for _, ortho in ipairs({ false, true }) do
  for _, shading in ipairs({ true, false }) do
    for _, size in ipairs({ 0.5, 16, 900 }) do
      local mesh = model(size)
      local bad, drawn, depthBad, colorBad, crack = 0, 0, 0, 0, 0
      for i = 1, 14 do
        local cam = R.newCamera()
        cam.yaw, cam.pitch = math.random() * 6.28, (math.random() - 0.5) * 3
        cam.dist = size * (1.6 + math.random() * 1.5); cam.target = { 0, size * 0.4, 0 }; cam.ortho = ortho
        local V = R.setup(cam, W, H)
        local st = { mesh = mesh, MeshLib = M, tex = tex, shading = shading, sel = { mode = "face", faces = { [5] = true, [130] = true } },
          editing = i % 2 == 0, active = 1, bands = i % 3 == 0 and 4 or 0, sun = i % 4 == 0 and { 1, 2, 0.5 } or nil,
          smooth = ortho and i % 3 == 1, hidden = i % 5 == 0 and { [2] = true } or nil }
        -- (the old one took faces seen at a shallow angle in perspective for
        -- inside-out and darkened them: their color is not compared)
        local b, n, d, c, k = compare(V, st)
        if not ortho then
          c = 0
          for j = 1, W * H do
            local fi = B.face[j]
            if fi ~= 0 and fi == A.face[j] and A.texel[j] == B.texel[j] and math.abs(A.fshade[fi] - B.fshade[fi]) < 1e-9 and chan(A.color[j], B.color[j]) > 1 then c = c + 1 end
          end
        end
        bad, drawn, depthBad, colorBad, crack = bad + b, drawn + n, depthBad + d, colorBad + c, crack + k
      end
      print(string.format("ortho %s shading %s size %s: %d pixels, other face/texel %d, depth %d, color %d, lost %d",
        ortho, shading, size, drawn, bad, depthBad, colorBad, crack))
      check(drawn > 20000 and bad <= drawn * 0.0005 and depthBad == 0 and colorBad == 0, "same picture")
    end
  end
end
