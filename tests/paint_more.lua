-- alpha and brushes, hover, Shade, Gradient, Pattern, Replace Color,
-- Paint All Alike, tool groups
local L = dofile(app.params.src .. "/../tests/lib_paint.lua")
local X, M, T, check = L.X, L.M, L.T, L.check
local px = app.pixelColor
local RED, BLUE, GREEN, BASE = L.RED, L.BLUE, L.GREEN, L.BASE
local SH = { shiftKey = true }
L.open(); local S, spr = L.S, L.spr
local front, right, top, back, left = L.face(0,0,1), L.face(1,0,0), L.face(0,1,0), L.face(0,0,-1), L.face(-1,0,0)
local function tool(t) S.paintTool = t end
local function rgb(c) return c & 255, (c >> 8) & 255, (c >> 16) & 255, c >> 24 end

-- color alpha: laid over once per stroke, again with the next
L.fg(px.rgba(255, 0, 0, 128)); L.brush(3)
L.drag({ -4.5, 8.5, 8 }, { 4.5, 8.5, 8 }); local r, g, b, a = rgb(L.colorAt(front, { 0.5, 8.5, 8 }))
check(math.abs(r - 217) <= 1 and math.abs(g - 85) <= 1 and a == 255, "half transparent red: " .. r .. " " .. g .. " " .. b)
L.click({ 0.5, 8.5, 8 }); local r2, g2 = rgb(L.colorAt(front, { 0.5, 8.5, 8 })); check(g2 < 50 and r2 > r, "a second stroke adds up")
app.undo(); app.undo(); L.paint()
tool("rect"); L.brush(1); L.drag({ -4.5, 4.5, 8 }, { 4.5, 11.5, 8 }); g = select(2, rgb(L.colorAt(front, { -4.5, 4.5, 8 }))); check(math.abs(g - 85) <= 1, "shapes blend once although their preview is redrawn"); app.undo(); L.paint()
X.testInk = { op = 128 }; tool("draw"); L.fg(px.rgba(255, 0, 0)); L.click({ 0.5, 8.5, 8 }); g = select(2, rgb(L.colorAt(front, { 0.5, 8.5, 8 }))); check(math.abs(g - 85) <= 1, "Aseprite's opacity"); app.undo(); L.paint()
X.testInk = { op = 255, lock = true }; tool("erase"); local clean = L.bytes(); X.testInk = nil; L.click({ 0.5, 8.5, 8 }); X.testInk = { op = 255, lock = true }; tool("draw"); L.brush(3); L.click({ 0.5, 8.5, 8 }); check(L.colorAt(front, { 0.5, 8.5, 8 }) == 0 and L.colorAt(front, { 1.5, 8.5, 8 }) == px.rgba(255, 0, 0), "lock alpha"); X.testInk = nil
app.undo(); app.undo(); L.paint(); check(L.bytes() == clean, "undone")
-- a picture as brush, over the edge
do local im = Image(3, 1); im:drawPixel(0, 0, RED); im:drawPixel(1, 0, BLUE); im:drawPixel(2, 0, px.rgba(0, 255, 0, 0)); L.P._brush = { type = BrushType.IMAGE, image = im, size = 1 }
  L.click({ 7.5, 8.5, 8 }); check(L.colorAt(front, { 6.5, 8.5, 8 }) == RED and L.colorAt(front, { 7.5, 8.5, 8 }) == BLUE and L.inFace(right, BASE) == 256, "image brush keeps its colors"); app.undo(); L.paint() end
L.P._brush = { type = BrushType.LINE, size = 5, angle = 45 }; L.fg(RED); L.click({ 0.5, 8.5, 8 }); check(L.count(RED) == 5 and L.colorAt(front, { 2.5, 10.5, 8 }) == RED, "line brush, 45 degrees"); app.undo(); L.paint()

