-- the PNG the glTF export builds in memory must open as the same picture
local L = dofile(app.params.src .. "/../tests/lib_paint.lua")
local X = L.X
L.open(64, 64, "cube", 16)
local function run(name, w, h, fn)
  local im = Image(w, h, ColorMode.RGB)
  for y = 0, h - 1 do for x = 0, w - 1 do im:drawPixel(x, y, fn(x, y)) end end
  local t = os.clock()
  local s = X.pngBytes(im)
  t = os.clock() - t
  local p = app.params.out .. "/pngb_" .. name .. ".png"
  local f = io.open(p, "wb"); f:write(s); f:close()
  local back = Image { fromFile = p }
  if back.colorMode ~= ColorMode.RGB then
    local spr = Sprite { fromFile = p }; back = Image(w, h, ColorMode.RGB); back:drawSprite(spr, 1); spr:close()
  end
  local bad = 0
  for y = 0, h - 1 do for x = 0, w - 1 do
    local a, b = im:getPixel(x, y), back:getPixel(x, y)
    if a ~= b and (a >> 24 > 0 or b >> 24 > 0) then bad = bad + 1 end
  end end
  L.check(back.width == w and back.height == h and bad == 0, string.format("%s %dx%d: %d wrong, %d bytes, %.2f s", name, w, h, bad, #s, t))
  L.check(t < 2, name .. " is quick")
  os.remove(p)
end
local rgba = app.pixelColor.rgba
run("tiny", 1, 1, function() return rgba(255, 0, 0, 255) end)
run("few", 33, 17, function(x, y) return (x + y) % 3 == 0 and 0 or rgba(x * 7, y * 14, 90, 255) end)
run("pal", 512, 512, function(x, y) return rgba((x // 40) * 20, (y // 40) * 20, 90, x > 300 and 128 or 255) end)
run("many", 300, 257, function(x, y) return rgba(x % 256, y % 256, (x * y) % 256, 255) end)
