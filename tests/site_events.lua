-- Aseprite tells about a new current layer at once, while the panel is still
-- making it; batch mode does not, so the test tells it at the same moment
local L = dofile(app.params.src .. "/../tests/lib_paint.lua")
local X, T = L.X, L.T
L.open(64, 64, "cube", 16); L.paint()
local S = L.S
local told = 0
X.createObjLayer = function(oi)
  local o = S.mesh.objects[oi]
  local l = S.sprite:newLayer()
  app.layer = l; told = told + 1; T.siteChange()   -- no name, no tag yet
  l.name = o.name
  l.properties("pixel3d").obj = o.uid
  l.isVisible = not o.hidden
  local paint = X.paintLayersOf(oi)[1]
  if paint then X.placeBelow(l, paint) end
  return l
end
T.setMode("object")
for i, kind in ipairs { "sphere", "cube", "cone" } do
  T.add(kind); L.paint(); T.siteChange(); L.paint()
  L.check(S.active == i + 1 and S.objSel[i + 1] and not S.objSel[1], kind .. " is selected after adding: " .. tostring(S.active))
  L.check(X.objectOfLayer(app.layer) == i + 1, "and its layer is the current one")
end
S.objSel = { [1] = true }; S.active = 1; X.pushActiveLayer()
X.copyObjects(); X.pasteObjects(); if S.modal then T.key { code = "Enter" } end
L.paint(); T.siteChange(); L.check(S.active == #S.mesh.objects, "a pasted object is selected: " .. S.active .. "/" .. #S.mesh.objects)
X.addPaintLayer(2, "Details"); L.paint(); T.siteChange()
L.check(X.objectOfLayer(app.layer) == 2, "a paint layer goes to its object")
L.check(told >= 4, "told " .. told .. " times")
