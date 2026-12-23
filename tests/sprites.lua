-- Render Sprites: clean edges, hues from the painted ramp, a fixed anchor,
-- steady dithering, target size, presets, the sheet
local H = dofile(app.params.src .. "/../tests/lib_rig.lua")
local L = assert(loadfile(app.params.src .. "/../tests/lib_models.lua"))(H)
local X, R, check, near = H.X, H.R, H.check, H.near
local rgb = app.pixelColor.rgba
local PALETTE = "Only the model's palette"
local function bake(o)
  local d = { views = "4 directions", anim = "Only the current frame", pitch = 30, scale = 1, light = "Sprite light", colors = PALETTE,
    dither = "No dithering", outline = "No outline", lines = false, clean = true, trim = true }
  for k, v in pairs(o) do d[k] = v end
  local r, e = X.bakeSprites(d)
  assert(r, e)
  return r
end
local function count(img, f) local n = 0; for it in img:pixels() do local p = it(); if p >> 24 ~= 0 and (not f or f(p)) then n = n + 1 end end return n end
local function box(img)
  local x0, y0, x1, y1 = 999, 999, -1, -1
  for it in img:pixels() do if it() >> 24 ~= 0 then x0, y0, x1, y1 = math.min(x0, it.x), math.min(y0, it.y), math.max(x1, it.x), math.max(y1, it.y) end end
  return x0, y0, x1, y1
end

