-- Pixel 3D: the 3D viewport.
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
  -- viewport colors
  T.wire = Color { r = 14, g = 12, b = 18 }
  T.vert = Color { r = 14, g = 12, b = 18 }
  T.orange = Color { r = 255, g = 150, b = 40 }
  T.outline = Color { r = 241, g = 136, b = 26 }
  T.outlineActive = Color { r = 255, g = 200, b = 90 }
  T.grid = Color { r = 255, g = 255, b = 255, a = 34 }
  T.gridFar = Color { r = 255, g = 255, b = 255, a = 16 }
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
  down = {
    "#####",
    ".###.",
    "..#..",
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
  if S then S.msg, S.msgError = text, isError end
end

local function requestPaint()
  if S and S.dlg then S.dlg:repaint() end
end

local function sceneChanged()
  if S then S.sceneDirty = true; requestPaint() end
end

local function safe(fn)
  return function(...)
    local ok, err = pcall(fn, ...)
    if not ok and S then
      S.stroke, S.modal, S.drag = nil, nil, nil
      S.busy = false
      say("Error: " .. tostring(err):gsub("^.-:%d+: ", ""), true)
      S.sceneDirty = true
      pcall(requestPaint)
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

function X.objectOfLayer(layer)
  if not layer or not S.mesh then return nil end
  local uid = X.layerUid(layer)
  if not uid then return nil end
  for oi, o in ipairs(S.mesh.objects) do if o.uid == uid then return oi end end
  return nil
end

-- full-canvas copy of a layer's cel in a frame
function X.celImage(layer, frame)
  local img = Image(S.sprite.width, S.sprite.height, ColorMode.RGB)
  local cel = layer:cel(frame)
  if cel then img:drawImage(cel.image, cel.position) end
  return img
end

function X.setCelImage(layer, frame, img)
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
  return l
end

function X.ensureObjLayer(oi, map)
  return X.objLayer(oi, map) or X.createObjLayer(oi)
end

-- (inside a transaction) carries painted pixels along when faces get new
-- UVs: every texel of the new spot is read from the matching spot of the old
-- UVs (exact for moves, quarter turns and flips)
function X.remapPixels(remap)
  if not remap or #remap == 0 then return end
  local byObj = {}
  for _, e in ipairs(remap) do
    local f = S.mesh.faces[e.fi]
    local fn = f and f.uv and M.uvAffine(f.uv, e.old)
    if fn then
      byObj[f.o] = byObj[f.o] or {}
      table.insert(byObj[f.o], { f = f, fn = fn, old = e.old })
    end
  end
  local map = X.layerMap()
  for oi, list in pairs(byObj) do
    local layer = X.ensureObjLayer(oi, map)
    for _, fr in ipairs(S.sprite.frames) do
      local src = X.celImage(layer, fr)
      local out = Image(src)
      local W, H = src.width, src.height
      -- the old spots are emptied first
      for _, e in ipairs(list) do
        for _, r in ipairs(M.cover(e.old)) do X.fillRect(out, r, 0) end
      end
      local function copy(e, x, y)
        local u, v = e.fn(x + 0.5, y + 0.5)
        local sx, sy = floor(u), floor(v)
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
  end
end

-- (inside a transaction) copy rectangles of pixels between layers:
-- pairs = { {from=rect, to=rect}, ... }; clear = also erase the source rects
function X.copyRects(src, dst, rectPairs, clear, keepClear)
  for _, fr in ipairs(S.sprite.frames) do
    local a = X.celImage(src, fr)
    local b = (dst == src) and a or X.celImage(dst, fr)
    local orig = Image(a)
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
  end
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
        if not l.isVisible then h[i] = true end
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
    parts[#parts+1] = (l.isVisible and "1" or "0") .. l.name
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
end

-------------------------------------------------------------------------------
-- model <-> sprite
-------------------------------------------------------------------------------
local function loadMesh()
  local p = S.sprite.properties(KEY)
  S.mesh = M.deserialize(p.mesh)
  S.rev = p.rev or 0
  sanitizeSel()
end

-- forward: defined with the unwrap helpers below
local fitUnwrap, growCanvas, fitMessage, movePiecesToLayers, syncLayerVisibility
local setMode

-- Saves the mesh as one undo step. Faces without UVs get a spot on the
-- texture first (the canvas grows when needed) and are filled with the base
-- color on their object's layer. Returns ok, info, newW, newH of that unwrap.
local function commitMesh(label, extra, unwrapMode, size)
  if app.sprite ~= S.sprite then error("switch to the model's tab first") end
  local uok, uinfo, nw, nh = fitUnwrap(S.mesh, S.sprite, S.gap, unwrapMode or "new", size)
  local shrink = nw and (nw < S.sprite.width or nh < S.sprite.height)
  S.busy = true
  local ok, err = pcall(app.transaction, label, function()
    if nw and not shrink then growCanvas(S.sprite, nw, nh) end
    X.remapPixels(uinfo.remap)
    X.fillNewFaces(uinfo.placedFaces)
    if extra then extra(uinfo) end
    if S.afterCommit then local f = S.afterCommit; S.afterCommit = nil; f(uinfo) end
    -- object names follow into their layers
    local map = X.layerMap()
    for _, o in ipairs(S.mesh.objects) do
      local l = map[o.uid]
      if l and l.name ~= o.name then l.name = o.name end
    end
    local p = S.sprite.properties(KEY)
    S.rev = (p.rev or 0) + 1
    p.mesh = M.serialize(S.mesh)
    p.rev = S.rev
    if shrink then growCanvas(S.sprite, nw, nh) end
  end)
  S.busy = false
  if not ok then error(err) end
  if nw then pcall(app.refresh) end
  S.texDirty = true
  sceneChanged()
  local m, isErr = fitMessage(uok, uinfo, nw, nh)
  if m then say(m, isErr) end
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

local function refreshTexture()
  local spr = S.sprite
  local frame = app.frame
  if not frame or frame.sprite ~= spr then frame = spr.frames[1] end
  local img = Image(spr.width, spr.height, ColorMode.RGB)
  img:drawSprite(spr, frame.frameNumber)
  S.tex = { w = spr.width, h = spr.height, pix = X.readPixels(img) }
  -- each object samples its own layer
  S.texByObj = {}
  local map = X.layerMap()
  for oi, o in ipairs(S.mesh and S.mesh.objects or {}) do
    local l = map[o.uid]
    if l then
      local li = X.celImage(l, frame)
      S.texByObj[oi] = { w = spr.width, h = spr.height, pix = X.readPixels(li) }
    end
  end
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
  if S.sprite and S.spriteListener then
    pcall(function() S.sprite.events:off(S.spriteListener) end)
  end
  S.sprite, S.spriteListener, S.mesh, S.tex = nil, nil, nil, nil
  S.modal, S.stroke, S.drag = nil, nil, nil
end

local function onSpriteChange()
  if S then S.animCache = nil end
  if not S or S.busy or not S.sprite then return end
  local p = S.sprite.properties(KEY)
  if p.mesh == nil then
    S.mesh = M.new(); S.rev = 0
  elseif (p.rev or 0) ~= S.rev then
    loadMesh()
    S.modal = nil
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
    mn, mx = M.bounds(mesh, vset)
  end
  if not mn then
    S.cam.target = { 0, 8, 0 }; S.cam.dist = 48; return
  end
  S.cam.target = { (mn[1]+mx[1])/2, (mn[2]+mx[2])/2, (mn[3]+mx[3])/2 }
  S.cam.dist = max(8, V3.len(V3.sub(mx, mn)) / 2 * 2.6)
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
      if l.isImage and not X.layerUid(l) then base = l end  -- topmost plain image layer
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
  if S.sprite == spr and not force then return end
  detachSprite()
  S.sel = emptySel(S.sel and S.sel.mode)
  S.objSel, S.active = {}, nil
  if isModel(spr) then
    S.sprite = spr
    loadMesh()
    if S.mesh.objects[1] then S.active = 1 end
    pcall(X.linkLayers)
    local oi = X.objectOfLayer(app.layer)
    if oi then S.active = oi; S.objSel = { [oi] = true } end
    S.lastLayer, S.syncedActive = app.layer, S.active
    S.layerSig = X.layerSignature()
    S.texDirty = true
    if Panel._applyScene then pcall(Panel._applyScene) end
    S.spriteListener = spr.events:on("change", safe(onSpriteChange))
    frameModel()
  end
  sceneChanged()
end

-- the object follows the layer picked in Aseprite's timeline
function X.followLayer()
  local l = app.layer
  if l == S.lastLayer then return end
  S.lastLayer = l
  local oi = X.objectOfLayer(l)
  if not oi or oi == S.active or S.modal or S.stroke then return end
  S.active, S.syncedActive = oi, oi
  if S.mode == "edit" then
    S.sel = emptySel(S.sel.mode); S.sel.obj = oi
  end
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
      o.hidden = not l.isVisible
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
  local l = S.active and X.objLayer(S.active)
  if l then
    S.lastLayer = l
    if app.layer ~= l then pcall(function() app.layer = l end) end
  end
end

local function onSiteChange()
  if not S then return end
  if app.sprite ~= S.sprite then attachSprite(app.sprite)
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
-- measured on the mirrored default layout (tools left, palette right,
-- timeline bottom) so the panel's frame lands on Aseprite's own borders
local DEFAULT_MARGINS = { l = 22, t = 49, r = 69, b = 132 }
local MARGINS_VERSION = 3

local function margins()
  if prefs.marginsVersion ~= MARGINS_VERSION then
    prefs.margins = nil
    prefs.marginsVersion = MARGINS_VERSION
  end
  local m = prefs.margins
  if type(m) ~= "table" then return { l = DEFAULT_MARGINS.l, t = DEFAULT_MARGINS.t, r = DEFAULT_MARGINS.r, b = DEFAULT_MARGINS.b } end
  return { l = m.l or DEFAULT_MARGINS.l, t = m.t or DEFAULT_MARGINS.t,
           r = m.r or DEFAULT_MARGINS.r, b = m.b or DEFAULT_MARGINS.b }
end

local function workspaceRect()
  local W, H = 1280, 800
  pcall(function() W, H = app.window.width, app.window.height end)
  local m = margins()
  return m.l, m.t, max(200, W - m.l - m.r), max(160, H - m.t - m.b)
end

local function panelBounds()
  local x, y, w, h = workspaceRect()
  local split = prefs.split or 0
  if split > 0 then
    local leftW = floor(w * split)
    x, w = x + leftW, w - leftW
  end
  return Rectangle(x, y, w, h)
end

local function applyBounds()
  if S and S.dlg then
    pcall(function() S.dlg.bounds = panelBounds() end)
    S.sceneDirty = true
  end
end

local function toggleSplit()
  if (prefs.split or 0) > 0 then prefs.split = 0 else prefs.split = 0.4 end
  applyBounds()
end

local function resetPosition()
  prefs.margins = nil
  prefs.split = 0
  applyBounds()
  say("Panel position reset")
end

local function positionDialog()
  local m = margins()
  local d = Dialog { title = "Pixel 3D panel position" }
  d:label { text = "Space left around the 3D view (UI pixels). Tip: you can also drag the panel's edges." }
  d:number { id = "l", label = "Left", text = tostring(m.l), decimals = 0 }
  d:number { id = "t", label = "Top", text = tostring(m.t), decimals = 0 }
  d:number { id = "r", label = "Right", text = tostring(m.r), decimals = 0 }
  d:number { id = "b", label = "Bottom", text = tostring(m.b), decimals = 0 }
  d:slider { id = "split", label = "Texture side %", min = 0, max = 70, value = floor((prefs.split or 0) * 100) }
  d:button { id = "ok", text = "OK" }
  d:button { id = "reset", text = "Defaults" }
  d:button { id = "cancel", text = "Cancel" }
  d:show()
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
  return TOOL_W, HEADER_H, max(16, S.cw - TOOL_W), max(16, S.ch - HEADER_H - STATUS_H)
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
  local bw, bh = max(8, floor(vw / ps)), max(8, floor(vh / ps))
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
  local fr = app.frame
  if S and S.sprite and fr and fr.sprite == S.sprite then return fr.frameNumber end
  return 1
end

-- read once per change: callers get their own copy to edit
local function copyAnim(a)
  local out = { smooth = a.smooth, objs = {} }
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

function X.readAnim()
  local out = { smooth = false, objs = {} }
  if not (S and S.sprite) then return out end
  local t = S.sprite.properties(KEY).anim
  if type(t) ~= "table" then return out end
  out.smooth = t.smooth == true
  for uid, keys in pairs(type(t.objs) == "table" and t.objs or {}) do
    local list = {}
    for _, k in ipairs(keys) do
      if type(k) == "table" and k.f then
        list[#list+1] = { f = k.f, t = { k.t[1], k.t[2], k.t[3] }, q = { k.q[1], k.q[2], k.q[3], k.q[4] }, s = { k.s[1], k.s[2], k.s[3] } }
      end
    end
    table.sort(list, function(a, b) return a.f < b.f end)
    if #list > 0 then out.objs[tostring(uid)] = list end
  end
  return out
end

function X.animStore(data)
  local objs = {}
  for uid, keys in pairs(data.objs) do if #keys > 0 then objs[uid] = keys end end
  S.sprite.properties(KEY).anim = { smooth = data.smooth == true, objs = objs }
  S.animCache = nil
end

function X.animWrite(data, label)
  S.busy = true
  pcall(app.transaction, label or "Animation", function() X.animStore(data) end)
  S.busy = false
  S.animCache = nil
  sceneChanged()
end

function X.hasAnim(data)
  data = data or X.animData(true)
  return next(data.objs) ~= nil
end

function X.objPivot(mesh, oi)
  return M.center(mesh, M.objectVerts(mesh, { [oi] = true }))
end

-- the model as it stands on a frame (the rest mesh when nothing is animated)
function X.posedMesh(frame, data, extra)
  local cached = not data and not extra
  data = data or X.animData(true)
  local mesh = S.mesh
  if not mesh then return mesh end
  if extra then
    local merged = { smooth = data.smooth, objs = {} }
    for k, v in pairs(data.objs) do merged.objs[k] = v end
    for k, v in pairs(extra) do merged.objs[k] = v end
    data = merged
  end
  if not next(data.objs) then return mesh end
  local pc = S.poseCache
  if cached and pc and pc.mesh == mesh and pc.rev == S.rev and pc.frame == frame and pc.token == S.animToken
     and pc.nv == #mesh.verts then
    return pc.posed
  end
  local verts = {}
  for i, v in ipairs(mesh.verts) do verts[i] = v end
  for oi, o in ipairs(mesh.objects) do
    local keys = data.objs[tostring(o.uid)]
    local pose = keys and M.poseAt(keys, frame, data.smooth)
    if pose then
      local set = M.objectVerts(mesh, { [oi] = true })
      local c = M.center(mesh, set)
      for vi in pairs(set) do verts[vi] = M.posePoint(pose, c, mesh.verts[vi]) end
    end
  end
  local posed = { verts = verts, faces = mesh.faces, objects = mesh.objects }
  if cached then S.poseCache = { mesh = mesh, rev = S.rev, frame = frame, token = S.animToken, nv = #mesh.verts, posed = posed } end
  return posed
end

function X.displayMesh()
  if S.modal and S.modal.anim then return S.mesh end
  if S.mode == "object" then return X.posedMesh(X.curFrame()) end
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
    setKey(keys, fr, M.poseAt(keys, fr, data.smooth) or M.poseIdentity())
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

function X.toggleSmooth()
  local data = X.animData()
  data.smooth = not data.smooth
  X.animWrite(data, "Smooth Animation")
end

-- the pose a confirmed Object Mode move / rotate / scale leaves behind
function X.finishAnimModal(m)
  local posed = S.mesh
  S.mesh = m.anim.rest
  local data = X.animData()
  for uid, keys in pairs(m.anim.dupKeys or {}) do data.objs[uid] = keys end
  if not m.op and not m.anim.commit then return end
  local fr = X.curFrame()
  local keyed, restMoved = m.anim.dupKeys ~= nil, m.anim.commit
  if m.op then
    for _, oi in ipairs(X.selectedObjects()) do
      local uid = tostring(S.mesh.objects[oi].uid)
      local keys = data.objs[uid]
      if m.anim.dupKeys and m.anim.dupKeys[uid] and m.op.kind == "grab" then
        -- a fresh copy: its whole animation moves along
        for _, k in ipairs(keys) do k.t = V3.add(k.t, m.op.move) end
      elseif (keys and #keys > 0) or S.autoKey then
        keys = keys or {}
        local pose = M.poseAt(keys, fr, data.smooth) or M.poseIdentity()
        setKey(keys, fr, M.poseCompose(pose, X.objPivot(S.mesh, oi), m.op))
        data.objs[uid] = keys
        keyed = true
      else
        for vi in pairs(M.objectVerts(S.mesh, { [oi] = true })) do S.mesh.verts[vi] = posed.verts[vi] end
        restMoved = true
      end
    end
  end
  if restMoved then
    -- shape and keys in one undo step
    if keyed then
      local prev = S.afterCommit
      S.afterCommit = function(...) if prev then prev(...) end; X.animStore(data) end
    end
    commitMesh(m.label)
    S.animCache = nil
  elseif keyed then
    X.animWrite(data, m.label .. " (keyframe)")
  end
  if keyed and m.op then say("Keyframe on frame " .. fr) end
end

function X.togglePlay()
  if S.playTimer then
    pcall(function() S.playTimer:stop() end)
    S.playTimer = nil
    say("Stopped")
    return
  end
  if not S.sprite or #S.sprite.frames < 2 then say("Add frames in Aseprite's timeline first (Alt+N)"); return end
  local spr = S.sprite
  S.playTimer = Timer { interval = app.frame and app.frame.duration or 0.1, ontick = function()
    if not S or not S.playTimer or app.sprite ~= spr then
      if S and S.playTimer then pcall(function() S.playTimer:stop() end); S.playTimer = nil end
      return
    end
    local n = X.curFrame() % #spr.frames + 1
    app.frame = spr.frames[n]
    S.playTimer.interval = spr.frames[n].duration
  end }
  S.playTimer:start()
  say("Playing - Alt+A stops")
end

function X.stepFrame(d)
  if not S.sprite then return end
  local n = #S.sprite.frames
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
  S.V = R.setup(S.cam, S.B.w, S.B.h)
  local st = renderState(opts)
  R.render(S.B, S.V, st)
  return st
end

local function updateDisplay()
  ensureBuffers()
  if S.sceneDirty then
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
  end
end

-- repaint only the screen pixels showing the given texels (fast path while painting)
local function recolorTexels(changed, faces)
  local B = S.B
  if not B or not S.tex then return end
  local ps, disp, img = S.ps, S.display, S.img
  local color, texel, face, fshade, fsel = B.color, B.texel, B.face, B.fshade, B.fsel
  local W = B.w
  for fi in pairs(faces) do
    local fb = B.fbox[fi]
    local tex = S.mesh.faces[fi] and X.texOf(S.mesh.faces[fi].o)
    if fb and tex then
      for y = fb[2], fb[4] do
        local row = y * W
        for x = fb[1], fb[3] do
          local i = row + x + 1
          if face[i] == fi then
            local ti = texel[i]
            if ti >= 0 and changed[ti] then
              local c = R.shadeTexel(tex.pix[ti + 1] or 0, ti % tex.w, ti // tex.w, fshade[fi] or 1, fsel[fi])
              color[i] = c
              img:drawPixel(x, y, c)
              if ps > 1 and disp ~= img then
                for yy = 0, ps - 1 do
                  for xx = 0, ps - 1 do disp:drawPixel(x * ps + xx, y * ps + yy, c) end
                end
              end
            end
          end
        end
      end
    end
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

function X.faceLayer_(f)
  local l = f and X.objLayer(f.o)
  if not l then
    l = app.layer
    if not l or l.sprite ~= S.sprite then error("select a layer of the model") end
  end
  if not l.isImage then error("select an image layer to paint on") end
  if not l.isEditable then error("layer \"" .. l.name .. "\" is locked") end
  return l
end

local function beginStroke()
  if app.sprite ~= S.sprite then error("switch to the model's tab first") end
  if S.sprite.colorMode ~= ColorMode.RGB then error("painting needs an RGB sprite") end
  local frame = app.frame or S.sprite.frames[1]
  S.stroke = { frame = frame, layers = {}, changed = false, orig = {}, frames = {}, mirrors = {}, rects = {} }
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

-- writes one texel of face fi (clipped to the face's piece of the texture);
-- remembers the old value so shape tools can redraw their preview
function X.putTexel(x, y, value, fi, changed)
  local f = S.mesh.faces[fi]
  -- only texels this face really covers (neighbouring triangles may sit
  -- inside its bounding box)
  local cells = S.stroke.rects[fi]
  if not cells then
    cells = {}
    for _, r in ipairs(M.faceCover(f)) do
      for xx = r.x, r.x + r.w - 1 do cells[r.y * 65536 + xx] = true end
    end
    S.stroke.rects[fi] = cells
  end
  if not cells[y * 65536 + x] then return end
  if x < 0 or y < 0 or x >= S.tex.w or y >= S.tex.h then return end
  local layer = X.faceLayer(fi)
  local img = X.strokeImage(layer)
  local ti = y * S.tex.w + x
  local okey = tostring(layer) .. ":" .. ti
  local st = S.stroke
  if st.orig[okey] == nil then
    st.orig[okey] = { layer = layer, x = x, y = y, ti = ti, v = img:getPixel(x, y), tex = texFor(fi) }
  end
  img:drawPixel(x, y, value)
  texFor(fi).pix[ti + 1] = value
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

local function strokePixel(x, y, value, changed, fi)
  X.putTexel(x, y, value, fi, changed)
  if S.mirror then
    local mx, my, gi = X.mirrorTexel(x, y, fi)
    if mx and (gi ~= fi or mx ~= x or my ~= y) then X.putTexel(mx, my, value, gi, changed) end
  end
end

function X.setBrushSize(n)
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
  local size, kind, img = S.brush, "square", nil
  if ok and b then
    size = max(1, b.size or S.brush)
    if b.type == BrushType.CIRCLE then kind = "circle"
    elseif b.type == BrushType.IMAGE and b.image then kind = "image"; img = b.image end
  end
  S.brush = size
  local pts = {}
  if kind == "image" then
    local w, h = img.width, img.height
    for y = 0, h - 1 do
      for x = 0, w - 1 do
        local c = img:getPixel(x, y)
        local a
        if img.colorMode == ColorMode.RGB then a = (c >> 24) & 0xff else a = (c ~= 0) and 255 or 0 end
        if a > 0 then
          local col = img.colorMode == ColorMode.RGB and c or nil
          pts[#pts+1] = { x - w // 2, y - h // 2, col }
        end
      end
    end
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

local function paintDab(hit, changed, faces)
  local f = S.mesh.faces[hit.face]
  if not f or not f.uv or not hit.tx then return end
  local tool = S.paintTool
  local fg = app.fgColor.rgbaPixel
  local mask = S.stroke.mask or X.brushMask()
  S.stroke.mask = mask
  if tool == "blur" then
    -- average of the 3x3 neighbourhood inside the face
    local rect = M.uvRect(f)
    local out = {}
    for _, d in ipairs(mask) do
      local x, y = hit.tx + d[1], hit.ty + d[2]
      local sr, sg, sb, sa, n = 0, 0, 0, 0, 0
      for oy = -1, 1 do
        for ox = -1, 1 do
          local xx, yy = x + ox, y + oy
          if xx >= rect.x and yy >= rect.y and xx < rect.x + rect.w and yy < rect.y + rect.h then
            local c = X.getTexel(xx, yy, hit.face)
            sr = sr + (c & 0xff); sg = sg + ((c >> 8) & 0xff); sb = sb + ((c >> 16) & 0xff); sa = sa + ((c >> 24) & 0xff)
            n = n + 1
          end
        end
      end
      if n > 0 then
        out[#out+1] = { x, y, app.pixelColor.rgba(sr // n, sg // n, sb // n, sa // n) }
      end
    end
    for _, o in ipairs(out) do strokePixel(o[1], o[2], o[3], changed, hit.face) end
  elseif tool == "spray" then
    local r = max(1, S.brush)
    for _ = 1, max(1, r // 2) do
      local a, d = math.random() * math.pi * 2, math.random() * r
      strokePixel(hit.tx + floor(math.cos(a) * d + 0.5), hit.ty + floor(math.sin(a) * d + 0.5), fg, changed, hit.face)
    end
  else
    local erase = tool == "erase"
    for _, d in ipairs(mask) do
      local value = erase and 0 or (d[3] or fg)
      strokePixel(hit.tx + d[1], hit.ty + d[2], value, changed, hit.face)
    end
  end
  faces[hit.face] = true
end

-- every face that shares changed texels must be recolored too (mirrored UVs etc.)
local function recolorAll(changed)
  if next(changed) then
    local faces = {}
    for fi in pairs(S.B.fbox) do faces[fi] = true end
    recolorTexels(changed, faces)
  end
end

local function paintLine(x0, y0, x1, y1)
  local steps = max(1, floor(max(abs(x1 - x0), abs(y1 - y0)) / max(1, S.ps)))
  local changed, faces = {}, {}
  local lastT
  for i = 0, steps do
    local t = i / steps
    local hit = pickAt(x0 + (x1 - x0) * t, y0 + (y1 - y0) * t)
    -- one dab per texel (keeps blur / spray from piling up)
    if hit and hit.tx then
      local key = hit.face * 1e7 + hit.ty * 4096 + hit.tx
      if key ~= lastT then paintDab(hit, changed, faces); lastT = key end
    end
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
  return pts
end

-- redraws the shape preview of the current stroke
function X.updateShape(lx, ly)
  local st = S.stroke
  if not st or not st.shape then return end
  -- put back what the previous preview changed
  local changed = {}
  for key, o in pairs(st.orig) do
    st.layers[o.layer].img:drawPixel(o.x, o.y, o.v)
    o.tex.pix[o.ti + 1] = o.v
    changed[o.ti] = true
  end
  st.orig = {}
  st.changed = false
  local hit = pickAt(lx, ly)
  local bx, by = st.shape.tx, st.shape.ty
  local fi = st.shape.face
  if hit and hit.face == fi and hit.tx then
    bx, by = hit.tx, hit.ty
  elseif hit and hit.tx then
    -- another face: aim at the same spot through the start face's plane
    local fr = M.faceFrame(S.mesh, S.mesh.faces[fi])
    local hf = M.faceFrame(S.mesh, S.mesh.faces[hit.face])
    if fr and hf then
      local u, v = M.frameToUV(fr, M.frameToWorld(hf, hit.tx + 0.5, hit.ty + 0.5))
      bx, by = floor(u), floor(v)
    end
  end
  st.shape.bx, st.shape.by = bx, by
  local value = app.fgColor.rgbaPixel
  for _, p in ipairs(X.shapeTexels(st.shape.kind, st.shape.tx, st.shape.ty, bx, by)) do
    strokePixel(p[1], p[2], value, changed, fi)
  end
  recolorAll(changed)
end

local function endStroke()
  local st = S.stroke
  S.stroke = nil
  if not st or not st.changed then return end
  S.busy = true
  local ok, err = pcall(app.transaction, "Paint 3D", function()
    for layer, e in pairs(st.layers) do X.setCelImage(layer, st.frame, e.img) end
  end)
  S.busy = false
  if not ok then error(err) end
  S.texDirty = true
  app.refresh()
  sceneChanged()
end

-- bucket: contiguous area of the clicked color inside the face. With faces
-- selected (Edit Mode) or Shift held, the color is replaced on all of them.
local function fillAt(hit, global)
  local f = S.mesh.faces[hit.face]
  if not f or not f.uv or not hit.tx then return end
  beginStroke()
  S.stroke.rects = {}
  local target = X.getTexel(hit.tx, hit.ty, hit.face)
  local value = app.fgColor.rgbaPixel
  if target == value then S.stroke = nil return end
  local changed = {}
  local targets = {}
  if next(S.sel.faces) and S.sel.obj == f.o then
    for fi in pairs(S.sel.faces) do if S.mesh.faces[fi] and S.mesh.faces[fi].uv then targets[#targets+1] = fi end end
    global = true
  end
  if #targets == 0 then targets = { hit.face } end
  if global then
    for _, fi in ipairs(targets) do
      local r = M.uvRect(S.mesh.faces[fi])
      for y = r.y, r.y + r.h - 1 do
        for x = r.x, r.x + r.w - 1 do
          if X.getTexel(x, y, fi) == target then strokePixel(x, y, value, changed, fi) end
        end
      end
    end
  else
    local rect = M.uvRect(f)
    local stack, seen = { { hit.tx, hit.ty } }, {}
    while #stack > 0 do
      local p = table.remove(stack)
      local x, y = p[1], p[2]
      local k = y * 100000 + x
      if not seen[k] and x >= rect.x and y >= rect.y and x < rect.x + rect.w and y < rect.y + rect.h
        and X.getTexel(x, y, hit.face) == target then
        seen[k] = true
        strokePixel(x, y, value, changed, hit.face)
        stack[#stack+1] = { x + 1, y }; stack[#stack+1] = { x - 1, y }
        stack[#stack+1] = { x, y + 1 }; stack[#stack+1] = { x, y - 1 }
      end
    end
  end
  endStroke()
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
  local best, bestD = nil, (radius or 8) / ps
  for _, key in ipairs(M.edgeList(S.mesh, activeFilter())) do
    local a, b = M.edgeVerts(key)
    local d = R.edgeDistance(S.B, S.V, S.mesh.verts[a], S.mesh.verts[b], bx, by, S.xray)
    if d < bestD then best, bestD = key, d end
  end
  return best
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
  if S.mode ~= "edit" then return end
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
  -- with animation, Object Mode moves the posed objects (keys follow)
  local anim
  if S.mode == "object" and (S.autoKey or X.hasAnim() or opts.dupKeys) then
    anim = { rest = S.mesh, dupKeys = opts.dupKeys, commit = opts.backup ~= nil }
    local posed = X.posedMesh(X.curFrame(), nil, opts.dupKeys)
    local verts = {}
    for i, v in ipairs(posed.verts) do verts[i] = v end
    S.mesh = { verts = verts, faces = anim.rest.faces, objects = anim.rest.objects }
  end
  local set = transformSet()
  if next(set) == nil and anim then S.mesh = anim.rest end
  if next(set) == nil then say(S.mode == "object" and "Select an object first" or "Select something first"); return false end
  local orig = {}
  for vi in pairs(set) do local v = S.mesh.verts[vi]; orig[vi] = { v[1], v[2], v[3] } end
  local center = M.center(S.mesh, set)
  -- mirror X: the twins of moved vertices follow, mirrored (with both sides
  -- selected the +X side leads); vertices in the middle stay in the middle
  local twins, middle
  if S.mirror and S.mode == "edit" and S.active and kind ~= "inset" then
    twins, middle = {}, {}
    local map = M.mirrorMap(S.mesh, M.objectVerts(S.mesh, { [S.active] = true }), 1)
    for vi in pairs(set) do
      local t = map[vi]
      if t == vi then middle[vi] = true
      elseif t and (not set[t] or orig[vi][1] > 0) then twins[vi] = t end
    end
  end
  local V = S.V or R.setup(S.cam, S.B.w, S.B.h)
  local csx, csy, cz = R.project(V, center)
  local ps = S.ps
  local mx, my = opts.mx or (S.mouse and S.mouse.lx) or 0, opts.my or (S.mouse and S.mouse.ly) or 0
  S.modal = {
    kind = kind, set = set, orig = orig, center = center,
    csx = (csx or S.B.w / 2) * ps, csy = (csy or S.B.h / 2) * ps, cz = cz or S.cam.dist,
    sx = mx, sy = my, -- all in viewport UI coordinates
    backup = opts.backup, label = opts.label or kind, drag = opts.drag,
    axis = opts.axis, axisName = opts.axisName, twins = twins, middle = middle, anim = anim,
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
  if m.num then m.info = m.info .. "   typed: " .. m.num .. "_" end
  -- mirror twins follow
  if m.twins then
    for vi in pairs(m.middle) do mesh.verts[vi][1] = m.orig[vi][1] end
    for vi, t in pairs(m.twins) do
      local p = mesh.verts[vi]
      mesh.verts[t] = { -p[1], p[2], p[3] }
    end
  end
  sceneChanged()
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
  if m.anim or m.kind == "inset" or m.drag then return end
  for vi, o in pairs(m.orig) do S.mesh.verts[vi] = { o[1], o[2], o[3] } end
  S.modal = nil
  if kind == "slide" then X.startSlide(); return end
  local label = m.backup and m.label or ({ grab = "Move", rotate = "Rotate", scale = "Scale" })[kind]
  if startModal(kind, { backup = m.backup, label = label }) then X.refreshModal() end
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
  S.modal = nil
  if m.anim then
    X.finishAnimModal(m)
    sceneChanged()
    return
  end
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
  local rig, why = M.slideRig(S.mesh, keys, activeFilter())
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
  return true
end

local function needActive()
  if not needModel() then return false end
  if not activeObj() then say("Select an object first"); return false end
  return true
end

-- where a new primitive goes: to the right of everything that is already there
local function newPlacement(size)
  local mn, mx = M.bounds(S.mesh)
  if not mn then return { 0, 0, 0 } end
  return { ceil(mx[1]) + 4 + ceil(size / 2), 0, 0 }
end

local PRIM_NAMES = { lathe = "Lathe", cube = "Cube", plane = "Plane", cylinder = "Cylinder", sphere = "Sphere",
  cone = "Cone", pyramid = "Pyramid", torus = "Torus" }

-- Unwrap new faces. When they do not fit, the texture canvas grows (bottom /
-- right, existing pixels stay where they are) until they do.
-- Returns ok, info, newW, newH (newW/newH only when the canvas size changes).
-- The canvas grows in small steps (16 px), the shorter side first, so the
-- texture stays compact instead of doubling.
function fitUnwrap(mesh, spr, gap, mode, size)
  mode = mode or "smart"
  gap = gap or 1
  local w, h = spr.width, spr.height
  if size then w, h = size[1], size[2] end
  local ok, info = M.unwrap(mesh, w, h, gap, mode, { style = prefs.uvStyle, rotate = prefs.uvRotate, srcW = spr.width, srcH = spr.height })
  if ok then
    if w ~= spr.width or h ~= spr.height then return ok, info, w, h end
    return ok, info
  end
  if prefs.autoGrow == false then return ok, info end
  -- try bigger canvases from the smallest area up (16 px steps), so the
  -- texture grows only as much as needed
  local need = M.tightSize(mesh, gap, mode == "fresh" and "fresh" or "all")
  local cands = {}
  for dw = 0, 512, 16 do
    for dh = 0, 512, 16 do
      local cw, ch = w + dw, h + dh
      if (dw > 0 or dh > 0) and cw <= 2048 and ch <= 2048 and cw * ch >= need * need * 0.9 then
        cands[#cands+1] = { cw, ch }
      end
    end
  end
  -- small area, but not a long thin strip
  local function score(c) return c[1] * c[2] * math.sqrt(max(c[1], c[2]) / min(c[1], c[2])) end
  table.sort(cands, function(a, b)
    local sa, sb = score(a), score(b)
    if sa ~= sb then return sa < sb end
    return a[1] < b[1]
  end)
  for i = 1, min(#cands, 60) do
    local c = cands[i]
    ok, info = M.unwrap(mesh, c[1], c[2], gap, mode, { style = prefs.uvStyle, rotate = prefs.uvRotate, srcW = spr.width, srcH = spr.height })
    if ok then return ok, info, c[1], c[2] end
  end
  -- far too small: grow in big steps
  for _ = 1, 40 do
    if h <= w then h = h + 64 else w = w + 64 end
    if w > 2048 or h > 2048 then break end
    ok, info = M.unwrap(mesh, w, h, gap, mode, { style = prefs.uvStyle, rotate = prefs.uvRotate, srcW = spr.width, srcH = spr.height })
    if ok then return ok, info, w, h end
  end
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
  local frame = (app.frame and app.frame.sprite == S.sprite) and app.frame or S.sprite.frames[1]
  local map = X.layerMap()
  local clip = { objects = {}, verts = {}, faces = {} }
  local objIdx, vmap = {}, {}
  local order = {}
  for oi in pairs(objs) do order[#order+1] = oi end
  table.sort(order)
  for _, oi in ipairs(order) do
    local layer = map[mesh.objects[oi].uid]
    clip.objects[#clip.objects+1] = { name = mesh.objects[oi].name,
      img = layer and Image(X.celImage(layer, frame)) or nil,
      keys = X.animData().objs[tostring(mesh.objects[oi].uid)] }
    objIdx[oi] = #clip.objects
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
  say("Copied " .. #clip.objects .. " object(s) - Ctrl+V pastes (here or in another model)")
end

function X.pasteObjects()
  if not needModel() then return end
  local clip = CLIP
  if not clip then say("Nothing copied yet (Ctrl+C in Object Mode)"); return end
  local mesh = S.mesh
  if S.mode ~= "object" then setMode("object") end
  local newObj = {}
  for i, o in ipairs(clip.objects) do newObj[i] = M.addObject(mesh, o.name) end
  local base = #mesh.verts
  for _, p in ipairs(clip.verts) do mesh.verts[#mesh.verts+1] = { p[1], p[2], p[3] } end
  local pasted = {}
  for _, cf in ipairs(clip.faces) do
    local f = { v = {}, o = newObj[cf.o] }
    for k, vi in ipairs(cf.v) do f.v[k] = base + vi end
    mesh.faces[#mesh.faces+1] = f
    pasted[#pasted+1] = { fi = #mesh.faces, old = cf.uv, img = clip.objects[cf.o].img }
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
    local map = X.layerMap()
    local byLayer, order = {}, {}
    for _, e in ipairs(pasted) do
      local f = mesh.faces[e.fi]
      local fn = e.old and e.img and f.uv and M.uvAffine(f.uv, e.old)
      if fn then
        local uid = mesh.objects[f.o].uid
        if not byLayer[uid] then
          byLayer[uid] = { layer = X.ensureObjLayer(f.o, map), list = {} }
          order[#order+1] = uid
        end
        table.insert(byLayer[uid].list, { f = f, fn = fn, img = e.img })
      end
    end
    for _, uid in ipairs(order) do
      local L = byLayer[uid]
      for _, fr in ipairs(S.sprite.frames) do
        local out = X.celImage(L.layer, fr)
        local W, H = out.width, out.height
        for _, e in ipairs(L.list) do
          local iw, ih = e.img.width, e.img.height
          for _, r in ipairs(M.faceCover(e.f)) do
            for x = r.x, r.x + r.w - 1 do
              local u, v = e.fn(x + 0.5, r.y + 0.5)
              local sx, sy = floor(u), floor(v)
              if sx >= 0 and sy >= 0 and sx < iw and sy < ih and x >= 0 and r.y >= 0 and x < W and r.y < H then
                out:drawPixel(x, r.y, e.img:getPixel(sx, sy))
              end
            end
          end
        end
        X.setCelImage(L.layer, fr, out)
      end
    end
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
  local added = M.addPrimitive(mesh, kind, S.primSize, oi, place, params)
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
    S.adjust = { kind = kind, params = params, place = place, rev = S.rev, mode = S.mode, name = mesh.objects[oi].name }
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
      return max(0, floor((x - AX) / U + 0.5)), max(0, floor((BASE - y) / U + 0.5))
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
    d = Dialog { title = "Lathe - draw half of the outline" }
    d:canvas { id = "c", width = CW, height = CH,
      onpaint = function(ev)
        local gc = ev.context
        gc.antialias = false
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
    d:combobox { id = "preset", label = "Start from", options = names, option = names[1],
      onchange = function()
        for _, p in ipairs(X.LATHE_PRESETS) do
          if p[1] == d.data.preset then
            pr = {}
            for i, q in ipairs(p[2]) do pr[i] = { q[1], q[2] } end
          end
        end
        d:repaint()
      end }
    d:number { id = "seg", label = "Sides", text = tostring(seg), decimals = 0 }
    d:label { text = "Click: add a point (on a line: insert), drag: move, right-click: delete." }
    d:label { text = "Green = the axis it spins around. 1 square = 1 pixel." }
    d:button { id = "ok", text = "Create" }
    d:button { id = "cancel", text = "Cancel" }
    d:show()
    local data = d.data
    if not data or not data.ok then return end
    seg = max(3, min(64, floor(tonumber(data.seg) or 8)))
  end
  if #pr < 2 then say("The outline needs at least 2 points"); return end
  prefs.latheProfile = X.profileToString(pr)
  prefs.latheSeg = seg
  opAddPrimitive("lathe", { seg = seg, wpct = 100, hpct = 100, profile = pr })
end

-- re-makes the last added shape with new settings: undo the add, add again
function X.adjustShape(key, delta)
  local a = S.adjust
  if not a or a.rev ~= S.rev or app.sprite ~= S.sprite then S.adjust = nil; sceneChanged(); return end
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
  if a.redo then a.redo(params) else opAddPrimitive(a.kind, params, a.place) end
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
    local nsel, dir = M.extrude(S.mesh, sel)
    if not nsel then return end
    sel.faces = nsel
    opts.backup, opts.axis, opts.axisName = backup, dir, dir and "normal" or nil
  else
    local keys = sel.mode == "edge" and sel.edges or edgesFromVerts(sel.verts)
    if next(keys) == nil then say("Select edges (or two connected vertices) to extrude"); return end
    local backup = M.copy(S.mesh)
    local nedges, nverts = M.extrudeEdges(S.mesh, keys, S.active)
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
          table.insert(byNew[nf.o], { from = M.uvRect(sf), to = M.uvRect(nf) })
        end
      end
      for no, src in pairs(srcOf) do
        local dst = X.ensureObjLayer(no, map)
        local sl = map[S.mesh.objects[src] and S.mesh.objects[src].uid]
        if sl and byNew[no] then X.copyRects(sl, dst, byNew[no], false) end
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
  S.sel.faces = M.duplicate(S.mesh, S.sel)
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
    if next(S.objSel) == nil then return end
    local map = X.layerMap()
    local gone = {}
    for oi in pairs(S.objSel) do
      local l = map[S.mesh.objects[oi].uid]
      if l then gone[#gone+1] = l end
    end
    local remap = M.deleteObjects(S.mesh, S.objSel)
    S.objSel = {}
    fixActiveAfterRemap(remap)
    commitMesh("Delete objects", function()
      for _, l in ipairs(gone) do pcall(function() S.sprite:deleteLayer(l) end) end
    end)
    return
  end
  local sel = S.sel
  if next(sel.verts) == nil and next(sel.faces) == nil and next(sel.edges) == nil then return end
  M.delete(S.mesh, sel)
  sel.verts, sel.edges, sel.faces = {}, {}, {}
  local before = {}
  for _, o in ipairs(S.mesh.objects) do before[o.uid] = true end
  local remap = M.pruneObjects(S.mesh)
  for _, o in ipairs(S.mesh.objects) do before[o.uid] = nil end
  fixActiveAfterRemap(remap)
  commitMesh("Delete", function()
    local map = X.layerMap()
    for uid in pairs(before) do if map[uid] then pcall(function() S.sprite:deleteLayer(map[uid]) end) end end
  end)
  if not S.active then S.mode = "object" end
end

local function opMerge()
  if not needActive() or S.mode ~= "edit" then return end
  if M.merge(S.mesh, M.selectedVerts(S.mesh, S.sel)) then
    S.sel.verts, S.sel.edges, S.sel.faces = {}, {}, {}
    commitMesh("Merge")
  else say("Select 2+ vertices to merge") end
end

local function opMakeFace()
  if not needActive() or S.mode ~= "edit" then return end
  local V = S.V or R.setup(S.cam, S.B.w, S.B.h)
  local ok, why = M.makeFace(S.mesh, M.selectedVerts(S.mesh, S.sel), V.f, S.active)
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
  if next(faces) == nil then return end
  M.flip(S.mesh, { faces = faces })
  commitMesh("Flip normals")
end

-- (inside a transaction) faces that moved from object src to the objects in
-- ids take their pixels along to new layers
function movePiecesToLayers(src, ids)
  local map = X.layerMap()
  local from = map[S.mesh.objects[src] and S.mesh.objects[src].uid]
  for _, no in ipairs(ids) do
    local dst = X.ensureObjLayer(no, map)
    if from then
      X.copyRects(from, dst, X.rectsOf({ [no] = true }), true,
        function(r) return X.rectOverlaps(r, { [src] = true }) end)
    end
  end
end

function syncLayerVisibility()
  local map = X.layerMap()
  for _, o in ipairs(S.mesh.objects) do
    local l = map[o.uid]
    if l and l.isVisible == (o.hidden and true or false) then l.isVisible = not o.hidden end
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
  local src = S.active
  local no = M.addObject(S.mesh, S.mesh.objects[S.active].name)
  M.separateFaces(S.mesh, faces, no)
  S.sel.verts, S.sel.edges, S.sel.faces = {}, {}, {}
  commitMesh("Separate", function() movePiecesToLayers(src, { no }) end)
  say("Separated into " .. S.mesh.objects[no].name)
end

local function opSeparateLoose()
  if not needActive() then return end
  local objs = S.mode == "object" and S.objSel or { [S.active] = true }
  local made, pieces = 0, {}
  for oi in pairs(objs) do
    local ids = M.separateLoose(S.mesh, oi)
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
  local map = X.layerMap()
  local into = map[S.mesh.objects[S.active].uid]
  local moves = {}
  for oi in pairs(S.objSel) do
    if oi ~= S.active then
      local l = map[S.mesh.objects[oi].uid]
      if l then moves[#moves+1] = { layer = l, rects = X.rectsOf({ [oi] = true }) } end
    end
  end
  local target = M.joinObjects(S.mesh, S.objSel, S.active)
  S.active = target
  S.objSel = { [target] = true }
  commitMesh("Join", function()
    into = into or X.ensureObjLayer(target)
    for _, mv in ipairs(moves) do
      X.copyRects(mv.layer, into, mv.rects, false)
      pcall(function() S.sprite:deleteLayer(mv.layer) end)
    end
  end)
end

local function opHide(unhideAll)
  if not needModel() then return end
  if unhideAll then
    for _, o in ipairs(S.mesh.objects) do o.hidden = false end
  else
    if S.mode ~= "object" then say("Hide works on objects (Object Mode)"); return end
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
  if not o then return end
  local d = Dialog { title = "Rename object" }
  d:entry { id = "name", label = "Name", text = o.name, focus = true }
  d:button { id = "ok", text = "OK" }
  d:button { id = "cancel", text = "Cancel" }
  d:show()
  local name = d.data.ok and d.data.name
  if name and name ~= "" and name ~= o.name and S then
    o.name = M.uniqueName(S.mesh, name)
    commitMesh("Rename")
  end
end

local function opUnwrap(mode)
  if not needModel() then return end
  if mode == "tight" or mode == "tightFresh" then
    -- smallest square-ish texture that holds everything; pixels move along
    local um = mode == "tight" and "all" or "fresh"
    local side = M.tightSize(S.mesh, S.gap, um)
    local test = M.copy(S.mesh)
    local w, h = side, side
    local okFit = false
    for _ = 1, 400 do
      if M.unwrap(test, w, h, S.gap, um, { style = prefs.uvStyle, rotate = prefs.uvRotate, thorough = true }) then okFit = true break end
      test = M.copy(S.mesh)
      if h <= w then h = h + 8 else w = w + 8 end
      if w > 2048 or h > 2048 then break end
    end
    if not okFit then say("Could not pack the texture", true); return end
    local ow, oh = S.sprite.width, S.sprite.height
    local ok = commitMesh(mode == "tight" and "Pack UVs Tight" or "Unwrap Everything", nil, um, { w, h })
    if ok then say("Packed: texture " .. ow .. "x" .. oh .. " -> " .. w .. "x" .. h .. " (painting kept)") end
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
            local r = M.uvRect(f)
            for y = max(0, r.y), min(img.height, r.y + r.h) - 1 do
              for x = max(0, r.x), min(img.width, r.x + r.w) - 1 do
                if (img:getPixel(x, y) >> 24) == 0 then img:drawPixel(x, y, color); any = true; filled = filled + 1 end
              end
            end
          end
        end
        if any then X.setCelImage(layer, fr, img) end
      end
    end
  end)
  S.busy = false
  if not ok then error(err) end
  S.texDirty = true
  app.refresh()
  sceneChanged()
  say(filled > 0 and ("Filled " .. filled .. " empty pixels with the base color") or "No empty pixels on the faces")
end

function X.baseColorDialog()
  if not needModel() then return end
  local d = Dialog { title = "Base color" }
  d:label { text = "New faces are filled with this color on their object's layer." }
  local c = X.baseColor()
  d:color { id = "color", label = "Base color",
    color = Color { r = c & 0xff, g = (c >> 8) & 0xff, b = (c >> 16) & 0xff, a = (c >> 24) & 0xff } }
  d:button { id = "ok", text = "OK" }
  d:button { id = "fg", text = "Use foreground color" }
  d:button { id = "cancel", text = "Cancel" }
  d:show()
  local v
  if d.data.ok then v = d.data.color.rgbaPixel elseif d.data.fg then v = app.fgColor.rgbaPixel end
  if v and S and S.sprite then
    app.transaction("Base color", function() S.sprite.properties(KEY).base = v end)
    say("Base color set")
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
    if type(t) == "table" then for k, v in pairs(t) do sc[k] = v end end
  end
  return sc
end

function X.sunDir(sc)
  local az, el = math.rad(sc.az or 45), math.rad(sc.el or 50)
  return { math.cos(el) * math.sin(az), math.sin(el), math.cos(el) * math.cos(az) }
end

-- applies the scene's light and background (theme color when unset)
function X.applySceneBg()
  local sc = X.sceneProps()
  S.scene = sc
  S.sceneSun = sc.light == "sun" and X.sunDir(sc) or nil
  local want = (type(sc.bg) == "number" and sc.bg ~= 0) and sc.bg or T.viewBg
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
  d:separator { text = "Background" }
  d:check { id = "useBg", label = "Background", text = "own color (else theme)", selected = type(sc.bg) == "number" and sc.bg ~= 0 }
  d:color { id = "bg", color = Color { r = bg & 0xff, g = (bg >> 8) & 0xff, b = (bg >> 16) & 0xff } }
  d:separator { text = "Light" }
  d:combobox { id = "light", label = "Light", option = sc.light == "sun" and "Sun (fixed in the scene)" or "Camera (follows the view)",
    options = { "Camera (follows the view)", "Sun (fixed in the scene)" } }
  d:slider { id = "az", label = "Sun direction", min = -180, max = 180, value = floor(sc.az or 45) }
  d:slider { id = "el", label = "Sun height", min = 5, max = 90, value = floor(sc.el or 50) }
  d:slider { id = "ambient", label = "Shadow lightness %", min = 0, max = 100, value = floor(sc.ambient or 55) }
  d:slider { id = "bands", label = "Shade steps (0 = smooth)", min = 0, max = 6, value = floor(sc.bands or 0) }
  d:label { text = "Sun + steps gives flat pixel-art shading that stays put while the model turns." }
  d:button { id = "ok", text = "OK" }
  d:button { id = "cancel", text = "Cancel" }
  d:show()
  local data = d.data
  if not data.ok or not S or not S.sprite then return end
  local t = {
    bg = data.useBg and data.bg.rgbaPixel or 0,
    light = data.light:match("^Sun") and "sun" or "camera",
    az = data.az, el = data.el, ambient = data.ambient, bands = data.bands,
  }
  app.transaction("Scene settings", function() S.sprite.properties(KEY).scene = t end)
  if t.light == "sun" then S.shading = true end
  X.applySceneBg()
  sceneChanged()
end
Panel._applyScene = X.applySceneBg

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
X.BAKE_KEYS = { "views", "start", "pitch", "light", "colors", "dither", "outline", "corners", "lines",
  "clean", "trim", "bg", "frames", "scale", "ms", "anim" }
X.BAKE_VIEWS = { "8 directions", "4 directions", "Current view", "Turntable (smooth spin)" }
X.BAKE_LIGHT = { "Scene light (flat facets)", "Smooth light (round parts get gradients)", "No light (texture only)" }
X.BAKE_COLORS = { "Only the model's palette", "Any colors" }
X.BAKE_DITHER = { "No dithering", "Dither 2x2", "Dither 4x4" }
X.BAKE_OUTLINE = { "No outline", "Outside, darker shade", "Outside, foreground color", "Inside, darker shade" }
X.BAKE_ANIM = { "All frames", "Only the current frame" }

-- textures of every object on a given frame
function X.texturesAt(frame)
  local spr = S.sprite
  local img = Image(spr.width, spr.height, ColorMode.RGB)
  img:drawSprite(spr, frame.frameNumber)
  local tex = { w = spr.width, h = spr.height, pix = X.readPixels(img) }
  local byObj = {}
  local map = X.layerMap()
  for oi, o in ipairs(S.mesh.objects) do
    local l = map[o.uid]
    if l then byObj[oi] = { w = spr.width, h = spr.height, pix = X.readPixels(X.celImage(l, frame)) } end
  end
  return tex, byObj
end

function X.bakeSprites(o)
  local hid = hiddenSet()
  local data = X.animData()
  -- frames of the animation to render
  local frames = {}
  if o.anim == X.BAKE_ANIM[2] or #S.sprite.frames < 2 or o.previewOnly then
    frames[1] = X.curFrame()
  else
    for i = 1, #S.sprite.frames do frames[i] = i end
  end
  -- one size for every frame: the bounds over all poses
  local mn, mx
  local posed = {}
  for _, fr in ipairs(frames) do
    local pm = X.posedMesh(fr, data)
    posed[fr] = pm
    local vset = {}
    for _, f in ipairs(pm.faces) do if not hid[f.o] then for _, vi in ipairs(f.v) do vset[vi] = true end end end
    local a, b = M.bounds(pm, vset)
    if a then
      if not mn then mn, mx = a, b
      else
        mn = { min(mn[1], a[1]), min(mn[2], a[2]), min(mn[3], a[3]) }
        mx = { max(mx[1], b[1]), max(mx[2], b[2]), max(mx[3], b[3]) }
      end
    end
  end
  if not mn then return nil, "Nothing visible to render" end
  local c = { (mn[1]+mx[1])/2, (mn[2]+mx[2])/2, (mn[3]+mx[3])/2 }
  local rad = V3.len(V3.sub(mx, mn)) / 2
  local k = o.scale
  local size = max(8, ceil(rad * 2 * k) + 6)
  if size > 1024 then return nil, "Too big: lower Pixels per unit" end
  -- which camera angles, and the tag of each
  local yaws, names = {}, {}
  if o.views == X.BAKE_VIEWS[1] or o.views == X.BAKE_VIEWS[2] then
    local n = o.views == X.BAKE_VIEWS[1] and 8 or 4
    for i = 0, n - 1 do yaws[#yaws+1] = i * 2 * math.pi / n; names[#names+1] = X.DIR_NAMES[n][i + 1] end
  elseif o.views == X.BAKE_VIEWS[3] then
    yaws[1] = S.cam.yaw
  else
    local n = max(1, min(64, floor(o.frames or 8)))
    local y0 = o.start and S.cam.yaw or 0
    for i = 0, n - 1 do yaws[#yaws+1] = y0 + i * 2 * math.pi / n end
    if #frames > 1 then frames = { frames[1] } end   -- a spin of one pose
  end
  if o.previewOnly then
    yaws = { yaws[((o.previewView or 1) - 1) % #yaws + 1] }
    names = {}
  end
  local pal
  if o.colors == X.BAKE_COLORS[1] then
    pal = {}
    local P = S.sprite.palettes[1]
    local seen = {}
    for i = 0, #P - 1 do
      local col = P:getColor(i)
      local key = col.red * 65536 + col.green * 256 + col.blue
      if col.alpha > 0 and not seen[key] then seen[key] = true; pal[#pal+1] = { col.red, col.green, col.blue } end
    end
    if #pal == 0 then pal = nil end
  end
  local ol = o.outline
  local bakeOpts = {
    pal = pal,
    dither = (o.dither == X.BAKE_DITHER[2] and 2) or (o.dither == X.BAKE_DITHER[3] and 4) or 0,
    clean = o.clean, lines = o.lines, lineDepth = 2.5, corners = o.corners,
    outline = (ol == X.BAKE_OUTLINE[2] or ol == X.BAKE_OUTLINE[3]) and "outside" or (ol == X.BAKE_OUTLINE[4] and "inside") or nil,
    outlineColor = ol == X.BAKE_OUTLINE[3] and app.fgColor.rgbaPixel or nil,
  }
  if S.texDirty then refreshTexture() end
  local texCache = {}
  local B = R.newBuffers(size, size)
  local imgs, durations, tags = {}, {}, {}
  local bx0, by0, bx1, by1 = size, size, -1, -1
  for vi, yaw in ipairs(yaws) do
    local first = #imgs + 1
    for _, fr in ipairs(frames) do
      local cam = { yaw = yaw, pitch = math.rad(o.pitch or 30), target = c,
                    dist = rad * 4 + 10, fov = S.cam.fov, ortho = true }
      local V = R.setup(cam, size, size)
      V.k = k
      local st = renderState { clean = true, mesh = posed[fr] }
      st.hidden = hid
      st.shading = o.light ~= X.BAKE_LIGHT[3]
      if o.light == X.BAKE_LIGHT[2] then st.bands = 0; st.smooth = true end
      if not texCache[fr] then
        local t, byObj = X.texturesAt(S.sprite.frames[fr])
        texCache[fr] = { t, byObj }
      end
      st.tex, st.texByObj = texCache[fr][1], texCache[fr][2]
      R.render(B, V, st)
      local img = Image(size, size, ColorMode.RGB)
      local x0, y0, x1, y1 = R.bake(B, img, bakeOpts)
      imgs[#imgs+1] = img
      durations[#imgs] = S.sprite.frames[fr].duration
      -- the part every frame uses (frames stay aligned when cropped)
      if x0 then
        bx0, by0, bx1, by1 = min(bx0, x0), min(by0, y0), max(bx1, x1), max(by1, y1)
      end
    end
    if names[vi] then tags[#tags+1] = { name = names[vi], from = first, to = #imgs } end
  end
  S.sceneDirty = true
  if bx1 < 0 then return nil, "Nothing visible to render" end
  local W, H, ox, oy = size, size, 0, 0
  if o.trim then
    local pad = o.pad or 1
    ox, oy = max(0, bx0 - pad), max(0, by0 - pad)
    W, H = min(size, bx1 + pad + 1) - ox, min(size, by1 + pad + 1) - oy
  end
  local out = {}
  for i, img in ipairs(imgs) do
    local cut = Image(W, H, ColorMode.RGB)
    if o.bg then cut:clear(o.bg) end
    cut:drawImage(img, Point(-ox, -oy))
    out[i] = cut
  end
  return { images = out, names = names, tags = tags, durations = durations, w = W, h = H,
           pal = pal and S.sprite.palettes[1] or nil, animFrames = #frames }
end

function X.renderSprites(preset)
  if not needModel() then return end
  local last = {}
  for _, key in ipairs(X.BAKE_KEYS) do last[key] = prefs["bake_" .. key] end
  local o = preset
  if not o then
    local d = Dialog { title = "Render Sprites" }
    local function pick(t, v) for _, x in ipairs(t) do if x == v then return v end end return t[1] end
    local pv = { view = 1 }
    local PW, PH = 260, 170
    local function gather()
      local data = d.data
      local g = {}
      for _, key in ipairs(X.BAKE_KEYS) do g[key] = data[key] end
      g.frames = tonumber(data.frames) or 8
      g.scale = max(0.25, min(8, tonumber(data.scale) or 1))
      g.ms = tonumber(data.ms) or 100
      return g
    end
    local function refresh()
      local g = gather()
      g.previewOnly = true
      g.previewView = pv.view
      if g.bg then g.bg = R.BG end
      local ok, res = pcall(X.bakeSprites, g)
      pv.img = ok and res and res.images and res.images[1] or nil
      pv.err = (not ok) and tostring(res) or nil
      local n = (g.views == X.BAKE_VIEWS[1] and 8) or (g.views == X.BAKE_VIEWS[2] and 4) or nil
      pv.label = n and ("Preview: " .. X.DIR_NAMES[n][(pv.view - 1) % n + 1]) or "Preview"
      pcall(function() d:modify { id = "pvlabel", text = pv.label .. (pv.img and ("  " .. pv.img.width .. "x" .. pv.img.height) or "") } end)
      d:repaint()
    end
    d:canvas { id = "pv", width = PW, height = PH,
      onpaint = function(ev)
        local gc = ev.context
        gc.color = Color { r = 60, g = 60, b = 76 }
        gc:fillRect(Rectangle(0, 0, PW, PH))
        local img = pv.img
        if img then
          local z = max(1, min(floor(PW / img.width), floor(PH / img.height), 6))
          local w, h = img.width * z, img.height * z
          gc:drawImage(img, Rectangle(0, 0, img.width, img.height), Rectangle((PW - w) // 2, (PH - h) // 2, w, h))
        end
      end,
      onmousedown = function(ev)
        pv.view = pv.view + ((ev.button == MouseButton.RIGHT) and -1 or 1)
        if pv.view < 1 then pv.view = 8 end
        refresh()
      end }
    d:label { id = "pvlabel", text = "Preview (click: next direction)" }
    d:separator { text = "Views" }
    d:combobox { id = "views", label = "Views", options = X.BAKE_VIEWS, option = pick(X.BAKE_VIEWS, last.views), onchange = refresh }
    if #S.sprite.frames > 1 then
      d:combobox { id = "anim", label = "Animation", options = X.BAKE_ANIM, option = pick(X.BAKE_ANIM, last.anim), onchange = refresh }
    end
    d:number { id = "frames", label = "Turntable frames", text = tostring(last.frames or 8), decimals = 0, onchange = refresh }
    d:check { id = "start", label = "", text = "turntable starts at the current view", selected = last.start ~= false, onclick = refresh }
    d:slider { id = "pitch", label = "Camera height", min = 0, max = 89, value = last.pitch or 30, onchange = refresh }
    d:number { id = "scale", label = "Pixels per unit", text = tostring(last.scale or 1), decimals = 2, onchange = refresh }
    d:separator { text = "Look" }
    d:combobox { id = "light", label = "Light", options = X.BAKE_LIGHT, option = pick(X.BAKE_LIGHT, last.light), onchange = refresh }
    d:combobox { id = "colors", label = "Colors", options = X.BAKE_COLORS, option = pick(X.BAKE_COLORS, last.colors), onchange = refresh }
    d:combobox { id = "dither", label = "Dithering", options = X.BAKE_DITHER, option = pick(X.BAKE_DITHER, last.dither), onchange = refresh }
    d:combobox { id = "outline", label = "Outline", options = X.BAKE_OUTLINE, option = pick(X.BAKE_OUTLINE, last.outline), onchange = refresh }
    d:check { id = "corners", label = "", text = "outline corners too (thicker look)", selected = last.corners == true, onclick = refresh }
    d:check { id = "lines", label = "", text = "dark lines where parts overlap", selected = last.lines ~= false, onclick = refresh }
    d:check { id = "clean", label = "", text = "remove stray edge pixels", selected = last.clean ~= false, onclick = refresh }
    d:separator { text = "Output" }
    d:check { id = "trim", label = "", text = "crop to the model (same size every frame)", selected = last.trim ~= false, onclick = refresh }
    d:check { id = "bg", label = "", text = "fill the background (else transparent)", selected = last.bg == true, onclick = refresh }
    d:number { id = "ms", label = "Frame time (ms)", text = tostring(last.ms or 100), decimals = 0 }
    d:label { text = "Dithering needs: Smooth light + Only the model's palette." }
    d:label { text = "Each direction becomes a tag (S faces you); animation frames go inside it." }
    d:button { id = "ok", text = "Render" }
    d:button { id = "cancel", text = "Cancel" }
    pcall(refresh)
    d:show()
    local data = d.data
    if not data or not data.ok or not S or not S.mesh then return end
    o = gather()
    for _, key in ipairs(X.BAKE_KEYS) do prefs["bake_" .. key] = o[key] end
  end
  local given = o
  o = {}
  for key, v in pairs(given) do o[key] = v end
  o.scale = max(0.25, min(8, o.scale or 1))
  if o.bg == true then o.bg = R.BG end
  local res, err = X.bakeSprites(o)
  if not res then say(err, true); return end
  local name = (S.sprite.filename ~= "" and app.fs.fileTitle(S.sprite.filename)) or "model"
  local spr = Sprite(res.w, res.h, ColorMode.RGB)
  app.transaction("Render Sprites", function()
    if res.pal then spr:setPalette(res.pal) end
    spr.layers[1].name = name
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
  end)
  app.refresh()
  say("Rendered " .. #res.images .. " frame(s), " .. res.w .. "x" .. res.h .. ", into a new sprite")
  return spr
end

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
  for _, sg in ipairs(M.loopCutPreview(S.mesh, key, activeFilter(), lc.cuts)) do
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
  local edges = M.loopCut(S.mesh, key, filter, cuts)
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
  local edges = M.loopCut(S.mesh, sl.key, sl.filter, 1, t)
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
    S.sel.edges = M.loopCut(S.mesh, sl.key, sl.filter, 1, 0.5) or {}
  end
  commitMesh("Loop cut")
  say("Loop cut - painted pixels stay where they were")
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
  local inner, rig = M.inset(S.mesh, faces)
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
  segs = segs or S.bevelSegs or 1
  local added, used = M.bevel(S.mesh, keys, width, activeFilter(), segs)
  if not added then say("Nothing to bevel there (edges need a face on both sides)"); return end
  S.bevelWidth, S.bevelSegs = width, segs
  setSelMode("face")
  S.sel.faces = added
  S.sel.verts, S.sel.edges = {}, {}
  local ok = commitMesh("Bevel")
  if ok then
    S.adjust = { title = "Adjust Bevel", specs = { { "w", "Width (px)", 0.5, 64, 0.5 }, { "segs", "Segments", 1, 6 } },
      params = { w = width, segs = segs }, rev = S.rev, mode = "edit", redo = function(params) X.opBevel(params.w, saved, params.segs) end }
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
  local out = M.subdivide(S.mesh, faces)
  setSelMode("face")
  S.sel.faces = out
  commitMesh("Subdivide")
  say("Subdivided - painted pixels stay in place")
end

function X.opTriangulate()
  if not needActive() or S.mode ~= "edit" then return end
  local faces = X.selectedFaces()
  if next(faces) == nil then say("Select faces to triangulate"); return end
  S.sel.faces = M.triangulate(S.mesh, faces)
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
  S.adjust = { title = title, specs = specs, params = params, rev = S.rev, mode = S.mode, redo = redo }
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
  local added, why = M.bridge(S.mesh, sel, activeFilter(), params)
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
    n, out = M.dissolveVerts(S.mesh, sel.verts, activeFilter())
  else
    local keys = {}
    if mode == "edge" then keys = sel.edges
    else
      for key, fs in pairs((M.topology(S.mesh, activeFilter()))) do
        if #fs == 2 and sel.faces[fs[1]] and sel.faces[fs[2]] then keys[key] = true end
      end
    end
    if not next(keys) then say(mode == "edge" and "Select edges to dissolve" or "Select two or more faces that touch"); return end
    n, out = M.dissolve(S.mesh, keys, activeFilter())
  end
  if n == 0 then say("Those cannot be dissolved into one clean face"); return end
  X.setSel(mode, mode == "face" and out or nil)
  commitMesh("Dissolve")
  say("Dissolved")
end

function X.opConnect()
  if not X.editReady("Connect") then return end
  if S.sel.mode ~= "vert" then say("Connect: select two vertices (1), then press J"); return end
  local new, why = M.connect(S.mesh, S.sel.verts, activeFilter())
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
  local added, why = M.solidify(S.mesh, X.opFaces(), params.t, S.mode == "edit" and activeFilter() or nil)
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
  local added = M.array(S.mesh, faces, params.n, { params.x, params.y, params.z })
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
  if S.mode ~= "edit" or not S.active then return end
  local r = (shrink and M.shrinkSelection or M.growSelection)(S.mesh, S.sel, activeFilter())
  S.sel.verts, S.sel.edges, S.sel.faces = r.verts, r.edges, r.faces
  if S.sel.mode ~= "vert" then S.sel.verts = {} end
  if S.sel.mode ~= "edge" then S.sel.edges = {} end
  if S.sel.mode ~= "face" then S.sel.faces = {} end
  sceneChanged()
end

-- every selected edge grows into its loop / ring
function X.selLoops(ring)
  if S.mode ~= "edit" or not S.active then return end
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
end

local function undo()
  if app.sprite ~= S.sprite then return end
  if S.modal then cancelModal() return end
  app.command.Undo()
end

local function redo()
  if app.sprite ~= S.sprite then return end
  app.command.Redo()
end

local function setView(yaw, pitch)
  S.cam.yaw, S.cam.pitch = math.rad(yaw), math.rad(pitch)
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
  for i = 1, B.w * B.h do if B.face[i] == 0 then B.color[i] = 0 end end
  local img = Image(B.w, B.h, ColorMode.RGB)
  R.toImage(B, img)
  S.sceneDirty = true
  local spr = Sprite(B.w, B.h, ColorMode.RGB)
  spr.cels[1].image = img
  app.refresh()
end

local function exportOBJ()
  if not needModel() then return end
  local d = Dialog { title = "Export Model" }
  d:combobox { id = "fmt", label = "Format", option = prefs.exportFmt or "OBJ (+ MTL + PNG)",
    options = { "OBJ (+ MTL + PNG)", "glTF (one file, texture inside)", "STL (shape only, 3D printing)", "PLY (+ PNG)" } }
  d:file { id = "path", label = "File", save = true, filetypes = { "obj", "gltf", "stl", "ply" }, filename = "model" }
  d:number { id = "unit", label = "Pixels per unit", text = "16", decimals = 0 }
  d:check { id = "hidden", label = "Hidden objects", text = "include", selected = false }
  local animated = X.hasAnim() and #S.sprite.frames > 1
  if animated then
    d:check { id = "anim", label = "Animation", text = "glTF: include it (every frame)", selected = true }
    d:check { id = "pose", label = "Pose", text = "OBJ / STL / PLY: as on the current frame", selected = true }
  end
  d:button { id = "ok", text = "Export" }
  d:button { id = "cancel", text = "Cancel" }
  d:show()
  local data = d.data
  if not data.ok then return end
  local path = data.path
  if not path or path == "" then return end
  prefs.exportFmt = data.fmt
  local ext = data.fmt:match("^glTF") and "gltf" or data.fmt:match("^STL") and "stl" or data.fmt:match("^PLY") and "ply" or "obj"
  path = path:gsub("%.[%w]+$", "")
  local base = path
  path = base .. "." .. ext
  local name = app.fs.fileTitle(path)
  local unit = 1 / max(1, tonumber(data.unit) or 16)
  -- the exported mesh: visible objects only unless asked otherwise
  local mesh = S.mesh
  local useAnim = animated and ext == "gltf" and data.anim
  if animated and ext ~= "gltf" and data.pose then mesh = M.copy(X.posedMesh(X.curFrame())) end
  if not data.hidden then
    local hid = hiddenSet()
    if next(hid) then
      mesh = M.copy(mesh)
      local keep = {}
      for _, f in ipairs(mesh.faces) do if not hid[f.o] then keep[#keep+1] = f end end
      mesh.faces = keep
    end
  end
  local W, H = S.sprite.width, S.sprite.height
  local tex = Image(W, H, ColorMode.RGB)
  tex:drawSprite(S.sprite, (app.frame and app.frame.sprite == S.sprite) and app.frame.frameNumber or 1)
  local function write(p, text)
    local f = assert(io.open(p, "wb")); f:write(text); f:close()
  end
  if ext == "obj" then
    write(path, M.toOBJ(mesh, W, H, name, unit))
    write(base .. ".mtl", "newmtl texture\nKd 1 1 1\nmap_Kd " .. name .. ".png\n")
    tex:saveAs(base .. ".png")
    say("Exported " .. name .. ".obj / .mtl / .png")
  elseif ext == "gltf" then
    local pngPath = app.fs.joinPath(app.fs.tempPath, "pixel3d_export.png")
    tex:saveAs(pngPath)
    local f = io.open(pngPath, "rb")
    local png = f and f:read("a") or ""
    if f then f:close() end
    local anim
    if useAnim then
      local adata = X.animData(true)
      anim = { times = {}, objs = {} }
      local t = 0
      for i, fr in ipairs(S.sprite.frames) do anim.times[i] = t; t = t + fr.duration end
      for oi, o in ipairs(S.mesh.objects) do
        local keys = adata.objs[tostring(o.uid)]
        if keys then
          local poses = {}
          for i = 1, #S.sprite.frames do poses[i] = M.poseAt(keys, i, adata.smooth) end
          anim.objs[oi] = { pivot = X.objPivot(S.mesh, oi), poses = poses }
        end
      end
    end
    write(path, M.toGLTF(mesh, W, H, png, unit, anim))
    say("Exported " .. name .. ".gltf (texture inside, nearest filtering)")
  elseif ext == "stl" then
    write(path, M.toSTL(mesh, name, unit))
    say("Exported " .. name .. ".stl")
  else
    write(path, M.toPLY(mesh, W, H, name .. ".png", unit))
    tex:saveAs(base .. ".png")
    say("Exported " .. name .. ".ply / .png")
  end
end

local function buildModel(spr, shape, size, fillColor)
  local mesh = M.new()
  if shape ~= "empty" then
    local oi = M.addObject(mesh, PRIM_NAMES[shape] or "Object")
    M.addPrimitive(mesh, shape, size, oi)
  end
  local ok = M.unwrap(mesh, spr.width, spr.height, prefs.uvGap or 1, "smart", { style = prefs.uvStyle, rotate = prefs.uvRotate })
  app.transaction("Create 3D model", function()
    local layer = spr.layers[1]
    if fillColor then
      local cel = spr.cels[1]
      if cel and cel.layer.isImage then
        -- only the faces get the base color; the rest of the canvas stays free
        local img = Image(spr.width, spr.height, ColorMode.RGB)
        for _, f in ipairs(mesh.faces) do if f.uv then X.fillRect(img, M.uvRect(f), fillColor) end end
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

function Panel.newModelDialog()
  local d = Dialog { title = "New 3D Model" }
  d:combobox { id = "tex", label = "Texture", option = "64x64", options = { "32x32", "64x64", "128x128", "256x256" } }
  d:combobox { id = "shape", label = "Start with", option = "cube", options = { "cube", "plane", "cylinder", "empty" } }
  d:number { id = "size", label = "Size (px)", text = "16", decimals = 0 }
  d:check { id = "fill", label = "Base color", text = "fill texture", selected = true }
  d:color { id = "color", color = Color { r = 180, g = 170, b = 150 } }
  d:button { id = "ok", text = "Create" }
  d:button { id = "cancel", text = "Cancel" }
  d:show()
  if not d.data.ok then return end
  local tw = tonumber(d.data.tex:match("^(%d+)")) or 64
  local size = max(1, floor(tonumber(d.data.size) or 16))
  local spr = Sprite(tw, tw, ColorMode.RGB)
  pcall(function() spr.layers[1].name = "Texture" end)
  local fill = d.data.fill and d.data.color.rgbaPixel or nil
  if not buildModel(spr, d.data.shape, size, fill) then
    app.alert("The shape did not fit into the texture. Pick a bigger texture or a smaller size.")
  end
  Panel.open()
  if S then attachSprite(spr, true) end
end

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
  name = name:match("(%S+)$") or name   -- drop options like "-bm 1"
  local candidates = { name, app.fs.joinPath(dir, name), app.fs.joinPath(dir, app.fs.fileName(name)) }
  for _, p in ipairs(candidates) do
    if app.fs.isFile(p) then
      local ok, img = pcall(function() return Image { fromFile = p } end)
      if ok and img then return img, p end
    end
  end
  return nil
end

function Panel.importOBJ()
  local d = Dialog { title = "Import OBJ (from Blender etc.)" }
  d:file { id = "path", label = "OBJ file", open = true, filetypes = { "obj" } }
  d:number { id = "scale", label = "Pixels per unit", text = "16", decimals = 0 }
  d:check { id = "uv", label = "UVs", text = "keep the file's UVs", selected = true }
  d:check { id = "tex", label = "Texture", text = "load the material's image", selected = true }
  d:check { id = "floor", label = "Place", text = "stand it on the floor", selected = true }
  d:label { text = "Blender: File > Export > Wavefront (.obj), Forward -Z, Up Y." }
  d:button { id = "ok", text = "Import" }
  d:button { id = "cancel", text = "Cancel" }
  d:show()
  local data = d.data
  if not data.ok or not data.path or data.path == "" then return end
  local text = readFile(data.path)
  if not text then app.alert("Could not read " .. data.path) return end
  local parsed = M.parseOBJ(text)
  if #parsed.objects == 0 then app.alert("No faces found in that OBJ file.") return end
  local nfaces = 0
  for _, o in ipairs(parsed.objects) do nfaces = nfaces + #o.faces end
  if nfaces > 6000 then
    if app.alert { title = "Pixel 3D", text = { "This model has " .. nfaces .. " faces.",
        "Pixel 3D is made for low-poly models; this may be slow." }, buttons = { "Import anyway", "Cancel" } } ~= 1 then
      return
    end
  end
  local texImg
  if data.tex then texImg = findTexture(data.path, parsed.mtllib) end

  local spr = app.sprite
  local newSprite = not isModel(spr)
  if newSprite then
    local w, h = 64, 64
    if texImg then w, h = min(1024, texImg.width), min(1024, texImg.height) end
    spr = Sprite(w, h, ColorMode.RGB)
    app.transaction("New 3D model", function()
      local p = spr.properties(KEY)
      p.mesh = M.serialize(M.new())
      p.rev = 1
    end)
  end
  if spr.colorMode ~= ColorMode.RGB then app.alert("The model's sprite must be RGB.") return end
  Panel.open()
  if not S then return end
  attachSprite(spr, true)

  local mesh = S.mesh
  local s = max(0.001, tonumber(data.scale) or 16)
  local x = 0
  local _, mx = M.bounds(mesh)
  if mx then x = ceil(mx[1]) + 8 end
  local ids = M.addOBJ(mesh, parsed, { scale = s, texW = spr.width, texH = spr.height,
    useUV = data.uv, floor = data.floor, x = x })
  local tw, th = spr.width, spr.height  -- the imported UVs are relative to this
  local ok = commitMesh("Import OBJ", function()
    local map = X.layerMap()
    local t
    if texImg then
      t = Image(texImg)
      if t.width ~= tw or t.height ~= th then t:resize(tw, th) end
    end
    for _, oi in ipairs(ids) do
      local layer = X.ensureObjLayer(oi, map)
      if t then
        -- each object's layer gets the parts of the image its faces use
        local img = X.celImage(layer, spr.frames[1])
        for _, f in ipairs(mesh.faces) do
          if f.o == oi and f.uv and M.isForeignUV(f) then
            local r = M.uvRect(f)
            for yy = max(0, r.y), min(th, r.y + r.h) - 1 do
              for xx = max(0, r.x), min(tw, r.x + r.w) - 1 do img:drawPixel(xx, yy, t:getPixel(xx, yy)) end
            end
          end
        end
        X.setCelImage(layer, spr.frames[1], img)
      end
    end
    if newSprite then
      -- the empty starting layer is not needed
      for _, l in ipairs(spr.layers) do
        if l.isImage and not X.layerUid(l) and #spr.layers > 1 then pcall(function() spr:deleteLayer(l) end) break end
      end
    end
  end)
  app.refresh()
  S.mode = "object"
  S.objSel = {}
  for _, oi in ipairs(ids) do S.objSel[oi] = true end
  S.active = ids[#ids]
  frameModel()
  if ok then say("Imported " .. #ids .. " object(s), " .. nfaces .. " faces") end
  sceneChanged()
end

local function convertSprite()
  local spr = app.sprite
  if not spr then say("Open a sprite first"); return end
  if isModel(spr) then attachSprite(spr, true); return end
  if spr.colorMode ~= ColorMode.RGB then say("Convert the sprite to RGB first (Sprite > Color Mode)", true); return end
  local res = app.alert {
    title = "Pixel 3D",
    text = { "Turn \"" .. app.fs.fileTitle(spr.filename) .. "\" into a 3D model?",
             "Its image becomes the texture. A cube is added; you can undo this." },
    buttons = { "Yes", "Cancel" } }
  if res ~= 1 then return end
  buildModel(spr, "cube", S.primSize, nil)
  attachSprite(spr, true)
end

local HELP = {
  "MODES     Tab Object / Edit | Ctrl+Tab Texture Paint | or the three buttons top left",
  "OBJECTS   every cube you add in Object Mode is its own object (list on the right).",
  "          They all share one texture: this sprite. Click to select, Shift adds.",
  "          G R S move/rotate/scale | Shift+D duplicate | X delete | H hide | Alt+H unhide",
  "          Ctrl+J join | F2 rename | Shift+A add (next to the others)",
  "          Ctrl+C / Ctrl+V copy and paste objects with their pixels (also into another model)",
  "Render    F12 or menu > Render Sprites: 4/8 directions as tagged frames, palette ramps, dithering, outline",
  "Animate   Object Mode: I keyframe, Alt+I delete, Alt+A play, arrows prev/next frame, Alt+N new frame",
  "          keys live on Aseprite's frames; moving an animated object on a frame keys it",
  "          onion skin: red = frame before, green = after | Shift+D / Ctrl+V keep the animation",
  "Model     Ctrl+B bevel edges (width, roundness bottom left) | Add > Lathe: draw half an outline, it is spun",
  "          after Add: the box bottom left changes sides, rings, size (wheel over a number)",
  "EDIT      1 vertex | 2 edge | 3 face | click / drag select (Shift adds) | Alt+click loop",
  "          G R S, then X / Y / Z axis (twice = normal, Shift = plane) | type a number: G X 5 Enter",
  "          V during G: jump to the vertex under the mouse | click confirms | RMB / Esc cancel | Ctrl no snap",
  "          E extrude (faces or edges) | Shift+D duplicate | X delete | M merge | F fill face",
  "          N flip | P separate to new object | L linked | A all | U unwrap",
  "          I inset | Ctrl+R loop cut (wheel = cuts) | Ctrl+T triangulate | Shift+X mirror X",
  "          G G edge slide | J connect vertices | Ctrl+X dissolve | Ctrl+E edge menu (bridge, loop, ring)",
  "          Ctrl+= / Ctrl+- grow / shrink selection | Ctrl+Alt+click edge ring",
  "          - / = snap step | Mesh menu: subdivide, symmetrize, solidify, array",
  "NAVIGATE  MMB / RMB drag orbit | Shift+drag pan | wheel zoom | the axis gizmo",
  "          View > Trackpad Navigation: two fingers orbit, pinch zooms",
  "          numpad 1 / 3 / 7 front, right, top (Ctrl = opposite) | 2 4 6 8 turn | 5 persp | Home all | . selected",
  "PAINT     B draw | E erase | G fill (Shift = whole face) | I or Alt+click pick | L line",
  "          U rect | Shift+U ellipse | R blur | Shift+B spray | Shift+click line | [ ] size",
  "          uses Aseprite's brush (round, square, custom) | Shift+X mirror painting",
  "UV        UV button: drag pieces (pixels follow) | R rotate | X Y flip | = - scale | L linked",
  "          drag a white corner of a selected face to reshape it | UV menu: Pack Tight, styles",
  "          paints on the active layer and frame | Ctrl+Z undo (shared with Aseprite)",
  "TEXTURE   the sprite in Aseprite's own canvas is the UV layout: draw there too.",
  "PANEL     drag the panel's outer edge to fit it to your layout.",
}

local function showHelp()
  local d = Dialog { title = "Pixel 3D keys" }
  for _, l in ipairs(HELP) do d:label { text = l }; d:newrow() end
  d:button { text = "OK" }
  d:show { wait = false }
end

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
  fill = { "Fill", "G", "Fills the same-colored area inside one face. Shift+click (or faces selected in Edit Mode) replaces that color on the whole face(s)." },
  pick = { "Pick color", "I", "Takes the color under the cursor as the foreground color. Alt+click does the same with any tool." },
  line = { "Line", "L", "Drag a straight line of pixels on one face. With the pencil, Shift+click draws a line from the last point." },
  rect = { "Rectangle", "U", "Drag a pixel rectangle outline on one face." },
  ellipse = { "Ellipse", "Shift+U", "Drag a pixel ellipse outline on one face." },
  blur = { "Blur", "R", "Softens pixels under the brush (averages each pixel with its neighbours on the same face)." },
  spray = { "Spray", "Shift+B", "Sprinkles random pixels of the foreground color around the cursor." },
  inset = { "Inset", "I", "Makes a smaller copy of each selected face inside it, with a ring of new faces around. Move the mouse or type the width in pixels, click to confirm. Painted pixels stay in place." },
  loopcut = { "Loop Cut", "Ctrl+R", "Hover an edge to see the cut, mouse wheel sets how many cuts, click to cut. A single cut then slides with the mouse (whole pixels, Ctrl = free); click again to place it. Painted pixels stay in place." },
  mirror = { "Mirror X", "Shift+X", "Symmetry across the red X axis: moving vertices moves their mirror twins, painting paints both sides." },
  magnet = { "Snap", "Ctrl inverts", "Moves snap to the grid step (- and = change it). Hold Ctrl to do the opposite of this button." },
  xray = { "X-Ray", "Z", "See through the model: lets you select vertices and edges on the back side." },
  shade = { "Shading", nil, "Simple lighting so the shape reads in 3D. Turn it off to see the texture's exact colors." },
  split = { "Split", nil, "Shrinks the panel to the right so Aseprite's canvas (the flat UV texture) stays visible on the left." },
  main = { "Menu", nil, "New model, import / export OBJ, snapshot, panel position, keys." },
  close = { "Close panel", nil, "Hides the 3D panel. Your model stays inside the sprite." },
  outliner = { "Objects", nil, "Every object is a layer of this sprite (same names as in the timeline). Click selects, Shift+click adds, double-click renames." },
  menus = { "Menu", nil, "Commands for the current mode, like Blender's header menus." },
  gizmo = { "View axis", nil, "Click an axis ball to look along it, drag to orbit." },
  persp = { "Perspective / Ortho", "Num 5", "Switches between perspective and flat (orthographic) projection." },
  frame = { "Frame", "Home", "Zooms to show the whole model (. on the numpad frames the selection)." },
  grip = { "Resize panel", nil, "Drag this edge to fit the panel to your Aseprite layout. It is remembered." },
  brushMinus = { "Smaller brush", "[", nil },
  brushPlus = { "Bigger brush", "]", nil },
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

local function menuItems(name)
  if name == "view" then
    local items = {
      { text = "Frame All", key = "Home", action = function() frameModel(); sceneChanged() end },
      { text = "Frame Selected", key = "Num .", action = frameSelected },
      { text = "Front", key = "Num 1", action = function() setView(0, 0) end },
      { text = "Right", key = "Num 3", action = function() setView(90, 0) end },
      { text = "Top", key = "Num 7", action = function() setView(0, 89.9) end },
      { text = "Scene: Background & Light...", action = X.sceneDialog },
      "-",
      { text = "Trackpad Navigation", check = function() return prefs.trackpad end,
        action = function() prefs.trackpad = not prefs.trackpad
          say(prefs.trackpad and "Trackpad: two fingers orbit, Shift+two fingers pan, pinch zooms" or "Mouse navigation") end },
      { text = "Perspective", key = "Num 5", check = function() return not S.cam.ortho end,
        action = function() S.cam.ortho = not S.cam.ortho; sceneChanged() end },
      "-",
      { text = "X-Ray", key = "Z", check = function() return S.xray end, action = function() S.xray = not S.xray; sceneChanged() end },
      { text = "Shading", check = function() return S.shading end, action = function() S.shading = not S.shading; sceneChanged() end },
      { text = "Floor grid", check = function() return S.grid end, action = function() S.grid = not S.grid; sceneChanged() end },
      { text = "Object list", check = function() return S.outlinerOpen end, action = function() S.outlinerOpen = not S.outlinerOpen; sceneChanged() end },
      { text = "Edges while painting", check = function() return S.paintWire end, action = function() S.paintWire = not S.paintWire; sceneChanged() end },
      { text = "Snap", key = "Ctrl inverts", check = function() return S.snap end, action = function() S.snap = not S.snap end },
      { text = "Snap step: " .. (S.gridStep or 1) .. " px  (smaller)", key = "-", action = function() X.setGrid(-1) end, keep = true },
      { text = "Snap step: " .. (S.gridStep or 1) .. " px  (bigger)", key = "=", action = function() X.setGrid(1) end, keep = true },
      "-",
    }
    for _, it in ipairs(pixelSizeItems()) do items[#items+1] = it end
    return items
  elseif name == "select" then
    if S.mode == "object" then
      return {
        { text = "All / None", key = "A", action = selectAll },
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
  elseif name == "animate" then
    local data = X.animData()
    return {
      { text = "Insert Keyframe (selected objects)", key = "I", action = X.insertKey },
      { text = "Delete Keyframe on this frame", key = "Alt+I", action = function() X.deleteKey(false) end },
      { text = "Clear Animation of selected", action = function() X.deleteKey(true) end },
      "-",
      { text = "Auto Keying (moves always make keys)", check = function() return S.autoKey end,
        action = function() S.autoKey = not S.autoKey end },
      { text = "Smooth start / stop between keys", check = function() return data.smooth end, action = X.toggleSmooth },
      { text = "Onion skin (frames before / after)", check = function() return S.onion ~= false end,
        action = function() S.onion = S.onion == false; sceneChanged() end },
      "-",
      { text = "Play / Stop", key = "Alt+A", action = X.togglePlay },
      { text = "Previous Frame", key = "Left", action = function() X.stepFrame(-1) end },
      { text = "Next Frame", key = "Right", action = function() X.stepFrame(1) end },
      { text = "New Frame (copy of this one)", key = "Alt+N", action = X.newFrame },
      "-",
      { text = "Render Sprites (all frames, all directions)...", key = "F12", action = function() X.renderSprites() end },
    }
  elseif name == "add" then
    local into = S.mode == "edit" and activeObj() and (" (into " .. activeObj().name .. ")") or ""
    return {
      { text = "Cube" .. into, key = "Shift+A", action = function() opAddPrimitive("cube") end },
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
      { text = "Copy", key = "Ctrl+C", action = function() X.copyObjects() end },
      { text = "Paste (also into another model)", key = "Ctrl+V", action = function() X.pasteObjects() end },
      { text = "Join", key = "Ctrl+J", action = opJoin },
      { text = "Separate Loose Parts", action = opSeparateLoose },
      { text = "Array (repeat in a row)", action = function() X.opArray() end },
      { text = "Solidify (thickness)", action = function() X.opSolidify() end },
      { text = "Rename", key = "F2", action = function() opRename() end },
      { text = "Flip Normals", key = "N", action = opFlip },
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
      { text = "Mirror X editing", key = "Shift+X", check = function() return S.mirror end, action = X.toggleMirror },
      { text = "Duplicate", key = "Shift+D", action = opDuplicate },
      { text = "Merge at Center", key = "M", action = opMerge },
      { text = "Make Face", key = "F", action = opMakeFace },
      { text = "Flip Normals", key = "N", action = opFlip },
      { text = "Separate to New Object", key = "P", action = opSeparate },
      "-",
      { text = "Dissolve", key = "Ctrl+X", action = X.opDissolve },
      { text = "Delete", key = "X", action = opDelete },
    }
  elseif name == "edge" then
    return {
      { text = "Bridge (two loops or two faces)", action = function() X.opBridge() end },
      { text = "Edge Slide", key = "G G", action = function() if X.editReady("Edge Slide") then X.startSlide() end end },
      { text = "Loop Cut", key = "Ctrl+R", action = X.armLoopCut },
      { text = "Bevel Edges", key = "Ctrl+B", action = function() X.opBevel() end },
      { text = "Dissolve", key = "Ctrl+X", action = X.opDissolve },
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
      { text = "Nudge 1 px", key = "Arrows", action = function() end },
      "-",
      { text = "Reset to Pixel-Perfect", key = "U", action = X.uvReset },
      { text = "Snap Corners to Pixels", action = X.uvSnap },
      { text = "Unwrap New Faces", action = function() opUnwrap("smart") end },
      { text = "Unwrap Everything Again (islands)", action = function() opUnwrap("fresh") end },
      { text = "Pack Tight (smallest texture)", action = function() opUnwrap("tight") end },
      "-",
      { text = "Fit View", key = "Home", action = X.uvFit },
    }
  elseif name == "uv" then
    return {
      { text = "Unwrap New Faces", key = "U", action = function() opUnwrap("smart") end },
      { text = "Unwrap Everything Again (islands)", action = function() opUnwrap("fresh") end },
      { text = "Repack All", action = function() opUnwrap("all") end },
      { text = "Pack Tight (smallest texture)", action = function() opUnwrap("tight") end },
      "-",
      { text = "Fill Empty Faces", action = X.opFillEmpty },
      { text = "Base Color...", action = X.baseColorDialog },
      "-",
      { text = "Style: Strips (smooth parts joined)", check = function() return (prefs.uvStyle or "strips") == "strips" end,
        action = function() prefs.uvStyle = "strips"; say("New unwraps join smooth surfaces into strips (use Unwrap Everything Again to redo)") end },
      { text = "Style: Islands (boxes unfold to crosses)", check = function() return prefs.uvStyle == "islands" end,
        action = function() prefs.uvStyle = "islands"; say("New unwraps unfold whole shapes (use Unwrap Everything Again to redo)") end },
      { text = "Style: Separate Faces (most compact)", check = function() return prefs.uvStyle == "faces" end,
        action = function() prefs.uvStyle = "faces"; say("New unwraps keep every face apart (use Unwrap Everything Again to redo)") end },
      "-",
      { text = "Padding: none (most compact)", check = function() return S.gap == 0 end,
        action = function() S.gap = 0; prefs.uvGap = 0; say("No space between pieces (Pack Tight to apply to old pieces)") end },
      { text = "Padding: 1 px", check = function() return S.gap == 1 end,
        action = function() S.gap = 1; prefs.uvGap = 1; say("1 px between pieces") end },
      { text = "Rotate pieces to fit", check = function() return prefs.uvRotate ~= false end,
        action = function() prefs.uvRotate = (prefs.uvRotate == false); say(prefs.uvRotate ~= false and "Pieces may turn 90 degrees when that packs tighter" or "Pieces stay upright") end },
      "-",
      { text = "Grow texture when full", check = function() return prefs.autoGrow ~= false end,
        action = function() prefs.autoGrow = (prefs.autoGrow == false) end },
    }
  elseif name == "brush" then
    return {
      { text = "Draw", key = "B", check = function() return S.paintTool == "draw" end, action = function() S.paintTool = "draw" end },
      { text = "Erase", key = "E", check = function() return S.paintTool == "erase" end, action = function() S.paintTool = "erase" end },
      { text = "Fill", key = "G", check = function() return S.paintTool == "fill" end, action = function() S.paintTool = "fill" end },
      { text = "Pick color", key = "I", check = function() return S.paintTool == "pick" end, action = function() S.paintTool = "pick" end },
    }
  elseif name == "main" then
    return {
      { text = "New 3D Model...", action = function() Panel.newModelDialog() end },
      { text = "Use This Sprite as Model", action = convertSprite },
      "-",
      { text = "Import OBJ...", action = function() Panel.importOBJ() end },
      { text = "Export Model (OBJ, glTF, STL, PLY)...", action = exportOBJ },
      { text = "Snapshot View to New Sprite", action = snapshot },
      { text = "Render Sprites (directions, turntable)...", action = function() X.renderSprites() end },
      "-",
      { text = "Scene (background, light)...", action = X.sceneDialog },
      "-",
      { text = "Split with texture", check = function() return (prefs.split or 0) > 0 end, action = toggleSplit },
      { text = "Panel Position...", action = positionDialog },
      { text = "Reset Panel Position", action = resetPosition },
      { text = "Keys...", action = showHelp },
      "-",
      { text = "Close Panel", action = function() Panel.close() end },
    }
  end
  return {}
end

local function openMenu(name, x, y)
  S.menu = { name = name, x = x, y = y, items = menuItems(name) }
  S.tipShow, S.tipFor = false, nil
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

local function hit(x, y, w, h, action, opts)
  S.hits[#S.hits+1] = { x = x, y = y, w = w, h = h, action = action,
    tip = opts and opts.tip, id = opts and opts.id, dbl = opts and opts.dbl }
end

local function isHover(x, y, w, h)
  local m = S.mouse
  return m and not S.menu and m.x >= x and m.y >= y and m.x < x + w and m.y < y + h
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
  if S.mode == "uvedit" then return end
  local tools = S.mode == "edit" and EDIT_TOOLS or (S.mode == "object" and OBJECT_TOOLS or PAINT_TOOLS)
  local y = y0 + 2
  local bw, bh = TOOL_W - 2, 22
  local cur = currentTool()
  for _, id in ipairs(tools) do
    local tid = id
    local act = function() setTool(tid) end
    if tid == "loopcut" then act = function() X.armLoopCut() end
    elseif tid == "inset" then act = function() X.opInset() end end
    button(gc, 1, y, bw, bh, { icon = id, style = "tool", active = cur == id or (tid == "loopcut" and S.loopCut),
      tip = TIPS[id], action = act })
    y = y + bh
  end
end

local function drawHeader(gc)
  -- looks like Aseprite's menu bar
  gc.color = T.menuFace
  gc:fillRect(Rectangle(0, 0, S.cw, HEADER_H))
  local y, h = 2, BTN_H
  local x = 2
  -- mode buttons (Aseprite button set)
  for _, md in ipairs({ { "object", "Object" }, { "edit", "Edit" }, { "paint", "Paint" }, { "uvedit", "UV" } }) do
    local mode = md[1]
    local w = textW(gc, md[2]) + 12
    x = button(gc, x, y, w, h, { label = md[2], style = "set", active = S.mode == mode, tip = TIPS[mode],
      action = function() setMode(mode) end })
  end
  x = x + 6
  if S.mode == "edit" then
    for _, sm in ipairs({ { "vert", "vert", "vert" }, { "edge", "edge", "edgeMode" }, { "face", "face", "faceMode" } }) do
      local mode = sm[1]
      x = button(gc, x, y, 19, h, { icon = sm[2], style = "set", active = S.sel.mode == mode, tip = TIPS[sm[3]],
        action = function() setSelMode(mode) end })
    end
    x = x + 6
  end

  local menus
  if S.mode == "edit" then menus = { "View", "Select", "Add", "Mesh", "UV" }
  elseif S.mode == "object" then menus = { "View", "Select", "Add", "Object", "Animate" }
  elseif S.mode == "uvedit" then menus = { "UVs" }
  else menus = { "View", "Brush" } end
  for _, name in ipairs(menus) do
    local mx = x
    local w = textW(gc, name) + 10
    local open = S.menu and S.menu.name == name:lower()
    local hot = open or isHover(x, 0, w, HEADER_H)
    if hot then
      gc.color = open and T.menuHlFace or T.menuHotFace
      gc:fillRect(Rectangle(x, 1, w, HEADER_H - 2))
    end
    gc.color = open and T.menuHlText or (hot and T.menuHotText or T.menuText)
    gc:fillText(name, x + 5, (HEADER_H - textH(gc)) // 2)
    hit(x, 0, w, HEADER_H, function() openMenu(name:lower(), mx, HEADER_H) end, { tip = TIPS.menus })
    x = x + w
  end

  -- right side, from the right edge leftwards
  local rx = S.cw - 2
  local function rbutton(w, o)
    rx = rx - w
    button(gc, rx, y, w, h, o)
  end
  rbutton(20, { icon = "close", tip = TIPS.close, action = function() Panel.close() end })
  rx = rx - 2
  rbutton(20, { icon = "burger", tip = TIPS.main, active = S.menu and S.menu.name == "main",
    action = function() openMenu("main", S.cw - 230, HEADER_H) end })
  rx = rx - 2
  rbutton(textW(gc, "Split") + 12, { label = "Split", active = (prefs.split or 0) > 0, tip = TIPS.split, action = toggleSplit })
  rx = rx - 6
  rbutton(textW(gc, "Shade") + 12, { label = "Shade", style = "set", active = S.shading, tip = TIPS.shade,
    action = function() S.shading = not S.shading; sceneChanged() end })
  rbutton(textW(gc, "X-Ray") + 12, { label = "X-Ray", style = "set", active = S.xray, tip = TIPS.xray,
    action = function() S.xray = not S.xray; sceneChanged() end })

  if S.mode == "paint" then
    rx = rx - 8
    rbutton(16, { label = "+", tip = TIPS.brushPlus, action = function() X.setBrushSize(S.brush + 1) end })
    local label = "Size " .. S.brush
    local w = textW(gc, label) + 10
    rx = rx - w
    gc.color = T.btnText
    gc:fillText(label, rx + 5, y + (h - textH(gc)) // 2)
    rbutton(16, { label = "-", tip = TIPS.brushMinus, action = function() X.setBrushSize(S.brush - 1) end })
    rx = rx - 22
    local fg = app.fgColor
    part(gc, "sunken_normal", rx, y, 20, h, T.border)
    gc.color = Color { r = fg.red, g = fg.green, b = fg.blue }
    gc:fillRect(Rectangle(rx + 3, y + 3, 14, h - 6))
    hit(rx, y, 20, h, function() end, { tip = TIPS.fg })
  end
end

local function statusHint()
  if S.modal then
    if S.modal.kind == "inset" then return "Type a number or move the mouse | click OK | RMB/Esc cancel | Ctrl no snap" end
    return "X/Y/Z axis (twice = normal) | Shift+X/Y/Z plane | type a number | " .. (S.modal.kind == "grab" and "V to a vertex | " or "")
      .. "click OK | RMB/Esc cancel | Ctrl no snap"
  end
  if S.slide and S.slide.rig then return "Move the mouse or type pixels | click places | RMB/Esc cancel | Ctrl = free" end
  if S.slide then return (S.modalInfo or "Slide") .. "   move the mouse | click places | Esc = middle | Ctrl = free" end
  if S.hoverTip then
    local t = S.hoverTip
    return t[1] .. (t[2] and ("  (" .. t[2] .. ")") or "")
  end
  if S.mode == "object" then
    return "Click select | Shift+A add | G R S | Shift+D duplicate | Tab edit | MMB/RMB orbit"
  elseif S.mode == "edit" then
    return "1 2 3 vert/edge/face | Alt+click loop | G R S E | Ctrl+E edges | Tab object | MMB/RMB orbit"
  end
  if S.mode == "uvedit" then
    return S.modalInfo or "Click / Shift+click faces | drag moves | drag a white corner to reshape | R rotate | X Y flip | = - scale | L linked | A all | wheel zoom"
  end
  return "LMB paint | Alt+LMB pick | [ ] size | Shift+click line | Shift+X mirror | MMB/RMB orbit"
end

local function drawStatus(gc)
  local y = S.ch - STATUS_H
  gc.color = T.statusFace
  gc:fillRect(Rectangle(0, y, S.cw, STATUS_H))
  local ty = y + (STATUS_H - textH(gc)) // 2
  gc.color = T.statusText
  gc:fillText(statusHint(), 6, ty)
  local right = ""
  if S.mesh then
    local o = activeObj()
    right = (o and (o.name .. " | ") or "") .. "Objects " .. #S.mesh.objects .. " | Verts " .. #S.mesh.verts .. " | Faces " .. #S.mesh.faces
    if S.tex then right = right .. " | " .. S.tex.w .. "x" .. S.tex.h end
  end
  local rw = textW(gc, right)
  if S.msg then
    local w = textW(gc, S.msg) + 10
    local mx = S.cw - rw - w - 16
    part(gc, "sunken_normal", mx, y + 1, w, STATUS_H - 2, T.face)
    gc.color = S.msgError and T.error or T.text
    gc:fillText(S.msg, mx + 5, ty)
  end
  gc.color = T.statusText
  gc:fillText(right, S.cw - rw - 8, ty)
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
    hit(floor(it.x - r), floor(it.y - r), r * 2, r * 2, function() setView(gg.yaw, gg.pitch) end,
      { tip = TIPS.gizmo, id = "gizmo" })
  end
  -- two small buttons under the ball: persp/ortho and frame
  local by = cy + GIZMO_R + 4
  button(gc, cx - 21, by, 20, 16, { label = S.cam.ortho and "O" or "P", tip = TIPS.persp,
    action = function() S.cam.ortho = not S.cam.ortho; sceneChanged() end })
  button(gc, cx + 1, by, 20, 16, { label = "F", tip = TIPS.frame, action = function() frameModel(); sceneChanged() end })
end

-- object list (Blender's outliner), top right under the gizmo
local function outlinerRect()
  local vx, vy, vw, vh = viewport()
  local _, gy = gizmoCenter()
  local x = vx + vw - OUT_W - 6
  local y = gy + GIZMO_R + 26
  local rows = S.mesh and #S.mesh.objects or 0
  local maxRows = max(1, floor((vy + vh - y - 24) / ROW_H))
  local shown = S.outlinerOpen and min(rows, maxRows) or 0
  return x, y, OUT_W, shown * ROW_H, maxRows
end

-- the object list looks like rows of Aseprite's timeline (each object is a layer)
local function drawOutliner(gc)
  if not S.mesh or not S.outlinerOpen or #S.mesh.objects == 0 then return end
  local x, y, w, h, maxRows = outlinerRect()
  local objs = S.mesh.objects
  local hid = hiddenSet()
  S.outScroll = max(0, min(S.outScroll or 0, #objs - maxRows))
  local first = S.outScroll + 1
  gc.color = T.border
  gc:fillRect(Rectangle(x - 1, y - 1, w + 2, h + 2))
  local ry = y
  for oi = first, min(#objs, first + maxRows - 1) do
    local o = objs[oi]
    local active = oi == S.active
    local selected = S.objSel[oi] or active
    local hov = isHover(x, ry, w, ROW_H)
    local pid = selected and "timeline_active" or (hov and "timeline_hover" or "timeline_normal")
    part(gc, pid, x, ry, w, ROW_H, selected and T.tlActive or (hov and T.tlHover or T.tlFace))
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
    local name = o.name
    while #name > 3 and textW(gc, name) > w - 24 do name = name:sub(1, -2) end
    if name ~= o.name then name = name .. ".." end
    gc:fillText(name, x + 18, ry + (ROW_H - textH(gc)) // 2)
    hit(x + 16, ry, w - 16, ROW_H, function()
      if S.mode ~= "object" then setMode("object") end
      local shift = S.lastShift
      if not shift then S.objSel = {} end
      if shift and S.objSel[oiC] and S.active == oiC then S.objSel[oiC] = nil
      else S.objSel[oiC] = true; S.active = oiC end
      sceneChanged()
    end, { tip = TIPS.outliner, dbl = function() opRename(oiC) end })
    ry = ry + ROW_H
  end
end

local function drawMenu(gc)
  local m = S.menu
  if not m then return end
  local w = 120
  for _, it in ipairs(m.items) do
    if it ~= "-" then w = max(w, textW(gc, it.text) + textW(gc, it.key or "") + 44) end
  end
  local rowH = 16
  local h = 0
  for _, it in ipairs(m.items) do h = h + (it == "-" and 7 or rowH) end
  local x = min(m.x, S.cw - w - 2)
  local y = max(0, min(m.y, S.ch - h - 8))   -- a long menu moves up
  m.rect = { x = x, y = y, w = w, h = h + 6 }
  part(gc, "menu", x, y, w, h + 6, T.menuFace)
  local yy = y + 3
  local th = textH(gc)
  local hov = S.mouse
  for _, it in ipairs(m.items) do
    if it == "-" then
      gc.color = T.disabled
      gc:fillRect(Rectangle(x + 4, yy + 3, w - 8, 1))
      yy = yy + 7
    else
      local hot = hov and hov.x >= x and hov.x < x + w and hov.y >= yy and hov.y < yy + rowH
      if hot then
        gc.color = T.menuHotFace
        gc:fillRect(Rectangle(x + 3, yy, w - 6, rowH))
      end
      local tc = hot and T.menuHotText or T.menuText
      if it.check and it.check() then drawIcon(gc, "check", x + 6, yy + (rowH - 6) // 2, tc) end
      gc.color = tc
      gc:fillText(it.text, x + 18, yy + (rowH - th) // 2)
      if it.key then
        gc.color = T.disabled
        gc:fillText(it.key, x + w - textW(gc, it.key) - 8, yy + (rowH - th) // 2)
      end
      it._y = yy
      it._h = rowH
      yy = yy + rowH
    end
  end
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

local function drawTooltip(gc)
  if not (S.tipShow and S.tipFor and S.mouse) or S.menu or S.modal or S.drag then return end
  local t = S.tipFor
  local th = textH(gc)
  local lineH = th + 3
  local maxW = 230
  local title = t[1] .. (t[2] and ("   " .. t[2]) or "")
  local lines = t[3] and wrapText(gc, t[3], maxW) or {}
  local w = textW(gc, title)
  for _, l in ipairs(lines) do w = max(w, textW(gc, l)) end
  w = w + 14
  local h = 10 + lineH * (1 + #lines) + (#lines > 0 and 3 or 0)
  local x = S.mouse.x + 12
  local y = S.mouse.y + 18
  if x + w > S.cw - 2 then x = S.cw - w - 2 end
  if y + h > S.ch - 2 then y = S.mouse.y - h - 6 end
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

-- semi-transparent cells over the texels the brush would touch
local function drawBrushPreview(gc, vx, vy)
  local h = S.hover
  if not (S.mode == "paint" and h and h.tx and not S.menu) then return end
  local B, tex, ps = S.B, S.tex, S.ps
  local fb = B.fbox[h.face]
  if not fb or not tex then return end
  local r0 = floor((S.brush - 1) / 2)
  local tx0, ty0 = h.tx - r0, h.ty - r0
  local tx1, ty1 = tx0 + S.brush - 1, ty0 + S.brush - 1
  local face, texel, W, tw = B.face, B.texel, B.w, tex.w
  local preview = S.paintTool == "erase" and Color { r = 255, g = 255, b = 255, a = 110 }
    or Color { r = app.fgColor.red, g = app.fgColor.green, b = app.fgColor.blue, a = 170 }
  gc.color = preview
  for y = fb[2], fb[4] do
    local row = y * W
    local runStart = nil
    for x = fb[1], fb[3] + 1 do
      local inside = false
      if x <= fb[3] then
        local i = row + x + 1
        if face[i] == h.face then
          local ti = texel[i]
          if ti >= 0 then
            local tx, ty = ti % tw, ti // tw
            inside = tx >= tx0 and tx <= tx1 and ty >= ty0 and ty <= ty1
          end
        end
      end
      if inside and not runStart then runStart = x
      elseif not inside and runStart then
        gc:fillRect(Rectangle(vx + runStart * ps, vy + y * ps, (x - runStart) * ps, ps))
        runStart = nil
      end
    end
  end
end

local function strokeSegs(gc, segs, color, width, ox, oy)
  if not segs or #segs == 0 then return end
  gc.color = color
  gc.strokeWidth = width or 1
  gc:beginPath()
  for _, s in ipairs(segs) do
    gc:moveTo(ox + s[1], oy + s[2])
    gc:lineTo(ox + s[3], oy + s[4])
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
  if S.mirror and S.mode ~= "object" then strokeSegs(gc, O.mirrorLine, T.axisX, 2, vx, vy) end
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
  local z = max(1, floor(min((vw - 40) / W, (vh - 40) / H)))
  S.uvView = { zoom = z, ox = floor((vw - W * z) / 2), oy = floor((vh - H * z) / 2) }
end

function X.uvToScreen(u, v)
  local vw = S.uvView
  return vw.ox + u * vw.zoom, vw.oy + v * vw.zoom   -- viewport-local
end

function X.uvFromScreen(lx, ly)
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
  elseif kind == "rot" then  -- 90 degrees clockwise
    return { fwd = function(u, v) return R.x + (R.h - (v - R.y)), R.y + (u - R.x) end,
             inv = function(x, y) return R.x + (y - R.y), R.y + R.h - 1 - (x - R.x) end,
             rect = { x = R.x, y = R.y, w = R.h, h = R.w } }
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
  local labels = { move = "Move UVs", rot = "Rotate UVs", flipx = "Flip UVs", flipy = "Flip UVs", scale = "Scale UVs" }
  commitMesh(labels[kind], function()
    local map = X.layerMap()
    for oi in pairs(objs) do
      local layer = map[S.mesh.objects[oi].uid]
      if layer then
        local rects = srcRects[oi]
        local function inside(x, y)
          for _, r in ipairs(rects) do
            if x >= r.x and y >= r.y and x < r.x + r.w and y < r.y + r.h then return true end
          end
          return false
        end
        -- destination area = transformed rects
        local dst = {}
        for fi in pairs(sel) do
          local f = S.mesh.faces[fi]
          if f.o == oi then for _, r in ipairs(M.faceCover(f)) do dst[#dst+1] = r end end
        end
        for _, fr in ipairs(S.sprite.frames) do
          local src = X.celImage(layer, fr)
          local out = Image(src)
          for _, r in ipairs(rects) do X.fillRect(out, r, 0) end
          for _, r in ipairs(dst) do
            for y = r.y, r.y + r.h - 1 do
              for x = r.x, r.x + r.w - 1 do
                local sx, sy = xf.inv(x, y)
                sx, sy = floor(sx), floor(sy)
                if inside(sx, sy) then out:drawPixel(x, y, src:getPixel(sx, sy)) end
              end
            end
          end
          X.setCelImage(layer, fr, out)
        end
      end
    end
  end)
  app.refresh()
end

-- re-projects the selected faces pixel-perfectly where they are (fixes
-- stretched or off-grid UVs, e.g. from imported models)
function X.uvReset()
  local sel = S.uvSel or {}
  if next(sel) == nil then say("Select faces first"); return end
  for fi in pairs(sel) do
    local f = S.mesh.faces[fi]
    local r = M.uvRect(f)
    local pts = M.projectFace(S.mesh, f)
    f.uv = {}
    for k, p in ipairs(pts) do f.uv[k] = { p[1] + r.x, p[2] + r.y } end
  end
  commitMesh("Reset UVs")
  say("Faces re-projected pixel-perfect (1 texel = 1 unit) at the same spot")
end

function X.uvSnap()
  local sel = S.uvSel or {}
  if next(sel) == nil then say("Select faces first"); return end
  for fi in pairs(sel) do
    for _, uv in ipairs(S.mesh.faces[fi].uv) do uv[1] = floor(uv[1] + 0.5); uv[2] = floor(uv[2] + 0.5) end
  end
  commitMesh("Snap UVs to pixels")
end

function X.uvDraw(gc, vx, vy, vw, vh)
  if not S.uvView then X.uvFit() end
  if S.sceneDirty or not S.uvImg then
    if S.texDirty then refreshTexture() end
    local img = Image(S.sprite.width, S.sprite.height, ColorMode.RGB)
    local fr = (app.frame and app.frame.sprite == S.sprite) and app.frame.frameNumber or 1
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
  if d.kind == "uvpan" then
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
    if not any then for _, fi in ipairs(X.uvFaces()) do all[fi] = true end end
    S.uvSel = all
  elseif k == "l" then
    local hov = X.uvFaceAt(S.mouse.lx, S.mouse.ly)
    local start = hov or next(S.uvSel or {})
    if start then
      S.uvSel = S.uvSel or {}
      for fi in pairs(X.uvLinked(start)) do S.uvSel[fi] = true end
    end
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
    for oi, o in ipairs(mesh.objects) do if data.objs[tostring(o.uid)] and not o.hidden then anim[oi] = true end end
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

-- "Frame 3 / 8  key" in the top left of the 3D view (Object Mode)
function X.drawFrameInfo(gc, vx, vy)
  if not S.sprite or S.mode == "uvedit" then return end
  local n = #S.sprite.frames
  local data = X.animData(true)
  local has = next(data.objs) ~= nil
  if n < 2 and not has then return end
  local fr = X.curFrame()
  local txt = "Frame " .. fr .. " / " .. n
  local keyed = false
  if S.mode == "object" then
    for _, oi in ipairs(X.selectedObjects()) do
      for _, k in ipairs(data.objs[tostring(S.mesh.objects[oi].uid)] or {}) do
        if k.f == fr then keyed = true end
      end
    end
    if keyed then txt = txt .. "   KEY" end
    if S.autoKey then txt = txt .. "   auto-key" end
  elseif has then
    txt = txt .. "   (animation shows in Object Mode)"
  end
  local w = textW(gc, txt) + 10
  gc.color = Color { r = 0, g = 0, b = 0, a = 110 }
  gc:fillRect(Rectangle(vx + 6, vy + 4, w, textH(gc) + 6))
  gc.color = keyed and Color { r = 255, g = 200, b = 60 } or Color { r = 235, g = 235, b = 235 }
  gc:fillText(txt, vx + 11, vy + 7)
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
  if a.rev ~= S.rev then S.adjust = nil; return end
  local specs = a.specs or M.PRIM_PARAMS[a.kind] or {}
  local w = 150
  local h = 20 + #specs * ADJ_ROW + 4
  local x = vx + 6
  local y = S.ch - STATUS_H - h - 6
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
  pcall(X.pushActiveLayer)
  local gc = ev.context
  gc.antialias = false
  S.cw, S.ch = gc.width, gc.height
  S.hits = {}

  local vx, vy, vw, vh = viewport()
  if S.sprite and S.mesh and S.mode == "uvedit" then
    X.uvDraw(gc, vx, vy, vw, vh)
    drawOutliner(gc)
  elseif S.sprite and S.mesh then
    updateDisplay()
    gc:drawImage(S.display, vx, vy)
    drawOverlay(gc, vx, vy)
    X.drawModal(gc, vx, vy)
    X.drawAdjust(gc, vx, vy)
    X.drawFrameInfo(gc, vx, vy)
    drawBrushPreview(gc, vx, vy)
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
    gc.color = T.face
    gc:fillText("No 3D model in this tab.", vx + 16, vy + 16)
    gc:fillText("Menu (top right) > New 3D Model...,  Use This Sprite as Model  or  Import OBJ...", vx + 16, vy + 32)
  end
  drawShelf(gc)
  drawHeader(gc)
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

local function lowresOn()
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

local function onMouseDown(ev)
  setMouse(ev)
  hideTip()
  local x, y = ev.x, ev.y

  -- open menu: click item or close
  if S.menu then
    local m = S.menu
    local r = m.rect
    if r and x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h then
      for _, it in ipairs(m.items) do
        if it ~= "-" and it._y and y >= it._y and y < it._y + (it._h or 16) then
          if not it.keep then S.menu = nil end
          it.action()
          if it.keep and S and S.menu then S.menu.items = menuItems(S.menu.name) end
          break
        end
      end
    else
      S.menu = nil
    end
    if S then sceneChanged() end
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

  if not inViewport(x, y) or not S.mesh then return end
  if S.mode == "uvedit" then X.uvDown(ev); return end
  local orbitBtn = ev.button == MouseButton.RIGHT or ev.button == MouseButton.MIDDLE
    or (ev.button == MouseButton.LEFT and ev.spaceKey)
  if orbitBtn then
    S.drag = { kind = ev.shiftKey and "pan" or "orbit", x = x, y = y }
    return
  end
  if ev.button ~= MouseButton.LEFT then return end

  local lx, ly = S.mouse.lx, S.mouse.ly
  if S.loopCut then X.doLoopCut(lx, ly); requestPaint(); return end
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
      X.updateShape(lx, ly)
      S.drag = { kind = "paint" }
      requestPaint()
      return
    end
    beginStroke()
    -- Shift+click: straight line from the last painted point
    if ev.shiftKey and S.lastPaint then
      paintLine(S.lastPaint[1], S.lastPaint[2], lx, ly)
    else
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

  if d and d.kind == "gizmo" then
    if abs(ev.x - d.sx) + abs(ev.y - d.sy) > 3 then d.kind = "orbit" end
  end
  if d and d.kind == "orbit" then
    lowresOn()
    S.cam.yaw = S.cam.yaw - (ev.x - d.x) * 0.01
    S.cam.pitch = max(-1.55, min(1.55, S.cam.pitch + (ev.y - d.y) * 0.01))
    d.x, d.y = ev.x, ev.y
    sceneChanged()
  elseif d and d.kind == "pan" then
    lowresOn()
    local V = S.V or R.setup(S.cam, S.B.w, S.B.h)
    local upp = R.unitsPerPixel(V, S.cam.dist) / S.ps
    local dx, dy = (ev.x - d.x) * upp, (ev.y - d.y) * upp
    local t = S.cam.target
    S.cam.target = { t[1] - V.r[1]*dx + V.u[1]*dy, t[2] - V.r[2]*dx + V.u[2]*dy, t[3] - V.r[3]*dx + V.u[3]*dy }
    d.x, d.y = ev.x, ev.y
    sceneChanged()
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
      X.updateShape(lx, ly)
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
  local d = S.drag
  S.drag = nil
  if S.modal and S.modal.drag then confirmModal() return end
  if d and d.kind:match("^uv") then S.drag = d; X.uvUp(ev); return end
  if not d then return end
  if d.kind == "gizmo" then d.action()
  elseif d.kind == "press" then clickSelect(d.x0, d.y0, d.shift)
  elseif d.kind == "box" then boxSelect(d)
  elseif d.kind == "paint" then
    if S.stroke and not S.stroke.shape then S.lastPaint = { S.stroke.lastX, S.stroke.lastY } end
    endStroke()
  elseif d.kind == "resize" then S.sceneDirty = true
  elseif d.kind == "orbit" or d.kind == "pan" then
    if S.lowres then S.lowres = false; S.sceneDirty = true end
  end
  requestPaint()
end

local function onDblClick(ev)
  setMouse(ev)
  local h = hitAt(ev.x, ev.y)
  if h and h.dbl then h.dbl() end
end

local function onWheel(ev)
  setMouse(ev)
  if S.menu then return end
  local dy = ev.deltaY or 0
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
  if S.mode == "uvedit" and S.uvView then X.uvWheel(dy); return end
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
    if ev.shiftKey then
      local V = S.V
      local upp = V and R.unitsPerPixel(V, S.cam.dist) or 0.1
      local right = { math.cos(S.cam.yaw), 0, -math.sin(S.cam.yaw) }
      S.cam.target = V3.add(S.cam.target, V3.add(V3.scale(right, dx * upp * 2), { 0, -dy * upp * 2, 0 }))
    else
      S.cam.yaw = S.cam.yaw - dx * 0.03
      S.cam.pitch = max(-1.55, min(1.55, S.cam.pitch - dy * 0.03))
    end
    sceneChanged()
    lowresOffLater()
    return
  end
  if (ev.ctrlKey or ev.metaKey) and (S.mode == "paint" or not prefs.trackpad) then
    X.setBrushSize(S.brush + (dy > 0 and -1 or 1))
    requestPaint()
  else
    lowresOn()
    S.cam.dist = max(2, min(2000, S.cam.dist * (dy > 0 and 1.12 or 1 / 1.12)))
    sceneChanged()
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
  if code ~= "" and code ~= "Unidentified" then return code:lower() end
  return (ev.key or ""):lower()
end

local function onKeyDown(ev)
  local k = keyName(ev)
  local ctrl = ev.ctrlKey or ev.metaKey
  local alt = ev.altKey
  local shift = ev.shiftKey
  local handled = true
  hideTip()

  if S.slide and (k == "escape" or k == "enter" or k == "numpadenter") then
    X.slideEnd(k ~= "escape")
  elseif S.slide then
    -- other keys must not start something else on top of the slide
    if ctrl and k == "z" then X.slideEnd(false)
    elseif S.slide.rig and X.typeNumber(S.slide, k, ev.key) then
      X.slideEdges(S.mouse and S.mouse.lx or S.slide.x0, S.mouse and S.mouse.ly or S.slide.y0, S.slide.ctrl)
    end
  elseif k == "escape" then
    if S.menu then S.menu = nil elseif S.modal then cancelModal()
    elseif S.loopCut then S.loopCut = nil; say("Cancelled") end
  elseif S.menu then
    handled = false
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
    else handled = false end
  elseif ctrl and k == "z" then if shift then redo() else undo() end
  elseif ctrl and k == "y" then redo()
  elseif k == "tab" then
    if ctrl then setMode(S.mode == "paint" and "object" or "paint")
    else setMode(S.mode == "edit" and "object" or "edit") end
  elseif k == "num1" then if ctrl then setView(180, 0) else setView(0, 0) end
  elseif k == "num3" then if ctrl then setView(-90, 0) else setView(90, 0) end
  elseif k == "num7" then if ctrl then setView(0, -89.9) else setView(0, 89.9) end
  elseif k == "num4" or k == "num6" then S.cam.yaw = S.cam.yaw + math.rad(k == "num4" and -15 or 15); sceneChanged()
  elseif k == "num8" or k == "num2" then
    S.cam.pitch = max(-1.55, min(1.55, S.cam.pitch + math.rad(k == "num8" and 15 or -15))); sceneChanged()
  elseif k == "num9" then S.cam.yaw = S.cam.yaw + math.pi; sceneChanged()
  elseif k == "num5" then S.cam.ortho = not S.cam.ortho; sceneChanged()
  elseif k == "home" then frameModel(); sceneChanged()
  elseif k == "numpaddecimal" then frameSelected()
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
    elseif k == "x" and shift then X.toggleMirror()
    elseif k == "bracketleft" then X.setBrushSize(S.brush - 1)
    elseif k == "bracketright" then X.setBrushSize(S.brush + 1)
    elseif k == "z" then S.xray = not S.xray; sceneChanged()
    else handled = false end
  else
    -- object and edit mode share most keys
    if k == "g" then startModal("grab", { label = "Move" })
    elseif k == "r" and ctrl and S.mode == "edit" then X.armLoopCut()
    elseif k == "r" then startModal("rotate", { label = "Rotate" })
    elseif k == "s" then startModal("scale", { label = "Scale" })
    elseif k == "w" then setTool("select")
    elseif k == "d" and (shift or ctrl) then opDuplicate()
    elseif k == "x" and shift then X.toggleMirror()
    elseif ctrl and S.mode == "edit" and (k == "equal" or k == "numpadadd" or ev.key == "+") then X.growSel()
    elseif ctrl and S.mode == "edit" and (k == "minus" or k == "numpadsubtract" or ev.key == "-") then X.growSel(true)
    elseif ctrl and S.mode == "edit" and (k == "x" or k == "delete" or k == "backspace") then X.opDissolve()
    elseif k == "minus" then X.setGrid(-1)
    elseif k == "equal" then X.setGrid(1)
    elseif k == "x" or k == "delete" or k == "backspace" then opDelete()
    elseif k == "a" and alt and S.mode == "object" then X.togglePlay()
    elseif k == "n" and alt and S.mode == "object" then X.newFrame()
    elseif k == "a" and shift then opAddPrimitive("cube")
    elseif k == "a" then selectAll()
    elseif k == "f12" then X.renderSprites()
    elseif k == "n" then opFlip()
    elseif k == "z" then S.xray = not S.xray; sceneChanged()
    elseif S.mode == "object" then
      if k == "i" and alt then X.deleteKey(false)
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
  if handled then pcall(function() ev:stopPropagation() end) end
  if S then requestPaint() end
end

-------------------------------------------------------------------------------
-- open / close
-------------------------------------------------------------------------------
local function cleanup(st)
  pcall(function() if st.siteListener then app.events:off(st.siteListener) end end)
  pcall(function() if st.resizeListener then app.window.events:off(st.resizeListener) end end)
  pcall(function() if st.sprite and st.spriteListener then st.sprite.events:off(st.spriteListener) end end)
  pcall(function() if st.timer then st.timer:stop() end end)
  pcall(function() if st.playTimer then st.playTimer:stop() end end)
  pcall(function() if st.tipTimer then st.tipTimer:stop() end end)
  pcall(function() if st.layerTimer then st.layerTimer:stop() end end)
end

function Panel.isOpen() return S ~= nil end

function Panel.close()
  if not S then return end
  local st = S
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
    shading = true, xray = false, grid = true, snap = true, paintWire = false,
    primSize = 16, gap = prefs.uvGap or 1, outlinerOpen = true, outScroll = 0, gridStep = 1, mirror = false,
    cam = R.newCamera(), sel = emptySel("vert"), objSel = {},
    sceneDirty = true, texDirty = true, cw = 640, ch = 480, hits = {},
  }
  local dlg = Dialog {
    title = "Pixel 3D",
    notitlebar = true,
    onclose = function()
      if S then local st = S; S = nil; cleanup(st) end
    end,
  }
  S.dlg = dlg
  dlg:canvas {
    id = "view", width = 320, height = 240, hexpand = true, vexpand = true, autoscaling = true,
    onpaint = safe(onPaint),
    onmousedown = safe(onMouseDown),
    onmousemove = safe(onMouseMove),
    onmouseup = safe(onMouseUp),
    ondblclick = safe(onDblClick),
    onwheel = safe(onWheel),
    ontouchmagnify = safe(function(ev)
      if not S or not S.mesh or S.mode == "uvedit" then return end
      lowresOn()
      S.cam.dist = max(2, min(2000, S.cam.dist / (1 + (ev.magnification or 0))))
      sceneChanged()
      lowresOffLater()
    end),
    onkeydown = safe(onKeyDown),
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
      -- a newer build in the extension folder: reload while open
      S.updTick = (S.updTick or 0) + 1
      if S.updTick % 4 == 0 and Panel._host and Panel._host.checkUpdate and not S.modal and not S.stroke and not S.drag then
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
  dlg:show { wait = false, bounds = panelBounds() }
  attachSprite(app.sprite, true)
end

function Panel.init(meshLib, renderLib, plugin, host)
  M, R = meshLib, renderLib
  V3 = M.vec
  if plugin then prefs = plugin.preferences end
  Panel._host = host
end

-- for tests
Panel._state = function() return S end
Panel._t = function() return { onPaint = onPaint, down = onMouseDown, move = onMouseMove, up = onMouseUp,
  key = onKeyDown, wheel = onWheel, dbl = onDblClick, extrude = opExtrude, unwrap = opUnwrap, setMode = setMode,
  setSelMode = setSelMode, confirm = confirmModal, add = opAddPrimitive, snapshot = snapshot,
  buildModel = buildModel, attach = attachSprite, loop = loopSelect, separate = opSeparate,
  join = opJoin, export = exportOBJ, duplicate = opDuplicate, delete = opDelete, hide = opHide, openMenu = openMenu,
  layerMap = X.layerMap, fillEmpty = X.opFillEmpty, armLoopCut = X.armLoopCut, doLoopCut = X.doLoopCut,
  turntable = X.renderTurntable, X = X, renderSprites = X.renderSprites, bake = X.bakeSprites, scene = X.sceneDialog, adjust = function(k, d) X.adjustShape(k, d) end, separateLoose = opSeparateLoose,
  pullLayers = X.pullLayers, siteChange = onSiteChange, pickEdge = pickEdge } end

return Panel
