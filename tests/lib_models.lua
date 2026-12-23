-- models for looking at rendered sprites
local H = ...
local rgb = app.pixelColor.rgba
local L = {}
function L.character() H.open("empty"); H.character(); H.rig(); H.walk() end
function L.sphere() H.open("empty"); H.add("sphere", "Ball", { seg = 16, rings = 10, r = 12 }, { 0, 0, 0 }, rgb(208,70,72)) end
function L.vase()
  H.open("empty")
  H.add("lathe", "Vase", { seg = 12, wpct = 100, hpct = 100, profile = { {0,0},{5,0},{8,4},{9,9},{6,15},{4,18},{4,21},{6,23} } }, { 0, 0, 0 }, rgb(89,125,206))
  -- a painted band of texels
  local layer = H.T.layerMap()[H.S.mesh.objects[1].uid]
  local img = H.X.celImage(layer, H.spr.frames[1])
  for _, f in ipairs(H.S.mesh.faces) do
    local c = H.M.faceCenter(H.S.mesh, f)
    if c[2] > 4 and c[2] < 9 then H.M.faceTexels(f, function(x, y) if (x + y) % 4 < 2 then img:drawPixel(x, y, rgb(222,238,214)) end end) end
  end
  app.transaction("p", function() H.X.setCelImage(layer, H.spr.frames[1], img) end); H.S.texDirty = true
end
function L.sword()
  H.open("empty")
  H.add("cube", "Blade", { w = 3, h = 22, d = 1 }, { 0, 9, 0 }, rgb(155,173,183))
  H.add("cube", "Guard", { w = 9, h = 2, d = 3 }, { 0, 7, 0 }, rgb(217,160,102))
  H.add("cube", "Grip", { w = 2, h = 6, d = 2 }, { 0, 1, 0 }, rgb(102,57,49))
  H.add("sphere", "Gem", { seg = 6, rings = 4, r = 2 }, { 0, -2, 0 }, rgb(172,50,50))
end
function L.noisy()   -- textured crate: wood grain, 1 px details
  H.open("empty")
  H.add("cube", "Crate", { w = 24, h = 24, d = 24 }, { 0, 0, 0 }, rgb(143,86,59))
  local layer = H.T.layerMap()[H.S.mesh.objects[1].uid]
  local img = H.X.celImage(layer, H.spr.frames[1])
  math.randomseed(3)
  for _, f in ipairs(H.S.mesh.faces) do
    local r = H.M.uvRect(f)
    H.M.faceTexels(f, function(x, y)
      local u, v = x - r.x, y - r.y
      local c = rgb(143,86,59)
      if v % 6 == 0 then c = rgb(102,57,49) elseif math.random() < 0.12 then c = rgb(217,160,102) end
      if u < 2 or v < 2 or u > 21 or v > 21 then c = rgb(69,40,60) end
      img:drawPixel(x, y, c)
    end)
  end
  app.transaction("p", function() H.X.setCelImage(layer, H.spr.frames[1], img) end); H.S.texDirty = true
end
return L