----- edges: a straight view shows the front and nothing of the sides
H.open("empty"); H.palette(H.PALETTES.db32)
local side = {}
for a = -5.5, 5.5 do for y = 0.5, 11.5 do side[#side+1] = { 6, y, a } end end
H.add("cube", "Box", { w = 12, h = 12, d = 12 }, { 0, 0, 0 }, rgb(172,50,50), { { n = {1,0,0}, c = rgb(91,110,225), p = side } })
for _, k in ipairs({ 0.7, 1, 1.5, 2 }) do
  local r = bake { pitch = 0, scale = k, light = "No light" }
  local blue = function(p) return p == rgb(91,110,225) end
  check(count(r.images[1], blue) == 0 and count(r.images[3], blue) == 0, "no slivers of the sides at " .. k)
  local x0, y0, x1, y1 = box(r.images[1])
  local s = math.floor(12 * k + 0.5)
  check(count(r.images[1]) == (x1-x0+1) * (y1-y0+1) and math.abs(x1-x0+1 - s) <= 1, "the front is a clean square of " .. (x1-x0+1))
end
local r = bake { pitch = 0, outline = "Outside, darker shade" }
check(count(r.images[1]) == 144 + 48, "the outline is one pixel wide, once around")

----- hues: skin stays skin, blue stays blue, in every palette
H.open("empty")
for name, pal in pairs(H.PALETTES) do
  local list = {}
  for i, c in ipairs(pal) do list[i] = { c >> 16, (c >> 8) & 255, c & 255 } end
  local match = R.paletteMatcher(list)
  local worst = 0
  for _, c in ipairs(list) do
    local L0, a0, b0 = R.oklab(c[1], c[2], c[3])
    local prev = -1
    for s = 0.3, 1.3, 0.05 do
      local p = match(rgb(c[1], c[2], c[3]), s)[1]
      local L1, a1, b1 = R.oklab(p & 255, (p >> 8) & 255, (p >> 16) & 255)
      assert(L1 >= prev - 1e-9, "more light is never darker: " .. name)
      prev = L1
    end
    assert(match(rgb(c[1], c[2], c[3]), 1)[1] == rgb(c[1], c[2], c[3]), "palette colors stay themselves in plain light")
  end
end
check(true, "ramps get lighter with light and keep the painted color in the middle")
local db = {}
for i, c in ipairs(H.PALETTES.db32) do db[i] = { c >> 16, (c >> 8) & 255, c & 255 } end
local m = R.paletteMatcher(db)
check(m(rgb(238,195,154), 0.8)[1] == rgb(217,160,102), "skin in shade is tan, not grey or olive")
check(m(rgb(217,87,99), 0.7)[1] == rgb(172,50,50), "pink-red in shade is red")

----- the anchor: feet on the same pixel in all directions and frames
H.palette(H.PALETTES.db32)
L.character(); H.palette(H.PALETTES.db32)
r = bake { views = "8 directions", anim = "All frames" }
check(#r.images == 64 and #r.tags == 8 and r.tags[1].name == "S", "8 directions x 8 frames")
for i, im in ipairs(r.images) do assert(im.width == r.w and im.height == r.h) end
check(r.pivot.x > 0 and r.pivot.x < r.w and r.pivot.y > r.h / 2 and r.pivot.y <= r.h, "origin inside the frame, near the feet")
H.frame(3)   -- standing: soles flat on the ground (a tilted sole shows only its corner from the side)
local side4 = bake { views = "4 directions", pitch = 0 }
local lo, hi = 999, -1
for _, im in ipairs(side4.images) do local _, _, _, y1 = box(im); lo, hi = math.min(lo, y1), math.max(hi, y1) end
check(lo == hi, "the lowest pixel is on the same row in every direction")
-- eyes survive at small sizes: dark pixels on the face
local eyes = function(p) return p == rgb(34,32,52) end
for _, k in ipairs({ 0.7, 1, 2 }) do
  check(count(bake({ views = "4 directions", scale = k, light = "No light" }).images[1], eyes) >= 2, "eyes are there at " .. k)
end

H.frame(1)

----- tags of the model become one tag per direction
local t = H.spr:newTag(1, 8); t.name = "walk"
r = bake { anim = "All frames" }
check(#r.tags == 4 and r.tags[1].name == "walk S" and r.tags[2].from == 9 and r.tags[2].to == 16, "tags: walk S, walk W, ...")

----- target size
for _, s in ipairs({ 16, 24, 32, 48, 64 }) do
  r = bake { views = "8 directions", anim = "All frames", size = "Fit " .. s .. "x" .. s, outline = "Outside, darker shade" }
  local big, edge = 0, 0
  for _, im in ipairs(r.images) do local x0, y0, x1, y1 = box(im); big = math.max(big, x1-x0+1, y1-y0+1) end
  check(r.w == s and r.h == s and big <= s and big >= s * 0.85, string.format("fits %d: biggest drawing %d px", s, big))
end

----- preview: one direction with its frames; the first image for one frame
check(#bake({ anim = "All frames", previewOnly = true, previewAll = true, previewView = 2 }).images == 8, "preview plays one direction")
check(#bake({ anim = "All frames", previewOnly = true }).images == 1, "preview of one frame")

----- a sheet and the sprite with an origin
NEXT_DATA = { ok = true, views = "4 directions", anim = "All frames", pitch = 30, scale = "1", light = "Sprite light", colors = PALETTE,
  outline = "No outline", trim = true, layout = "One sheet (a row per direction)" }
local model = H.spr
local out = X.renderSprites()
check(#out.frames == 1 and out.width == out.gridBounds.width * 8 and out.height == out.gridBounds.height * 4, "sheet: 8 columns, 4 rows, cells as the grid")
app.sprite = model; H.T.siteChange()
NEXT_DATA = { ok = true, views = "4 directions", anim = "All frames", pitch = 30, scale = "1", light = "Sprite light", colors = PALETTE,
  outline = "No outline", trim = true, layout = "Frames with tags" }
out = X.renderSprites()
check(#out.frames == 32 and #out.tags == 4 and out.slices[1].pivot, "frames: tags and an origin slice")
app.sprite = model; H.T.siteChange()

----- presets name real views, and every kind of view works
for _, p in ipairs(X.BAKE_PRESETS) do
  assert(#bake({ views = X.BAKE_VIEWS[p[2].views], pitch = p[2].pitch }).images > 0)
end
r = bake { views = "Side view (faces right)", pitch = 0, light = "No light" }
local cx, n = 0, 0
for it in r.images[1]:pixels() do if it() == rgb(34,32,52) then n = n + 1 end end
check(#r.images == 1 and r.tags[1].name == "E", "side view: one direction, facing right")
check(#bake({ views = "Turntable (smooth spin)", frames = 12 }).images == 12, "turntable")
check(#bake({ views = "Current view", pitch = 89 }).images == 1, "from above")

----- dithering does not swim: a sliding ball is the same drawing, moved
L.sphere(); H.palette(H.PALETTES.db32)
app.transaction("frames", function() for _ = 1, 5 do H.spr:newFrame(1) end end)
H.S.autoKey = true
H.frame(1); H.select("Ball"); H.move(-3, 0, 0)
H.frame(6); H.select("Ball"); H.move(8.7, 0, 0)
H.S.autoKey = false
r = bake { views = "4 directions", anim = "All frames", dither = "Dither 4x4" }
local function crop(im) local x0, y0, x1, y1 = box(im); return Image(im, Rectangle(x0, y0, x1-x0+1, y1-y0+1)) end
local same, moved = true, false
for i = 2, 6 do
  if not crop(r.images[i]):isEqual(crop(r.images[1])) then same = false end
  if box(r.images[i]) ~= box(r.images[1]) then moved = true end
end
check(moved and same, "the ball moves, its shading and dithering stay the same")
r = bake { views = "4 directions", anim = "All frames", dither = "Dither 4x4", steady = false }
check(#r.images == 24, "works with free motion too")
print("ALL DONE")