-- hover shows what a click does
for _, m in ipairs({ { "draw", 4, { 7.5, 15.5, 8 } }, { "erase", 3, { 7.5, 8.5, 8 } }, { "shade", 5, { 7.5, 8.5, 8 } } }) do
  for _, tog in ipairs({ "none", "mirror", "alike" }) do
    tool(m[1]); L.brush(m[2]); L.fg(RED); S[tog] = true
    L.hover(m[3]); local shown = S.brushPreview; local set = {}
    -- the same set and colors a click gives
    local got
    local f0 = X.ghostImage; X.ghostImage = function(f) got = f; return f0(f) end; S.brushPreview = nil; L.paint(); X.ghostImage = f0
    L.click(m[3]); local im, n, seen = L.img(), 0, {}
    for fi, l in pairs(got) do for ti, v in pairs(l) do n = n + 1; seen[ti] = true; if im:getPixel(ti % 64, ti // 64) ~= v then error("hover shows another color") end end end
    local before = Image(64, 64); app.undo(); before = L.img(); local d = 0; for i = 0, 4095 do if im:getPixel(i % 64, i // 64) ~= before:getPixel(i % 64, i // 64) then d = d + 1; if not seen[i] then error("hover left a pixel out") end end end
    check(d == n and n >= m[2]^2 * 0.6, m[1] .. ", " .. tog .. ": hover = click, " .. n .. " pixels"); S[tog] = nil; L.paint()
  end
end
tool("draw"); L.brush(4); L.hover({ 7.5, 15.5, 8 }); L.paint("pm_hover")

-- all alike: 4 sides of a box, each upright; top and bottom; the pencil's corner rule
L.open(128, 128); S, spr = L.S, L.spr
do local vs = S.mesh.verts; for _, v in ipairs(vs) do if v[2] > 8 then v[2] = 24 end end; T.commit("tall"); T.unwrap("fresh"); S.texDirty = true; S.sceneDirty = true; L.paint() end
front, right, top, back, left = L.face(0,0,1), L.face(1,0,0), L.face(0,1,0), L.face(0,0,-1), L.face(-1,0,0)
S.alike = true; tool("draw"); L.brush(1); L.fg(RED); L.click({ 2.5, 20.5, 8 }); L.fg(BLUE); L.click({ 3.5, 20.5, 8 })
check(L.count(RED) == 4 and L.colorAt(right, { 8, 20.5, -2.5 }) == RED and L.colorAt(right, { 8, 20.5, -3.5 }) == BLUE and L.colorAt(back, { -2.5, 20.5, -8 }) == RED and L.colorAt(left, { -8, 20.5, 2.5 }) == RED, "four sides, upright, turned around the box")
check(L.steps() > 0 and L.inFace(top, BASE) == 256, "the top is another form"); local n0 = L.steps(); L.click({ 0.5, 24, 0.5 }); check(L.steps() == n0 + 1 and L.count(BLUE) == 6, "top and bottom are alike")
S.mirror = true; L.fg(GREEN); L.click({ 5.5, 4.5, 8 }); check(L.count(GREEN) == 8, "with the mirror: 8"); S.mirror = false
S.pixelPerfect = true; L.fg(px.rgba(9, 9, 9)); L.down({ -5.5, 10.5, 8 }); L.move({ -4.5, 10.5, 8 }); L.move({ -4.5, 11.5, 8 }); L.move({ -3.5, 11.5, 8 }); L.move({ -3.5, 12.5, 8 }); L.up({ -3.5, 12.5, 8 }); S.pixelPerfect = false
check(L.count(px.rgba(9, 9, 9)) % 4 == 0 and L.inFace(front, px.rgba(9, 9, 9)) == L.inFace(back, px.rgba(9, 9, 9)) and L.inFace(front, px.rgba(9, 9, 9)) < 5, "pixel-perfect corners go on all sides")
S.alike = false; L.fg(RED); L.bg(BLUE); L.key("KeyJ"); check(S.alike, "J"); L.key("KeyJ")
do -- twice as fine pixels on one side
  local f = S.mesh.faces[back]; local r = M.uvRect(f); local w, h = r.w, r.h
  L.open(128, 128); S, spr = L.S, L.spr; back = L.face(0,0,-1); front = L.face(0,0,1); f = S.mesh.faces[back]; r = M.uvRect(f)
  for _, uv in ipairs(f.uv) do uv[1], uv[2] = 80 + (uv[1] - r.x) * 2, 80 + (uv[2] - r.y) * 2 end; T.commit("fine"); L.paint()
  S.alike = true; L.click({ 2.5, 8.5, 8 }); check(L.inFace(back, RED) == 4 and L.inFace(front, RED) == 1, "finer pixels on another side are filled without holes"); S.alike = false
end

-- shade
L.open(); S, spr = L.S, L.spr; front, right, top = L.face(0,0,1), L.face(1,0,0), L.face(0,1,0)
local pal = Palette(6); local greys = { {20,20,24}, {60,60,66}, {110,110,118}, {165,165,172}, {220,220,226}, {200,40,40} }
for i, c in ipairs(greys) do pal:setColor(i-1, Color{ r=c[1], g=c[2], b=c[3] }) end; spr:setPalette(pal)
tool("fill"); L.fg(px.rgba(110,110,118)); L.click({ 0.5, 8.5, 8 }); tool("shade"); L.brush(3); L.drag({ -4.5, 8.5, 8 }, { 4.5, 8.5, 8 }); L.paint()
check(L.colorAt(front, { 0.5, 8.5, 8 }) == px.rgba(165,165,172) and L.inFace(front, px.rgba(165,165,172)) == 36, "one step lighter, once per stroke: " .. L.inFace(front, px.rgba(165,165,172)))
L.click({ 0.5, 8.5, 8 }); check(L.colorAt(front, { 0.5, 8.5, 8 }) == px.rgba(220,220,226), "the next stroke = the next step"); L.click({ 0.5, 8.5, 8 }); check(L.colorAt(front, { 0.5, 8.5, 8 }) == px.rgba(220,220,226), "the lightest stays")
L.click({ 0.5, 8.5, 8 }, SH); L.click({ 0.5, 8.5, 8 }, SH); check(L.colorAt(front, { 0.5, 8.5, 8 }) == px.rgba(110,110,118), "Shift = darker, the same way back")
local c0 = L.colorAt(right, { 8, 8.5, 0.5 }); L.click({ 8, 8.5, 0.5 }, SH); local c1 = L.colorAt(right, { 8, 8.5, 0.5 }); L.click({ 8, 8.5, 0.5 }, SH); local c2 = L.colorAt(right, { 8, 8.5, 0.5 })
local function lum(c) local r, g, b = rgb(c); return r + g + b end
check(c0 == BASE and lum(c1) < lum(c0) and lum(c2) < lum(c1) and (c1 >> 24) == 255, "a color outside of the palette gets a ramp of its own"); L.click({ 8, 8.5, 0.5 }); L.click({ 8, 8.5, 0.5 }); check(L.colorAt(right, { 8, 8.5, 0.5 }) == BASE, "and finds back")
tool("erase"); L.click({ 0.5, 16, 0.5 }); tool("shade"); local t0 = L.bytes(); L.click({ 0.5, 16, 0.5 }); check(L.colorAt(top, { 0.5, 16, 0.5 }) == 0, "transparent stays transparent")
L.down({ 0.5, 4.5, 8 }); L.move({ 4.5, 4.5, 8 }); L.key("Escape"); L.up({ 4.5, 4.5, 8 }); check(L.colorAt(front, { 0.5, 4.5, 8 }) == px.rgba(110,110,118) and not S.stroke, "Esc")

-- gradient
L.fg(RED); L.bg(BLUE); tool("gradient"); L.prefs.gradDither = 4; local n1 = L.steps(); L.drag({ -7.5, 8.5, 8 }, { 7.5, 8.5, 8 })
local nr, nb = L.inFace(front, RED), L.inFace(front, BLUE); check(nr + nb == 256 and math.abs(nr - nb) <= 24 and L.steps() == n1 + 1, "two colors only: " .. nr .. "+" .. nb)
check(L.colorAt(front, { -7.5, 1.5, 8 }) == RED and L.colorAt(front, { 7.5, 1.5, 8 }) == BLUE and L.inFace(right, RED) == 0, "from one to the other, on this side only")
L.drag({ -7.5, 8.5, 8 }, { 8, 8.5, -7.5 }); check(L.inFace(right, RED) > 0 and L.inFace(right, BLUE) > 160 and L.inFace(front, RED) > 160 and L.inFace(top, RED) == 0, "around the edge")
tool("selrect"); L.drag({ -3.5, 4.5, 8 }, { 3.5, 11.5, 8 }); t0 = L.img(); tool("gradient"); L.fg(GREEN); L.drag({ -3.5, 8.5, 8 }, { 3.5, 8.5, 8 }); local out = 0; for k in pairs(X.faceCells(front)) do if L.img():getPixel(k % 65536, k // 65536) ~= t0:getPixel(k % 65536, k // 65536) and not X.selCells()[k] then out = out + 1 end end
check(out == 0 and L.count(GREEN) > 20, "stays in the selection"); L.key("Escape")
L.prefs.gradStyle = "smooth"; L.fg(px.rgba(0,0,0)); L.bg(px.rgba(255,255,255)); L.drag({ -7.5, 8.5, 8 }, { 7.5, 8.5, 8 }); local cols, m = {}, 0; for k in pairs(X.faceCells(front)) do local c = L.img():getPixel(k % 65536, k // 65536); if not cols[c] then cols[c] = true; m = m + 1 end end; check(m > 10 and m <= 33, "smooth: " .. m .. " colors")
L.prefs.gradStyle = "ramp"; L.prefs.gradDither = 0; L.fg(px.rgba(20,20,24)); L.bg(px.rgba(220,220,226)); L.drag({ 0.5, 0.5, 8 }, { 0.5, 15.5, 8 }); for i = 1, 5 do check(L.inFace(front, px.rgba(table.unpack(greys[i]))) >= 32, "palette color " .. i) end
L.prefs.gradStyle = "two"; L.prefs.gradDither = 4; L.click({ 0.5, 8.5, 8 }); check(S.msg:find("Drag"), "a click alone explains itself")
L.bg(px.rgba(0,0,0,0)); L.fg(RED); app.undo(); L.paint(); t0 = L.count(0); L.drag({ -7.5, 8.5, 8 }, { 7.5, 8.5, 8 }); check(L.count(0) == t0 and L.inFace(front, RED) > 100, "to a transparent color: fades into the painting")

-- patterns meet at the edges
L.fg(RED); L.bg(BLUE); tool("pattern"); L.prefs.pattern = "tiles"; L.click({ 0.5, 8.5, 8 }); L.click({ 8, 8.5, 0.5 }); L.click({ 0.5, 16, 0.5 })
local ok = true; for y = 0.5, 15.5 do local a, b = L.colorAt(front, { -7.5, y, 8 }) == BLUE, L.colorAt(right, { 8, y, 6.5 }) == BLUE; if a ~= b then ok = false end end; check(ok, "rows go on around the corner")
for _, p in ipairs(X.PATTERNS) do L.prefs.pattern = p[1]; L.click({ 0.5, 8.5, 8 }, SH); check(L.count(RED) + L.count(BLUE) == 6 * 256 and L.count(BLUE) > 60 and L.count(BLUE) < 900, p[2] .. ": whole object, " .. L.count(BLUE)) end
L.prefs.pattern = "checker"; L.click({ 0.5, 8.5, 8 }, SH); ok = true; for i = -7.5, 7.5 do if (L.colorAt(front, { i, 15.5, 8 }) == RED) ~= (L.colorAt(top, { i, 16, 7.5 }) == RED) then ok = false end end; check(ok, "checker goes on over the edge")
L.prefs.patternBig = true; L.click({ 0.5, 8.5, 8 }); check(L.colorAt(front, { 0.5, 0.5, 8 }) == L.colorAt(front, { 7.5, 7.5, 8 }), "twice as big"); L.prefs.patternBig = nil

-- replace color
L.fg(GREEN); tool("replace"); local nR = L.count(RED); L.click({ -7.5, 0.5, 8 }); check(L.count(GREEN) >= 256 and L.count(RED) + L.count(BLUE) == 6 * 256 - L.count(GREEN), "one color everywhere: " .. L.count(GREEN))
T.setMode("object"); T.add("cube"); S.adjust = nil; T.setMode("paint"); L.paint(); L.fg(px.rgba(1,1,1)); T.commit("x"); L.paint()

-- the shelf: groups, popups, short panels
L.open(); S = L.S
local names = X.shelfTools({ "selrect", "lasso", "draw", "spray", "erase", "line", "rect" }, "rect"); check(table.concat(names, " ") == "selrect draw erase rect", "one button per group, showing the tool in use: " .. table.concat(names, " "))
local function btn(id) L.paint(); for _, h in ipairs(S.hits) do if h.tip and h.x < 26 and h.tip == X.E.TIPS[id] then return { screen = { h.x + 8, h.y + 8 } } end end end
tool("draw"); L.click(btn("line") or btn("rect") or btn("ellipse")); check(S.paintTool == "rect" or S.paintTool == "line", "click = the tool"); L.click(btn(S.paintTool)); check(S.menu and #S.menu.items == 3, "click again = its variants"); L.paint("pm_popup"); S.menu = nil
local p = btn("shade"); local x, y = L.at(p); T.down({ x = x, y = y, button = MouseButton.RIGHT }); T.up({ x = x, y = y, button = MouseButton.RIGHT }); check(S.menu and S.menu.items[1].id == "shade", "right click = variants too"); S.menu = nil
for _, t in ipairs({ { "KeyH", "shade" }, { "KeyP", "pattern" }, { "KeyK", "replace" }, { "KeyS", "selrect" }, { "KeyQ", "lasso" }, { "KeyW", "wand" }, { "KeyV", "movepix" }, { "Digit3", "selface" }, { "KeyB", "draw" }, { "KeyG", "fill" } }) do L.key(t[1]); check(S.paintTool == t[2], t[1] .. " = " .. t[2]) end
L.key("KeyG", SH); check(S.paintTool == "gradient", "Shift+G"); L.key("KeyQ", SH); check(S.paintTool == "selbrush", "Shift+Q")
for _, sz in ipairs({ { 260, 200 }, { 380, 260 }, { 640, 400 } }) do L.W, L.H = sz[1], sz[2]; tool("gradient"); L.paint("pm_" .. sz[1]) ; for _, q in ipairs(L.UI.problems(sz[1], sz[2])) do error(q) end end
T.openMenu("pixels", 100, 22); L.paint("pm_menu"); S.menu = nil
tool("pattern"); T.openMenu("patterns", 30, 42); L.paint("pm_patterns"); S.menu = nil; L.W, L.H = 900, 560
for _, q in ipairs({ "gradient", "bricks", "decal", "wand", "darken", "alike", "deselect", "hue" }) do local f = X.findMatches(X.commands(), q); check(#f > 0, "found: " .. q .. " -> " .. f[1].c.text) end
-- everything has a tip
for _, name in ipairs({ "pixels", "patterns", "gradstyle", "graddither" }) do for _, it in ipairs(X.E.menuItems(name)) do if it ~= "-" and not it.tip and not X.byPrefix(X.MENU_TIPS, it.text) then print("  no tip: " .. it.text) end end end
