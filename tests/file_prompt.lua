-- Aseprite opens a picture as a tab and may ask for permission in the middle:
-- the panel gets repaints, site changes and timers before it has the picture.
-- Batch mode does none of it, so the test does it at the same moment
local L = dofile(app.params.src .. "/../tests/lib_paint.lua")
local X, T, S = L.X, L.T
L.open(64, 64, "cube", 16); L.paint(); S = L.S
local dir = app.params.out .. "/"
local pic = Image(32, 48, ColorMode.RGB); pic:clear(Color { r = 40, g = 200, b = 120 }); pic:saveAs(dir .. "fp_ref.png")
local real, asked, deep, worst, refuse = Image, 0, 0, 0, false
local function prompt()
  asked = asked + 1; deep = deep + 1; worst = math.max(worst, deep)
  if deep > 3 then deep = deep - 1; error("asked again and again") end
  local tab = Sprite(8, 8); app.sprite = tab
  T.siteChange(); L.paint(); X.runDeferred(); L.paint()
  L.check(S.mesh ~= nil and S.sprite ~= tab, "the panel stays on the model while Aseprite asks")
  tab:close(); deep = deep - 1
  if refuse then error("no access") end
end
function Image(a, ...)
  if type(a) == "table" and a.fromFile then prompt() end
  return real(a, ...)
end
local model = S.sprite
-- a saved model with a reference: seen for the first time in a repaint
X.refSave("front", { path = dir .. "fp_ref.png", size = 48, x = 0, y = 24, op = 60, over = false })
X.setView(0, 0); L.paint()
L.check(asked == 0, "nothing is read inside a repaint")
X.runDeferred(); L.paint(); L.paint()
L.check(asked == 1 and worst == 1, "asked once: " .. asked)
L.check(S.refNow and S.refNow.e.h == 48, "the picture is there")
L.check(app.sprite == model, "back on the model's tab")
-- refused: said once, not asked again by itself
S.refImgs = nil; refuse = true; asked = 0
for _ = 1, 4 do L.paint(); X.runDeferred(); S.msg, S.msgErr = nil, nil end
L.check(asked == 1 and not S.refNow, "refused: asked once: " .. asked)
L.check(S.mesh and #S.mesh.faces > 0, "the model is untouched")
Image = real
os.remove(dir .. "fp_ref.png")
