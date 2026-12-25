-- Brushmesh: the 3D viewport.
--
-- A title-less, non-modal dialog laid exactly over Aseprite's editor area, so
-- the tool bar, palette, timeline and tabs stay usable around it. It holds a
-- single canvas; the whole UI (header, tool shelf, outliner, gizmo, status
-- bar, menus, tooltips) is drawn inside that canvas with Aseprite's own theme
-- pieces, so it looks like part of Aseprite. No dialog widget is modified at
-- runtime, so the window never re-lays itself out.
--
-- Where things live:
--   * texture = the sprite itself (all visible layers, current frame). The
--               normal Aseprite canvas shows it flat: that IS the UV layout.
--   * model   = sprite.properties("pixel3d").mesh, saved inside the .aseprite.
--               It holds several objects; they all share the one texture.
--   * undo    = Aseprite's own: every edit and paint stroke is one step.
--
-- Every callback runs inside pcall: a bug becomes a red line in the status
-- bar instead of breaking Aseprite.

local Panel = {}

local KEY = "pixel3d"
local M, R, V3
local prefs = {}
local S = nil

local floor, abs, max, min, ceil = math.floor, math.abs, math.max, math.min, math.ceil

-- layout (UI units)
local HEADER_H, TOOL_W, STATUS_H = 22, 26, 16
local BTN_H = 18
local GIZMO_R = 30
local GRIP = 4
local OUT_W, ROW_H = 120, 16

-------------------------------------------------------------------------------
-- theme: colors and frames come from the active Aseprite theme
-------------------------------------------------------------------------------
local T = {}

local function themeColor(id, r, g, b)
  local ok, c = pcall(function() return app.theme.color[id] end)
  if ok and c then
    local ok2, a = pcall(function() return c.alpha end)
    if ok2 and a and a > 0 then return c end
  end
  return Color { r = r, g = g, b = b }
end

local function loadTheme()
  T.face = themeColor("face", 211, 203, 190)
  T.text = themeColor("text", 0, 0, 0)
  T.disabled = themeColor("disabled", 150, 130, 117)
  T.workspace = themeColor("workspace", 125, 146, 158)
  T.btnText = themeColor("button_normal_text", 0, 0, 0)
  T.btnSelText = themeColor("button_selected_text", 255, 255, 255)
  T.selected = themeColor("selected", 255, 85, 85)
  T.statusFace = themeColor("status_bar_face", 125, 146, 158)
  T.statusText = themeColor("status_bar_text", 46, 50, 52)
  T.menuFace = themeColor("menuitem_normal_face", 211, 203, 190)
  T.menuText = themeColor("menuitem_normal_text", 0, 0, 0)
  T.menuHotFace = themeColor("menuitem_hot_face", 255, 235, 182)
  T.menuHotText = themeColor("menuitem_hot_text", 0, 0, 0)
  T.menuHlFace = themeColor("menuitem_highlight_face", 255, 85, 85)
  T.menuHlText = themeColor("menuitem_highlight_text", 255, 255, 255)
  T.tlFace = themeColor("timeline_normal", 211, 203, 190)
  T.tlText = themeColor("timeline_normal_text", 0, 0, 0)
  T.tlActive = themeColor("timeline_active", 255, 85, 85)
  T.tlActiveText = themeColor("timeline_active_text", 255, 255, 255)
  T.tlHover = themeColor("timeline_hover", 255, 235, 182)
  T.tipFace = themeColor("tooltip_face", 255, 255, 125)
  T.tipText = themeColor("tooltip_text", 0, 0, 0)
  T.editorFace = themeColor("editor_face", 101, 85, 97)
  T.listFace = themeColor("listitem_normal_face", 255, 255, 255)
  T.listText = themeColor("listitem_normal_text", 0, 0, 0)
  T.listSelFace = themeColor("listitem_selected_face", 255, 85, 85)
  T.listSelText = themeColor("listitem_selected_text", 255, 255, 255)
  T.border = themeColor("popup_window_border", 0, 0, 0)
  T.heading = themeColor("separator_label", 44, 76, 145)
  T.key = Color { r = (T.menuText.red * 3 + T.menuFace.red * 2) // 5, g = (T.menuText.green * 3 + T.menuFace.green * 2) // 5,
    b = (T.menuText.blue * 3 + T.menuFace.blue * 2) // 5 }
  local lightView = T.editorFace.red + T.editorFace.green + T.editorFace.blue > 420
  T.onView = lightView and Color { r = 20, g = 20, b = 20 } or Color { r = 240, g = 236, b = 230 }
  T.onViewDim = lightView and Color { r = 60, g = 60, b = 60 } or Color { r = 200, g = 192, b = 188 }
  -- viewport colors
  T.wire = Color { r = 14, g = 12, b = 18 }
  T.vert = Color { r = 14, g = 12, b = 18 }
  T.orange = Color { r = 255, g = 150, b = 40 }
  T.outline = Color { r = 241, g = 136, b = 26 }
  T.outlineActive = Color { r = 255, g = 200, b = 90 }
  T.grid = Color { r = 255, g = 255, b = 255, a = 34 }
  T.gridFar = Color { r = 255, g = 255, b = 255, a = 16 }
  T.gridFade = Color { r = 255, g = 255, b = 255, a = 8 }
  T.axisX = Color { r = 235, g = 80, b = 95, a = 210 }
  T.axisZ = Color { r = 80, g = 135, b = 245, a = 210 }
  T.x = Color { r = 230, g = 70, b = 90 }
  T.y = Color { r = 130, g = 200, b = 40 }
  T.z = Color { r = 70, g = 140, b = 240 }
  T.error = Color { r = 200, g = 30, b = 30 }
  T.loopCut = Color { r = 255, g = 220, b = 60 }
  local e = T.editorFace
  R.BG = R.rgba(e.red, e.green, e.blue)
  T.viewBg = R.BG
end

-- draw a theme frame (button, tool button, tooltip...), flat color if unavailable
local function part(gc, id, x, y, w, h, fallback)
  local ok = not Panel._flat and pcall(function() gc:drawThemeRect(id, Rectangle(x, y, w, h)) end)
  if not ok then
    gc.color = fallback or T.face
    gc:fillRect(Rectangle(x, y, w, h))
  end
end

-- Aseprite's own tool icons where one fits (theme part id, size)
local THEME_ICONS = {
  select = { "tool_rectangular_marquee", 16, 16 }, move = { "tool_move", 16, 16 },
  draw = { "tool_pencil", 16, 16 }, erase = { "tool_eraser", 16, 16 },
  fill = { "tool_paint_bucket", 16, 16 }, pick = { "tool_eyedropper", 16, 16 },
  rotate = { "arrow_circle_cw", 10, 10 },
  blur = { "tool_blur", 16, 16 }, spray = { "tool_spray", 16, 16 },
  line = { "tool_line", 16, 16 }, rect = { "tool_rectangle", 16, 16 }, ellipse = { "tool_ellipse", 16, 16 },
}

-- draws a theme part image; false when the theme can't (headless, old API)
local function themeImage(gc, id, x, y)
  if Panel._flat then return false end
  return (pcall(function() gc:drawThemeImage(id, Point(x, y)) end))
end

-- pixel-art icons ('#' = pixel), drawn in the text color like Aseprite's own
local ICONS = {
  blur = { "..###..", ".#####.", "#######", "#######", "#######", ".#####.", "..###.." },
  spray = { "#.#.#..", ".......", "#.#.#.#", ".......", "..#.#.#", ".......", "#.#.#.." },
  line = { "......#", ".....#.", "....#..", "...#...", "..#....", ".#.....", "#......" },
  rect = { "#######", "#.....#", "#.....#", "#.....#", "#.....#", "#.....#", "#######" },
  ellipse = { "..###..", ".#...#.", "#.....#", "#.....#", "#.....#", ".#...#.", "..###.." },
  loopcut = { "#########", "#...#...#", "#...#...#", "#...#...#", "#...#...#", "#...#...#", "#########" },
  inset = { "#########", "#.......#", "#.#####.#", "#.#...#.#", "#.#####.#", "#.......#", "#########" },
  mirror = { "#...#...#", "##..#..##", "###.#.###", "####.####", "###.#.###", "##..#..##", "#...#...#" },
  magnet = { "##...##", "##...##", "##...##", "##...##", "##...##", ".##.##.", "..###.." },
  select = {
    "##.##.##.##..",
    "#..........#.",
    ".............",
    "#..........#.",
    "#.....#......",
    "......##....#",
    "#.....###...#",
    "#.....####...",
    "......#####..",
    "#.....######.",
    "##.##.####...",
    ".......#.##..",
    "..........#..",
  },
  move = {
    "......#......",
    ".....###.....",
    "....#####....",
    "......#......",
    "..#...#...#..",
    ".##...#...##.",
    "#############",
    ".##...#...##.",
    "..#...#...#..",
    "......#......",
    "....#####....",
    ".....###.....",
    "......#......",
  },
  rotate = {
    "...#......",
    "...##.....",
    "..####....",
    ".#.##..#..",
    ".#.#....#.",
    ".#......#.",
    ".#......#.",
    "..#....#..",
    "...####...",
  },
  scale = {
    ".....#####",
    "........##",
    ".......#.#",
    "......#..#",
    ".....#...#",
    "####......",
    "#..#......",
    "#..#......",
    "####......",
  },
  extrude = {
    "....#....",
    "...###...",
    "..#.#.#..",
    "....#....",
    "....#....",
    "#########",
    "#.......#",
    "#########",  },
  draw = {
    ".........###.",
    "........#..##",
    ".......#..###",
    "......#..###.",
    ".....#..###..",
    "....#..###...",
    "...#..###....",
    "..#..###.....",
    ".#..###......",
    ".#.###.......",
    "#.##.........",
    "###..........",
    ".............",
  },
  erase = {
    ".......####..",
    "......#...##.",
    ".....#...#.#.",
    "....#...#..#.",
    "...#...#..#..",
    "..#...#..#...",
    ".#####..#....",
    ".#...#.#.....",
    ".#...##......",
    ".#####.......",
    ".............",
    "#############",
    ".............",
  },
  fill = {
    "....#........",
    "...#.#.......",
    "..#...#......",
    ".#.....#.....",
    "#########....",
    ".#######.#...",
    "..#####..#...",
    "...###...##..",
    "....#....##..",
    ".........##..",
    ".............",
    ".............",
    ".............",
  },
  pick = {
    "..........##.",
    ".........####",
    "........#####",
    ".......#####.",
    "......#.##...",
    ".....#.#.....",
    "....#.#......",
    "...#.#.......",
    "..#.#........",
    ".#.#.........",
    ".##..........",
    "#............",
    ".............",
  },
  vert = {
    "###.....###",
    "#.#######.#",
    "###.....###",
    ".#.......#.",
    ".#.......#.",
    ".#.......#.",
    ".#.......#.",
    ".#.......#.",
    "###.....###",
    "#.#######.#",
    "###.....###",
  },
  edge = {
    "...........",
    ".#########.",
    ".#########.",
    ".##.......#",
    ".##.......#",
    ".##.......#",
    ".##.......#",
    ".##.......#",
    ".##.......#",
    ".#.........",
    ".##########",
  },
  face = {
    "...........",
    ".#########.",
    ".#.......#.",
    ".#.#.#.#.#.",
    ".#..#.#..#.",
    ".#.#.#.#.#.",
    ".#..#.#..#.",
    ".#.#.#.#.#.",
    ".#.......#.",
    ".#########.",
    "...........",
  },
  close = {
    "##.....##",
    "###...###",
    ".###.###.",
    "..#####..",
    "...###...",
    "..#####..",
    ".###.###.",
    "###...###",
    "##.....##",
  },
  burger = {
    "#########",
    "#########",
    ".........",
    ".........",
    "#########",
    "#########",
    ".........",
    ".........",
    "#########",
    "#########",
  },
  check = {
    ".......#",
    "......##",
    "#....##.",
    "##..##..",
    ".####...",
    "..##....",
  },
  eye = {
    "...#####...",
    ".##.....##.",
    "#....#....#",
    "#...###...#",
    ".##..#..##.",
    "...#####...",
  },
  eyeoff = {
    "...........",
    "...........",
    "#.........#",
    ".##.....##.",
    "...#####...",
    "...........",
  },
  find = {
    "..####....",
    ".#....#...",
    "#......#..",
    "#......#..",
    "#......#..",
    ".#....#...",
    "..####.#..",
    ".......##.",
    "........##",
    ".........#",
  },
  play = { "##.....", "####...", "######.", "#######", "######.", "####...", "##....." },
  stop = { "#######", "#######", "#######", "#######", "#######", "#######", "#######" },
  record = { "..###..", ".#####.", "#######", "#######", "#######", ".#####.", "..###.." },
  loop = { "......#...", ".#######..", "#.....#..#", "#........#", "#........#", "#..#.....#", "..#######.", "...#......" },
  down = {
    "#####",
    ".###.",
    "..#..",
  },
  up = {
    "..#..",
    ".###.",
    "#####",
  },
  right = {
    "#..",
    "##.",
    "###",
    "##.",
    "#..",
  },
}

local function iconSize(name)
  local ic = ICONS[name]
  if not ic then return 0, 0 end
  return #ic[1], #ic
end

local function drawIcon(gc, name, x, y, color)
  local ic = ICONS[name]
  if not ic then return end
  gc.color = color
  for r, row in ipairs(ic) do
    local start
    for c = 1, #row + 1 do
      local on = row:sub(c, c) == "#"
      if on and not start then start = c
      elseif not on and start then
        gc:fillRect(Rectangle(x + start - 1, y + r - 1, c - start, 1))
        start = nil
      end
    end
  end
end

-------------------------------------------------------------------------------
-- helpers
-------------------------------------------------------------------------------
local function say(text, isError)
  if S then S.msg, S.msgError, S.msgAt = text, isError, os.time() end
end

local function requestPaint()
  if S and S.dlg then S.dlg:repaint() end
end

local function sceneChanged()
  if S then S.sceneDirty = true; requestPaint() end
end

local function safe(fn, isPaint)
  return function(...)
    if not S then return end   -- a late event after the panel was closed
    local ok, err = pcall(fn, ...)
    if not ok and S then
      -- the edit may be half done: the sprite still holds the last good model
      Panel._recover(isPaint)
      say("Error: " .. tostring(err):gsub("^.-:%d+: ", ""), true)
      S.sceneDirty = true
      S.texCache = nil
      -- (a paint handler that asks for a paint after an error never stops)
      if not isPaint then pcall(requestPaint) end
    end
  end
end

local function spriteAlive(spr)
  if not spr then return false end
  return (pcall(function() return spr.width end))
end

local function isModel(spr)
  if not spriteAlive(spr) then return false end
  local ok, has = pcall(function() return spr.properties(KEY).mesh ~= nil end)
  return ok and has
end

local function emptySel(mode) return { mode = mode or "vert", verts = {}, edges = {}, faces = {} } end

local function count(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end

-- helpers added in v0.4 live in one table (Lua allows 200 locals per chunk)
local X = {}

-- Feature modules: every src/x_*.lua returns function(X) and is run once by
-- Panel.init. They add tools, menu items, keys and overlays through these
-- (all functions of X may also be wrapped), and reach panel internals in X.E.
X.E = {}
X.menuHooks, X.toolDefs, X.keyHooks, X.overlays, X.events = {}, {}, {}, {}, {}

-- the modeling operations the panel's commands run: M's own, or what a module
-- puts here instead (src/x_mirror.lua: the same on both sides)
X.MM = setmetatable({}, { __index = function(_, k) return M[k] end })

-- items: a list or a function returning one; where: { after = "text" } or
-- { before = "text" } (start of an item's text), nil = at the end.
-- A name without items of its own makes a new (sub)menu.
function X.menuAdd(name, items, where)
  local l = X.menuHooks[name] or {}
  X.menuHooks[name] = l
  l[#l+1] = { items = items, after = where and where.after, before = where and where.before }
end

-- An object's texture can have several layers (x_layers.lua): never read or
-- write only X.objLayer(oi) for pixels that move with the faces.
-- fn(k, shift, ctrl, alt, ev) -> true when it used the key (before the
-- panel's own keys of the mode, not while an edit runs)
function X.onKey(fn) X.keyHooks[#X.keyHooks+1] = fn end
-- fn(gc, vx, vy): draws over the 3D view (not in the UV editor)
function X.onOverlay(fn) X.overlays[#X.overlays+1] = fn end
-- events: attach, detach, commit(label), mode(mode), site (another tab),
-- change(ev) = anything on the sprite
-- S.page = { paint(gc), down/move/up/wheel(ev), key(k, shift, ctrl, alt, ev),
-- hint }: a module's own page in the whole panel, instead of the 3D editor
-- X.headButtons[mode]: { { label, tip, action }, ... } in the header
X.headButtons = {}
function X.on(name, fn) local l = X.events[name] or {}; X.events[name] = l; l[#l+1] = fn end
function X.fire(name, ...) for _, fn in ipairs(X.events[name] or {}) do fn(...) end end

-- text in a dialog, in short lines: labels next to each other would share one
-- row and make the window as wide as all of them
function X.note(d, text)
  local line = ""
  local function put() d:newrow(); d:label { text = line }; line = "" end
  for word in tostring(text):gmatch("%S+") do
    if #line + #word > 50 then put() end
    line = line .. (line == "" and "" or " ") .. word
  end
  if line ~= "" then put() end
end

-- shows a dialog with a canvas: what is painted before it is on screen gets
-- lost, so it is painted once more right after
-- a dialog takes the keyboard, and a script cannot take it back: until a click
-- in the view the status bar says how (S.noKeys)
function X.keysLost()
  if S then S.noKeys = true; requestPaint() end
end
function X.alert(...)
  local res = app.alert(...)
  X.keysLost()
  return res
end

function X.showWithCanvas(d)
  local t
  t = Timer { interval = 0.05, ontick = function() t:stop(); pcall(function() d:repaint() end) end }
  t:start()
  d:show(); X.keysLost()
  t:stop()
end

-------------------------------------------------------------------------------
-- objects <-> Aseprite layers. Every object owns one image layer (tagged with
-- the object's uid in the layer's properties). The object's texture is that
-- layer; its UV islands sit in their own spot of the shared canvas.
-------------------------------------------------------------------------------
local LKEY = "pixel3d"

function X.allLayers(container, list)
  list = list or {}
  for _, l in ipairs(container.layers) do
    list[#list+1] = l
    if l.isGroup then X.allLayers(l, list) end
  end
  return list
end

function X.layerUid(l)
  local ok, uid = pcall(function() return l.properties(LKEY).obj end)
  return ok and type(uid) == "number" and uid or nil
end

-- uid -> layer
function X.layerMap()
  local map = {}
  if not S or not S.sprite then return map end
  for _, l in ipairs(X.allLayers(S.sprite)) do
    if l.isImage then
      local uid = X.layerUid(l)
      if uid and not map[uid] then map[uid] = l end
    end
  end
  return map
end

function X.objLayer(oi, map)
  local o = S.mesh and S.mesh.objects[oi]
  if not o then return nil end
  return (map or X.layerMap())[o.uid]
end

-- full-canvas copy of a layer's cel in a frame
function X.celImage(layer, frame)
  local img = Image(S.sprite.width, S.sprite.height, ColorMode.RGB)
  local cel = layer:cel(frame)
  if cel then img:drawImage(cel.image, cel.position) end
  return img
end

-- the layer's image on every frame, read before anything is written: linked
-- cels share one picture, so writing one frame changes the others too.
-- Linked frames get the same Image object; copy it before drawing on it.
function X.celImages(layer)
  local out, byId = {}, {}
  for i, fr in ipairs(S.sprite.frames) do
    local cel = layer:cel(fr)
    local id = cel and cel.image.id
    local img = id and byId[id] or X.celImage(layer, fr)
    if id then byId[id] = img end
    out[i] = img
  end
  return out
end

function X.setCelImage(layer, frame, img)
  -- an RGB image inside an indexed sprite or a tilemap would break the file
  if S.sprite.colorMode ~= ColorMode.RGB then
    error("the texture must be RGB: Sprite > Color Mode > RGB Color", 0)
  end
  if layer.isTilemap then error("layer \"" .. layer.name .. "\" is a tilemap, the texture needs a normal layer", 0) end
  local cel = layer:cel(frame)
  if cel then
    cel.image = img
    cel.position = Point(0, 0)
  else
    S.sprite:newCel(layer, frame, img, Point(0, 0))
  end
end

function X.baseColor()
  local v = S.sprite and S.sprite.properties(KEY).base
  if type(v) == "number" then return v end
  return app.pixelColor.rgba(180, 170, 150)
end

function X.fillRect(img, r, color)
  for y = max(0, r.y), min(img.height, r.y + r.h) - 1 do
    for x = max(0, r.x), min(img.width, r.x + r.w) - 1 do img:drawPixel(x, y, color) end
  end
end

-- (inside a transaction) a new layer for object oi, on top
function X.createObjLayer(oi)
  local o = S.mesh.objects[oi]
  local l = S.sprite:newLayer()
  l.name = o.name
  l.properties(LKEY).obj = o.uid
  l.isVisible = not o.hidden
  -- (its own layer was lost: back under its paint layers)
  local paint = X.paintLayersOf(oi)[1]
  if paint then X.placeBelow(l, paint) end
  return l
end

function X.ensureObjLayer(oi, map)
  return X.objLayer(oi, map) or X.createObjLayer(oi)
end

-- fn(x, y) -> the nearest pixel that belongs to a UV polygon: new space on a
-- face that grew continues the painting's edge
function X.clampTo(uv)
  local rows, y0, y1 = {}, math.huge, -math.huge
  for _, r in ipairs(M.cover(uv)) do rows[r.y] = r; y0 = min(y0, r.y); y1 = max(y1, r.y) end
  return function(x, y)
    y = max(y0, min(y1, y))
    local r = rows[y]
    if not r then return x, y end
    return max(r.x, min(r.x + r.w - 1, x)), y
  end
end

-- (inside a transaction) carries painted pixels along when faces get new
-- UVs: every texel of the new spot is read from the matching spot of the old
-- UVs (exact for moves, quarter turns and flips)
function X.remapPixels(remap)
  if not remap or #remap == 0 then return end
  local byObj, moving = {}, {}
  for _, e in ipairs(remap) do
    local f = S.mesh.faces[e.fi]
    local fn = f and f.uv and (e.anchor and M.uvAnchored(f.uv, e.old, e.anchor) or M.uvAffine(f.uv, e.old))
    if fn then
      byObj[f.o] = byObj[f.o] or {}
      moving[f] = true
      table.insert(byObj[f.o], { f = f, fn = fn, old = e.old, clamp = X.clampTo(e.old) })
    end
  end
  local map = X.layerMap()
  for oi, list in pairs(byObj) do
    X.ensureObjLayer(oi, map)
    -- pixels under faces that stay (cut faces share the pixels on the cut)
    local stay = {}
    for _, f in ipairs(S.mesh.faces) do
      if f.o == oi and f.uv and not moving[f] then
        for _, r in ipairs(M.faceCover(f)) do
          for x = r.x, r.x + r.w - 1 do stay[r.y * 65536 + x] = true end
        end
      end
    end
    for _, layer in ipairs(X.firmStack(oi)) do   -- its own and all paint layers
    local srcs, linked = X.celImages(layer), {}
    for fri, fr in ipairs(S.sprite.frames) do
     local src = srcs[fri]
     if not linked[src] and (layer:cel(fr) or X.layerUid(layer)) then
      linked[src] = true
      local out = Image(src)
      local W, H = src.width, src.height
      -- the old spots are emptied first
      for _, e in ipairs(list) do
        for _, r in ipairs(M.cover(e.old)) do
          for x = max(0, r.x), min(W, r.x + r.w) - 1 do
            if r.y >= 0 and r.y < H and not stay[r.y * 65536 + x] then out:drawPixel(x, r.y, 0) end
          end
        end
      end
      local function copy(e, x, y)
        local u, v = e.fn(x + 0.5, y + 0.5)
        local sx, sy = e.clamp(floor(u + 1e-6), floor(v + 1e-6))
        if sx >= 0 and sy >= 0 and sx < W and sy < H and x >= 0 and y >= 0 and x < W and y < H then
          out:drawPixel(x, y, src:getPixel(sx, sy))
        end
      end
      -- whole rects first (texels on slanted edges), then exact polygons
      for _, e in ipairs(list) do
        for _, r in ipairs(M.faceCover(e.f)) do
          for x = r.x, r.x + r.w - 1 do copy(e, x, r.y) end
        end
      end
      for _, e in ipairs(list) do
        M.faceTexels(e.f, function(x, y) copy(e, x, y) end)
      end
      X.setCelImage(layer, fr, out)
     end
    end
    end
  end
end

-- (inside a transaction) new faces that replace a part of an older surface
-- (bevels): every pixel takes the color of the nearest spot of the old one.
-- from = { mesh = the mesh before, obj = its object, faces = {fi = true} }
function X.fillFromSurface(from, placed)
  local old = {}
  for _, f in ipairs(from.mesh.faces) do
    if f.o == from.obj and f.uv and #f.uv == #f.v then
      local fr = M.faceFrame(from.mesh, f)
      if fr then
        old[#old+1] = { fr = fr, n = M.faceNormal(from.mesh, f), p = from.mesh.verts[f.v[1]], c = M.faceCenter(from.mesh, f),
          clamp = X.clampTo(f.uv) }
      end
    end
  end
  local layer = #old > 0 and X.objLayer(from.obj)
  if not layer then return end
  local plan = {}
  for _, fi in ipairs(placed) do
    local f = S.mesh.faces[fi]
    local fr = from.faces[fi] and M.faceFrame(S.mesh, f)
    if fr then
      -- the few old faces closest to this one are enough to look at
      local function dist(e, p)
        local d = abs(V3.dot(V3.sub(p, e.p), e.n))
        local u, v = M.frameToUV(e.fr, p)
        local x, y = floor(u + 1e-4), floor(v + 1e-4)
        local cx, cy = e.clamp(x, y)
        return d + math.sqrt((x - cx) ^ 2 + (y - cy) ^ 2), cx, cy
      end
      local c, near = M.faceCenter(S.mesh, f), {}
      for i, e in ipairs(old) do near[i] = { dist(e, c), i, e } end
      table.sort(near, function(a, b) if abs(a[1] - b[1]) > 1e-6 then return a[1] < b[1] end return a[2] < b[2] end)
      for _, r in ipairs(M.faceCover(f)) do
        for x = r.x, r.x + r.w - 1 do
          local p = M.frameToWorld(fr, x + 0.5, r.y + 0.5)
          local best, bx, by
          for i = 1, min(5, #near) do
            local d, cx, cy = dist(near[i][3], p)
            if not best or d < best - 1e-4 then best, bx, by = d, cx, cy end
          end
          if bx then plan[#plan+1] = { x, r.y, bx, by } end
        end
      end
    end
  end
  for _, l in ipairs(X.firmStack(from.obj)) do for _, fr in ipairs(S.sprite.frames) do if l == layer or l:cel(fr) then
    local img = X.celImage(l, fr)
    local W, H = img.width, img.height
    local vals = {}
    for i, q in ipairs(plan) do
      vals[i] = q[3] >= 0 and q[4] >= 0 and q[3] < W and q[4] < H and img:getPixel(q[3], q[4]) or 0
    end
    for i, q in ipairs(plan) do if vals[i] >> 24 > 0 then img:drawPixel(q[1], q[2], vals[i]) end end
    X.setCelImage(l, fr, img)
  end end end
end

-- (inside a transaction) paint freshly unwrapped faces with the base color
function X.fillNewFaces(fis)
  if not fis or #fis == 0 then return end
  local byObj = {}
  for _, fi in ipairs(fis) do
    local f = S.mesh.faces[fi]
    if f and f.uv then
      byObj[f.o] = byObj[f.o] or {}
      for _, r in ipairs(M.faceCover(f)) do table.insert(byObj[f.o], r) end
    end
  end
  local color = X.baseColor()
  local map = X.layerMap()
  for oi, rects in pairs(byObj) do
    local layer = X.ensureObjLayer(oi, map)
    for _, fr in ipairs(S.sprite.frames) do
      local img = X.celImage(layer, fr)
      for _, r in ipairs(rects) do X.fillRect(img, r, color) end
      X.setCelImage(layer, fr, img)
    end
    -- what older faces left there on the paint layers would show up again
    for _, l in ipairs(X.paintLayersOf(oi)) do
      for _, fr in ipairs(S.sprite.frames) do
        local was = l:cel(fr) and X.celImage(l, fr)
        local img = was and Image(was)
        if img then
          for _, r in ipairs(rects) do X.fillRect(img, r, 0) end
          if not img:isEqual(was) then X.firm(l, S.mesh.objects[oi].uid); X.setCelImage(l, fr, img) end
        end
      end
    end
  end
end

-- (inside a transaction) copy rectangles of pixels between layers:
-- pairs = { {from=rect, to=rect}, ... }; clear = also erase the source rects
function X.copyRects(src, dst, rectPairs, clear, keepClear)
  local srcs = X.celImages(src)
  local dsts = dst ~= src and X.celImages(dst) or nil
  for fri, fr in ipairs(S.sprite.frames) do if src:cel(fr) or dst:cel(fr) then
    local orig = srcs[fri]
    local a = Image(orig)
    local b = dsts and Image(dsts[fri]) or a
    for _, pr in ipairs(rectPairs) do
      local f, t = pr.from, pr.to or pr.from
      for y = 0, f.h - 1 do
        for x = 0, f.w - 1 do
          local sx, sy = f.x + x, f.y + y
          if sx >= 0 and sy >= 0 and sx < orig.width and sy < orig.height then
            b:drawPixel(t.x + x, t.y + y, orig:getPixel(sx, sy))
          end
        end
      end
    end
    if clear then
      for _, pr in ipairs(rectPairs) do
        if not (keepClear and keepClear(pr.from)) then X.fillRect(a, pr.from, 0) end
      end
      X.setCelImage(src, fr, a)
    end
    if dst ~= src then X.setCelImage(dst, fr, b) end
  end end
end

function X.rectsOf(objs)
  local list = {}
  for _, f in ipairs(S.mesh.faces) do
    if objs[f.o] and f.uv then list[#list+1] = { from = M.uvRect(f) } end
  end
  return list
end

function X.rectOverlaps(r, objs)
  for _, f in ipairs(S.mesh.faces) do
    if objs[f.o] and f.uv then
      local q = M.uvRect(f)
      if r.x < q.x + q.w and q.x < r.x + r.w and r.y < q.y + q.h and q.y < r.y + r.h then return true end
    end
  end
  return false
end

local function hiddenSet()
  local h = {}
  if S.mesh then
    local map = X.layerMap()
    for i, o in ipairs(S.mesh.objects) do
      local l = map[o.uid]
      -- an object's layer visibility (timeline eye) decides; no layer: its flag
      if l then
        if not X.layerShown(l) then h[i] = true end
      elseif o.hidden then h[i] = true end
    end
  end
  return h
end

-- changes when layers are shown/hidden/renamed in Aseprite's timeline
function X.layerSignature()
  if not S.sprite then return "" end
  local parts = {}
  for _, l in ipairs(X.allLayers(S.sprite)) do
    parts[#parts+1] = (l.isVisible and "1" or "0") .. (l.opacity or "") .. l.name
  end
  return table.concat(parts, "|")
end

local function activeObj()
  local o = S.mesh and S.active and S.mesh.objects[S.active]
  return o
end

-- faces of the object being edited
local function activeFilter()
  local a = S.active
  local hid = hiddenSet()
  return function(f) return f.o == a and not hid[f.o] end
end

local function activeVerts()
  if not S.active then return {} end
  return M.objectVerts(S.mesh, { [S.active] = true })
end

local function sanitizeSel()
  local mesh = S.mesh
  for vi in pairs(S.sel.verts) do if not mesh.verts[vi] then S.sel.verts[vi] = nil end end
  for fi in pairs(S.sel.faces) do if not mesh.faces[fi] then S.sel.faces[fi] = nil end end
  for key in pairs(S.sel.edges) do
    local a, b = M.edgeVerts(key)
    if not mesh.verts[a] or not mesh.verts[b] then S.sel.edges[key] = nil end
  end
  for oi in pairs(S.objSel) do if not mesh.objects[oi] then S.objSel[oi] = nil end end
  if S.active and not mesh.objects[S.active] then S.active = nil end
  if not S.active and #mesh.objects > 0 then S.active = next(S.objSel) or 1 end
  for fi in pairs(S.uvSel or {}) do
    local f = mesh.faces[fi]
    if not f or not f.uv or f.o ~= S.active then S.uvSel[fi] = nil end
  end
end

-------------------------------------------------------------------------------
-- model <-> sprite
-------------------------------------------------------------------------------
-- forgets every edit that is still running (nothing of it was saved yet)
function X.dropEdits()
  S.modal, S.stroke, S.drag, S.slide, S.loopCut = nil, nil, nil, nil, nil
  S.afterCommit, S.modalInfo = nil, nil
end

local function loadMesh()
  local p = S.sprite.properties(KEY)
  S.mesh = M.deserialize(p.mesh)
  S.rev = tonumber(p.rev) or 0
  S.layerSig = nil   -- names and eyes come from the layers again
  S.mirCache, S.mirDone, S.mirPend, S.mirPost, S.mirFor = nil, nil, nil, nil, nil
  -- models animated before pivots were stored: pin them where they were
  X.freezePivots(X.readAnim())
  sanitizeSel()
end

-- after an error: back to the model the sprite holds
Panel._recover = function(isPaint)
  X.dropEdits()
  S.busy = false
  S.animCache = nil
  S.sceneDirty, S.texDirty = true, true
  if S.mesh and spriteAlive(S.sprite) then
    pcall(loadMesh)
    if not isPaint then pcall(X.pullLayers) end   -- (this asks for a paint)
  end
end

-- forward: defined with the unwrap helpers below
local fitUnwrap, growCanvas, fitMessage, movePiecesToLayers, syncLayerVisibility
local setMode

-- Saves the mesh as one undo step. Faces without UVs get a spot on the
-- texture first (the canvas grows when needed) and are filled with the base
-- color on their object's layer. Returns ok, info, newW, newH of that unwrap.
local function commitMesh(label, extra, unwrapMode, size)
  if app.sprite ~= S.sprite then Panel._recover(); error("switch to the model's tab first", 0) end
  local refit, fillFrom = S.refit, S.fillFrom
  S.refit, S.fillFrom = nil, nil
  if X.mirBeforeCommit then X.mirBeforeCommit(label) end
  local uok, uinfo, nw, nh = fitUnwrap(S.mesh, S.sprite, S.gap, unwrapMode or "new", size, refit)
  if refit and uok then
    for _, e in ipairs(uinfo.remap) do e.anchor = refit.anchor[e.fi] end
  elseif refit then
    -- no room at the right size: the faces stay stretched
    uok, uinfo, nw, nh = fitUnwrap(S.mesh, S.sprite, S.gap, "new")
  end
  local shrink = nw and (nw < S.sprite.width or nh < S.sprite.height)
  S.busy = true
  local ok, err = pcall(app.transaction, label, function()
    -- (narrower but higher: first room for both, the rest is cut off below)
    if nw then growCanvas(S.sprite, max(nw, S.sprite.width), max(nh, S.sprite.height)) end
    X.remapPixels(uinfo.remap)
    X.fillNewFaces(uinfo.placedFaces)
    if fillFrom then
      X.fillFromSurface(fillFrom, uinfo.placedFaces)
      if fillFrom.twin then X.fillFromSurface({ mesh = fillFrom.mesh, obj = fillFrom.twin, faces = fillFrom.faces }, uinfo.placedFaces) end
    end
    if extra then extra(uinfo) end
    if S.afterCommit then local f = S.afterCommit; S.afterCommit = nil; f(uinfo) end
    if X.sharePaint then X.sharePaint() end
    -- object names follow into their layers
    local map = X.layerMap()
    for _, o in ipairs(S.mesh.objects) do
      local l = map[o.uid]
      if l and l.name ~= o.name then l.name = o.name end
    end
    local p = S.sprite.properties(KEY)
    S.rev = (tonumber(p.rev) or 0) + 1
    p.mesh = M.serialize(S.mesh)
    p.rev = S.rev
    -- a model animated before frames were remembered (see x_frames.lua)
    if X.stampFrames and type(p.anim) == "table" and not p.anim.frames and X.hasAnim() then
      local a = p.anim; a.frames = X.stampFrames(); p.anim = a
    end
    if shrink then growCanvas(S.sprite, nw, nh) end
  end)
  S.busy = false
  if not ok then Panel._recover(); error(err, 0) end
  if nw then pcall(app.refresh) end
  S.texDirty = true
  sceneChanged()
  local m, isErr = fitMessage(uok, uinfo, nw, nh)
  if m then say(m, isErr) end
  X.fire("commit", label)
  return uok, uinfo, nw, nh
end

function X.readPixels(img)
  local w, h = img.width, img.height
  local bytes = img.bytes
  local pix = {}
  local fmt = "<" .. string.rep("I4", w)
  for y = 0, h - 1 do
    local row = { string.unpack(fmt, bytes, 1 + y * w * 4) }
    table.move(row, 1, w, y * w + 1, pix)
  end
  return pix
end

-- Brings the pixels remembered under `key` up to date with an image and
-- returns them. Reading 65k pixels takes milliseconds, comparing their bytes
-- microseconds: only rows that changed (or were painted on, see recolorTexels)
-- are read again.
function X.syncPixels(cache, key, img)
  local w, h, bytes = img.width, img.height, img.bytes
  local e = cache[key]
  if not e or e.w ~= w or e.h ~= h then
    e = { w = w, h = h, bytes = bytes, pix = X.readPixels(img) }
    cache[key] = e
    return e
  end
  local touched = S.texTouched or {}
  local same = bytes == e.bytes
  if not same or next(touched) then
    local old, pix, stride = e.bytes, e.pix, w * 4
    local fmt = "<" .. string.rep("I4", w)
    for y = 0, h - 1 do
      local o = y * stride + 1
      if touched[y] or (not same and bytes:sub(o, o + stride - 1) ~= old:sub(o, o + stride - 1)) then
        table.move({ string.unpack(fmt, bytes, o) }, 1, w, y * w + 1, pix)
      end
    end
    e.bytes = bytes
  end
  return e
end

-- the whole sprite as one texture: only read when an object has no layer
local flatTex = { __index = function(t, k)
  if k ~= "pix" then return nil end
  local img = Image(t.w, t.h, ColorMode.RGB)
  img:drawSprite(t.sprite, t.frame)
  t.pix = X.readPixels(img)
  return t.pix
end }

-- the current frame of the model's sprite. Right after an undo that removed
-- frames Aseprite can still name one that is gone, and even Image:resize()
-- crashes then (it reads the palette of the active frame)
function X.fixFrame()
  local fr = app.frame
  if S.sprite and app.sprite == S.sprite and fr and (fr.frameNumber < 1 or fr.frameNumber > #S.sprite.frames) then
    app.frame = X.frameNow()
  end
end

function X.frameNow()
  local spr, fr = S.sprite, app.frame
  if not fr or fr.sprite ~= spr then return spr.frames[1] end
  local n = fr.frameNumber
  if n >= 1 and n <= #spr.frames then return fr end
  return spr.frames[max(1, min(#spr.frames, n))]
end

local function refreshTexture()
  local spr = S.sprite
  local frame = X.frameNow()
  S.tex = setmetatable({ w = spr.width, h = spr.height, sprite = spr, frame = frame.frameNumber }, flatTex)
  -- each object samples its own layer
  S.texByObj = {}
  local stacks = X.layerStacks()
  local old, cache = S.texCache or {}, {}
  if old.sprite ~= spr then old = {} end
  cache.sprite = spr
  for oi, o in ipairs(S.mesh and S.mesh.objects or {}) do
    if stacks[o.uid] then
      cache[o.uid] = old[o.uid]
      S.texByObj[oi] = X.syncPixels(cache, o.uid, X.objTexture(oi, frame, nil, stacks))
    end
  end
  S.texCache, S.texTouched = cache, nil
  S.texFrame = frame
  S.texDirty = false
end

function X.texOf(oi)
  return (S.texByObj and S.texByObj[oi]) or S.tex
end

-------------------------------------------------------------------------------
-- following the active sprite
-------------------------------------------------------------------------------
local function detachSprite()
  if S.sprite then X.fire("detach"); if X.rememberFrames then X.rememberFrames(S) end end
  if S.sprite and S.spriteListener then
    pcall(function() S.sprite.events:off(S.spriteListener) end)
  end
  S.sprite, S.spriteListener, S.mesh, S.tex = nil, nil, nil, nil
  -- nothing of this model may reach the next one
  X.dropEdits()
  S.adjust, S.uvSel, S.uvView, S.uvImg, S.lastPaint, S.animCache = nil, nil, nil, nil, nil, nil
  if S.playTimer then pcall(function() S.playTimer:stop() end); S.playTimer = nil end
end

local function onSpriteChange(ev)
  if S then S.animCache, S.refCache = nil, nil end
  if S and S.sprite then pcall(X.noteFrames, ev and ev.fromUndo); X.fire("change", ev) end
  if not S or S.busy or not S.sprite then return end
  local p = S.sprite.properties(KEY)
  if p.mesh == nil then
    S.mesh = M.new(); S.rev = 0
    X.dropEdits(); sanitizeSel()
  elseif (tonumber(p.rev) or 0) ~= S.rev or (type(ev) == "table" and ev.fromUndo) then
    X.dropEdits()
    loadMesh()
  elseif S.stroke and S.tex and (S.tex.w ~= S.sprite.width or S.tex.h ~= S.sprite.height) then
    S.stroke, S.drag = nil, nil   -- the canvas changed its size under the brush
  end
  S.texDirty = true
  pcall(X.pullLayers)
  if Panel._applyScene then pcall(Panel._applyScene) end
  sceneChanged()
end

local function frameModel(vset)
  local mesh = S.mesh
  local mn, mx
  if mesh then
    if not vset then
      local hid = hiddenSet()
      vset = {}
      for _, f in ipairs(mesh.faces) do
        if not hid[f.o] then for _, vi in ipairs(f.v) do vset[vi] = true end end
      end
    end
    -- where it is drawn: animated objects are framed in their pose
    local okp, shown = pcall(X.displayMesh)
    mn, mx = M.bounds(okp and shown or mesh, vset)
  end
  if not mn then
    S.cam.target = { 0, 8, 0 }; S.cam.dist = 48; return
  end
  S.cam.target = { (mn[1]+mx[1])/2, (mn[2]+mx[2])/2, (mn[3]+mx[3])/2 }
  -- the field of view is vertical: a panel taller than wide needs more distance
  local vw = max(16, (S.cw or 640) - TOOL_W)
  local vh = max(16, (S.ch or 480) - HEADER_H - STATUS_H)
  S.cam.dist = max(8, V3.len(V3.sub(mx, mn)) / 2 * 2.6 * max(1, vh / vw))
end

-- Older models (v0.3 and before) kept every object on the same layer(s).
-- Give each object its own layer: the first keeps the existing one, the
-- others get their pixels moved to new layers. One undo step.
function X.linkLayers()
  local map = X.layerMap()
  local missing = {}
  for oi, o in ipairs(S.mesh.objects) do if not map[o.uid] then missing[#missing+1] = oi end end
  if #missing == 0 or app.sprite ~= S.sprite or S.sprite.colorMode ~= ColorMode.RGB then return end
  local base
  if next(map) == nil then
    for _, l in ipairs(X.allLayers(S.sprite)) do
      if l.isImage and not l.isTilemap and not X.layerUid(l) and l.properties(LKEY).over == nil then base = l end  -- topmost plain image layer
    end
  end
  S.busy = true
  pcall(app.transaction, "Link 3D objects to layers", function()
    local first = true
    for _, oi in ipairs(missing) do
      local o = S.mesh.objects[oi]
      if first and base then
        base.properties(LKEY).obj = o.uid
        base.name = o.name
        first = false
      else
        local l = X.createObjLayer(oi)
        if base then
          local src = { [base] = true }
          X.copyRects(base, l, X.rectsOf({ [oi] = true }), true, function(r)
            -- keep pixels still used by the base layer's object
            return X.rectOverlaps(r, { [missing[1]] = true })
          end)
        end
      end
    end
  end)
  S.busy = false
  S.texDirty = true
end

local function attachSprite(spr, force)
  if X.holdSprite and X.holdSprite(spr, force) then return end
  if S.sprite == spr and not force then return end
  detachSprite()
  S.sel = emptySel(S.sel and S.sel.mode)
  S.objSel, S.active = {}, nil
  if isModel(spr) then
    S.sprite = spr
    loadMesh()
    if S.mesh.objects[1] then S.active = 1 end
    pcall(X.linkLayers)
    S.paintAt = nil
    local oi = X.objectOfLayer(app.layer)
    if oi then S.active = oi; S.objSel = { [oi] = true }; X.rememberLayer(oi, app.layer) end
    S.lastLayer, S.syncedActive = app.layer, S.active
    pcall(X.pullLayers)
    S.texDirty = true
    if Panel._applyScene then pcall(Panel._applyScene) end
    S.spriteListener = spr.events:on("change", safe(onSpriteChange))
    S.frameSigs, S.follow, S.pendingFrames = X.readFrameSigs(), {}, nil
    frameModel()
    X.fire("attach")
    S.noKeys = true
  end
  sceneChanged()
end

-- the object follows the layer picked in Aseprite's timeline
function X.followLayer()
  local l = app.layer
  if l == S.lastLayer then return end
  S.lastLayer = l
  local oi = X.objectOfLayer(l)
  if oi then X.rememberLayer(oi, l) end
  if not oi or oi == S.active or S.modal or S.stroke then return end
  S.active, S.syncedActive = oi, oi
  if S.mode == "edit" then
    S.sel = emptySel(S.sel.mode); S.sel.obj = oi
  end
  S.uvSel = nil
  S.objSel = { [oi] = true }
end

-- names / visibility changed in the timeline
function X.pullLayers()
  if not S.sprite or not S.mesh then return end
  local sig = X.layerSignature()
  if sig == S.layerSig then return end
  S.layerSig = sig
  local map = X.layerMap()
  for _, o in ipairs(S.mesh.objects) do
    local l = map[o.uid]
    if l then
      o.hidden = not X.layerShown(l)
      if l.name ~= o.name and l.name ~= "" then o.name = l.name end
    end
  end
  S.texDirty = true
  sceneChanged()
end

-- the layer follows the object picked in the panel
function X.pushActiveLayer()
  if not S.sprite or S.active == S.syncedActive or app.sprite ~= S.sprite then return end
  S.syncedActive = S.active
  local l = S.active and X.activePaintLayer(S.active)
  if l then
    S.lastLayer = l
    if app.layer ~= l then pcall(function() app.layer = l end) end
  end
end

local function onSiteChange()
  if not S or X.loading then return end
  X.fire("site")
  if app.sprite ~= S.sprite then attachSprite(app.sprite)
  elseif S.busy then S.texDirty = true
    -- (the panel's own step is making layers: a new one has no name tag yet and
    -- would pass for paint of the object below it, and select that)
  elseif S.sprite then
    X.followLayer()
    if S.texFrame ~= app.frame then S.texDirty = true end
    X.pullLayers()
    sceneChanged()
  end
end

-------------------------------------------------------------------------------
-- window placement: margins around Aseprite's editor area, remembered.
-- Drag the panel's outer edge to adjust them.
-------------------------------------------------------------------------------
-- measured on Aseprite's two built-in layouts so the panel's frame lands on
-- Aseprite's own borders: the usual one (palette left, tools right) and the
-- mirrored one. b leaves the timeline free (timeline = its usual height more).
-- Windows and Linux have Aseprite's menu bar inside its window: MENU_BAR more
X.MENU_BAR = 11
X.MARGINS = { default = { l = 81, t = 38, r = 19, b = 18, timeline = 154 }, mirrored = { l = 22, t = 38, r = 80, b = 18, timeline = 154 } }
local MARGINS_VERSION = 3

function X.timelineOpen()
  local ok, open = pcall(function() return app.preferences.general.visible_timeline end)
  return not ok or open ~= false
end

local function margins()
  if prefs.marginsVersion ~= MARGINS_VERSION then
    prefs.margins = nil
    prefs.marginsVersion = MARGINS_VERSION
  end
  local ok, layout = pcall(function() return app.preferences.general.workspace_layout end)
  local d = X.MARGINS[ok and layout == "_mirrored_default_" and "mirrored" or "default"]
  local m = type(prefs.margins) == "table" and prefs.margins or {}
  return { l = m.l or d.l, t = m.t or d.t + (X.MAC and 0 or X.MENU_BAR), r = m.r or d.r, b = m.b or d.b + (X.timelineOpen() and d.timeline or 0) }
end

local function workspaceRect()
  local W, H = 1280, 800
  pcall(function() W, H = app.window.width, app.window.height end)
  local m = margins()
  -- (never off the screen, whatever was typed or however small the window is)
  m.l, m.t = max(0, min(m.l, W - 200)), max(0, min(m.t, H - 160))
  m.r, m.b = max(0, m.r), max(0, m.b)
  return m.l, m.t, max(200, W - m.l - m.r), max(160, H - m.t - m.b)
end

local function panelBounds()
  local x, y, w, h = workspaceRect()
  local split, barH = prefs.split or 0, nil
  if X.boundsNow then split, barH = X.boundsNow(split) end
  if barH then h = barH end
  if split > 0 then
    local leftW = floor(w * split)
    x, w = x + leftW, w - leftW
  end
  return Rectangle(x, y, w, h)
end

X.panelBounds = panelBounds

local function applyBounds()
  if S and S.dlg then
    pcall(function() S.dlg.bounds = panelBounds() end)
    S.sceneDirty = true
  end
end

local function toggleSplit()
  if (prefs.split or 0) > 0 then prefs.split = 0 else prefs.split = 0.4 end
  applyBounds()
  if X.showCanvas then X.showCanvas() end
end

local function resetPosition()
  prefs.margins = nil
  prefs.split = 0
  applyBounds()
  say("Panel position reset")
end

function X.positionDialog()
  local m = margins()
  local d = Dialog { title = "Panel Position" }
  X.note(d, "Room left free around the 3D view, in pixels. You can also drag the panel's edges.")
  d:number { id = "l", label = "Left", text = tostring(m.l), decimals = 0 }
  d:number { id = "t", label = "Top", text = tostring(m.t), decimals = 0 }
  d:number { id = "r", label = "Right", text = tostring(m.r), decimals = 0 }
  d:number { id = "b", label = "Bottom", text = tostring(m.b), decimals = 0 }
  d:slider { id = "split", label = "Canvas on the left %", min = 0, max = 70, value = floor((prefs.split or 0) * 100) }
  d:button { id = "ok", text = "OK", focus = true }
  d:button { id = "reset", text = "Defaults" }
  d:button { id = "cancel", text = "Cancel" }
  d:show(); X.keysLost()
  local data = d.data
  if data.reset then
    resetPosition()
    return
  elseif data.ok then
    prefs.margins = { l = floor(tonumber(data.l) or m.l), t = floor(tonumber(data.t) or m.t),
                      r = floor(tonumber(data.r) or m.r), b = floor(tonumber(data.b) or m.b) }
    prefs.split = data.split / 100
  else
    return
  end
  applyBounds()
end

-------------------------------------------------------------------------------
-- viewport region and rendering
-------------------------------------------------------------------------------
local function viewport()
  return TOOL_W, HEADER_H, max(16, S.cw - TOOL_W), max(16, S.ch - HEADER_H - STATUS_H - (S.stripH or 0))
end

-- effective pixel size: coarser while orbiting/zooming/dragging (progressive)
local function effScale()
  local ps = S.pixelScale
  if S.lowres then ps = ps * 2 end
  return ps
end

local function ensureBuffers()
  local _, _, vw, vh = viewport()
  local ps = effScale()
  -- rounded up: the last pixels may reach under the frame, but leave no bare strip
  local bw, bh = max(8, ceil(vw / ps)), max(8, ceil(vh / ps))
  local key = bw .. "x" .. bh
  S.bufCache = S.bufCache or {}
  local entry = S.bufCache[key]
  if not entry then
    -- keep at most two sizes (full and interactive)
    local n = 0 for _ in pairs(S.bufCache) do n = n + 1 end
    if n >= 2 then S.bufCache = {} end
    entry = { B = R.newBuffers(bw, bh), img = Image(bw, bh, ColorMode.RGB) }
    S.bufCache[key] = entry
  end
  if S.B ~= entry.B then S.sceneDirty = true end
  S.B, S.img, S.ps = entry.B, entry.img, ps
end


-------------------------------------------------------------------------------
-- animation: object poses keyed on Aseprite's own frames. Stored in the
-- sprite: properties(KEY).anim = { smooth = bool, objs = { [uid] = {
--   { f = frame, t = {x,y,z}, q = {w,x,y,z}, s = {x,y,z} }, ... } } }
-- Object Mode shows the pose of the current frame; Edit / Paint show the
-- model itself (its rest shape).
-------------------------------------------------------------------------------
function X.curFrame()
  return S and S.sprite and X.frameNow().frameNumber or 1
end

-- read once per change: callers get their own copy to edit
local function copyAnim(a)
  local out = { smooth = a.smooth, step = a.step, loop = a.loop, stamp = a.stamp, objs = {} }
  for uid, keys in pairs(a.objs) do
    local list = {}
    for i, k in ipairs(keys) do
      list[i] = { f = k.f, t = { k.t[1], k.t[2], k.t[3] }, q = { k.q[1], k.q[2], k.q[3], k.q[4] }, s = { k.s[1], k.s[2], k.s[3] } }
    end
    out.objs[uid] = list
  end
  return out
end

function X.animData(readOnly)
  if S and S.animCache and S.animCache.sprite == S.sprite then
    return readOnly and S.animCache.data or copyAnim(S.animCache.data)
  end
  local data = X.readAnim()
  if S and S.sprite then
    S.animToken = (S.animToken or 0) + 1
    S.animCache = { sprite = S.sprite, data = data }
  end
  return readOnly and data or copyAnim(data)
end

-- a key read from the file: all its numbers are there
function X.goodKey(k)
  if type(k) ~= "table" or type(k.f) ~= "number" then return false end
  for name, n in pairs({ t = 3, q = 4, s = 3 }) do
    if type(k[name]) ~= "table" then return false end
    for i = 1, n do if type(k[name][i]) ~= "number" then return false end end
  end
  return true
end

function X.readAnim()
  local out = { smooth = false, objs = {} }
  if not (S and S.sprite) then return out end
  local t = S.sprite.properties(KEY).anim
  if type(t) ~= "table" then return out end
  out.smooth, out.step, out.loop, out.stamp = t.smooth == true, t.step == true, t.loop == true, t.stamp
  for uid, keys in pairs(type(t.objs) == "table" and t.objs or {}) do
    local list = {}
    for _, k in ipairs(type(keys) == "table" and keys or {}) do
      if X.goodKey(k) then
        list[#list+1] = { f = k.f, t = { k.t[1], k.t[2], k.t[3] }, q = { k.q[1], k.q[2], k.q[3], k.q[4] }, s = { k.s[1], k.s[2], k.s[3] } }
      end
    end
    table.sort(list, function(a, b) return a.f < b.f end)
    if #list > 0 then out.objs[tostring(uid)] = list end
  end
  return out
end

function X.nextFrameId(anim)
  local fr = type(anim) == "table" and anim.frames
  return type(fr) == "table" and tonumber(fr.next) or nil
end

-- (inside a transaction) saves the keys; true when a pivot had to be pinned
function X.animStore(data)
  local objs = {}
  for uid, keys in pairs(data.objs) do if #keys > 0 then objs[uid] = keys end end
  local p = S.sprite.properties(KEY)
  local kept = X.stampFrames and next(objs) and X.stampFrames(X.nextFrameId(p.anim)) or nil
  p.anim = { smooth = data.smooth == true, step = data.step == true, loop = data.loop == true,
    stamp = data.stamp, objs = objs, frames = kept }
  S.animCache = nil
  return X.freezePivots(data)
end

-- an animated object turns around a stored point: the average of its vertices
-- would move (and shift the whole animation) when its shape is edited
function X.freezePivots(data)
  local any = false
  for oi, o in ipairs(S.mesh and S.mesh.objects or {}) do
    if not o.pivot and data.objs[tostring(o.uid)] then
      local c = M.pivotOf(S.mesh, oi)
      o.pivot = { c[1], c[2], c[3] }
      any = true
    end
  end
  return any
end

function X.animWrite(data, label)
  S.busy = true
  local ok, err = pcall(app.transaction, label or "Animation", function()
    if X.animStore(data) then
      local p = S.sprite.properties(KEY)
      S.rev = (p.rev or 0) + 1
      p.mesh = M.serialize(S.mesh)
      p.rev = S.rev
    end
  end)
  S.busy = false
  S.animCache = nil
  if not ok then error(err, 0) end
  sceneChanged()
end

function X.hasAnim(data)
  data = data or X.animData(true)
  -- (keys of deleted objects stay in the file, so undo can bring them back)
  for _, o in ipairs(S.mesh and S.mesh.objects or {}) do
    if data.objs[tostring(o.uid)] then return true end
  end
  return false
end

-- how the poses between keys are made (see M.poseAt)
function X.interp(data) return data.step and "step" or data.smooth end

-- the innermost Aseprite tag around a frame
function X.tagAt(frame)
  local best
  for _, t in ipairs(S.sprite.tags) do
    local a, b = t.fromFrame.frameNumber, t.toFrame.frameNumber
    if a <= frame and frame <= b and (not best or b - a < best.to - best.from) then
      best = { from = a, to = b, name = t.name, loop = t.repeats ~= 1 }
    end
  end
  return best
end

-- with Loop on, every tag is a clip of its own that flows back to its start
function X.clipAt(data, frame)
  if not data.loop or not S.sprite then return nil end
  return X.tagAt(frame) or { from = 1, to = #S.sprite.frames, loop = true }
end

function X.posesAt(mesh, data, frame)
  local poses, clip, mode = {}, X.clipAt(data, frame), X.interp(data)
  for oi, o in ipairs(mesh.objects) do
    local keys = data.objs[tostring(o.uid)]
    if keys then poses[oi] = M.poseAt(keys, frame, mode, clip) end
  end
  return poses
end

-- every object's world matrix on a frame (nil = at rest)
function X.worldAt(mesh, data, frame)
  return M.worldMatrices(mesh, X.posesAt(mesh, data, frame))
end

-- the model as it stands on a frame (the rest mesh when nothing is animated)
function X.posedMesh(frame, data, extra)
  local cached = not data and not extra
  data = data or X.animData(true)
  local mesh = S.mesh
  if not mesh then return mesh end
  if extra then
    data = copyAnim(data)
    for k, v in pairs(extra) do data.objs[k] = v end
  end
  if not next(data.objs) then return mesh end
  local pc = S.poseCache
  if cached and pc and pc.mesh == mesh and pc.rev == S.rev and pc.frame == frame and pc.token == S.animToken
     and pc.nv == #mesh.verts then
    return pc.posed
  end
  local posed = { verts = M.poseVerts(mesh, X.worldAt(mesh, data, frame)), faces = mesh.faces, objects = mesh.objects }
  if cached then S.poseCache = { mesh = mesh, rev = S.rev, frame = frame, token = S.animToken, nv = #mesh.verts, posed = posed } end
  return posed
end

function X.displayMesh()
  if S.modal and S.modal.anim then return S.mesh end
  if S.mode == "object" or (S.mode == "paint" and prefs.paintPose ~= false) then return X.posedMesh(X.curFrame()) end
  return S.mesh
end

local function setKey(keys, fr, pose)
  local k = { f = fr, t = pose.t, q = pose.q, s = pose.s }
  for i, e in ipairs(keys) do
    if e.f == fr then keys[i] = k; return end
    if e.f > fr then table.insert(keys, i, k); return end
  end
  keys[#keys+1] = k
end
X.setKey = setKey

function X.selectedObjects()
  local hid = hiddenSet()
  local list = {}
  for oi in pairs(S.objSel) do if not hid[oi] and S.mesh.objects[oi] then list[#list+1] = oi end end
  table.sort(list)
  return list
end

function X.insertKey()
  if not S.mesh then return end
  if S.mode ~= "object" then say("Keyframes are set in Object Mode (Tab)"); return end
  local list = X.selectedObjects()
  if #list == 0 then say("Select objects to keyframe"); return end
  local data = X.animData()
  local fr = X.curFrame()
  for _, oi in ipairs(list) do
    local uid = tostring(S.mesh.objects[oi].uid)
    local keys = data.objs[uid] or {}
    setKey(keys, fr, M.poseAt(keys, fr, X.interp(data), X.clipAt(data, fr)) or M.poseIdentity())
    data.objs[uid] = keys
  end
  X.animWrite(data, "Insert Keyframe")
  say("Keyframe on frame " .. fr .. " - go to another frame (Aseprite's timeline), move, rotate or scale")
end

function X.deleteKey(all)
  if not S.mesh or S.mode ~= "object" then return end
  local data = X.animData()
  local fr = X.curFrame()
  local n = 0
  for _, oi in ipairs(X.selectedObjects()) do
    local uid = tostring(S.mesh.objects[oi].uid)
    local keys = data.objs[uid]
    if keys then
      for i = #keys, 1, -1 do
        if all or keys[i].f == fr then table.remove(keys, i); n = n + 1 end
      end
    end
  end
  if n == 0 then say(all and "The selected objects have no animation" or "No keyframe here on frame " .. fr); return end
  X.animWrite(data, all and "Clear Animation" or "Delete Keyframe")
  say(all and "Animation cleared" or ("Deleted " .. n .. " keyframe(s)"))
end

function X.setInterp(mode)
  local data = X.animData()
  data.smooth, data.step = mode == "smooth", mode == "step"
  X.animWrite(data, "Animation In-betweens")
end

function X.toggleLoop()
  local data = X.animData()
  data.loop = not data.loop
  X.animWrite(data, "Loop Animation")
  say(data.loop and "Loop: the last key flows back into the first (each tag loops on its own)" or "Loop off: the last key holds")
end

-- selected objects that are not below another selected one: moving them
-- takes everything below along
function X.selectedRoots()
  local list, sel = {}, X.selectedObjects()
  for _, oi in ipairs(sel) do
    local under = false
    for _, other in ipairs(sel) do if other ~= oi and M.isAncestor(S.mesh, other, oi) then under = true break end end
    if not under then list[#list+1] = oi end
  end
  return list
end

-- a move / rotate / scale made in the 3D view, worked into the keys or (no
-- keys and no auto-key) into the rest shape. Changes mesh and data in place.
-- Returns keyed, restMoved, keysTurned
function X.applyOp(mesh, data, op, fr, dupKeys)
  local poses = X.posesAt(mesh, data, fr)
  local W = M.worldMatrices(mesh, poses)
  local keyed, restMoved, turned = false, false, false
  for _, oi in ipairs(X.selectedRoots()) do
    local uid = tostring(mesh.objects[oi].uid)
    local keys = data.objs[uid]
    local p = M.parentOf(mesh, oi)
    local lop = M.opInside(op, p and W[p])
    if dupKeys and dupKeys[uid] and op.kind == "grab" then
      -- a fresh copy: its whole animation moves along
      for _, k in ipairs(keys) do k.t = V3.add(k.t, lop.move) end
      keyed = true
    elseif (keys and #keys > 0) or S.autoKey then
      keys = keys or {}
      setKey(keys, fr, M.poseCompose(poses[oi] or M.poseIdentity(), M.pivotOf(mesh, oi), lop))
      data.objs[uid] = keys
      keyed = true
    else
      M.transformRest(mesh, M.withChildren(mesh, { [oi] = true }), lop, function(i)
        local k = data.objs[tostring(mesh.objects[i].uid)]
        if k and lop.kind ~= "grab" then turned = true end
        return k
      end)
      restMoved = true
    end
  end
  return keyed, restMoved, turned
end

function X.modalData(m)
  local data = X.animData()
  for uid, keys in pairs(m.anim.dupKeys or {}) do
    local list = {}
    for i, k in ipairs(keys) do list[i] = { f = k.f, t = k.t, q = k.q, s = k.s } end
    data.objs[uid] = list
  end
  return data
end

-- while dragging: show exactly what the click will leave behind
function X.previewModal(m)
  local rest = m.anim.rest
  local mesh = { verts = {}, faces = rest.faces, objects = {} }
  for i, v in ipairs(rest.verts) do mesh.verts[i] = v end
  for i, o in ipairs(rest.objects) do mesh.objects[i] = { name = o.name, uid = o.uid, parent = o.parent, pivot = o.pivot, hidden = o.hidden } end
  local data = X.modalData(m)
  local fr = (m.anim.frame or X.curFrame())
  X.applyOp(mesh, data, m.op, fr, m.anim.dupKeys)
  local W = X.worldAt(mesh, data, fr)
  S.mesh.verts = M.poseVerts(mesh, W)
  m.anim.pivotMesh, m.anim.W = mesh, W
end

-- a confirmed Object Mode move / rotate / scale
function X.finishAnimModal(m)
  S.mesh = m.anim.rest
  if not m.op and not m.anim.commit then return end
  local data = X.modalData(m)
  local fr = (m.anim.frame or X.curFrame())
  local keyed, restMoved, turned = false, false, false
  if m.op then keyed, restMoved, turned = X.applyOp(S.mesh, data, m.op, fr, m.anim.dupKeys) end
  if restMoved or m.anim.commit then
    -- shape and keys in one undo step
    if keyed or turned or m.anim.dupKeys then
      local prev = S.afterCommit
      S.afterCommit = function(...) if prev then prev(...) end; X.animStore(data) end
    end
    commitMesh(m.label)
    S.animCache = nil
  elseif keyed then
    X.animWrite(data, m.label .. " (keyframe)")
  end
  if keyed and m.op then say("Keyframe on frame " .. fr)
  elseif restMoved and X.hasAnim() then say("Moved on every frame (this object has no keys: I or auto-key makes them)")
  else say(nil) end
end

-------------------------------------------------------------------------------
-- parents and pivots
-------------------------------------------------------------------------------
-- hangs object oi on np (nil = on nothing) without moving it: its keys are
-- rewritten; an object without keys keeps its place on frame fr
function X.reparent(mesh, data, oi, np, fr)
  local o = mesh.objects[oi]
  local uid = tostring(o.uid)
  local keys = data.objs[uid]
  local c = M.pivotOf(mesh, oi)
  local frames = {}
  for _, k in ipairs(keys or {}) do frames[#frames+1] = k.f end
  if #frames == 0 then frames[1] = fr end
  local list = {}
  for i, f in ipairs(frames) do
    local W = X.worldAt(mesh, data, f)
    local A = W[oi] or { 1,0,0, 0,1,0, 0,0,1, 0,0,0 }
    if np and W[np] then A = M.xf.mul(M.xf.inverse(W[np]), A) end
    if keys or not M.isIdentity(A) then
      local k = M.matrixPose(A, c)
      k.f = f
      list[#list+1] = k
    end
  end
  data.objs[uid] = #list > 0 and list or nil
  o.parent = np and mesh.objects[np].uid or nil
end

function X.commitWithAnim(label, data)
  S.afterCommit = function() X.animStore(data) end
  commitMesh(label)
  S.animCache = nil
  sceneChanged()
end

function X.setParent()
  if not S.mesh or S.mode ~= "object" then return end
  if S.modal then return end
  local a = S.active
  local list = {}
  for _, oi in ipairs(X.selectedObjects()) do if oi ~= a then list[#list+1] = oi end end
  if not a or #list == 0 then say("Select the children, then Shift+click the parent last (it is the active one)"); return end
  for _, oi in ipairs(list) do
    if M.isAncestor(S.mesh, oi, a) then
      say(S.mesh.objects[a].name .. " already hangs on " .. S.mesh.objects[oi].name .. ": clear that parent first (Alt+P)", true)
      return
    end
  end
  local data, n = X.animData(), 0
  for _, oi in ipairs(list) do
    -- a part of a selected chain keeps its own parent
    local p = M.parentOf(S.mesh, oi)
    if not (p and p ~= a and S.objSel[p]) then X.reparent(S.mesh, data, oi, a, X.curFrame()); n = n + 1 end
  end
  X.commitWithAnim("Set Parent", data)
  say(n .. " object(s) now follow " .. S.mesh.objects[a].name)
end

function X.clearParent()
  if not S.mesh or S.mode ~= "object" or S.modal then return end
  local data, n = X.animData(), 0
  for _, oi in ipairs(X.selectedObjects()) do
    if S.mesh.objects[oi].parent then X.reparent(S.mesh, data, oi, nil, X.curFrame()); n = n + 1 end
  end
  if n == 0 then say("The selected objects have no parent"); return end
  X.commitWithAnim("Clear Parent", data)
  say(n .. " object(s) stand on their own again")
end

-- before objects disappear (delete, join): their children move up to the next
-- parent that stays, or onto `target`
function X.unhook(data, gone, target)
  local mesh = S.mesh
  local function up(oi)
    local p = M.parentOf(mesh, oi)
    while p and gone[p] do p = M.parentOf(mesh, p) end
    return p
  end
  local fr = X.curFrame()
  if target then
    local p = M.parentOf(mesh, target)
    if p and gone[p] then X.reparent(mesh, data, target, up(target), fr) end
  end
  for oi in ipairs(mesh.objects) do
    local p = M.parentOf(mesh, oi)
    if not gone[oi] and oi ~= target and p and gone[p] then
      local np = target
      if not np or M.isAncestor(mesh, oi, np) then np = up(oi) end
      X.reparent(mesh, data, oi, np, fr)
    end
  end
  for oi in pairs(gone) do
    if mesh.objects[oi] then data.objs[tostring(mesh.objects[oi].uid)] = nil end
  end
end

-- a part cut out of an object keeps following it
function X.inheritParent(src, no)
  local s, n = S.mesh.objects[src], S.mesh.objects[no]
  if X.animData(true).objs[tostring(s.uid)] then n.parent = s.uid else n.parent = s.parent end
end

function X.selectChildren()
  if not S.mesh or S.mode ~= "object" then return end
  local before = count(S.objSel)
  S.objSel = M.withChildren(S.mesh, S.objSel)
  if count(S.objSel) == before then say("Nothing hangs on the selected objects") end
  sceneChanged()
end

-- where: "center" | "bottom" | "top" | "selection" (Edit Mode)
function X.setPivot(where)
  if not S.mesh or S.modal then return end
  local mesh, list = S.mesh, {}
  if S.mode == "object" then list = X.selectedObjects() elseif S.active then list = { S.active } end
  if #list == 0 then say("Select an object first"); return end
  local point
  if where == "selection" then
    local vs = S.mode == "edit" and M.selectedVerts(mesh, S.sel) or {}
    if next(vs) == nil then say("In Edit Mode, select the vertices or the face it should turn around, then Set Pivot"); return end
    point = M.center(mesh, vs)
  end
  local data = X.animData()
  for _, oi in ipairs(list) do
    local o = mesh.objects[oi]
    local set = M.objectVerts(mesh, { [oi] = true })
    local p = point
    if not p then
      local mn, mx = M.bounds(mesh, set)
      if where == "center" then p = M.center(mesh, set)
      elseif mn then p = { (mn[1] + mx[1]) / 2, where == "top" and mx[2] or mn[2], (mn[3] + mx[3]) / 2 } end
    end
    if p then
      local keys = data.objs[tostring(o.uid)]
      if keys then
        -- the keyed poses stay where they are, turned around the new point
        local c = M.pivotOf(mesh, oi)
        for i, k in ipairs(keys) do
          local nk = M.matrixPose(M.poseMatrix(k, c), p)
          keys[i] = { f = k.f, t = nk.t, q = k.q, s = k.s }
        end
      end
      if where == "center" and not keys then o.pivot = nil else o.pivot = { p[1], p[2], p[3] } end
    end
  end
  X.commitWithAnim("Set Pivot", data)
  say("Pivot set: R turns " .. (#list == 1 and mesh.objects[list[1]].name or "them") .. " around it")
end

-- pivots in world space of the objects to mark in the view: { x, y, z, oi }
function X.shownPivots()
  local mesh, W = S.mesh, nil
  if S.modal and S.modal.anim then
    mesh, W = S.modal.anim.pivotMesh or S.modal.anim.rest, S.modal.anim.W
  end
  local list = {}
  if S.mode == "edit" then
    if S.active then list[1] = S.active end
    W = {}
  elseif S.mode == "object" then list = X.selectedObjects()
  else return {}, {} end
  if #list > 40 then return {}, {} end
  W = W or X.worldAt(mesh, X.animData(true), X.curFrame())
  local out, links = {}, {}
  local function at(oi)
    local p = M.pivotOf(mesh, oi)
    return W[oi] and M.xf.apply(W[oi], p) or p
  end
  for _, oi in ipairs(list) do
    if mesh.objects[oi] then
      local p = at(oi)
      out[#out+1] = p
      local par = M.parentOf(mesh, oi)
      if par then links[#links+1] = { p, at(par) } end
    end
  end
  return out, links
end

function X.drawPivots(gc, vx, vy)
  if not S.V or not S.mesh then return end
  local c = S.pivotCache
  if not (c and c.V == S.V) then
    local pts, links = X.shownPivots()
    c = { V = S.V, pts = {}, links = {} }
    for _, p in ipairs(pts) do
      local x, y = R.project(S.V, p)
      if x then c.pts[#c.pts+1] = { floor(x * S.ps), floor(y * S.ps) } end
    end
    for _, l in ipairs(links) do
      local x0, y0 = R.project(S.V, l[1])
      local x1, y1 = R.project(S.V, l[2])
      if x0 and x1 then c.links[#c.links+1] = { x0 * S.ps, y0 * S.ps, x1 * S.ps, y1 * S.ps } end
    end
    S.pivotCache = c
  end
  -- dotted line up to the parent, like Blender's relationship lines
  for _, l in ipairs(c.links) do
    local dx, dy = l[3] - l[1], l[4] - l[2]
    local n = min(200, floor(math.sqrt(dx * dx + dy * dy) / 5))
    for i = 1, n do
      local x, y = floor(vx + l[1] + dx * i / n), floor(vy + l[2] + dy * i / n)
      gc.color = Color { r = 0, g = 0, b = 0, a = 150 }
      gc:fillRect(Rectangle(x, y + 1, 2, 2))
      gc.color = Color { r = 235, g = 235, b = 235, a = 220 }
      gc:fillRect(Rectangle(x, y, 2, 2))
    end
  end
  for _, p in ipairs(c.pts) do
    local x, y = vx + p[1], vy + p[2]
    gc.color = Color { r = 0, g = 0, b = 0 }
    gc:fillRect(Rectangle(x - 1, y - 3, 3, 7)); gc:fillRect(Rectangle(x - 3, y - 1, 7, 3)); gc:fillRect(Rectangle(x - 2, y - 2, 5, 5))
    gc.color = T.orange
    gc:fillRect(Rectangle(x - 1, y - 2, 3, 5)); gc:fillRect(Rectangle(x - 2, y - 1, 5, 3))
  end
end

-------------------------------------------------------------------------------
-- poses: copy, paste, paste mirrored, walk cycles
-------------------------------------------------------------------------------
-- the name of the same part on the other side ("Leg.L" -> "Leg.R"), or nil
function X.otherSide(name)
  for _, p in ipairs({ { "[Ll]eft", "left", "right" }, { "[Rr]ight", "right", "left" } }) do
    local a, b = name:find(p[1])
    if a then
      local w = p[3]
      if name:sub(a, a):match("%u") then w = w:sub(1, 1):upper() .. w:sub(2) end
      return name:sub(1, a - 1) .. w .. name:sub(b + 1)
    end
  end
  local swap = { l = "r", r = "l", L = "R", R = "L" }
  local pre, c, post = name:match("^(.*[%._%- ])([lrLR])(.*)$")
  if c and (post == "" or post:match("^[%._%- ]")) then return pre .. swap[c] .. post end
  c, post = name:match("^([lrLR])([%._%- ].*)$")
  if c then return swap[c] .. post end
  return nil
end

-- which object is the mirror twin of which: by name, else by place and size.
-- Returns { [oi] = twin (or itself) }, axis (1 = x, 3 = z)
function X.mirrorPairs()
  local mesh = S.mesh
  local info, byName = {}, {}
  for oi, o in ipairs(mesh.objects) do
    byName[o.name] = oi
    local mn, mx = M.bounds(mesh, M.objectVerts(mesh, { [oi] = true }))
    if mn then
      info[oi] = { c = { (mn[1]+mx[1])/2, (mn[2]+mx[2])/2, (mn[3]+mx[3])/2 }, s = V3.sub(mx, mn) }
    end
  end
  local pairs_, named, dx, dz = {}, 0, 0, 0
  for oi, o in ipairs(mesh.objects) do
    local other = X.otherSide(o.name)
    local tw = other and byName[other]
    if tw and info[oi] and info[tw] then
      pairs_[oi] = tw; named = named + 1
      dx = dx + abs(info[oi].c[1] - info[tw].c[1]); dz = dz + abs(info[oi].c[3] - info[tw].c[3])
    end
  end
  local best
  for _, axis in ipairs({ 1, 3 }) do
    if named == 0 or axis == (dx >= dz and 1 or 3) then
      local planes = { 0 }
      for oi in pairs(info) do if not mesh.objects[oi].parent then planes[#planes+1] = info[oi].c[axis] end end
      for _, pl in ipairs(planes) do
        local found, n = {}, 0
        for oi, a in pairs(info) do
          if not pairs_[oi] and abs(a.c[axis] - pl) > 0.6 then
            for oj, b in pairs(info) do
              local ok = oj ~= oi and not pairs_[oj]
              for k = 1, 3 do
                local want = k == axis and 2 * pl - a.c[k] or a.c[k]
                if abs(b.c[k] - want) > 0.6 or abs(b.s[k] - a.s[k]) > 0.6 then ok = false end
              end
              if ok and not found[oi] then found[oi] = oj; n = n + 1 end
            end
          end
        end
        if not best or n > best.n then best = { n = n, axis = axis, found = found } end
      end
    end
  end
  for oi, tw in pairs(best and best.found or {}) do pairs_[oi] = tw end
  for oi in ipairs(mesh.objects) do pairs_[oi] = pairs_[oi] or oi end
  return pairs_, best and best.axis or 1
end

local POSE
function X.copyPose()
  if not S.mesh or S.mode ~= "object" then return end
  local list = X.selectedObjects()
  if #list == 0 then for oi in ipairs(S.mesh.objects) do list[#list+1] = oi end end
  local poses = X.posesAt(S.mesh, X.animData(true), X.curFrame())
  POSE = {}
  for _, oi in ipairs(list) do
    local o = S.mesh.objects[oi]
    POSE[#POSE+1] = { uid = o.uid, name = o.name, pose = poses[oi] or M.poseIdentity(), moved = poses[oi] ~= nil }
  end
  say("Copied the pose of " .. #POSE .. " object(s) - go to another frame, Ctrl+Shift+V pastes, Alt+Shift+V pastes it mirrored")
end

function X.pastePose(mirrored)
  if not S.mesh or S.mode ~= "object" then return end
  if not POSE then say("Copy a pose first (Ctrl+Shift+C)"); return end
  local data, fr, n = X.animData(), X.curFrame(), 0
  local twins, axis
  if mirrored then twins, axis = X.mirrorPairs() end
  for _, e in ipairs(POSE) do
    local oi
    for i, o in ipairs(S.mesh.objects) do if o.uid == e.uid and o.name == e.name then oi = i end end
    for i, o in ipairs(S.mesh.objects) do if not oi and o.name == e.name then oi = i end end
    if oi and mirrored then oi = twins[oi] end
    if oi then
      local uid = tostring(S.mesh.objects[oi].uid)
      if e.moved or data.objs[uid] then
        data.objs[uid] = data.objs[uid] or {}
        setKey(data.objs[uid], fr, mirrored and M.mirrorPose(e.pose, axis) or e.pose)
        n = n + 1
      end
    end
  end
  if n == 0 then say("Nothing to paste: the copied objects are not in this model or were not posed"); return end
  X.animWrite(data, mirrored and "Paste Pose Mirrored" or "Paste Pose")
  say((mirrored and "Mirrored pose" or "Pose") .. " pasted on frame " .. fr .. " (" .. n .. " objects)")
end

-- a walk cycle from its first half: the second half gets the same keys with
-- left and right swapped
function X.mirrorCycle()
  if not S.mesh or not S.sprite then return end
  local data = X.animData()
  local clip = X.tagAt(X.curFrame()) or { from = 1, to = #S.sprite.frames }
  local n = clip.to - clip.from + 1
  if n < 4 or n % 2 == 1 then say("Needs an even number of frames, 4 or more (here: " .. n .. ")", true); return end
  local half = n // 2
  local twins, axis = X.mirrorPairs()
  local add, any = {}, false
  for oi, o in ipairs(S.mesh.objects) do
    local keys = data.objs[tostring(o.uid)]
    for _, k in ipairs(keys or {}) do
      if k.f >= clip.from and k.f < clip.from + half then
        local tw = tostring(S.mesh.objects[twins[oi]].uid)
        add[tw] = add[tw] or {}
        table.insert(add[tw], { k.f + half, M.mirrorPose(k, axis) })
        any = true
      end
    end
  end
  if not any then say("Key the first half first (frames " .. clip.from .. " to " .. (clip.from + half - 1) .. ")"); return end
  for _, keys in pairs(data.objs) do
    for i = #keys, 1, -1 do
      if keys[i].f >= clip.from + half and keys[i].f <= clip.to then table.remove(keys, i) end
    end
  end
  for uid, list in pairs(add) do
    data.objs[uid] = data.objs[uid] or {}
    for _, e in ipairs(list) do setKey(data.objs[uid], e[1], e[2]) end
  end
  data.loop = true
  X.animWrite(data, "Mirror First Half")
  say("Frames " .. (clip.from + half) .. "-" .. clip.to .. " are the mirror of " .. clip.from .. "-" .. (clip.from + half - 1) .. "; looping is on")
end

-- Alt+G / Alt+R / Alt+S: back to the rest place / rotation / size on this frame
function X.clearPose(what)
  if not S.mesh then return end
  local data, fr, n = X.animData(), X.curFrame(), 0
  local poses = X.posesAt(S.mesh, data, fr)
  for _, oi in ipairs(X.selectedObjects()) do
    local keys = data.objs[tostring(S.mesh.objects[oi].uid)]
    if keys then
      local p, id = poses[oi], M.poseIdentity()
      setKey(keys, fr, { t = (what == "t" or what == "all") and id.t or p.t,
        q = (what == "q" or what == "all") and id.q or p.q, s = (what == "s" or what == "all") and id.s or p.s })
      n = n + 1
    end
  end
  if n == 0 then say("The selected objects have no keys"); return end
  X.animWrite(data, "Clear Pose")
  say((what == "t" and "Position" or what == "q" and "Rotation" or what == "s" and "Size" or "Everything") .. " back to the rest shape on frame " .. fr)
end

-- moves the keys of the selected (or all) objects from one frame to another
function X.moveKeys(from, to)
  if from == to then return end
  local data, n = X.animData(), 0
  for uid in pairs(X.stripUids()) do
    local keys = data.objs[uid]
    for i, k in ipairs(keys or {}) do
      if k.f == from then
        table.remove(keys, i)
        setKey(keys, to, k)
        n = n + 1
        break
      end
    end
  end
  if n == 0 then return end
  X.animWrite(data, "Move Keyframes")
  say("Moved " .. n .. " key(s) from frame " .. from .. " to " .. to)
end

-------------------------------------------------------------------------------
-- frames inserted, deleted or reordered in Aseprite's timeline: the keys
-- follow. Aseprite tells only that "something changed", so every frame is
-- recognized by the ids of the images on it.
-------------------------------------------------------------------------------
function X.readFrameSigs()
  local sigs = {}
  if not S.sprite then return sigs end
  for i = 1, #S.sprite.frames do sigs[i] = {} end
  for li, l in ipairs(X.allLayers(S.sprite)) do
    if l.isImage then
      for _, cel in ipairs(l.cels) do
        local t = sigs[cel.frameNumber]
        if t then t[#t+1] = li .. ":" .. cel.image.id end
      end
    end
  end
  for i, t in ipairs(sigs) do sigs[i] = table.concat(t, " ") end
  return sigs
end

-- old frame -> new frame (false = deleted). nil when nothing moved;
-- nil, true when frames changed in a way that can't be told
function X.frameMap(old, new, cur)
  local no, nn = #old, #new
  if no == nn then
    local at, moved = {}, false
    for i, s in ipairs(new) do
      if s == "" or at[s] then return nil end   -- can't tell them apart
      at[s] = i
    end
    local map = {}
    for i, s in ipairs(old) do
      if not at[s] then return nil end           -- a repainted cel, not a move
      map[i] = at[s]
      if map[i] ~= i then moved = true end
    end
    return moved and map or nil
  end
  -- one block went in or out: find where the rest lines up
  local d = abs(nn - no)
  local small, big = nn > no and old or new, nn > no and new or old
  local fits = {}
  for p = 0, #small do
    local ok = true
    for i = 1, #small do if small[i] ~= big[i <= p and i or i + d] then ok = false break end end
    if ok then fits[#fits+1] = p end
  end
  if #fits == 0 then return nil, true end
  -- several places fit when frames look alike (empty or linked): the new
  -- block holds the current frame; a deleted one leaves the cursor at its place
  local p = fits[#fits]
  for _, q in ipairs(fits) do
    if nn > no and q < cur and cur <= q + d then p = q break end
    if nn < no and q == cur - 1 then p = q break end
  end
  local map = {}
  for i = 1, no do
    if nn > no then map[i] = i <= p and i or i + d
    else map[i] = i <= p and i or (i > p + d and i - d or false) end
  end
  return map
end

function X.noteFrames(fromUndo)
  local old, new = S.frameSigs, X.readFrameSigs()
  S.frameSigs = new
  local stamp = X.animData(true).stamp
  local before = S.lastStamp
  S.lastStamp = stamp
  if S.busy or not old then return end
  if fromUndo then
    -- frames and keys changed in two steps: undo / redo takes them together
    for _, e in ipairs(S.follow or {}) do
      if stamp == e.before and #new == e.n and before == e.after then X.defer(function() app.command.Undo() end)
      elseif stamp == e.before and before == e.before and table.concat(new, "|") == e.sig then
        X.defer(function() app.command.Redo() end)
      end
    end
    return
  end
  if not X.hasAnim() then return end
  local map, lost = X.frameMap(old, new, X.curFrame())
  if lost then say("Frames changed in a way that can't be followed: check the keys", true); return end
  if map then
    if S.pendingFrames then
      local m = S.pendingFrames
      for i, f in pairs(m) do if f then m[i] = map[f] or false end end
    else S.pendingFrames = map end
    X.defer(X.followFrames)
  end
end

function X.followFrames()
  local map = S.pendingFrames
  S.pendingFrames = nil
  if not map or app.sprite ~= S.sprite then return end
  local data = X.animData()
  if not X.moveKeysAlong(data, map) then return end
  local before = data.stamp
  S.followN = (S.followN or 0) + 1
  data.stamp = os.time() * 1000 + S.followN
  S.follow = S.follow or {}
  table.insert(S.follow, { before = before, after = data.stamp, n = #S.sprite.frames, sig = table.concat(S.frameSigs, "|") })
  X.animWrite(data, "Keys Follow Frames")
  S.lastStamp = data.stamp
  say("The keys moved along with the frames")
end

-- runs fn right after Aseprite finished what it is doing (a sprite can't be
-- changed safely from inside its own change event)
function X.defer(fn)
  S.deferred = S.deferred or {}
  table.insert(S.deferred, fn)
  if not S.deferTimer then
    S.deferTimer = Timer { interval = 0.01, ontick = safe(function()
      if not S then return end
      if S.modal or S.stroke then return end   -- wait until the mouse is done
      S.deferTimer:stop()
      X.runDeferred()
    end) }
  end
  S.deferTimer:start()
end

function X.runDeferred()
  local list = S.deferred or {}
  S.deferred = nil
  for _, fn in ipairs(list) do fn() end
end

function X.togglePlay()
  if S.playTimer then
    pcall(function() S.playTimer:stop() end)
    S.playTimer = nil
    say("Stopped")
    return
  end
  if not S.sprite or #S.sprite.frames < 2 then say("Add frames in Aseprite's timeline first (" .. X.K.frame .. ")"); return end
  local spr = S.sprite
  S.playTimer = Timer { interval = app.frame and app.frame.duration or 0.1, ontick = safe(function()
    if not S or not S.playTimer or app.sprite ~= spr then
      if S and S.playTimer then pcall(function() S.playTimer:stop() end); S.playTimer = nil end
      return
    end
    -- the tag around the current frame plays in a loop, like in Aseprite
    local cur = X.curFrame()
    local tag = X.tagAt(cur)
    local a, b = tag and tag.from or 1, tag and tag.to or #spr.frames
    local n = cur >= b and a or cur + 1
    app.frame = spr.frames[n]
    if S and S.playTimer then S.playTimer.interval = max(0.01, spr.frames[n].duration) end
  end) }
  S.playTimer:start()
  say("Playing - Alt+A stops")
end

function X.stepFrame(d)
  if not S.sprite then return end
  local n = #S.sprite.frames
  if n < 2 then say("There is only one frame: " .. X.K.frame .. " adds another"); return end
  app.frame = S.sprite.frames[(X.curFrame() - 1 + d) % n + 1]
end

function X.newFrame()
  if not S.sprite then return end
  pcall(function() app.command.NewFrame() end)
  sceneChanged()
  say("Frame " .. X.curFrame() .. " - a copy of the previous one; move things to key it")
end

local function renderState(opts)
  opts = opts or {}
  return {
    mesh = opts.mesh or X.displayMesh(), tex = S.tex, texByObj = S.texByObj, sel = S.sel, MeshLib = M,
    sun = S.sceneSun,
    ambient = S.scene and (S.scene.ambient or 55) / 100 or nil,
    bands = S.scene and S.scene.bands or nil,
    selVerts = M.selectedVerts(S.mesh, S.sel),
    editing = S.mode == "edit" and not opts.clean and S.active ~= nil,
    active = S.active, hidden = hiddenSet(),
    shading = S.shading, xray = S.xray,
    showGrid = S.grid and not opts.clean,
    camDist = S.cam.dist, camTarget = S.cam.target,
    gridReach = S.mesh and (function()
      local mn, mx = M.bounds(S.mesh)
      if not mn then return 0 end
      return max(abs(mn[1]), abs(mx[1]), abs(mn[3]), abs(mx[3])) * 2
    end)() or 0,
    objSel = (S.mode == "object" and not opts.clean) and S.objSel or nil,
    wireAll = S.mode == "paint" and S.paintWire and not opts.clean,
  }
end

local function renderScene(opts)
  if S.texDirty and S.sprite then refreshTexture() end
  -- the exact size of the view (not of the buffer), so that nothing shifts
  -- when the resolution drops while orbiting
  local _, _, vw, vh = viewport()
  S.V = R.setup(S.cam, vw / S.ps, vh / S.ps)
  local st = renderState(opts)
  R.render(S.B, S.V, st)
  return st
end

local function updateDisplay()
  local now = X.refActive()
  if (now ~= nil) ~= (S.refOn == true) then
    S.refOn = now ~= nil
    X.applySceneBg()
  end
  S.refNow = now
  ensureBuffers()
  if S.sceneDirty then
    local t0 = os.clock()
    local st = renderScene()
    R.toImage(S.B, S.img)
    if S.ps > 1 then
      S.display = Image(S.img)
      S.display:resize(S.B.w * S.ps, S.B.h * S.ps)  -- nearest neighbour
    else
      S.display = S.img
    end
    S.O = R.overlay(S.B, S.V, st, S.ps)
    S.sceneDirty = false
    -- what a frame costs at full resolution (the better of the last two)
    if not S.lowres then
      local ms = (os.clock() - t0) * 1000
      S.fullMs = min(ms, S.lastMs or ms)
      S.lastMs = ms
    end
  end
end

-- repaint only the screen pixels showing the given texels (fast path while painting)
local function recolorTexels(changed, faces)
  local B = S.B
  if not B or not S.tex then return end
  X.flushTexels()
  local tw = S.tex.w
  -- the painted rows no longer match what was read from the layers
  local tx0, ty0, tx1, ty1 = math.huge, math.huge, -1, -1
  S.texTouched = S.texTouched or {}
  for ti in pairs(changed) do
    local x, y = ti % tw, ti // tw
    S.texTouched[y] = true
    if x < tx0 then tx0 = x end
    if x > tx1 then tx1 = x end
    if y < ty0 then ty0 = y end
    if y > ty1 then ty1 = y end
  end
  if tx1 < 0 then return end
  local color, texel, face, fshade, fsel = B.color, B.texel, B.face, B.fshade, B.fsel
  local W = B.w
  local st = S.stroke or {}
  st.uvBox = st.uvBox or {}   -- where each face sits on the texture (fixed during a stroke)
  local dx0, dy0, dx1, dy1 = W, B.h, -1, -1
  for fi in pairs(faces) do
    local fb = B.fbox[fi]
    local f = S.mesh.faces[fi]
    local uvb = st.uvBox[fi]
    if fb and f and f.uv and not uvb then
      local u0, v0, u1, v1 = math.huge, math.huge, -math.huge, -math.huge
      for _, uv in ipairs(f.uv) do
        local u, v = uv[1], uv[2]
        if u < u0 then u0 = u end
        if u > u1 then u1 = u end
        if v < v0 then v0 = v end
        if v > v1 then v1 = v end
      end
      uvb = { u0 - 1, v0 - 1, u1 + 1, v1 + 1 }
      st.uvBox[fi] = uvb
    end
    if fb and uvb and tx0 <= uvb[3] and tx1 >= uvb[1] and ty0 <= uvb[4] and ty1 >= uvb[2] then
      local tex = X.texOf(f.o)
      local pix, sh, sel = tex.pix, fshade[fi] or 1, fsel[fi]
      for y = fb[2], fb[4] do
        local row = y * W + 1
        for x = fb[1], fb[3] do
          local i = row + x
          if face[i] == fi then
            local ti = texel[i]
            if changed[ti] then
              color[i] = R.shadeTexel(pix[ti + 1] or 0, ti % tw, ti // tw, sh, sel)
              if x < dx0 then dx0 = x end
              if x > dx1 then dx1 = x end
              if y < dy0 then dy0 = y end
              if y > dy1 then dy1 = y end
            end
          end
        end
      end
    end
  end
  if dx1 < 0 or not S.display then return end
  -- copy the touched part of the buffer to the picture on screen
  local w, h, ps = dx1 - dx0 + 1, dy1 - dy0 + 1, S.ps
  local fmt, parts = "<" .. string.rep("I4", w), {}
  for y = dy0, dy1 do
    local o = y * W + dx0 + 1
    parts[#parts+1] = string.pack(fmt, table.unpack(color, o, o + w - 1))
  end
  local patch = Image(w, h, ColorMode.RGB)
  patch.bytes = table.concat(parts)
  S.img:drawImage(patch, Point(dx0, dy0))
  if S.display ~= S.img then
    patch:resize(w * ps, h * ps)
    S.display:drawImage(patch, Point(dx0 * ps, dy0 * ps))
  end
end

-------------------------------------------------------------------------------
-- painting
-------------------------------------------------------------------------------
-- (lx, ly) are viewport-local UI coordinates
local function pickAt(lx, ly)
  if not S.B or not S.mesh or not S.tex then return nil end
  local ps = S.ps
  local bx, by = floor(lx / ps), floor(ly / ps)
  if bx < 0 or by < 0 or bx >= S.B.w or by >= S.B.h then return nil end
  local i = by * S.B.w + bx + 1
  local fi = S.B.face[i]
  if not fi or fi == 0 or not S.mesh.faces[fi] then return nil end
  local ti = S.B.texel[i]
  if not ti or ti < 0 then return { face = fi } end
  return { face = fi, tx = ti % S.tex.w, ty = ti // S.tex.w }
end

-- the layer a face's pixels live on: its object's layer, else the active layer
function X.faceLayer(fi)
  local f = S.mesh.faces[fi]
  -- one Layer object per object for the whole stroke (Layer userdata are
  -- new objects on every lookup, so they can't be used as table keys)
  local st = S.stroke
  if st and f and st.layerOf and st.layerOf[f.o] then return st.layerOf[f.o] end
  local l = X.faceLayer_(f)
  if st and f then st.layerOf = st.layerOf or {}; st.layerOf[f.o] = l end
  return l
end

local function beginStroke()
  if app.sprite ~= S.sprite then error("switch to the model's tab first") end
  if S.sprite.colorMode ~= ColorMode.RGB then error("painting needs an RGB sprite") end
  if X.beforeStroke then X.beforeStroke() end   -- (x_mirror.lua)
  local frame = X.frameNow()
  S.stroke = { frame = frame, layers = {}, changed = false, orig = {}, frames = {}, mirrors = {}, rects = {} }
  X.stepDone("paint")
end

-- full-canvas working image of a layer for the current stroke
function X.strokeImage(layer)
  local st = S.stroke
  local e = st.layers[layer]
  if not e then
    e = { layer = layer, img = X.celImage(layer, st.frame) }
    st.layers[layer] = e
  end
  return e.img
end

local function texFor(fi)
  local f = S.mesh.faces[fi]
  return (S.texByObj and S.texByObj[f.o]) or S.tex
end

-- the texels a face covers: { [y * 65536 + x] = true } (kept until the mesh changes)
function X.faceCells(fi)
  local c = S.cellCache
  if not c or c.mesh ~= S.mesh or c.rev ~= S.rev then c = { mesh = S.mesh, rev = S.rev }; S.cellCache = c end
  local cells = c[fi]
  if not cells then
    cells = {}
    for _, r in ipairs(M.faceCover(S.mesh.faces[fi])) do
      for xx = r.x, r.x + r.w - 1 do cells[r.y * 65536 + xx] = true end
    end
    c[fi] = cells
  end
  return cells
end

-- "Paint only selected faces" (M): Edit Mode's face selection is the mask
-- (x_mirror.lua adds the twins of the selected faces)
function X.inMask(fi)
  if not S.paintMask or next(S.sel.faces) == nil then return true end
  return S.sel.faces[fi] == true
end
-- (x_layers.lua adds closed layers)
function X.canPaint(fi) return X.inMask(fi) end

-- may this texel be painted? (x_select.lua adds the pixel selection)
function X.canTexel(fi, x, y) return X.canPaint(fi) end

-- faces across each edge of a face: { {fi, k, gi, j}, ... } (same object)
function X.faceNeighbours(fi)
  local c = S.nbCache
  if not c or c.mesh ~= S.mesh or c.rev ~= S.rev then
    c = { mesh = S.mesh, rev = S.rev, edges = {} }
    for gi, g in ipairs(S.mesh.faces) do
      if g.uv then
        local n = #g.v
        for k = 1, n do
          local key = M.ekey(g.v[k], g.v[k % n + 1])
          local l = c.edges[key]
          if not l then l = {}; c.edges[key] = l end
          l[#l+1] = gi; l[#l+1] = k
        end
      end
    end
    S.nbCache = c
  end
  local out = {}
  local f = S.mesh.faces[fi]
  local n = #f.v
  for k = 1, n do
    local l = c.edges[M.ekey(f.v[k], f.v[k % n + 1])] or {}
    for i = 1, #l, 2 do
      if l[i] ~= fi and S.mesh.faces[l[i]].o == f.o then out[#out+1] = { k = k, gi = l[i], j = l[i + 1] } end
    end
  end
  return out
end

-- is any pixel of this face on screen (not only behind others)?
function X.faceSeen(fi)
  local B = S.B
  local fb = B.fbox[fi]
  if not fb then return false end
  local c = S.seenCache
  if not c or c.B ~= B or c.O ~= S.O then c = { B = B, O = S.O }; S.seenCache = c end
  if c[fi] == nil then
    c[fi] = false
    for y = fb[2], fb[4] do
      local row = y * B.w + 1
      for x = fb[1], fb[3] do if B.face[row + x] == fi then c[fi] = true; return true end end
    end
  end
  return c[fi]
end

-- The texture around face fi folded flat: calls visit(gi, T) for the face and
-- its neighbours, nearest first. T = {a, b, c, d, tx, ty} takes texel
-- coordinates of gi back to the plane of fi. visit returns true to go on to
-- the faces next to gi. Only faces you can see take part (all = every face).
function X.unfoldAround(fi, visit, all)
  local mesh = S.mesh
  local queue, seen, at = { { fi, { 1, 0, 0, 1, 0, 0 } } }, { [fi] = true }, 1
  while queue[at] and at <= (all and 5000 or 200) do
    local cur, T0 = queue[at][1], queue[at][2]
    at = at + 1
    if visit(cur, T0) then
      local f = mesh.faces[cur]
      for _, e in ipairs(X.faceNeighbours(cur)) do
        if not seen[e.gi] and (all or X.faceSeen(e.gi)) then
          local A = X.foldOver(cur, e)
          if A then
            seen[e.gi] = true
            queue[#queue+1] = { e.gi, {
              T0[1] * A[1] + T0[2] * A[3], T0[1] * A[2] + T0[2] * A[4],
              T0[3] * A[1] + T0[4] * A[3], T0[3] * A[2] + T0[4] * A[4],
              T0[1] * A[5] + T0[2] * A[6] + T0[5], T0[3] * A[5] + T0[4] * A[6] + T0[6] } }
          end
        end
      end
    end
  end
end

-- the face across edge e of fi folded into fi's plane: { a, b, c, d, tx, ty }
-- takes its texel coordinates to those of fi (nil: an edge without length)
function X.foldOver(fi, e)
  local f, g = S.mesh.faces[fi], S.mesh.faces[e.gi]
  local a1, b1 = f.uv[e.k], f.uv[e.k % #f.v + 1]
  local a2, b2 = g.uv[e.j], g.uv[e.j % #g.v + 1]
  if g.v[e.j] ~= f.v[e.k] then a2, b2 = b2, a2 end
  local x1, y1, x2, y2 = b1[1] - a1[1], b1[2] - a1[2], b2[1] - a2[1], b2[2] - a2[2]
  local l1, l2 = x1 * x1 + y1 * y1, x2 * x2 + y2 * y2
  if l1 <= 1e-6 or l2 <= 1e-6 then return nil end
  -- both sides of the seam must fold open, not over each other
  local mirrored = (X.uvArea(f) > 0) ~= (X.uvArea(g) > 0)
  local s2 = mirrored and -1 or 1
  local yy = y2 * s2
  local len = math.sqrt(l1 * l2)
  local c, sn = (x1 * x2 + y1 * yy) / len, (y1 * x2 - x1 * yy) / len
  -- (x, y) of g -> f's plane
  local A = { c, -sn * s2, sn, c * s2 }
  local mx, my = (a2[1] + b2[1]) / 2, (a2[2] + b2[2]) / 2
  A[5] = (a1[1] + b1[1]) / 2 - (A[1] * mx + A[2] * my)
  A[6] = (a1[2] + b1[2]) / 2 - (A[3] * mx + A[4] * my)
  return A
end

function X.uvArea(f)
  local a, n = 0, #f.uv
  for k = 1, n do local p, q = f.uv[k], f.uv[k % n + 1]; a = a + p[1] * q[2] - q[1] * p[2] end
  return a
end

-- Texels to paint for a set of points on face fi's plane: pts = { {x, y, value}, ... }.
-- Points past the face's edge continue on the visible face next to it.
-- Returns { {x, y, value, face}, ... }   (all: also on faces you cannot see)
function X.spreadTexels(fi, pts, all)
  local out, rest, nRest = {}, {}, 0
  local cells = X.faceCells(fi)
  local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
  for _, p in ipairs(pts) do
    local k = p[2] * 65536 + p[1]
    if cells[k] then out[#out+1] = { p[1], p[2], p[3], fi }
    else
      rest[k] = p; nRest = nRest + 1
      x0, y0, x1, y1 = min(x0, p[1]), min(y0, p[2]), max(x1, p[1]), max(y1, p[2])
    end
  end
  if nRest == 0 then return out end
  X.unfoldAround(fi, function(gi, Q)
    if gi == fi then return true end
    -- the texels of gi that may fall on the points: the points' box, turned
    local bx0, by0, bx1, by1 = math.huge, math.huge, -math.huge, -math.huge
    for i = 0, 3 do
      local x = (i % 2 == 0 and x0 or x1 + 1) - Q[5]
      local y = (i < 2 and y0 or y1 + 1) - Q[6]
      -- (Q is a turn or a mirrored turn: its inverse is the transpose)
      local u, v = Q[1] * x + Q[3] * y, Q[2] * x + Q[4] * y
      bx0, by0, bx1, by1 = min(bx0, u), min(by0, v), max(bx1, u), max(by1, v)
    end
    local r = M.uvRect(S.mesh.faces[gi])
    local gc, hit = nil, false
    for y = max(r.y, floor(by0)), min(r.y + r.h - 1, floor(by1)) do
      for x = max(r.x, floor(bx0)), min(r.x + r.w - 1, floor(bx1)) do
        local px, py = Q[1] * (x + 0.5) + Q[2] * (y + 0.5) + Q[5], Q[3] * (x + 0.5) + Q[4] * (y + 0.5) + Q[6]
        local p = rest[floor(py + 1e-6) * 65536 + floor(px + 1e-6)]
        if p then
          gc = gc or X.faceCells(gi)
          if gc[y * 65536 + x] then out[#out+1] = { x, y, p[3], gi }; hit = true end
        end
      end
    end
    return hit
  end, all)
  return out
end

-- where texel (tx, ty) of face gi lies on face fi's plane (nil: not connected)
function X.texelSeenFrom(fi, gi, tx, ty)
  if fi == gi then return tx, ty end
  local rx, ry
  X.unfoldAround(fi, function(hi, Q)
    if hi == gi and not rx then
      rx = floor(Q[1] * (tx + 0.5) + Q[2] * (ty + 0.5) + Q[5] + 1e-6)
      ry = floor(Q[3] * (tx + 0.5) + Q[4] * (ty + 0.5) + Q[6] + 1e-6)
    end
    return rx == nil
  end)
  return rx, ry
end

-- writes one texel of face fi (clipped to the face's piece of the texture);
-- remembers the old value so shape tools can redraw their preview
function X.putTexel(x, y, value, fi, changed)
  local f = S.mesh.faces[fi]
  -- only texels this face really covers (neighbouring triangles may sit
  -- inside its bounding box)
  if not X.faceCells(fi)[y * 65536 + x] or not X.canTexel(fi, x, y) then return end
  if x < 0 or y < 0 or x >= S.tex.w or y >= S.tex.h then return end
  local layer = X.faceLayer(fi)
  local img = X.strokeImage(layer)
  local ti = y * S.tex.w + x
  local okey = tostring(layer) .. ":" .. ti
  local st = S.stroke
  if st.orig[okey] == nil then
    st.orig[okey] = { layer = layer, x = x, y = y, ti = ti, v = img:getPixel(x, y), tex = texFor(fi), oi = f.o }
  end
  img:drawPixel(x, y, value)
  X.showTexel(f.o, texFor(fi), ti, value, layer)
  changed[ti] = true
  st.changed = true
end

function X.getTexel(x, y, fi)
  local img = X.strokeImage(X.faceLayer(fi))
  if x < 0 or y < 0 or x >= img.width or y >= img.height then return 0 end
  return img:getPixel(x, y)
end

-- mirrored painting: the texel on the face across x = 0
function X.mirrorTexel(x, y, fi)
  local st = S.stroke
  local m = st.mirrors[fi]
  if m == nil then
    local gi = M.mirrorFace(S.mesh, fi, 1)
    local fa = M.faceFrame(S.mesh, S.mesh.faces[fi])
    local fb = gi and M.faceFrame(S.mesh, S.mesh.faces[gi])
    m = (gi and fa and fb) and { gi = gi, fa = fa, fb = fb } or false
    st.mirrors[fi] = m
  end
  if not m then return nil end
  local p = M.frameToWorld(m.fa, x + 0.5, y + 0.5)
  p[1] = -p[1]
  local u, v = M.frameToUV(m.fb, p)
  return floor(u), floor(v), m.gi
end

-- the other texels painted together with this one: { {x, y, face}, ... }
-- (the mirror's; x_paint.lua adds "paint all alike"). nil = none
function X.twins(x, y, fi)
  if not S.mirror then return nil end
  local mx, my, gi = X.mirrorTexel(x, y, fi)
  if mx and (gi ~= fi or mx ~= x or my ~= y) then return { { mx, my, gi } } end
end

local function strokePixel(x, y, value, changed, fi)
  X.putTexel(x, y, value, fi, changed)
  for _, t in ipairs(X.twins(x, y, fi) or {}) do X.putTexel(t[1], t[2], value, t[3], changed) end
end

function X.setBrushSize(n)
  if n < 1 then say("The brush is 1 px already, the smallest") end
  n = max(1, min(64, n))
  S.brush = n
  pcall(function()
    local b = app.brush
    if b.type ~= BrushType.IMAGE then app.brush = Brush { type = b.type, size = n, angle = b.angle } end
  end)
end

-- the brush: Aseprite's own (size, circle / square / custom image brush)
function X.brushMask()
  local ok, b = pcall(function() return Panel._brush or app.brush end)
  local size, kind, img, ang = S.brush, "square", nil, 0
  if ok and b then
    size = max(1, b.size or S.brush)
    if b.type == BrushType.CIRCLE then kind = "circle"
    elseif b.type == BrushType.IMAGE and b.image then kind = "image"; img = b.image
    elseif BrushType.LINE and b.type == BrushType.LINE then kind = "line" end
    if kind ~= "circle" then ang = math.rad(b.angle or 0) end
  end
  S.brush = size
  local pts = {}
  if kind == "image" then
    local w, h = img.width, img.height
    local cx, cy = w // 2, h // 2
    if b.center then cx, cy = b.center.x, b.center.y end
    for y = 0, h - 1 do
      for x = 0, w - 1 do
        local c = img:getPixel(x, y)
        local a
        local col
        if img.colorMode == ColorMode.RGB then a = (c >> 24) & 0xff; col = c
        elseif img.colorMode == ColorMode.GRAY then
          a = (c >> 8) & 0xff
          local v = c & 0xff
          col = (a << 24) | (v << 16) | (v << 8) | v
        else a = c ~= img.spec.transparentColor and 255 or 0 end
        if a > 0 then
          pts[#pts+1] = { x - cx, y - cy, col }
        end
      end
    end
  elseif kind == "line" and size > 1 then
    local function reach(v) return (v < 0 and -1 or 1) * floor(abs(v) * size / 2 + 0.49) end
    local dx, dy = reach(math.cos(ang)), reach(-math.sin(ang))
    local n = max(1, ceil(max(abs(dx), abs(dy)) * 2))
    for i = 0, n do
      pts[#pts+1] = { floor(-dx + 2 * dx * i / n + 0.5), floor(-dy + 2 * dy * i / n + 0.5) }
    end
  elseif ang % (math.pi / 2) > 0.01 and size > 2 then   -- a turned square
    local c, sn, h = math.cos(ang), math.sin(ang), size / 2
    for y = -size, size do for x = -size, size do
      if abs(x * c - y * sn) < h and abs(x * sn + y * c) < h then pts[#pts+1] = { x, y } end
    end end
  else
    local r0 = floor((size - 1) / 2)
    local rr = (size / 2) ^ 2
    for dy = 0, size - 1 do
      for dx = 0, size - 1 do
        local cx, cy = dx - (size - 1) / 2, dy - (size - 1) / 2
        if kind ~= "circle" or size <= 2 or cx * cx + cy * cy <= rr + 0.25 then
          pts[#pts+1] = { dx - r0, dy - r0 }
        end
      end
    end
  end
  return pts
end

-- the texels under the brush at a hit: { {x, y, color or nil, face}, ... }
function X.dabTexels(hit, mask)
  local pts = {}
  for i, d in ipairs(mask) do pts[i] = { hit.tx + d[1], hit.ty + d[2], d[3] } end
  return X.spreadTexels(hit.face, pts)
end

local function paintDab(hit, changed)
  local f = S.mesh.faces[hit.face]
  if not f or not f.uv or not hit.tx then return end
  local tool = S.paintTool
  local fg = app.fgColor.rgbaPixel
  local mask = S.stroke.mask or X.brushMask()
  S.stroke.mask = mask
  if tool == "blur" then
    -- average of the 3x3 neighbourhood inside the face; see-through pixels
    -- only thin the result out, they have no color to give
    local out = {}
    for _, d in ipairs(X.dabTexels(hit, mask)) do
      local x, y, fi = d[1], d[2], d[4]
      local cells = X.faceCells(fi)
      local sr, sg, sb, sa, n = 0, 0, 0, 0, 0
      for oy = -1, 1 do
        for ox = -1, 1 do
          local xx, yy = x + ox, y + oy
          if cells[yy * 65536 + xx] then
            local c = X.getTexel(xx, yy, fi)
            local a = (c >> 24) & 0xff
            sr = sr + (c & 0xff) * a; sg = sg + ((c >> 8) & 0xff) * a; sb = sb + ((c >> 16) & 0xff) * a; sa = sa + a
            n = n + 1
          end
        end
      end
      if n > 0 then
        local function q(v) return sa > 0 and min(255, (v + sa // 2) // sa) or 0 end
        out[#out+1] = { x, y, app.pixelColor.rgba(q(sr), q(sg), q(sb), (sa + n // 2) // n), fi }
      end
    end
    for _, o in ipairs(out) do strokePixel(o[1], o[2], o[3], changed, o[4]) end
  elseif tool == "spray" then
    local r = max(1, S.brush)
    local pts = {}
    for i = 1, max(1, r // 2) do
      local a, d = math.random() * math.pi * 2, math.random() * r
      pts[i] = { hit.tx + floor(math.cos(a) * d + 0.5), hit.ty + floor(math.sin(a) * d + 0.5) }
    end
    for _, d in ipairs(X.spreadTexels(hit.face, pts)) do strokePixel(d[1], d[2], fg, changed, d[4]) end
  else
    local erase = tool == "erase"
    for _, d in ipairs(X.dabTexels(hit, mask)) do
      strokePixel(d[1], d[2], erase and 0 or (d[3] or fg), changed, d[4])
    end
  end
end

-- every face that shows changed texels must be recolored (neighbours across a
-- seam, mirrored and stacked faces): changed = { [texel] = true }
local function recolorAll(changed)
  if not next(changed) or not S.tex then return end
  local w = S.tex.w
  local x0, y0, x1, y1 = math.huge, math.huge, -1, -1
  for ti in pairs(changed) do
    local x, y = ti % w, ti // w
    x0, y0, x1, y1 = min(x0, x), min(y0, y), max(x1, x), max(y1, y)
  end
  local faces = {}
  for fi in pairs(S.B.fbox) do
    local f = S.mesh.faces[fi]
    local r = f and M.uvRect(f)
    if r and r.x <= x1 and r.y <= y1 and r.x + r.w > x0 and r.y + r.h > y0 then faces[fi] = true end
  end
  recolorTexels(changed, faces)
end

-- "Pixel-perfect strokes" (1 px pencil): the corner of an L is taken back,
-- so slow diagonals come out one pixel thin, as in Aseprite
function X.trimCorner(hit, changed)
  local st = S.stroke
  local tr = st.trail or {}
  st.trail = tr
  local n = #tr
  if n > 0 and tr[n].face == hit.face and tr[n].tx == hit.tx and tr[n].ty == hit.ty then return end
  -- (a texel this stroke already passed before is not taken back)
  local ti = hit.ty * S.tex.w + hit.tx
  st.passed = st.passed or {}
  local again = st.passed[hit.face * 2^32 + ti]
  st.passed[hit.face * 2^32 + ti] = true
  tr[n + 1] = { face = hit.face, tx = hit.tx, ty = hit.ty, again = again }
  if #tr > 3 then table.remove(tr, 1) end
  local a, b, c = tr[1], tr[2], tr[3]
  if not c or b.again or a.face ~= b.face or b.face ~= c.face then return end
  if abs(a.tx - c.tx) == 1 and abs(a.ty - c.ty) == 1
    and (b.tx == a.tx or b.ty == a.ty) and (b.tx == c.tx or b.ty == c.ty) then
    X.restoreTexel(b.tx, b.ty, b.face, changed)
    for _, t in ipairs(X.twins(b.tx, b.ty, b.face) or {}) do X.restoreTexel(t[1], t[2], t[3], changed) end
    table.remove(tr, 2)
  end
end

function X.restoreTexel(x, y, fi, changed)
  local st = S.stroke
  local key = tostring(X.faceLayer(fi)) .. ":" .. (y * S.tex.w + x)
  local o = st.orig[key]
  if not o then return end
  st.layers[o.layer].img:drawPixel(o.x, o.y, o.v)
  X.showTexel(o.oi, o.tex, o.ti, o.v, o.layer)
  changed[o.ti] = true
  st.orig[key] = nil
end

-- one step of a freehand stroke, from the last hit to this one. When the
-- mouse jumped over texels, the gap is closed with a straight line of dabs.
function X.strokeTo(hit, changed)
  local st = S.stroke
  local last = st.lastHit
  local function dab(h)
    paintDab(h, changed)
    if S.pixelPerfect and S.brush == 1 and (S.paintTool == "draw" or S.paintTool == "erase") then X.trimCorner(h, changed) end
  end
  if last and last.face == hit.face and S.paintTool ~= "spray" then
    if last.tx == hit.tx and last.ty == hit.ty then return end
    local pts = X.shapeTexels("line", last.tx, last.ty, hit.tx, hit.ty)
    for i = 2, #pts do dab({ face = hit.face, tx = pts[i][1], ty = pts[i][2] }) end
  else
    dab(hit)
  end
  st.lastHit = hit
end

local function paintLine(x0, y0, x1, y1)
  local steps = max(1, floor(max(abs(x1 - x0), abs(y1 - y0)) / max(1, S.ps)))
  local changed = {}
  for i = 0, steps do
    local t = i / steps
    local hit = pickAt(x0 + (x1 - x0) * t, y0 + (y1 - y0) * t)
    -- one dab per texel (keeps blur / spray from piling up)
    if hit and hit.tx then X.strokeTo(hit, changed)
    else S.stroke.lastHit = nil end      -- off the model: do not bridge the gap
  end
  recolorAll(changed)
end

-- line / rectangle / ellipse: texels between two points of the same face
function X.shapeTexels(kind, ax, ay, bx, by)
  local pts = {}
  if kind == "line" then
    local dx, dy = abs(bx - ax), abs(by - ay)
    local n = max(dx, dy)
    for i = 0, n do
      local t = n == 0 and 0 or i / n
      pts[#pts+1] = { floor(ax + (bx - ax) * t + 0.5), floor(ay + (by - ay) * t + 0.5) }
    end
  elseif kind == "rect" then
    local x0, x1, y0, y1 = min(ax, bx), max(ax, bx), min(ay, by), max(ay, by)
    for x = x0, x1 do pts[#pts+1] = { x, y0 }; pts[#pts+1] = { x, y1 } end
    for y = y0 + 1, y1 - 1 do pts[#pts+1] = { x0, y }; pts[#pts+1] = { x1, y } end
  elseif kind == "ellipse" then
    local x0, x1, y0, y1 = min(ax, bx), max(ax, bx), min(ay, by), max(ay, by)
    local cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
    local rx, ry = max(0.5, (x1 - x0) / 2), max(0.5, (y1 - y0) / 2)
    local seen = {}
    local function put(x, y)
      local k = y * 65536 + x
      if not seen[k] then seen[k] = true; pts[#pts+1] = { x, y } end
    end
    -- sample the outline densely, snap to texels
    local n = floor((rx + ry) * 8) + 8
    for i = 0, n - 1 do
      local a = i / n * math.pi * 2
      put(floor(cx + math.cos(a) * rx + 0.5), floor(cy + math.sin(a) * ry + 0.5))
    end
  end
  if S.shapeFilled and kind ~= "line" then
    -- everything between the outline's ends in each row
    local lo, hi = {}, {}
    for _, p in ipairs(pts) do
      lo[p[2]] = min(lo[p[2]] or p[1], p[1]); hi[p[2]] = max(hi[p[2]] or p[1], p[1])
    end
    pts = {}
    for y, a in pairs(lo) do for x = a, hi[y] do pts[#pts+1] = { x, y } end end
  end
  return pts
end

-- Shift: lines go at 0 / 45 / 90 degrees (and 1:2), shapes become square
function X.shapeEnd(kind, ax, ay, bx, by)
  local dx, dy = bx - ax, by - ay
  local w, h = abs(dx), abs(dy)
  local sx, sy = dx < 0 and -1 or 1, dy < 0 and -1 or 1
  if kind ~= "line" then local m = max(w, h); return ax + sx * m, ay + sy * m end
  local slope = max(w, h) > 0 and min(w, h) / max(w, h) or 0
  if slope < 0.25 then if w > h then h = 0 else w = 0 end
  elseif slope < 0.75 then if w > h then h = w // 2 else w = h // 2 end
  else w = max(w, h); h = w end
  return ax + sx * w, ay + sy * h
end

-- widens thin shape points by the brush
function X.brushed(pts)
  local mask = S.stroke.mask or X.brushMask()
  S.stroke.mask = mask
  if #mask <= 1 and not (mask[1] and mask[1][3]) then return pts end
  local out, seen = {}, {}
  for _, p in ipairs(pts) do
    for _, d in ipairs(mask) do
      local x, y = p[1] + d[1], p[2] + d[2]
      local k = y * 65536 + x
      if not seen[k] then seen[k] = true; out[#out+1] = { x, y, d[3] } end
    end
  end
  return out
end

-- redraws the shape preview of the current stroke
function X.updateShape(lx, ly, shift)
  local st = S.stroke
  if not st or not st.shape then return end
  -- put back what the previous preview changed
  local changed = {}
  for key, o in pairs(st.orig) do
    st.layers[o.layer].img:drawPixel(o.x, o.y, o.v)
    X.showTexel(o.oi, o.tex, o.ti, o.v, o.layer)
    changed[o.ti] = true
  end
  st.orig = {}
  st.changed = false
  local hit = pickAt(lx, ly)
  local bx, by = st.shape.tx, st.shape.ty
  local fi = st.shape.face
  local ux, uy
  if hit and hit.tx then ux, uy = X.texelSeenFrom(fi, hit.face, hit.tx, hit.ty) end
  if ux then
    bx, by = ux, uy
  elseif hit and hit.tx then
    -- a face that is not connected: aim through the start face's plane
    local fr = M.faceFrame(S.mesh, S.mesh.faces[fi])
    local hf = M.faceFrame(S.mesh, S.mesh.faces[hit.face])
    if fr and hf then
      local u, v = M.frameToUV(fr, M.frameToWorld(hf, hit.tx + 0.5, hit.ty + 0.5))
      bx, by = floor(u), floor(v)
    end
  end
  -- (off the model the shape stays as it was)
  if not (hit and hit.tx) and st.shape.bx then bx, by = st.shape.bx, st.shape.by end
  st.shape.bx, st.shape.by = bx, by
  if shift then bx, by = X.shapeEnd(st.shape.kind, st.shape.tx, st.shape.ty, bx, by) end
  local value = app.fgColor.rgbaPixel
  local pts = X.brushed(X.shapeTexels(st.shape.kind, st.shape.tx, st.shape.ty, bx, by))
  for _, p in ipairs(X.spreadTexels(fi, pts)) do
    strokePixel(p[1], p[2], p[3] or value, changed, p[4])
  end
  recolorAll(changed)
end

local function endStroke(label)
  X.flushTexels()
  local st = S.stroke
  S.stroke = nil
  if not st or not st.changed then return end
  S.busy = true
  local ok, err = pcall(app.transaction, label or "Paint 3D", function()
    for oi in pairs(st.comp or {}) do X.firmStack(oi) end
    for layer, e in pairs(st.layers) do X.setCelImage(layer, st.frame, e.img) end
  end)
  S.busy = false
  if not ok then error(err, 0) end
  X.strokeDone(st)
  S.texDirty = true
  app.refresh()
  sceneChanged()
end

-- faces that make one flat surface with fi (loop cuts, triangles): fill and
-- other tools treat them as one
function X.flatPatch(fi)
  local out, stack = { [fi] = true }, { fi }
  local n0 = M.faceNormal(S.mesh, S.mesh.faces[fi])
  while #stack > 0 do
    local cur = table.remove(stack)
    for _, e in ipairs(X.faceNeighbours(cur)) do
      if not out[e.gi] and V3.dot(n0, M.faceNormal(S.mesh, S.mesh.faces[e.gi])) > 0.9999 then
        out[e.gi] = true; stack[#stack+1] = e.gi
      end
    end
  end
  return out
end

-- bucket: contiguous area of the clicked color on the clicked flat surface
-- (cuts do not stop it). With Shift, or when the clicked face is one of the
-- faces selected in Edit Mode, the color is replaced on all of them.
local function fillAt(hit, global)
  local f = S.mesh.faces[hit.face]
  if not f or not f.uv or not hit.tx then return end
  if not X.canTexel(hit.face, hit.tx, hit.ty) then X.maskNote(hit); return end
  beginStroke()
  local target = X.seenTexel(hit.tx, hit.ty, hit.face)
  local value = app.fgColor.rgbaPixel
  if target == value then S.stroke = nil return end
  local changed = {}
  local patch = X.flatPatch(hit.face)
  if S.sel.faces[hit.face] then
    patch, global = {}, true
    for fi in pairs(S.sel.faces) do
      if S.mesh.faces[fi] and S.mesh.faces[fi].o == f.o and S.mesh.faces[fi].uv then patch[fi] = true end
    end
  end
  -- collect first, then paint: mirrored pixels must not stop the fill
  local todo = {}
  if global then
    for fi in pairs(patch) do
      for k in pairs(X.faceCells(fi)) do
        local x, y = k % 65536, k // 65536
        if X.seenTexel(x, y, fi) == target then todo[#todo+1] = { x, y, fi } end
      end
    end
  else
    local stack, seen = { { hit.tx, hit.ty, hit.face } }, {}
    while #stack > 0 do
      local p = table.remove(stack)
      local x, y, fi = p[1], p[2], p[3]
      local k = fi * 2^32 + y * 65536 + x
      if not seen[k] then
        seen[k] = true
        if X.faceCells(fi)[y * 65536 + x] then
          if X.canTexel(fi, x, y) and X.seenTexel(x, y, fi) == target then
            todo[#todo+1] = p
            stack[#stack+1] = { x + 1, y, fi }; stack[#stack+1] = { x - 1, y, fi }
            stack[#stack+1] = { x, y + 1, fi }; stack[#stack+1] = { x, y - 1, fi }
          end
        elseif x >= 0 and y >= 0 then
          -- over the edge: on to the other parts of this flat surface
          for _, e in ipairs(X.faceNeighbours(fi)) do
            if patch[e.gi] then
              local nx, ny = X.acrossEdge(fi, e, x, y)
              if nx and X.faceCells(e.gi)[ny * 65536 + nx] then stack[#stack+1] = { nx, ny, e.gi } end
            end
          end
        end
      end
    end
  end
  for _, p in ipairs(todo) do strokePixel(p[1], p[2], value, changed, p[3]) end
  endStroke()
end

-- texel (x, y) just outside face fi, as a texel of the face across edge e
function X.acrossEdge(fi, e, x, y)
  local c = X.frameCache or {}
  if c.mesh ~= S.mesh or c.rev ~= S.rev then c = { mesh = S.mesh, rev = S.rev }; X.frameCache = c end
  local function frame(i)
    if c[i] == nil then c[i] = M.faceFrame(S.mesh, S.mesh.faces[i]) or false end
    return c[i]
  end
  local a, b = frame(fi), frame(e.gi)
  if not a or not b then return nil end
  local u, v = M.frameToUV(b, M.frameToWorld(a, x + 0.5, y + 0.5))
  return floor(u + 1e-6), floor(v + 1e-6)
end

-- changes when the camera does
function X.viewId()
  local c = S.cam
  return string.format("%.4f %.4f %.3f %.2f %.2f %.2f", c.yaw, c.pitch, c.dist, c.target[1], c.target[2], c.target[3])
end

function X.maskNote() say("Only the selected faces take paint (M turns that off)") end

-- Esc during a stroke: nothing happened
function X.cancelStroke()
  S.stroke, S.drag = nil, nil
  S.texDirty = true
  sceneChanged()
end

local function pickColor(hit)
  if not hit.tx then return end
  local tex = texFor(hit.face)
  local p = tex.pix[hit.ty * tex.w + hit.tx + 1] or 0
  app.fgColor = Color { r = p & 0xff, g = (p >> 8) & 0xff, b = (p >> 16) & 0xff, a = (p >> 24) & 0xff }
end

-------------------------------------------------------------------------------
-- selection
-------------------------------------------------------------------------------
local function pickEdge(lx, ly, radius)
  local ps = S.ps
  local bx, by = lx / ps, ly / ps
  return R.pickEdge(S.B, S.V, S.mesh, M.edgeList(S.mesh, activeFilter()), bx, by, (radius or 8) / ps, S.xray)
end

local function toggle(set, key, shift)
  if shift and set[key] then set[key] = nil else set[key] = true end
end

local function clickSelect(lx, ly, shift)
  local ps = S.ps
  if S.mode == "object" then
    if not shift then S.objSel = {} end
    local hit = pickAt(lx, ly)
    if hit then
      local oi = S.mesh.faces[hit.face].o
      if shift and S.objSel[oi] and S.active == oi then S.objSel[oi] = nil
      else S.objSel[oi] = true; S.active = oi end
    end
    sceneChanged()
    return
  end
  local sel = S.sel
  if not shift then sel.verts, sel.edges, sel.faces = {}, {}, {} end
  if sel.mode == "vert" then
    local vi = R.pickVertex(S.B, S.V, S.mesh, lx / ps, ly / ps, max(2, 9 / ps), S.xray, activeVerts())
    if vi then toggle(sel.verts, vi, shift) end
  elseif sel.mode == "edge" then
    local key = pickEdge(lx, ly, 9)
    if key then toggle(sel.edges, key, shift) end
  else
    local hit = pickAt(lx, ly)
    if hit and S.mesh.faces[hit.face].o == S.active then toggle(sel.faces, hit.face, shift) end
  end
  sceneChanged()
end

-- Alt+click: edge loop (vertex / edge mode) or face loop (face mode);
-- Ctrl+Alt+click: the ring of edges side by side
local function loopSelect(lx, ly, shift, ring)
  local key = pickEdge(lx, ly, 14)
  if not key then return end
  local sel = S.sel
  if not shift then sel.verts, sel.edges, sel.faces = {}, {}, {} end
  local filter = activeFilter()
  if sel.mode == "face" then
    local _, faces = M.edgeRing(S.mesh, key, filter)
    for fi in pairs(faces) do sel.faces[fi] = true end
  else
    local loop = ring and M.edgeRing(S.mesh, key, filter) or M.edgeLoop(S.mesh, key, filter)
    for k in pairs(loop) do
      if sel.mode == "edge" then sel.edges[k] = true
      else local a, b = M.edgeVerts(k); sel.verts[a] = true; sel.verts[b] = true end
    end
  end
  sceneChanged()
end

local function boxSelect(d)
  local ps = S.ps
  local x0, x1 = min(d.x0, d.x1) / ps, max(d.x0, d.x1) / ps
  local y0, y1 = min(d.y0, d.y1) / ps, max(d.y0, d.y1) / ps
  local B = S.B
  local function inBox(sx, sy) return sx >= x0 and sx <= x1 and sy >= y0 and sy <= y1 end
  local seen = {}
  for y = max(0, floor(y0)), min(B.h - 1, floor(y1)) do
    for x = max(0, floor(x0)), min(B.w - 1, floor(x1)) do
      local fi = B.face[y * B.w + x + 1]
      if fi and fi > 0 then seen[fi] = true end
    end
  end
  if S.mode == "object" then
    if not d.shift then S.objSel = {} end
    for fi in pairs(seen) do
      local f = S.mesh.faces[fi]
      if f then S.objSel[f.o] = true; S.active = S.active or f.o end
    end
    if next(S.objSel) and not S.objSel[S.active] then S.active = next(S.objSel) end
    sceneChanged()
    return
  end
  local sel = S.sel
  if not d.shift then sel.verts, sel.edges, sel.faces = {}, {}, {} end
  local allow = activeVerts()
  if sel.mode == "vert" then
    for i, p in ipairs(S.mesh.verts) do
      if allow[i] then
        local vis, sx, sy = R.vertexVisible(B, S.V, p, S.xray)
        if vis and inBox(sx, sy) then sel.verts[i] = true end
      end
    end
  elseif sel.mode == "edge" then
    for _, key in ipairs(M.edgeList(S.mesh, activeFilter())) do
      local a, b = M.edgeVerts(key)
      local va, ax, ay = R.vertexVisible(B, S.V, S.mesh.verts[a], S.xray)
      local vb, bx, by = R.vertexVisible(B, S.V, S.mesh.verts[b], S.xray)
      if va and vb and inBox(ax, ay) and inBox(bx, by) then sel.edges[key] = true end
    end
  else
    for fi, f in ipairs(S.mesh.faces) do
      if f.o == S.active then
        local sx, sy = R.project(S.V, M.faceCenter(S.mesh, f))
        if sx and inBox(sx, sy) and (S.xray or seen[fi]) then sel.faces[fi] = true end
      end
    end
  end
  sceneChanged()
end

local function selectAll()
  if #S.mesh.objects == 0 then X.needSel(); return end
  if S.mode == "object" then
    local any = next(S.objSel)
    S.objSel = {}
    if not any then
      for i, o in ipairs(S.mesh.objects) do if not o.hidden then S.objSel[i] = true end end
    end
    sceneChanged()
    return
  end
  local sel = S.sel
  local any = next(sel.verts) or next(sel.faces) or next(sel.edges)
  sel.verts, sel.edges, sel.faces = {}, {}, {}
  if not any then
    local filter = activeFilter()
    if sel.mode == "vert" then sel.verts = activeVerts()
    elseif sel.mode == "edge" then for _, k in ipairs(M.edgeList(S.mesh, filter)) do sel.edges[k] = true end
    else for i, f in ipairs(S.mesh.faces) do if filter(f) then sel.faces[i] = true end end end
  end
  sceneChanged()
end

local function selectLinked()
  if S.mode ~= "edit" or not X.needSel("take everything connected to it") then return end
  local vs = M.selectedVerts(S.mesh, S.sel)
  local filter = activeFilter()
  local grown = true
  while grown do
    grown = false
    for _, f in ipairs(S.mesh.faces) do
      if filter(f) then
        local touch = false
        for _, vi in ipairs(f.v) do if vs[vi] then touch = true break end end
        if touch then
          for _, vi in ipairs(f.v) do if not vs[vi] then vs[vi] = true; grown = true end end
        end
      end
    end
  end
  local sel = S.sel
  if sel.mode == "vert" then sel.verts = vs
  elseif sel.mode == "edge" then
    for _, k in ipairs(M.edgeList(S.mesh, filter)) do
      local a, b = M.edgeVerts(k)
      if vs[a] and vs[b] then sel.edges[k] = true end
    end
  else
    for fi, f in ipairs(S.mesh.faces) do if filter(f) and vs[f.v[1]] then sel.faces[fi] = true end end
  end
  sceneChanged()
end

local function setSelMode(mode)
  if S.sel.mode == mode then return end
  local sel = S.sel
  if S.mesh then
    local vs = M.selectedVerts(S.mesh, sel)
    local filter = activeFilter()
    if mode == "face" then
      local nf = {}
      for fi, f in ipairs(S.mesh.faces) do
        if filter(f) then
          local all = true
          for _, vi in ipairs(f.v) do if not vs[vi] then all = false break end end
          if all then nf[fi] = true end
        end
      end
      sel.faces = nf
    elseif mode == "edge" then
      local ne = {}
      if sel.mode == "face" then
        for fi in pairs(sel.faces) do
          local f = S.mesh.faces[fi]
          if f then
            local n = #f.v
            for k = 1, n do ne[M.ekey(f.v[k], f.v[k % n + 1])] = true end
          end
        end
      else
        for _, k in ipairs(M.edgeList(S.mesh, filter)) do
          local a, b = M.edgeVerts(k)
          if vs[a] and vs[b] then ne[k] = true end
        end
      end
      sel.edges = ne
    else
      sel.verts = vs
    end
  end
  sel.mode = mode
  sceneChanged()
end

-------------------------------------------------------------------------------
-- transforms (G / R / S as in Blender, or drag with the Move/Rotate/Scale tools)
-------------------------------------------------------------------------------
local AXES = { x = { 1, 0, 0 }, y = { 0, 1, 0 }, z = { 0, 0, 1 } }

local function transformSet()
  if S.mode == "object" then
    local hid = hiddenSet()
    local objs = {}
    for oi in pairs(S.objSel) do if not hid[oi] then objs[oi] = true end end
    return M.objectVerts(S.mesh, objs)
  end
  return M.selectedVerts(S.mesh, S.sel)
end

-- the average direction of the selected faces, or of the faces around the
-- selected vertices (nil in Object Mode or when they cancel out)
function X.selNormal()
  if S.mode ~= "edit" then return nil end
  local vs, s = M.selectedVerts(S.mesh, S.sel), { 0, 0, 0 }
  for fi, f in ipairs(S.mesh.faces) do
    local use = false
    if S.sel.mode == "face" then use = S.sel.faces[fi]
    elseif f.o == S.active then for _, vi in ipairs(f.v) do if vs[vi] then use = true break end end end
    if use then s = V3.add(s, M.faceNormal(S.mesh, f)) end
  end
  return V3.len(s) > 1e-3 and V3.norm(s) or nil
end

local function startModal(kind, opts)
  opts = opts or {}
  if not S.mesh then return false end
  -- Object Mode moves the posed objects with everything below them
  -- (keys, children and pivots follow)
  local anim
  if S.mode == "object" then
    anim = { rest = S.mesh, dupKeys = opts.dupKeys, commit = opts.backup ~= nil, frame = X.curFrame() }
    local posed = X.posedMesh(X.curFrame(), nil, opts.dupKeys)
    local verts = {}
    for i, v in ipairs(posed.verts) do verts[i] = v end
    S.mesh = { verts = verts, faces = anim.rest.faces, objects = anim.rest.objects }
  end
  local set = transformSet()
  if next(set) == nil and anim then S.mesh = anim.rest end
  if next(set) == nil then
    if opts.backup then Panel._recover() end   -- the copy / extrusion was not saved yet
    say(S.mode == "object" and "Select an object first: click it, or A for all" or "Select something first: click it, or A for all")
    return false
  end
  local orig = {}
  for vi in pairs(set) do local v = S.mesh.verts[vi]; orig[vi] = { v[1], v[2], v[3] } end
  local center = M.center(S.mesh, set)
  if anim then
    -- one object turns around its pivot
    local roots = X.selectedRoots()
    if #roots == 1 then center = X.shownPivots()[1] or center end
    for vi in pairs(M.objectVerts(S.mesh, M.withChildren(S.mesh, S.objSel))) do
      if not set[vi] then set[vi] = true; local v = S.mesh.verts[vi]; orig[vi] = { v[1], v[2], v[3] } end
    end
  end
  -- mirror: the twins of moved vertices follow (with both sides selected the
  -- + side leads); vertices in the middle stay in the middle
  local twins, middle, mir
  if S.mirror and X.mirTwins and S.mode == "edit" and S.active and kind ~= "inset" then twins, middle, mir = X.mirTwins(set, orig) end
  if anim and S.mirror and X.mirObjects and not opts.backup then anim.twins = X.mirObjects() end
  local V = S.V or R.setup(S.cam, S.B.w, S.B.h)
  local csx, csy, cz = R.project(V, center)
  local ps = S.ps
  local mx, my = opts.mx or (S.mouse and S.mouse.lx) or 0, opts.my or (S.mouse and S.mouse.ly) or 0
  S.modal = {
    kind = kind, set = set, orig = orig, center = center,
    csx = (csx or S.B.w / 2) * ps, csy = (csy or S.B.h / 2) * ps, cz = cz or S.cam.dist,
    sx = mx, sy = my, -- all in viewport UI coordinates
    backup = opts.backup, label = opts.label or kind, drag = opts.drag,
    axis = opts.axis, axisName = opts.axisName, twins = twins, middle = middle, mir = mir, anim = anim,
    normal = opts.axisName == "normal" and opts.axis or X.selNormal(),
  }
  if twins then
    for _, t in pairs(twins) do local v = S.mesh.verts[t]; S.modal.orig[t] = S.modal.orig[t] or { v[1], v[2], v[3] } end
    S.modal.twinOf = {}
    for vi, t in pairs(twins) do S.modal.twinOf[t] = true end
  end
  sceneChanged()
  return true
end

local function rotateAround(p, c, k, ang)
  local v = V3.sub(p, c)
  local cs, sn = math.cos(ang), math.sin(ang)
  local kxv, kdv = V3.cross(k, v), V3.dot(k, v)
  return V3.add(c, {
    v[1]*cs + kxv[1]*sn + k[1]*kdv*(1-cs),
    v[2]*cs + kxv[2]*sn + k[2]*kdv*(1-cs),
    v[3]*cs + kxv[3]*sn + k[3]*kdv*(1-cs),
  })
end

-- the vertex under the mouse that a move with vertex snap (V) jumps to
function X.snapTarget(lx, ly)
  local m, ps = S.modal, S.ps
  local allow, hid = {}, hiddenSet()
  for _, f in ipairs(S.mesh.faces) do
    if not hid[f.o] then for _, vi in ipairs(f.v) do if not m.orig[vi] then allow[vi] = true end end end
  end
  local r = max(3, 14 / ps)
  -- the moving part may cover the target, so a hidden vertex is the second choice
  return R.pickVertex(S.B, S.V, S.mesh, lx / ps, ly / ps, r, false, allow)
    or R.pickVertex(S.B, S.V, S.mesh, lx / ps, ly / ps, r, true, allow)
end

-- a number the way people write it: 5, 2.5, -3
function X.numText(v)
  local t = string.format("%.2f", v):gsub("0+$", ""):gsub("%.$", "")
  return t == "-0" and "0" or t
end

local function updateModal(lx, ly, ctrl)
  local m = S.modal
  if not m then return end
  local V = S.V or R.setup(S.cam, S.B.w, S.B.h)
  local ps = S.ps
  m.ctrl = ctrl == true
  local snap = S.snap ~= (ctrl == true)
  local mesh = S.mesh
  local step = S.gridStep or 1
  local function snapv(x) return floor(x / step + 0.5) * step end
  local typed = m.num and (tonumber(m.num) or 0) or nil
  local where = m.plane and (m.plane == "x" and " in the YZ plane" or m.plane == "y" and " in the XZ plane (flat)" or " in the XY plane")
    or m.axisName and (" along " .. (m.axisName == "normal" and "normal" or m.axisName:upper())) or ""
  local function moves(vi) return not (m.twinOf and m.twinOf[vi]) end
  m.target = nil

  if m.kind == "grab" then
    local dx, dy = (lx - m.sx) / ps, (ly - m.sy) / ps   -- buffer pixels
    local move
    local axis = m.axis
    if typed then
      -- without an axis a typed number goes along X, like in Blender
      axis = axis or (m.plane == "x" and AXES.y or AXES.x)
      if not m.axis then where = " along " .. (m.plane == "x" and "Y" or "X") end
      move = V3.scale(axis, typed)
    elseif m.vsnap then
      local t = X.snapTarget(lx, ly)
      if t then
        -- the moved vertex that was closest to the target on screen at the start
        if not m.from then
          local bd = math.huge
          for vi, o in pairs(m.orig) do
            local sx, sy = R.project(V, o)
            local d = sx and moves(vi) and (sx * ps - m.sx)^2 + (sy * ps - m.sy)^2 or math.huge
            if d < bd or not m.from then m.from, bd = vi, d end
          end
        end
        move = V3.sub(mesh.verts[t], m.orig[m.from])
        if m.axis then move = V3.scale(m.axis, V3.dot(move, m.axis)) end
        if m.plane then move = V3.sub(move, V3.scale(AXES[m.plane], V3.dot(move, AXES[m.plane]))) end
        m.target = { mesh.verts[t][1], mesh.verts[t][2], mesh.verts[t][3] }
      else move = { 0, 0, 0 } end
    elseif m.axis then
      local p0x, p0y = R.project(V, m.center)
      local p1x, p1y = R.project(V, V3.add(m.center, m.axis))
      if not p0x or not p1x then return end
      local ax, ay = p1x - p0x, p1y - p0y
      local l2 = ax*ax + ay*ay
      local t = l2 > 1e-6 and (dx*ax + dy*ay) / l2 or 0
      if snap then t = snapv(t) end
      move = V3.scale(m.axis, t)
    elseif m.plane then
      -- both directions of the plane at once: solve for the two distances
      local A = m.plane == "x" and AXES.y or AXES.x
      local B = m.plane == "z" and AXES.y or AXES.z
      local p0x, p0y = R.project(V, m.center)
      local ax, ay = R.project(V, V3.add(m.center, A))
      local bx, by = R.project(V, V3.add(m.center, B))
      if not p0x or not ax or not bx then return end
      ax, ay, bx, by = ax - p0x, ay - p0y, bx - p0x, by - p0y
      local det = ax * by - bx * ay
      local a, b
      if abs(det) > 0.02 * (ax*ax + ay*ay + bx*bx + by*by) then
        a, b = (dx * by - bx * dy) / det, (ax * dy - dx * ay) / det
      else -- seen from the side: only the direction that can be seen
        local la, lb = ax*ax + ay*ay, bx*bx + by*by
        a = la >= lb and la > 1e-6 and (dx*ax + dy*ay) / la or 0
        b = lb > la and (dx*bx + dy*by) / lb or 0
      end
      if snap then a, b = snapv(a), snapv(b) end
      move = V3.add(V3.scale(A, a), V3.scale(B, b))
    else
      local upp = R.unitsPerPixel(V, m.cz)
      move = V3.add(V3.scale(V.r, dx * upp), V3.scale(V.u, -dy * upp))
      if snap then move = { snapv(move[1]), snapv(move[2]), snapv(move[3]) } end
    end
    for vi, o in pairs(m.orig) do if moves(vi) then mesh.verts[vi] = V3.add(o, move) end end
    m.op = { kind = "grab", move = move }
    if axis then m.info = "Move " .. X.numText(V3.dot(move, axis)) .. " px" .. where
    else m.info = string.format("Move X %s  Y %s  Z %s", X.numText(move[1]), X.numText(move[2]), X.numText(move[3])) .. where end
    if m.vsnap then m.info = m.info .. (m.target and "  > vertex" or "  > point at a vertex") end

  elseif m.kind == "rotate" then
    local ang = math.atan(ly - m.csy, lx - m.csx) - math.atan(m.sy - m.csy, m.sx - m.csx)
    local axis = m.axis or V.f
    if m.axis and V3.dot(axis, V.f) < 0 then ang = -ang end
    if snap then local st = math.rad(15); ang = floor(ang / st + 0.5) * st end
    if ang > math.pi + 1e-6 then ang = ang - 2 * math.pi elseif ang < -math.pi - 1e-6 then ang = ang + 2 * math.pi end
    if typed then ang = math.rad(typed) end
    for vi, o in pairs(m.orig) do if moves(vi) then mesh.verts[vi] = rotateAround(o, m.center, axis, ang) end end
    m.op = { kind = "rotate", axis = axis, ang = ang, center = m.center }
    m.info = "Rotate " .. X.numText(math.deg(ang)) .. " deg" .. where:gsub("along", "around")

  elseif m.kind == "scale" then
    local d0 = math.sqrt((m.sx - m.csx)^2 + (m.sy - m.csy)^2)
    local d1 = math.sqrt((lx - m.csx)^2 + (ly - m.csy)^2)
    local s = d0 > 2 and d1 / d0 or 1
    -- the directions that change, and the biggest size along them
    local dirs = m.axis and { m.axis } or {}
    if not m.axis then for _, n in ipairs({ "x", "y", "z" }) do if n ~= m.plane then dirs[#dirs+1] = AXES[n] end end end
    local size = 0
    for _, d in ipairs(dirs) do
      local lo, hi = math.huge, -math.huge
      for vi in pairs(m.set) do local t = V3.dot(m.orig[vi], d); lo, hi = min(lo, t), max(hi, t) end
      size = max(size, hi - lo)
    end
    if typed then s = typed
    elseif snap then
      -- so that the result is a whole number of pixels wide
      if size > 1e-6 then s = max(size >= step and step or 0, snapv(s * size)) / size else s = floor(s * 4 + 0.5) / 4 end
    end
    for vi, o in pairs(m.orig) do
     if moves(vi) then
      local d = V3.sub(o, m.center)
      local p = { o[1], o[2], o[3] }
      for _, a in ipairs(dirs) do p = V3.add(p, V3.scale(a, V3.dot(d, a) * (s - 1))) end
      mesh.verts[vi] = p
     end
    end
    m.info = "Scale " .. X.numText(s) .. "  (" .. X.numText(size * abs(s)) .. " px)" .. where
    local sv = { s, s, s }
    if m.axis then for k = 1, 3 do if m.axis[k] == 0 then sv[k] = 1 end end end
    if m.plane then for k = 1, 3 do if AXES[m.plane][k] ~= 0 then sv[k] = 1 end end end
    m.op = { kind = "scale", s = sv, center = m.center }

  elseif m.kind == "inset" then
    -- distance of the mouse from the center sets the inset width (pixels)
    local d0 = math.sqrt((m.sx - m.csx)^2 + (m.sy - m.csy)^2)
    local d1 = math.sqrt((lx - m.csx)^2 + (ly - m.csy)^2)
    local upp = R.unitsPerPixel(V, m.cz) / ps
    local amount = max(0, (d0 - d1) * upp)
    if snap then amount = snapv(amount) end
    if typed then amount = max(0, typed) end
    m.amount = M.insetWidth(mesh, m.rig or {}, amount)
    m.info = "Inset " .. X.numText(m.amount) .. " px" .. (typed and "" or "  (move toward the center)")
  end
  if m.anim and m.op then X.previewModal(m) end
  if m.num then m.info = m.info .. "   typed: " .. m.num .. "_" end
  -- mirror twins follow
  if m.twins then X.mirFollow(m) end
  sceneChanged()
end

-- Faces a move / rotate / scale in Edit Mode stretched: they get new UVs at
-- 1 pixel per unit. Corners that stayed in place hold the painting.
-- Returns { redo = {fi = true}, home = {fi = {x, y}}, anchor = {fi = {k...}} }
function X.resizedFaces(m)
  if prefs.uvRefit == false or S.mode ~= "edit" or not m.orig or m.anim then return nil end
  local mesh, out = S.mesh, nil
  local moved = {}
  for vi, o in pairs(m.orig) do
    local p = mesh.verts[vi]
    if p and V3.len(V3.sub(p, o)) > 1e-4 then moved[vi] = o end
  end
  for fi, f in ipairs(mesh.faces) do
    if f.uv and #f.uv == #f.v then
      local touched, still = false, {}
      for k, vi in ipairs(f.v) do
        if moved[vi] then touched = true else still[#still+1] = k end
      end
      -- (UVs that did not fit before were made that way on purpose)
      if touched and not M.uvFits(mesh, f) and M.uvFits(mesh, f, moved) then
        out = out or { redo = {}, home = {}, anchor = {}, given = {} }
        out.given[fi] = M.growFace(mesh, f, still)
        local r = M.uvRect({ uv = out.given[fi] or f.uv })
        out.redo[fi], out.home[fi] = true, { r.x, r.y }
        if #still > 0 then out.anchor[fi] = still end
      end
    end
  end
  return out
end

-- applies the current mouse / typed number again (after a key)
function X.refreshModal()
  local m = S.modal
  if not m then return end
  updateModal(S.mouse and S.mouse.lx or m.sx, S.mouse and S.mouse.ly or m.sy, m.ctrl)
end

-- typing a number during G / R / S / E / I / edge slide; returns true when used
function X.typeNumber(m, k, key)
  local c = k:match("^num(%d)$") or k:match("^(%d)$")
  local n = m.num or ""
  if c then n = n .. c
  elseif k == "period" or k == "comma" or k == "numpaddecimal" or key == "." or key == "," then
    if n:find("%.") then return true end
    n = n .. "."
  elseif k == "minus" or k == "numpadsubtract" or key == "-" then
    n = n:sub(1, 1) == "-" and n:sub(2) or "-" .. n
  elseif k == "backspace" then
    if not m.num then return true end
    n = n:sub(1, -2)
  else return false end
  m.num = n ~= "" and n or nil
  return true
end

-- G, R or S pressed during another one: start over from where it began
function X.switchModal(kind)
  local m = S.modal
  if m.kind == "inset" or m.drag then return end
  if m.anim and kind == "slide" then return end
  if m.anim then S.mesh = m.anim.rest
  else for vi, o in pairs(m.orig) do S.mesh.verts[vi] = { o[1], o[2], o[3] } end end
  S.modal = nil
  if kind == "slide" then X.startSlide(); return end
  local label = m.backup and m.label or ({ grab = "Move", rotate = "Rotate", scale = "Scale" })[kind]
  if startModal(kind, { backup = m.backup, label = label, dupKeys = m.anim and m.anim.dupKeys }) then X.refreshModal() end
end

local function cancelModal()
  local m = S.modal
  if not m then return end
  S.modal = nil
  S.afterCommit = nil
  if m.anim and not m.backup then
    S.mesh = m.anim.rest
  elseif m.backup then
    S.mesh = m.backup.mesh or m.backup
    if m.backup.objSel then S.objSel, S.active = m.backup.objSel, m.backup.active end
    sanitizeSel()
  else
    for vi, o in pairs(m.orig) do S.mesh.verts[vi] = o end
  end
  say("Cancelled")
  sceneChanged()
end

local function confirmModal()
  local m = S.modal
  if not m then return end
  if not m.anim then
    -- nothing moved: no undo step, and no walls without height
    local still = true
    for vi, o in pairs(m.orig) do
      local p = S.mesh.verts[vi]
      if abs(p[1] - o[1]) + abs(p[2] - o[2]) + abs(p[3] - o[3]) > 1e-9 then still = false break end
    end
    if m.kind == "inset" then still = (m.amount or 0) <= 0 end
    if still and (not m.backup or m.label == "Extrude" or m.label == "Inset") then
      cancelModal()
      say(m.backup and (m.label .. ": no distance, nothing added") or nil)
      return
    end
  end
  if m.anim and not m.anim.commit and m.op then
    -- the same for a pose
    local o, still = m.op, false
    if o.kind == "grab" then still = V3.len(o.move) < 1e-9
    elseif o.kind == "rotate" then still = abs(o.ang) < 1e-9
    elseif o.kind == "scale" then still = abs(o.s[1] - 1) + abs(o.s[2] - 1) + abs(o.s[3] - 1) < 1e-9 end
    if still then cancelModal(); say(nil); return end
  end
  S.modal = nil
  if m.anim then
    X.finishAnimModal(m)
    sceneChanged()
    return
  end
  if X.mirConfirm then X.mirConfirm(m) end
  if m.kind ~= "inset" then S.refit = X.resizedFaces(m) end
  commitMesh(m.label)
  say(nil)
end

-- X / Y / Z: along that axis; again: along the selection's normal (Edit Mode);
-- again: free. With Shift: the plane without that axis.
local function setModalAxis(name, plane)
  local m = S.modal
  if not m or m.kind == "inset" then return end
  if plane and m.kind ~= "rotate" then
    m.axis, m.axisName, m.lastAxis = nil, nil, nil
    m.plane = m.plane ~= name and name or nil
  else
    m.plane = nil
    if m.axisName == name and m.normal then
      m.axis, m.axisName, m.lastAxis = m.normal, "normal", name
    elseif m.axisName == name or (m.axisName == "normal" and m.lastAxis == name) then
      m.axis, m.axisName, m.lastAxis = nil, nil, nil
    else m.axis, m.axisName, m.lastAxis = AXES[name], name, nil end
  end
  X.refreshModal()
end

-------------------------------------------------------------------------------
-- edge slide (G G): the selected edges move along their neighbours
-------------------------------------------------------------------------------
function X.startSlide()
  if S.mode ~= "edit" or not S.active then return end
  local keys = {}
  if S.sel.mode == "edge" then for k in pairs(S.sel.edges) do keys[k] = true end
  else
    local vs = M.selectedVerts(S.mesh, S.sel)
    for _, k in ipairs(M.edgeList(S.mesh, activeFilter())) do
      local a, b = M.edgeVerts(k)
      if vs[a] and vs[b] then keys[k] = true end
    end
  end
  local rig, why = X.MM.slideRig(S.mesh, keys, activeFilter())
  if not rig then say("Edge Slide: " .. why); return end
  -- the vertex closest to the mouse decides how far
  local ps, V = S.ps, S.V or R.setup(S.cam, S.B.w, S.B.h)
  local mx, my = S.mouse and S.mouse.lx or 0, S.mouse and S.mouse.ly or 0
  local sl = { rig = rig, backup = M.copy(S.mesh), x0 = mx, y0 = my, t = 0, dirs = {} }
  local bd = math.huge
  for _, it in pairs(rig.items) do
    local sx, sy = R.project(V, it.p)
    if sx and (it[1] or it[2]) then
      local d = (sx * ps - mx)^2 + (sy * ps - my)^2
      if d < bd then
        bd = d
        sl.dirs = {}
        for side = 1, 2 do
          local g = it[side]
          local gx, gy
          if g then gx, gy = R.project(V, g.p) end
          if gx then sl.dirs[side] = { (gx - sx) * ps, (gy - sy) * ps, V3.len(V3.sub(g.p, it.p)) } end
        end
      end
    end
  end
  S.slide = sl
  say("Edge Slide: move the mouse or type pixels, click to place it (Ctrl = free, Esc cancels)")
  X.slideEdges(mx, my, false)
end

function X.slideEdges(lx, ly, ctrl)
  local sl = S.slide
  sl.ctrl = ctrl
  local side, t, l = 1, 0, 0
  if sl.num then
    local v = tonumber(sl.num) or 0
    side = v < 0 and 2 or 1
    if not sl.rig.can[side] then side = 3 - side end
    M.slideTo(S.mesh, sl.rig, side == 1 and 1 or -1, abs(v))
    sl.t = v
    S.modalInfo = "Edge Slide " .. X.numText(abs(v)) .. " px   typed: " .. sl.num .. "_"
  else
    for s = 1, 2 do
      local d = sl.dirs[s]
      local l2 = d and d[1]^2 + d[2]^2 or 0
      if l2 > 1 then
        local u = ((lx - sl.x0) * d[1] + (ly - sl.y0) * d[2]) / l2
        if u > t then side, t, l = s, u, d[3] end
      end
    end
    t = min(t, 0.98)
    local px
    if S.snap ~= (ctrl == true) and l > 0 then
      local step = S.gridStep or 1
      px = min(floor(t * l / step + 0.5) * step, max(0, ceil(l) - 1))
      t = px / l
    end
    sl.t = t
    M.slideTo(S.mesh, sl.rig, side == 1 and t or -t, px)
    S.modalInfo = "Edge Slide " .. X.numText(t * l) .. " px"
  end
  sceneChanged()
end

-------------------------------------------------------------------------------
-- operations
-------------------------------------------------------------------------------
local function needModel()
  if not S.mesh then say("Open or create a 3D model first (menu > New 3D Model)"); return false end
  if S.modal then confirmModal() end
  if S.slide then X.slideEnd(true) end
  return true
end

local function needActive()
  if not needModel() then return false end
  if not activeObj() then say("Select an object first"); return false end
  return true
end

-- something must be selected for this command; says so when it is not
function X.needSel(what)
  if S.mesh and #S.mesh.objects == 0 then say("This model is empty: add a shape first (Shift+A)")
  elseif S.mode == "object" then
    if next(S.objSel) then return true end
    say("Select an object first (click it), then " .. what)
  else
    if next(S.sel.verts) or next(S.sel.edges) or next(S.sel.faces) then return true end
    say("Select a part of the shape first (click it), then " .. what)
  end
  return false
end

-- where a new primitive goes: to the right of everything that is already there
local function newPlacement(size)
  local mn, mx = M.bounds(S.mesh)
  if not mn then return { 0, 0, 0 } end
  return { ceil(mx[1]) + 4 + ceil(size / 2), 0, 0 }
end

local PRIM_NAMES = { lathe = "Lathe", cube = "Cube", plane = "Plane", cylinder = "Cylinder", sphere = "Sphere",
  cone = "Cone", pyramid = "Pyramid", torus = "Torus" }

function X.uvOpts(spr, extra)
  local o = { style = prefs.uvStyle, rotate = prefs.uvRotate, stack = prefs.uvStack or nil,
    srcW = spr.width, srcH = spr.height }
  for k, v in pairs(extra or {}) do o[k] = v end
  return o
end

-- Unwrap new faces. When they do not fit, the texture canvas grows (bottom /
-- right, existing pixels stay where they are) in 16 px steps to the smallest,
-- squarest size that holds them.
-- size: "tight" = the smallest texture there is.
-- Returns ok, info, newW, newH (newW/newH only when the canvas size changes).
function fitUnwrap(mesh, spr, gap, mode, size, extra)
  mode = mode or "smart"
  gap = gap or 1
  local w, h = spr.width, spr.height
  local ok, info, nw, nh
  if size == "tight" then
    ok, info, nw, nh = M.packTight(mesh, gap, mode, X.uvOpts(spr, extra))
  else
    local o = X.uvOpts(spr, extra)
    o.canGrow = prefs.autoGrow ~= false
    ok, info = M.unwrap(mesh, w, h, gap, mode, o)
    if not ok and o.canGrow then
      o.job = info.job
      ok, info, nw, nh = M.unwrapSized(mesh, w, h, 16, gap, mode, o)
    end
  end
  if ok and nw and (nw ~= w or nh ~= h) then return ok, info, nw, nh end
  return ok, info
end

-- uses Aseprite's own Canvas Size command so the editor notices the new size
-- (a plain sprite:crop left the new area undrawn until it was painted on)
function growCanvas(spr, w, h)
  if not (w and h) then return end
  local dw, dh = w - spr.width, h - spr.height
  if dw == 0 and dh == 0 then return end
  local ok = pcall(function()
    app.command.CanvasSize { ui = false, left = 0, top = 0, right = dw, bottom = dh, trimOutside = true }
  end)
  if not ok or spr.width ~= w or spr.height ~= h then spr:crop(Rectangle(0, 0, w, h)) end
end

function fitMessage(ok, info, w, h)
  if not ok then return info.failed .. " faces did not fit the texture (max 2048 px)", true end
  if w then return "Texture is now " .. w .. "x" .. h, false end
  return nil
end

-- clipboard for whole objects (shape + painted pixels); lives while
-- Aseprite runs, so objects can go from one model to another
local CLIP

function X.copyObjects()
  if not needModel() then return end
  local objs = {}
  for oi in pairs(S.objSel) do objs[oi] = true end
  if S.active then objs[S.active] = true end
  if next(objs) == nil then say("Select objects to copy"); return end
  local mesh = S.mesh
  local frame = X.frameNow()
  local clip = { objects = {}, verts = {}, faces = {} }
  local objIdx, vmap = {}, {}
  local order = {}
  for oi in pairs(objs) do order[#order+1] = oi end
  table.sort(order)
  for _, oi in ipairs(order) do
    clip.objects[#clip.objects+1] = { name = mesh.objects[oi].name,
      layers = X.clipStack(oi, frame),
      keys = X.animData().objs[tostring(mesh.objects[oi].uid)],
      pivot = mesh.objects[oi].pivot, sprite = S.sprite, parentUid = mesh.objects[oi].parent }
    objIdx[oi] = #clip.objects
  end
  for _, oi in ipairs(order) do
    local p = M.parentOf(mesh, oi)
    clip.objects[objIdx[oi]].parent = p and objIdx[p]
  end
  for _, f in ipairs(mesh.faces) do
    if objs[f.o] then
      local nf = { v = {}, o = objIdx[f.o] }
      for k, vi in ipairs(f.v) do
        if not vmap[vi] then
          local p = mesh.verts[vi]
          clip.verts[#clip.verts+1] = { p[1], p[2], p[3] }
          vmap[vi] = #clip.verts
        end
        nf.v[k] = vmap[vi]
      end
      if f.uv then
        nf.uv = {}
        for k, uv in ipairs(f.uv) do nf.uv[k] = { uv[1], uv[2] } end
      end
      clip.faces[#clip.faces+1] = nf
    end
  end
  CLIP = clip
  say("Copied " .. #clip.objects .. " object(s) - " .. X.K.mod .. "+V pastes (here or in another model)")
end

function X.pasteObjects()
  if not needModel() then return end
  local clip = CLIP
  if not clip then say("Nothing copied yet (" .. X.K.mod .. "+C in Object Mode)"); return end
  local mesh = S.mesh
  if S.mode ~= "object" then setMode("object") end
  local newObj = {}
  for i, o in ipairs(clip.objects) do newObj[i] = M.addObject(mesh, o.name) end
  for i, o in ipairs(clip.objects) do
    local n = mesh.objects[newObj[i]]
    n.pivot = o.pivot and { o.pivot[1], o.pivot[2], o.pivot[3] } or nil
    if o.parent then n.parent = mesh.objects[newObj[o.parent]].uid
    elseif o.sprite == S.sprite then
      for _, q in ipairs(mesh.objects) do if q.uid == o.parentUid then n.parent = q.uid end end
    end
  end
  local base = #mesh.verts
  for _, p in ipairs(clip.verts) do mesh.verts[#mesh.verts+1] = { p[1], p[2], p[3] } end
  local pasted = {}
  for _, cf in ipairs(clip.faces) do
    local f = { v = {}, o = newObj[cf.o] }
    for k, vi in ipairs(cf.v) do f.v[k] = base + vi end
    mesh.faces[#mesh.faces+1] = f
    pasted[#pasted+1] = { fi = #mesh.faces, old = cf.uv, clip = clip.objects[cf.o].layers }
  end
  S.objSel = {}
  for _, oi in ipairs(newObj) do S.objSel[oi] = true end
  S.active = newObj[1]
  -- after the new faces got their spot on the texture: bring the pixels along
  S.afterCommit = function()
    local adata, anyKeys = X.animData(), false
    for i, o in ipairs(clip.objects) do
      if o.keys then adata.objs[tostring(mesh.objects[newObj[i]].uid)] = o.keys; anyKeys = true end
    end
    if anyKeys then X.animStore(adata) end
    local byObj = {}
    for _, e in ipairs(pasted) do
      local f = mesh.faces[e.fi]
      local fn = e.old and f.uv and M.uvAffine(f.uv, e.old)
      if fn then
        byObj[f.o] = byObj[f.o] or { layers = e.clip }
        table.insert(byObj[f.o], { f = f, fn = fn })
      end
    end
    for _, oi in ipairs(newObj) do if byObj[oi] then X.pasteStack(oi, byObj[oi].layers, byObj[oi]) end end
  end
  local ok = commitMesh("Paste objects")
  if ok then say("Pasted " .. #newObj .. " object(s) in the same place - G moves them") end
end

local function opAddPrimitive(kind, params, place)
  if not needModel() then return end
  local mesh = S.mesh
  local oi
  if S.mode == "edit" and activeObj() then
    oi = S.active
  else
    oi = M.addObject(mesh, PRIM_NAMES[kind] or "Object")
  end
  params = params or M.primDefaults(kind, S.primSize)
  local lr = 0
  for _, q in ipairs(params.profile or {}) do lr = max(lr, q[1] * 2 * (params.wpct or 100) / 100) end
  place = place or newPlacement(max(params.w or 0, params.d or 0, (params.r or 0) * 2, ((params.R or 0) + (params.tube or 0)) * 2, lr, 1))
  local added = X.MM.addPrimitive(mesh, kind, S.primSize, oi, place, params)
  if #added == 0 then
    if S.mode ~= "edit" or not S.mesh.objects[S.active] or oi ~= S.active then table.remove(mesh.objects, oi) end
    say("Nothing to spin: the outline needs a point away from the axis")
    return
  end
  if S.mode == "edit" then
    S.active = oi
    S.sel.verts, S.sel.edges, S.sel.faces = {}, {}, {}
    for _, fi in ipairs(added) do
      local f = mesh.faces[fi]
      S.sel.faces[fi] = true
      local n = #f.v
      for k = 1, n do
        S.sel.verts[f.v[k]] = true
        S.sel.edges[M.ekey(f.v[k], f.v[k % n + 1])] = true
      end
    end
  else
    S.objSel = { [oi] = true }
    S.active = oi
  end
  local ok, info, nw, nh = commitMesh("Add " .. kind)
  if ok and not nw then
    say("Added " .. mesh.objects[oi].name .. (S.mode == "edit" and "" or " (new layer)") .. " - settings bottom left")
  end
  -- the settings box (bottom left) can still change it, until anything else happens
  if ok then
    S.adjust = { kind = kind, params = params, place = place, rev = S.rev, steps = X.undoSteps(), mode = S.mode, name = mesh.objects[oi].name }
  end
end

-- Lathe: draw half of the outline, it is spun around the axis.
X.LATHE_PRESETS = {
  { "Vase", { { 0, 0 }, { 4, 0 }, { 6, 2 }, { 7, 6 }, { 5, 11 }, { 3, 13 }, { 3, 15 }, { 4, 16 } } },
  { "Bottle", { { 0, 0 }, { 5, 0 }, { 5, 9 }, { 4, 11 }, { 2, 12 }, { 2, 16 }, { 3, 17 }, { 0, 17 } } },
  { "Bowl", { { 0, 0 }, { 3, 0 }, { 6, 2 }, { 8, 5 }, { 7, 5 }, { 5, 3 }, { 0, 3 } } },
  { "Mushroom", { { 0, 0 }, { 2, 0 }, { 2, 6 }, { 7, 6 }, { 6, 9 }, { 3, 11 }, { 0, 11 } } },
  { "Column", { { 0, 0 }, { 5, 0 }, { 5, 2 }, { 4, 3 }, { 4, 17 }, { 5, 18 }, { 5, 20 }, { 0, 20 } } },
  { "Cup", { { 0, 0 }, { 3, 0 }, { 4, 1 }, { 4, 8 }, { 3, 8 }, { 3, 1 }, { 0, 1 } } },
}

function X.profileToString(pr)
  local t = {}
  for _, q in ipairs(pr) do t[#t+1] = q[1] .. "," .. q[2] end
  return table.concat(t, ";")
end

function X.profileFromString(str)
  local pr = {}
  for a, b in tostring(str or ""):gmatch("(%-?[%d%.]+),(%-?[%d%.]+)") do pr[#pr+1] = { tonumber(a), tonumber(b) } end
  return #pr >= 2 and pr or nil
end

function X.latheDialog(given)
  if not needModel() then return end
  local profile = given and given.profile or X.profileFromString(prefs.latheProfile) or X.LATHE_PRESETS[1][2]
  local pr = {}
  for i, q in ipairs(profile) do pr[i] = { q[1], q[2] } end
  local seg = given and given.seg or prefs.latheSeg or 8
  if not given then
    local U, CW, CH = 9, 234, 216          -- pixels per unit, canvas size
    local AX, BASE = CW // 2, CH - 10      -- axis x, floor y on the canvas
    local drag, hover
    local d
    local function toCanvas(q) return AX + q[1] * U, BASE - q[2] * U end
    local function fromCanvas(x, y)
      return max(0, min((CW - AX) // U, floor((x - AX) / U + 0.5))), max(0, min(BASE // U, floor((BASE - y) / U + 0.5)))
    end
    local function nearPoint(x, y)
      for i, q in ipairs(pr) do
        local cx, cy = toCanvas(q)
        if abs(cx - x) <= 6 and abs(cy - y) <= 6 then return i end
      end
    end
    local function nearSegment(x, y)
      local best, bd = nil, 7
      for i = 1, #pr - 1 do
        local ax, ay = toCanvas(pr[i]); local bx, by = toCanvas(pr[i + 1])
        local vx, vy = bx - ax, by - ay
        local l2 = vx * vx + vy * vy
        local t = l2 > 0 and max(0, min(1, ((x - ax) * vx + (y - ay) * vy) / l2)) or 0
        local dd = math.sqrt((ax + vx * t - x) ^ 2 + (ay + vy * t - y) ^ 2)
        if dd < bd then best, bd = i, dd end
      end
      return best
    end
    d = Dialog { title = "Lathe: draw half of the outline" }
    d:canvas { id = "c", width = CW, height = CH,
      onpaint = function(ev)
        local gc = ev.context
        gc.antialias = false
        -- (the window may make the canvas bigger than asked)
        CW, CH = gc.width or CW, gc.height or CH
        AX, BASE = CW // 2, CH - 10
        gc.color = Color { r = 52, g = 52, b = 64 }
        gc:fillRect(Rectangle(0, 0, CW, CH))
        gc.color = Color { r = 128, g = 128, b = 128, a = 40 }
        for gx = AX % U, CW, U do gc:fillRect(Rectangle(gx, 0, 1, CH)) end
        for gy = BASE % U, CH, U do gc:fillRect(Rectangle(0, gy, CW, 1)) end
        -- the mirrored side, faint: what the object will look like
        local function poly(mirror, col, wdt)
          gc.color = col
          gc.strokeWidth = wdt
          gc:beginPath()
          for i, q in ipairs(pr) do
            local x, y = toCanvas(q)
            if mirror then x = 2 * AX - x end
            if i == 1 then gc:moveTo(x + 0.5, y + 0.5) else gc:lineTo(x + 0.5, y + 0.5) end
          end
          gc:stroke()
        end
        poly(true, Color { r = 200, g = 200, b = 200, a = 90 }, 1)
        poly(false, Color { r = 255, g = 255, b = 255 }, 2)
        gc.strokeWidth = 1
        gc.color = Color { r = 90, g = 200, b = 90 }
        gc:fillRect(Rectangle(AX, 0, 1, CH))
        gc.color = Color { r = 200, g = 80, b = 80 }
        gc:fillRect(Rectangle(0, BASE, CW, 1))
        for i, q in ipairs(pr) do
          local x, y = toCanvas(q)
          gc.color = (i == hover) and Color { r = 255, g = 160, b = 40 } or Color { r = 240, g = 240, b = 240 }
          gc:fillRect(Rectangle(x - 3, y - 3, 7, 7))
          gc.color = Color { r = 30, g = 30, b = 30 }
          gc:fillRect(Rectangle(x - 2, y - 2, 5, 5))
        end
      end,
      onmousedown = function(ev)
        local i = nearPoint(ev.x, ev.y)
        if ev.button == MouseButton.RIGHT then
          if i and #pr > 2 then table.remove(pr, i); d:repaint() end
          return
        end
        if not i then
          local r, y = fromCanvas(ev.x, ev.y)
          local sgi = nearSegment(ev.x, ev.y)
          if sgi then table.insert(pr, sgi + 1, { r, y }); i = sgi + 1
          else pr[#pr+1] = { r, y }; i = #pr end
        end
        drag = i
        d:repaint()
      end,
      onmousemove = function(ev)
        if drag then
          local r, y = fromCanvas(ev.x, ev.y)
          pr[drag] = { r, y }
        else
          hover = nearPoint(ev.x, ev.y)
        end
        d:repaint()
      end,
      onmouseup = function() drag = nil end,
    }
    local names = {}
    for _, p in ipairs(X.LATHE_PRESETS) do names[#names+1] = p[1] end
    local mine = X.profileFromString(prefs.latheProfile)
    if mine then table.insert(names, 1, "Your last outline") end
    d:combobox { id = "preset", label = "Start from", options = names, option = names[1],
      onchange = function()
        if mine and d.data.preset == names[1] then
          pr = {}
          for i, q in ipairs(mine) do pr[i] = { q[1], q[2] } end
        end
        for _, p in ipairs(X.LATHE_PRESETS) do
          if p[1] == d.data.preset then
            pr = {}
            for i, q in ipairs(p[2]) do pr[i] = { q[1], q[2] } end
          end
        end
        d:repaint()
      end }
    d:number { id = "seg", label = "Sides", text = tostring(seg), decimals = 0 }
    X.note(d, "Click adds a point, drag moves it, right click deletes it. Green = the axis it spins around. 1 square = 1 pixel.")
    d:button { id = "ok", text = "Create", focus = true }
    d:button { id = "cancel", text = "Cancel" }
    X.showWithCanvas(d)
    local data = d.data
    if not data or not data.ok then return end
    seg = max(3, min(64, floor(tonumber(data.seg) or 8)))
  end
  if #pr < 2 then say("The outline needs at least 2 points"); return end
  prefs.latheProfile = X.profileToString(pr)
  prefs.latheSeg = seg
  opAddPrimitive("lathe", { seg = seg, wpct = 100, hpct = 100, profile = pr })
end

-- steps in Aseprite's undo history: tells whether something else (painting,
-- a selection...) happened since the shape was added
function X.undoSteps()
  local ok, n = pcall(function() return S.sprite.undoHistory.undoSteps end)
  return ok and n or nil
end

-- re-makes the last added shape with new settings: undo the add, add again
function X.adjustShape(key, delta)
  local a = S.adjust
  if not a or a.rev ~= S.rev or app.sprite ~= S.sprite or a.steps ~= X.undoSteps() then S.adjust = nil; sceneChanged(); return end
  local spec
  for _, sp in ipairs(a.specs or M.PRIM_PARAMS[a.kind] or {}) do if sp[1] == key then spec = sp end end
  if not spec then return end
  local nv = max(spec[3], min(spec[4], (a.params[key] or spec[3]) + delta * (spec[5] or 1)))
  if nv == a.params[key] then return end
  local params = {}
  for k, v in pairs(a.params) do params[k] = v end
  params[key] = nv
  S.busy = true
  app.command.Undo()
  S.busy = false
  loadMesh()
  pcall(X.pullLayers)
  S.texDirty = true
  if S.mode ~= a.mode then S.mode = a.mode end
  local ok, err = pcall(function()
    if a.redo then a.redo(params) else opAddPrimitive(a.kind, params, a.place) end
  end)
  if not ok then
    app.command.Redo()   -- the shape as it was
    error(err, 0)
  end
end



local function edgesFromVerts(vs)
  local keys = {}
  for _, k in ipairs(M.edgeList(S.mesh, activeFilter())) do
    local a, b = M.edgeVerts(k)
    if vs[a] and vs[b] then keys[k] = true end
  end
  return keys
end

local function opExtrude(drag)
  if not needActive() then return end
  if S.mode ~= "edit" then say("Extrude works in Edit Mode (Tab)"); return end
  local sel = S.sel
  local opts = { label = "Extrude", drag = drag, mx = drag and drag.lx, my = drag and drag.ly }
  if sel.mode == "face" then
    if next(sel.faces) == nil then say("Select faces to extrude"); return end
    local backup = M.copy(S.mesh)
    local nsel, dir = X.MM.extrude(S.mesh, sel)
    if not nsel then return end
    sel.faces = nsel
    opts.backup, opts.axis, opts.axisName = backup, dir, dir and "normal" or nil
  else
    local keys = sel.mode == "edge" and sel.edges or edgesFromVerts(sel.verts)
    if next(keys) == nil then say("Select edges (or two connected vertices) to extrude"); return end
    local backup = M.copy(S.mesh)
    local nedges, nverts = X.MM.extrudeEdges(S.mesh, keys, S.active)
    if sel.mode == "edge" then sel.edges = nedges else sel.verts = nverts end
    opts.backup = backup
  end
  startModal("grab", opts)
end

local function opDuplicate()
  if not needActive() then return end
  if S.mode == "object" then
    if next(S.objSel) == nil then say("Select objects to duplicate"); return end
    local backup = { mesh = M.copy(S.mesh), objSel = S.objSel, active = S.active }
    local ids, faceMap, srcOf = M.duplicateObjects(S.mesh, S.objSel)
    S.afterCommit = function()
      -- the copies get their own layers with the originals' pixels
      local map = X.layerMap()
      local byNew = {}
      for nfi, sfi in pairs(faceMap) do
        local nf, sf = S.mesh.faces[nfi], S.mesh.faces[sfi]
        if nf and sf and nf.uv and sf.uv and not M.isForeignUV(sf) then
          byNew[nf.o] = byNew[nf.o] or {}
          table.insert(byNew[nf.o], { fi = nfi, old = sf.uv, src = S.mesh.objects[sf.o], dst = S.mesh.objects[nf.o] })
        end
      end
      for no in pairs(srcOf) do
        X.ensureObjLayer(no, map)
        -- (pixel by pixel: the originals may lie turned or stretched on the texture)
        if byNew[no] then X.mirCopyPixels(byNew[no]) end
      end
    end
    S.objSel = {}
    for _, oi in ipairs(ids) do S.objSel[oi] = true end
    S.active = ids[#ids]
    -- animated originals: the copies get the same keys
    local data = X.animData(true)
    local dupKeys
    for no, src in pairs(srcOf) do
      local keys = data.objs[tostring(S.mesh.objects[src].uid)]
      if keys then
        dupKeys = dupKeys or {}
        local list = {}
        for i, k in ipairs(keys) do
          list[i] = { f = k.f, t = { k.t[1], k.t[2], k.t[3] }, q = { k.q[1], k.q[2], k.q[3], k.q[4] }, s = { k.s[1], k.s[2], k.s[3] } }
        end
        dupKeys[tostring(S.mesh.objects[no].uid)] = list
      end
    end
    startModal("grab", { backup = backup, label = "Duplicate", dupKeys = dupKeys })
    return
  end
  if S.sel.mode ~= "face" then setSelMode("face") end
  if next(S.sel.faces) == nil then say("Select faces to duplicate"); return end
  local backup = M.copy(S.mesh)
  S.sel.faces = X.MM.duplicate(S.mesh, S.sel)
  startModal("grab", { backup = backup, label = "Duplicate" })
end

local function fixActiveAfterRemap(remap)
  if S.active then S.active = remap[S.active] end
  local ns = {}
  for oi in pairs(S.objSel) do if remap[oi] then ns[remap[oi]] = true end end
  S.objSel = ns
  if not S.active and #S.mesh.objects > 0 then S.active = next(ns) or 1 end
end

local function opDelete()
  if not needModel() then return end
  if S.mode == "object" then
    if not X.needSel("delete it") then return end
    local stacks = X.layerStacks()
    local gone = {}
    for oi in pairs(S.objSel) do gone[S.mesh.objects[oi].uid] = true end
    local data = X.animData()
    X.unhook(data, S.objSel)
    local remap = M.deleteObjects(S.mesh, S.objSel)
    S.objSel = {}
    fixActiveAfterRemap(remap)
    commitMesh("Delete objects", function()
      X.animStore(data)
      for uid in pairs(gone) do X.dropStack(stacks[uid], uid) end
    end)
    return
  end
  local sel = S.sel
  if not X.needSel("delete it") then return end
  local stacks = X.layerStacks()
  X.MM.delete(S.mesh, sel)
  sel.verts, sel.edges, sel.faces = {}, {}, {}
  local before = {}
  for _, o in ipairs(S.mesh.objects) do before[o.uid] = true end
  local remap = M.pruneObjects(S.mesh)
  for _, o in ipairs(S.mesh.objects) do before[o.uid] = nil end
  fixActiveAfterRemap(remap)
  commitMesh("Delete", function()
    for uid in pairs(before) do X.dropStack(stacks[uid], uid) end
  end)
  if not S.active then S.mode = "object" end
end

local function opMerge()
  if not needActive() or S.mode ~= "edit" then return end
  local ok, vi = X.MM.merge(S.mesh, M.selectedVerts(S.mesh, S.sel))
  if ok then
    X.setSel("vert", { [vi or 0] = vi and true })
    commitMesh("Merge")
  else say("Select 2+ vertices to merge") end
end

local function opMakeFace()
  if not needActive() or S.mode ~= "edit" then return end
  local V = S.V or R.setup(S.cam, S.B.w, S.B.h)
  local ok, why = X.MM.makeFace(S.mesh, M.selectedVerts(S.mesh, S.sel), V.f, S.active)
  if ok then commitMesh("Make face")
  else say(why or "Select 3+ vertices (or 2 edges) to make a face") end
end

local function opFlip()
  if not needActive() then return end
  local faces = {}
  if S.mode == "edit" and S.sel.mode == "face" and next(S.sel.faces) then
    faces = S.sel.faces
  else
    local objs = S.mode == "object" and S.objSel or { [S.active] = true }
    for fi, f in ipairs(S.mesh.faces) do if objs[f.o] then faces[fi] = true end end
  end
  if next(faces) == nil then X.needSel("turn its faces around"); return end
  X.MM.flip(S.mesh, { faces = faces })
  commitMesh("Flip normals")
end

-- (inside a transaction) faces that moved from object src to the objects in
-- ids take their pixels along to new layers
function movePiecesToLayers(src, ids)
  local uid = S.mesh.objects[src] and S.mesh.objects[src].uid
  for _, no in ipairs(ids) do
    local stacks, map = X.layerStacks()
    X.copyStack(stacks[uid], map[uid], no, X.rectsOf({ [no] = true }), true,
      function(r) return X.rectOverlaps(r, { [src] = true }) end)
  end
end

function syncLayerVisibility()
  local map = X.layerMap()
  for _, o in ipairs(S.mesh.objects) do
    local l = map[o.uid]
    if l and not o.hidden and not X.layerShown(l) then X.showLayer(l) end
  end
  -- (after a group was opened: the others in it stay hidden)
  for _, o in ipairs(S.mesh.objects) do
    local l = map[o.uid]
    if l and o.hidden and X.layerShown(l) then l.isVisible = false end
  end
end

local function opSeparate()
  if not needActive() or S.mode ~= "edit" then return end
  local faces = {}
  local vs = M.selectedVerts(S.mesh, S.sel)
  for fi, f in ipairs(S.mesh.faces) do
    if f.o == S.active then
      if S.sel.mode == "face" then
        if S.sel.faces[fi] then faces[fi] = true end
      else
        local all = true
        for _, vi in ipairs(f.v) do if not vs[vi] then all = false break end end
        if all then faces[fi] = true end
      end
    end
  end
  if next(faces) == nil then say("Select the faces to separate"); return end
  local src, no = S.active, nil
  local list = X.mirSeparate and X.mirSeparate(S.mesh, faces, src) or { { faces, src, S.mesh.objects[src].name } }
  for _, e in ipairs(list) do
    e.no = M.addObject(S.mesh, e[3])
    M.separateFaces(S.mesh, e[1], e.no)
    X.inheritParent(e[2], e.no)
    no = no or e.no
  end
  S.sel.verts, S.sel.edges, S.sel.faces = {}, {}, {}
  commitMesh("Separate", function() for _, e in ipairs(list) do movePiecesToLayers(e[2], { e.no }) end end)
  say("Separated into " .. S.mesh.objects[no].name .. (list[2] and " and " .. S.mesh.objects[list[2].no].name or ""))
end

local function opSeparateLoose()
  if not needActive() then return end
  local objs = S.mode == "object" and S.objSel or { [S.active] = true }
  local made, pieces = 0, {}
  for oi in pairs(objs) do
    local ids = M.separateLoose(S.mesh, oi)
    for _, no in ipairs(ids) do X.inheritParent(oi, no) end
    made = made + #ids
    pieces[oi] = ids
  end
  if made == 0 then say("Nothing to separate: each object is one piece"); return end
  commitMesh("Separate loose parts", function()
    for oi, ids in pairs(pieces) do movePiecesToLayers(oi, ids) end
  end)
  say(made .. " new objects")
end

local function opJoin()
  if not needActive() or S.mode ~= "object" then return end
  if count(S.objSel) < 2 then say("Select 2+ objects (the active one receives the rest)"); return end
  S.objSel[S.active] = true
  -- the joined objects' pixels move into the active object's layer
  local stacks, map = X.layerStacks()
  local into = map[S.mesh.objects[S.active].uid]
  local moves = {}
  for oi in pairs(S.objSel) do
    if oi ~= S.active then
      local uid = S.mesh.objects[oi].uid
      if stacks[uid] then moves[#moves+1] = { layer = map[uid], stack = stacks[uid], rects = X.rectsOf({ [oi] = true }) } end
    end
  end
  local data, gone = X.animData(), {}
  for oi in pairs(S.objSel) do if oi ~= S.active then gone[oi] = true end end
  X.unhook(data, gone, S.active)
  local target = M.joinObjects(S.mesh, S.objSel, S.active)
  S.active = target
  S.objSel = { [target] = true }
  commitMesh("Join", function()
    X.animStore(data)
    into = into or X.ensureObjLayer(target)
    for _, mv in ipairs(moves) do
      if mv.layer then X.copyRects(mv.layer, into, mv.rects, false) end
      X.joinStack(mv.stack, mv.layer, target, mv.rects)
      if mv.layer then pcall(function() S.sprite:deleteLayer(mv.layer) end) end
    end
  end)
end

local function opHide(unhideAll)
  if not needModel() then return end
  if unhideAll then
    if next(hiddenSet()) == nil then say("Nothing is hidden"); return end
    for _, o in ipairs(S.mesh.objects) do o.hidden = false end
  else
    if S.mode ~= "object" then say("Hide works on objects (Object Mode)"); return end
    if not X.needSel("hide it") then return end
    for oi in pairs(S.objSel) do S.mesh.objects[oi].hidden = true end
    S.objSel = {}
  end
  commitMesh(unhideAll and "Unhide all" or "Hide", syncLayerVisibility)
end

local function toggleHidden(oi)
  local o = S.mesh.objects[oi]
  if not o then return end
  o.hidden = not (hiddenSet()[oi] or false)
  if o.hidden then S.objSel[oi] = nil end
  commitMesh(o.hidden and "Hide" or "Unhide", syncLayerVisibility)
end

local function opRename(oi)
  oi = oi or S.active
  local o = S.mesh and S.mesh.objects[oi]
  if not o then X.needSel("rename it"); return end
  local d = Dialog { title = "Rename Object" }
  d:entry { id = "name", label = "Name", text = o.name, focus = true }
  d:button { id = "ok", text = "OK", focus = true }
  d:button { id = "cancel", text = "Cancel" }
  d:show(); X.keysLost()
  local name = d.data.ok and d.data.name
  if name and name ~= "" and name ~= o.name and S then
    o.name = M.uniqueName(S.mesh, name)
    commitMesh("Rename")
  end
end

X.renameObject = opRename

local function opUnwrap(mode)
  if not needModel() then return end
  if mode == "tight" or mode == "tightFresh" then
    -- smallest square-ish texture that holds everything; pixels move along
    local um = mode == "tight" and "all" or "fresh"
    local ow, oh = S.sprite.width, S.sprite.height
    local ok, _, nw, nh = commitMesh(mode == "tight" and "Pack UVs Tight" or "Unwrap Everything", nil, um, "tight")
    if not ok then say("Could not pack the texture", true)
    elseif nw then say("Packed: texture " .. ow .. "x" .. oh .. " -> " .. nw .. "x" .. nh .. " (painting kept)")
    else say("Packed (painting kept) - " .. ow .. "x" .. oh .. " is already the smallest texture") end
  elseif mode == "all" then
    local ok, info, nw = commitMesh("Repack UVs", nil, "all")
    if ok and not nw then say("UVs repacked (painting kept)") end
  elseif mode == "fresh" then
    local ok, info, nw = commitMesh("Unwrap Everything", nil, "fresh")
    if ok and not nw then say("Unwrapped again into islands (painting kept)") end
  else
    local ok, info, nw, nh = commitMesh("Unwrap", nil, "smart")
    if ok and not nw then
      say(info.placed > 0 and ("Unwrapped " .. info.placed .. " faces") or "Nothing new to unwrap")
    end
  end
end

-- transparent pixels inside faces get the base color (old models had holes)
function X.opFillEmpty()
  if not needModel() then return end
  local objs = (S.mode == "object" and next(S.objSel)) and S.objSel or (S.active and { [S.active] = true }) or {}
  if next(objs) == nil then for oi in ipairs(S.mesh.objects) do objs[oi] = true end end
  local color = X.baseColor()
  local filled = 0
  S.busy = true
  local ok, err = pcall(app.transaction, "Fill empty faces", function()
    local map = X.layerMap()
    for oi in pairs(objs) do
      local layer = X.ensureObjLayer(oi, map)
      for _, fr in ipairs(S.sprite.frames) do
        local img = X.celImage(layer, fr)
        local any = false
        for _, f in ipairs(S.mesh.faces) do
          if f.o == oi and f.uv then
            for _, r in ipairs(M.faceCover(f)) do for y = max(0, r.y), min(img.height, r.y + r.h) - 1 do
              for x = max(0, r.x), min(img.width, r.x + r.w) - 1 do
                if (img:getPixel(x, y) >> 24) == 0 then img:drawPixel(x, y, color); any = true; filled = filled + 1 end
              end
            end end
          end
        end
        if any then X.setCelImage(layer, fr, img) end
      end
    end
  end)
  S.busy = false
  if not ok then error(err, 0) end
  S.texDirty = true
  app.refresh()
  sceneChanged()
  say(filled > 0 and ("Filled " .. filled .. " empty pixels with the base color") or "No empty pixels on the faces")
end

function X.baseColorDialog()
  if not needModel() then return end
  local d = Dialog { title = "Base color" }
  X.note(d, "New shapes and faces start with this color. What is painted already stays.")
  local c = X.baseColor()
  d:color { id = "color", label = "Base color",
    color = Color { r = c & 0xff, g = (c >> 8) & 0xff, b = (c >> 16) & 0xff, a = (c >> 24) & 0xff } }
  d:button { id = "ok", text = "OK", focus = true }
  d:button { id = "fg", text = "Use Foreground" }
  d:button { id = "cancel", text = "Cancel" }
  d:show(); X.keysLost()
  local v
  if d.data.ok then v = d.data.color.rgbaPixel elseif d.data.fg then v = app.fgColor.rgbaPixel end
  if v and S and S.sprite then
    app.transaction("Base color", function() S.sprite.properties(KEY).base = v end)
    say("Base color set: new faces start with it")
  end
end

-------------------------------------------------------------------------------
-- scene: background and light, stored in the sprite (undoable)
-------------------------------------------------------------------------------
X.SCENE_DEFAULT = { light = "camera", az = 45, el = 50, ambient = 55, bands = 0 }

function X.sceneProps()
  local sc = {}
  for k, v in pairs(X.SCENE_DEFAULT) do sc[k] = v end
  if S and S.sprite then
    local t = S.sprite.properties(KEY).scene
    if type(t) == "table" then
      for k, v in pairs(t) do if type(v) == (k == "light" and "string" or "number") then sc[k] = v end end
    end
  end
  return sc
end

function X.sunDir(sc)
  local az, el = math.rad(sc.az or 45), math.rad(sc.el or 50)
  return { math.cos(el) * math.sin(az), math.sin(el), math.cos(el) * math.cos(az) }
end

-- applies the scene's light and background (theme color when unset)
function X.applySceneBg()
  local sc = S.scenePreview or X.sceneProps()
  S.scene = sc
  S.sceneSun = sc.light == "sun" and X.sunDir(sc) or nil
  local want = (type(sc.bg) == "number" and sc.bg ~= 0) and sc.bg or T.viewBg
  -- a reference picture shows through the empty part of the view
  if want and S.refOn then want = want & 0x00ffffff end
  if want and R.BG ~= want then
    R.BG = want
    S.bufCache = {}
    S.sceneDirty = true
  end
end

function X.sceneDialog()
  if not needModel() then return end
  local sc = X.sceneProps()
  local bg = (type(sc.bg) == "number" and sc.bg ~= 0) and sc.bg or T.viewBg or 0xff615565
  local d = Dialog { title = "Scene" }
  local lights = { "Camera (follows the view)", "Sun (stays in the scene)" }
  local function values()
    local data = d.data
    return {
      bg = data.useBg and data.bg.rgbaPixel or 0,
      light = data.light:match("^Sun") and "sun" or "camera",
      az = data.az, el = data.el, ambient = data.ambient, bands = data.bands,
    }
  end
  local wasShaded = S.shading
  -- every change shows at once; Cancel takes it back
  local function live()
    if not S then return end
    S.scenePreview = values()
    if S.scenePreview.light == "sun" then S.shading = true end
    X.applySceneBg()
    sceneChanged()
  end
  local function sun() d:modify { id = "light", option = lights[2] }; live() end
  d:separator { text = "Background" }
  d:check { id = "useBg", label = "Background", text = "own color (else theme)", selected = type(sc.bg) == "number" and sc.bg ~= 0, onclick = live }
  d:color { id = "bg", color = Color { r = bg & 0xff, g = (bg >> 8) & 0xff, b = (bg >> 16) & 0xff },
    onchange = function() d:modify { id = "useBg", selected = true }; live() end }
  d:separator { text = "Light" }
  d:combobox { id = "light", label = "Light", option = sc.light == "sun" and lights[2] or lights[1],
    options = lights, onchange = live }
  d:slider { id = "az", label = "Sun direction", min = -180, max = 180, value = floor(sc.az or 45), onchange = sun }
  d:slider { id = "el", label = "Sun height", min = 5, max = 90, value = floor(sc.el or 50), onchange = sun }
  d:slider { id = "ambient", label = "Shadow lightness %", min = 0, max = 100, value = floor(sc.ambient or 55), onchange = live }
  d:slider { id = "bands", label = "Shade steps (0 = smooth)", min = 0, max = 6, value = floor(sc.bands or 0), onchange = live }
  X.note(d, "Sun with 2-4 steps gives flat pixel-art shading that stays put while you turn the view.")
  d:button { id = "ok", text = "OK", focus = true }
  d:button { id = "cancel", text = "Cancel" }
  d:show(); X.keysLost()
  if not S then return end
  S.scenePreview = nil
  if not d.data.ok or not S.sprite then
    S.shading = wasShaded
    X.applySceneBg()
    sceneChanged()
    return
  end
  local t = values()
  app.transaction("Scene settings", function() S.sprite.properties(KEY).scene = t end)
  if t.light == "sun" then S.shading = true end
  X.applySceneBg()
  sceneChanged()
end
Panel._applyScene = X.applySceneBg

-------------------------------------------------------------------------------
-- reference pictures: one per axis (front, side, top), drawn on the plane
-- through the origin when you look along that axis. The sprite remembers the
-- file's path, size, place and opacity (properties.refs).
-------------------------------------------------------------------------------
X.REF_VIEWS = {
  front = { label = "Front", yaw = 0, pitch = 0, r = { 1, 0, 0 }, u = { 0, 1, 0 } },
  side = { label = "Side", yaw = 90, pitch = 0, r = { 0, 0, -1 }, u = { 0, 1, 0 } },
  top = { label = "Top", yaw = 0, pitch = 89.9, r = { 1, 0, 0 }, u = { 0, 0, -1 } },
}

function X.refs()
  if not S.sprite then return {} end
  if not S.refCache then
    local t = S.sprite.properties(KEY).refs
    S.refCache = type(t) == "table" and t or {}
  end
  return S.refCache
end

-- which axis the camera looks along now
function X.refView()
  if S.mode == "uvedit" then return nil end
  local c = S.cam
  if abs(c.pitch) > math.rad(89) then
    return abs(math.sin(c.yaw / 2)) < 0.02 and "top" or nil
  end
  if abs(c.pitch) > 0.02 then return nil end
  if abs(math.sin(c.yaw)) < 0.02 then return "front" end
  if abs(math.cos(c.yaw)) < 0.02 then return "side" end
end

-- A picture from a file. Aseprite may ask the user for permission in the middle
-- of it and opens the file as a tab for a moment: the panel stays on its model
-- meanwhile, and a second reading never starts inside the first one
function X.readImage(path)
  if X.loading then return nil end
  local keep = app.sprite
  X.loading = true
  local ok, img = pcall(function() return Image { fromFile = path } end)
  X.loading = nil
  if keep and app.sprite ~= keep then pcall(function() app.sprite = keep end) end
  return ok and img or nil
end

function X.refImage(ref)
  S.refImgs = S.refImgs or {}
  local e = S.refImgs[ref.path]
  if e == nil then
    if X.loading then return nil end
    local img, found
    local path = ref.path
    if not app.fs.isFile(path) and S.sprite.filename ~= "" then
      -- moved together with the model: look beside the sprite
      path = app.fs.joinPath(app.fs.filePath(S.sprite.filename), app.fs.fileName(path))
    end
    if app.fs.isFile(path) then
      found = true
      img = X.readImage(path)
      if not S then return nil end   -- (closed while Aseprite was asking)
      local w, h = img and img.width or 0, img and img.height or 0
      if max(w, h) > 1024 and img.colorMode == ColorMode.RGB then
        -- a photo of many megapixels would make every repaint slow
        local k = 1024 / max(w, h)
        img:resize { width = max(1, floor(w * k)), height = max(1, floor(h * k)), method = "bilinear" }
      end
      found = img and { w = w, h = h } or true
      if img and img.colorMode ~= ColorMode.RGB then
        local rgb = Image(img.width, img.height, ColorMode.RGB)
        pcall(function() rgb:drawImage(img) end)
        img = rgb
      end
    end
    e = img and { img = img, w = found.w, h = found.h } or false
    S.refImgs[ref.path] = e
    if not e then
      say((found and "Not a picture, or Aseprite may not read it: " or "Reference picture not found: ") .. app.fs.fileName(ref.path)
        .. (S.refEdit and "" or ". Pick it again in the View menu"), true)
    end
  end
  return e or nil
end

-- called before the frame is rendered: is there a picture for this view?
function X.refActive()
  local v = prefs.refsOff ~= true and X.refView()
  local ref = v and X.refs()[v]
  if S.refEdit and S.refEdit.view == v then ref = S.refEdit.ref end
  if not ref or not ref.path or ref.path == "" then return nil end
  local e = S.refImgs and S.refImgs[ref.path]
  if e == nil then
    -- never from inside a repaint: Aseprite may stop to ask for permission
    if not X.loading and not S.refWait then
      S.refWait = true
      X.defer(function() S.refWait = nil; X.refImage(ref); sceneChanged() end)
    end
    return nil
  end
  return e and { view = v, ref = ref, e = e } or nil
end

function X.drawRefs(gc, vx, vy, vw, vh, front)
  local a = S.refNow
  if not a then return end
  if not front then
    -- the rendered view is transparent where there is no model
    local bg = R.BG
    gc.color = Color { r = bg & 0xff, g = (bg >> 8) & 0xff, b = (bg >> 16) & 0xff }
    gc:fillRect(Rectangle(vx, vy, vw, vh))
  end
  if (a.ref.over == true) ~= front then return end
  local def, ref, img = X.REF_VIEWS[a.view], a.ref, a.e.img
  local h = max(1, ref.size or 16)
  local w = h * img.width / img.height
  local cx, cy = ref.x or 0, ref.y or 0
  local function corner(kx, ky)
    local p = {}
    for i = 1, 3 do p[i] = def.r[i] * (cx + kx * w / 2) + def.u[i] * (cy + ky * h / 2) end
    return R.project(S.V, p)
  end
  local x0, y0 = corner(-1, 1)
  local x1, y1 = corner(1, -1)
  if not x0 or not x1 then return end
  -- seen from behind (back, left, bottom): the picture is mirrored
  local fx, fy = x1 < x0, y1 < y0
  if fx or fy then
    local k = (fx and "x" or "") .. (fy and "y" or "")
    if not a.e[k] then
      local f = Image(img)
      if fx then f:flip(FlipType.HORIZONTAL) end
      if fy then f:flip(FlipType.VERTICAL) end
      a.e[k] = f
    end
    img = a.e[k]
    x0, x1, y0, y1 = min(x0, x1), max(x0, x1), min(y0, y1), max(y0, y1)
  end
  local ps = S.ps
  local dx, dy = floor(x0 * ps + 0.5), floor(y0 * ps + 0.5)
  local dw, dh = max(1, floor((x1 - x0) * ps + 0.5)), max(1, floor((y1 - y0) * ps + 0.5))
  local ok = pcall(function()
    gc:save()
    gc:beginPath(); gc:rect(Rectangle(vx, vy, vw, vh)); gc:clip()
    gc.opacity = floor(255 * (ref.op or 60) / 100)
  end)
  gc:drawImage(img, Rectangle(0, 0, img.width, img.height), Rectangle(vx + dx, vy + dy, dw, dh))
  gc.opacity = 255
  if ok then gc:restore() end
end

function X.refSave(view, ref)
  local t = {}
  for k, v in pairs(X.refs()) do t[k] = v end
  t[view] = ref
  app.transaction("Reference image", function() S.sprite.properties(KEY).refs = t end)
  S.refCache = nil
  sceneChanged()
end

function X.refDialog(view)
  if not needModel() then return end
  if S.mode == "uvedit" then setMode("object") end
  local def = X.REF_VIEWS[view]
  local old = X.refs()[view]
  local ref = {}
  for k, v in pairs(old or { path = "", size = 32, x = 0, y = 16, op = 60, over = false }) do ref[k] = v end
  if view == "top" and not old then ref.y = 0 end
  X.setView(def.yaw, def.pitch)
  prefs.refsOff = nil
  S.refEdit = { view = view, ref = ref }
  local d = Dialog { title = "Reference: " .. def.label .. " View" }
  local function info(e)
    d:modify { id = "info", text = e and (e.w .. " x " .. e.h .. " px") or ref.path == "" and "No picture"
      or app.fs.isFile(ref.path) and "Not a picture, or Aseprite may not read it" or "Can't find this file" }
  end
  local function live()
    if not S then return end
    local data = d.data
    ref.path = data.path or ref.path
    ref.size = max(1, tonumber(data.size) or ref.size)
    ref.x, ref.y = tonumber(data.x) or 0, tonumber(data.y) or 0
    ref.op, ref.over = data.op or ref.op, data.over == true
    sceneChanged()
  end
  d:file { id = "path", label = "Picture", open = true, filename = ref.path, filetypes = { "png", "aseprite", "ase", "jpg", "jpeg", "gif", "bmp", "webp" },
    onchange = function()
      -- a small pixel-art picture is most likely drawn 1:1
      local first = ref.path == ""
      live()
      if S and S.refImgs and not S.refImgs[ref.path] then S.refImgs[ref.path] = nil end   -- (it may exist by now)
      local e = S and ref.path ~= "" and X.refImage(ref)
      if first and e and e.h <= 256 then
        d:modify { id = "size", text = tostring(e.h) }
        if view ~= "top" then d:modify { id = "y", text = tostring(e.h / 2) } end
        live()
      end
      if S then sceneChanged() end
      info(e)
    end }
  d:label { id = "info", text = "Pick a picture to draw over or model after." }
  d:number { id = "size", label = "Height (px)", text = tostring(ref.size), decimals = 1, onchange = live }
  d:number { id = "x", label = "Move right / up", text = tostring(ref.x), decimals = 1, onchange = live }
  d:number { id = "y", text = tostring(ref.y), decimals = 1, onchange = live }
  d:slider { id = "op", label = "Opacity %", min = 5, max = 100, value = ref.op, onchange = live }
  d:check { id = "over", text = "in front of the model", selected = ref.over == true, onclick = live }
  X.note(d, "You see it in the " .. def.label .. " view (Num " .. (view == "front" and 1 or view == "side" and 3 or 7) .. ") and mirrored from the other side.")
  d:button { id = "ok", text = "OK", focus = true }
  d:button { id = "remove", text = "Remove" }
  d:button { id = "cancel", text = "Cancel" }
  d:show(); X.keysLost()
  if not S then return end
  local data = d.data
  if data.ok then live() end
  S.refEdit = nil
  if data.remove then
    if old then X.refSave(view, nil); say(def.label .. " reference removed") end
  elseif data.ok and (ref.path == "" or not X.refImage(ref)) then
    say(ref.path == "" and "No picture was picked" or "That file is not a picture: nothing was changed", true)
  elseif data.ok then
    X.refSave(view, ref)
    say(def.label .. " reference set: it shows in " .. def.label .. " view")
  end
  sceneChanged()
end

function X.refItems()
  local t = X.refs()
  local items = {}
  for _, v in ipairs({ "front", "side", "top" }) do
    items[#items+1] = { text = "Reference: " .. X.REF_VIEWS[v].label .. "...", check = function() return t[v] ~= nil end,
      action = function() X.refDialog(v) end }
  end
  items[#items+1] = "-"
  items[#items+1] = { text = "Show Reference Images", check = function() return prefs.refsOff ~= true end,
    action = function() if prefs.refsOff then prefs.refsOff = nil else prefs.refsOff = true end; sceneChanged() end }
  return items
end

-------------------------------------------------------------------------------
-- turntable: renders the model turning around into frames of a new sprite
-------------------------------------------------------------------------------
-- Render the model into game-ready sprites: 4 / 8 directions (one tagged
-- frame each), the current view, or a smooth turntable. Colors can be snapped
-- to the model's palette (with optional ordered dithering), and an outline,
-- overlap lines and stray-pixel cleanup make it read like hand-made pixel art.
X.DIR_NAMES = {
  [4] = { "S", "W", "N", "E" },
  [8] = { "S", "SW", "W", "NW", "N", "NE", "E", "SE" },
}
X.BAKE_KEYS = { "views", "start", "pitch", "light", "contrast", "smooth", "colors", "dither", "outline", "corners", "lines",
  "clean", "steady", "trim", "bg", "frames", "size", "scale", "ms", "anim", "layout" }
X.BAKE_VIEWS = { "8 directions", "4 directions", "Current view", "Turntable (smooth spin)",
  "4 diagonal directions", "Side view (faces right)", "Side view (right and left)" }
X.BAKE_LIGHT = { "Sprite light (front = painted color)", "Scene light", "No light (texture only)" }
X.BAKE_COLORS = { "Only the model's palette", "Any colors", "Small ramps of the painted colors" }
X.BAKE_DITHER = { "No dithering", "Dither 2x2", "Dither 4x4" }
X.BAKE_OUTLINE = { "No outline", "Outside, darker shade", "Outside, foreground color", "Inside, darker shade" }
X.BAKE_ANIM = { "All frames", "Only the current frame" }
X.BAKE_SIZE = { "By pixels per unit", "Fit 16x16", "Fit 24x24", "Fit 32x32", "Fit 48x48", "Fit 64x64", "Fit 96x96", "Fit 128x128" }
X.BAKE_LAYOUT = { "Frames with tags", "One sheet (a row per direction)" }
-- what a preset puts into the dialog
X.BAKE_PRESETS = {
  { "Isometric 2:1, character", { views = 1, pitch = 30 } },
  { "Isometric 2:1, building or tile", { views = 5, pitch = 30 } },
  { "Top-down RPG", { views = 2, pitch = 45 } },
  { "Side view, platformer", { views = 6, pitch = 0 } },
  { "Item, icon", { views = 3, pitch = 30 } },
}

-- the preview of the Render window gets lower in a low Aseprite window, so that
-- the buttons below it stay on the screen (270 = everything but the preview)
function X.bakePreviewHeight(H)
  if not H then pcall(function() H = app.window.height end) end
  return max(60, min(170, (H or 800) - 270))
end

-- textures of every object on a given frame
function X.texturesAt(frame)
  local spr = S.sprite
  local img = Image(spr.width, spr.height, ColorMode.RGB)
  img:drawSprite(spr, frame.frameNumber)
  local tex = { w = spr.width, h = spr.height, pix = X.readPixels(img) }
  local byObj = {}
  local stacks = X.layerStacks()
  for oi, o in ipairs(S.mesh.objects) do
    if stacks[o.uid] then byObj[oi] = { w = spr.width, h = spr.height, pix = X.readPixels(X.objTexture(oi, frame, nil, stacks)) } end
  end
  return tex, byObj
end

-- the camera angles of a choice of views, and the tag of each
function X.bakeViews(o)
  local yaws, names = {}, {}
  local function dirs(n, list)
    for _, i in ipairs(list) do yaws[#yaws+1] = i * 2 * math.pi / n; names[#names+1] = X.DIR_NAMES[n][i + 1] end
  end
  local v = o.views
  if v == X.BAKE_VIEWS[1] then dirs(8, { 0, 1, 2, 3, 4, 5, 6, 7 })
  elseif v == X.BAKE_VIEWS[2] then dirs(4, { 0, 1, 2, 3 })
  elseif v == X.BAKE_VIEWS[3] then yaws[1] = S.cam.yaw
  elseif v == X.BAKE_VIEWS[5] then dirs(8, { 1, 3, 5, 7 })
  elseif v == X.BAKE_VIEWS[6] then dirs(4, { 3 })
  elseif v == X.BAKE_VIEWS[7] then dirs(4, { 3, 1 })
  else
    local n = max(1, min(64, floor(o.frames or 8)))
    local y0 = o.start and S.cam.yaw or 0
    for i = 0, n - 1 do yaws[#yaws+1] = y0 + i * 2 * math.pi / n end
  end
  return yaws, names
end

-- one pose turned around (no animation in the result)
function X.bakeSpins(o)
  local yaws, names = X.bakeViews(o)
  return #names == 0 and #yaws > 1
end

-- The palette option only stays when the user picked it: it recolors a model
-- that was not painted with the palette.
function X.bakeColorsDefault(saved)
  if saved and (prefs.bakeColorsPicked or saved ~= X.BAKE_COLORS[1]) then return saved end
  return X.paintedFromPalette() and X.BAKE_COLORS[1] or X.BAKE_COLORS[3]
end

-- is the painting made of colors the palette has? A few strays may be there, but
-- not a part of the model: the gold of a chest came out as skin color
function X.paintedFromPalette()
  local P = S.sprite.palettes[1]
  if X.blankPalette(P) then return false end
  local has = {}
  for i = 0, #P - 1 do local c = P:getColor(i); has[c.rgbaPixel & 0xffffff] = true end
  local img = Image(S.sprite.width, S.sprite.height, ColorMode.RGB)
  img:drawSprite(S.sprite, X.frameNow().frameNumber)
  local yes, no = 0, 0
  for it in img:pixels() do
    local v = it()
    if v >> 24 > 0 then if has[v & 0xffffff] then yes = yes + 1 else no = no + 1 end end
  end
  return yes >= no * 50
end

-- a palette without any choice of colors (new sprites made by a script)
function X.blankPalette(P)
  if not P or #P == 0 then return true end
  local a = P:getColor(0)
  for i = 1, #P - 1 do
    local b = P:getColor(i)
    if b.alpha > 0 and (b.red ~= a.red or b.green ~= a.green or b.blue ~= a.blue) then return false end
  end
  return true
end

function X.bakeSprites(o)
  local hid = hiddenSet()
  local data = X.animData(true)
  local mesh = S.mesh
  -- frames of the animation to render
  local frames = {}
  if o.anim == X.BAKE_ANIM[2] or #S.sprite.frames < 2 then
    frames[1] = X.curFrame()
  else
    for i = 1, #S.sprite.frames do frames[i] = i end
  end
  local yaws, names = X.bakeViews(o)
  if #names == 0 and #yaws > 1 then frames = { X.curFrame() } end   -- a spin of one pose
  local shown, used = {}, {}
  for _, f in ipairs(mesh.faces) do
    if not hid[f.o] then shown[f.o] = true; for _, vi in ipairs(f.v) do used[vi] = f.o end end
  end
  if next(used) == nil then return nil, "Nothing visible to render" end

  -- the axis everything turns around: the model's root (its pivot) or the
  -- middle of its rest shape, on the floor. It never depends on the pose, so
  -- the feet stay on the same pixel in every frame and direction
  local restV = {}
  for vi in pairs(used) do restV[vi] = true end
  local mn, mx = M.bounds(mesh, restV)
  local axis = { (mn[1] + mx[1]) / 2, mn[2], (mn[3] + mx[3]) / 2 }
  local roots, kids = {}, false
  for oi in pairs(shown) do
    if M.parentOf(mesh, oi) then kids = true else roots[#roots+1] = oi end
  end
  if kids and #roots == 1 then
    local p = M.pivotOf(mesh, roots[1])
    axis[1], axis[3] = p[1], p[3]
  end
  local pivots = {}
  for oi in ipairs(mesh.objects) do pivots[oi] = M.pivotOf(mesh, oi) end

  local basis = {}
  for i, yaw in ipairs(yaws) do
    basis[i] = R.setup({ yaw = yaw, pitch = math.rad(o.pitch or 30), target = axis, dist = 100, fov = 1, ortho = true }, 2, 2)
  end
  local worlds, posed = {}, {}
  for _, fr in ipairs(frames) do
    worlds[fr] = X.worldAt(mesh, data, fr)
    posed[fr] = M.poseVerts(mesh, worlds[fr])
  end
  local function flat(V, p)   -- on the picture plane, in units, from the axis
    local x, y, z = p[1] - axis[1], p[2] - axis[2], p[3] - axis[3]
    return x*V.r[1] + y*V.r[2] + z*V.r[3], -(x*V.u[1] + y*V.u[2] + z*V.u[3])
  end
  local function extents(V, verts)
    local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
    for vi in pairs(used) do
      local x, y = flat(V, verts[vi])
      if x < x0 then x0 = x end
      if x > x1 then x1 = x end
      if y < y0 then y0 = y end
      if y > y1 then y1 = y end
    end
    return x0, y0, x1, y1
  end
  local ex0, ey0, ex1, ey1 = 0, math.huge, 0, -math.huge
  for i in ipairs(yaws) do
    for _, fr in ipairs(frames) do
      local a, b, c, d = extents(basis[i], posed[fr])
      ex0, ey0, ex1, ey1 = min(ex0, a), min(ey0, b), max(ex1, c), max(ey1, d)
    end
  end
  -- pixels per unit: given, or whatever fills the wanted sprite size
  local ol = o.outline
  local outlined = ol == X.BAKE_OUTLINE[2] or ol == X.BAKE_OUTLINE[3]
  local fit = o.size and tonumber(tostring(o.size):match("(%d+)x"))
  local k = o.scale or 1
  if fit then
    local room = fit - (outlined and 2 or 0)
    k = min(room / (2 * max(-ex0, ex1, 1e-3)), room / max(ey1 - ey0, 1e-3)) * (o.shrink or 1)
  end
  if max(ex1 - ex0, ey1 - ey0) * k > 1024 then return nil, "Too big: lower Pixels per unit" end

  -- where the axis lands: so that the first view at rest starts on a whole
  -- pixel at the bottom and is centered on pixels (odd width) or between them
  local r0, _, r1, rb = extents(basis[1], mesh.verts)
  local wide = (r1 - r0) * k
  local even = abs((r1 + r0) * k / 2) < 0.02      -- the same on both sides
  local fx = (even and floor(wide + 0.5) % 2 == 1) and 0.5 or 0
  local fy = -(rb * k) % 1
  if fy > 0.999 then fy = 0 end
  local pad = 3
  local ox, oy = ceil(-ex0 * k) + pad + fx, ceil(-ey0 * k) + pad + fy
  local size = { w = ceil(ox + ex1 * k) + pad, h = ceil(oy + ey1 * k) + pad }

  local pal
  if o.colors ~= X.BAKE_COLORS[2] and o.colors ~= X.BAKE_COLORS[3] then
    pal = {}
    local P, seen = S.sprite.palettes[1], {}
    if X.blankPalette(P) then P = app.defaultPalette or P end
    for i = 0, #P - 1 do
      local col = P:getColor(i)
      local key = col.red * 65536 + col.green * 256 + col.blue
      if col.alpha > 0 and not seen[key] then seen[key] = true; pal[#pal+1] = { col.red, col.green, col.blue } end
    end
    if #pal == 0 then pal = nil end
  end
  -- the light: older settings ("Smooth light ...") still work
  local light = o.light or X.BAKE_LIGHT[1]
  -- (kept between the previews of one dialog, see X.renderSprites)
  local keep = o.cache or {}
  if keep.colors ~= o.colors then
    keep.colors = o.colors
    keep.match = (pal and R.paletteMatcher(pal)) or (o.colors == X.BAKE_COLORS[3] and R.rampMatcher()) or nil
  end
  local smooth = o.smooth
  if smooth == nil then smooth = light:match("^Smooth") ~= nil or light:match("^Sprite") ~= nil end
  local bake = {
    match = keep.match, buffer = keep.buffer,
    dither = (o.dither == X.BAKE_DITHER[2] and 2) or (o.dither == X.BAKE_DITHER[3] and 4) or 0,
    clean = o.clean, lines = o.lines, corners = o.corners, smooth = smooth, ss = k >= 2.5 and 2 or 4,
    outline = outlined and "outside" or (ol == X.BAKE_OUTLINE[4] and "inside") or nil,
    outlineColor = ol == X.BAKE_OUTLINE[3] and app.fgColor.rgbaPixel or nil,
  }
  if S.texDirty then refreshTexture() end
  local views, shots = {}, frames
  if o.previewOnly then
    local v = ((o.previewView or 1) - 1) % #yaws + 1
    views[1] = v
    if not o.previewAll then shots = { #frames > 1 and X.curFrame() or frames[1] } end
  else for i in ipairs(yaws) do views[i] = i end end

  keep.tex = keep.tex or {}
  local texCache, out, durations, tags = keep.tex, {}, {}, {}
  local bx0, by0, bx1, by1 = size.w, size.h, -1, -1
  local srcTags = {}
  if #frames > 1 and not o.previewOnly then
    for _, t in ipairs(S.sprite.tags) do
      srcTags[#srcTags+1] = { name = t.name, from = t.fromFrame.frameNumber, to = t.toFrame.frameNumber }
    end
  end
  for _, vi in ipairs(views) do
    local V = basis[vi]
    local first = #out + 1
    V.k, V.w, V.h = k, size.w, size.h
    -- the origin of the world on the picture
    V.ox = ox - (axis[1]*V.r[1] + axis[2]*V.r[2] + axis[3]*V.r[3]) * k
    V.oy = oy + (axis[1]*V.u[1] + axis[2]*V.u[2] + axis[3]*V.u[3]) * k
    if light:match("^No") then bake.light = nil
    elseif light:match("^Sprite") then bake.light = R.spriteLight(V, (o.contrast or 100) / 100)
    else
      local sc = S.scene or {}
      bake.light = R.sceneLight(V, S.sceneSun, (sc.ambient or 55) / 100, not smooth and sc.bands or 0)
    end
    for _, fr in ipairs(shots) do
      local W = worlds[fr]
      local verts, anchor, shift = posed[fr], {}, {}
      for oi in pairs(shown) do
        local px, py = flat(V, pivots[oi])
        local sx, sy = 0, 0
        if W[oi] then
          local qx, qy = flat(V, M.xf.apply(W[oi], pivots[oi]))
          if o.steady ~= false and #frames > 1 then
            -- parts move by whole pixels, so their drawing does not shimmer
            local dx, dy = (qx - px) * k, (qy - py) * k
            sx, sy = floor(dx + 0.5) - dx, floor(dy + 0.5) - dy
            if abs(sx) > 1e-6 or abs(sy) > 1e-6 then shift[oi] = { sx / k, -sy / k } end
          end
          px, py = qx, qy
        end
        anchor[oi] = { floor(ox + px * k + sx + 0.5), floor(oy + py * k + sy + 0.5) }
      end
      if next(shift) then
        local moved = {}
        for i, v in ipairs(verts) do
          local s = shift[used[i]]
          moved[i] = s and { v[1] + V.r[1]*s[1] + V.u[1]*s[2], v[2] + V.r[2]*s[1] + V.u[2]*s[2], v[3] + V.r[3]*s[1] + V.u[3]*s[2] } or v
        end
        verts = moved
      end
      if not texCache[fr] then texCache[fr] = { X.texturesAt(S.sprite.frames[fr]) } end
      local tex, byObj = texCache[fr][1], texCache[fr][2]
      bake.anchor = anchor
      local c, x0, y0, x1, y1 = R.bakeFrame({ mesh = { verts = verts, faces = mesh.faces, objects = mesh.objects },
        MeshLib = M, hidden = hid, texOf = function(oi) return byObj[oi] or tex end }, V, bake)
      keep.buffer = bake.buffer
      -- (its pixels are packed right away: the next frame reuses the list)
      local got = c and { x0 = x0, y0 = y0, x1 = x1, y1 = y1 } or {}
      if c then
        local n, fill = x1 - x0 + 1, o.bg or 0
        local fmt, row = "<" .. string.rep("I4", n), {}
        for y = y0, y1 do
          local at = y * size.w + x0
          for x = 1, n do row[x] = c[at + x] or fill end
          got[y] = string.pack(fmt, table.unpack(row, 1, n))
        end
      end
      out[#out+1] = got
      durations[#out] = S.sprite.frames[fr].duration
      -- the part every frame uses (frames stay aligned when cropped)
      if c then bx0, by0, bx1, by1 = min(bx0, x0), min(by0, y0), max(bx1, x1), max(by1, y1) end
      -- rounding to whole pixels may add one to a wanted size: then a touch smaller
      if fit and c and max(bx1 - bx0, by1 - by0) >= fit and (o.shrink or 1) > 0.7 then
        local again = {}
        for key, v in pairs(o) do again[key] = v end
        again.shrink = (o.shrink or 1) * 0.97
        return X.bakeSprites(again)
      end
      if o.tick then o.tick(#out, #views * #shots) end
    end
    local name = names[vi]
    if name and not o.previewOnly then
      if #srcTags > 0 then
        for _, t in ipairs(srcTags) do
          tags[#tags+1] = { name = #names > 1 and (t.name .. " " .. name) or t.name, from = first + t.from - 1, to = first + t.to - 1 }
        end
      else tags[#tags+1] = { name = name, from = first, to = #out } end
    end
  end
  if bx1 < 0 then return nil, "Nothing visible to render" end
  -- the frame every image is cut to
  local W, H, cx, cy = size.w, size.h, 0, 0
  if fit then
    W, H = fit, fit
    cx, cy = floor(ox) - fit // 2, by1 + 1 - fit
    if bx0 < cx then cx = bx0 elseif bx1 >= cx + fit then cx = bx1 + 1 - fit end
  elseif o.trim then
    local p = o.pad or 1
    cx, cy = bx0 - p, by0 - p
    W, H = bx1 - bx0 + 1 + 2 * p, by1 - by0 + 1 + 2 * p
  end
  local images = {}
  local fill = string.pack("<I4", o.bg or 0)
  local empty = fill:rep(W)
  for i, c in ipairs(out) do
    local rows = {}
    local left, right = "", ""
    if c.x0 then left, right = fill:rep(max(0, min(W, c.x0 - cx))), fill:rep(max(0, min(W, cx + W - 1 - c.x1))) end
    for y = cy, cy + H - 1 do
      local row = c[y]
      if row then
        -- (cut where the picture ends)
        if c.x0 < cx or c.x1 >= cx + W then row = row:sub(max(0, cx - c.x0) * 4 + 1, (min(c.x1, cx + W - 1) - c.x0 + 1) * 4) end
        row = left .. row .. right
      end
      rows[#rows+1] = row or empty
    end
    local img = Image(W, H, ColorMode.RGB)
    img.bytes = table.concat(rows)
    images[i] = img
  end
  return { images = images, names = names, tags = tags, durations = durations, w = W, h = H, k = k,
           pivot = { x = floor(ox) - cx, y = floor(oy + 0.5) - cy }, rows = #views,
           pal = pal and (X.blankPalette(S.sprite.palettes[1]) and app.defaultPalette or S.sprite.palettes[1]) or nil, animFrames = #shots,
           previewName = o.previewOnly and names[views[1]] or nil }
end

-- fn(tick) in slices, so Aseprite stays alive: quick jobs just run, longer
-- ones get a small window with a bar and Cancel. fn calls tick(done, all) now
-- and then. Returns what fn returns; nil, false when cancelled.
function X.withProgress(title, fn)
  local co = coroutine.create(function() return fn(function(n, all) coroutine.yield(n, all) end) end)
  local done, all, res, n = 0, 1, nil, 0
  local function step(seconds)
    local t0 = os.clock()
    while coroutine.status(co) ~= "dead" and os.clock() - t0 < seconds do
      local r = table.pack(coroutine.resume(co))
      if not r[1] then error(r[2], 0) end
      if coroutine.status(co) == "dead" then res = table.pack(table.unpack(r, 2, r.n)) else done, all = r[2], r[3] end
    end
    return coroutine.status(co) == "dead"
  end
  if step(0.4) then return table.unpack(res, 1, res.n) end
  local err, stop, timer
  local d = Dialog { title = title, onclose = function()
    if timer then timer:stop() end
    if not res and not err then stop = true end
  end }
  d:canvas { id = "bar", width = 200, height = 12, onpaint = function(ev)
    local gc = ev.context
    local w, h = gc.width or 200, gc.height or 12
    gc.color = T.editorFace; gc:fillRect(Rectangle(0, 0, w, h))
    gc.color = T.selected; gc:fillRect(Rectangle(1, 1, floor((w - 2) * done / max(1, all)), h - 2))
  end }
  d:button { id = "cancel", text = "Cancel", onclick = function() stop = true; d:close() end }
  timer = Timer { interval = 0.01, ontick = function()
    if stop or res or err then return end
    local ok, e = pcall(step, 0.05)
    if not ok then err = e end
    n = n + 1
    if res or err then timer:stop(); d:close() elseif n % 2 == 0 then d:repaint() end
  end }
  timer:start()
  d:show(); X.keysLost()
  timer:stop()
  if stop then return nil, false end
  if not err and not res then step(math.huge) end
  if err then error(err, 0) end
  return table.unpack(res, 1, res.n)
end

function X.renderSprites(preset)
  if not needModel() then return end
  local last = {}
  for _, key in ipairs(X.BAKE_KEYS) do last[key] = prefs["bake_" .. key] end
  local o = preset
  last.colors = X.bakeColorsDefault(last.colors)
  if not o then
    local d
    local pv = { view = 1, at = 1, z = 1, x = 0, y = 0 }
    local timer, worker
    local cache = {}
    d = Dialog { title = "Render Sprites", onclose = function()
      if timer then timer:stop() end
      if worker then worker:stop() end
    end }
    local function pick(t, v) for _, x in ipairs(t) do if x == v then return v end end return t[1] end
    local PW, PH = 260, X.bakePreviewHeight()
    local function gather()
      local data = d.data
      local g = {}
      for _, key in ipairs(X.BAKE_KEYS) do g[key] = data[key] end
      g.frames = tonumber(data.frames) or 8
      g.scale = max(0.25, min(8, tonumber(data.scale) or 1))
      g.ms = tonumber(data.ms) or 100
      return g
    end
    local function show(ok, res, err)
      pv.res = ok and res or nil
      local text = "Preview"
      if pv.res then
        text = (res.previewName and ("Preview: " .. res.previewName) or "Preview") .. string.format("  %dx%d", res.w, res.h)
        if pv.size and pv.size ~= X.BAKE_SIZE[1] then text = text .. string.format(", %.2f px per unit", res.k) end
      else text = tostring((not ok) and res or err) end
      -- (the exact size is known once every frame is drawn)
      if not pv.res or not pv.part then pcall(function() d:modify { id = "pvlabel", text = text } end) end
      d:repaint()
    end
    -- the frame you see at once, the others of the animation when there is time
    local function refresh()
      local g = gather()
      g.previewOnly = true
      g.previewView = pv.view
      g.cache, pv.size = cache, g.size
      if g.bg then g.bg = R.BG | 0xff000000 end
      if worker then worker:stop() end
      pv.job = nil
      local n = (g.anim ~= X.BAKE_ANIM[2]) and #S.sprite.frames or 1
      pv.part = n > 1 and n <= 60 and not X.bakeSpins(g)
      show(pcall(X.bakeSprites, g))
      if not pv.part or not pv.res then pv.part = false; return end
      g.previewAll = true
      g.tick = coroutine.yield
      pv.job = coroutine.create(X.bakeSprites)
      worker = worker or Timer { interval = 0.02, ontick = function()
        local t0 = os.clock()
        while pv.job and os.clock() - t0 < 0.02 do
          local ok, res, err = coroutine.resume(pv.job, pv.args)
          pv.args = nil
          if coroutine.status(pv.job) == "dead" then
            pv.job, pv.part = nil, false
            worker:stop()
            show(ok, res, err)
          end
        end
      end }
      pv.args = g
      worker:start()
    end
    d:canvas { id = "pv", width = PW, height = PH,
      onpaint = function(ev)
        local gc = ev.context
        gc.color = Color { r = 60, g = 60, b = 76 }
        local PW, PH = gc.width or PW, gc.height or PH   -- the dialog may be wider
        gc:fillRect(Rectangle(0, 0, PW, PH))
        local imgs = pv.res and pv.res.images
        local img = imgs and imgs[(pv.at - 1) % #imgs + 1]
        if img then
          -- while only one frame is ready it stays where the whole
          -- animation had it, so nothing jumps
          local z, p = pv.z, pv.res.pivot
          if not pv.part or not pv.placed then
            z = max(1, min(floor(PW / img.width), floor(PH / img.height), 6))
            pv.z, pv.placed = z, true
            pv.x, pv.y = (PW - img.width * z) // 2 + p.x * z, (PH - img.height * z) // 2 + p.y * z
          end
          local w, h = img.width * z, img.height * z
          gc:drawImage(img, Rectangle(0, 0, img.width, img.height), Rectangle(pv.x - p.x * z, pv.y - p.y * z, w, h))
        end
      end,
      onmousedown = function(ev)
        pv.view = pv.view + ((ev.button == MouseButton.RIGHT) and -1 or 1)
        refresh()
      end }
    d:label { id = "pvlabel", text = "Preview" }
    X.note(d, "Click the picture for the next direction.")
    d:tab { id = "tabview", text = "View" }
    local presets = { "Choose..." }
    for _, p in ipairs(X.BAKE_PRESETS) do presets[#presets+1] = p[1] end
    d:combobox { id = "preset", label = "Preset", options = presets, option = presets[1], onchange = function()
      for _, p in ipairs(X.BAKE_PRESETS) do
        if p[1] == d.data.preset then
          d:modify { id = "views", option = X.BAKE_VIEWS[p[2].views] }
          d:modify { id = "pitch", value = p[2].pitch }
          pv.view = 1
        end
      end
      refresh()
    end }
    d:combobox { id = "views", label = "Views", options = X.BAKE_VIEWS, option = pick(X.BAKE_VIEWS, last.views), onchange = refresh }
    d:slider { id = "pitch", label = "Camera height", min = 0, max = 89, value = last.pitch or 30, onchange = refresh }
    d:combobox { id = "size", label = "Size", options = X.BAKE_SIZE, option = pick(X.BAKE_SIZE, last.size), onchange = refresh }
    d:number { id = "scale", label = "Pixels per unit", text = string.format("%g", last.scale or 1), decimals = 2, onchange = refresh }
    d:number { id = "frames", label = "Turntable frames", text = tostring(last.frames or 8), decimals = 0, onchange = refresh }
    d:check { id = "start", label = "", text = "turntable starts at the current view", selected = last.start ~= false, onclick = refresh }
    d:tab { id = "tablook", text = "Look" }
    d:combobox { id = "light", label = "Light", options = X.BAKE_LIGHT, option = pick(X.BAKE_LIGHT, last.light), onchange = refresh }
    d:slider { id = "contrast", label = "Contrast", min = 0, max = 200, value = last.contrast or 100, onchange = refresh }
    d:check { id = "smooth", label = "", text = "round parts get gradients", selected = last.smooth ~= false, onclick = refresh }
    d:combobox { id = "colors", label = "Colors", options = X.BAKE_COLORS, option = pick(X.BAKE_COLORS, last.colors),
      onchange = function() pv.picked = true; refresh() end }
    d:combobox { id = "dither", label = "Dithering", options = X.BAKE_DITHER, option = pick(X.BAKE_DITHER, last.dither), onchange = refresh }
    d:combobox { id = "outline", label = "Outline", options = X.BAKE_OUTLINE, option = pick(X.BAKE_OUTLINE, last.outline), onchange = refresh }
    d:check { id = "corners", label = "", text = "outline corners too (thicker look)", selected = last.corners == true, onclick = refresh }
    d:check { id = "lines", label = "", text = "dark lines where parts overlap", selected = last.lines ~= false, onclick = refresh }
    d:check { id = "clean", label = "", text = "remove stray pixels", selected = last.clean ~= false, onclick = refresh }
    d:label { text = "Dithering shows on round parts, not with Any colors." }
    d:tab { id = "tabout", text = "Output" }
    if #S.sprite.frames > 1 then
      d:combobox { id = "anim", label = "Animation", options = X.BAKE_ANIM, option = pick(X.BAKE_ANIM, last.anim), onchange = refresh }
      d:check { id = "steady", label = "", text = "parts move by whole pixels (no shimmer)", selected = last.steady ~= false, onclick = refresh }
    end
    d:combobox { id = "layout", label = "Result", options = X.BAKE_LAYOUT, option = pick(X.BAKE_LAYOUT, last.layout) }
    d:check { id = "trim", label = "", text = "crop to the model (same size every frame)", selected = last.trim ~= false, onclick = refresh }
    d:check { id = "bg", label = "", text = "fill the background (else transparent)", selected = last.bg == true, onclick = refresh }
    d:number { id = "ms", label = "Frame time (ms)", text = tostring(last.ms or 100), decimals = 0 }
    d:label { text = "Each direction becomes a tag; S faces you." }
    d:endtabs { id = "tabs", selected = "tabview" }
    d:button { id = "ok", text = "Render", focus = true }
    d:button { id = "cancel", text = "Cancel" }
    pcall(refresh)
    if #S.sprite.frames > 1 then
      timer = Timer { interval = max(0.03, X.curFrameDuration()), ontick = function()
        if pv.res and #pv.res.images > 1 then pv.at = pv.at % #pv.res.images + 1; d:repaint() end
      end }
      timer:start()
    end
    X.showWithCanvas(d)
    if timer then timer:stop() end
    if worker then worker:stop() end
    pv.job = nil
    local data = d.data
    if not data or not data.ok or not S or not S.mesh then return end
    o = gather()
    if pv.picked then prefs.bakeColorsPicked = true end
    for _, key in ipairs(X.BAKE_KEYS) do
      if o[key] ~= nil and (key ~= "colors" or pv.picked) then prefs["bake_" .. key] = o[key] end
    end
  end
  local given = o
  o = {}
  for key, v in pairs(given) do o[key] = v end
  o.scale = max(0.25, min(8, o.scale or 1))
  if o.bg == true then o.bg = R.BG | 0xff000000 end
  local res, err = X.withProgress("Rendering...", function(tick) o.tick = tick; return X.bakeSprites(o) end)
  if err == false then say("Rendering cancelled"); return end
  if not res then say(err, true); return end
  local name = (S.sprite.filename ~= "" and app.fs.fileTitle(S.sprite.filename)) or "model"
  local sheet = o.layout == X.BAKE_LAYOUT[2]
  local rows = (sheet and res.animFrames > 1) and res.rows or 1
  local cols = sheet and #res.images // rows or 1
  local from = S.sprite.id
  local spr = X.newSprite(res.w * cols, res.h * rows)
  X.rendered = { id = spr.id, from = from }
  app.transaction("Render Sprites", function()
    if res.pal then spr:setPalette(res.pal) end
    spr.layers[1].name = name
    if sheet then
      local all = Image(spr.width, spr.height, ColorMode.RGB)
      for i, img in ipairs(res.images) do
        all:drawImage(img, Point((i - 1) % cols * res.w, (i - 1) // cols * res.h), 255, BlendMode.SRC)
      end
      spr.cels[1].image = all
      spr.gridBounds = Rectangle(0, 0, res.w, res.h)
      return
    end
    for i = 2, #res.images do spr:newEmptyFrame(i) end
    for i, img in ipairs(res.images) do
      if i == 1 then spr.cels[1].image = img else spr:newCel(spr.layers[1], spr.frames[i], img, Point(0, 0)) end
      if res.animFrames > 1 then spr.frames[i].duration = res.durations[i]
      else spr.frames[i].duration = max(10, o.ms or 100) / 1000 end
    end
    for _, t in ipairs(res.tags) do
      local tag = spr:newTag(t.from, t.to)
      tag.name = t.name
    end
    -- the point on the ground under the model, for the game engine
    local slice = spr:newSlice(Rectangle(0, 0, res.w, res.h))
    slice.name = "origin"
    slice.pivot = Point(res.pivot.x, res.pivot.y)
  end)
  app.refresh()
  if X.showCanvas then X.defer(function() X.showCanvas(spr) end) end
  say(sheet and string.format("Sheet: %d x %d cells of %dx%d (set as the grid)", cols, rows, res.w, res.h)
    or ("Rendered " .. #res.images .. " frame(s), " .. res.w .. "x" .. res.h .. ", into a new sprite"))
  return spr
end

function X.curFrameDuration() return S.sprite.frames[X.curFrame()].duration end

-- old name, kept for scripts
function X.renderTurntable()
  return X.renderSprites()
end

-------------------------------------------------------------------------------
-- loop cut (Ctrl+R): click an edge, the ring of quads across it is split
-------------------------------------------------------------------------------
function X.armLoopCut()
  if not needActive() then return end
  if S.mode ~= "edit" then setMode("edit") end
  S.loopCut = { cuts = S.loopCuts or 1 }
  say("Loop Cut: hover an edge, wheel = number of cuts, click to cut (Esc cancels)")
  sceneChanged()
end

-- preview segments (screen space) for the edge under the mouse
function X.loopCutHover(lx, ly)
  local lc = S.loopCut
  if not lc or not S.V then return end
  local key = pickEdge(lx, ly, 14)
  lc.key = key
  lc.segs = {}
  if not key then return end
  local ps = S.ps
  for _, sg in ipairs(X.MM.loopCutPreview(S.mesh, key, activeFilter(), lc.cuts)) do
    local ax, ay = R.project(S.V, sg[1])
    local bx, by = R.project(S.V, sg[2])
    if ax and bx then lc.segs[#lc.segs+1] = { ax * ps, ay * ps, bx * ps, by * ps } end
  end
end

function X.doLoopCut(lx, ly)
  local cuts = S.loopCut and S.loopCut.cuts or 1
  S.loopCut = nil
  S.loopCuts = cuts
  local key = pickEdge(lx, ly, 14)
  if not key then say("No edge there"); return end
  local backup = M.copy(S.mesh)
  local filter = activeFilter()
  local edges = X.MM.loopCut(S.mesh, key, filter, cuts)
  if not edges or next(edges) == nil then say("That edge has no quads to cut across"); return end
  setSelMode("edge")
  S.sel.edges = edges
  S.sel.verts = {}
  if cuts == 1 and S.V then
    -- slide: the cut follows the mouse until the next click (like Blender)
    local lo, hi = M.edgeVerts(key)
    local ax, ay = R.project(S.V, backup.verts[lo])
    local bx, by = R.project(S.V, backup.verts[hi])
    local P, Q = backup.verts[lo], backup.verts[hi]
    local len = V3.len(V3.sub(Q, P))
    S.slide = { backup = backup, key = key, filter = filter, t = 0.5, x0 = lx, y0 = ly, len = len,
      dx = ((bx or 0) - (ax or 0)) * S.ps, dy = ((by or 0) - (ay or 0)) * S.ps }
    say("Slide the cut with the mouse, click to place it (Ctrl = free, Esc = middle)")
    sceneChanged()
    return
  end
  commitMesh(cuts > 1 and ("Loop cut x" .. cuts) or "Loop cut")
  say("Loop cut - painted pixels stay where they were")
end

function X.slideMove(lx, ly, ctrl)
  local sl = S.slide
  if sl.rig then X.slideEdges(lx, ly, ctrl); return end
  local d2 = sl.dx * sl.dx + sl.dy * sl.dy
  local t = 0.5
  if d2 > 1 then t = 0.5 + ((lx - sl.x0) * sl.dx + (ly - sl.y0) * sl.dy) / d2 end
  t = max(0.02, min(0.98, t))
  -- whole pixels along the edge unless Ctrl
  if not ctrl and sl.len >= 2 then
    local px = floor(t * sl.len + 0.5)
    px = max(1, min(floor(sl.len) - 1, px))
    t = px / sl.len
  end
  if t == sl.t then return end
  sl.t = t
  S.mesh = M.copy(sl.backup)
  local edges = X.MM.loopCut(S.mesh, sl.key, sl.filter, 1, t)
  S.sel.edges = edges or {}
  S.sel.verts = {}
  S.modalInfo = string.format("Slide: %.0f%%", t * 100)
  sceneChanged()
end

function X.slideEnd(keep)
  local sl = S.slide
  S.slide = nil
  S.modalInfo = nil
  if sl.rig then
    if not keep or sl.t == 0 then
      S.mesh = sl.backup
      say(keep and "Edge Slide: not moved" or "Cancelled")
      sceneChanged()
      return
    end
    commitMesh("Edge slide")
    say("Edge slide - painted pixels stay where they were")
    return
  end
  if not keep then
    S.mesh = M.copy(sl.backup)
    S.sel.edges = X.MM.loopCut(S.mesh, sl.key, sl.filter, 1, 0.5) or {}
  end
  commitMesh("Loop cut")
  say("Loop cut - painted pixels stay where they were")
end

function X.slideCancel()
  S.mesh = S.slide.backup
  S.slide, S.modalInfo = nil, nil
  S.sel.verts, S.sel.edges, S.sel.faces = {}, {}, {}
  say("Cancelled")
  sceneChanged()
end

-- the faces an edit operation works on (face mode: selected; else faces whose
-- vertices are all selected)
function X.selectedFaces()
  local faces = {}
  if S.sel.mode == "face" then
    for fi in pairs(S.sel.faces) do if S.mesh.faces[fi] then faces[fi] = true end end
  else
    local vs = M.selectedVerts(S.mesh, S.sel)
    for fi, f in ipairs(S.mesh.faces) do
      if f.o == S.active then
        local all = true
        for _, vi in ipairs(f.v) do if not vs[vi] then all = false break end end
        if all then faces[fi] = true end
      end
    end
  end
  return faces
end

function X.opInset()
  if not needActive() then return end
  if S.mode ~= "edit" then say("Inset works in Edit Mode (Tab)"); return end
  local faces = X.selectedFaces()
  if next(faces) == nil then say("Select faces to inset"); return end
  local backup = M.copy(S.mesh)
  local inner, rig = X.MM.inset(S.mesh, faces)
  setSelMode("face")
  S.sel.faces = inner
  startModal("inset", { backup = backup, label = "Inset" })
  if S.modal then S.modal.rig = rig; X.refreshModal() end
end

-- Bevel (Ctrl+B): selected edges (or the edges of selected faces / between
-- selected vertices) get a flat strip; width changes in the box bottom left
function X.opBevel(width, selCopy, segs)
  if not needActive() then return end
  if S.mode ~= "edit" then say("Bevel works in Edit Mode (Tab)"); return end
  local sel = selCopy or S.sel
  local keys = {}
  if sel.mode == "edge" then
    for k in pairs(sel.edges) do keys[k] = true end
  elseif sel.mode == "face" then
    for fi in pairs(sel.faces) do
      local f = S.mesh.faces[fi]
      if f then
        local n = #f.v
        for k = 1, n do keys[M.ekey(f.v[k], f.v[k % n + 1])] = true end
      end
    end
  else
    keys = edgesFromVerts(sel.verts)
  end
  if next(keys) == nil then say("Select edges to bevel (or faces: all their edges)"); return end
  local saved = { mode = sel.mode, verts = {}, edges = {}, faces = {} }
  for k in pairs(sel.verts) do saved.verts[k] = true end
  for k in pairs(sel.edges) do saved.edges[k] = true end
  for k in pairs(sel.faces) do saved.faces[k] = true end
  width = width or S.bevelWidth or 2
  local before = M.copy(S.mesh)
  segs = segs or S.bevelSegs or 1
  local added, used, both, twin = X.MM.bevel(S.mesh, keys, width, activeFilter(), segs)
  if not added then say("Nothing to bevel there (edges need a face on both sides)"); return end
  S.bevelWidth, S.bevelSegs = width, segs
  setSelMode("face")
  S.sel.faces = added
  S.sel.verts, S.sel.edges = {}, {}
  -- the new strips continue the painting of the faces they cut
  S.fillFrom = { mesh = before, obj = S.active, faces = both or added, twin = twin }
  local ok = commitMesh("Bevel")
  if ok then
    S.adjust = { title = "Adjust Bevel", specs = { { "w", "Width (px)", 0.5, 64, 0.5 }, { "segs", "Segments", 1, 6 } },
      params = { w = width, segs = segs }, rev = S.rev, steps = X.undoSteps(), mode = "edit", redo = function(params) X.opBevel(params.w, saved, params.segs) end }
    if used and used < width - 1e-6 then
      say(string.format("Bevel %.1f px (limited by short edges)", used))
    else
      say("Bevel - width and segments (2+ = round) bottom left")
    end
  end
end

function X.opSubdivide()
  if not needActive() or S.mode ~= "edit" then return end
  local faces = X.selectedFaces()
  if next(faces) == nil then
    for fi, f in ipairs(S.mesh.faces) do if f.o == S.active then faces[fi] = true end end
  end
  local out = X.MM.subdivide(S.mesh, faces)
  setSelMode("face")
  S.sel.faces = out
  commitMesh("Subdivide")
  say("Subdivided - painted pixels stay in place")
end

function X.opTriangulate()
  if not needActive() or S.mode ~= "edit" then return end
  local faces = X.selectedFaces()
  if next(faces) == nil then say("Select faces to triangulate"); return end
  S.sel.faces = X.MM.triangulate(S.mesh, faces)
  commitMesh("Triangulate")
end

function X.opSymmetrize()
  if not needActive() then return end
  local n = M.symmetrize(S.mesh, S.active, 1)
  if not n then say("Nothing on the +X side to mirror"); return end
  S.sel.verts, S.sel.edges, S.sel.faces = {}, {}, {}
  local remap = M.pruneObjects(S.mesh)
  fixActiveAfterRemap(remap)
  commitMesh("Symmetrize")
  say("Symmetrized: the -X side now mirrors the +X side (" .. n .. " faces, sharing their pixels)")
end

function X.togglePaintMask()
  S.paintMask = not S.paintMask
  if not S.paintMask then say("Every face takes paint")
  elseif next(S.sel.faces) then say("Only the faces selected in Edit Mode take paint")
  else say("Paint mask is on: select faces in Edit Mode (3) to use it") end
end

-------------------------------------------------------------------------------
-- more modeling operations (v0.8)
-------------------------------------------------------------------------------
-- the selection as it is now, for operations that can be adjusted later
function X.copySel()
  local s = { mode = S.sel.mode, obj = S.sel.obj, verts = {}, edges = {}, faces = {} }
  for _, k in ipairs({ "verts", "edges", "faces" }) do for i in pairs(S.sel[k]) do s[k][i] = true end end
  return s
end

function X.setSel(mode, set)
  S.sel.mode = mode
  S.sel.verts, S.sel.edges, S.sel.faces = {}, {}, {}
  if set then S.sel[mode == "vert" and "verts" or mode == "edge" and "edges" or "faces"] = set end
  sceneChanged()
end

-- the box bottom left: specs = { { key, label, min, max, step }, ... };
-- redo(params) runs the operation again on the model as it was before
function X.showAdjust(title, specs, params, redo)
  S.adjust = { title = title, specs = specs, params = params, rev = S.rev, steps = X.undoSteps(), mode = S.mode, redo = redo }
end

function X.editReady(name)
  if not needActive() then return false end
  if S.mode ~= "edit" then say(name .. " works in Edit Mode (Tab)"); return false end
  return true
end

-- the selected edges (vertex / face mode: the edges between / around them)
function X.selectedEdges()
  local keys = {}
  if S.sel.mode == "edge" then for k in pairs(S.sel.edges) do keys[k] = true end
  elseif S.sel.mode == "vert" then keys = edgesFromVerts(S.sel.verts)
  else
    for fi in pairs(S.sel.faces) do
      local f = S.mesh.faces[fi]
      if f then for k = 1, #f.v do keys[M.ekey(f.v[k], f.v[k % #f.v + 1])] = true end end
    end
  end
  return keys
end

function X.opBridge(params, saved)
  if saved then S.sel = saved end
  if not X.editReady("Bridge") then return end
  params = params or { segs = 1, twist = 0 }
  saved = X.copySel()
  local sel = S.sel.mode == "face" and S.sel or { mode = "edge", edges = X.selectedEdges() }
  local added, why = X.MM.bridge(S.mesh, sel, activeFilter(), params)
  if not added then say("Bridge: " .. why); return end
  X.setSel("face", added)
  if commitMesh("Bridge") then
    say("Bridge - change it bottom left")
    X.showAdjust("Adjust Bridge", { { "segs", "Segments", 1, 16 }, { "twist", "Twist", -32, 32 } }, params,
      function(p) X.opBridge(p, saved) end)
  end
end

-- Ctrl+X: removes edges / vertices but keeps the surface (faces: joins them)
function X.opDissolve()
  if not X.editReady("Dissolve") then return end
  local sel, mode = S.sel, S.sel.mode
  local n, out
  if mode == "vert" then
    if not next(sel.verts) then say("Select vertices to dissolve"); return end
    n, out = X.MM.dissolveVerts(S.mesh, sel.verts, activeFilter())
  else
    local keys = {}
    if mode == "edge" then keys = sel.edges
    else
      for key, fs in pairs((M.topology(S.mesh, activeFilter()))) do
        if #fs == 2 and sel.faces[fs[1]] and sel.faces[fs[2]] then keys[key] = true end
      end
    end
    if not next(keys) then say(mode == "edge" and "Select edges to dissolve" or "Select two or more faces that touch"); return end
    n, out = X.MM.dissolve(S.mesh, keys, activeFilter())
  end
  if n == 0 then say("Those cannot be dissolved into one clean face"); return end
  X.setSel(mode, mode == "face" and out or nil)
  commitMesh("Dissolve")
  say("Dissolved")
end

function X.opConnect()
  if not X.editReady("Connect") then return end
  if S.sel.mode ~= "vert" then say("Connect: select two vertices (1), then press J"); return end
  local new, why = X.MM.connect(S.mesh, S.sel.verts, activeFilter())
  if not new then say(why); return end
  commitMesh("Connect vertices")
  say("Connected - painted pixels stay where they were")
end

-- the faces an operation works on in either mode: the selected ones, or all
-- of the active / selected objects
function X.opFaces()
  if S.mode == "edit" then
    local faces = X.selectedFaces()
    if next(faces) then return faces end
  end
  local objs = S.mode == "object" and S.objSel or { [S.active] = true }
  local faces = {}
  for fi, f in ipairs(S.mesh.faces) do if objs[f.o] then faces[fi] = true end end
  return faces
end

function X.opSolidify(params, saved)
  if saved then S.sel = saved end
  if not needActive() then return end
  params = params or { t = S.solidT or 1 }
  saved = X.copySel()
  local added, why = X.MM.solidify(S.mesh, X.opFaces(), params.t, S.mode == "edit" and activeFilter() or nil)
  if not added then say(why); return end
  S.solidT = params.t
  if S.mode == "edit" then X.setSel("face", added) end
  if commitMesh("Solidify") then
    say("Solidify - change the thickness bottom left")
    X.showAdjust("Adjust Solidify", { { "t", "Thickness (px)", 0.5, 64, 0.5 } }, params, function(p) X.opSolidify(p, saved) end)
  end
end

function X.opArray(params, saved)
  if saved then S.sel = saved end
  if not needActive() then return end
  saved = X.copySel()
  local faces = X.opFaces()
  if not next(faces) then say("Select something to repeat"); return end
  if not params then
    local vs = {}
    for fi in pairs(faces) do for _, vi in ipairs(S.mesh.faces[fi].v) do vs[vi] = true end end
    local mn, mx = M.bounds(S.mesh, vs)
    params = { n = 3, x = max(1, ceil(mx[1] - mn[1] - 1e-6)), y = 0, z = 0 }
  end
  if count(faces) * params.n > 6000 then say("That would be more than 6000 faces"); return end
  local added = X.MM.array(S.mesh, faces, params.n, { params.x, params.y, params.z })
  if S.mode == "edit" then
    for fi in pairs(faces) do added[fi] = true end
    X.setSel("face", added)
  end
  if commitMesh("Array") then
    say("Array - count and distance bottom left. The copies share their pixels")
    X.showAdjust("Adjust Array", { { "n", "Count", 2, 64 }, { "x", "Move X", -512, 512 }, { "y", "Move Y", -512, 512 },
      { "z", "Move Z", -512, 512 } }, params, function(p) X.opArray(p, saved) end)
  end
end

function X.growSel(shrink)
  if S.mode ~= "edit" or not X.needSel(shrink and "shrink the selection" or "grow the selection") then return end
  local r = (shrink and M.shrinkSelection or M.growSelection)(S.mesh, S.sel, activeFilter())
  S.sel.verts, S.sel.edges, S.sel.faces = r.verts, r.edges, r.faces
  if S.sel.mode ~= "vert" then S.sel.verts = {} end
  if S.sel.mode ~= "edge" then S.sel.edges = {} end
  if S.sel.mode ~= "face" then S.sel.faces = {} end
  sceneChanged()
end

-- every selected edge grows into its loop / ring
function X.selLoops(ring)
  if S.mode ~= "edit" or not X.needSel("find the edges in line with it") then return end
  local keys = X.selectedEdges()
  if S.sel.mode == "face" or not next(keys) then say("Select an edge first (2)"); return end
  local out = {}
  for k in pairs(keys) do
    if not out[k] then
      local set = ring and M.edgeRing(S.mesh, k, activeFilter()) or M.edgeLoop(S.mesh, k, activeFilter())
      for e in pairs(set) do out[e] = true end
    end
  end
  X.setSel("edge", out)
end

function X.toggleMirror()
  S.mirror = not S.mirror
  say(S.mirror and "Mirror X on: edits and painting are mirrored across the red axis" or "Mirror X off")
  sceneChanged()
end

function X.setGrid(step)
  local steps = { 0.5, 1, 2, 4, 8, 16 }
  local i = 2
  for k, v in ipairs(steps) do if v == S.gridStep then i = k end end
  i = max(1, min(#steps, i + step))
  S.gridStep = steps[i]
  say("Snap step: " .. S.gridStep .. " px")
end

function setMode(mode)
  if S.modal then confirmModal() end
  S.loopCut = nil
  if mode == "edit" then
    if not activeObj() then
      local first = next(S.objSel)
      if first then S.active = first
      elseif S.mesh and #S.mesh.objects > 0 then S.active = 1 end
    end
    if S.sel.obj ~= S.active then
      S.sel = emptySel(S.sel.mode)
      S.sel.obj = S.active
    end
    if S.active then S.objSel[S.active] = true end
  end
  if mode == "uvedit" then
    if not activeObj() and S.mesh and #S.mesh.objects > 0 then S.active = next(S.objSel) or 1 end
    -- faces selected in Edit Mode carry over
    S.uvSel = {}
    if S.mode == "edit" then for fi in pairs(X.selectedFaces()) do S.uvSel[fi] = true end end
    S.uvView = nil
  end
  S.mode = mode
  S.menu = nil
  sceneChanged()
  X.fire("mode", S.mode)
end

local function undo()
  if app.sprite ~= S.sprite then return end
  if S.modal then cancelModal() return end
  if S.slide then X.slideCancel() return end
  app.command.Undo()
end

local function redo()
  if app.sprite ~= S.sprite then return end
  app.command.Redo()
end

-- looking along an axis switches to flat projection, like Blender; orbiting
-- away brings perspective back
local function setView(yaw, pitch)
  S.cam.yaw, S.cam.pitch = math.rad(yaw), math.rad(pitch)
  if prefs.autoOrtho ~= false and not S.cam.ortho then S.cam.ortho = true; S.autoPersp = true end
  sceneChanged()
end

X.setView = setView

function X.togglePersp()
  S.cam.ortho = not S.cam.ortho
  S.autoPersp = nil
  say(S.cam.ortho and "Orthographic: no perspective, sizes compare exactly" or "Perspective")
  sceneChanged()
end

-- what the view turns around: the selection, else the middle of the view
function X.orbitCenter()
  if prefs.orbitSel == false or not S.mesh or (S.mode ~= "object" and S.mode ~= "edit") then return nil end
  local set = transformSet()
  if next(set) == nil then return nil end
  local mn, mx = M.bounds(X.displayMesh(), set)
  return mn and { (mn[1] + mx[1]) / 2, (mn[2] + mx[2]) / 2, (mn[3] + mx[3]) / 2 } or nil
end

-- turns the camera; the point c stays where it is on the screen
function X.orbit(dyaw, dpitch, c)
  local cam = S.cam
  if S.autoPersp then cam.ortho = false; S.autoPersp = nil end
  local V = c and R.setup(cam, 64, 64)
  cam.yaw = cam.yaw + dyaw
  cam.pitch = max(-1.55, min(1.55, cam.pitch + dpitch))
  if c then
    local W = R.setup(cam, 64, 64)
    local o = V3.sub(cam.target, c)
    local a = o[1] * V.r[1] + o[2] * V.r[2] + o[3] * V.r[3]
    local b = o[1] * V.u[1] + o[2] * V.u[2] + o[3] * V.u[3]
    local d = o[1] * V.f[1] + o[2] * V.f[2] + o[3] * V.f[3]
    cam.target = { c[1] + a * W.r[1] + b * W.u[1] + d * W.f[1],
                   c[2] + a * W.r[2] + b * W.u[2] + d * W.f[2],
                   c[3] + a * W.r[3] + b * W.u[3] + d * W.f[3] }
  end
  sceneChanged()
end

-- moves the view by screen pixels
function X.pan(dx, dy)
  local V = R.setup(S.cam, S.B.w, S.B.h)
  local upp = R.unitsPerPixel(V, S.cam.dist) / S.ps
  local t = S.cam.target
  dx, dy = dx * upp, dy * upp
  S.cam.target = { t[1] - V.r[1]*dx + V.u[1]*dy, t[2] - V.r[2]*dx + V.u[2]*dy, t[3] - V.r[3]*dx + V.u[3]*dy }
  sceneChanged()
end

-- factor < 1 comes closer; the point under the mouse stays under the mouse
function X.zoom(factor, lx, ly)
  local old = S.cam.dist
  local new = max(2, min(2000, old * factor))
  if lx and prefs.zoomMouse ~= false and S.B then
    local V = R.setup(S.cam, S.B.w, S.B.h)
    local upp = R.unitsPerPixel(V, old) / S.ps * (1 - new / old)
    local ox, oy = (lx - S.B.w * S.ps / 2) * upp, (ly - S.B.h * S.ps / 2) * upp
    local t = S.cam.target
    S.cam.target = { t[1] + V.r[1]*ox - V.u[1]*oy, t[2] + V.r[2]*ox - V.u[2]*oy, t[3] + V.r[3]*ox - V.u[3]*oy }
  end
  S.cam.dist = new
  sceneChanged()
end

local function frameSelected()
  if not S.mesh then return end
  local set = transformSet()
  if next(set) then frameModel(set) else frameModel() end
  sceneChanged()
end

-------------------------------------------------------------------------------
-- snapshot / export / import / new model
-------------------------------------------------------------------------------
local function snapshot()
  if not needModel() then return end
  ensureBuffers()
  renderScene { clean = true }
  local B = S.B
  local img = Image(B.w, B.h, ColorMode.RGB)
  R.toImage(B, img, 0)   -- transparent where there is no model
  S.sceneDirty = true
  local spr = X.newSprite(B.w, B.h)
  spr.cels[1].image = img
  app.refresh()
end

-- the animation for glTF: one clip per tag, or one for all frames. Every
-- frame is a sample; a last one closes the clip, so its length is right
function X.gltfAnim()
  local data, spr = X.animData(true), S.sprite
  local clips, names = {}, {}
  local function add(name, from, to)
    -- Godot repeats a clip whose name ends in "loop"
    if name == "" then name = "Animation" end
    if data.loop and not name:lower():find("loop$") and not name:lower():find("cycle$") then name = name .. "-loop" end
    local free, k = name, 2
    while names[free] do free = name:gsub("%-loop$", "") .. " " .. k .. (name:find("%-loop$") and "-loop" or ""); k = k + 1 end
    names[free] = true
    local c = { name = free, times = {}, poses = {} }
    local t = 0
    for f = from, to do
      c.times[#c.times+1] = t; c.poses[#c.poses+1] = X.posesAt(S.mesh, data, f)
      t = t + spr.frames[f].duration
    end
    local clip = X.clipAt(data, from)
    c.times[#c.times+1] = t
    c.poses[#c.poses+1] = (clip and clip.loop and clip.from == from and clip.to == to) and c.poses[1] or c.poses[#c.poses]
    clips[#clips+1] = c
  end
  for _, t in ipairs(spr.tags) do add(t.name, t.fromFrame.frameNumber, t.toFrame.frameNumber) end
  if #clips == 0 then add("Animation", 1, #spr.frames) end
  return { step = data.step, clips = clips }
end

X.EXPORT = { "GLB (one file, texture inside)", "glTF (the same as text)", "OBJ (+ MTL + PNG)", "STL (shape only, 3D printing)", "PLY (+ PNG)" }
X.EXPORT_EXT = { "glb", "gltf", "obj", "stl", "ply" }
-- An RGB image as the bytes of a PNG file, made here: a detour over a file on
-- the disk costs two more permission questions of Aseprite
function X.pngBytes(img)
  local w, h = img.width, img.height
  local crcT = {}
  for i = 0, 255 do
    local c = i
    for _ = 1, 8 do c = c & 1 == 1 and 0xEDB88320 ~ (c >> 1) or c >> 1 end
    crcT[i] = c
  end
  local function chunk(kind, data)
    local all, c = kind .. data, 0xFFFFFFFF
    for i = 1, #all, 4096 do
      for _, b in ipairs({ all:byte(i, i + 4095) }) do c = crcT[(c ~ b) & 0xFF] ~ (c >> 8) end
    end
    return string.pack(">I4", #data) .. all .. string.pack(">I4", c ~ 0xFFFFFFFF)
  end
  local bytes, stride = img.bytes, img.rowStride
  -- up to 255 colors: one byte per pixel and a palette. Entry 0 is kept for
  -- "nothing here": Aseprite shows it as transparent whatever its color
  local none = "\0\0\0\0"
  local index, colors, rows = { [none] = "\0" }, { none }, {}
  for y = 0, h - 1 do
    local out = {}
    for x = 0, w - 1 do
      local c = bytes:sub(y * stride + x * 4 + 1, y * stride + x * 4 + 4)
      local i = index[c]
      if not i then
        colors[#colors+1] = c
        if #colors > 256 then break end
        i = string.char(#colors - 1); index[c] = i
      end
      out[x + 1] = i
    end
    if #colors > 256 then break end
    rows[y + 1] = "\0" .. table.concat(out)
  end
  local indexed = #colors <= 256
  if not indexed then
    for y = 0, h - 1 do rows[y + 1] = "\0" .. bytes:sub(y * stride + 1, y * stride + w * 4) end
  end
  local raw = table.concat(rows)
  local z, a, b = { "\x78\x01" }, 1, 0
  for i = 1, #raw, 65535 do
    local part = raw:sub(i, i + 65534)
    z[#z+1] = string.pack("<I1I2I2", i + 65534 >= #raw and 1 or 0, #part, #part ~ 0xFFFF) .. part
  end
  for i = 1, #raw, 4096 do
    for _, v in ipairs({ raw:byte(i, i + 4095) }) do a = a + v; b = b + a end
    a, b = a % 65521, b % 65521
  end
  z[#z+1] = string.pack(">I4", b << 16 | a)
  local head = string.pack(">I4I4I1I1I1I1I1", w, h, 8, indexed and 3 or 6, 0, 0, 0)
  local pal = ""
  if indexed then
    local rgb, al = {}, {}
    for i, c in ipairs(colors) do rgb[i], al[i] = c:sub(1, 3), c:sub(4, 4) end
    pal = chunk("PLTE", table.concat(rgb)) .. chunk("tRNS", table.concat(al))
  end
  return "\x89PNG\r\n\x1a\n" .. chunk("IHDR", head) .. pal .. chunk("IDAT", table.concat(z)) .. chunk("IEND", "")
end

X.exported = {}      -- files written in this session: replaced without asking

local function exportOBJ()
  if not needModel() then return end
  local d = Dialog { title = "Export Model" }
  local fmt = X.EXPORT[1]
  for _, v in ipairs(X.EXPORT) do if v == prefs.exportFmt then fmt = v end end
  local spr = S.sprite
  -- next to the model's file, or where it went last time
  local was = X.lastExport
  local start = was and was.sprite == spr.id and was.base
    or spr.filename ~= "" and app.fs.filePathAndTitle(spr.filename) or "model"
  -- (a model that was never saved has a name without a folder)
  if app.fs.filePath(start) == "" then
    local home = app.fs.userDocsPath      -- (the home folder on a Mac)
    local docs = app.fs.joinPath(home, "Documents")
    start = app.fs.joinPath(app.fs.isDirectory(docs) and docs or home, app.fs.fileName(start))
  end
  local function extOf(v) for i, t in ipairs(X.EXPORT) do if t == v then return X.EXPORT_EXT[i] end end return "glb" end
  local function bare(p)
    local e = p:match("%.(%w+)$")
    if e and (" obj gltf glb stl ply mtl png "):find(" " .. e:lower() .. " ", 1, true) then return p:sub(1, -#e - 2) end
    return p
  end
  d:combobox { id = "fmt", label = "Format", option = fmt, options = X.EXPORT, onchange = function()
    if d.data.path and d.data.path ~= "" then d:modify { id = "path", filename = bare(d.data.path) .. "." .. extOf(d.data.fmt) } end
  end }
  d:file { id = "path", label = "File", save = true, filetypes = X.EXPORT_EXT, filename = start .. "." .. extOf(fmt) }
  d:number { id = "unit", label = "Pixels per unit", text = tostring(prefs.exportUnit or 16), decimals = 0 }
  d:check { id = "hidden", label = "Hidden objects", text = "include", selected = false }
  local animated = X.hasAnim() and #spr.frames > 1
  if animated then
    d:check { id = "anim", label = "Animation", text = "GLB, glTF: include it (one per timeline tag)", selected = true }
    d:check { id = "pose", label = "Pose", text = "OBJ, STL, PLY: as on this frame", selected = true }
  end
  X.note(d, "GLB is the best choice for Godot, Unity and Blender: crisp pixels, parts, parents and animation.")
  d:button { id = "ok", text = "Export", focus = true }
  d:button { id = "cancel", text = "Cancel" }
  d:show(); X.keysLost()
  local data = d.data
  if not data.ok or not S or S.sprite ~= spr then return end
  if not data.path or data.path == "" then say("Export: pick a file first", true); return end
  local ext = extOf(data.fmt)
  local base = bare(data.path)
  local path = base .. "." .. ext
  local name = app.fs.fileName(base)
  local unit = 1 / max(1, tonumber(data.unit) or 16)
  -- files that are there and were not made here
  local old = {}
  for _, x in ipairs(ext == "obj" and { "obj", "mtl", "png" } or ext == "ply" and { "ply", "png" } or { ext }) do
    local p = base .. "." .. x
    if app.fs.isFile(p) and not X.exported[p] then old[#old+1] = name .. "." .. x end
  end
  if #old > 0 and X.alert { title = "Export Model", text = { "Already there: " .. table.concat(old, ", "), "Replace?" },
      buttons = { "Replace", "Cancel" } } ~= 1 then
    say("Nothing was exported")
    return
  end
  prefs.exportFmt, prefs.exportUnit = data.fmt, max(1, tonumber(data.unit) or 16)
  -- the exported mesh: visible objects only unless asked otherwise
  local mesh = S.mesh
  local gltf = ext == "glb" or ext == "gltf"
  local useAnim = animated and gltf and data.anim
  if animated and not gltf and data.pose then mesh = M.copy(X.posedMesh(X.curFrame())) end
  if not data.hidden then
    local hid = hiddenSet()
    if next(hid) then
      mesh = M.copy(mesh)
      local keep = {}
      for _, f in ipairs(mesh.faces) do if not hid[f.o] then keep[#keep+1] = f end end
      mesh.faces = keep
    end
  end
  if #mesh.faces == 0 then say("Nothing to export: every object is empty or hidden", true); return end
  local W, H = spr.width, spr.height
  local tex = X.exportTexture(mesh, X.frameNow())
  local bad
  local function write(p, text)
    local ok, f = pcall(function() return io.open(p, "wb") end)
    if not ok or not f then bad = bad or p; return end
    f:write(text); f:close()
    X.exported[p] = true
  end
  local function writeTex()
    local p = base .. ".png"
    if bad then return end
    if not pcall(function() tex:saveAs(p) end) or not app.fs.isFile(p) then bad = p; return end
    X.exported[p] = true
  end
  local made
  if ext == "obj" then
    write(path, M.toOBJ(mesh, W, H, name, unit))
    write(base .. ".mtl", "newmtl texture\nKd 1 1 1\nKs 0 0 0\nillum 1\nmap_Kd " .. name .. ".png\n")
    writeTex()
    made = name .. ".obj, .mtl, .png (blurry in Blender? set the texture to Closest)"
  elseif gltf then
    write(path, M.toGLTF(mesh, W, H, X.pngBytes(tex), unit, useAnim and X.gltfAnim() or nil, ext == "glb"))
    made = name .. "." .. ext .. " (texture inside)"
  elseif ext == "stl" then
    write(path, M.toSTL(mesh, name, unit))
    made = name .. ".stl"
  else
    write(path, M.toPLY(mesh, W, H, name .. ".png", unit))
    writeTex()
    made = name .. ".ply, .png"
  end
  if bad then
    say("Could not write " .. bad .. ". Does the folder exist, and may Aseprite write there?", true)
    return
  end
  X.lastExport = { sprite = spr.id, base = base }
  say("Exported " .. made)
end

-- sprites made by a script get a palette of 256 blacks: use the user's
-- default palette instead
function X.newSprite(w, h)
  local spr = Sprite(w, h, ColorMode.RGB)
  if X.blankPalette(spr.palettes[1]) and app.defaultPalette then pcall(function() spr:setPalette(app.defaultPalette) end) end
  return spr
end

local function buildModel(spr, shape, size, fillColor)
  local mesh = M.new()
  if shape ~= "empty" then
    local oi = M.addObject(mesh, PRIM_NAMES[shape] or "Object")
    M.addPrimitive(mesh, shape, size, oi)
  end
  local ok = M.unwrap(mesh, spr.width, spr.height, prefs.uvGap or 1, "smart", { style = prefs.uvStyle, rotate = prefs.uvRotate })
  if not ok then return false end   -- nothing was written yet
  app.transaction("Create 3D model", function()
    local layer = spr.layers[1]
    if layer and layer.isTilemap then layer = nil end
    if fillColor then
      local cel = spr.cels[1]
      if cel and cel.layer.isImage then
        -- only the faces get the base color; the rest of the canvas stays free
        local img = Image(spr.width, spr.height, ColorMode.RGB)
        for _, f in ipairs(mesh.faces) do for _, r in ipairs(M.faceCover(f)) do X.fillRect(img, r, fillColor) end end
        cel.image = img
        cel.position = Point(0, 0)
        layer = cel.layer
      end
    end
    local p = spr.properties(KEY)
    if fillColor then p.base = fillColor end
    if mesh.objects[1] and layer and layer.isImage then
      layer.name = mesh.objects[1].name
      layer.properties(LKEY).obj = mesh.objects[1].uid
    end
    p.mesh = M.serialize(mesh)
    p.rev = 1
  end)
  return ok
end

-- Panel.newModelDialog: see x_start.lua

local function readFile(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local s = f:read("a")
  f:close()
  return s
end

-- texture named by the OBJ's material library (map_Kd), if it can be found
local function findTexture(objPath, mtllib)
  if not mtllib then return nil end
  local dir = app.fs.filePath(objPath)
  local mtl = readFile(app.fs.joinPath(dir, mtllib))
  if not mtl then return nil end
  local name
  for line in mtl:gmatch("[^\r\n]+") do
    local m = line:match("^%s*map_Kd%s+(.+)$")
    if m then name = m:gsub("%s+$", "") end
  end
  if not name then return nil end
  name = name:gsub("\\", "/")
  local short = name:match("(%S+)$") or name   -- without options like "-bm 1"
  local candidates = {}
  for _, n in ipairs({ name, short }) do
    for _, p in ipairs({ n, app.fs.joinPath(dir, n), app.fs.joinPath(dir, app.fs.fileName(n)) }) do candidates[#candidates+1] = p end
  end
  for _, p in ipairs(candidates) do
    if app.fs.isFile(p) then
      local img = X.readImage(p)
      if img then return img, p end
    end
  end
  return nil
end

function Panel.importOBJ()
  local d = Dialog { title = "Import OBJ" }
  d:file { id = "path", label = "OBJ file", open = true, filetypes = { "obj" } }
  d:number { id = "scale", label = "Pixels per unit", text = tostring(prefs.importUnit or 16), decimals = 0 }
  d:check { id = "uv", label = "UVs", text = "keep the file's UVs", selected = true }
  d:check { id = "tex", label = "Texture", text = "load the material's image", selected = true }
  d:check { id = "floor", label = "Place", text = "stand it on the floor", selected = true }
  X.note(d, (isModel(app.sprite) and "It is added to the open model." or "It becomes a new sprite.")
    .. " In Blender: File > Export > Wavefront (.obj), with its default axes.")
  d:button { id = "ok", text = "Import", focus = true }
  d:button { id = "cancel", text = "Cancel" }
  d:show(); X.keysLost()
  local data = d.data
  if not data.ok then return end
  if not data.path or data.path == "" then X.alert { title = "Import OBJ", text = { "No file was picked." } } return end
  local text = readFile(data.path)
  if not text then X.alert { title = "Brushmesh", text = { "Could not read " .. data.path, "If Aseprite asked for file access, allow it and import again." } } return end
  local parsed = M.parseOBJ(text)
  if #parsed.objects == 0 then X.alert { title = "Brushmesh", text = { "No faces found in that OBJ file.", "Export it again with the mesh selected (curves and empties have no faces)." } } return end
  local nfaces = 0
  for _, o in ipairs(parsed.objects) do nfaces = nfaces + #o.faces end
  if nfaces > 6000 then
    if X.alert { title = "Brushmesh", text = { "This model has " .. nfaces .. " faces.",
        "Brushmesh is made for low-poly models; this may be slow." }, buttons = { "Import anyway", "Cancel" } } ~= 1 then
      return
    end
  end
  local texImg
  if data.tex then
    texImg = findTexture(data.path, parsed.mtllib)
    if texImg and texImg.colorMode ~= ColorMode.RGB then
      local rgb = Image(texImg.width, texImg.height, ColorMode.RGB)
      rgb:drawImage(texImg)
      texImg = rgb
    end
  end
  prefs.importUnit = max(1, tonumber(data.scale) or 16)

  local spr = app.sprite
  local newSprite = not isModel(spr)
  if newSprite then
    local w, h = 64, 64
    if texImg then
      -- (a bigger picture is scaled down, keeping its shape)
      local k = min(1, 1024 / max(texImg.width, texImg.height))
      w, h = max(1, floor(texImg.width * k)), max(1, floor(texImg.height * k))
    end
    spr = X.newSprite(w, h)
    app.transaction("New 3D model", function()
      local p = spr.properties(KEY)
      p.mesh = M.serialize(M.new())
      p.rev = 1
    end)
  end
  if spr.colorMode ~= ColorMode.RGB then X.alert("The model's sprite must be RGB.") return end
  Panel.open()
  if not S then return end
  attachSprite(spr, true)

  local mesh = S.mesh
  local s = max(0.001, tonumber(data.scale) or 16)
  local x
  local _, mx = M.bounds(mesh)
  if mx then x = ceil(mx[1]) + 8 end
  -- the file's pieces keep their size and their places in the file's picture,
  -- which goes to the right of what is on the texture already
  local tw, th, ox = spr.width, spr.height, 0
  local useUV = data.uv
  if not newSprite and #mesh.faces > 0 then
    if texImg and spr.width + texImg.width <= 2048 and texImg.height <= 2048 then tw, th, ox = texImg.width, texImg.height, spr.width
    else useUV = false end
  end
  local ids = M.addOBJ(mesh, parsed, { scale = s, texW = tw, texH = th, useUV = data.uv, floor = data.floor, x = x })
  local mine, was, any = {}, {}, false
  for _, oi in ipairs(ids) do mine[oi] = true end
  for fi, f in ipairs(mesh.faces) do
    if mine[f.o] and f.uv then
      was[fi] = f.uv
      any = true
      if useUV then
        local uv = {}
        for k, q in ipairs(f.uv) do uv[k] = { q[1] + ox, q[2] } end
        f.uv = uv
      else f.uv = nil end
    end
  end
  local ok
  app.transaction("Import OBJ", function()
  if ox > 0 and useUV and any then
    S.busy = true
    pcall(growCanvas, spr, ox + tw, max(spr.height, th))
    S.busy = false
  end
  ok = commitMesh("Import OBJ", function()
    local map = X.layerMap()
    local kx, ky = texImg and texImg.width / tw or 1, texImg and texImg.height / th or 1
    local base = X.baseColor()
    for _, oi in ipairs(ids) do
      local layer = X.ensureObjLayer(oi, map)
      local img = X.celImage(layer, spr.frames[1])
      for fi, f in ipairs(mesh.faces) do
        if f.o == oi and f.uv then
          -- each object's layer gets the parts of the picture its faces use,
          -- wherever they ended up
          local fn = texImg and was[fi] and M.uvAffine(f.uv, was[fi])
          for _, r in ipairs(M.faceCover(f)) do
            for y = max(0, r.y), min(spr.height, r.y + r.h) - 1 do
              for px = max(0, r.x), min(spr.width, r.x + r.w) - 1 do
                local c = base
                if fn then
                  local u, v = fn(px + 0.5, y + 0.5)
                  c = texImg:getPixel(max(0, min(texImg.width - 1, floor(u * kx))), max(0, min(texImg.height - 1, floor(v * ky))))
                end
                img:drawPixel(px, y, c)
              end
            end
          end
        end
      end
      for _, fr in ipairs(spr.frames) do X.setCelImage(layer, fr, Image(img)) end
    end
    if newSprite then
      -- the empty starting layer is not needed
      for _, l in ipairs(spr.layers) do
        if l.isImage and not X.layerUid(l) and #spr.layers > 1 then pcall(function() spr:deleteLayer(l) end) break end
      end
    end
  end)
  end)
  app.refresh()
  S.mode = "object"
  S.objSel = {}
  for _, oi in ipairs(ids) do S.objSel[oi] = true end
  S.active = ids[#ids]
  frameModel()
  if ok then
    say("Imported " .. #ids .. " object(s), " .. nfaces .. " faces"
      .. ((data.tex and not texImg) and ". No texture: the file names no picture, or it is missing"
        or texImg and texImg.width > 1024 and ". Its texture was scaled down to 1024 px" or ""))
  end
  sceneChanged()
end

local function convertSprite()
  local spr = app.sprite
  if not spr then say("Open a sprite first"); return end
  if isModel(spr) then attachSprite(spr, true); return end
  local rgb = spr.colorMode == ColorMode.RGB
  local res = X.alert {
    title = "Brushmesh",
    text = { "Turn \"" .. app.fs.fileTitle(spr.filename) .. "\" into a 3D model?",
             "Its image becomes the texture. A cube is added; you can undo this.",
             rgb and "" or "It will be converted to RGB colors first." },
    buttons = { "Yes", "Cancel" } }
  if res ~= 1 then return end
  if not rgb then app.command.ChangePixelFormat { ui = false, format = "rgb" } end
  -- a small sprite gets a smaller cube
  local size = S.primSize
  while not buildModel(spr, "cube", size, nil) do
    size = size // 2
    if size < 1 then say("This sprite is too small for a model: 4x3 px at least", true); return end
  end
  attachSprite(spr, true)
end

-- Keys of Aseprite's own menus that have a modifier or are F-keys never reach
-- a panel on macOS (the system hands them to the menu bar first, and the panel
-- loses the keyboard), so these commands have a second, free key there.
do
  local ok, mac = pcall(function() return app.os.macos end)
  X.MAC = ok and mac or false
  X.K = X.MAC and { mod = "Cmd", find = "/", mirror = "Shift+M", delkey = "Shift+I", reset = "Alt+Shift+G/R/S", rename = "Ctrl+Shift+N",
      help = "?", render = "Ctrl+Shift+R", frame = "Ctrl+N", undo = "Cmd+Z", redo = "Cmd+Shift+Z" }
    or { mod = "Ctrl", find = "F3", mirror = "Shift+X", delkey = "Alt+I", reset = "Alt+G/R/S", rename = "F2",
      help = "F1", render = "F12", frame = "Alt+N", undo = "Ctrl+Z", redo = "Ctrl+Shift+Z" }
end

-- the help sheet (F1): mouse and keyboard facts that are not menu items. Keys
-- of menu items and tools are added from the menus themselves, see X.helpSections
X.HELP = {
  view = { title = "Look around",
    { "Right drag", "turn the view (middle drag too)" },
    { "Shift + right drag", "move the view" },
    { "Ctrl + right drag", "zoom; so does the wheel, toward the mouse" },
    { "Space + drag", "turn the view with the left button (trackpads)" },
    { "Num 2 4 6 8", "turn in steps, Num 9 = from behind" },
    { "` (under Esc)", "list of views at the mouse, no numpad needed" },
  },
  any = { title = "Everywhere",
    { X.MAC and "/" or "F3 or Ctrl+F", "find any command by name" },
    { "Right click", "menu with the actions that fit" },
    { "Tab", "Object Mode <-> Edit Mode" },
    { "Ctrl+Tab", "Texture Paint" },
    { X.K.undo, "undo, " .. X.K.redo .. " redo (shared with Aseprite)" },
    { X.K.render, "render sprites" },
    { X.MAC and "? or F1" or "F1 or ?", "this sheet" },
  },
  object = { title = "Object Mode",
    { "Click", "select, Shift adds, drag = box" },
    { "Shift+A", "add a shape at the mouse; Enter = the last one again" },
  },
  edit = { title = "Edit Mode",
    { "Click", "select, Shift adds, drag = box" },
    { "Shift+A", "add a shape at the mouse; Enter = the last one again" },
    { "Alt+click", "whole loop" },
    { "Ctrl+Alt+click", "whole ring" },
    { "G R S then X Y Z", "along one axis; twice = normal, Shift = plane" },
    { "G X 5 Enter", "type exact numbers while moving" },
    { "V while moving", "jump to the vertex under the mouse" },
    { "G G", "slide along the edges" },
    { "Ctrl while moving", "no snapping" },
    { "Esc, right click", "cancel" },
  },
  paint = { title = "Texture Paint",
    { "Alt+click", "take the color under the mouse" },
    { "Shift+click", "straight line from the last point" },
    { "Shift + Fill", "replace the color on the whole face" },
    { "Shift while dragging a shape", "square, circle, straight line" },
    { "Esc", "undo the stroke you are drawing" },
    { "Ctrl+wheel", "brush size" },
  },
  uvedit = { title = "UV Editor",
    { "Drag a piece", "move it, its pixels come along" },
    { "Drag a corner", "reshape a selected face (white squares)" },
    { "Shift+arrows", "nudge by 8 px" },
    { "Wheel, right drag", "zoom, move the view" },
  },
}
X.HELP_ABOUT = {
  "One sprite = one model. Its canvas is the texture: what you draw there shows on the model, and the other way round.",
  "Every object is a layer with the same name. An object's faces take their pixels from it and from the paint layers above it.",
  "UV = which part of the texture each face shows. New shapes are laid out for you; the UV button lets you move the pieces.",
  "Animation uses Aseprite's frames: go to a frame, press I to remember where objects are.",
}

-------------------------------------------------------------------------------
-- tooltips: { title, key, text }
-------------------------------------------------------------------------------
local TIPS = {
  object = { "Object Mode", "Tab", "Work with whole objects: select, move, rotate, scale, duplicate. Every shape you add here is a separate object." },
  uvedit = { "UV Editor", nil, "Shows where each face of the active object sits on the texture. Drag pieces to move them (pixels move along), R rotates, X / Y flip, = / - scale, L selects a connected island. Wheel zooms, right drag pans." },
  edit = { "Edit Mode", "Tab", "Edit the active object's vertices, edges and faces: extrude, merge, delete, make faces." },
  paint = { "Texture Paint", "Ctrl+Tab", "Paint pixels straight onto the model. Strokes go to the active Aseprite layer and frame." },
  vert = { "Vertex select", "1", "Click picks corners (vertices). Drag draws a box. Shift adds." },
  edgeMode = { "Edge select", "2", "Click picks edges. Alt+click selects a whole loop. E extrudes edges into new faces." },
  faceMode = { "Face select", "3", "Click picks faces. Alt+click selects a ring of faces. E pulls the faces out." },
  select = { "Select", "W", "Click picks what is under the cursor, drag draws a selection box. Shift adds to the selection, Alt+click selects a loop." },
  move = { "Move", "G", "Drag to move the selection. With G from the keyboard: X / Y / Z locks an axis, Shift+X / Y / Z a plane, a typed number sets the distance (G X 5 Enter), V jumps to the vertex under the mouse, G again slides edges. Moves snap to whole pixels (Ctrl = free)." },
  rotate = { "Rotate", "R", "Drag around the selection's center. Snaps to 15 degrees (Ctrl = free). X / Y / Z choose the axis, a typed number sets the angle (R Y 45 Enter)." },
  scale = { "Scale", "S", "Drag away from the center to grow, toward it to shrink. X / Y / Z scale along one axis only, Shift+X / Y / Z along the other two. Snaps to whole pixel sizes (Ctrl = free), or type a factor." },
  extrude = { "Extrude", "E", "Pulls new geometry out of the selection: faces move out along their normal and get side walls, edges grow a new face. Drag in the view, or type the distance. S right after E scales the new faces." },
  draw = { "Draw", "B", "Paints with Aseprite's foreground color and Aseprite's current brush (size, round / square, custom brushes). Ctrl+wheel or [ ] = size, Shift+click = line." },
  erase = { "Erase", "E", "Makes texture pixels transparent (shown as a checker)." },
  fill = { "Fill", "G", "Fills the same-colored area of one flat surface. Shift+click replaces that color on the whole surface, clicking a face selected in Edit Mode on all selected faces." },
  pick = { "Pick color", "I", "Takes the color under the cursor as the foreground color. Alt+click does the same with any tool." },
  line = { "Line", "L", "Drag a straight line of pixels, as thick as the brush; it goes on over the edges. Shift = straight or diagonal. With the pencil, Shift+click draws a line from the last point." },
  rect = { "Rectangle", "U", "Drag a pixel rectangle, as thick as the brush. Shift = square. Brush menu: filled." },
  ellipse = { "Ellipse", "Shift+U", "Drag a pixel ellipse, as thick as the brush. Shift = circle. Brush menu: filled." },
  blur = { "Blur", "R", "Softens pixels under the brush (averages each pixel with its neighbours on the same face)." },
  spray = { "Spray", "Shift+B", "Sprinkles random pixels of the foreground color around the cursor." },
  inset = { "Inset", "I", "Makes a smaller copy of each selected face inside it, with a ring of new faces around. Move the mouse or type the width in pixels, click to confirm. Painted pixels stay in place." },
  loopcut = { "Loop Cut", "Ctrl+R", "Hover an edge to see the cut, mouse wheel sets how many cuts, click to cut. A single cut then slides with the mouse (whole pixels, Ctrl = free); click again to place it. Painted pixels stay in place." },
  mirror = { "Mirror X", X.K.mirror, "Everything you do on one side also happens on the other: shape and painting." },
  magnet = { "Snap", "Ctrl inverts", "Moves snap to the grid step (- and = change it). Hold Ctrl to do the opposite of this button." },
  xray = { "X-Ray", "Z", "See through the model: lets you select vertices and edges on the back side." },
  viewshade = { "Shading", nil, "Simple lighting so the shape reads in 3D. Turn it off to see the texture's exact colors." },
  split = { "Split", nil, "Shrinks the panel to the right so Aseprite's canvas (the flat UV texture) stays visible on the left." },
  main = { "Menu", nil, "New model, import, export, render sprites, scene and light, panel position, help." },
  close = { "Close panel", nil, "Hides the 3D panel. Your model stays inside the sprite." },
  outliner = { "Objects", nil, "Every object is a layer of this sprite (same names as in the timeline). Click selects, Shift+click adds, double-click renames." },
  menus = { "Menu", nil, "Commands for the current mode, like Blender's header menus." },
  gizmo = { "View axis", nil, "Click an axis ball to look along it (click again = from the other side), drag to orbit." },
  persp = { "Perspective / Ortho", "Num 5", "P = perspective, O = flat (orthographic) projection. Views along an axis are flat until you turn away." },
  find = { "Find a command", X.K.find, "Type a few letters of what you want: light, dither, mirror, export... Enter runs it. Works for commands of every mode." },
  frame = { "Frame", "Home", "Zooms to show the whole model (the period key: only the selection)." },
  grip = { "Resize panel", nil, "Drag this edge to fit the panel to your Aseprite layout. It is remembered." },
  brushMinus = { "Smaller brush", "[", nil },
  brushPlus = { "Bigger brush", "]", nil },
  play = { "Play / Stop", "Alt+A", "Plays the frames in the 3D view (the tag around the current frame, if there is one)." },
  loop = { "Loop", nil, "The last key flows back into the first, so a walk repeats without a jump. With tags in the timeline, every tag loops on its own." },
  autokey = { "Auto-key", nil, "On: every move, rotate or scale in Object Mode makes a key on the current frame. Off: only objects that already have keys do." },
  frames = { "Frames", "Left / Right", "Aseprite's frames. Click or drag to go to a frame." },
  keys = { "Keys", "I", "A dot = a key of the selected objects (grey: of other objects). Click goes there, drag a dot to move the key to another frame." },
  fg = { "Foreground color", nil, "Aseprite's current foreground color: pick it in the palette." },
}

-------------------------------------------------------------------------------
-- menus
-------------------------------------------------------------------------------
local function pixelSizeItems()
  local items = {}
  for _, n in ipairs({ 1, 2, 3, 4 }) do
    items[#items+1] = { text = "Pixel size " .. n, check = function() return S.pixelScale == n end,
      action = function() S.pixelScale = n; prefs.pixelScale = n; sceneChanged() end }
  end
  return items
end

function X.menuItems0(name)
  if name == "view" then
    return {
      { text = "Frame All", key = "Home", action = function() frameModel(); sceneChanged() end },
      { text = "Frame Selected", key = ".", action = frameSelected },
      { text = "Look From", sub = "viewpoint" },
      { text = "Perspective", key = "Num 5", check = function() return not S.cam.ortho end, action = X.togglePersp },
      { text = "Navigation", sub = "navigation" },
      "-",
      { text = "X-Ray", key = "Z", check = function() return S.xray end, action = function() S.xray = not S.xray; sceneChanged() end },
      { text = "Shading", check = function() return S.shading end, action = function() S.shading, S.shadeOff = not S.shading, nil; sceneChanged() end },
      { text = "Floor grid", check = function() return S.grid end, action = function() S.grid = not S.grid; sceneChanged() end },
      { text = "Object list", check = function() return S.outlinerOpen end, action = function() S.outlinerOpen = not S.outlinerOpen; sceneChanged() end },
      { text = "Edges while painting", check = function() return S.paintWire end, action = function() S.paintWire = not S.paintWire; sceneChanged() end },
      "-",
      { text = "Snap", key = "Ctrl inverts", check = function() return S.snap end, action = function() S.snap = not S.snap end },
      { text = "Snap Step: " .. (S.gridStep or 1) .. " px", sub = "snapstep" },
      { text = "Pixel Size of the View: " .. S.pixelScale, sub = "pixelsize" },
      { text = "Reference Images", sub = "refs" },
      { text = "Scene: Background & Light...", action = X.sceneDialog },
    }
  elseif name == "viewpoint" then
    return {
      { text = "Front", key = "Num 1", action = function() setView(0, 0) end },
      { text = "Back", key = "Ctrl+Num 1", action = function() setView(180, 0) end },
      { text = "Right", key = "Num 3", action = function() setView(90, 0) end },
      { text = "Left", key = "Ctrl+Num 3", action = function() setView(-90, 0) end },
      { text = "Top", key = "Num 7", action = function() setView(0, 89.9) end },
      { text = "Bottom", key = "Ctrl+Num 7", action = function() setView(0, -89.9) end },
      "-",
      { text = "Opposite Side", key = "Num 9", action = function() X.orbit(math.pi, -2 * S.cam.pitch) end },
      { text = "Isometric (game view)", action = X.isoView },
    }
  elseif name == "navigation" then
    return {
      { text = "Trackpad Navigation", check = function() return prefs.trackpad end,
        action = function() prefs.trackpad = not prefs.trackpad
          say(prefs.trackpad and "Trackpad: two fingers orbit, Shift+two fingers pan, pinch zooms" or "Mouse navigation") end },
      { text = "Zoom to Mouse Position", check = function() return prefs.zoomMouse ~= false end,
        action = function() prefs.zoomMouse = prefs.zoomMouse == false end },
      { text = "Orbit Around Selection", check = function() return prefs.orbitSel ~= false end,
        action = function() prefs.orbitSel = prefs.orbitSel == false end },
      { text = "Flat Projection in Axis Views", check = function() return prefs.autoOrtho ~= false end,
        action = function() prefs.autoOrtho = prefs.autoOrtho == false end },
    }
  elseif name == "snapstep" then
    local items = {}
    for _, n in ipairs({ 0.5, 1, 2, 4, 8, 16 }) do
      items[#items+1] = { text = "Snap to " .. n .. " px", check = function() return S.gridStep == n end,
        action = function() S.gridStep = n; X.setGrid(0) end }
    end
    items[#items+1] = "-"
    -- (these keys do something else while painting and in the UV editor)
    local keys = S.mode == "object" or S.mode == "edit"
    items[#items+1] = { text = "Smaller Snap Step", key = keys and "-" or nil, action = function() X.setGrid(-1) end, keep = true }
    items[#items+1] = { text = "Bigger Snap Step", key = keys and "=" or nil, action = function() X.setGrid(1) end, keep = true }
    return items
  elseif name == "pixelsize" then
    return pixelSizeItems()
  elseif name == "refs" then
    return X.refItems()
  elseif name == "render" then
    return {
      { text = "Render Sprites...", key = X.K.render, action = function() X.renderSprites() end },
      { text = "Snapshot View to New Sprite", action = snapshot },
      "-",
      { text = "Scene: Background & Light...", action = X.sceneDialog },
      { text = "Shading", check = function() return S.shading end, action = function() S.shading, S.shadeOff = not S.shading, nil; sceneChanged() end },
    }
  elseif name == "context" then
    return X.contextItems()
  elseif name == "tools" then
    return X.toolItems()
  elseif name == "more" then
    return X.overflowItems()
  elseif name == "select" then
    if S.mode == "object" then
      return {
        { text = "All / None", key = "A", action = selectAll },
        { text = "Invert Selection", action = X.invertObjects },
        { text = "Children too", key = "]", action = X.selectChildren },
      }
    end
    return {
      { text = "All / None", key = "A", action = selectAll },
      { text = "Linked", key = "L", action = selectLinked },
      { text = "Grow", key = "Ctrl+=", action = function() X.growSel() end },
      { text = "Shrink", key = "Ctrl+-", action = function() X.growSel(true) end },
      { text = "Edge Loop", key = "Alt+click", action = function() X.selLoops() end },
      { text = "Edge Ring", key = "Ctrl+Alt+click", action = function() X.selLoops(true) end },
      "-",
      { text = "Vertex", key = "1", check = function() return S.sel.mode == "vert" end, action = function() setSelMode("vert") end },
      { text = "Edge", key = "2", check = function() return S.sel.mode == "edge" end, action = function() setSelMode("edge") end },
      { text = "Face", key = "3", check = function() return S.sel.mode == "face" end, action = function() setSelMode("face") end },
    }
  elseif name == "pivot" then
    return {
      { text = "Pivot to Selected Vertices / Face", action = function() X.setPivot("selection") end },
      { text = "Pivot to Top (arm, leg)", action = function() X.setPivot("top") end },
      { text = "Pivot to Bottom (head, tree)", action = function() X.setPivot("bottom") end },
      { text = "Pivot to Center", action = function() X.setPivot("center") end },
    }
  elseif name == "animate" then
    local data = X.animData()
    return {
      { text = "Insert Keyframe (selected objects)", key = "I", action = X.insertKey },
      { text = "Delete Keyframe on this frame", key = X.K.delkey, action = function() X.deleteKey(false) end },
      { text = "Clear Animation of selected", action = function() X.deleteKey(true) end },
      { text = "Auto Keying (moves always make keys)", check = function() return S.autoKey end, action = X.toggleAutoKey },
      "-",
      { text = "Copy Pose", key = "Ctrl+Shift+C", action = X.copyPose },
      { text = "Paste Pose", key = "Ctrl+Shift+V", action = function() X.pastePose(false) end },
      { text = "Paste Pose Mirrored (left <-> right)", key = "Alt+Shift+V", action = function() X.pastePose(true) end },
      { text = "Walk Cycle: Mirror First Half into Second", action = X.mirrorCycle },
      { text = "Reset Position / Rotation / Size here", key = X.K.reset,
        action = function() X.clearPose("all") end },
      "-",
      { text = "Between keys: straight", check = function() return not data.smooth and not data.step end, action = function() X.setInterp("linear") end },
      { text = "Between keys: smooth start / stop", check = function() return data.smooth and not data.step end, action = function() X.setInterp("smooth") end },
      { text = "Between keys: hold the pose", check = function() return data.step end, action = function() X.setInterp("step") end },
      { text = "Repeat Animation (last key flows into the first)", check = function() return data.loop end, action = X.toggleLoop },
      { text = "Onion skin (frames before / after)", check = function() return S.onion ~= false end,
        action = function() S.onion = S.onion == false; sceneChanged() end },
      "-",
      { text = "Play / Stop", key = "Alt+A", action = X.togglePlay },
      { text = "Previous Frame", key = "Left", action = function() X.stepFrame(-1) end },
      { text = "Next Frame", key = "Right", action = function() X.stepFrame(1) end },
      { text = "New Frame (copy of this one)", key = X.K.frame, action = X.newFrame },
      "-",
      { text = "Render Sprites...", key = X.K.render, action = function() X.renderSprites() end },
    }
  elseif name == "add" then
    local into = S.mode == "edit" and activeObj() and (" (into " .. activeObj().name .. ")") or ""
    return {
      { text = "Cube" .. into, action = function() opAddPrimitive("cube") end },
      { text = "Plane" .. into, action = function() opAddPrimitive("plane") end },
      { text = "Cylinder" .. into, action = function() opAddPrimitive("cylinder") end },
      { text = "Sphere" .. into, action = function() opAddPrimitive("sphere") end },
      { text = "Cone" .. into, action = function() opAddPrimitive("cone") end },
      { text = "Pyramid" .. into, action = function() opAddPrimitive("pyramid") end },
      { text = "Torus" .. into, action = function() opAddPrimitive("torus") end },
      { text = "Lathe: draw a profile (vase, bottle...)" .. into, action = function() X.latheDialog() end },
      "-",
      { text = "Size: " .. S.primSize .. " px  (smaller)", action = function() S.primSize = max(2, S.primSize - 2) end, keep = true },
      { text = "Size: " .. S.primSize .. " px  (bigger)", action = function() S.primSize = S.primSize + 2 end, keep = true },
      "-",
      { text = "Import OBJ...", action = function() Panel.importOBJ() end },
    }
  elseif name == "object" then
    return {
      { text = "Move", key = "G", action = function() startModal("grab", { label = "Move" }) end },
      { text = "Rotate", key = "R", action = function() startModal("rotate", { label = "Rotate" }) end },
      { text = "Scale", key = "S", action = function() startModal("scale", { label = "Scale" }) end },
      "-",
      { text = "Duplicate", key = "Shift+D", action = opDuplicate },
      { text = "Copy", key = X.K.mod .. "+C", action = function() X.copyObjects() end },
      { text = "Paste (also into another model)", key = X.K.mod .. "+V", action = function() X.pasteObjects() end },
      { text = "Set Parent (follow the active object)", key = "Ctrl+P", action = X.setParent },
      { text = "Clear Parent", key = "Alt+P", action = X.clearParent },
      { text = "Set Pivot...", key = "Ctrl+Shift+Alt+C", action = X.openPivotMenu },
      "-",
      { text = "Join", key = "Ctrl+J", action = opJoin },
      { text = "Separate Loose Parts", action = opSeparateLoose },
      { text = "Array (repeat in a row)", action = function() X.opArray() end },
      { text = "Solidify (thickness)", action = function() X.opSolidify() end },
      { text = "Rename", key = X.K.rename, action = function() opRename() end },
      { text = "Flip Normals (inside out)", key = "N", action = opFlip },
      "-",
      { text = "Hide", key = "H", action = function() opHide(false) end },
      { text = "Unhide All", key = "Alt+H", action = function() opHide(true) end },
      { text = "Delete", key = "X", action = opDelete },
    }
  elseif name == "mesh" then
    return {
      { text = "Move", key = "G", action = function() startModal("grab", { label = "Move" }) end },
      { text = "Rotate", key = "R", action = function() startModal("rotate", { label = "Rotate" }) end },
      { text = "Scale", key = "S", action = function() startModal("scale", { label = "Scale" }) end },
      "-",
      { text = "Extrude", key = "E", action = function() opExtrude() end },
      { text = "Loop Cut", key = "Ctrl+R", action = X.armLoopCut },
      { text = "Inset Faces", key = "I", action = X.opInset },
      { text = "Bevel Edges", key = "Ctrl+B", action = function() X.opBevel() end },
      { text = "More Edge Tools...", key = "Ctrl+E", action = function() X.edgeMenu() end },
      { text = "Subdivide", action = X.opSubdivide },
      { text = "Triangulate Faces", key = "Ctrl+T", action = X.opTriangulate },
      { text = "Connect Vertices", key = "J", action = X.opConnect },
      { text = "Solidify (thickness)", action = function() X.opSolidify() end },
      { text = "Array (repeat in a row)", action = function() X.opArray() end },
      { text = "Symmetrize (+X to -X)", action = X.opSymmetrize },
      { text = "Mirror X editing", key = X.K.mirror, check = function() return S.mirror end, action = X.toggleMirror },
      { text = "Duplicate", key = "Shift+D", action = opDuplicate },
      { text = "Merge at Center", key = "M", action = opMerge },
      { text = "Make Face", key = "F", action = opMakeFace },
      { text = "Flip Normals (inside out)", key = "N", action = opFlip },
      { text = "Separate to New Object", key = "P", action = opSeparate },
      { text = "Set Pivot to Selection", action = function() X.setPivot("selection") end },
      "-",
      { text = "Dissolve (keep the surface)", key = "Ctrl+X", action = X.opDissolve },
      { text = "Delete", key = "X", action = opDelete },
    }
  elseif name == "edge" then
    return {
      { text = "Bridge (two loops or two faces)", action = function() X.opBridge() end },
      { text = "Edge Slide", key = "G G", action = function() if X.editReady("Edge Slide") then X.startSlide() end end },
      { text = "Loop Cut", key = "Ctrl+R", action = X.armLoopCut },
      { text = "Bevel Edges", key = "Ctrl+B", action = function() X.opBevel() end },
      { text = "Dissolve (keep the surface)", key = "Ctrl+X", action = X.opDissolve },
      "-",
      { text = "Select Edge Loop", key = "Alt+click", action = function() X.selLoops() end },
      { text = "Select Edge Ring", key = "Ctrl+Alt+click", action = function() X.selLoops(true) end },
    }
  elseif name == "uvs" then
    return {
      { text = "Select All / None", key = "A", action = function() X.uvKey("a") end },
      { text = "Select Linked", key = "L", action = function() X.uvKey("l") end },
      "-",
      { text = "Rotate 90", key = "R", action = function() X.uvApply("rot") end },
      { text = "Flip Horizontal", key = "X", action = function() X.uvApply("flipx") end },
      { text = "Flip Vertical", key = "Y", action = function() X.uvApply("flipy") end },
      { text = "Scale x2", key = "=", action = function() X.uvApply("scale", 2) end },
      { text = "Scale x0.5", key = "-", action = function() X.uvApply("scale", 0.5) end },
      { text = "Nudge", key = "Arrows", action = function() say("Arrow keys move the selected faces by 1 px, with Shift by 8 px") end },
      "-",
      { text = "Reset to Pixel-Perfect", key = "U", action = X.uvReset },
      { text = "Snap Corners to Pixels", action = X.uvSnap },
      { text = "Unwrap New Faces", action = function() opUnwrap("smart") end },
      { text = "Unwrap Everything Again", action = function() opUnwrap("fresh") end },
      { text = "Pack Tight (smallest texture)", action = function() opUnwrap("tight") end },
      "-",
      { text = "Fit View", key = "Home", action = X.uvFit },
    }
  elseif name == "uvstyle" then
    return {
      { text = "Style: Strips (smooth parts joined)", check = function() return (prefs.uvStyle or "strips") == "strips" end,
        action = function() prefs.uvStyle = "strips"; say("New unwraps join smooth surfaces into strips (use Unwrap Everything Again to redo)") end },
      { text = "Style: Islands (boxes unfold to crosses)", check = function() return prefs.uvStyle == "islands" end,
        action = function() prefs.uvStyle = "islands"; say("New unwraps unfold whole shapes (use Unwrap Everything Again to redo)") end },
      { text = "Style: Separate Faces (most compact)", check = function() return prefs.uvStyle == "faces" end,
        action = function() prefs.uvStyle = "faces"; say("New unwraps keep every face apart (use Unwrap Everything Again to redo)") end },
    }
  elseif name == "uvpadding" then
    return {
      { text = "Padding: none (most compact)", check = function() return S.gap == 0 end,
        action = function() S.gap = 0; prefs.uvGap = 0; say("No space between pieces (Pack Tight to apply to old pieces)") end },
      { text = "Padding: 1 px", check = function() return S.gap == 1 end,
        action = function() S.gap = 1; prefs.uvGap = 1; say("1 px between pieces") end },
    }
  elseif name == "uv" then
    return {
      { text = "Unwrap New Faces", key = "U", action = function() opUnwrap("smart") end },
      { text = "Unwrap Everything Again", action = function() opUnwrap("fresh") end },
      { text = "Repack All", action = function() opUnwrap("all") end },
      { text = "Pack Tight (smallest texture)", action = function() opUnwrap("tight") end },
      "-",
      { text = "Fill Empty Faces", action = X.opFillEmpty },
      { text = "Base Color...", action = X.baseColorDialog },
      "-",
      { text = "Unwrap Style", sub = "uvstyle" },
      { text = "Padding: " .. S.gap .. " px", sub = "uvpadding" },
      { text = "Rotate pieces to fit", check = function() return prefs.uvRotate ~= false end,
        action = function() prefs.uvRotate = (prefs.uvRotate == false); say(prefs.uvRotate ~= false and "Pieces may turn 90 degrees when that packs tighter" or "Pieces stay upright") end },
      "-",
      { text = "Keep pixels square when resizing", check = function() return prefs.uvRefit ~= false end,
        action = function() prefs.uvRefit = (prefs.uvRefit == false); say(prefs.uvRefit ~= false and "Resized faces get more or fewer pixels, the painting stays put" or "Resized faces stretch their pixels (U fits them again)") end },
      { text = "Stack identical faces", check = function() return prefs.uvStack == true end,
        action = function() prefs.uvStack = not prefs.uvStack; say(prefs.uvStack and "Equal faces of a new shape share pixels: paint one, all change" or "Every face gets its own pixels") end },
      { text = "Grow texture when full", check = function() return prefs.autoGrow ~= false end,
        action = function() prefs.autoGrow = (prefs.autoGrow == false) end },
    }
  elseif name == "brush" then
    local items = { { text = "Tool", sub = "tools" } }
    for _, it in ipairs({ "-",
      { text = "Smaller Brush", key = "[", action = function() X.setBrushSize(S.brush - 1) end, keep = true },
      { text = "Bigger Brush", key = "]", action = function() X.setBrushSize(S.brush + 1) end, keep = true },
      { text = "Mirror X Painting", key = X.K.mirror, check = function() return S.mirror end, action = X.toggleMirror },
      { text = "Paint only selected faces", key = "M", check = function() return S.paintMask end, action = function() X.togglePaintMask() end },
      { text = "Pixel-perfect strokes (1 px pencil)", check = function() return S.pixelPerfect end,
        action = function() S.pixelPerfect = not S.pixelPerfect; prefs.pixelPerfect = S.pixelPerfect end },
      { text = "Filled rectangles and ellipses", check = function() return S.shapeFilled end,
        action = function() S.shapeFilled = not S.shapeFilled end },
      { text = "Paint on the pose (off = rest shape)", check = function() return prefs.paintPose ~= false end,
        action = function() prefs.paintPose = prefs.paintPose == false; sceneChanged() end },
      "-",
      { text = "Base Color...", action = X.baseColorDialog },
      { text = "Fill Empty Faces", action = X.opFillEmpty } }) do items[#items+1] = it end
    return items
  elseif name == "main" then
    return {
      { text = "New 3D Model...", action = function() Panel.newModelDialog() end },
      { text = "Use This Sprite as Texture...", action = convertSprite },
      "-",
      { text = "Import OBJ...", action = function() Panel.importOBJ() end },
      { text = "Export Model (GLB, glTF, OBJ, STL, PLY)...", action = exportOBJ },
      { text = "Snapshot View to New Sprite", action = snapshot },
      { text = "Render Sprites...", key = X.K.render, action = function() X.renderSprites() end },
      { text = "Scene: Background & Light...", action = X.sceneDialog },
      "-",
      { text = "Find a Command...", key = X.K.find, action = function() X.openFind() end },
      { text = "Split with texture", check = function() return (prefs.split or 0) > 0 end, action = toggleSplit },
      { text = "Panel Position...", action = X.positionDialog },
      { text = "Reset Panel Position", action = resetPosition },
      { text = "Keys and Help...", key = X.K.help, action = function() X.openHelp() end },
      { text = "First Steps", check = function() return prefs.stepsDone ~= true end,
        action = function() prefs.stepsDone = not prefs.stepsDone or nil; if not prefs.stepsDone then S.steps = {} end end },
      "-",
      { text = "Close Panel", action = function() Panel.close() end },
    }
  end
  return {}
end

-- a menu's own items plus what the feature modules added to it
local function menuItems(name)
  local items = X.menuItems0(name)
  for _, h in ipairs(X.menuHooks[name] or {}) do
    local add = type(h.items) == "function" and h.items() or h.items
    local at = #items + 1
    if h.after or h.before then
      local want = h.after or h.before
      for i, it in ipairs(items) do
        if it ~= "-" and it.text:sub(1, #want) == want then at = h.after and i + 1 or i; break end
      end
    end
    for i, it in ipairs(add or {}) do table.insert(items, at + i - 1, it) end
  end
  return items
end

local function openMenu(name, x, y)
  S.menu = { name = name, x = x, y = y, items = menuItems(name) }
  S.find, S.help = nil, nil
  S.tipShow, S.tipFor = false, nil
end

function X.openPivotMenu()
  openMenu("pivot", S.mouse and S.mouse.x or 60, S.mouse and min(S.mouse.y, S.ch - 100) or 60)
end

-- Ctrl+E: Blender's Edge menu, at the mouse
function X.edgeMenu()
  if not X.editReady("The Edge menu") then return end
  local m = S.mouse
  openMenu("edge", m and max(0, m.x - 40) or 60, m and max(HEADER_H, m.y - 8) or 60)
end

-------------------------------------------------------------------------------
-- drawing the UI
-------------------------------------------------------------------------------
local function textW(gc, s)
  local ok, sz = pcall(function() return gc:measureText(s) end)
  if ok and sz and sz.width > 0 then return sz.width end
  return #s * 5
end

local function textH(gc)
  local ok, sz = pcall(function() return gc:measureText("Ag") end)
  if ok and sz and sz.height > 0 then return sz.height end
  return 8
end

local function wrapText(gc, text, width)
  local lines, line = {}, ""
  for word in text:gmatch("%S+") do
    local try = line == "" and word or (line .. " " .. word)
    if textW(gc, try) > width and line ~= "" then
      lines[#lines+1] = line
      line = word
    else
      line = try
    end
  end
  if line ~= "" then lines[#lines+1] = line end
  return lines
end

local function hit(x, y, w, h, action, opts)
  S.hits[#S.hits+1] = { x = x, y = y, w = w, h = h, action = action,
    tip = opts and opts.tip, id = opts and opts.id, dbl = opts and opts.dbl, menu = opts and opts.menu, ctx = opts and opts.ctx, alt = opts and opts.alt }
end

local function isHover(x, y, w, h)
  local m = S.mouse
  return m and not S.menu and not S.find and not S.help and m.x >= x and m.y >= y and m.x < x + w and m.y < y + h
end

-- o: label | icon, active, style ("btn" | "set" | "tool" | "flat"), tip, w
local function button(gc, x, y, w, h, o)
  local hov = isHover(x, y, w, h)
  local style = o.style or "btn"
  local id
  if style == "tool" then
    id = o.active and "toolbutton_pushed" or (hov and "toolbutton_hot" or "toolbutton_normal")
  elseif style == "set" then
    id = o.active and "buttonset_item_pushed" or (hov and "buttonset_item_hot" or "buttonset_item_normal")
  elseif style == "flat" then
    id = (hov or o.active) and "buttonset_item_hot" or nil
  else
    id = o.active and "button_selected" or (hov and "button_hot" or "button_normal")
  end
  if id then part(gc, id, x, y, w, h, o.active and T.selected or T.face) end
  local col = (o.active and style == "btn") and T.btnSelText or T.btnText
  -- pushed buttons draw their content one pixel lower, like Aseprite's
  local dy = (o.active and (style == "tool" or style == "set")) and 1 or 0
  local ti = o.icon and THEME_ICONS[o.icon]
  if ti and themeImage(gc, ti[1], x + (w - ti[2]) // 2, y + (h - ti[3]) // 2 + dy) then
    -- drawn with Aseprite's own icon
  elseif o.icon then
    local iw, ih = iconSize(o.icon)
    drawIcon(gc, o.icon, x + (w - iw) // 2, y + (h - ih) // 2 + dy, col)
  elseif o.label then
    gc.color = col
    gc:fillText(o.label, x + (w - textW(gc, o.label)) // 2, y + (h - textH(gc)) // 2 + dy)
  end
  if o.action then hit(x, y, w, h, o.action, o) end
  return x + w
end

local EDIT_TOOLS = { "select", "move", "rotate", "scale", "extrude", "inset", "loopcut" }
local OBJECT_TOOLS = { "select", "move", "rotate", "scale" }
local PAINT_TOOLS = { "draw", "erase", "fill", "pick", "line", "rect", "ellipse", "blur", "spray" }

-- def: { id, icon = rows of "#.", tip = { name, key, text }, hint = status text,
-- down(ev, lx, ly) -> true to get move(ev, lx, ly) / up(ev, lx, ly) / cancel(),
-- use() instead of becoming the current tool, noPick = Alt is the tool's own,
-- key(k, shift, ctrl) -> true: keys during a drag, dbl(ev, lx, ly): double click,
-- theme = Aseprite's icon to use }. after: a tool's id, "" = first
function X.addTool(mode, def, after)
  local list = mode == "edit" and EDIT_TOOLS or mode == "object" and OBJECT_TOOLS or PAINT_TOOLS
  local at = after == "" and 1 or #list + 1
  for i, id in ipairs(list) do if id == after then at = i + 1 end end
  table.insert(list, at, def.id)
  if type(def.icon) == "table" then ICONS[def.id] = def.icon end
  if def.theme then THEME_ICONS[def.id] = { def.theme, 16, 16 } end
  TIPS[def.id] = def.tip
  X.HINTS[mode][def.id] = def.hint
  X.toolDefs[mode .. ":" .. def.id] = def
end

-- Tools that share one shelf button (in place of the first one's): it shows the
-- last one used; a click on the active button or a right click lists them all.
X.toolGroups = {}
function X.addToolGroup(name, ids)
  local g = { menu = "tools_" .. name, ids = ids, last = ids[1] }
  X.toolGroups[#X.toolGroups+1] = g
  X.menuAdd(g.menu, function()
    local out = {}
    for _, it in ipairs(X.toolItems("paint")) do
      for _, id in ipairs(ids) do if it.id == id then out[#out+1] = it end end
    end
    return out
  end)
end

function X.toolGroup(id)
  for _, g in ipairs(X.toolGroups) do
    for _, i in ipairs(g.ids) do if i == id then return g end end
  end
end

function X.shelfTools(list, cur)
  local out, seen = {}, {}
  for _, id in ipairs(list) do
    local g = X.toolGroup(id)
    if g and id == cur then g.last = id end
    if not g then out[#out+1] = id
    elseif not seen[g] then seen[g] = true; out[#out+1] = g end
  end
  for i, g in ipairs(out) do if type(g) == "table" then out[i] = g.last end end
  return out
end

local function currentTool()
  if S.mode == "paint" then return S.paintTool end
  if S.mode == "object" then return S.objectTool end
  return S.editTool
end

local function setTool(id)
  if S.mode == "paint" then S.paintTool = id
  elseif S.mode == "object" then S.objectTool = id
  else S.editTool = id end
end

local function drawShelf(gc)
  local y0 = HEADER_H
  gc.color = T.workspace
  gc:fillRect(Rectangle(0, y0, TOOL_W, S.ch - HEADER_H - STATUS_H))
  if S.mode == "uvedit" or not S.mesh then return end
  local tools = S.mode == "edit" and EDIT_TOOLS or (S.mode == "object" and OBJECT_TOOLS or PAINT_TOOLS)
  local y = y0 + 2
  local bw, bh = TOOL_W - 2, 22
  local cur = currentTool()
  if S.mode == "paint" then tools = X.shelfTools(tools, cur) end
  -- a short panel: smaller buttons, then a "more" button for the rest
  local room = S.ch - HEADER_H - STATUS_H - 4
  local n = #tools
  if n * bh > room then bh = max(17, floor(room / n)) end
  if n * bh > room then n = max(0, floor(room / bh) - 1) end
  for i = 1, n do
    local id = tools[i]
    local g = S.mode == "paint" and X.toolGroup(id)
    local my = y
    local function variants() openMenu(g.menu, TOOL_W, my); S.menu.float = true end
    button(gc, 1, y, bw, bh, { icon = id, style = "tool", active = cur == id or (id == "loopcut" and S.loopCut),
      tip = TIPS[id], action = function() if g and cur == id then variants() else X.useTool(id) end end, alt = g and variants })
    if g then   -- a corner mark: there is more behind this button
      gc.color = T.btnText
      for k = 0, 2 do gc:fillRect(Rectangle(bw - 3 - k, y + bh - 6 + k, k + 1, 1)) end
    end
    y = y + bh
  end
  if n < #tools then
    local my = y
    button(gc, 1, y, bw, bh, { icon = "right", style = "tool", tip = { "More tools" }, menu = "tools",
      action = function() openMenu("tools", TOOL_W, my); S.menu.float = true end })
  end
end

local function drawHeader(gc)
  -- looks like Aseprite's menu bar
  gc.color = T.menuFace
  gc:fillRect(Rectangle(0, 0, S.cw, HEADER_H))
  local y, h = 2, BTN_H
  local x = 2
  -- mode buttons (Aseprite button set)
  if not S.mesh then
    gc.color = T.menuText
    gc:fillText("Brushmesh", x + 6, (HEADER_H - textH(gc)) // 2)
  end
  for _, md in ipairs(S.mesh and X.MODES or {}) do
    local mode = md[1]
    local w = textW(gc, md[2]) + 12
    x = button(gc, x, y, w, h, { label = md[2], style = "set", active = S.mode == mode, tip = TIPS[mode],
      action = function() setMode(mode) end })
  end
  x = x + 6
  -- (a very narrow panel leaves them to the Select menu)
  if S.mesh and S.mode == "edit" and S.cw - x > 63 + 16 + 46 then
    for _, sm in ipairs({ { "vert", "vert", "vert" }, { "edge", "edge", "edgeMode" }, { "face", "face", "faceMode" } }) do
      local mode = sm[1]
      x = button(gc, x, y, 19, h, { icon = sm[2], style = "set", active = S.sel.mode == mode, tip = TIPS[sm[3]],
        action = function() setSelMode(mode) end })
    end
    x = x + 6
  end

  local menus = S.mesh and X.MENUS[S.mode] or {}
  local need = 0
  for _, name in ipairs(menus) do need = need + textW(gc, name) + 10 end

  -- right side, from the right edge leftwards
  local rx = S.cw - 2
  local function rbutton(w, o)
    rx = rx - w
    button(gc, rx, y, w, h, o)
  end
  rbutton(20, { icon = "close", tip = TIPS.close, action = function() Panel.close() end })
  rx = rx - 2
  rbutton(20, { icon = "burger", tip = TIPS.main, active = S.menu and S.menu.name == "main", menu = "main",
    action = function() openMenu("main", S.cw, HEADER_H) end })
  rx = rx - 2
  if rx - 22 - x > 16 then
    rbutton(20, { icon = "find", tip = TIPS.find, active = S.find ~= nil, action = function() X.openFind() end })
    rx = rx - 2
  end
  local brushLabel = "Size " .. (X.sizeNow and X.sizeNow() or S.brush)
  local brushW = (S.mesh and S.mode == "paint") and textW(gc, brushLabel) + 10 + 32 + 22 + 6 or 0
  if rx - x - brushW < 16 then brushW = 0 end
  for _, b in ipairs(S.mesh and X.headButtons[S.mode] or {}) do
    local w = textW(gc, b.label) + 12
    if rx - w - x - need - brushW > 6 then rbutton(w, b); rx = rx - 4 end
  end
  -- buttons that are also in the menus give way first
  local wSplit = textW(gc, "Split") + 12
  local wShade, wXray = textW(gc, "Shade") + 12, textW(gc, "X-Ray") + 12
  if rx - wSplit - x - need - brushW > 6 then
    rbutton(wSplit, { label = "Split", active = (prefs.split or 0) > 0, tip = TIPS.split, action = toggleSplit })
    rx = rx - 4
  end
  if S.mesh and S.mode ~= "uvedit" and rx - wShade - wXray - x - need - brushW > 6 then
    rbutton(wShade, { label = "Shade", style = "set", active = S.shading, tip = TIPS.viewshade,
      action = function() S.shading, S.shadeOff = not S.shading, nil; sceneChanged() end })
    rbutton(wXray, { label = "X-Ray", style = "set", active = S.xray, tip = TIPS.xray,
      action = function() S.xray = not S.xray; sceneChanged() end })
  end

  if brushW > 0 then
    rx = rx - 6
    rbutton(16, { label = "+", tip = TIPS.brushPlus, action = function() X.setBrushSize(S.brush + 1) end })
    local w = textW(gc, brushLabel) + 10
    rx = rx - w
    gc.color = T.btnText
    gc:fillText(brushLabel, rx + 5, y + (h - textH(gc)) // 2)
    rbutton(16, { label = "-", tip = TIPS.brushMinus, action = function() X.setBrushSize(S.brush - 1) end })
    rx = rx - 22
    local fg = app.fgColor
    part(gc, "sunken_normal", rx, y, 20, h, T.border)
    gc.color = Color { r = fg.red, g = fg.green, b = fg.blue }
    gc:fillRect(Rectangle(rx + 3, y + 3, 14, h - 6))
    hit(rx, y, 20, h, function() end, { tip = TIPS.fg })
  end

  -- menus; the ones that do not fit go into one ">" menu
  local function title(name, w, id, icon)
    local mx = x
    local open = S.menu and S.menu.name == id
    local hot = open or isHover(x, 0, w, HEADER_H)
    if hot then
      gc.color = open and T.menuHlFace or T.menuHotFace
      gc:fillRect(Rectangle(x, 1, w, HEADER_H - 2))
    end
    local tc = open and T.menuHlText or (hot and T.menuHotText or T.menuText)
    gc.color = tc
    if icon then drawIcon(gc, icon, x + (w - 3) // 2, (HEADER_H - 5) // 2, tc)
    else gc:fillText(name, x + 5, (HEADER_H - textH(gc)) // 2) end
    hit(x, 0, w, HEADER_H, function() openMenu(id, mx, HEADER_H) end, { tip = icon and { "More menus" } or TIPS.menus, menu = id })
    x = x + w
  end
  local room = rx - x - 2
  local hidden = {}
  for i, name in ipairs(menus) do
    local w = textW(gc, name) + 10
    local rest = (i < #menus) and 14 or 0
    if #hidden > 0 or (need > room and w + rest > room) then hidden[#hidden+1] = name
    else title(name, w, name:lower()); room, need = room - w, need - w end
  end
  S.hiddenMenus = hidden
  if #hidden > 0 then title("", 14, "more", "right") end
end

X.HINTS = {
  object = {
    select = "Click selects, drag = box | Right click = menu | G R S move, rotate, scale | Tab = edit the shape | Shift+A adds a cube | " .. X.K.find .. " find",
    move = "Drag moves the selection | X Y Z lock an axis | Ctrl = no snap | Right drag orbits",
    rotate = "Drag rotates the selection | X Y Z choose the axis | Ctrl = no snap | Right drag orbits",
    scale = "Drag scales the selection | X Y Z = one axis | Right drag orbits",
  },
  edit = {
    select = "1 2 3 points, edges, faces | Click, Alt+click = loop | Right click = menu | G R S E | Tab = back to objects | " .. X.K.find .. " find",
    move = "Drag moves what is selected | X Y Z lock an axis | Ctrl = no snap | Right drag orbits",
    rotate = "Drag rotates what is selected | X Y Z choose the axis | Right drag orbits",
    scale = "Drag scales what is selected | X Y Z = one axis | Right drag orbits",
    extrude = "Drag pulls the selected faces or edges out | Ctrl = no snap | Right drag orbits",
  },
  paint = {
    draw = "Drag paints with Aseprite's brush and color | Shift+click = line | Alt+click takes a color | [ ] size | Right drag orbits",
    erase = "Drag makes pixels transparent | [ ] size | Right drag orbits",
    fill = "Click fills the area | Shift+click = the whole face | Alt+click takes a color",
    pick = "Click takes the color under the mouse | B = back to drawing",
    line = "Drag a line, also around the edges | Shift = straight | [ ] size",
    rect = "Drag a rectangle, also around the edges | Shift = square | [ ] size",
    ellipse = "Drag an ellipse, also around the edges | Shift = circle | [ ] size",
    blur = "Drag softens the pixels | [ ] size",
    spray = "Drag sprinkles pixels | [ ] size",
  },
}

local function statusHint()
  if S.page and not S.hoverTip then return S.page.hint or "" end
  if S.help then return "Wheel or arrows scroll | Esc closes" end
  if S.find then
    local e = S.find.list[S.find.sel]
    return (e and e.c.tip and (e.c.tip .. " | ") or "") .. "Enter runs | Up / Down choose | Esc closes"
  end
  if S.menu then
    local m = S.menu
    while m.child and m.child.sel do m = m.child end
    local it = m.sel and m.items[m.sel]
    if it and it ~= "-" then return it.tip or X.byPrefix(X.MENU_TIPS, it.text) or it.text end
    return "Type to find any command"
  end
  if S.modal then
    if S.modal.kind == "inset" then return "Type a number or move the mouse | click OK | RMB/Esc cancel | Ctrl no snap" end
    return "X/Y/Z axis (twice = normal) | Shift+X/Y/Z plane | type a number | " .. (S.modal.kind == "grab" and "V to a vertex | " or "")
      .. "click OK | RMB/Esc cancel | Ctrl no snap"
  end
  if S.slide and S.slide.rig then return "Move the mouse or type pixels | click places | RMB/Esc cancel | Ctrl = free" end
  if S.slide then return (S.modalInfo or "Slide") .. "   move the mouse | click places | Esc = middle | Ctrl = free" end
  if S.loopCut then return "Loop cut: point at an edge, click cuts | Wheel = number of cuts (" .. S.loopCut.cuts .. ") | Esc cancels" end
  if S.hoverTip then
    local t = S.hoverTip
    return t[1] .. (t[2] and ("  (" .. t[2] .. ")") or "")
  end
  if not S.mesh then return app.sprite and "This tab has no 3D model yet" or "Start with one of the buttons above" end
  if S.mode == "uvedit" then
    return S.modalInfo or "Click selects, L = connected | Drag moves | R rotate | X Y flip | = - scale | Wheel zooms, right drag moves the view"
  end
  local h = X.HINTS[S.mode] or {}
  local id = currentTool()
  -- after another tab was in front the keyboard is Aseprite's, and a script
  -- cannot take it back: say how
  if S.noKeys then return "Click the view for its keys to work (right click paints nothing) | " .. (h[id] or "") end
  return h[id] or (TIPS[id] and TIPS[id][1] .. " | Right drag orbits") or "Right drag orbits"
end

local function drawStatus(gc)
  local y = S.ch - STATUS_H
  gc.color = T.statusFace
  gc:fillRect(Rectangle(0, y, S.cw, STATUS_H))
  local ty = y + (STATUS_H - textH(gc)) // 2
  -- right: model info, shorter when there is no room
  local right = ""
  if S.mesh then
    local o = activeObj()
    local size = S.tex and (S.tex.w .. "x" .. S.tex.h) or ""
    local name = o and (X.activeName(o) .. " | ") or ""
    local function n(label, total, sel) return label .. " " .. (sel and sel .. "/" or "") .. total end
    local ed = S.mode == "edit" and S.sel.mode
    local info = "Objects " .. #S.mesh.objects
      .. " | " .. n("Verts", #S.mesh.verts, ed == "vert" and count(S.sel.verts))
      .. " | " .. n("Faces", #S.mesh.faces, ed == "face" and count(S.sel.faces))
    if ed == "edge" then info = info .. " | Edges selected " .. count(S.sel.edges) end
    for _, c in ipairs({ name .. info .. " | " .. size, name .. n("Faces", #S.mesh.faces) .. " | " .. size, size, "" }) do
      right = c
      if textW(gc, c) < S.cw * 0.42 then break end
    end
  end
  local rw = right ~= "" and textW(gc, right) + 8 or 0
  local room = S.cw - rw - 12
  -- left: the hint, cut at a " | " when it is too long
  local hint = statusHint()
  while textW(gc, hint) > room do
    local short = hint:match("^(.*) | .-$")
    if not short then hint = X.fit(gc, hint, room); break end
    hint = short
  end
  gc.color = T.statusText
  gc:fillText(hint, 6, ty)
  gc:fillText(right, S.cw - rw, ty)
  -- messages: beside the hint, or in a box above the bar; they fade out
  local age = S.msgAt and os.time() - S.msgAt or 0
  if S.msg and age <= (S.msgError and 30 or 10) then
    local w = textW(gc, S.msg) + 10
    local x0 = 6 + textW(gc, hint) + 8
    if x0 + w <= S.cw - rw - 6 then
      local mx = S.cw - rw - w - 8
      part(gc, "sunken_normal", mx, y + 1, w, STATUS_H - 2, T.face)
      gc.color = S.msgError and T.error or T.text
      gc:fillText(S.msg, mx + 5, ty)
    elseif not S.menu and not S.find and not S.help then
      local lines = wrapText(gc, S.msg, min(340, S.cw - TOOL_W - 24))
      local lh = textH(gc) + 3
      w = 0
      for _, l in ipairs(lines) do w = max(w, textW(gc, l)) end
      w = w + 14
      local h = #lines * lh + 7
      local bx, by = max(TOOL_W + 4, (S.cw - w) // 2), y - (S.stripH or 0) - h - 4
      -- beside the box in the bottom left corner, above it when there is no room
      if S.cornerBox and bx < S.cornerBox.r + 6 then
        if S.cornerBox.r + 6 + w <= S.cw - 4 then bx = S.cornerBox.r + 6 else by = S.cornerBox.y - h - 4 end
      end
      part(gc, "tooltip", bx, by, w, h, T.tipFace)
      gc.color = S.msgError and T.error or T.tipText
      for i, l in ipairs(lines) do gc:fillText(l, bx + 7, by + 5 + (i - 1) * lh) end
    end
  end
end

-- navigation gizmo (Blender's axis ball): click an axis to look along it
local GIZMO_VIEWS = {
  { axis = { 1, 0, 0 }, label = "X", col = "x", yaw = 90, pitch = 0 },
  { axis = { -1, 0, 0 }, label = "", col = "x", yaw = -90, pitch = 0 },
  { axis = { 0, 1, 0 }, label = "Y", col = "y", yaw = 0, pitch = 89.9 },
  { axis = { 0, -1, 0 }, label = "", col = "y", yaw = 0, pitch = -89.9 },
  { axis = { 0, 0, 1 }, label = "Z", col = "z", yaw = 0, pitch = 0 },
  { axis = { 0, 0, -1 }, label = "", col = "z", yaw = 180, pitch = 0 },
}

local function gizmoCenter()
  local vx, vy, vw = viewport()
  return vx + vw - GIZMO_R - 10, vy + GIZMO_R + 8
end

local function drawGizmo(gc)
  if not S.V then return end
  local cx, cy = gizmoCenter()
  if isHover(cx - GIZMO_R, cy - GIZMO_R, GIZMO_R * 2, GIZMO_R * 2) then
    gc.color = Color { r = 255, g = 255, b = 255, a = 30 }
    gc:beginPath(); gc:oval(Rectangle(cx - GIZMO_R, cy - GIZMO_R, GIZMO_R * 2, GIZMO_R * 2)); gc:fill()
  end
  local V = S.V
  local items = {}
  for _, g in ipairs(GIZMO_VIEWS) do
    local a = g.axis
    local sx = a[1]*V.r[1] + a[2]*V.r[2] + a[3]*V.r[3]
    local sy = -(a[1]*V.u[1] + a[2]*V.u[2] + a[3]*V.u[3])
    local depth = a[1]*V.f[1] + a[2]*V.f[2] + a[3]*V.f[3]
    items[#items+1] = { g = g, x = cx + sx * (GIZMO_R - 8), y = cy + sy * (GIZMO_R - 8), d = depth }
  end
  table.sort(items, function(a, b) return a.d > b.d end) -- far first
  for _, it in ipairs(items) do
    local g, col = it.g, T[it.g.col]
    if g.label ~= "" then
      gc.color = col
      gc.strokeWidth = 2
      gc:beginPath(); gc:moveTo(cx, cy); gc:lineTo(it.x, it.y); gc:stroke()
      gc.strokeWidth = 1
    end
    local r = g.label ~= "" and 7 or 5
    gc.color = col
    gc:beginPath(); gc:oval(Rectangle(floor(it.x - r), floor(it.y - r), r * 2, r * 2))
    if g.label ~= "" then gc:fill() else gc:stroke() end
    if g.label ~= "" then
      gc.color = Color { r = 0, g = 0, b = 0 }
      gc:fillText(g.label, floor(it.x - textW(gc, g.label) / 2), floor(it.y - textH(gc) / 2))
    end
    local gg = g
    hit(floor(it.x - r), floor(it.y - r), r * 2, r * 2, function()
      -- already looking along it: turn to the other side
      if abs(S.cam.pitch - math.rad(gg.pitch)) < 0.03 and abs(math.sin((S.cam.yaw - math.rad(gg.yaw)) / 2)) < 0.02 then
        if gg.pitch == 0 then setView(gg.yaw + 180, 0) else setView(0, -gg.pitch) end
      else setView(gg.yaw, gg.pitch) end
    end,
      { tip = TIPS.gizmo, id = "gizmo" })
  end
  -- two small buttons under the ball: persp/ortho and frame
  local by = cy + GIZMO_R + 4
  button(gc, cx - 21, by, 20, 16, { label = S.cam.ortho and "O" or "P", tip = TIPS.persp,
    action = X.togglePersp })
  button(gc, cx + 1, by, 20, 16, { label = "F", tip = TIPS.frame, action = function() frameModel(); sceneChanged() end })
end

-- object list (Blender's outliner), top right under the gizmo
function X.outW()
  local _, _, vw = viewport()
  return vw < 340 and 86 or OUT_W
end

local function outlinerRect()
  local vx, vy, vw, vh = viewport()
  local _, gy = gizmoCenter()
  local ow = X.outW()
  local x = vx + vw - ow - 6
  local y = S.mode == "uvedit" and vy + 6 or gy + GIZMO_R + 26
  local rows = S.mesh and #X.outRows() or 0
  local maxRows = max(0, floor((vy + vh - y - 8) / ROW_H))
  local shown = S.outlinerOpen and min(rows, maxRows) or 0
  return x, y, ow, shown * ROW_H, maxRows
end

-- a click in the object list. Texture Paint, UV and Edit Mode stay: only the
-- object they work on changes
function X.pickRow(oi)
  if S.mode ~= "object" then
    S.active = oi
    S.objSel = { [oi] = true }
    setMode(S.mode)
    return
  end
  local shift = S.lastShift
  if not shift then S.objSel = {} end
  if shift and S.objSel[oi] and S.active == oi then S.objSel[oi] = nil
  else S.objSel[oi] = true; S.active = oi end
  sceneChanged()
end

-- the object list looks like rows of Aseprite's timeline (each object is a layer)
local function drawOutliner(gc)
  if not S.mesh or not S.outlinerOpen or #S.mesh.objects == 0 then return end
  local x, y, w, h, maxRows = outlinerRect()
  if maxRows < 1 then return end
  local objs = S.mesh.objects
  local hid = hiddenSet()
  local tree = X.outRows()   -- objects, and the paint layers of the active one
  S.outScroll = max(0, min(S.outScroll or 0, #tree - maxRows))
  local first = S.outScroll + 1
  local bar = #tree > maxRows and 5 or 0
  gc.color = T.border
  gc:fillRect(Rectangle(x - 1, y - 1, w + 2, h + 2))
  local ry = y
  for row = first, min(#tree, first + maxRows - 1) do
    if tree[row].layer then X.drawLayerRow(gc, tree[row], x, ry, w - bar, ROW_H); ry = ry + ROW_H; goto nextRow end
    local oi, indent = tree[row][1], min(tree[row][2], 6) * 7
    local o = objs[oi]
    local active = oi == S.active
    local selected = S.objSel[oi] or active
    local hov = isHover(x, ry, w, ROW_H)
    local pid = selected and "timeline_active" or (hov and "timeline_hover" or "timeline_normal")
    part(gc, pid, x, ry, w - bar, ROW_H, selected and T.tlActive or (hov and T.tlHover or T.tlFace))
    local col = selected and T.tlActiveText or (hid[oi] and T.disabled or T.tlText)
    -- eye cell, like the timeline
    local eid = hid[oi] and "timeline_closed_eye_normal" or "timeline_open_eye_normal"
    if not themeImage(gc, eid, x + 2, ry + (ROW_H - 12) // 2) then
      drawIcon(gc, hid[oi] and "eyeoff" or "eye", x + 3, ry + 5, col)
    end
    local oiC = oi
    hit(x, ry, 16, ROW_H, function() toggleHidden(oiC) end,
      { tip = { hid[oi] and "Show" or "Hide", "H", "Same as the eye in Aseprite's timeline: the object's layer is shown or hidden." } })
    gc.color = col
    if indent > 0 then
      -- the elbow down to a child
      gc:fillRect(Rectangle(x + 13 + indent, ry + 2, 1, ROW_H // 2 - 1))
      gc:fillRect(Rectangle(x + 13 + indent, ry + ROW_H // 2, 4, 1))
    end
    local plus = X.outPlus(oi)
    gc:fillText(X.fit(gc, o.name, w - 22 - bar - indent - (plus and 13 or 0)), x + 18 + indent + (indent > 0 and 1 or 0), ry + (ROW_H - textH(gc)) // 2)
    hit(x + 16, ry, w - 16, ROW_H, function() X.pickRow(oiC) end, { tip = TIPS.outliner, dbl = function() opRename(oiC) end,
      ctx = function()
        if S.mode ~= "object" then setMode("object") end
        if not S.objSel[oiC] then S.objSel = { [oiC] = true } end
        S.active = oiC
        sceneChanged()
      end })
    if plus then X.drawOutPlus(gc, x, ry, w - bar, ROW_H, col) end
    ry = ry + ROW_H
    ::nextRow::
  end
  if bar > 0 then
    -- scroll bar: more objects than rows
    gc.color = T.tlFace
    gc:fillRect(Rectangle(x + w - bar, y, bar, h))
    local kh = max(6, floor(h * maxRows / #tree))
    gc.color = T.disabled
    gc:fillRect(Rectangle(x + w - bar + 1, y + floor((h - kh) * S.outScroll / max(1, #tree - maxRows)), bar - 2, kh))
  end
end

-------------------------------------------------------------------------------
-- menus: submenus, scrolling when the panel is short, keyboard, and what is
-- built from the same tables: command search, right-click menu, help sheet
-------------------------------------------------------------------------------
-- header menus of every mode; search and help read the menus through this list
X.MENUS = {
  object = { "View", "Select", "Add", "Object", "Animate", "Render" },
  edit = { "View", "Select", "Add", "Mesh", "UV", "Render" },
  paint = { "View", "Pixels", "Brush", "Render" },
  uvedit = { "UVs" },
}
X.MODES = { { "object", "Object" }, { "edit", "Edit" }, { "paint", "Paint" }, { "uvedit", "UV" } }

-- status bar text for menu items that are not clear from their name
X.MENU_TIPS = {
  ["Pixel size"] = "1 = sharpest, 4 = biggest pixels and fastest",
  ["Frame All"] = "Zooms so that the whole model fits",
  ["Frame Selected"] = "Zooms to what is selected and turns around it",
  ["Front"] = "Look along the axis from the front", ["Back"] = "Look at the model from behind",
  ["Right"] = "Look at the model from its right side", ["Left"] = "Look at the model from its left side",
  ["Top"] = "Look straight down", ["Bottom"] = "Look straight up",
  ["Opposite Side"] = "The same view from the other side",
  ["Perspective"] = "On: far things look smaller. Off: flat, like most game sprites",
  ["Zoom to Mouse"] = "The wheel zooms toward the mouse, not toward the middle",
  ["Flat Projection"] = "Front, side and top views are flat until you turn away",
  ["X-Ray"] = "See through the model and select what is behind",
  ["Floor grid"] = "Shows the floor; a square is 16 px",
  ["Object list"] = "The list of objects on the right",
  ["Snap"] = "Moves stop at whole steps. Hold Ctrl to do the opposite",
  ["Snap to"] = "Moves stop at multiples of this", ["Smaller Snap"] = "Finer steps", ["Bigger Snap"] = "Coarser steps",
  ["Show Reference"] = "Hides or shows the pictures without removing them",
  ["All / None"] = "Selects everything, or nothing when something is selected",
  ["Invert Selection"] = "Selects what is not selected",
  ["Children too"] = "Adds everything that hangs on the selected objects",
  ["Linked"] = "Everything connected to the selection",
  ["Grow"] = "One more ring of neighbours", ["Shrink"] = "Takes the outer ring off the selection",
  ["Edge Loop"] = "The whole line of edges the selected one belongs to", ["Edge Ring"] = "The edges opposite each other all around",
  ["Select Edge Loop"] = "The whole line of edges the selected one belongs to", ["Select Edge Ring"] = "The edges opposite each other all around",
  ["Vertex"] = "Select points", ["Edge"] = "Select edges", ["Face"] = "Select faces",
  ["Cube"] = "A new object with its own layer", ["Plane"] = "A flat square, for grass, signs and leaves",
  ["Cylinder"] = "For trunks, arms and barrels", ["Sphere"] = "A ball of flat faces", ["Cone"] = "For hats and trees",
  ["Pyramid"] = "Four sides and a tip", ["Torus"] = "A ring",
  ["Size: "] = "How big new shapes are",
  ["Import OBJ"] = "A model from Blender, Blockbench and others, with its texture",
  ["Move"] = "Follow the mouse, click to place. X Y Z = one axis, a number = exact",
  ["Rotate"] = "Turn around the center. X Y Z = the axis, a number = degrees",
  ["Scale"] = "Bigger or smaller. X Y Z = one axis, a number = times",
  ["Duplicate"] = "A copy with its own pixels, ready to be moved",
  ["Copy"] = "Takes the objects with their painting and animation", ["Paste"] = "Puts them into this model or another one",
  ["Set Parent"] = "The selected objects follow the one selected last: hand on arm, arm on body",
  ["Clear Parent"] = "The objects no longer follow another one",
  ["Set Pivot"] = "The point an object turns around, like a shoulder", ["Pivot to"] = "The point the object turns around",
  ["Array"] = "Copies in a row: stairs, fences, chains. The copies share their pixels",
  ["Solidify"] = "Makes a wall out of flat faces",
  ["Rename"] = "The layer gets the same name", ["Hide"] = "Same as the eye in the timeline", ["Unhide"] = "Shows every hidden object again",
  ["Delete"] = "Removes what is selected",
  ["Delete Keyframe"] = "Removes the key of the selected objects on this frame",
  ["Clear Animation"] = "Removes all keys of the selected objects",
  ["Copy Pose"] = "Takes how the selected objects stand on this frame", ["Paste Pose"] = "Makes them stand like that here",
  ["Paste Pose Mirrored"] = "Left and right are swapped: the other half of a walk",
  ["Walk Cycle"] = "Animate the first half, the second one becomes its mirror image",
  ["Reset Position"] = "Back to the shape as it was made, on this frame",
  ["Between keys: straight"] = "The same speed all the way", ["Between keys: smooth"] = "Starts and stops gently",
  ["Between keys: hold"] = "Jumps from pose to pose, like hand-made pixel animation",
  ["Repeat Animation"] = "A walk goes on without a jump",
  ["Play / Stop"] = "Plays the frames here in the 3D view", ["Previous Frame"] = "One frame back", ["Next Frame"] = "One frame on",
  ["New Frame"] = "Adds a frame to the timeline", ["New 3D Model"] = "A new sprite with a shape on it",
  ["Export Model"] = "For Blender, Godot, Unity or a 3D printer", ["Find a Command"] = "Type what you want to do",
  ["Panel Position"] = "Fit the panel to your Aseprite layout", ["Reset Panel"] = "Back to the usual place",
  ["Keys and Help"] = "Every key on one page", ["First Steps"] = "The little list of things to try", ["Close Panel"] = "The model stays in the sprite",
  ["Extrude"] = "Pulls faces or edges out into new geometry", ["Loop Cut"] = "Cuts a new line of edges all around",
  ["Inset"] = "A smaller face inside each selected one", ["Bevel Edges"] = "Cuts the edges off, or rounds them",
  ["More Edge"] = "Bridge, slide, dissolve and more", ["Subdivide"] = "Splits every selected face into four",
  ["Triangulate"] = "Splits faces into triangles", ["Connect Vertices"] = "A new edge between two points of a face",
  ["Bridge"] = "Joins two openings or two faces with a tunnel", ["Edge Slide"] = "Moves edges along their neighbours",
  ["Mirror X"] = "What you do on one side also happens on the other", ["Merge"] = "The selected points become one",
  ["Make Face"] = "Fills the hole between the selected points or edges", ["Separate to"] = "The selected faces become an object with its own layer",
  ["Set Pivot to"] = "The object turns around the selected part", ["Dissolve"] = "Removes points or edges but keeps the surface closed",
  ["Repack All"] = "Places all pieces anew, painted pixels move along",
  ["Style: Strips"] = "Smooth parts stay together: strokes run on over the edges", ["Style: Islands"] = "A box becomes a cross you could fold",
  ["Style: Separate"] = "Every face on its own: takes the least room",
  ["Padding"] = "Empty pixels between the pieces on the texture", ["Rotate pieces"] = "Pieces may lie on their side to save room",
  ["Keep pixels square"] = "Resized faces get more or fewer pixels instead of stretched ones",
  ["Stack identical"] = "Paint one and all of them change",
  ["Smaller Brush"] = "One pixel smaller", ["Bigger Brush"] = "One pixel bigger",
  ["Paint only"] = "The faces selected in Edit Mode take paint, the others are safe",
  ["Pixel-perfect"] = "No doubled corners in 1 px lines", ["Filled rect"] = "Off = only the outline",
  ["Paint on the pose"] = "Paint the model as it stands on this frame",
  ["Select All"] = "All faces of this object, or none", ["Select Linked"] = "The whole piece under the mouse",
  ["Rotate 90"] = "Turns the selected faces on the texture", ["Flip Hor"] = "Mirrors them left to right", ["Flip Ver"] = "Mirrors them top to bottom",
  ["Scale x2"] = "Twice as many pixels", ["Scale x0.5"] = "Half as many pixels", ["Nudge"] = "1 px, with Shift 8 px",
  ["Reset to Pixel"] = "One pixel of texture per pixel of size again", ["Snap Corners"] = "Corners go to whole pixels",
  ["Fit View"] = "Shows the whole texture",
  ["Shading"] = "Off = exact texture colors. How the light falls is set in Scene: Background & Light",
  ["Scene: Background"] = "Light direction, shadow lightness, shade steps and the background color of this model",
  ["Render Sprites"] = "4 / 8 directions or a turntable, with dithering, palette ramps and outlines, into a new sprite",
  ["Snapshot"] = "The view exactly as you see it, without the grid, as a new sprite",
  ["Pixel Size"] = "Bigger pixels draw faster and look closer to a small sprite",
  ["Reference Images"] = "A picture behind the model in front / side / top view, to model after a drawing",
  ["Use This Sprite"] = "The open sprite becomes the texture of a new model with a cube in it",
  ["Split"] = "Leaves room on the left for Aseprite's own canvas (the flat texture)",
  ["Isometric"] = "45 degrees, 2:1 pixel lines, flat projection",
  ["Orbit Around"] = "Off = turn around the middle of the view",
  ["Trackpad"] = "Two fingers orbit, Shift + two fingers move, pinch zooms",
  ["Edges while"] = "Shows the model's edges in Texture Paint",
  ["Base Color"] = "The color new and empty faces are filled with",
  ["Fill Empty"] = "Fills only transparent pixels of the faces, your painting stays",
  ["Join"] = "The selected objects become part of the active one",
  ["Separate Loose"] = "Every unconnected piece becomes its own object",
  ["Flip Normals"] = "Turns faces inside out: use it when a face is only visible from behind",
  ["Unwrap Everything"] = "Lays all faces out again; painted pixels move along",
  ["Pack Tight"] = "Moves the pieces together and shrinks the texture as far as possible",
  ["Unwrap New"] = "Gives new faces their own place on the texture, the others stay",
  ["Grow texture"] = "The canvas gets bigger by itself when new faces do not fit",
  ["Symmetrize"] = "The left half becomes a mirror copy of the right half",
  ["Auto Keying"] = "Every move, turn or scale makes a keyframe on the current frame",
  ["Smooth start"] = "Off = constant speed between keys",
  ["Onion skin"] = "Outlines of the frame before (red) and after (green)",
  ["Insert Keyframe"] = "Remembers where the selected objects are on this frame",
  ["Lathe"] = "Draw half an outline, it is spun into a round shape",
}

-- words people look for that are not in the item's name
X.FIND_WORDS = {
  ["Render Sprites"] = "dithering outline palette colors ramp spritesheet directions turntable export frames png gif isometric game spin antialias",
  ["Repeat Animation"] = "loop cycle",
  ["Scene: Background"] = "light sun lighting shadow color ambient shade steps settings toon",
  ["Shading"] = "light lighting shadow flat colors",
  ["Export Model"] = "save blender godot unity 3d print file",
  ["Import OBJ"] = "load open blender file",
  ["Snapshot"] = "screenshot picture export png",
  ["Pixel Size"] = "resolution quality speed faster slow",
  ["Perspective"] = "orthographic flat camera",
  ["Isometric"] = "camera game view",
  ["Reference Images"] = "background picture blueprint photo",
  ["Reference: "] = "background picture blueprint photo",
  ["Unwrap"] = "uv texture layout",
  ["Pack Tight"] = "uv texture smaller space",
  ["Base Color"] = "fill paint material",
  ["Bevel"] = "round corners chamfer",
  ["Loop Cut"] = "split edge ring add edges",
  ["Merge"] = "weld join vertices",
  ["Make Face"] = "fill hole connect",
  ["Flip Normals"] = "inside out invisible face",
  ["Separate"] = "split detach part",
  ["Mirror X"] = "symmetry both sides",
  ["Symmetrize"] = "mirror symmetry",
  ["Insert Keyframe"] = "animation pose record",
  ["Play"] = "animation preview stop",
  ["Onion"] = "ghost frames animation",
  ["Snap"] = "grid step pixels",
  ["Grow texture"] = "canvas size resize automatic",
  ["Panel Position"] = "size resize window layout margins",
  ["Trackpad"] = "macbook touchpad gestures navigation",
  ["Keys and Help"] = "shortcuts keyboard manual cheat sheet",
  ["Lathe"] = "vase bottle spin profile round",
  ["Object list"] = "outliner layers",
}

function X.byPrefix(t, text)
  local best, bl
  for k, v in pairs(t) do
    if text:sub(1, #k) == k and (not bl or #k > bl) then best, bl = v, #k end
  end
  return best
end

-- text cut to a width
function X.fit(gc, s, w)
  if textW(gc, s) <= w then return s end
  while #s > 1 and textW(gc, s .. "..") > w do s = s:sub(1, -2) end
  return s .. ".."
end

-- the items of a menu whose text starts with the given words, in that order
function X.pick(name, texts, out)
  out = out or {}
  local items = menuItems(name)
  for _, t in ipairs(texts) do
    if t == "-" then
      if #out > 0 and out[#out] ~= "-" then out[#out+1] = "-" end
    else
      for _, it in ipairs(items) do
        if it ~= "-" and it.text:sub(1, #t) == t then out[#out+1] = it; break end
      end
    end
  end
  return out
end

function X.toolItems(mode)
  mode = mode or S.mode
  local items = {}
  local list = mode == "edit" and EDIT_TOOLS or mode == "object" and OBJECT_TOOLS or mode == "paint" and PAINT_TOOLS or {}
  for _, id in ipairs(list) do
    local tid = id
    items[#items+1] = { id = id, text = TIPS[id] and TIPS[id][1] or id, key = TIPS[id] and TIPS[id][2],
      tip = TIPS[id] and TIPS[id][3], check = function() return currentTool() == tid end,
      action = function() X.useTool(tid) end }
  end
  return items
end

function X.useTool(id)
  if id == "loopcut" then X.armLoopCut()
  elseif id == "inset" then X.opInset()
  elseif X.toolDefs[S.mode .. ":" .. id] and X.toolDefs[S.mode .. ":" .. id].use then X.toolDefs[S.mode .. ":" .. id].use()
  else setTool(id) end
end

function X.overflowItems()
  local items = {}
  for _, name in ipairs(S.hiddenMenus or {}) do items[#items+1] = { text = name, sub = name:lower() } end
  return items
end

function X.invertObjects()
  if not needModel() then return end
  if #S.mesh.objects == 0 then X.needSel(); return end
  local hid, sel = hiddenSet(), {}
  for oi in ipairs(S.mesh.objects) do if not S.objSel[oi] and not hid[oi] then sel[oi] = true end end
  S.objSel = sel
  S.active = next(sel) or S.active
  sceneChanged()
end

function X.isoView()
  S.cam.yaw, S.cam.pitch, S.cam.ortho = math.rad(45), math.rad(30), true
  S.autoPersp = nil
  sceneChanged()
end

-- right-click menu: what fits the mode and the selection
function X.contextItems()
  local items
  if S.mode == "object" then
    if next(S.objSel) then
      items = X.pick("object", { "Move", "Rotate", "Scale", "-", "Duplicate", "Copy", "Paste" })
      if count(S.objSel) > 1 then X.pick("object", { "Join" }, items) end
      X.pick("object", { "Mirror", "Set Pivot", "Rename", "Hide", "Delete", "-" }, items)
      X.pick("animate", { "Insert Keyframe" }, items)
      X.pick("view", { "Frame Selected" }, items)
      items[#items+1] = "-"
      items[#items+1] = { text = "Edit Its Shape", key = "Tab", action = function() setMode("edit") end }
      items[#items+1] = { text = "Paint It", key = "Ctrl+Tab", action = function() setMode("paint") end }
    else
      items = { { text = "Add", sub = "add" } }
      X.pick("object", { "Paste", "Unhide All" }, items)
      X.pick("select", { "All / None" }, items)
      items[#items+1] = "-"
      X.pick("view", { "Frame All", "Look From" }, items)
      X.pick("render", { "Render Sprites", "Scene" }, items)
    end
  elseif S.mode == "edit" then
    local m = S.sel.mode
    items = X.pick("mesh", { "Move", "Rotate", "Scale", "-" })
    if m == "face" then X.pick("mesh", { "Extrude", "Inset", "Subdivide", "Triangulate", "Duplicate", "Separate", "Flip Normals", "Solidify", "Array" }, items); X.pick("edge", { "Bridge" }, items)
    elseif m == "edge" then X.pick("mesh", { "Extrude", "Bevel", "Loop Cut" }, items); X.pick("edge", { "Edge Slide", "Bridge" }, items); X.pick("mesh", { "Make Face" }, items)
    else X.pick("mesh", { "Extrude", "Merge", "Connect", "Make Face", "Bevel", "Loop Cut" }, items) end
    X.pick("mesh", { "Dissolve", "Delete", "-", "Mirror", "Set Pivot", "-" }, items)
    X.pick("select", { "All / None", "Linked" }, items)
    X.pick("view", { "Frame Selected" }, items)
    items[#items+1] = "-"
    items[#items+1] = { text = "All Mesh Commands", sub = "mesh" }
    items[#items+1] = { text = "UV", sub = "uv" }
  elseif S.mode == "paint" then
    items = { { text = "Tool", sub = "tools" } }
    X.pick("brush", { "Smaller Brush", "Bigger Brush", "Mirror X", "-", "Base Color", "Fill Empty" }, items)
    items[#items+1] = "-"
    X.pick("view", { "Edges while", "X-Ray", "Shading", "Frame All" }, items)
    items[#items+1] = "-"
    items[#items+1] = { text = "Object Mode", action = function() setMode("object") end }
  else
    items = menuItems("uvs")
  end
  return items
end

function X.menuLayout(gc, m)
  local w = 110
  for _, it in ipairs(m.items) do
    if it ~= "-" then w = max(w, textW(gc, it.text) + (it.key and textW(gc, it.key) + 14 or 0) + 30) end
  end
  w = min(w, S.cw - 4)
  local h = 0
  for _, it in ipairs(m.items) do h = h + (it == "-" and 7 or 16) end
  local x, y = m.x, m.y
  local bottom = S.ch - 2
  if m.parent then
    local p = m.parent.rect
    local it = m.parent.items[m.idx]
    y = ((it and it ~= "-" and it._y) or p.y) - 3
    x = p.x + p.w - 3
    if x + w > S.cw - 2 then x = p.x - w + 3 end
    if x < 2 then x = max(2, min(p.x + 24, S.cw - w - 2)); y = y + 18 end
  else
    x = max(2, min(x, S.cw - w - 2))
  end
  local full = h + 6
  if y + full > bottom then
    -- a header menu keeps its place under the header; others move up
    y = max((m.parent or m.float) and 2 or y, bottom - full)
  end
  local vis = min(full, bottom - y)
  m.scrolls = vis < full
  m.maxScroll = m.scrolls and (h - (vis - 6 - 18)) or 0
  m.scroll = max(0, min(m.scroll or 0, m.maxScroll))
  m.rect = { x = x, y = y, w = w, h = vis }
end

function X.menuDraw(gc, m)
  X.menuLayout(gc, m)
  local r = m.rect
  local x, y, w = r.x, r.y, r.w
  local rowH, th = 16, textH(gc)
  part(gc, "menu", x, y, w, r.h, T.menuFace)
  local top, bot = y + 3, y + r.h - 3
  if m.scrolls then
    top, bot = top + 9, bot - 9
    drawIcon(gc, "up", x + w // 2 - 2, y + 6, m.scroll > 0 and T.menuText or T.disabled)
    drawIcon(gc, "down", x + w // 2 - 2, y + r.h - 9, m.scroll < m.maxScroll and T.menuText or T.disabled)
  end
  local yy = top - m.scroll
  for i, it in ipairs(m.items) do
    local h = it == "-" and 7 or rowH
    local seen = yy >= top and yy + h <= bot + 1
    if it == "-" then
      if seen then
        gc.color = T.disabled
        gc:fillRect(Rectangle(x + 4, yy + 3, w - 8, 1))
      end
    else
      it._y, it._h = seen and yy or nil, h
      if seen then
        local hot = m.sel == i or (m.child and m.child.idx == i)
        if hot then
          gc.color = T.menuHotFace
          gc:fillRect(Rectangle(x + 3, yy, w - 6, h))
        end
        local tc = hot and T.menuHotText or T.menuText
        if it.check and it.check() then drawIcon(gc, "check", x + 6, yy + (h - 6) // 2, tc) end
        gc.color = tc
        local kw = it.key and textW(gc, it.key) + 14 or 0
        gc:fillText(X.fit(gc, it.text, w - 26 - kw), x + 18, yy + (h - th) // 2)
        if it.sub then drawIcon(gc, "right", x + w - 9, yy + (h - 5) // 2, tc)
        elseif it.key then
          gc.color = T.disabled
          gc:fillText(it.key, x + w - textW(gc, it.key) - 8, yy + (h - th) // 2)
        end
      end
    end
    yy = yy + h
  end
  if m.child then X.menuDraw(gc, m.child) end
end

-- the menu under a point: menu, item index (nil on borders and separators)
function X.menuAt(x, y)
  local found, idx
  local m = S.menu
  while m do
    local r = m.rect
    if r and x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h then
      found, idx = m, nil
      for i, it in ipairs(m.items) do
        if it ~= "-" and it._y and y >= it._y and y < it._y + it._h then idx = i end
      end
    end
    m = m.child
  end
  return found, idx
end

function X.menuOpenSub(m, i)
  local it = m.items[i]
  if not (it and it ~= "-" and it.sub) then return end
  if m.child and m.child.idx == i then return end
  m.child = { name = it.sub, items = menuItems(it.sub), parent = m, idx = i }
  m.sel = i
end

function X.menuScroll(m, d)
  m.scroll = max(0, min(m.maxScroll or 0, (m.scroll or 0) + d))
  m.child = nil
end

function X.menuMove(ev)
  local dx, dy = ev.x - (S.menuX or ev.x), ev.y - (S.menuY or ev.y)
  S.menuX, S.menuY = ev.x, ev.y
  local m, i = X.menuAt(ev.x, ev.y)
  if m then
    if m.child and i ~= m.child.idx then
      -- on the way to the open submenu: do not close it under the mouse
      local side = (m.child.rect and m.child.rect.x or 0) >= m.rect.x and 1 or -1
      if dx * side > abs(dy) * 0.5 then return end
      m.child = nil
    end
    if m.scrolls and not i then
      if ev.y < m.rect.y + 12 then X.menuScroll(m, -8) elseif ev.y >= m.rect.y + m.rect.h - 12 then X.menuScroll(m, 8) end
    end
    m.sel = i
    if i then X.menuOpenSub(m, i) end
  else
    if not S.menu.child then S.menu.sel = nil end
    -- sliding along the header opens the neighbour menus
    for _, h in ipairs(S.hits) do
      if h.menu and h.menu ~= S.menu.name and not S.menu.float
        and ev.x >= h.x and ev.x < h.x + h.w and ev.y >= h.y and ev.y < h.y + h.h then h.action(); return end
    end
  end
end

function X.menuRun(m, i)
  local it = m.items[i]
  if not it or it == "-" then return end
  if it.sub then X.menuOpenSub(m, i); if m.child and m.child.idx == i then m.child.sel = m.child.sel or 1 end return end
  local root = S.menu
  if not it.keep then S.menu = nil end
  if it.action then
    requestPaint()   -- the menu goes away before a dialog opens
    it.action()
  end
  if it.keep and S and S.menu == root then
    local k = root
    while k do k.items = menuItems(k.name); k = k.child end
  end
end

-- returns true when the click is used up
function X.menuDown(ev)
  local m, i = X.menuAt(ev.x, ev.y)
  if m then
    if i then
      X.menuRun(m, i)
    elseif m.scrolls then
      if ev.y < m.rect.y + 12 then X.menuScroll(m, -48) elseif ev.y >= m.rect.y + m.rect.h - 12 then X.menuScroll(m, 48) end
    end
    return true
  end
  local name = S.menu.name
  S.menu = nil
  -- another menu title or header button works with the same click
  if ev.y < HEADER_H and ev.button == MouseButton.LEFT then
    for _, h in ipairs(S.hits) do
      if h.menu == name and ev.x >= h.x and ev.x < h.x + h.w then return true end
    end
    return false
  end
  return true
end

function X.menuKey(k, ev)
  local m = S.menu
  while m.child and m.child.sel do m = m.child end
  local n = #m.items
  if k == "arrowdown" or k == "arrowup" or k == "down" or k == "up" then
    local d = k:match("down") and 1 or -1
    local i = m.sel or (d == 1 and 0 or n + 1)
    for _ = 1, n do
      i = (i - 1 + d) % n + 1
      if m.items[i] ~= "-" then break end
    end
    m.sel, m.child = i, nil
    -- keep the row in view
    local y = 0
    for j = 1, i - 1 do y = y + (m.items[j] == "-" and 7 or 16) end
    if m.scrolls and m.rect then
      local vis = m.rect.h - 6 - 18
      if y < m.scroll then m.scroll = y elseif y + 16 > m.scroll + vis then m.scroll = y + 16 - vis end
    end
  elseif k == "arrowright" or k == "right" then
    if m.sel and m.items[m.sel].sub then X.menuRun(m, m.sel) end
  elseif k == "arrowleft" or k == "left" then
    if m.parent then m.parent.child = nil end
  elseif k == "enter" or k == "numpadenter" then
    if m.sel then X.menuRun(m, m.sel) end
  else
    -- typing in a menu searches all commands
    local c = X.typed(ev)
    if c and c ~= " " and not (ev.ctrlKey or ev.metaKey or ev.altKey) then X.openFind(c) end
  end
end

-------------------------------------------------------------------------------
-- command search (F3): every item of every menu of every mode
-------------------------------------------------------------------------------
-- the letter typed, whatever keyboard layout is active
function X.typed(ev)
  local code = ev.code or ""
  local c = code:match("^Key(%a)$") or code:match("^Digit(%d)$")
  if c then return c:lower() end
  c = ({ Space = " ", Minus = "-", Period = ".", Slash = "/", Equal = "=" })[code]
  if c then return c end
  if code == "" and type(ev.key) == "string" and #ev.key == 1 and ev.key:byte() >= 32 then return ev.key:lower() end
  return nil
end

function X.commands()
  local list, seen = {}, {}
  local keep = S.mode
  local function add(items, mode, place, level)
    for _, it in ipairs(items) do
      if it ~= "-" and it.sub then
        if level < 3 then add(menuItems(it.sub), mode, place .. " > " .. it.text:gsub(":.*$", ""), level + 1) end
      elseif it ~= "-" and it.action then
        local text = it.text:gsub(" %(into .*%)$", "")
        local id = text:lower()
        if not seen[id] then
          seen[id] = true
          list[#list+1] = { text = text, key = it.key, action = it.action, check = it.check, mode = mode, place = place,
            tip = it.tip or X.byPrefix(X.MENU_TIPS, text), words = X.byPrefix(X.FIND_WORDS, text) or "" }
        end
      end
    end
  end
  local function addMode(mode)
    S.mode = mode
    for _, name in ipairs(X.MENUS[mode]) do
      local ok, items = pcall(menuItems, name:lower())
      if ok then add(items, mode, name, 0) end
    end
    add(X.toolItems(mode), mode, "Tools", 0)
  end
  local ok, err = pcall(function()
    if S.mesh then addMode(keep) end
    S.mode = keep
    add(menuItems("main"), nil, "Menu", 0)
    if S.mesh then
      add({ { text = "Undo", key = X.K.undo, action = undo }, { text = "Redo", key = X.K.redo, action = redo } }, nil, "", 0)
      for _, md in ipairs(X.MODES) do
        add({ { text = TIPS[md[1]][1], key = TIPS[md[1]][2], tip = TIPS[md[1]][3], action = function() setMode(md[1]) end } }, nil, "Mode", 0)
      end
      for _, md in ipairs(X.MODES) do if md[1] ~= keep then addMode(md[1]) end end
    end
  end)
  S.mode = keep
  if not ok then error(err, 0) end
  return list
end

-- best matches first; every typed word has to be somewhere
function X.findMatches(all, q)
  local words = {}
  for w in q:lower():gmatch("%S+") do words[#words+1] = w end
  local out = {}
  for i, c in ipairs(all) do
    local text = c.text:lower()
    local score, hint = 0, nil
    for n, w in ipairs(words) do
      local p = text:find(w, 1, true)
      local s
      if p == 1 then s = 0
      elseif p and text:sub(p - 1, p - 1):match("[%s%(]") then s = 1
      elseif c.words:find(w, 1, true) then
        s = (" " .. c.words):find(" " .. w, 1, true) and 2 or 4
        hint = (" " .. c.words):match(" (" .. w:gsub("%p", "%%%0") .. "%S*)") or hint
      elseif p then s = 3
      elseif c.place:lower():find(w, 1, true) then s = 5
      else score = nil; break end
      score = score + s * (n == 1 and 2 or 1)
    end
    if score then
      if c.mode and c.mode ~= S.mode then score = score + 0.5 end
      if #words == 0 and X.recent then
        for k, t in ipairs(X.recent) do if t == c.text then score = -10 + k end end
      end
      out[#out+1] = { c = c, score = score, i = i, hint = hint }
    end
  end
  table.sort(out, function(a, b) if a.score ~= b.score then return a.score < b.score end return a.i < b.i end)
  return out
end

function X.openFind(q)
  S.menu, S.help = nil, nil
  S.tipShow, S.tipFor = false, nil
  S.find = { q = q or "", sel = 1, scroll = 0, all = X.commands() }
  S.find.list = X.findMatches(S.find.all, S.find.q)
  X.stepDone("find")
  requestPaint()
end

function X.findRun(i)
  local f = S.find
  local e = f and f.list[i]
  if not e then return end
  S.find = nil
  local c = e.c
  X.recent = X.recent or {}
  for k = #X.recent, 1, -1 do if X.recent[k] == c.text then table.remove(X.recent, k) end end
  table.insert(X.recent, 1, c.text)
  X.recent[7] = nil
  if c.mode and c.mode ~= S.mode then setMode(c.mode) end
  requestPaint()   -- the list goes away before a dialog opens
  c.action()
  if S then sceneChanged() end
end

function X.findKey(k, ev)
  local f = S.find
  local n = #f.list
  if k == "escape" or k == "f3" then S.find = nil; return end
  if k == "enter" or k == "numpadenter" then X.findRun(f.sel); return end
  if k == "arrowdown" or k == "down" or (k == "tab" and not ev.shiftKey) then f.sel = n > 0 and f.sel % n + 1 or 1
  elseif k == "arrowup" or k == "up" or k == "tab" then f.sel = n > 0 and (f.sel - 2) % n + 1 or 1
  elseif k == "pagedown" then f.sel = max(1, min(n, f.sel + 8))
  elseif k == "pageup" then f.sel = max(1, f.sel - 8)
  else
    if k == "backspace" then f.q = (ev.ctrlKey or ev.metaKey or ev.altKey) and "" or f.q:sub(1, -2)
    elseif k == "f" and (ev.ctrlKey or ev.metaKey) then S.find = nil; return
    else
      local c = not (ev.ctrlKey or ev.metaKey or ev.altKey) and X.typed(ev)
      if not c or #f.q > 40 then return end
      f.q = f.q .. c
    end
    f.list, f.sel, f.scroll = X.findMatches(f.all, f.q), 1, 0
  end
  f.follow = true
end

function X.findDraw(gc)
  local f = S.find
  if not f then return end
  local th = textH(gc)
  local w = min(330, S.cw - 8)
  local x, y = (S.cw - w) // 2, HEADER_H + 4
  local rows = max(1, min(12, floor((S.ch - STATUS_H - y - 30) / 16)))
  local shown = max(1, min(rows, #f.list))
  if f.follow then
    if f.sel <= f.scroll then f.scroll = f.sel - 1 elseif f.sel > f.scroll + rows then f.scroll = f.sel - rows end
    f.follow = nil
  end
  f.scroll = max(0, min(f.scroll, max(0, #f.list - rows)))
  local h = 28 + shown * 16
  f.rect = { x = x, y = y, w = w, h = h }
  f.rowY, f.shown = y + 24, shown
  part(gc, "menu", x, y, w, h, T.menuFace)
  gc.color = T.border
  gc:fillRect(Rectangle(x + 4, y + 4, w - 8, 17))
  gc.color = T.listFace
  gc:fillRect(Rectangle(x + 5, y + 5, w - 10, 15))
  drawIcon(gc, "find", x + 8, y + 8, T.disabled)
  local ty = y + 5 + (15 - th) // 2
  if f.q == "" then
    gc.color = T.disabled
    gc:fillText(X.fit(gc, "Type what you want to do: bevel, light, dithering...", w - 34), x + 26, ty)
  else
    gc.color = T.listText
    gc:fillText(f.q, x + 22, ty)
  end
  gc.color = T.listText
  gc:fillRect(Rectangle(x + 22 + (f.q == "" and 0 or textW(gc, f.q) + 1), y + 7, 1, 11))
  if #f.list == 0 then
    gc.color = T.disabled
    gc:fillText(X.fit(gc, "Nothing found. Try one word, for example: mirror", w - 20), x + 10, f.rowY + (16 - th) // 2)
    return
  end
  for r = 1, shown do
    local e = f.list[f.scroll + r]
    if e then
      local c = e.c
      local ry = f.rowY + (r - 1) * 16
      local hot = f.scroll + r == f.sel
      if hot then
        gc.color = T.menuHotFace
        gc:fillRect(Rectangle(x + 3, ry, w - 6, 16))
      end
      if c.check then
        local on, v = pcall(c.check)
        if on and v then drawIcon(gc, "check", x + 6, ry + 5, T.menuText) end
      end
      local right = x + w - 8
      gc.color = T.disabled
      if c.key then
        right = right - textW(gc, c.key)
        gc:fillText(c.key, right, ry + (16 - th) // 2)
        right = right - 10
      end
      local text = c.text .. (e.hint and ("  (" .. e.hint .. ")") or "")
      local tw = textW(gc, text)
      local place = c.place
      if c.mode and c.mode ~= S.mode then
        for _, md in ipairs(X.MODES) do if md[1] == c.mode then place = md[2] .. " > " .. place end end
      end
      local pw = textW(gc, place)
      if x + 18 + tw + 12 + pw <= right then
        gc:fillText(place, right - pw, ry + (16 - th) // 2)
        right = right - pw - 10
      end
      gc.color = hot and T.menuHotText or T.menuText
      gc:fillText(X.fit(gc, text, right - x - 18), x + 18, ry + (16 - th) // 2)
    end
  end
  if #f.list > shown then
    -- how far down the list we are
    local bh = shown * 16
    local kh = max(8, floor(bh * shown / #f.list))
    gc.color = T.disabled
    gc:fillRect(Rectangle(x + w - 5, f.rowY + floor((bh - kh) * f.scroll / max(1, #f.list - shown)), 2, kh))
  end
end

function X.findAt(x, y)
  local f = S.find
  local r = f and f.rect
  if not r or x < r.x or x >= r.x + r.w or y < r.y or y >= r.y + r.h then return false end
  local i = floor((y - f.rowY) / 16) + 1
  return true, (i >= 1 and i <= f.shown and f.list[f.scroll + i]) and f.scroll + i or nil
end

-------------------------------------------------------------------------------
-- help sheet (F1): drawn in the panel, in columns, scrolls
-------------------------------------------------------------------------------
function X.helpSections()
  local out = {}
  local function sec(title) local s = { title = title }; out[#out+1] = s; return s end
  local any = sec(X.HELP.any.title)
  for _, l in ipairs(X.HELP.any) do any[#any+1] = l end
  local view = sec(X.HELP.view.title)
  for _, l in ipairs(X.HELP.view) do view[#view+1] = l end
  local common = {}
  local function fromMenus(s, names, seen)
    for _, name in ipairs(names) do
      local ok, items = pcall(menuItems, name:lower())
      for _, it in ipairs(ok and items or {}) do
        if it ~= "-" and it.sub then fromMenus(s, { it.sub }, seen)
        elseif it ~= "-" and it.key and not seen[it.key] and not common[it.key .. it.text] then
          seen[it.key] = true
          if seen == common then common[it.key .. it.text] = true end
          s[#s+1] = { it.key, (it.text:gsub(" %(into .*%)$", "")) }
        end
      end
    end
  end
  local keep = S.mode
  S.mode = "object"
  fromMenus(view, { "View" }, common)
  for _, md in ipairs(X.MODES) do
    S.mode = md[1]
    local h = X.HELP[md[1]]
    local s = sec(h.title)
    for _, l in ipairs(h) do s[#s+1] = l end
    local seen = { [X.K.render] = true }
    for _, l in ipairs(s) do seen[l[1]] = true end
    fromMenus(s, X.MENUS[md[1]], seen)
    for _, it in ipairs(X.toolItems(md[1])) do
      if it.key and not seen[it.key] then seen[it.key] = true; s[#s+1] = { it.key, it.text } end
    end
  end
  S.mode = keep
  return out
end

function X.openHelp()
  S.menu, S.find = nil, nil
  S.tipShow, S.tipFor = false, nil
  S.help = { scroll = 0, sections = X.helpSections() }
  requestPaint()
end

function X.helpDraw(gc)
  local hp = S.help
  if not hp then return end
  local th = textH(gc)
  local lh = th + 3
  local w = min(S.cw - 8, 780)
  local x, y = (S.cw - w) // 2, HEADER_H + 4
  local hAll = S.ch - y - STATUS_H - 4
  part(gc, "menu", x, y, w, hAll, T.menuFace)
  gc.color = T.menuText
  gc:fillText("Brushmesh: keys and help", x + 10, y + 6)
  hp.rect = { x = x, y = y, w = w, h = hAll }
  button(gc, x + w - 20, y + 3, 16, 14, { label = "x" })
  local clipY, clipH = y + 20, hAll - 24
  if not hp.lines or hp.w ~= w then
    -- lay the sections out in columns of about equal height
    hp.w = w
    local cols = max(1, floor((w - 12) / 240))
    local cw = floor((w - 16) / cols)
    local blocks, total = {}, 0
    for _, s in ipairs(hp.sections) do
      local kw = 0
      for _, l in ipairs(s) do kw = max(kw, textW(gc, l[1])) end
      kw = min(kw + 10, floor(cw * 0.48))
      local b = { { s.title, 0, true } }
      for _, l in ipairs(s) do
        local wr = wrapText(gc, l[2], cw - kw - 14)
        local kr = wrapText(gc, l[1], kw - 6)
        for i = 1, max(#wr, #kr) do b[#b+1] = { kr[i], kw, nil, wr[i] } end
      end
      b[#b+1] = {}
      blocks[#blocks+1] = b
      total = total + #b
    end
    local lines = {}
    -- the long explanation spans the whole width, on top
    local head = {}
    for _, t in ipairs(X.HELP_ABOUT) do for i, l in ipairs(wrapText(gc, t, w - 36)) do head[#head+1] = { l, i == 1 } end end
    hp.head = head
    local ty0 = #head * lh + 8
    -- smallest column height that holds all blocks in order
    local limit = ceil(total / cols)
    while true do
      local c, n, fits = 1, 0, true
      for _, b in ipairs(blocks) do
        if n > 0 and n + #b > limit then c, n = c + 1, 0 end
        n = n + #b
      end
      if c > cols then fits = false end
      if fits or limit > total then break end
      limit = limit + 1
    end
    local c, n, tall = 0, 0, 0
    for _, b in ipairs(blocks) do
      if n > 0 and n + #b > limit then c, n = c + 1, 0 end
      for _, l in ipairs(b) do
        lines[#lines+1] = { x = 10 + c * cw, y = ty0 + n * lh, l = l }
        n = n + 1
      end
      tall = max(tall, n)
    end
    hp.lines, hp.tall = lines, ty0 + tall * lh
  end
  hp.maxScroll = max(0, hp.tall - clipH)
  hp.scroll = max(0, min(hp.scroll, hp.maxScroll))
  local oy = clipY - hp.scroll
  local function seen(yy) return yy >= clipY - 1 and yy + th <= clipY + clipH + 1 end
  for i, l in ipairs(hp.head) do
    local yy = oy + (i - 1) * lh
    if seen(yy) then
      gc.color = T.menuText
      if l[2] then gc:fillRect(Rectangle(x + 11, yy + th // 2, 2, 2)) end
      gc:fillText(l[1], x + 18, yy)
    end
  end
  for _, e in ipairs(hp.lines) do
    local yy, l = oy + e.y, e.l
    if seen(yy) and (l[1] or l[4]) then
      if l[3] then
        gc.color = T.heading
        gc:fillText(l[1], x + e.x, yy)
      else
        gc.color = T.key
        if l[1] then gc:fillText(l[1], x + e.x + 4, yy) end
        gc.color = T.menuText
        if l[4] then gc:fillText(l[4], x + e.x + 4 + l[2], yy) end
      end
    end
  end
  if hp.maxScroll > 0 then
    local kh = max(12, floor(clipH * clipH / hp.tall))
    gc.color = T.disabled
    gc:fillRect(Rectangle(x + w - 6, clipY + floor((clipH - kh) * hp.scroll / hp.maxScroll), 3, kh))
  end
end

function X.helpKey(k)
  local hp = S.help
  local page = hp.rect and hp.rect.h - 60 or 100
  if k == "arrowdown" or k == "down" then hp.scroll = hp.scroll + 22
  elseif k == "arrowup" or k == "up" then hp.scroll = hp.scroll - 22
  elseif k == "pagedown" or k == "space" then hp.scroll = hp.scroll + page
  elseif k == "pageup" then hp.scroll = hp.scroll - page
  elseif k == "home" then hp.scroll = 0
  elseif k == "end" then hp.scroll = 1e6
  else S.help = nil end
end

-------------------------------------------------------------------------------
-- empty tab, empty model, first steps
-------------------------------------------------------------------------------
function X.drawChoices(gc, title, rows)
  local vx, vy, vw, vh = viewport()
  local bw = 0
  for _, r in ipairs(rows) do bw = max(bw, textW(gc, r[1]) + 24) end
  local dw = 0
  for _, r in ipairs(rows) do dw = max(dw, textW(gc, r[2] or "")) end
  if vw < bw + dw + 34 then dw = max(0, vw - bw - 34) end
  if dw < 70 then dw = 0 end
  local w = bw + (dw > 0 and dw + 10 or 0)
  local x = vx + max(8, (vw - w) // 2)
  local y = vy + max(24, (vh - #rows * 26 - 20) // 2)
  gc.color = T.onView
  title = X.fit(gc, title, vw - 16)
  gc:fillText(title, max(vx + 8, min(x, vx + vw - textW(gc, title) - 8)), y - 16)
  for _, r in ipairs(rows) do
    button(gc, x, y, bw, 20, { label = r[1], action = r[3], tip = { r[1], nil, r[2] } })
    if dw > 0 then
      gc.color = T.onViewDim
      gc:fillText(X.fit(gc, r[2], dw), x + bw + 10, y + (20 - textH(gc)) // 2)
    end
    y = y + 26
  end
end

-- the rendered sprite itself: big, from its first frame, with the timeline
-- open, where each direction has its tag
function X.showRendered()
  Panel.close()
  pcall(function() app.frame = app.sprite.frames[1] end)
  pcall(function() if #app.sprite.frames > 1 then app.command.Timeline { open = true } end end)
  pcall(function() app.command.FitScreen() end)
end

function X.drawEmpty(gc)
  local spr = app.sprite
  -- just rendered: the new sprite lies under the panel
  local made = X.rendered
  if made and spr and spr.id == made.id then
    for _, other in ipairs(app.sprites) do
      if other.id == made.from then
        X.drawChoices(gc, "Your sprites are ready, in this new tab", {
          { "Show Them", "closes the panel; Show / Hide 3D Panel opens it again", X.showRendered },
          { "Back to the Model", "the sprites stay open in their tab", function() app.sprite = other end },
        })
        return
      end
    end
  end
  local rows, title = X.emptyRows()
  X.drawChoices(gc, title, rows)
end

function X.stepDone(id)
  if prefs.stepsDone or (prefs.steps and prefs.steps[id]) then return end
  local t = {}
  for k, v in pairs(prefs.steps or {}) do t[k] = v end
  t[id] = true
  prefs.steps = t
end

X.STEPS = {}   -- filled in x_start.lua

function X.drawSteps(gc)
  if prefs.stepsDone or #X.STEPS == 0 or not S.mesh or S.mode == "uvedit" or S.adjust or S.modal or S.loopCut then return end
  local vx, vy, vw, vh = viewport()
  S.stepObjects = S.stepObjects or #S.mesh.objects
  if #S.mesh.objects > S.stepObjects then X.stepDone("add") end
  if S.mode == "edit" then X.stepDone("edit") end
  if prefs.bake_views then X.stepDone("render") end
  local done = prefs.steps or {}
  local left = 0
  local w = textW(gc, "First steps") + 30
  for _, s in ipairs(X.STEPS) do
    w = max(w, textW(gc, s[2]) + 26)
    if not done[s[1]] then left = left + 1 end
  end
  if left == 0 then prefs.stepsDone = true; return end
  local rh = 14
  local h = 17 + #X.STEPS * rh + 3
  -- small panels keep their room for the model
  if vh < h + 110 or vw < w + 150 then return end
  local x, y = vx + 6, vy + vh - h - 6
  gc.color = T.border
  gc:fillRect(Rectangle(x - 1, y - 1, w + 2, h + 2))
  gc.color = T.face
  gc:fillRect(Rectangle(x, y, w, h))
  gc.color = T.tlActive
  gc:fillRect(Rectangle(x, y, w, 15))
  gc.color = T.tlActiveText
  gc:fillText("First steps", x + 5, y + (15 - textH(gc)) // 2)
  S.cornerBox = { y = y, r = x + w }
  hit(x, y, w, h, function() end)
  button(gc, x + w - 16, y + 1, 15, 13, { label = "x", style = "flat",
    tip = { "Hide", nil, "Bring it back with Menu > First Steps." }, action = function() prefs.stepsDone = true end })
  local ry = y + 17
  for _, s in ipairs(X.STEPS) do
    local on = done[s[1]]
    if s[3] and isHover(x, ry, w, rh) then
      gc.color = T.tlHover
      gc:fillRect(Rectangle(x, ry, w, rh))
    end
    gc.color = T.disabled
    gc:strokeRect(Rectangle(x + 6, ry + 3, 7, 7))
    if on then drawIcon(gc, "check", x + 6, ry + 2, T.text) end
    gc.color = on and T.disabled or T.text
    gc:fillText(s[2], x + 20, ry + (rh - textH(gc)) // 2)
    if s[3] then hit(x, ry, w, rh, s[3]) end
    ry = ry + rh
  end
end

-- UV editor: says what is what in the top left corner
function X.drawUVInfo(gc, vx, vy, vw)
  local o = activeObj()
  local txt = o and ("Outlined: the faces of \"" .. o.name .. "\" on the texture") or "Pick an object in the list on the right"
  if o and #S.mesh.objects > 1 then txt = txt .. ".  Faint: the other objects" end
  local n = count(S.uvSel or {})
  if n > 0 then txt = n .. (n == 1 and " face" or " faces") .. " selected: drag to move, pixels come along" end
  local room = vw - 26 - (S.outlinerOpen and X.outW() + 8 or 0)
  if room < 60 then return end
  txt = X.fit(gc, txt, room)
  gc.color = Color { r = 0, g = 0, b = 0, a = 110 }
  gc:fillRect(Rectangle(vx + 6, vy + 4, textW(gc, txt) + 10, textH(gc) + 6))
  gc.color = Color { r = 235, g = 235, b = 235 }
  gc:fillText(txt, vx + 11, vy + 7)
end

local function drawMenu(gc)
  if S.menu then X.menuDraw(gc, S.menu) end
end

local function drawTooltip(gc)
  if not (S.tipShow and S.tipFor and S.mouse) or S.menu or S.find or S.help or S.modal or S.drag then return end
  local t = S.tipFor
  local th = textH(gc)
  local lineH = th + 3
  local maxW = min(230, S.cw - 24)
  local title = t[1] .. (t[2] and ("   " .. t[2]) or "")
  local lines = t[3] and wrapText(gc, t[3], maxW) or {}
  local w = textW(gc, title)
  for _, l in ipairs(lines) do w = max(w, textW(gc, l)) end
  w = w + 14
  local h = 10 + lineH * (1 + #lines) + (#lines > 0 and 3 or 0)
  local x = S.mouse.x + 12
  local y = S.mouse.y + 18
  if x + w > S.cw - 2 then x = S.cw - w - 2 end
  if y + h > S.ch - 2 then y = max(2, S.mouse.y - h - 6) end
  part(gc, "tooltip", x, y, w, h, T.tipFace)
  gc.color = T.tipText
  local ty = y + 5
  gc:fillText(t[1], x + 7, ty)
  if t[2] then
    gc.color = T.disabled
    gc:fillText(t[2], x + 7 + textW(gc, t[1] .. "   "), ty)
  end
  ty = ty + lineH + 3
  gc.color = T.tipText
  for _, l in ipairs(lines) do
    gc:fillText(l, x + 7, ty)
    ty = ty + lineH
  end
end

local function strokeSegs(gc, segs, color, width, ox, oy)
  if not segs or #segs == 0 then return end
  gc.color = color
  gc.strokeWidth = width or 1
  gc:beginPath()
  if type(segs[1]) == "number" then   -- flat list from R.overlay
    for i = 1, #segs, 4 do
      gc:moveTo(ox + segs[i], oy + segs[i + 1])
      gc:lineTo(ox + segs[i + 2], oy + segs[i + 3])
    end
  else
    for _, s in ipairs(segs) do
      gc:moveTo(ox + s[1], oy + s[2])
      gc:lineTo(ox + s[3], oy + s[4])
    end
  end
  gc:stroke()
  gc.strokeWidth = 1
end

local function fillDots(gc, pts, color, size, ox, oy)
  if not pts or #pts == 0 then return end
  gc.color = color
  local h = size // 2
  for _, p in ipairs(pts) do
    gc:fillRect(Rectangle(floor(ox + p[1]) - h, floor(oy + p[2]) - h, size, size))
  end
end

local function fillRects(gc, rects, color, ox, oy)
  if not rects or #rects == 0 then return end
  gc.color = color
  for _, r in ipairs(rects) do gc:fillRect(Rectangle(ox + r[1], oy + r[2], r[3], r[4])) end
end

local function drawOverlay(gc, vx, vy)
  local O = S.O
  if not O then return end
  local clipped = pcall(function()
    gc:save()
    gc:beginPath()
    gc:rect(Rectangle(vx, vy, S.cw - vx, S.ch - vy - STATUS_H))
    gc:clip()
  end)
  strokeSegs(gc, O.gridFade, T.gridFade, 1, vx, vy)
  strokeSegs(gc, O.gridFar, T.gridFar, 1, vx, vy)
  strokeSegs(gc, O.grid, T.grid, 1, vx, vy)
  strokeSegs(gc, O.axisX, T.axisX, 1, vx, vy)
  strokeSegs(gc, O.axisZ, T.axisZ, 1, vx, vy)
  X.drawOnion(gc, vx, vy)
  fillRects(gc, O.outline, T.outline, vx, vy)
  fillRects(gc, O.outlineActive, T.outlineActive, vx, vy)
  strokeSegs(gc, O.edges, T.wire, 1, vx, vy)
  strokeSegs(gc, O.edgesSel, T.orange, 2, vx, vy)
  fillDots(gc, O.dots, T.wire, 3, vx, vy)
  fillDots(gc, O.dotsSel, T.orange, 4, vx, vy)
  fillDots(gc, O.verts, T.vert, 4, vx, vy)
  fillDots(gc, O.vertsSel, T.orange, 5, vx, vy)
  if S.loopCut and S.loopCut.segs then strokeSegs(gc, S.loopCut.segs, T.loopCut, 2, vx, vy) end
  if clipped then pcall(function() gc:restore() end) end
end

local function gripAt(x, y)
  if not S.cw then return nil end
  if x < GRIP then return "l" end
  if x >= S.cw - GRIP then return "r" end
  if y >= S.ch - 3 then return "b" end
  if y < 2 then return "t" end
  return nil
end

local function drawGrip(gc)
  local side = (S.drag and S.drag.kind == "resize") and S.drag.side or S.gripHover
  if not side then return end
  gc.color = T.selected
  if side == "l" then gc:fillRect(Rectangle(0, 0, 2, S.ch))
  elseif side == "r" then gc:fillRect(Rectangle(S.cw - 2, 0, 2, S.ch))
  elseif side == "b" then gc:fillRect(Rectangle(0, S.ch - 2, S.cw, 2))
  else gc:fillRect(Rectangle(0, 0, S.cw, 2)) end
end

-------------------------------------------------------------------------------
-- UV editor (mode "uvedit"): the texture with the active object's faces on
-- top. Drag pieces around, rotate 90 (R), flip (X / Y), scale (+ / -);
-- the painted pixels always move with their faces.
-------------------------------------------------------------------------------
function X.uvFaces()
  local list = {}
  if not S.mesh or not S.active then return list end
  for fi, f in ipairs(S.mesh.faces) do
    if f.o == S.active and f.uv and #f.uv == #f.v then list[#list+1] = fi end
  end
  return list
end

function X.uvFit()
  local vx, vy, vw, vh = viewport()
  local W, H = S.sprite.width, S.sprite.height
  -- keep clear of the object list and the info line
  if S.outlinerOpen and vw - X.outW() > 160 then vw = vw - X.outW() - 6 end
  local z = max(1, floor(min((vw - 24) / W, (vh - 44) / H)))
  S.uvView = { zoom = z, ox = floor((vw - W * z) / 2), oy = floor((vh - H * z) / 2) }
end

function X.uvToScreen(u, v)
  if not S.uvView then X.uvFit() end
  local vw = S.uvView
  return vw.ox + u * vw.zoom, vw.oy + v * vw.zoom   -- viewport-local
end

function X.uvFromScreen(lx, ly)
  if not S.uvView then X.uvFit() end
  local vw = S.uvView
  return (lx - vw.ox) / vw.zoom, (ly - vw.oy) / vw.zoom
end

local function pointInPoly(px, py, pts)
  local inside = false
  local n = #pts
  local j = n
  for i = 1, n do
    local xi, yi, xj, yj = pts[i][1], pts[i][2], pts[j][1], pts[j][2]
    if ((yi > py) ~= (yj > py)) and (px < (xj - xi) * (py - yi) / (yj - yi) + xi) then inside = not inside end
    j = i
  end
  return inside
end

function X.uvFaceAt(lx, ly)
  local u, v = X.uvFromScreen(lx, ly)
  local list = X.uvFaces()
  for i = #list, 1, -1 do
    local f = S.mesh.faces[list[i]]
    if pointInPoly(u, v, f.uv) then return list[i] end
  end
  -- small faces: nearest rect within 2 screen px
  for i = #list, 1, -1 do
    local r = M.uvRect(S.mesh.faces[list[i]])
    if u >= r.x - 0.5 and v >= r.y - 0.5 and u <= r.x + r.w + 0.5 and v <= r.y + r.h + 0.5 then return list[i] end
  end
  return nil
end

-- faces connected through shared UV edges (same vertices and same UVs)
function X.uvLinked(fi)
  local mesh = S.mesh
  local function ek(f, k)
    local n = #f.v
    local a, b = f.v[k], f.v[k % n + 1]
    local ua, ub = f.uv[k], f.uv[k % n + 1]
    if a > b then a, b, ua, ub = b, a, ub, ua end
    return string.format("%d:%d:%.3f,%.3f:%.3f,%.3f", a, b, ua[1], ua[2], ub[1], ub[2])
  end
  local byEdge = {}
  for _, gi in ipairs(X.uvFaces()) do
    local g = mesh.faces[gi]
    for k = 1, #g.v do
      local key = ek(g, k)
      byEdge[key] = byEdge[key] or {}
      table.insert(byEdge[key], gi)
    end
  end
  local out, stack = { [fi] = true }, { fi }
  while #stack > 0 do
    local cur = table.remove(stack)
    local f = mesh.faces[cur]
    for k = 1, #f.v do
      for _, gi in ipairs(byEdge[ek(f, k)] or {}) do
        if not out[gi] then out[gi] = true; stack[#stack+1] = gi end
      end
    end
  end
  return out
end

function X.uvSelRect(sel)
  local x0, y0, x1, y1
  for fi in pairs(sel) do
    local f = S.mesh.faces[fi]
    if f and f.uv then
      local r = M.uvRect(f)
      x0 = x0 and min(x0, r.x) or r.x; y0 = y0 and min(y0, r.y) or r.y
      x1 = x1 and max(x1, r.x + r.w) or r.x + r.w; y1 = y1 and max(y1, r.y + r.h) or r.y + r.h
    end
  end
  if not x0 then return nil end
  return { x = x0, y = y0, w = x1 - x0, h = y1 - y0 }
end

-- transforms of the selection: fwd maps a UV point, inv maps a destination
-- pixel back to its source pixel, rect gives the new bounding rect
function X.uvXform(kind, R, a, b)
  if kind == "move" then
    return { fwd = function(u, v) return u + a, v + b end,
             inv = function(x, y) return x - a, y - b end,
             rect = { x = R.x + a, y = R.y + b, w = R.w, h = R.h } }
  elseif kind == "rot" then  -- 90 degrees clockwise around the middle
    local d = (R.w - R.h) / 2
    d = d < 0 and ceil(d) or floor(d)      -- (four turns come back to the start)
    local nx, ny = R.x + d, R.y - d
    return { fwd = function(u, v) return nx + (R.h - (v - R.y)), ny + (u - R.x) end,
             inv = function(x, y) return R.x + (y - ny), R.y + R.h - 1 - (x - nx) end,
             rect = { x = nx, y = ny, w = R.h, h = R.w } }
  elseif kind == "flipx" then
    return { fwd = function(u, v) return R.x + R.w - (u - R.x), v end,
             inv = function(x, y) return R.x + R.w - 1 - (x - R.x), y end, rect = R }
  elseif kind == "flipy" then
    return { fwd = function(u, v) return u, R.y + R.h - (v - R.y) end,
             inv = function(x, y) return x, R.y + R.h - 1 - (y - R.y) end, rect = R }
  elseif kind == "scale" then
    local k = a
    return { fwd = function(u, v) return R.x + (u - R.x) * k, R.y + (v - R.y) * k end,
             inv = function(x, y) return R.x + floor((x - R.x) / k), R.y + floor((y - R.y) / k) end,
             rect = { x = R.x, y = R.y, w = max(1, floor(R.w * k + 0.5)), h = max(1, floor(R.h * k + 0.5)) } }
  end
end

function X.uvApply(kind, a, b)
  local sel = S.uvSel or {}
  if next(sel) == nil then say("Select faces first (click, Shift+click, L = linked, A = all)"); return end
  local R = X.uvSelRect(sel)
  local xf = X.uvXform(kind, R, a, b)
  local nr = xf.rect
  local W, H = S.sprite.width, S.sprite.height
  -- a turned or bigger piece slides back inside the texture if there is room
  local sx = max(0, min(nr.x, W - nr.w)) - nr.x
  local sy = max(0, min(nr.y, H - nr.h)) - nr.y
  if kind ~= "move" and (sx ~= 0 or sy ~= 0) and nr.w <= W and nr.h <= H then
    local f0, i0 = xf.fwd, xf.inv
    xf = { fwd = function(u, v) local x, y = f0(u, v); return x + sx, y + sy end,
           inv = function(x, y) return i0(x - sx, y - sy) end,
           rect = { x = nr.x + sx, y = nr.y + sy, w = nr.w, h = nr.h } }
    nr = xf.rect
  end
  if nr.x < 0 or nr.y < 0 or nr.x + nr.w > W or nr.y + nr.h > H then say("That would leave the texture", true); return end
  -- source pixel areas, per object
  local srcRects, objs = {}, {}
  for fi in pairs(sel) do
    local f = S.mesh.faces[fi]
    srcRects[f.o] = srcRects[f.o] or {}
    for _, r in ipairs(M.faceCover(f)) do table.insert(srcRects[f.o], r) end
    objs[f.o] = true
  end
  for fi in pairs(sel) do
    local f = S.mesh.faces[fi]
    for k, uv in ipairs(f.uv) do
      local u, v = xf.fwd(uv[1], uv[2])
      f.uv[k] = { u, v }
    end
  end
  local shared = false
  local labels = { move = "Move UVs", rot = "Rotate UVs", flipx = "Flip UVs", flipy = "Flip UVs", scale = "Scale UVs" }
  commitMesh(labels[kind], function()
    for oi in pairs(objs) do
      for _, layer in ipairs(X.firmStack(oi)) do   -- its own and all paint layers
        local rects = srcRects[oi]
        local srcSet, others = {}, {}
        for _, r in ipairs(rects) do for x = r.x, r.x + r.w - 1 do srcSet[r.y * 65536 + x] = true end end
        local function inside(x, y) return srcSet[y * 65536 + x] end
        -- pixels of the faces that are not moving are never painted over
        for fi, f in ipairs(S.mesh.faces) do
          if f.o == oi and f.uv and not sel[fi] then
            for _, r in ipairs(M.faceCover(f)) do for x = r.x, r.x + r.w - 1 do others[r.y * 65536 + x] = true end end
          end
        end
        -- destination area = transformed rects
        local dst = {}
        for fi in pairs(sel) do
          local f = S.mesh.faces[fi]
          if f.o == oi then for _, r in ipairs(M.faceCover(f)) do dst[#dst+1] = r end end
        end
        local onTop = false
        for _, r in ipairs(dst) do
          for x = r.x, r.x + r.w - 1 do
            local c = r.y * 65536 + x
            if others[c] and not srcSet[c] then onTop = true end
          end
        end
        shared = shared or onTop
        local srcs, linked = X.celImages(layer), {}
        for fri, fr in ipairs(S.sprite.frames) do
         local src = srcs[fri]
         if not linked[src] and (layer:cel(fr) or X.layerUid(layer)) then
          linked[src] = true
          local out = Image(src)
          -- (dropped onto other faces: the old pixels stay where they were)
          for _, r in ipairs(onTop and {} or rects) do
            for x = r.x, r.x + r.w - 1 do
              if not others[r.y * 65536 + x] and x >= 0 and r.y >= 0 and x < W and r.y < H then out:drawPixel(x, r.y, 0) end
            end
          end
          for _, r in ipairs(dst) do
            for y = r.y, r.y + r.h - 1 do
              for x = r.x, r.x + r.w - 1 do
                if others[y * 65536 + x] then goto next end
                local sx, sy = xf.inv(x, y)
                sx, sy = floor(sx), floor(sy)
                if inside(sx, sy) then out:drawPixel(x, y, src:getPixel(sx, sy)) end
                ::next::
              end
            end
          end
          X.setCelImage(layer, fr, out)
         end
        end
      end
    end
  end)
  app.refresh()
  if shared then say("On top of other faces: they share those pixels now") end
end

-- re-projects the selected faces pixel-perfectly where they are (fixes
-- stretched or off-grid UVs, e.g. from imported models)
function X.uvReset()
  local sel = S.uvSel or {}
  if next(sel) == nil then say("Select faces first"); return end
  for fi in pairs(sel) do
    local f = S.mesh.faces[fi]
    local r = M.uvRect(f)
    local pts = M.snapFace(S.mesh, f)
    f.uv = {}
    for k, p in ipairs(pts) do f.uv[k] = { p[1] + r.x, p[2] + r.y } end
  end
  commitMesh("Reset UVs")
  say("Faces re-projected pixel-perfect (1 texel = 1 unit) at the same spot")
end

function X.uvSnap()
  local sel = S.uvSel or {}
  if next(sel) == nil then say("Select faces first"); return end
  local off = false
  for fi in pairs(sel) do
    for _, uv in ipairs(S.mesh.faces[fi].uv) do
      local u, v = floor(uv[1] + 0.5), floor(uv[2] + 0.5)
      off = off or u ~= uv[1] or v ~= uv[2]
      uv[1], uv[2] = u, v
    end
  end
  if not off then say("The corners are on whole pixels already"); return end
  commitMesh("Snap UVs to pixels")
end

function X.uvDraw(gc, vx, vy, vw, vh)
  if not S.uvView then X.uvFit() end
  if S.sceneDirty or not S.uvImg then
    if S.texDirty then refreshTexture() end
    local img = Image(S.sprite.width, S.sprite.height, ColorMode.RGB)
    local fr = X.curFrame()
    img:drawSprite(S.sprite, fr)
    S.uvImg = img
    S.sceneDirty = false
  end
  local W, H = S.sprite.width, S.sprite.height
  local z = S.uvView.zoom
  gc.color = T.editorFace
  gc:fillRect(Rectangle(vx, vy, vw, vh))
  local pcl = pcall(function() gc:save(); gc:beginPath(); gc:rect(Rectangle(vx, vy, vw, vh)); gc:clip() end)
  local ox, oy = vx + S.uvView.ox, vy + S.uvView.oy
  -- checker under transparent pixels (4x4 texel cells)
  local c1, c2 = Color { r = 200, g = 200, b = 200 }, Color { r = 150, g = 150, b = 150 }
  local cell = 4
  for cy = 0, H - 1, cell do
    for cx = 0, W - 1, cell do
      gc.color = (((cx + cy) // cell) % 2 == 0) and c1 or c2
      gc:fillRect(Rectangle(ox + cx * z, oy + cy * z, min(cell, W - cx) * z, min(cell, H - cy) * z))
    end
  end
  gc:drawImage(S.uvImg, Rectangle(0, 0, W, H), Rectangle(ox, oy, W * z, H * z))
  -- pixel grid when zoomed in
  if z >= 8 then
    gc.color = Color { r = 0, g = 0, b = 0, a = 40 }
    gc:beginPath()
    for x = 0, W do gc:moveTo(ox + x * z + 0.5, oy); gc:lineTo(ox + x * z + 0.5, oy + H * z) end
    for y = 0, H do gc:moveTo(ox, oy + y * z + 0.5); gc:lineTo(ox + W * z, oy + y * z + 0.5) end
    gc:stroke()
  end
  gc.color = T.border
  gc:strokeRect(Rectangle(ox - 1, oy - 1, W * z + 2, H * z + 2))
  -- other objects' faces, faint
  local function poly(f, dx, dy)
    gc:beginPath()
    for k, uv in ipairs(f.uv) do
      local x, y = ox + (uv[1] + dx) * z, oy + (uv[2] + dy) * z
      if k == 1 then gc:moveTo(x, y) else gc:lineTo(x, y) end
    end
    gc:closePath()
  end
  local hid = hiddenSet()
  gc.color = Color { r = 255, g = 255, b = 255, a = 60 }
  for _, f in ipairs(S.mesh.faces) do
    if f.o ~= S.active and f.uv and not hid[f.o] then poly(f, 0, 0); gc:stroke() end
  end
  local d = S.drag
  local mdx, mdy = 0, 0
  if d and d.kind == "uvmove" then mdx, mdy = d.du, d.dv end
  local sel = S.uvSel or {}
  -- moving: show the pixels travelling with the selection
  if d and d.kind == "uvmove" and (mdx ~= 0 or mdy ~= 0) then
    local R = X.uvSelRect(sel)
    if R then
      gc.color = T.editorFace
      gc:fillRect(Rectangle(ox + R.x * z, oy + R.y * z, R.w * z, R.h * z))
      gc:drawImage(S.uvImg, Rectangle(R.x, R.y, R.w, R.h), Rectangle(ox + (R.x + mdx) * z, oy + (R.y + mdy) * z, R.w * z, R.h * z))
    end
  end
  for _, fi in ipairs(X.uvFaces()) do
    local f = S.mesh.faces[fi]
    if sel[fi] then
      poly(f, mdx, mdy)
      gc.color = Color { r = 255, g = 150, b = 40, a = 70 }
      gc:fill()
      poly(f, mdx, mdy)
      gc.color = T.orange
      gc.strokeWidth = 2
      gc:stroke()
      gc.strokeWidth = 1
      -- corner handles
      for _, uv in ipairs(f.uv) do
        local hx, hy = ox + (uv[1] + mdx) * z, oy + (uv[2] + mdy) * z
        gc.color = T.border
        gc:fillRect(Rectangle(floor(hx) - 3, floor(hy) - 3, 7, 7))
        gc.color = Color { r = 255, g = 255, b = 255 }
        gc:fillRect(Rectangle(floor(hx) - 2, floor(hy) - 2, 5, 5))
      end
    else
      poly(f, 0, 0)
      gc.color = Color { r = 255, g = 255, b = 255, a = 190 }
      gc:stroke()
    end
  end
  if d and d.kind == "uvbox" then
    gc.color = Color { r = 255, g = 255, b = 255 }
    gc:strokeRect(Rectangle(vx + min(d.x0, d.x1), vy + min(d.y0, d.y1), abs(d.x1 - d.x0) + 1, abs(d.y1 - d.y0) + 1))
  end
  if pcl then pcall(function() gc:restore() end) end
end

function X.uvDown(ev)
  local lx, ly = S.mouse.lx, S.mouse.ly
  if ev.button == MouseButton.RIGHT or ev.button == MouseButton.MIDDLE or (ev.button == MouseButton.LEFT and ev.spaceKey) then
    S.drag = { kind = "uvpan", x = ev.x, y = ev.y }
    return
  end
  if ev.button ~= MouseButton.LEFT then return end
  S.uvSel = S.uvSel or {}
  if not S.uvView then X.uvFit() end
  -- a corner of a selected face: drag just that corner (and the same corner
  -- of neighbouring faces that share it)
  local vw = S.uvView
  local bestD, hitFi, hitK = 7 * 7
  for fi2 in pairs(S.uvSel) do
    local f = S.mesh.faces[fi2]
    for k, uv in ipairs(f and f.uv or {}) do
      local sx, sy = X.uvToScreen(uv[1], uv[2])
      local d = (sx - lx) ^ 2 + (sy - ly) ^ 2
      if d < bestD then bestD, hitFi, hitK = d, fi2, k end
    end
  end
  if hitFi then
    local f = S.mesh.faces[hitFi]
    local vi, u0 = f.v[hitK], f.uv[hitK]
    local targets = {}
    for _, gi in ipairs(X.uvFaces()) do
      local g = S.mesh.faces[gi]
      for k, uv in ipairs(g.uv) do
        if g.v[k] == vi and abs(uv[1] - u0[1]) < 1e-3 and abs(uv[2] - u0[2]) < 1e-3 then
          targets[#targets+1] = { fi = gi, k = k }
        end
      end
    end
    S.drag = { kind = "uvvert", targets = targets, u0 = u0[1], v0 = u0[2], du = 0, dv = 0,
      mu = (lx - vw.ox) / vw.zoom, mv = (ly - vw.oy) / vw.zoom }
    return
  end
  local fi = X.uvFaceAt(lx, ly)
  if fi and S.uvSel[fi] and not ev.shiftKey then
    local u, v = X.uvFromScreen(lx, ly)
    S.drag = { kind = "uvmove", u0 = u, v0 = v, du = 0, dv = 0 }
    return
  end
  if fi then
    if ev.shiftKey then
      if S.uvSel[fi] then S.uvSel[fi] = nil else S.uvSel[fi] = true end
    else
      S.uvSel = { [fi] = true }
    end
    local u, v = X.uvFromScreen(lx, ly)
    S.drag = { kind = "uvmove", u0 = u, v0 = v, du = 0, dv = 0 }
  else
    if not ev.shiftKey then S.uvSel = {} end
    S.drag = { kind = "uvbox", x0 = lx, y0 = ly, x1 = lx, y1 = ly }
  end
  requestPaint()
end

function X.uvMove(ev)
  local d = S.drag
  if not d then requestPaint(); return end
  local lx, ly = S.mouse.lx, S.mouse.ly
  if d.kind == "uvpan" and S.uvView then
    S.uvView.ox = S.uvView.ox + (ev.x - d.x)
    S.uvView.oy = S.uvView.oy + (ev.y - d.y)
    d.x, d.y = ev.x, ev.y
  elseif d.kind == "uvmove" then
    local u, v = X.uvFromScreen(lx, ly)
    d.du, d.dv = floor(u - d.u0 + 0.5), floor(v - d.v0 + 0.5)   -- whole pixels
    S.modalInfo = "Move: " .. d.du .. ", " .. d.dv .. " px"
  elseif d.kind == "uvbox" then
    d.x1, d.y1 = lx, ly
  elseif d.kind == "uvvert" then
    local u, v = X.uvFromScreen(lx, ly)
    local du, dv = floor(u - d.mu + 0.5), floor(v - d.mv + 0.5)
    if du ~= d.du or dv ~= d.dv then
      d.du, d.dv = du, dv
      for _, t in ipairs(d.targets) do
        S.mesh.faces[t.fi].uv[t.k] = { d.u0 + du, d.v0 + dv }
      end
      S.modalInfo = "Corner: " .. du .. ", " .. dv .. " px"
    end
  end
  requestPaint()
end

function X.uvUp(ev)
  local d = S.drag
  S.drag = nil
  S.modalInfo = nil
  if not d then return end
  if d.kind == "uvvert" then
    if d.du ~= 0 or d.dv ~= 0 then
      local nu, nv = d.u0 + d.du, d.v0 + d.dv
      if nu < 0 or nv < 0 or nu > S.sprite.width or nv > S.sprite.height then
        for _, t in ipairs(d.targets) do S.mesh.faces[t.fi].uv[t.k] = { d.u0, d.v0 } end
        say("That would leave the texture", true)
      else
        commitMesh("Move UV corner")
        say("Corner moved: the face now shows that part of the texture")
      end
    end
  elseif d.kind == "uvmove" and (d.du ~= 0 or d.dv ~= 0) then
    X.uvApply("move", d.du, d.dv)
  elseif d.kind == "uvbox" then
    local u0, v0 = X.uvFromScreen(min(d.x0, d.x1), min(d.y0, d.y1))
    local u1, v1 = X.uvFromScreen(max(d.x0, d.x1), max(d.y0, d.y1))
    for _, fi in ipairs(X.uvFaces()) do
      local r = M.uvRect(S.mesh.faces[fi])
      local cx, cy = r.x + r.w / 2, r.y + r.h / 2
      if cx >= u0 and cx <= u1 and cy >= v0 and cy <= v1 then S.uvSel[fi] = true end
    end
  end
  requestPaint()
end

function X.uvWheel(dy)
  local vw = S.uvView
  local lx, ly = S.mouse.lx, S.mouse.ly
  local u, v = X.uvFromScreen(lx, ly)
  local nz = max(1, min(64, dy > 0 and floor(vw.zoom / 1.5) or ceil(vw.zoom * 1.5)))
  if nz == vw.zoom then nz = max(1, min(64, vw.zoom + (dy > 0 and -1 or 1))) end
  vw.zoom = nz
  vw.ox, vw.oy = floor(lx - u * nz), floor(ly - v * nz)
  requestPaint()
end

function X.uvKey(k, shift, ctrl)
  if k == "a" then
    local all = {}
    local any = next(S.uvSel or {}) ~= nil
    if not any and #X.uvFaces() == 0 then say("This object has no faces on the texture") end
    if not any then for _, fi in ipairs(X.uvFaces()) do all[fi] = true end end
    S.uvSel = all
  elseif k == "l" then
    local hov = S.mouse and X.uvFaceAt(S.mouse.lx, S.mouse.ly)
    local start = hov or next(S.uvSel or {})
    if start then
      S.uvSel = S.uvSel or {}
      for fi in pairs(X.uvLinked(start)) do S.uvSel[fi] = true end
    else say("Point at a face or select one first") end
  elseif k == "r" then X.uvApply("rot")
  elseif k == "x" then X.uvApply("flipx")
  elseif k == "y" then X.uvApply("flipy")
  elseif k == "equal" or k == "numpadadd" then X.uvApply("scale", 2)
  elseif k == "minus" or k == "numpadsubtract" then X.uvApply("scale", 0.5)
  elseif k == "home" then X.uvFit()
  elseif k == "u" then X.uvReset()
  elseif k == "arrowleft" then X.uvApply("move", shift and -8 or -1, 0)
  elseif k == "arrowright" then X.uvApply("move", shift and 8 or 1, 0)
  elseif k == "arrowup" then X.uvApply("move", 0, shift and -8 or -1)
  elseif k == "arrowdown" then X.uvApply("move", 0, shift and 8 or 1)
  else return false end
  requestPaint()
  return true
end

local ADJ_ROW = 18
-- onion skin: the animated objects on the frames before / after, as faint
-- wireframes (red = before, green = after), Object Mode only
function X.drawOnion(gc, vx, vy)
  if S.onion == false or S.mode ~= "object" or not S.sprite or not S.V then return end
  local n = #S.sprite.frames
  if n < 2 then return end
  local data = X.animData(true)
  if not next(data.objs) then return end
  local mesh = S.mesh
  -- edges of animated objects (cached per model / animation version)
  local oc = S.onionCache
  if not (oc and oc.mesh == mesh and oc.rev == S.rev and oc.token == S.animToken) then
    local anim = {}
    for oi, o in ipairs(mesh.objects) do if data.objs[tostring(o.uid)] then anim[oi] = true end end
    anim = M.withChildren(mesh, anim)
    for oi in pairs(hiddenSet()) do anim[oi] = nil end
    local seen, edges = {}, {}
    for _, f in ipairs(mesh.faces) do
      if anim[f.o] then
        local m = #f.v
        for k = 1, m do
          local a, b = f.v[k], f.v[k % m + 1]
          local key = M.ekey(a, b)
          if not seen[key] then seen[key] = true; edges[#edges+1] = a; edges[#edges+1] = b end
        end
      end
    end
    oc = { mesh = mesh, rev = S.rev, token = S.animToken, edges = edges }
    S.onionCache = oc
  end
  if #oc.edges == 0 or #oc.edges > 6000 then return end
  local cur = X.curFrame()
  local ps = S.ps
  for _, side in ipairs({ { cur - 1, Color { r = 255, g = 90, b = 90, a = 110 } }, { cur + 1, Color { r = 90, g = 230, b = 120, a = 110 } } }) do
    local fr = side[1]
    local lc = S.onionLines and S.onionLines[fr]
    if fr >= 1 and fr <= n and lc and lc.V == S.V and lc.oc == oc and lc.vx == vx and lc.vy == vy then
      gc.color = side[2]
      gc.strokeWidth = 1
      gc:beginPath()
      local L = lc.lines
      for k = 1, #L, 4 do gc:moveTo(L[k], L[k + 1]); gc:lineTo(L[k + 2], L[k + 3]) end
      gc:stroke()
    elseif fr >= 1 and fr <= n then
      local lines = {}
      local pm = X.posedMesh(fr, data)
      local proj = {}
      local function P(vi)
        local p = proj[vi]
        if p == nil then
          local x, y = R.project(S.V, pm.verts[vi])
          p = x and { vx + x * ps, vy + y * ps } or false
          proj[vi] = p
        end
        return p
      end
      gc.color = side[2]
      gc.strokeWidth = 1
      gc:beginPath()
      local e = oc.edges
      for k = 1, #e, 2 do
        local a, b = P(e[k]), P(e[k + 1])
        if a and b then
          gc:moveTo(a[1], a[2]); gc:lineTo(b[1], b[2])
          lines[#lines+1] = a[1]; lines[#lines+1] = a[2]; lines[#lines+1] = b[1]; lines[#lines+1] = b[2]
        end
      end
      gc:stroke()
      if not S.onionLines or S.onionLines.V ~= S.V then S.onionLines = { V = S.V } end
      S.onionLines[fr] = { V = S.V, oc = oc, vx = vx, vy = vy, lines = lines }
    end
  end
end

-------------------------------------------------------------------------------
-- the frame strip under the 3D view: Aseprite's frames with a dot where the
-- selected objects have keys. Upper row: click / drag = go there. Lower row:
-- drag a dot = move the key.
-------------------------------------------------------------------------------
local STRIP_H = 26

function X.stripHeight()
  if not S.sprite or not S.mesh or S.mode == "uvedit" then return 0 end
  return #S.sprite.frames >= 2 and STRIP_H or 0
end

-- whose keys the strip works on: the selected objects, or all
function X.stripUids()
  local uids = {}
  for _, oi in ipairs(X.selectedObjects()) do uids[tostring(S.mesh.objects[oi].uid)] = true end
  if next(uids) == nil then for _, o in ipairs(S.mesh.objects) do uids[tostring(o.uid)] = true end end
  return uids
end

function X.stripFrameAt(x)
  local st = S.strip
  if not st then return 1 end
  return max(1, min(st.n, st.first + floor((x - st.x) / st.cw)))
end

function X.gotoFrame(f)
  if S.sprite.frames[f] and f ~= X.curFrame() then app.frame = S.sprite.frames[f] end
end

function X.stripMove(x)
  local d = S.drag
  d.to = X.stripFrameAt(x)
  if d.row == "scrub" then X.gotoFrame(d.to) end
  requestPaint()
end

function X.stripUp(d)
  if d.row ~= "key" then return end
  if d.to == d.from then X.gotoFrame(d.to) else X.moveKeys(d.from, d.to) end
end

function X.drawStrip(gc)
  local h = S.stripH or 0
  if h == 0 then return end
  local x0, y0 = TOOL_W, S.ch - STATUS_H - h
  local w = S.cw - x0
  gc.color = T.border
  gc:fillRect(Rectangle(x0, y0, w, 1))
  gc.color = T.face
  gc:fillRect(Rectangle(x0, y0 + 1, w, h - 1))
  local data = X.animData(true)
  local bx = x0 + 3
  local function b(o) button(gc, bx, y0 + 4, 20, 19, o); bx = bx + 20 end
  b { icon = S.playTimer and "stop" or "play", active = S.playTimer ~= nil, tip = TIPS.play, action = X.togglePlay }
  b { icon = "loop", style = "set", active = data.loop, tip = TIPS.loop, action = X.toggleLoop }
  b { icon = "record", style = "set", active = S.autoKey, tip = TIPS.autokey, action = X.toggleAutoKey }
  bx = bx + 4
  local n, cur = #S.sprite.frames, X.curFrame()
  local cw = max(7, min(22, floor((w - (bx - x0) - 6) / n)))
  local shown = min(n, floor((w - (bx - x0) - 6) / cw))
  local first = min(max(1, n - shown + 1), max(1, (S.strip and S.strip.first) or 1))
  if not S.drag then
    if cur < first then first = cur elseif cur >= first + shown then first = cur - shown + 1 end
  end
  S.strip = { x = bx, cw = cw, n = n, first = first }
  local ry, ky = y0 + 3, y0 + 13          -- the two rows
  gc.color = T.border
  gc:fillRect(Rectangle(bx - 1, ry - 1, shown * cw + 2, h - 3))
  -- keys: mine = the selected objects', other = the rest
  local mine, other, uids = {}, {}, X.stripUids()
  for uid, keys in pairs(data.objs) do
    for _, k in ipairs(keys) do if uids[uid] then mine[k.f] = true else other[k.f] = true end end
  end
  local d = S.drag and S.drag.kind == "strip" and S.drag or nil
  local every = cw >= 14 and 1 or 5
  for i = 0, shown - 1 do
    local f = first + i
    local x = bx + i * cw
    local on = f == cur
    gc.color = on and T.tlActive or T.tlFace
    gc:fillRect(Rectangle(x, ry, cw - 1, 9))
    gc:fillRect(Rectangle(x, ky, cw - 1, 9))
    if f == 1 or f % every == 0 or on then
      local txt = tostring(f)
      if textW(gc, txt) <= cw or every > 1 then
        gc.color = on and T.tlActiveText or T.tlText
        gc:fillText(txt, x + max(0, (cw - textW(gc, txt)) // 2), ry + (9 - textH(gc)) // 2)
      end
    end
    local hasMine = mine[f]
    if d and d.row == "key" and d.to ~= d.from then
      if f == d.from then hasMine = false elseif f == d.to then hasMine = true end
    end
    if hasMine or other[f] then
      local cx, cy = x + (cw - 1) // 2, ky + 4
      gc.color = T.border
      for r = -3, 3 do gc:fillRect(Rectangle(cx - (3 - abs(r)), cy + r, (3 - abs(r)) * 2 + 1, 1)) end
      gc.color = hasMine and Color { r = 255, g = 200, b = 60 } or T.disabled
      for r = -2, 2 do gc:fillRect(Rectangle(cx - (2 - abs(r)), cy + r, (2 - abs(r)) * 2 + 1, 1)) end
    end
  end
  -- tags: a line in the tag's color over its frames
  for _, t in ipairs(S.sprite.tags) do
    local a, z = max(first, t.fromFrame.frameNumber), min(first + shown - 1, t.toFrame.frameNumber)
    if a <= z then
      gc.color = t.color
      gc:fillRect(Rectangle(bx + (a - first) * cw, ry - 1, (z - a + 1) * cw - 1, 2))
    end
  end
  hit(bx, ry - 2, shown * cw, 11, function()
    S.drag = { kind = "strip", row = "scrub" }
    X.stripMove(S.mouse.x)
  end, { tip = TIPS.frames })
  hit(bx, ky, shown * cw, 10, function()
    local f = X.stripFrameAt(S.mouse.x)
    S.drag = { kind = "strip", row = mine[f] and "key" or "scrub", from = f, to = f }
    if not mine[f] then X.stripMove(S.mouse.x) end
  end, { tip = TIPS.keys })
end

function X.toggleAutoKey()
  S.autoKey = not S.autoKey
  prefs.autoKey = S.autoKey
  say(S.autoKey and "Auto-key: every move, rotate or scale in Object Mode makes a key on the current frame"
    or "Auto-key off: objects without keys move on every frame")
end

-- what is happening during a transform: the axis as a line through the model,
-- and the numbers in the top left corner
function X.drawModal(gc, vx, vy)
  local m = S.modal
  if m and S.V then
    local ps = S.ps
    local function line(dir, color)
      local segs = {}
      for s = -1, 1, 2 do
        local px, py = R.project(S.V, m.center)
        -- as far as the camera can see it
        for _, l in ipairs({ 2000, 500, 120, 30, 8 }) do
          local qx, qy = R.project(S.V, V3.add(m.center, V3.scale(dir, l * s)))
          if px and qx and abs(qx) < 20000 and abs(qy) < 20000 then
            segs[#segs+1] = { px * ps, py * ps, qx * ps, qy * ps }
            break
          end
        end
      end
      strokeSegs(gc, segs, color, 1, vx, vy)
    end
    local colors = { x = T.x, y = T.y, z = T.z, normal = T.loopCut }
    if m.axis then line(m.axis, colors[m.axisName] or T.loopCut) end
    if m.plane then for _, n in ipairs({ "x", "y", "z" }) do if n ~= m.plane then line(AXES[n], colors[n]) end end end
    if m.target then
      local tx, ty = R.project(S.V, m.target)
      if tx then
        gc.color = T.loopCut
        gc:strokeRect(Rectangle(vx + floor(tx * ps) - 5, vy + floor(ty * ps) - 5, 11, 11))
      end
    end
  end
  local text = m and m.info or S.slide and S.modalInfo
  if text then
    -- same look as the frame number, and below it
    local y = vy + (S.mode == "object" and 26 or 4)
    gc.color = Color { r = 0, g = 0, b = 0, a = 150 }
    gc:fillRect(Rectangle(vx + 6, y, textW(gc, text) + 10, textH(gc) + 6))
    gc.color = Color { r = 255, g = 220, b = 60 }
    gc:fillText(text, vx + 11, y + 3)
  end
end

function X.drawAdjust(gc, vx, vy)
  local a = S.adjust
  if not a or S.mode == "uvedit" then return end
  if a.rev ~= S.rev or a.steps ~= X.undoSteps() then S.adjust = nil; return end
  local specs = a.specs or M.PRIM_PARAMS[a.kind] or {}
  local w = max(150, textW(gc, a.title or ("Adjust " .. (PRIM_NAMES[a.kind] or a.kind))) + 26)
  for _, sp in ipairs(specs) do w = max(w, textW(gc, sp[2]) + 78) end
  local h = 20 + #specs * ADJ_ROW + 4
  local x = vx + 6
  local y = max(vy + 2, S.ch - STATUS_H - (S.stripH or 0) - h - 6)
  S.cornerBox = { y = y, r = x + w }
  hit(x, y, w, h, function() end)   -- clicks between the buttons stay here
  gc.color = T.border
  gc:fillRect(Rectangle(x - 1, y - 1, w + 2, h + 2))
  gc.color = T.face
  gc:fillRect(Rectangle(x, y, w, h))
  gc.color = T.tlActive
  gc:fillRect(Rectangle(x, y, w, 16))
  gc.color = T.tlActiveText
  gc:fillText(a.title or ("Adjust " .. (PRIM_NAMES[a.kind] or a.kind)), x + 4, y + (16 - textH(gc)) // 2)
  button(gc, x + w - 16, y + 1, 15, 14, { label = "x", style = "flat",
    tip = { "Close", nil, "Keeps the shape as it is." }, action = function() S.adjust = nil; sceneChanged() end })
  local ry = y + 20
  for _, sp in ipairs(specs) do
    local key = sp[1]
    gc.color = T.text
    gc:fillText(sp[2], x + 4, ry + (ADJ_ROW - textH(gc)) // 2)
    local bx = x + w - 4 - 16 - 30 - 16
    button(gc, bx, ry + 1, 16, ADJ_ROW - 2, { label = "-", action = function() X.adjustShape(key, S.lastShift and -4 or -1) end,
      tip = { sp[2], "wheel", "Click to change (Shift = 4 at a time), or turn the mouse wheel over the number." } })
    local v = a.params[key]
    local val = (v == floor(v)) and tostring(floor(v)) or string.format("%.1f", v)
    gc.color = T.listFace
    gc:fillRect(Rectangle(bx + 16, ry + 1, 30, ADJ_ROW - 2))
    gc.color = T.listText
    gc:fillText(val, bx + 16 + (30 - textW(gc, val)) // 2, ry + (ADJ_ROW - textH(gc)) // 2)
    hit(bx + 16, ry + 1, 30, ADJ_ROW - 2, function() end, { id = "adj:" .. key, tip = { sp[2], "wheel", "Turn the mouse wheel over the number to change it." } })
    button(gc, bx + 46, ry + 1, 16, ADJ_ROW - 2, { label = "+", action = function() X.adjustShape(key, S.lastShift and 4 or 1) end })
    ry = ry + ADJ_ROW
  end
end

local function onPaint(ev)
  pcall(X.fixFrame)
  pcall(X.pushActiveLayer)
  local gc = ev.context
  gc.antialias = false
  S.cw, S.ch = gc.width, gc.height
  S.hits = {}
  S.cornerBox = nil
  S.stripH = X.stripHeight()
  if S.page then S.stripH = 0; S.page.paint(gc); return end

  local vx, vy, vw, vh = viewport()
  -- (deleting frames can move the active one without a site event)
  if S.sprite and S.mesh and S.tex and not S.stroke and S.tex.frame ~= X.frameNow().frameNumber then
    S.texDirty, S.sceneDirty = true, true
  end
  if S.sprite and S.mesh and S.mode == "uvedit" then
    X.uvDraw(gc, vx, vy, vw, vh)
    X.drawUVInfo(gc, vx, vy, vw)
    drawOutliner(gc)
  elseif S.sprite and S.mesh then
    updateDisplay()
    X.drawRefs(gc, vx, vy, vw, vh, false)
    gc:drawImage(S.display, vx, vy)
    X.drawRefs(gc, vx, vy, vw, vh, true)
    drawOverlay(gc, vx, vy)
    X.drawPivots(gc, vx, vy)
    X.drawModal(gc, vx, vy)
    X.drawAdjust(gc, vx, vy)
    if X.drawBrushPreview then X.drawBrushPreview(gc, vx, vy) end   -- (x_paint.lua)
    for _, fn in ipairs(X.overlays) do fn(gc, vx, vy) end
    if #S.mesh.objects == 0 then
      X.drawChoices(gc, "This model is empty", {
        { "Add Cube", "the classic start", function() opAddPrimitive("cube") end },
        { "Ready Models...", "a character, a tree, a chest: paint them or change their shape", function()
          openMenu("ready", S.mouse and S.mouse.x or 60, S.mouse and S.mouse.y or 60); S.menu.float = true end },
        { "Add Another Shape...", "sphere, cylinder, cone, torus, lathe...", function()
          if S.mode ~= "object" then setMode("object") end
          openMenu("add", S.mouse and S.mouse.x or 60, S.mouse and S.mouse.y or 60); S.menu.float = true end } })
    else X.drawSteps(gc) end
    if S.drag and S.drag.kind == "box" and S.drag.moved then
      local d = S.drag
      gc.color = Color { r = 255, g = 255, b = 255 }
      gc:strokeRect(Rectangle(vx + min(d.x0, d.x1), vy + min(d.y0, d.y1), abs(d.x1 - d.x0) + 1, abs(d.y1 - d.y0) + 1))
    end
    drawGizmo(gc)
    drawOutliner(gc)
  else
    gc.color = T.editorFace
    gc:fillRect(Rectangle(vx, vy, vw, vh))
    X.drawEmpty(gc)
  end
  X.drawStrip(gc)
  drawShelf(gc)
  drawHeader(gc)
  X.findDraw(gc)
  X.helpDraw(gc)
  drawStatus(gc)
  drawMenu(gc)
  drawTooltip(gc)
  drawGrip(gc)
end

-------------------------------------------------------------------------------
-- input
-------------------------------------------------------------------------------
local function hitAt(x, y)
  if not S.hits then return nil end
  for i = #S.hits, 1, -1 do
    local h = S.hits[i]
    if x >= h.x and y >= h.y and x < h.x + h.w and y < h.y + h.h then return h end
  end
  return nil
end

local function inViewport(x, y)
  local vx, vy, vw, vh = viewport()
  return x >= vx and y >= vy and x < vx + vw and y < vy + vh
end

local function setMouse(ev)
  local vx, vy = viewport()
  S.mouse = { x = ev.x, y = ev.y, lx = ev.x - vx, ly = ev.y - vy }
  S.lastShift = ev.shiftKey
end

-- the view gets coarser while it moves, but only when full frames are too slow
local function lowresOn()
  if S.fullMs and S.fullMs < 8 then return end
  if not S.lowres and S.pixelScale < 3 then S.lowres = true; S.sceneDirty = true end
end

local function lowresOffLater()
  if not S.lowres then return end
  if S.timer then
    S.timer:stop()
    S.timer:start()
  else
    S.lowres = false; sceneChanged()
  end
end

local function hideTip()
  S.tipShow = false
  if S.tipTimer then pcall(function() S.tipTimer:stop() end) end
end

local function absPos(ev)
  local b = S.dlg.bounds
  return b.x + ev.x, b.y + ev.y
end

-- right click: selects what is under the mouse when nothing there is selected
function X.openContext(x, y)
  if S.loopCut then S.loopCut = nil; say("Cancelled"); requestPaint(); return end
  local vx, vy = viewport()
  local lx, ly = x - vx, y - vy
  if S.mode == "object" then
    local p = pickAt(lx, ly)
    local f = p and S.mesh.faces[p.face]
    if f and not S.objSel[f.o] then clickSelect(lx, ly, false) end
  elseif S.mode == "edit" then
    if next(S.sel.verts) == nil and next(S.sel.edges) == nil and next(S.sel.faces) == nil then clickSelect(lx, ly, false) end
  elseif S.mode == "uvedit" and S.uvView then
    local fi = X.uvFaceAt(lx, ly)
    if fi and not (S.uvSel and S.uvSel[fi]) then S.uvSel = { [fi] = true } end
  end
  openMenu("context", x, y)
  S.menu.float = true
  sceneChanged()
end

local function onMouseDown(ev)
  setMouse(ev)
  S.noKeys = nil
  hideTip()
  if S.page then S.page.down(ev); return end
  local x, y = ev.x, ev.y

  if S.menu and X.menuDown(ev) then
    if S then sceneChanged() end
    return
  end
  if S.help then
    local r = S.help.rect
    if not r or x < r.x or y < r.y or y >= r.y + r.h or x >= r.x + r.w or (y < r.y + 20 and x >= r.x + r.w - 24) then S.help = nil end
    requestPaint()
    return
  end
  if S.find then
    local inside, i = X.findAt(x, y)
    if i then X.findRun(i) elseif not inside then S.find = nil end
    requestPaint()
    return
  end

  if S.modal then
    if ev.button == MouseButton.LEFT then confirmModal() else cancelModal() end
    return
  end
  if S.slide then X.slideEnd(ev.button == MouseButton.LEFT); return end

  local side = ev.button == MouseButton.LEFT and gripAt(x, y)
  if side then
    local ax, ay = absPos(ev)
    S.drag = { kind = "resize", side = side, ax = ax, ay = ay, m0 = margins() }
    return
  end

  local h = hitAt(x, y)
  if h and ev.button == MouseButton.LEFT then
    if h.id == "gizmo" then
      S.drag = { kind = "gizmo", x = x, y = y, sx = x, sy = y, action = h.action }
    else
      h.action()
      requestPaint()
    end
    return
  end
  -- drag inside the gizmo ball = orbit
  local gx, gy = gizmoCenter()
  if (x - gx)^2 + (y - gy)^2 <= GIZMO_R^2 and ev.button == MouseButton.LEFT then
    S.drag = { kind = "orbit", x = x, y = y }
    return
  end

  if h and h.alt and ev.button == MouseButton.RIGHT then h.alt(); requestPaint(); return end
  if not inViewport(x, y) or not S.mesh then return end
  if h and h.ctx and ev.button == MouseButton.RIGHT then
    if h.ctx(x, y) then requestPaint() else X.openContext(x, y) end
    return
  end
  if h and h.id ~= "gizmo" and ev.button == MouseButton.RIGHT then return end
  if S.mode == "uvedit" then
    X.uvDown(ev)
    if ev.button == MouseButton.RIGHT and S.drag then S.drag.click = { x = x, y = y } end
    return
  end
  local orbitBtn = ev.button == MouseButton.RIGHT or ev.button == MouseButton.MIDDLE
    or (ev.button == MouseButton.LEFT and ev.spaceKey)
  if orbitBtn then
    S.drag = { kind = ev.shiftKey and "pan" or (ev.ctrlKey or ev.metaKey) and "zoom" or "orbit", x = x, y = y, lx = S.mouse.lx, ly = S.mouse.ly }
    -- a right click without dragging opens the menu
    if ev.button == MouseButton.RIGHT then S.drag.click = { x = x, y = y } end
    return
  end
  if ev.button ~= MouseButton.LEFT then return end

  local lx, ly = S.mouse.lx, S.mouse.ly
  if S.loopCut then X.doLoopCut(lx, ly); requestPaint(); return end
  local td = X.toolDefs[S.mode .. ":" .. tostring(currentTool())]
  -- (selecting tools work on closed layers too)
  if S.mode == "paint" and not ev.altKey and S.paintTool ~= "pick" and not (td and td.noPick) then
    local p = pickAt(lx, ly)
    if p and X.paintOn(p.face) == false then requestPaint(); return end
  end
  if td and td.down and not (S.mode == "paint" and ev.altKey and not td.noPick) then
    if td.down(ev, lx, ly) then S.drag = { kind = "tool", def = td } end
    requestPaint()
    return
  end
  if S.mode == "paint" then
    local hitp = pickAt(lx, ly)
    if ev.altKey or S.paintTool == "pick" then
      if hitp then pickColor(hitp) end
      requestPaint()
      return
    end
    if S.paintTool == "fill" then
      if hitp then fillAt(hitp, ev.shiftKey) end
      return
    end
    local shapeKind = (S.paintTool == "line" or S.paintTool == "rect" or S.paintTool == "ellipse") and S.paintTool or nil
    if shapeKind then
      if not (hitp and hitp.tx) then return end
      beginStroke()
      S.stroke.shape = { kind = shapeKind, face = hitp.face, tx = hitp.tx, ty = hitp.ty }
      if not X.canTexel(hitp.face, hitp.tx, hitp.ty) then X.maskNote(hitp) end
      X.updateShape(lx, ly, false)
      S.drag = { kind = "paint" }
      requestPaint()
      return
    end
    beginStroke()
    -- Shift+click: straight line from the last painted point
    local lp = S.lastPaint
    if lp and lp.mesh ~= S.mesh then lp = nil end
    local fx, fy
    if ev.shiftKey and lp and lp.face and hitp and hitp.tx and S.mesh.faces[lp.face] and S.B.fbox[lp.face] then
      fx, fy = X.texelSeenFrom(lp.face, hitp.face, hitp.tx, hitp.ty)
    end
    if fx then
      -- on connected faces: a clean line of texels, whatever the view did since
      local changed = {}
      local value = S.paintTool ~= "erase" and app.fgColor.rgbaPixel or 0
      local pts = X.brushed(X.shapeTexels("line", lp.tx, lp.ty, fx, fy))
      for _, p in ipairs(X.spreadTexels(lp.face, pts)) do
        strokePixel(p[1], p[2], value ~= 0 and p[3] or value, changed, p[4])
      end
      recolorAll(changed)
      S.stroke.lastHit = hitp
    elseif ev.shiftKey and lp and lp.view == X.viewId() then
      paintLine(lp[1], lp[2], lx, ly)
    else
      if hitp and hitp.tx and not X.canTexel(hitp.face, hitp.tx, hitp.ty) then X.maskNote(hitp) end
      paintLine(lx, ly, lx, ly)
    end
    S.stroke.lastX, S.stroke.lastY = lx, ly
    S.drag = { kind = "paint" }
    requestPaint()
    return
  end
  if S.mode == "edit" and ev.altKey then
    loopSelect(lx, ly, ev.shiftKey, ev.ctrlKey or ev.metaKey)
    return
  end
  S.drag = { kind = "press", tool = currentTool(), x0 = lx, y0 = ly, x1 = lx, y1 = ly, moved = false, shift = ev.shiftKey }
end

local function onMouseMove(ev)
  setMouse(ev)
  if S.page then S.page.move(ev); return end
  local lx, ly = S.mouse.lx, S.mouse.ly
  local d = S.drag

  if d and d.kind == "resize" then
    local ax, ay = absPos(ev)
    local dx, dy = ax - d.ax, ay - d.ay
    local m = { l = d.m0.l, t = d.m0.t, r = d.m0.r, b = d.m0.b }
    if d.side == "l" then m.l = d.m0.l + dx
    elseif d.side == "r" then m.r = d.m0.r - dx
    elseif d.side == "t" then m.t = d.m0.t + dy
    else m.b = d.m0.b - dy end
    prefs.margins = m
    applyBounds()
    requestPaint()
    return
  end

  if d and d.kind == "strip" then X.stripMove(ev.x); return end
  if S.menu then X.menuMove(ev); requestPaint(); return end
  if S.help then requestPaint(); return end
  if S.find then
    local _, i = X.findAt(ev.x, ev.y)
    if i then S.find.sel = i end
    requestPaint()
    return
  end
  if d and d.click then
    if abs(ev.x - d.click.x) + abs(ev.y - d.click.y) <= 3 then return end
    d.click = nil
  end

  -- hover feedback: tooltips and resize grips
  local h = (not d) and hitAt(ev.x, ev.y) or nil
  local tip = h and h.tip or nil
  S.gripHover = (not d and not S.menu and not S.modal) and gripAt(ev.x, ev.y) or nil
  if S.gripHover then tip = TIPS.grip end
  if tip ~= S.tipFor then
    S.tipFor = tip
    S.tipShow = false
    if S.tipTimer then pcall(function() S.tipTimer:stop(); if tip then S.tipTimer:start() end end) end
  end
  S.hoverTip = tip
  S.hover = (S.mode == "paint" and inViewport(ev.x, ev.y)) and pickAt(lx, ly) or nil

  if S.modal then updateModal(lx, ly, ev.ctrlKey); return end
  if S.mode == "uvedit" then X.uvMove(ev); return end
  if S.slide then X.slideMove(lx, ly, ev.ctrlKey or ev.metaKey); return end
  if S.loopCut and inViewport(ev.x, ev.y) then X.loopCutHover(lx, ly) end

  if d and d.kind == "tool" then
    if d.def.move then d.def.move(ev, lx, ly) end
    requestPaint()
    return
  end
  if d and d.kind == "gizmo" then
    if abs(ev.x - d.sx) + abs(ev.y - d.sy) > 3 then d.kind = "orbit" end
  end
  if d and d.kind == "orbit" then
    lowresOn()
    if d.pivot == nil then d.pivot = X.orbitCenter() or false end
    X.orbit(-(ev.x - d.x) * 0.01, (ev.y - d.y) * 0.01, d.pivot or nil)
    d.x, d.y = ev.x, ev.y
    X.stepDone("orbit")
  elseif d and d.kind == "pan" then
    lowresOn()
    X.pan(ev.x - d.x, ev.y - d.y)
    d.x, d.y = ev.x, ev.y
  elseif d and d.kind == "zoom" then
    lowresOn()
    X.zoom(1.01 ^ (ev.y - d.y), d.lx, d.ly)
    d.x, d.y = ev.x, ev.y
  elseif d and d.kind == "press" then
    d.x1, d.y1 = lx, ly
    if not d.moved and abs(d.x1 - d.x0) + abs(d.y1 - d.y0) > 3 then
      d.moved = true
      if d.tool ~= "select" then
        -- tweak: if nothing is selected, grab what is under the press point
        local empty
        if S.mode == "object" then empty = next(S.objSel) == nil
        else empty = next(S.sel.verts) == nil and next(S.sel.faces) == nil and next(S.sel.edges) == nil end
        if empty then clickSelect(d.x0, d.y0, false) end
        local opts = { mx = d.x0, my = d.y0, drag = true }
        local ok
        if d.tool == "move" then opts.label = "Move"; ok = startModal("grab", opts)
        elseif d.tool == "rotate" then opts.label = "Rotate"; ok = startModal("rotate", opts)
        elseif d.tool == "scale" then opts.label = "Scale"; ok = startModal("scale", opts)
        elseif d.tool == "extrude" then opExtrude({ lx = d.x0, ly = d.y0 }); ok = S.modal ~= nil
        end
        if ok then S.modal.drag = true; S.drag = { kind = "modaldrag" }; updateModal(lx, ly, ev.ctrlKey) end
        return
      end
    end
    if d.moved then d.kind = "box" end
    requestPaint()
  elseif d and d.kind == "box" then
    d.x1, d.y1 = lx, ly
    requestPaint()
  elseif d and d.kind == "paint" and S.stroke then
    if S.stroke.shape then
      X.updateShape(lx, ly, ev.shiftKey)
    else
      paintLine(S.stroke.lastX, S.stroke.lastY, lx, ly)
      S.stroke.lastX, S.stroke.lastY = lx, ly
    end
    requestPaint()
  else
    requestPaint() -- hover feedback only, no re-render
  end
end

local function onMouseUp(ev)
  setMouse(ev)
  if S.page then S.page.up(ev); return end
  local d = S.drag
  S.drag = nil
  if S.modal and S.modal.drag then confirmModal() return end
  if d and d.kind == "strip" then X.stripUp(d); requestPaint(); return end
  if d and d.click then X.openContext(d.click.x, d.click.y); return end
  if d and d.kind:match("^uv") then S.drag = d; X.uvUp(ev); return end
  if not d then return end
  if d.kind == "gizmo" then d.action()
  elseif d.kind == "tool" then if d.def.up then d.def.up(ev, S.mouse.lx, S.mouse.ly) end
  elseif d.kind == "press" then clickSelect(d.x0, d.y0, d.shift)
  elseif d.kind == "box" then boxSelect(d)
  elseif d.kind == "paint" then
    if S.stroke and not S.stroke.shape then 
      local lh = S.stroke.lastHit
      S.lastPaint = { S.stroke.lastX, S.stroke.lastY, view = X.viewId(), mesh = S.mesh,
        face = lh and lh.face, tx = lh and lh.tx, ty = lh and lh.ty }
    end
    endStroke()
  elseif d.kind == "resize" then S.sceneDirty = true
  elseif d.kind == "orbit" or d.kind == "pan" or d.kind == "zoom" then
    if S.lowres then S.lowres = false; S.sceneDirty = true end
  end
  requestPaint()
end

local function onDblClick(ev)
  setMouse(ev)
  local h = hitAt(ev.x, ev.y)
  if h and h.dbl then h.dbl() end
  if h or S.menu or S.find or S.help or not S.mesh or not inViewport(ev.x, ev.y) then return end
  local td = X.toolDefs[S.mode .. ":" .. tostring(currentTool())]
  if td and td.dbl then td.dbl(ev, S.mouse.lx, S.mouse.ly); requestPaint() end
end

local function onWheel(ev)
  setMouse(ev)
  if S.page then S.page.wheel(ev); return end
  local dy = ev.deltaY or 0
  if S.menu or S.find or S.help then
    local d = dy > 0 and 1 or dy < 0 and -1 or 0
    if S.menu then
      local m = X.menuAt(ev.x, ev.y)
      if m and m.scrolls then X.menuScroll(m, d * 16) end
    elseif S.find then S.find.scroll = S.find.scroll + d
    else S.help.scroll = S.help.scroll + d * 22 end
    requestPaint()
    return
  end
  if dy == 0 and not (prefs.trackpad and (ev.deltaX or 0) ~= 0) then return end
  -- scroll the object list when hovering it
  if S.mesh then
    local ox, oy, ow, oh = outlinerRect()
    if ev.x >= ox and ev.x < ox + ow and ev.y >= oy and ev.y < oy + oh then
      S.outScroll = (S.outScroll or 0) + (dy > 0 and 1 or -1)
      requestPaint()
      return
    end
  end
  if S.mode == "uvedit" and S.uvView then
    if prefs.trackpad and not (ev.ctrlKey or ev.metaKey) and ev.precise ~= false then
      S.uvView.ox = S.uvView.ox - floor((ev.deltaX or 0) * 8)
      S.uvView.oy = S.uvView.oy - floor(dy * 8)
      requestPaint()
    elseif dy ~= 0 then X.uvWheel(dy) end
    return
  end
  if (S.stripH or 0) > 0 and ev.y >= S.ch - STATUS_H - S.stripH and ev.y < S.ch - STATUS_H then X.stepFrame(dy > 0 and 1 or -1); return end
  if not S.mesh then return end
  if S.adjust then
    local h = hitAt(ev.x, ev.y)
    local key = h and h.id and h.id:match("^adj:(.+)$")
    if key then X.adjustShape(key, dy > 0 and -1 or 1); return end
  end
  if S.loopCut then
    S.loopCut.cuts = max(1, min(16, S.loopCut.cuts + (dy > 0 and -1 or 1)))
    X.loopCutHover(S.mouse.lx, S.mouse.ly)
    say("Loop Cut: " .. S.loopCut.cuts .. " cut(s) - click to cut")
    requestPaint()
    return
  end
  if prefs.trackpad and not (ev.ctrlKey or ev.metaKey) and ev.precise ~= false then
    -- two-finger scroll orbits (Shift pans), pinch / Ctrl+scroll zooms
    local dx = ev.deltaX or 0
    lowresOn()
    if ev.shiftKey then X.pan(-dx * 4, -dy * 4)
    else X.orbit(-dx * 0.03, -dy * 0.03, X.orbitCenter()) end
    lowresOffLater()
    return
  end
  if (ev.ctrlKey or ev.metaKey) and (S.mode == "paint" or not prefs.trackpad) then
    X.setBrushSize(S.brush + (dy > 0 and -1 or 1))
    requestPaint()
  else
    lowresOn()
    X.zoom(dy > 0 and 1.12 or 1 / 1.12, S.mouse.lx, S.mouse.ly)
    lowresOffLater()
  end
end

local function keyName(ev)
  local code = ev.code or ""
  local k = code:match("^Key(%a)$")
  if k then return k:lower() end
  local d = code:match("^Digit(%d)$")
  if d then return d end
  local n = code:match("^Numpad(%d)$")
  if n then return "num" .. n end
  -- a Mac says NumpadDivide for the "/" key too, when it goes down, but Slash
  -- when it is let go
  if code == "NumpadDivide" then return "slash" end
  if code ~= "" and code ~= "Unidentified" then return code:lower() end
  return (ev.key or ""):lower()
end

-- camera keys shared by the 3D modes
function X.viewKey(k)
  local step = math.rad(15)
  if k == "num4" then X.orbit(-step, 0, X.orbitCenter())
  elseif k == "num6" then X.orbit(step, 0, X.orbitCenter())
  elseif k == "num8" then X.orbit(0, step, X.orbitCenter())
  elseif k == "num2" then X.orbit(0, -step, X.orbitCenter())
  elseif k == "num9" then X.orbit(math.pi, -2 * S.cam.pitch)
  elseif k == "numpadadd" then X.zoom(1 / 1.25)
  elseif k == "numpadsubtract" then X.zoom(1.25)
  elseif k == "f12" then X.renderSprites()
  elseif k == "backquote" or k == "intlbackslash" then
    openMenu("viewpoint", S.mouse and S.mouse.x or 60, S.mouse and S.mouse.y or 60)
    S.menu.float = true
  else return false end
  return true
end

function X.animKey(k, shift, ctrl, alt)
  if k == "c" and ctrl and shift and alt then
    X.openPivotMenu()
    return true
  end
  if S.mode ~= "object" then return false end
  if k == "p" and ctrl then X.setParent()
  elseif k == "p" and alt then X.clearParent()
  elseif k == "c" and ctrl and shift then X.copyPose()
  elseif k == "v" and ctrl and shift then X.pastePose(false)
  elseif k == "v" and alt and shift then X.pastePose(true)
  elseif k == "g" and alt then X.clearPose("t")
  elseif k == "r" and alt then X.clearPose("q")
  elseif k == "s" and alt then X.clearPose("s")
  elseif k == "bracketright" then X.selectChildren()
  else return false end
  return true
end

function X.keyHook(...)
  for _, fn in ipairs(X.keyHooks) do if fn(...) then return true end end
  return false
end

local function onKeyDown(ev)
  local k = keyName(ev)
  local ctrl = ev.ctrlKey or ev.metaKey
  local alt = ev.altKey
  local shift = ev.shiftKey
  local handled = true
  S.noKeys = nil
  hideTip()
  if S.page then
    if S.page.key(k, shift, ctrl, alt, ev) then pcall(function() ev:stopPropagation() end) end
    if S then requestPaint() end
    return
  end

  -- while an edit runs, other keys do nothing (here or in Aseprite)
  local modKey = k:match("^control") or k:match("^shift") or k:match("^alt") or k:match("^meta")
  if S.find then X.findKey(k, ev)
  elseif S.help then X.helpKey(k)
  elseif S.slide then
    if k == "escape" or k == "enter" or k == "numpadenter" then X.slideEnd(k ~= "escape")
    elseif ctrl and k == "z" then X.slideCancel()
    elseif S.slide.rig and X.typeNumber(S.slide, k, ev.key) then
      X.slideEdges(S.mouse and S.mouse.lx or S.slide.x0, S.mouse and S.mouse.ly or S.slide.y0, S.slide.ctrl)
    else handled = not modKey end
  elseif S.drag and S.drag.kind == "tool" then
    if k == "escape" or (ctrl and k == "z") then
      local def = S.drag.def
      S.drag = nil
      if def.cancel then def.cancel() end
    elseif S.drag.def.key and S.drag.def.key(k, shift, ctrl) then -- the tool's own
    else handled = not modKey end
  elseif S.stroke then
    if k == "escape" or (ctrl and k == "z") then S.drag = nil; X.cancelStroke() else handled = not modKey end
  elseif k == "escape" and not S.menu and not S.modal and not S.loopCut and X.keyHook(k, shift, ctrl, alt, ev) then -- a module's
  elseif k == "escape" then
    if S.menu then S.menu = nil elseif S.modal then cancelModal()
    elseif S.loopCut then S.loopCut = nil; say("Cancelled") end
  elseif S.menu then
    X.menuKey(k, ev)
  elseif S.modal then
    local m = S.modal
    if ctrl and k == "z" then cancelModal()
    elseif k == "x" or k == "y" or k == "z" then setModalAxis(k, shift)
    elseif k == "enter" or k == "numpadenter" then confirmModal()
    elseif X.typeNumber(m, k, ev.key) then X.refreshModal()
    elseif k == "v" and m.kind == "grab" then m.vsnap = not m.vsnap; X.refreshModal()
    elseif k == "g" and m.kind == "grab" and S.mode == "edit" and not m.backup then X.switchModal("slide")
    elseif k == "g" or k == "r" or k == "s" then
      local kind = k == "g" and "grab" or k == "r" and "rotate" or "scale"
      if kind ~= m.kind then X.switchModal(kind) end
    else handled = not modKey and not ctrl end
  elseif S.mesh and X.keyHook(k, shift, ctrl, alt, ev) then -- a module's key
  elseif k == "f1" or (k == "slash" and shift) or (ev.key == "?" and not ctrl) then X.openHelp()
  elseif (ctrl and shift and not alt and k == "r") or k == "f12" then X.renderSprites()
  elseif k == "f3" or (ctrl and k == "f") or (k == "slash" and not ctrl) or k == "numpaddivide" then X.openFind()
  elseif ctrl and k == "z" then if shift then redo() else undo() end
  elseif ctrl and k == "y" then redo()
  elseif k == "tab" then
    if ctrl then setMode(S.mode == "paint" and "object" or "paint")
    else setMode(S.mode == "edit" and "object" or "edit") end
  elseif k == "num1" then if ctrl then setView(180, 0) else setView(0, 0) end
  elseif k == "num3" then if ctrl then setView(-90, 0) else setView(90, 0) end
  elseif k == "num7" then if ctrl then setView(0, -89.9) else setView(0, 89.9) end
  elseif k == "num5" then X.togglePersp()
  elseif S.mesh and S.mode ~= "uvedit" and not (ctrl and k:match("^numpad")) and X.viewKey(k) then -- done there
  elseif k == "home" then frameModel(); sceneChanged()
  elseif k == "numpaddecimal" or (k == "period" and not ctrl) then frameSelected()
  elseif not S.mesh then handled = false
  elseif S.mode == "uvedit" then
    handled = X.uvKey(k, shift, ctrl)
  elseif S.mode == "paint" then
    if k == "b" and not shift then S.paintTool = "draw"
    elseif k == "e" then S.paintTool = "erase"
    elseif k == "g" then S.paintTool = "fill"
    elseif k == "i" then S.paintTool = "pick"
    elseif k == "l" then S.paintTool = "line"
    elseif k == "u" then S.paintTool = shift and "ellipse" or "rect"
    elseif k == "r" then S.paintTool = "blur"
    elseif k == "b" and shift then S.paintTool = "spray"
    elseif (k == "x" or k == "m") and shift then X.toggleMirror()
    elseif k == "m" then X.togglePaintMask()
    elseif k == "bracketleft" then X.setBrushSize(S.brush - 1)
    elseif k == "bracketright" then X.setBrushSize(S.brush + 1)
    elseif k == "z" then S.xray = not S.xray; sceneChanged()
    else handled = false end
  else
    -- object and edit mode share most keys
    if X.animKey(k, shift, ctrl, alt) then -- parents, pivots, poses
    elseif k == "g" then startModal("grab", { label = "Move" })
    elseif k == "r" and ctrl and S.mode == "edit" then X.armLoopCut()
    elseif k == "r" then startModal("rotate", { label = "Rotate" })
    elseif k == "s" then startModal("scale", { label = "Scale" })
    elseif k == "w" then setTool("select")
    elseif k == "d" and (shift or ctrl) then opDuplicate()
    elseif (k == "x" or k == "m") and shift then X.toggleMirror()
    elseif ctrl and S.mode == "edit" and (k == "equal" or k == "numpadadd" or ev.key == "+" or ev.key == "=") then X.growSel()
    elseif ctrl and S.mode == "edit" and (k == "minus" or k == "numpadsubtract" or ev.key == "-") then X.growSel(true)
    elseif ctrl and S.mode == "edit" and (k == "x" or k == "delete" or k == "backspace") then X.opDissolve()
    elseif k == "minus" then X.setGrid(-1)
    elseif k == "equal" then X.setGrid(1)
    elseif k == "x" or k == "delete" or k == "backspace" then opDelete()
    elseif k == "a" and alt and S.mode == "object" then X.togglePlay()
    elseif k == "n" and S.mode == "object" and ctrl and shift then opRename()
    elseif k == "n" and (alt or ctrl) and S.mode == "object" then X.newFrame()
    elseif k == "a" then selectAll()
    elseif k == "n" then opFlip()
    elseif k == "z" then S.xray = not S.xray; sceneChanged()
    elseif S.mode == "object" then
      if k == "i" and (alt or shift) then X.deleteKey(false)
      elseif k == "i" then X.insertKey()
      elseif k == "a" and alt then X.togglePlay()
      elseif k == "n" and alt then X.newFrame()
      elseif k == "arrowleft" then X.stepFrame(-1)
      elseif k == "arrowright" then X.stepFrame(1)
      elseif k == "c" and ctrl then X.copyObjects()
      elseif k == "v" and ctrl then X.pasteObjects()
      elseif k == "h" and alt then opHide(true)
      elseif k == "h" then opHide(false)
      elseif k == "j" and ctrl then opJoin()
      elseif k == "f2" then opRename()
      else handled = false end
    else
      if k == "e" and ctrl then X.edgeMenu()
      elseif k == "j" and not ctrl then X.opConnect()
      elseif k == "1" then setSelMode("vert")
      elseif k == "2" then setSelMode("edge")
      elseif k == "3" then setSelMode("face")
      elseif k == "e" then opExtrude()
      elseif k == "l" then selectLinked()
      elseif k == "m" then opMerge()
      elseif k == "f" then opMakeFace()
      elseif k == "p" then opSeparate()
      elseif k == "u" then opUnwrap("smart")
      elseif k == "i" then X.opInset()
      elseif k == "t" and ctrl then X.opTriangulate()
      elseif k == "b" and ctrl then X.opBevel()
      elseif k == "r" and ctrl then X.armLoopCut()
      else handled = false end
    end
  end
  -- keys we use never reach Aseprite's own shortcuts (or close the panel)
  -- nor do letters we do not use, outside Paint: Aseprite would switch its tool
  -- and take the keyboard away from the panel
  if not handled and S and S.mesh and S.mode ~= "paint" and not ctrl and k:match("^%w$") then handled = true end
  -- Space turns the view here (see onMouseDown); it must not switch Aseprite
  -- to its hand tool behind the panel
  if k == "space" then handled = true end
  -- arrows with nothing else to do go through the frames; let through, they
  -- would move the keyboard to another part of Aseprite's window
  if not handled and S and S.sprite and k:match("^arrow") and not modKey then
    local d = k == "arrowright" and 1 or k == "arrowleft" and -1
    if d and #S.sprite.frames > 1 then X.stepFrame(d) end
    handled = true
  end
  -- Enter with nothing to confirm plays, like in Aseprite; let through on Windows
  -- and Linux, Aseprite plays instead and keeps the keyboard. (x_keys.lua on a Mac)
  if not handled and not X.MAC and S and S.sprite and (k == "enter" or k == "numpadenter") and not ctrl and not alt then
    if S.mesh and (S.playTimer or #S.sprite.frames > 1) then X.togglePlay() end
    handled = true
  end
  if handled then
    X.held[k] = true
    pcall(function() ev:stopPropagation() end)
  end
  if S then requestPaint() end
end

-- Letting go of a key goes to Aseprite too, and there it looks at what is
-- still pressed: a Space typed into the command search left its hand tool on.
-- Keys whose press stayed here are released here as well
X.held = {}
function X.keyUp(ev)
  local k = keyName(ev)
  if X.held[k] or k == "space" then
    X.held[k] = nil
    pcall(function() ev:stopPropagation() end)
  end
end

-------------------------------------------------------------------------------
-- open / close
-------------------------------------------------------------------------------
-- how the view was set up comes back the next time
X.KEEP = { "shading", "grid", "snap", "gridStep", "paintWire", "onion", "primSize", "shapeFilled", "outlinerOpen" }
function X.keepView(st)
  local t = {}
  for _, k in ipairs(X.KEEP) do t[k] = st[k] end
  if st.shadeOff then t.shading = true end   -- off for one model (Shade for Me)
  prefs.view = t
end
function X.restoreView(st)
  for _, k in ipairs(X.KEEP) do
    local v = type(prefs.view) == "table" and prefs.view[k]
    if v ~= nil and type(prefs.view) == "table" and (st[k] == nil or type(st[k]) == type(v)) then st[k] = v end
  end
end

local function cleanup(st)
  pcall(X.keepView, st)
  if X.rememberFrames then X.rememberFrames(st) end
  pcall(function() if st.siteListener then app.events:off(st.siteListener) end end)
  if X.keysOff then X.keysOff() end
  pcall(function() if st.resizeListener then app.window.events:off(st.resizeListener) end end)
  pcall(function() if st.sprite and st.spriteListener then st.sprite.events:off(st.spriteListener) end end)
  pcall(function() if st.timer then st.timer:stop() end end)
  pcall(function() if st.playTimer then st.playTimer:stop() end end)
  pcall(function() if st.deferTimer then st.deferTimer:stop() end end)
  pcall(function() if st.tipTimer then st.tipTimer:stop() end end)
  pcall(function() if st.layerTimer then st.layerTimer:stop() end end)
end

function Panel.isOpen() return S ~= nil end

function Panel.close()
  if not S then return end
  local st = S
  if S.sprite then pcall(X.fire, "detach") end
  S = nil
  cleanup(st)
  pcall(function() st.dlg:close() end)
end

function Panel.toggle()
  if S then Panel.close() else Panel.open() end
end

function Panel.open()
  if S then attachSprite(app.sprite); return end
  loadTheme()
  S = {
    mode = "object", editTool = "select", objectTool = "select", paintTool = "draw", brush = 1,
    pixelScale = tonumber(prefs.pixelScale) or 2,
    shading = true, xray = false, grid = true, snap = true, paintWire = false, pixelPerfect = prefs.pixelPerfect or false,
    primSize = 16, gap = prefs.uvGap or 1, outlinerOpen = true, outScroll = 0, gridStep = 1, mirror = false,
    cam = R.newCamera(), sel = emptySel("vert"), objSel = {},
    autoKey = prefs.autoKey == true, sceneDirty = true, texDirty = true, cw = 640, ch = 480, hits = {},
  }
  X.restoreView(S)
  X.held = {}
  local dlg = Dialog {
    title = "Brushmesh",
    notitlebar = true,
    resizeable = false,   -- by its own edges, which remember the size (see "resize")
    onclose = function()
      if S then local st = S; S = nil; cleanup(st) end
    end,
  }
  S.dlg, S.timelineOpen = dlg, X.timelineOpen()
  dlg:canvas {
    id = "view", width = 320, height = 240, hexpand = true, vexpand = true, autoscaling = true,
    onpaint = safe(onPaint, true),
    onmousedown = safe(onMouseDown),
    onmousemove = safe(onMouseMove),
    onmouseup = safe(onMouseUp),
    ondblclick = safe(onDblClick),
    onwheel = safe(onWheel),
    ontouchmagnify = safe(function(ev)
      if not S or not S.mesh or S.menu or S.find or S.help then return end
      local mag = max(0.5, 1 + (ev.magnification or 0))
      if S.mode == "uvedit" then
        -- the UV view zooms in whole steps: collect the pinch until one is due
        if S.uvView and S.mouse then
          S.pinch = (S.pinch or 1) * mag
          if S.pinch > 1.3 or S.pinch < 1 / 1.3 then X.uvWheel(S.pinch > 1 and -1 or 1); S.pinch = 1 end
        end
        return
      end
      lowresOn()
      X.zoom(1 / mag, S.mouse and S.mouse.lx, S.mouse and S.mouse.ly)
      lowresOffLater()
    end),
    onkeydown = safe(onKeyDown),
    onkeyup = safe(X.keyUp, true),
  }
  pcall(function()
    -- finishes a progressive (low-res) render after zooming stops
    S.timer = Timer { interval = 0.2, ontick = safe(function()
      if not S then return end
      S.timer:stop()
      if S.lowres and not S.drag then S.lowres = false; sceneChanged() end
    end) }
    -- notices layer show/hide/rename in the timeline
    S.layerTimer = Timer { interval = 0.5, ontick = safe(function()
      if not S then return end
      if S.sprite and S.sprite == app.sprite then X.pullLayers() end
      -- the timeline was opened or closed: make room for it
      local open = X.timelineOpen()
      if open ~= S.timelineOpen and not S.drag then S.timelineOpen = open; applyBounds(); requestPaint() end
      -- a newer build in the extension folder: reload while open
      S.updTick = (S.updTick or 0) + 1
      if S.updTick % 4 == 0 and Panel._host and Panel._host.checkUpdate and not X.loading and not S.modal and not S.stroke and not S.drag and not S.slide and not S.menu then
        Panel._host.checkUpdate()
      end
    end) }
    S.layerTimer:start()
    -- shows the tooltip after the mouse rests on a button
    S.tipTimer = Timer { interval = 0.45, ontick = safe(function()
      if not S then return end
      S.tipTimer:stop()
      if S.tipFor then S.tipShow = true; requestPaint() end
    end) }
  end)
  S.siteListener = app.events:on("sitechange", safe(onSiteChange))
  pcall(function() S.resizeListener = app.window.events:on("resize", safe(function() applyBounds(); requestPaint() end)) end)
  if X.keysOn then X.keysOn() end   -- (x_keys.lua)
  dlg:show { wait = false, bounds = panelBounds() }
  attachSprite(app.sprite, true)
end

function Panel.init(meshLib, renderLib, plugin, host)
  M, R = meshLib, renderLib
  V3 = M.vec
  if plugin then prefs = plugin.preferences end
  Panel._host = host
  X.M, X.R, X.prefs, X.Panel = M, R, prefs, Panel
  local E = X.E
  E.S = function() return S end
  E.T, E.ICONS, E.TIPS, E.KEY, E.LKEY = T, ICONS, TIPS, KEY, LKEY
  E.say, E.requestPaint, E.sceneChanged, E.safe = say, requestPaint, sceneChanged, safe
  E.needModel, E.needActive, E.setMode, E.setTool, E.setSelMode = needModel, needActive, setMode, setTool, setSelMode
  E.commitMesh, E.loadMesh, E.attachSprite, E.isModel, E.buildModel = commitMesh, loadMesh, attachSprite, isModel, buildModel
  E.convertSprite, E.addPrimitive, E.hiddenSet, E.activeVerts = convertSprite, opAddPrimitive, hiddenSet, activeVerts
  E.refreshTexture, E.recolorAll, E.recolorTexels, E.texFor = refreshTexture, recolorAll, recolorTexels, texFor
  E.beginStroke, E.endStroke, E.strokePixel, E.paintDab, E.fillAt = beginStroke, endStroke, strokePixel, paintDab, fillAt
  E.pickAt, E.pickColor, E.viewport, E.effScale, E.renderState, E.renderScene = pickAt, pickColor, viewport, effScale, renderState, renderScene
  E.openMenu, E.menuItems, E.button, E.hit, E.textW, E.textH, E.drawIcon, E.part = openMenu, menuItems, button, hit, textW, textH, drawIcon, part
  E.growCanvas, E.newPlacement = growCanvas, newPlacement
  Panel._loadTheme = loadTheme
  E.themeImage = themeImage
  E.strokeSegs, E.undo, E.redo, E.frameModel, E.setView, E.currentTool = strokeSegs, undo, redo, frameModel, setView, currentTool
  E.updateDisplay, E.drawStatus, E.drawTooltip, E.drawGizmo, E.applyBounds = updateDisplay, drawStatus, drawTooltip, drawGizmo, applyBounds
  E.hitAt, E.inViewport, E.lowresOn, E.lowresOffLater, E.clearSel = hitAt, inViewport, lowresOn, lowresOffLater, emptySel
  E.HEADER_H, E.TOOL_W, E.STATUS_H = HEADER_H, TOOL_W, STATUS_H
  E.onKeyDown, E.workspaceRect = onKeyDown, workspaceRect
  -- the modules sit next to this file (tests give the folder as a parameter)
  local dir = plugin and plugin.path or app.params.src
  if dir and not Panel._noModules then
    local files = app.fs.listFiles(dir)
    table.sort(files)
    for _, name in ipairs(files) do
      if name:match("^x_[%w_]+%.lua$") then
        local ok, err = pcall(function() dofile(app.fs.joinPath(dir, name))(X) end)
        if not ok then print("Brushmesh: " .. name .. " did not load: " .. tostring(err)) end
      end
    end
  end
end

-- for tests
Panel._state = function() return S end
Panel._t = function() return { onPaint = onPaint, down = onMouseDown, move = onMouseMove, up = onMouseUp,
  key = onKeyDown, wheel = onWheel, dbl = onDblClick, menuItems = menuItems, outlinerRect = outlinerRect, setView = setView, frame = frameModel, extrude = opExtrude, unwrap = opUnwrap, setMode = setMode,
  setSelMode = setSelMode, confirm = confirmModal, add = opAddPrimitive, snapshot = snapshot,
  buildModel = buildModel, attach = attachSprite, loop = loopSelect, separate = opSeparate,
  join = opJoin, export = exportOBJ, duplicate = opDuplicate, delete = opDelete, hide = opHide, openMenu = openMenu,
  layerMap = X.layerMap, fillEmpty = X.opFillEmpty, armLoopCut = X.armLoopCut, doLoopCut = X.doLoopCut,
  turntable = X.renderTurntable, X = X, renderSprites = X.renderSprites, bake = X.bakeSprites, scene = X.sceneDialog, adjust = function(k, d) X.adjustShape(k, d) end, separateLoose = opSeparateLoose,
  pullLayers = X.pullLayers, siteChange = onSiteChange, pickEdge = pickEdge, fitUnwrap = fitUnwrap, commit = commitMesh, setSelFaces = function(fs) S.sel.faces = fs end } end

return Panel
