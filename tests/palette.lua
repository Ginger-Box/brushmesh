-- models made by the plugin get a usable palette, and models that already have
-- the blank one of script-made sprites do not render black
local SRC = app.params.src .. "/"
local FakeDlg = {}
FakeDlg.__index = function(t,k) if k=="data" then return {} end if k=="bounds" then return Rectangle(0,0,10,10) end return function(self) return self end end
Dialog = function() return setmetatable({}, FakeDlg) end
Timer = function() return { start=function() end, stop=function() end } end
local M = dofile(SRC.."mesh.lua"); local R = dofile(SRC.."render.lua")
local P = dofile(SRC.."panel.lua"); P.init(M,R,{preferences={}}); P._flat = true
local T = P._t(); local X = T.X
local spr = X.newSprite(64, 64)
assert(not X.blankPalette(spr.palettes[1]), "new sprite has a palette"); print("ok  palette of a new model")
local old = Sprite(64, 64, ColorMode.RGB)
T.buildModel(old, "cube", 16, app.pixelColor.rgba(180,170,150)); P.open(); T.attach(old, true)
assert(X.blankPalette(old.palettes[1]), "Aseprite changed: script sprites have a palette now")
local res = X.bakeSprites({ colors = X.BAKE_COLORS[1], views = X.BAKE_VIEWS[1], scale = 1 })
local lit = 0
for it in res.images[2]:pixels() do local v = it(); if app.pixelColor.rgbaA(v) > 0 and app.pixelColor.rgbaR(v) > 60 then lit = lit + 1 end end
assert(lit > 100, "render is black: " .. lit); print("ok  render of a model with a blank palette", lit)
-- default colors of the render dialog: ramps when the painting is not from the palette
local pal = X.newSprite(64, 64)
T.buildModel(pal, "cube", 16, app.pixelColor.rgba(180,170,150)); T.attach(pal, true)
assert(not X.paintedFromPalette(), "a color outside the palette"); print("ok  painted outside the palette")
local c = pal.palettes[1]:getColor(5)
local own = X.newSprite(64, 64)
T.buildModel(own, "cube", 16, c.rgbaPixel); T.attach(own, true)
assert(X.paintedFromPalette(), "a color of the palette"); print("ok  painted from the palette")
assert(X.bakeColorsDefault(nil) == X.BAKE_COLORS[1])
T.attach(pal, true)
assert(X.bakeColorsDefault(nil) == X.BAKE_COLORS[3] and X.bakeColorsDefault(X.BAKE_COLORS[1]) == X.BAKE_COLORS[3])
assert(X.bakeColorsDefault(X.BAKE_COLORS[2]) == X.BAKE_COLORS[2]); print("ok  default colors of the render")
-- after a render the panel offers the way back
local made = X.renderSprites({ colors = X.BAKE_COLORS[2], views = X.BAKE_VIEWS[1], scale = 1 })
app.sprite = made; T.attach(made, true)
local seen = {}
local real = X.drawChoices
X.drawChoices = function(gc, title, rows) seen.title, seen.rows = title, rows; return real(gc, title, rows) end
local img = Image(640, 400, ColorMode.RGB); T.onPaint({ context = img.context })
assert(seen.title:find("ready"), "empty page after a render: " .. tostring(seen.title))
seen.rows[2][3](); assert(app.sprite == pal, "back to the model"); print("ok  the way back after a render")
