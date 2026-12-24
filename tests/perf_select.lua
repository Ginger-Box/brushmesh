-- time per frame of the pixel tools (ms)
local L = dofile(app.params.src .. "/../tests/lib_paint.lua")
local X, T = L.X, L.T
local function run(name, n, fn) local t = os.clock(); local worst = 0
  for i = 1, n do local a = os.clock(); fn(i); worst = math.max(worst, os.clock() - a) end
  print(string.format("  %-44s %5.1f avg %5.1f max", name, (os.clock() - t) * 1000 / n, worst * 1000)) end
for _, c in ipairs({ { 128, "cube", 32 }, { 256, "cube", 64 }, { 256, "sphere", 48 } }) do
  L.open(c[1], c[1], c[2], c[3]); local S = L.S; T.frame(); S.cam.dist = S.cam.dist * 0.8; L.paint(); L.W, L.H = 1000, 640; S.sceneDirty = true; L.paint()
  local P = L.P; print(c[2] .. " " .. c[3])
  local function at(i) return { screen = { 380 + i * 7, 300 + i * 3 } } end
  local tag = ""
  P._flat = true
  local function frame() local img = L.im or Image(L.W, L.H, ColorMode.RGB); L.im = img; T.onPaint({ context = img.context }) end
  local function mv(p) local x, y = L.at(p); T.move(L.ev(x, y)); frame() end
  L.im = nil
  run("idle paint", 20, frame)
  S.paintTool = "draw"; L.brush(8); run("hover, 8 px brush", 20, function(i) mv(at(i)) end)
  S.paintTool = "pattern"; run("hover, pattern", 20, function(i) mv(at(i)) end)
  S.paintTool = "shade"; L.down(at(0)); P._flat = true; run("shade stroke", 20, function(i) mv(at(i)) end); L.up(at(20)); P._flat = true
  S.alike = true; S.paintTool = "draw"; L.down(at(0)); P._flat = true; run("8 px stroke, all alike", 20, function(i) mv(at(i)) end); L.up(at(20)); S.alike = false; P._flat = true
  S.paintTool = "gradient"; L.down(at(0)); P._flat = true; run("gradient drag", 20, function(i) mv(at(i)) end); L.up(at(20)); P._flat = true
  S.paintTool = "selrect"; L.down(at(0)); P._flat = true; run("rectangle drag", 20, function(i) mv(at(i)) end); L.up(at(20)); P._flat = true
  print("  selected: " .. L.selCount()); run("idle with selection", 20, frame)
  L.down(at(10)); P._flat = true; run("move pixels", 20, function(i) mv(at(10 + i)) end); L.up(at(30)); P._flat = true
  L.key("Escape"); L.key("KeyA"); P._flat = true; run("orbit, all selected", 10, function() S.cam.yaw = S.cam.yaw + 0.05; S.sceneDirty = true; frame() end)
  L.key("Escape"); P._flat = true; run("orbit, nothing selected", 10, function() S.cam.yaw = S.cam.yaw + 0.05; S.sceneDirty = true; frame() end)
end
