-- renders the sample models at sprite sizes into tests/out/look_*.png
local H = dofile(app.params.src .. "/../tests/lib_rig.lua")
local L = assert(loadfile(app.params.src .. "/../tests/lib_models.lua"))(H)
local LIGHT = { "Scene light (flat facets)", "Smooth light (round parts get gradients)" }
local function bake(o)
  local d = { views = "8 directions", anim = "Only the current frame", pitch = 30, scale = 1, light = 'Sprite light', colors = "Only the model's palette",
    dither = "No dithering", outline = "Outside, darker shade", lines = true, clean = true, trim = true }
  for k, v in pairs(o) do d[k] = v end
  local t = os.clock()
  local r, e = H.X.bakeSprites(d)
  assert(r, e)
  print(string.format("%4dx%-4d %3d img %6.0f ms", r.w, r.h, #r.images, (os.clock() - t) * 1000))
  return r.images
end
for _, m in ipairs({ "character", "sphere", "vase", "sword", "noisy" }) do
  L[m]()
  for _, pal in ipairs({ "db32", "sweet8" }) do
    H.palette(H.PALETTES[pal])
    for _, sc in ipairs({ 0.7, 1, 2 }) do
      local smooth = m == "sphere" or m == "vase"
      local im = bake { scale = sc, dither = smooth and "Dither 4x4" or "No dithering" }
      H.sheet(im, string.format("look_%s_%s_%s.png", m, pal, sc), sc == 2 and 4 or 6, 8)
    end
  end
  if m == "character" then
    H.palette(H.PALETTES.db32)
    H.sheet(bake { views = "4 directions", anim = "All frames", scale = 1 }, "look_walk.png", 6, 8)
  end
end
