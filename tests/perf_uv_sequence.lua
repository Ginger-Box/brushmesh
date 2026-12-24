-- Building a model piece by piece, as people do: shapes of many sizes are
-- added, some are deleted, some grow. How big does the texture get, how much
-- is used, how long does a step take. Pieces that are there never move.
local SRC = app.params.src .. "/"
local FakeDlg = {}
FakeDlg.__index = function(t,k) if k=="data" then return {} end return function(self) return self end end
Dialog = function() return setmetatable({}, FakeDlg) end
Timer = function() return { start=function() end, stop=function() end } end
local M = dofile(SRC.."mesh.lua"); local R = dofile(SRC.."render.lua")
local P = dofile(SRC.."panel.lua"); local prefs = {}; P.init(M,R,{preferences=prefs})
local T = P._t()
local padFull = 0 -- the same, counting the empty pixel between pieces
local full, grew, why = {}, 0, "" -- how full the old texture would have been when it grew
local kinds = { "cube", "cube", "cube", "cylinder", "sphere", "cone", "torus", "pyramid", "plane" }
local sumFill, sumArea, sumTight, nF, worst, total, steps, grown = 0, 0, 0, 0, 0, 0, 0, 0
for seed = 1, 40 do
  math.randomseed(seed)
  local rnd = math.random
  prefs.uvStyle = seed % 4 == 0 and "islands" or nil
  local m, W, H = M.new(), 64, 64
  local sizes = {}
  local function layout()
    local W0, H0 = W, H
    local before = {}
    for _, f in ipairs(m.faces) do if f.uv then before[f] = f.uv; local c = {}; for i, p in ipairs(f.uv) do c[i] = p[1] .. "," .. p[2] end; before[f] = table.concat(c, " ") end end
    local t0 = os.clock()
    local ok, info, nw, nh = T.fitUnwrap(m, { width = W, height = H }, 1, "new")
    local dt = (os.clock() - t0) * 1000
    worst, total, steps = math.max(worst, dt), total + dt, steps + 1
    assert(ok, "fits")
    if nw then assert(nw >= W and nh >= H, "never smaller"); W, H = nw, nh; grown = grown + 1 end
    for f, s in pairs(before) do local c = {}; for i, p in ipairs(f.uv) do c[i] = p[1] .. "," .. p[2] end; assert(table.concat(c, " ") == s, "a piece moved") end
    -- no two faces on the same pixel, all inside
    local used, n = {}, 0
    for fi, f in ipairs(m.faces) do for _, r in ipairs(M.faceCover(f)) do
      assert(r.x >= 0 and r.y >= 0 and r.x + r.w <= W and r.y < H, "inside")
      for x = r.x, r.x + r.w - 1 do local k = r.y * 4096 + x; if not used[k] then used[k] = true; n = n + 1 end end
    end end
    if W * H > W0 * H0 then
      full[#full+1] = n / (W0 * H0); grew = grew + W * H / (W0 * H0)
      why = why .. string.format(" %d%%:%dx%d>%dx%d", n / (W0 * H0) * 100, W0, H0, W, H)
    end
    if W * H > W0 * H0 then
      local u, c = {}, 0
      for _, f in ipairs(m.faces) do for _, r in ipairs(M.faceCover(f)) do for x = r.x, r.x + r.w do for y = r.y, r.y + 1 do
        local k = y * 4096 + x; if not u[k] then u[k] = true; c = c + 1 end end end end end
      padFull = padFull + c / ((W0 + 1) * (H0 + 1))
    end
    return n
  end
  local n
  for step = 1, 14 do
    local what = rnd(10)
    if what <= 8 or #m.objects < 3 then
      local kind = kinds[rnd(#kinds)]
      local o = M.addObject(m, kind)
      local p = M.primDefaults(kind, 16)
      if kind == "cube" then p.w, p.h, p.d = rnd(2, 20), rnd(2, 24), rnd(2, 14) end
      M.addPrimitive(m, kind, ({ 4, 6, 8, 12, 16, 20 })[rnd(6)], o, { step * 30, 0, 0 }, kind == "cube" and p or nil)
    elseif what == 9 then M.deleteObjects(m, { [rnd(#m.objects)] = true })
    else 
      local fi, d = rnd(#m.faces), rnd(2, 8)
      local nrm = M.faceNormal(m, m.faces[fi])
      M.extrude(m, { mode = "face", verts = {}, edges = {}, faces = { [fi] = true } })
      for _, vi in ipairs(m.faces[fi].v) do for a = 1, 3 do m.verts[vi][a] = m.verts[vi][a] + nrm[a] * d end end
    end
    n = layout()
  end
  local c = M.deserialize(M.serialize(m))
  local _, _, tw, th = M.packTight(c, 1, "all", { budget = 0.15 })
  sumFill, sumArea, sumTight, nF = sumFill + n / (W * H), sumArea + W * H, sumTight + (tw or W) * (th or H), nF + 1
  print(string.format("  model %2d: %3d faces  %3dx%-3d fill %2.0f%%   repacked tight %sx%s", seed, #m.faces, W, H, n / (W * H) * 100, tw, th))
  print("     grew:" .. why); why = ""
end
local sum = 0; for _, f in ipairs(full) do sum = sum + f end
print(string.format("  the old texture would have been %.0f%% full (%.0f%% with the empty pixel between pieces) when it grew, growing makes it %.2f x bigger", sum / #full * 100, padFull / #full * 100, grew / #full))
print(string.format("  average fill %.1f%%, texture %.2f x the tight one, grew %d times, step avg %.1f worst %.1f ms", sumFill / nF * 100, sumArea / sumTight, grown, total / steps, worst))
