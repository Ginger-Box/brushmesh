-- where the panel sits on a fresh Aseprite: beside the palette, which is on the
-- left in the usual layout and on the right in the mirrored one
local SRC = app.params.src .. "/"
local UI = dofile(SRC .. "../tests/lib_ui.lua"); local DLG = dofile(SRC .. "../tests/lib_dialog.lua"); DLG.install(UI)
local P = dofile(SRC.."panel.lua"); local prefs = {}
P.init(dofile(SRC.."mesh.lua"), dofile(SRC.."render.lua"), { preferences = prefs }); local X = P._t().X
local real, layout = app.preferences.general.workspace_layout, nil
local function at(l) app.preferences.general.workspace_layout = l; return X.panelBounds() end
local tl = app.preferences.general.visible_timeline
local ok, err = pcall(function()
  app.preferences.general.visible_timeline = false; local h0 = at("_default_").height
  app.preferences.general.visible_timeline = true; local h1 = at("_default_").height
  assert(h0 - h1 > 100, "an open timeline is not covered: " .. h0 .. " / " .. h1)
  local a = at("_default_"); assert(a.x >= 76 and a.x + a.width >= 1280 - 24, "usual layout: palette left " .. tostring(a))
  local b = at("_mirrored_default_"); assert(b.x <= 24 and b.x + b.width <= 1280 - 65, "mirrored layout: palette right " .. tostring(b))
  assert(a.y == (X.MAC and 38 or 49) and b.y == a.y, "below the brush settings, and the menu bar on Windows: " .. a.y)
  assert(X.bakePreviewHeight(800) == 170 and X.bakePreviewHeight(419) == 149 and X.bakePreviewHeight(200) == 60, "the Render window fits a low screen")
  local c = at("my own"); assert(c.x == a.x, "someone's own layout starts like the usual one")
  prefs.margins = { l = 5, t = 6, r = 7, b = 8 }; local d = at("_default_"); assert(d.x == 5 and d.y == 6, "margins that were set stay")
end)
app.preferences.general.workspace_layout, app.preferences.general.visible_timeline = real, tl
assert(ok, err)
print("ALL DONE")
