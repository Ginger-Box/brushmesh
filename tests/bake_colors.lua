-- the first render of a ready model on Aseprite's own palette keeps its colors
local SRC = app.params.src .. "/"
local UI = dofile(SRC .. "../tests/lib_ui.lua"); local DLG = dofile(SRC .. "../tests/lib_dialog.lua"); DLG.install(UI)
local P = dofile(SRC.."panel.lua"); local prefs = {}
P.init(dofile(SRC.."mesh.lua"), dofile(SRC.."render.lua"), { preferences = prefs }); local T = P._t(); local X = T.X
local DB32 = { 0x000000,0x222034,0x45283c,0x663931,0x8f563b,0xdf7126,0xd9a066,0xeec39a,0xfbf236,0x99e550,0x6abe30,0x37946e,0x4b692f,0x524b24,0x323c39,0x3f3f74,
  0x306082,0x5b6ee1,0x639bff,0x5fcde4,0xcbdbfc,0xffffff,0x9badb7,0x847e87,0x696a6a,0x595652,0x76428a,0xac3232,0xd95763,0xd77bba,0x8f974a,0x8a6f30 }
local pal = Palette(#DB32); for i, c in ipairs(DB32) do pal:setColor(i - 1, Color(c >> 16, c >> 8 & 255, c & 255)) end
local function near(a, b) return math.abs((a & 255) - (b & 255)) + math.abs((a >> 8 & 255) - (b >> 8 & 255)) + math.abs((a >> 16 & 255) - (b >> 16 & 255)) end
for _, name in ipairs({ "chest", "character", "tree", "house" }) do
  local spr = X.kitSprite(X.readyKit(name), { palette = pal }); P.open(); T.attach(spr, true); X.runDeferred()
  local S = P._state()
  local was, painted = X.bakeColorsDefault(nil), {}
  local tex = Image(spr.width, spr.height, ColorMode.RGB); tex:drawSprite(spr, 1)
  for it in tex:pixels() do local v = it(); if v >> 24 > 0 then painted[v & 0xffffff] = (painted[v & 0xffffff] or 0) + 1 end end
  local strays, all = 0, 0
  local has = {}; for _, c in ipairs(DB32) do has[(c & 255) << 16 | (c & 0xff00) | c >> 16] = true end
  for c, n in pairs(painted) do all = all + n; if not has[c] then strays = strays + n end end
  print(string.format("     %-10s %d of %d px are not in the palette -> %s", name, strays, all, was))
  if strays * 50 > all then assert(was ~= X.BAKE_COLORS[1], name .. " would be recolored") end
  if P.isOpen() then P.close() end; spr:close()
end
print("ALL DONE")
