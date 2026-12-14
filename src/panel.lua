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
local OUT_W, ROW_H = 150, 16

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
  T.axisX = Color { r = 235, g = 80, b = 95, a = 210 }
  T.axisZ = Color { r = 80, g = 135, b = 245, a = 210 }
  T.x = Color { r = 230, g = 70, b = 90 }
  T.y = Color { r = 130, g = 200, b = 40 }
  T.z = Color { r = 70, g = 140, b = 240 }
  T.error = Color { r = 200, g = 30, b = 30 }
  local e = T.editorFace
  R.BG = R.rgba(e.red, e.green, e.blue)
end

-- draw a theme frame (button, tool button, tooltip...), flat color if unavailable
local function part(gc, id, x, y, w, h, fallback)
  local ok = not Panel._flat and pcall(function() gc:drawThemeRect(id, Rectangle(x, y, w, h)) end)
  if not ok then
    gc.color = fallback or T.face
    gc:fillRect(Rectangle(x, y, w, h))
  end
end

-- pixel-art icons ('#' = pixel), drawn in the text color like Aseprite's own
local ICONS = {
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
    "....#####....",
    "..##.....#...",
    ".#........#..",
    ".#.......###.",
    "#.......#####",
    "#............",
    "#............",
    "#............",
    "#...........#",
    ".#.........#.",
    ".#.........#.",
    "..##.....##..",
    "....#####....",
  },
  scale = {
    ".......######",
    "............#",
    ".........##.#",
    "........##..#",
    ".......##...#",
    "......##.....",
    "#######......",
    "#.....#......",
    "#.....#......",
    "#.....#......",
    "#.....#......",
    "#.....#......",
    "#######......",
  },
  extrude = {
    "......#......",
    ".....###.....",
    "....#####....",
    "......#......",
    "......#......",
    "......#......",
    ".###########.",
    ".#.........#.",
    ".#.#.#.#.#.#.",
    ".#..#.#.#..#.",
    ".#.#.#.#.#.#.",
    ".###########.",
    ".............",
  },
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

local function hiddenSet()
  local h = {}
  if S.mesh then for i, o in ipairs(S.mesh.objects) do if o.hidden then h[i] = true end end end
  return h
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

local function commitMesh(label, extra)
  if app.sprite ~= S.sprite then error("switch to the model's tab first") end
  S.busy = true
  local ok, err = pcall(app.transaction, label, function()
    local p = S.sprite.properties(KEY)
    S.rev = (p.rev or 0) + 1
    p.mesh = M.serialize(S.mesh)
    p.rev = S.rev
    if extra then extra() end
  end)
  S.busy = false
  if not ok then error(err) end
  S.texDirty = true
  sceneChanged()
end

local function refreshTexture()
  local spr = S.sprite
  local frame = app.frame
  if not frame or frame.sprite ~= spr then frame = spr.frames[1] end
  local img = Image(spr.width, spr.height, ColorMode.RGB)
  img:drawSprite(spr, frame.frameNumber)
  local pix, n = {}, 0
  for it in img:pixels() do n = n + 1; pix[n] = it() end
  S.tex = { w = spr.width, h = spr.height, pix = pix }
  S.texDirty = false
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
  if not S or S.busy or not S.sprite then return end
  local p = S.sprite.properties(KEY)
  if p.mesh == nil then
    S.mesh = M.new(); S.rev = 0
  elseif (p.rev or 0) ~= S.rev then
    loadMesh()
    S.modal = nil
  end
  S.texDirty = true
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

local function attachSprite(spr, force)
  if S.sprite == spr and not force then return end
  detachSprite()
  S.sel = emptySel(S.sel and S.sel.mode)
  S.objSel, S.active = {}, nil
  if isModel(spr) then
    S.sprite = spr
    loadMesh()
    if S.mesh.objects[1] then S.active = 1 end
    S.texDirty = true
    S.spriteListener = spr.events:on("change", safe(onSpriteChange))
    frameModel()
  end
  sceneChanged()
end

local function onSiteChange()
  if not S then return end
  if app.sprite ~= S.sprite then attachSprite(app.sprite)
  elseif S.sprite then S.texDirty = true; sceneChanged() end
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

local function renderState(opts)
  opts = opts or {}
  return {
    mesh = S.mesh, tex = S.tex, sel = S.sel, MeshLib = M,
    selVerts = M.selectedVerts(S.mesh, S.sel),
    editing = S.mode == "edit" and not opts.clean and S.active ~= nil,
    active = S.active, hidden = hiddenSet(),
    shading = S.shading, xray = S.xray,
    showGrid = S.grid and not opts.clean,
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
  local B, tex = S.B, S.tex
  if not B or not tex then return end
  local ps, disp, img = S.ps, S.display, S.img
  local color, texel, face, fshade, fsel = B.color, B.texel, B.face, B.fshade, B.fsel
  local W = B.w
  for fi in pairs(faces) do
    local fb = B.fbox[fi]
    if fb then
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

local function targetLayer()
  local layer = app.layer
  if not layer or layer.sprite ~= S.sprite then error("select a layer of the model") end
  if not layer.isImage then error("select an image layer to paint on") end
  if not layer.isEditable then error("the active layer is locked") end
  if not layer.isVisible then error("the active layer is hidden") end
  return layer
end

local function beginStroke()
  if app.sprite ~= S.sprite then error("switch to the model's tab first") end
  if S.sprite.colorMode ~= ColorMode.RGB then error("painting needs an RGB sprite") end
  local layer = targetLayer()
  local frame = app.frame or S.sprite.frames[1]
  local cel = layer:cel(frame)
  local img = Image(S.sprite.width, S.sprite.height, ColorMode.RGB)
  if cel then img:drawImage(cel.image, cel.position) end
  S.stroke = { layer = layer, frame = frame, img = img, changed = false }
end

local function strokePixel(x, y, value, rect, changed)
  if x < rect.x or y < rect.y or x >= rect.x + rect.w or y >= rect.y + rect.h then return end
  if x < 0 or y < 0 or x >= S.tex.w or y >= S.tex.h then return end
  S.stroke.img:drawPixel(x, y, value)
  local ti = y * S.tex.w + x
  S.tex.pix[ti + 1] = value
  changed[ti] = true
  S.stroke.changed = true
end

local function paintDab(hit, changed, faces)
  local f = S.mesh.faces[hit.face]
  if not f or not f.uv or not hit.tx then return end
  local rect = M.uvRect(f)
  local value = S.paintTool == "erase" and 0 or app.fgColor.rgbaPixel
  local r0 = floor((S.brush - 1) / 2)
  for dy = 0, S.brush - 1 do
    for dx = 0, S.brush - 1 do
      strokePixel(hit.tx - r0 + dx, hit.ty - r0 + dy, value, rect, changed)
    end
  end
  faces[hit.face] = true
end

-- every face that shares changed texels must be recolored too (mirrored UVs etc.)
local function paintLine(x0, y0, x1, y1)
  local steps = max(1, floor(max(abs(x1 - x0), abs(y1 - y0)) / max(1, S.ps)))
  local changed, faces = {}, {}
  for i = 0, steps do
    local t = i / steps
    local hit = pickAt(x0 + (x1 - x0) * t, y0 + (y1 - y0) * t)
    if hit then paintDab(hit, changed, faces) end
  end
  if next(changed) then
    for fi in pairs(S.B.fbox) do faces[fi] = true end
    recolorTexels(changed, faces)
  end
end

local function endStroke()
  local st = S.stroke
  S.stroke = nil
  if not st or not st.changed then return end
  S.busy = true
  local ok, err = pcall(app.transaction, "Paint 3D", function()
    local cel = st.layer:cel(st.frame)
    if cel then
      cel.image = st.img
      cel.position = Point(0, 0)
    else
      S.sprite:newCel(st.layer, st.frame, st.img, Point(0, 0))
    end
  end)
  S.busy = false
  if not ok then error(err) end
  S.texDirty = true
  app.refresh()
  sceneChanged()
end

local function fillAt(hit)
  local f = S.mesh.faces[hit.face]
  if not f or not f.uv or not hit.tx then return end
  beginStroke()
  local rect = M.uvRect(f)
  local img = S.stroke.img
  local target = img:getPixel(hit.tx, hit.ty)
  local value = app.fgColor.rgbaPixel
  if target == value then S.stroke = nil return end
  local changed = {}
  local stack, seen = { { hit.tx, hit.ty } }, {}
  while #stack > 0 do
    local p = table.remove(stack)
    local x, y = p[1], p[2]
    local k = y * 100000 + x
    if not seen[k] and x >= rect.x and y >= rect.y and x < rect.x + rect.w and y < rect.y + rect.h
      and x >= 0 and y >= 0 and x < img.width and y < img.height and img:getPixel(x, y) == target then
      seen[k] = true
      strokePixel(x, y, value, rect, changed)
      stack[#stack+1] = { x + 1, y }; stack[#stack+1] = { x - 1, y }
      stack[#stack+1] = { x, y + 1 }; stack[#stack+1] = { x, y - 1 }
    end
  end
  endStroke()
end

local function pickColor(hit)
  if not hit.tx then return end
  local p = S.tex.pix[hit.ty * S.tex.w + hit.tx + 1] or 0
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

-- Alt+click: edge loop (vertex / edge mode) or face loop (face mode)
local function loopSelect(lx, ly, shift)
  local key = pickEdge(lx, ly, 14)
  if not key then return end
  local sel = S.sel
  if not shift then sel.verts, sel.edges, sel.faces = {}, {}, {} end
  local filter = activeFilter()
  if sel.mode == "face" then
    local _, faces = M.edgeRing(S.mesh, key, filter)
    for fi in pairs(faces) do sel.faces[fi] = true end
  else
    local loop = M.edgeLoop(S.mesh, key, filter)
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

local function startModal(kind, opts)
  opts = opts or {}
  if not S.mesh then return false end
  local set = transformSet()
  if next(set) == nil then say(S.mode == "object" and "Select an object first" or "Select something first"); return false end
  local orig = {}
  for vi in pairs(set) do local v = S.mesh.verts[vi]; orig[vi] = { v[1], v[2], v[3] } end
  local center = M.center(S.mesh, set)
  local V = S.V or R.setup(S.cam, S.B.w, S.B.h)
  local csx, csy, cz = R.project(V, center)
  local ps = S.ps
  local mx, my = opts.mx or (S.mouse and S.mouse.lx) or 0, opts.my or (S.mouse and S.mouse.ly) or 0
  S.modal = {
    kind = kind, set = set, orig = orig, center = center,
    csx = (csx or S.B.w / 2) * ps, csy = (csy or S.B.h / 2) * ps, cz = cz or S.cam.dist,
    sx = mx, sy = my, -- all in viewport UI coordinates
    backup = opts.backup, label = opts.label or kind, drag = opts.drag,
    axis = opts.axis, axisName = opts.axisName,
  }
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

local function updateModal(lx, ly, ctrl)
  local m = S.modal
  if not m then return end
  local V = S.V
  local ps = S.ps
  local snap = S.snap ~= (ctrl == true)
  local mesh = S.mesh

  if m.kind == "grab" then
    local dx, dy = (lx - m.sx) / ps, (ly - m.sy) / ps   -- buffer pixels
    local move
    if m.axis then
      local p0x, p0y = R.project(V, m.center)
      local p1x, p1y = R.project(V, V3.add(m.center, m.axis))
      if not p0x or not p1x then return end
      local ax, ay = p1x - p0x, p1y - p0y
      local l2 = ax*ax + ay*ay
      local t = l2 > 1e-6 and (dx*ax + dy*ay) / l2 or 0
      if snap then t = floor(t + 0.5) end
      move = V3.scale(m.axis, t)
    else
      local upp = R.unitsPerPixel(V, m.cz)
      move = V3.add(V3.scale(V.r, dx * upp), V3.scale(V.u, -dy * upp))
      if snap then move = { floor(move[1]+0.5), floor(move[2]+0.5), floor(move[3]+0.5) } end
    end
    for vi, o in pairs(m.orig) do mesh.verts[vi] = V3.add(o, move) end
    m.info = string.format("D: %.1f  %.1f  %.1f", move[1], move[2], move[3])

  elseif m.kind == "rotate" then
    local ang = math.atan(ly - m.csy, lx - m.csx) - math.atan(m.sy - m.csy, m.sx - m.csx)
    local axis = m.axis or V.f
    if m.axis and V3.dot(axis, V.f) < 0 then ang = -ang end
    if snap then local st = math.rad(15); ang = floor(ang / st + 0.5) * st end
    for vi, o in pairs(m.orig) do mesh.verts[vi] = rotateAround(o, m.center, axis, ang) end
    m.info = string.format("Rotation: %d deg", floor(math.deg(ang) + 0.5))

  elseif m.kind == "scale" then
    local d0 = math.sqrt((m.sx - m.csx)^2 + (m.sy - m.csy)^2)
    local d1 = math.sqrt((lx - m.csx)^2 + (ly - m.csy)^2)
    local s = d0 > 2 and d1 / d0 or 1
    if snap then s = floor(s * 4 + 0.5) / 4 end
    for vi, o in pairs(m.orig) do
      local p = { o[1], o[2], o[3] }
      for k = 1, 3 do
        if not (m.axis and m.axis[k] == 0) then p[k] = m.center[k] + (o[k] - m.center[k]) * s end
      end
      mesh.verts[vi] = p
    end
    m.info = string.format("Scale: %.2f", s)
  end
  sceneChanged()
end

local function confirmModal()
  local m = S.modal
  if not m then return end
  S.modal = nil
  commitMesh(m.label)
  say(nil)
end

local function cancelModal()
  local m = S.modal
  if not m then return end
  S.modal = nil
  if m.backup then
    S.mesh = m.backup.mesh or m.backup
    if m.backup.objSel then S.objSel, S.active = m.backup.objSel, m.backup.active end
    sanitizeSel()
  else
    for vi, o in pairs(m.orig) do S.mesh.verts[vi] = o end
  end
  say("Cancelled")
  sceneChanged()
end

local function setModalAxis(name)
  local m = S.modal
  if not m then return end
  if m.axisName == name then m.axis, m.axisName = nil, nil
  else m.axis, m.axisName = AXES[name], name end
  if S.mouse then updateModal(S.mouse.lx, S.mouse.ly) end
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

local PRIM_NAMES = { cube = "Cube", plane = "Plane", cylinder = "Cylinder" }

-- Unwrap new faces. When they do not fit, the texture canvas grows (bottom /
-- right, existing pixels stay where they are) until they do.
-- Returns ok, info, newW, newH (newW/newH only when the canvas must grow).
local function fitUnwrap(mesh, spr, gap)
  local w, h = spr.width, spr.height
  local ok, info = M.unwrap(mesh, w, h, gap or 2, "smart")
  if ok or prefs.autoGrow == false then return ok, info end
  for _ = 1, 8 do
    if h <= w then h = h * 2 else w = w * 2 end
    if w > 2048 or h > 2048 then break end
    ok, info = M.unwrap(mesh, w, h, gap or 2, "smart")
    if ok then return ok, info, w, h end
  end
  return ok, info
end

local function growCanvas(spr, w, h)
  if w and h then spr:crop(Rectangle(0, 0, w, h)) end
end

local function fitMessage(ok, info, w, h)
  if not ok then return info.failed .. " faces did not fit the texture (max 2048 px)", true end
  if w then return "Texture grown to " .. w .. "x" .. h .. " so everything fits", false end
  return nil
end

local function opAddPrimitive(kind)
  if not needModel() then return end
  local mesh = S.mesh
  local oi
  if S.mode == "edit" and activeObj() then
    oi = S.active
  else
    oi = M.addObject(mesh, PRIM_NAMES[kind] or "Object")
  end
  local added = M.addPrimitive(mesh, kind, S.primSize, oi, newPlacement(S.primSize))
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
  local ok, info, nw, nh = fitUnwrap(mesh, S.sprite, S.gap)
  commitMesh("Add " .. kind, function() growCanvas(S.sprite, nw, nh) end)
  local m, err = fitMessage(ok, info, nw, nh)
  say(m or ("Added " .. (PRIM_NAMES[kind] or kind) .. (S.mode == "edit" and (" to " .. mesh.objects[oi].name) or "")), err)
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
    opts.backup, opts.axis, opts.axisName = backup, dir, "normal"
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
    local ids = M.duplicateObjects(S.mesh, S.objSel)
    S.objSel = {}
    for _, oi in ipairs(ids) do S.objSel[oi] = true end
    S.active = ids[#ids]
    startModal("grab", { backup = backup, label = "Duplicate" })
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
    local remap = M.deleteObjects(S.mesh, S.objSel)
    S.objSel = {}
    fixActiveAfterRemap(remap)
    commitMesh("Delete objects")
    return
  end
  local sel = S.sel
  if next(sel.verts) == nil and next(sel.faces) == nil and next(sel.edges) == nil then return end
  M.delete(S.mesh, sel)
  sel.verts, sel.edges, sel.faces = {}, {}, {}
  local remap = M.pruneObjects(S.mesh)
  fixActiveAfterRemap(remap)
  commitMesh("Delete")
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
  if M.makeFace(S.mesh, M.selectedVerts(S.mesh, S.sel), V.f, S.active) then
    local ok, info, nw, nh = fitUnwrap(S.mesh, S.sprite, S.gap)
    commitMesh("Make face", function() growCanvas(S.sprite, nw, nh) end)
    say(fitMessage(ok, info, nw, nh))
  else say("Select 3+ vertices (or 2 edges) to make a face") end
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
  local no = M.addObject(S.mesh, S.mesh.objects[S.active].name)
  M.separateFaces(S.mesh, faces, no)
  S.sel.verts, S.sel.edges, S.sel.faces = {}, {}, {}
  commitMesh("Separate")
  say("Separated into " .. S.mesh.objects[no].name)
end

local function opSeparateLoose()
  if not needActive() then return end
  local objs = S.mode == "object" and S.objSel or { [S.active] = true }
  local made = 0
  for oi in pairs(objs) do made = made + #M.separateLoose(S.mesh, oi) end
  if made == 0 then say("Nothing to separate: each object is one piece"); return end
  commitMesh("Separate loose parts")
  say(made .. " new objects")
end

local function opJoin()
  if not needActive() or S.mode ~= "object" then return end
  if count(S.objSel) < 2 then say("Select 2+ objects (the active one receives the rest)"); return end
  S.objSel[S.active] = true
  local target = M.joinObjects(S.mesh, S.objSel, S.active)
  S.active = target
  S.objSel = { [target] = true }
  commitMesh("Join")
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
  commitMesh(unhideAll and "Unhide all" or "Hide")
end

local function toggleHidden(oi)
  local o = S.mesh.objects[oi]
  if not o then return end
  o.hidden = not o.hidden
  if o.hidden then S.objSel[oi] = nil end
  commitMesh(o.hidden and "Hide" or "Unhide")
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

local function movePixels(moves)
  if #moves == 0 then return end
  for _, cel in ipairs(S.sprite.cels) do
    if cel.layer.isImage then
      local full = Image(S.sprite.width, S.sprite.height, cel.image.colorMode)
      full:drawImage(cel.image, cel.position)
      local out = Image(full)
      for _, mv in ipairs(moves) do
        for y = 0, mv.from.h - 1 do for x = 0, mv.from.w - 1 do out:drawPixel(mv.from.x + x, mv.from.y + y, 0) end end
      end
      for _, mv in ipairs(moves) do
        for y = 0, mv.from.h - 1 do for x = 0, mv.from.w - 1 do
          out:drawPixel(mv.to.x + x, mv.to.y + y, full:getPixel(mv.from.x + x, mv.from.y + y))
        end end
      end
      cel.image = out
      cel.position = Point(0, 0)
    end
  end
end

local function opUnwrap(mode)
  if not needModel() then return end
  if mode == "all" then
    local ok, info = M.unwrap(S.mesh, S.sprite.width, S.sprite.height, S.gap, "all")
    commitMesh("Repack UVs", function() movePixels(info.moves) end)
    say(ok and "UVs repacked" or (info.failed .. " faces did not fit the texture"), not ok)
  else
    local ok, info, nw, nh = fitUnwrap(S.mesh, S.sprite, S.gap)
    commitMesh("Unwrap", function() growCanvas(S.sprite, nw, nh) end)
    local m, err = fitMessage(ok, info, nw, nh)
    if m then say(m, err)
    else say(info.placed > 0 and ("Unwrapped " .. info.placed .. " new faces") or "Nothing new to unwrap") end
  end
end

local function setMode(mode)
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
  local d = Dialog { title = "Export OBJ" }
  d:file { id = "path", label = "File", save = true, filetypes = { "obj" }, filename = "model.obj" }
  d:number { id = "unit", label = "Pixels per unit", text = "16", decimals = 0 }
  d:button { id = "ok", text = "Export" }
  d:button { id = "cancel", text = "Cancel" }
  d:show()
  if not d.data.ok then return end
  local path = d.data.path
  if not path or path == "" then return end
  if not path:lower():match("%.obj$") then path = path .. ".obj" end
  local base = path:gsub("%.obj$", "")
  local name = app.fs.fileTitle(path)
  local obj = M.toOBJ(S.mesh, S.sprite.width, S.sprite.height, name, 1 / max(1, tonumber(d.data.unit) or 16))
  local f = assert(io.open(path, "w")); f:write(obj); f:close()
  f = assert(io.open(base .. ".mtl", "w")); f:write("newmtl texture\nKd 1 1 1\nmap_Kd " .. name .. ".png\n"); f:close()
  local tex = Image(S.sprite.width, S.sprite.height, ColorMode.RGB)
  tex:drawSprite(S.sprite, (app.frame and app.frame.sprite == S.sprite) and app.frame.frameNumber or 1)
  tex:saveAs(base .. ".png")
  say("Exported " .. name .. ".obj / .mtl / .png")
end

local function buildModel(spr, shape, size, fillColor)
  local mesh = M.new()
  if shape ~= "empty" then
    local oi = M.addObject(mesh, PRIM_NAMES[shape] or "Object")
    M.addPrimitive(mesh, shape, size, oi)
  end
  local ok = M.unwrap(mesh, spr.width, spr.height, 2, "smart")
  app.transaction("Create 3D model", function()
    if fillColor then
      local cel = spr.cels[1]
      if cel and cel.layer.isImage then
        local img = Image(spr.width, spr.height, ColorMode.RGB)
        img:clear(fillColor)
        cel.image = img
        cel.position = Point(0, 0)
      end
    end
    local p = spr.properties(KEY)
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
    pcall(function() spr.layers[1].name = "Texture" end)
    app.transaction("New 3D model", function()
      local p = spr.properties(KEY)
      p.mesh = M.serialize(M.new())
      p.rev = 1
    end)
  end
  if spr.colorMode ~= ColorMode.RGB then app.alert("The model's sprite must be RGB.") return end

  local mesh = M.deserialize(spr.properties(KEY).mesh)
  local s = max(0.001, tonumber(data.scale) or 16)
  local x = 0
  local _, mx = M.bounds(mesh)
  if mx then x = ceil(mx[1]) + 8 end
  local ids = M.addOBJ(mesh, parsed, { scale = s, texW = spr.width, texH = spr.height,
    useUV = data.uv, floor = data.floor, x = x })
  local tw, th = spr.width, spr.height  -- the imported UVs are relative to this
  local ok, info, nw, nh = fitUnwrap(mesh, spr, 2)
  app.transaction("Import OBJ", function()
    growCanvas(spr, nw, nh)
    if texImg then
      local img = Image(spr.width, spr.height, ColorMode.RGB)
      local t = Image(texImg)
      if t.width ~= tw or t.height ~= th then t:resize(tw, th) end
      img:drawImage(t, Point(0, 0))
      if newSprite then
        spr.cels[1].image = img
        spr.cels[1].position = Point(0, 0)
      else
        local layer = spr:newLayer()
        layer.name = "Imported texture"
        spr:newCel(layer, spr.frames[1], img, Point(0, 0))
      end
    end
    local p = spr.properties(KEY)
    p.mesh = M.serialize(mesh)
    p.rev = (p.rev or 0) + 1
  end)
  app.refresh()
  Panel.open()
  if S then
    attachSprite(spr, true)
    S.mode = "object"
    S.objSel = {}
    for _, oi in ipairs(ids) do S.objSel[oi] = true end
    S.active = ids[#ids]
    frameModel()
    local m, err = fitMessage(ok, info, nw, nh)
    say("Imported " .. #ids .. " object(s), " .. nfaces .. " faces" .. (m and (" - " .. m) or ""), err)
    sceneChanged()
  end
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
  "EDIT      1 vertex | 2 edge | 3 face | click / drag select (Shift adds) | Alt+click loop",
  "          G R S, then X / Y / Z axis | click confirms | RMB / Esc cancel | Ctrl no snap",
  "          E extrude (faces or edges) | Shift+D duplicate | X delete | M merge | F fill face",
  "          N flip | P separate to new object | L linked | A all | U unwrap",
  "NAVIGATE  MMB / RMB drag orbit | Shift+drag pan | wheel zoom | the axis gizmo",
  "          numpad 1 / 3 / 7 front, right, top (Ctrl = opposite) | 5 persp | Home all | . selected",
  "PAINT     B draw | E erase | G fill | I or Alt+click pick | [ ] or Ctrl+wheel size",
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
  edit = { "Edit Mode", "Tab", "Edit the active object's vertices, edges and faces: extrude, merge, delete, make faces." },
  paint = { "Texture Paint", "Ctrl+Tab", "Paint pixels straight onto the model. Strokes go to the active Aseprite layer and frame." },
  vert = { "Vertex select", "1", "Click picks corners (vertices). Drag draws a box. Shift adds." },
  edgeMode = { "Edge select", "2", "Click picks edges. Alt+click selects a whole loop. E extrudes edges into new faces." },
  faceMode = { "Face select", "3", "Click picks faces. Alt+click selects a ring of faces. E pulls the faces out." },
  select = { "Select", "W", "Click picks what is under the cursor, drag draws a selection box. Shift adds to the selection, Alt+click selects a loop." },
  move = { "Move", "G", "Drag to move the selection. With G from the keyboard you can press X / Y / Z to lock an axis. Moves snap to whole pixels (Ctrl = free)." },
  rotate = { "Rotate", "R", "Drag around the selection's center. Snaps to 15 degrees (Ctrl = free). X / Y / Z choose the axis." },
  scale = { "Scale", "S", "Drag away from the center to grow, toward it to shrink. X / Y / Z scale along one axis only." },
  extrude = { "Extrude", "E", "Pulls new geometry out of the selection: faces move out along their normal and get side walls, edges grow a new face. Drag in the view." },
  draw = { "Draw", "B", "Paint with Aseprite's foreground color. [ and ] change the brush size." },
  erase = { "Erase", "E", "Makes texture pixels transparent (shown as a checker)." },
  fill = { "Fill", "G", "Fills the same-colored area inside one face's piece of the texture." },
  pick = { "Pick color", "I", "Takes the color under the cursor as the foreground color. Alt+click does the same with any tool." },
  xray = { "X-Ray", "Z", "See through the model: lets you select vertices and edges on the back side." },
  shade = { "Shading", nil, "Simple lighting so the shape reads in 3D. Turn it off to see the texture's exact colors." },
  split = { "Split", nil, "Shrinks the panel to the right so Aseprite's canvas (the flat UV texture) stays visible on the left." },
  main = { "Menu", nil, "New model, import / export OBJ, snapshot, panel position, keys." },
  close = { "Close panel", nil, "Hides the 3D panel. Your model stays inside the sprite." },
  outliner = { "Objects", nil, "Every object of this model. Click selects, Shift+click adds, double-click renames, the eye hides." },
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
      { text = "Perspective", key = "Num 5", check = function() return not S.cam.ortho end,
        action = function() S.cam.ortho = not S.cam.ortho; sceneChanged() end },
      "-",
      { text = "X-Ray", key = "Z", check = function() return S.xray end, action = function() S.xray = not S.xray; sceneChanged() end },
      { text = "Shading", check = function() return S.shading end, action = function() S.shading = not S.shading; sceneChanged() end },
      { text = "Floor grid", check = function() return S.grid end, action = function() S.grid = not S.grid; sceneChanged() end },
      { text = "Edges while painting", check = function() return S.paintWire end, action = function() S.paintWire = not S.paintWire; sceneChanged() end },
      { text = "Snap", key = "Ctrl inverts", check = function() return S.snap end, action = function() S.snap = not S.snap end },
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
      { text = "Loop", key = "Alt+click", action = function() say("Alt+click an edge to select its loop") end },
      "-",
      { text = "Vertex", key = "1", check = function() return S.sel.mode == "vert" end, action = function() setSelMode("vert") end },
      { text = "Edge", key = "2", check = function() return S.sel.mode == "edge" end, action = function() setSelMode("edge") end },
      { text = "Face", key = "3", check = function() return S.sel.mode == "face" end, action = function() setSelMode("face") end },
    }
  elseif name == "add" then
    local into = S.mode == "edit" and activeObj() and (" (into " .. activeObj().name .. ")") or ""
    return {
      { text = "Cube" .. into, key = "Shift+A", action = function() opAddPrimitive("cube") end },
      { text = "Plane" .. into, action = function() opAddPrimitive("plane") end },
      { text = "Cylinder" .. into, action = function() opAddPrimitive("cylinder") end },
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
      { text = "Join", key = "Ctrl+J", action = opJoin },
      { text = "Separate Loose Parts", action = opSeparateLoose },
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
      { text = "Duplicate", key = "Shift+D", action = opDuplicate },
      { text = "Merge at Center", key = "M", action = opMerge },
      { text = "Make Face", key = "F", action = opMakeFace },
      { text = "Flip Normals", key = "N", action = opFlip },
      { text = "Separate to New Object", key = "P", action = opSeparate },
      "-",
      { text = "Delete", key = "X", action = opDelete },
    }
  elseif name == "uv" then
    return {
      { text = "Unwrap New Faces", key = "U", action = function() opUnwrap("smart") end },
      { text = "Repack All (moves pixels)", action = function() opUnwrap("all") end },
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
      { text = "Export OBJ...", action = exportOBJ },
      { text = "Snapshot View to New Sprite", action = snapshot },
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
  if o.icon then
    local iw, ih = iconSize(o.icon)
    drawIcon(gc, o.icon, x + (w - iw) // 2, y + (h - ih) // 2 + dy, col)
  elseif o.label then
    gc.color = col
    gc:fillText(o.label, x + (w - textW(gc, o.label)) // 2, y + (h - textH(gc)) // 2 + dy)
  end
  if o.action then hit(x, y, w, h, o.action, o) end
  return x + w
end

local EDIT_TOOLS = { "select", "move", "rotate", "scale", "extrude" }
local OBJECT_TOOLS = { "select", "move", "rotate", "scale" }
local PAINT_TOOLS = { "draw", "erase", "fill", "pick" }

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
  local tools = S.mode == "edit" and EDIT_TOOLS or (S.mode == "object" and OBJECT_TOOLS or PAINT_TOOLS)
  local y = y0 + 2
  local bw, bh = TOOL_W - 2, 22
  local cur = currentTool()
  for _, id in ipairs(tools) do
    local tid = id
    button(gc, 1, y, bw, bh, { icon = id, style = "tool", active = cur == id, tip = TIPS[id],
      action = function() setTool(tid) end })
    y = y + bh
  end
end

local function drawHeader(gc)
  gc.color = T.workspace
  gc:fillRect(Rectangle(0, 0, S.cw, HEADER_H))
  local y, h = 2, BTN_H
  local x = 2
  -- mode buttons (Aseprite button set)
  for _, md in ipairs({ { "object", "Object" }, { "edit", "Edit" }, { "paint", "Paint" } }) do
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
  elseif S.mode == "object" then menus = { "View", "Select", "Add", "Object" }
  else menus = { "View", "Brush" } end
  for _, name in ipairs(menus) do
    local mx = x
    local w = textW(gc, name) + 12
    x = button(gc, x, y, w, h, { label = name, style = "flat", active = S.menu and S.menu.name == name:lower(),
      action = function() openMenu(name:lower(), mx, HEADER_H) end })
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
    rbutton(16, { label = "+", tip = TIPS.brushPlus, action = function() S.brush = min(32, S.brush + 1) end })
    local label = "Size " .. S.brush
    local w = textW(gc, label) + 10
    rx = rx - w
    gc.color = T.btnText
    gc:fillText(label, rx + 5, y + (h - textH(gc)) // 2)
    rbutton(16, { label = "-", tip = TIPS.brushMinus, action = function() S.brush = max(1, S.brush - 1) end })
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
    local ax = S.modal.axisName and ("  along " .. S.modal.axisName:upper()) or ""
    return (S.modal.info or S.modal.kind) .. ax .. "   X/Y/Z axis | click OK | RMB/Esc cancel | Ctrl no snap"
  end
  if S.hoverTip then
    local t = S.hoverTip
    return t[1] .. (t[2] and ("  (" .. t[2] .. ")") or "")
  end
  if S.mode == "object" then
    return "Click select | Shift+A add | G R S | Shift+D duplicate | Tab edit | MMB/RMB orbit"
  elseif S.mode == "edit" then
    return "1 2 3 vert/edge/face | Alt+click loop | G R S E | Tab object | MMB/RMB orbit"
  end
  return "LMB paint | Alt+LMB pick | [ ] size | MMB/RMB orbit | Ctrl+Tab back"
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
  return x, y, OUT_W, 18 + shown * ROW_H, maxRows
end

local function drawOutliner(gc)
  if not S.mesh then return end
  local x, y, w, h, maxRows = outlinerRect()
  local objs = S.mesh.objects
  part(gc, "sunken_normal", x, y, w, h, T.listFace)
  -- header row
  local title = "Objects (" .. #objs .. ")"
  gc.color = T.listText
  drawIcon(gc, "down", x + 6, y + 7, T.listText)
  gc:fillText(title, x + 16, y + (18 - textH(gc)) // 2)
  hit(x, y, w, 18, function() S.outlinerOpen = not S.outlinerOpen end, { tip = TIPS.outliner })
  if not S.outlinerOpen then return end
  S.outScroll = max(0, min(S.outScroll or 0, #objs - maxRows))
  local first = S.outScroll + 1
  local ry = y + 18
  for oi = first, min(#objs, first + maxRows - 1) do
    local o = objs[oi]
    local selected = S.objSel[oi]
    local active = oi == S.active
    if selected or active then
      gc.color = active and T.listSelFace or Color { r = T.listSelFace.red, g = T.listSelFace.green, b = T.listSelFace.blue, a = 110 }
      gc:fillRect(Rectangle(x + 3, ry, w - 6, ROW_H))
    elseif isHover(x + 3, ry, w - 6, ROW_H) then
      gc.color = T.menuHotFace
      gc:fillRect(Rectangle(x + 3, ry, w - 6, ROW_H))
    end
    local col = active and T.listSelText or (o.hidden and T.disabled or T.listText)
    gc.color = col
    local name = o.name
    while #name > 3 and textW(gc, name) > w - 34 do name = name:sub(1, -2) end
    if name ~= o.name then name = name .. ".." end
    gc:fillText(name, x + 8, ry + (ROW_H - textH(gc)) // 2)
    local oiC = oi
    hit(x + 3, ry, w - 24, ROW_H, function()
      if S.mode ~= "object" then setMode("object") end
      local shift = S.lastShift
      if not shift then S.objSel = {} end
      if shift and S.objSel[oiC] and S.active == oiC then S.objSel[oiC] = nil
      else S.objSel[oiC] = true; S.active = oiC end
      sceneChanged()
    end, { tip = TIPS.outliner, dbl = function() opRename(oiC) end })
    -- eye
    local ex = x + w - 20
    drawIcon(gc, o.hidden and "eyeoff" or "eye", ex + 2, ry + 5, col)
    hit(ex, ry, 18, ROW_H, function() toggleHidden(oiC) end,
      { tip = { o.hidden and "Show" or "Hide", "H", "Hides the object in the 3D view (it stays in the model)." } })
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
  local y = m.y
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
  strokeSegs(gc, O.grid, T.grid, 1, vx, vy)
  strokeSegs(gc, O.axisX, T.axisX, 1, vx, vy)
  strokeSegs(gc, O.axisZ, T.axisZ, 1, vx, vy)
  fillRects(gc, O.outline, T.outline, vx, vy)
  fillRects(gc, O.outlineActive, T.outlineActive, vx, vy)
  strokeSegs(gc, O.edges, T.wire, 1, vx, vy)
  strokeSegs(gc, O.edgesSel, T.orange, 2, vx, vy)
  fillDots(gc, O.dots, T.wire, 3, vx, vy)
  fillDots(gc, O.dotsSel, T.orange, 4, vx, vy)
  fillDots(gc, O.verts, T.vert, 4, vx, vy)
  fillDots(gc, O.vertsSel, T.orange, 5, vx, vy)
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

local function onPaint(ev)
  local gc = ev.context
  gc.antialias = false
  S.cw, S.ch = gc.width, gc.height
  S.hits = {}

  local vx, vy, vw, vh = viewport()
  if S.sprite and S.mesh then
    updateDisplay()
    gc:drawImage(S.display, vx, vy)
    drawOverlay(gc, vx, vy)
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
  local orbitBtn = ev.button == MouseButton.RIGHT or ev.button == MouseButton.MIDDLE
    or (ev.button == MouseButton.LEFT and ev.spaceKey)
  if orbitBtn then
    S.drag = { kind = ev.shiftKey and "pan" or "orbit", x = x, y = y }
    return
  end
  if ev.button ~= MouseButton.LEFT then return end

  local lx, ly = S.mouse.lx, S.mouse.ly
  if S.mode == "paint" then
    local hitp = pickAt(lx, ly)
    if ev.altKey or S.paintTool == "pick" then
      if hitp then pickColor(hitp) end
      requestPaint()
      return
    end
    if S.paintTool == "fill" then
      if hitp then fillAt(hitp) end
      return
    end
    beginStroke()
    S.stroke.lastX, S.stroke.lastY = lx, ly
    paintLine(lx, ly, lx, ly)
    S.drag = { kind = "paint" }
    requestPaint()
    return
  end
  if S.mode == "edit" and ev.altKey then
    loopSelect(lx, ly, ev.shiftKey)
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
    paintLine(S.stroke.lastX, S.stroke.lastY, lx, ly)
    S.stroke.lastX, S.stroke.lastY = lx, ly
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
  if not d then return end
  if d.kind == "gizmo" then d.action()
  elseif d.kind == "press" then clickSelect(d.x0, d.y0, d.shift)
  elseif d.kind == "box" then boxSelect(d)
  elseif d.kind == "paint" then endStroke()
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
  if dy == 0 then return end
  -- scroll the object list when hovering it
  if S.mesh then
    local ox, oy, ow, oh = outlinerRect()
    if ev.x >= ox and ev.x < ox + ow and ev.y >= oy and ev.y < oy + oh then
      S.outScroll = (S.outScroll or 0) + (dy > 0 and 1 or -1)
      requestPaint()
      return
    end
  end
  if ev.ctrlKey or ev.metaKey then
    S.brush = max(1, min(32, S.brush + (dy > 0 and -1 or 1)))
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

  if k == "escape" then
    if S.menu then S.menu = nil elseif S.modal then cancelModal() end
  elseif S.menu then
    handled = false
  elseif S.modal then
    if k == "x" or k == "y" or k == "z" then setModalAxis(k)
    elseif k == "enter" or k == "numpadenter" then confirmModal()
    else handled = false end
  elseif ctrl and k == "z" then if shift then redo() else undo() end
  elseif ctrl and k == "y" then redo()
  elseif k == "tab" then
    if ctrl then setMode(S.mode == "paint" and "object" or "paint")
    else setMode(S.mode == "edit" and "object" or "edit") end
  elseif k == "num1" then if ctrl then setView(180, 0) else setView(0, 0) end
  elseif k == "num3" then if ctrl then setView(-90, 0) else setView(90, 0) end
  elseif k == "num7" then if ctrl then setView(0, -89.9) else setView(0, 89.9) end
  elseif k == "num5" then S.cam.ortho = not S.cam.ortho; sceneChanged()
  elseif k == "home" then frameModel(); sceneChanged()
  elseif k == "numpaddecimal" then frameSelected()
  elseif not S.mesh then handled = false
  elseif S.mode == "paint" then
    if k == "b" then S.paintTool = "draw"
    elseif k == "e" then S.paintTool = "erase"
    elseif k == "g" then S.paintTool = "fill"
    elseif k == "i" then S.paintTool = "pick"
    elseif k == "bracketleft" then S.brush = max(1, S.brush - 1)
    elseif k == "bracketright" then S.brush = min(32, S.brush + 1)
    elseif k == "z" then S.xray = not S.xray; sceneChanged()
    else handled = false end
  else
    -- object and edit mode share most keys
    if k == "g" then startModal("grab", { label = "Move" })
    elseif k == "r" then startModal("rotate", { label = "Rotate" })
    elseif k == "s" then startModal("scale", { label = "Scale" })
    elseif k == "w" then setTool("select")
    elseif k == "d" and shift then opDuplicate()
    elseif k == "x" or k == "delete" or k == "backspace" then opDelete()
    elseif k == "a" and shift then opAddPrimitive("cube")
    elseif k == "a" then selectAll()
    elseif k == "n" then opFlip()
    elseif k == "z" then S.xray = not S.xray; sceneChanged()
    elseif S.mode == "object" then
      if k == "h" and alt then opHide(true)
      elseif k == "h" then opHide(false)
      elseif k == "j" and ctrl then opJoin()
      elseif k == "f2" then opRename()
      else handled = false end
    else
      if k == "1" then setSelMode("vert")
      elseif k == "2" then setSelMode("edge")
      elseif k == "3" then setSelMode("face")
      elseif k == "e" then opExtrude()
      elseif k == "l" then selectLinked()
      elseif k == "m" then opMerge()
      elseif k == "f" then opMakeFace()
      elseif k == "p" then opSeparate()
      elseif k == "u" then opUnwrap("smart")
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
  pcall(function() if st.tipTimer then st.tipTimer:stop() end end)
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
    primSize = 16, gap = 2, outlinerOpen = true, outScroll = 0,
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
    onkeydown = safe(onKeyDown),
  }
  pcall(function()
    -- finishes a progressive (low-res) render after zooming stops
    S.timer = Timer { interval = 0.2, ontick = safe(function()
      if not S then return end
      S.timer:stop()
      if S.lowres and not S.drag then S.lowres = false; sceneChanged() end
    end) }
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

function Panel.init(meshLib, renderLib, plugin)
  M, R = meshLib, renderLib
  V3 = M.vec
  if plugin then prefs = plugin.preferences end
end

-- for tests
Panel._state = function() return S end
Panel._t = function() return { onPaint = onPaint, down = onMouseDown, move = onMouseMove, up = onMouseUp,
  key = onKeyDown, wheel = onWheel, dbl = onDblClick, extrude = opExtrude, unwrap = opUnwrap, setMode = setMode,
  setSelMode = setSelMode, confirm = confirmModal, add = opAddPrimitive, snapshot = snapshot,
  buildModel = buildModel, attach = attachSprite, loop = loopSelect, separate = opSeparate,
  join = opJoin, duplicate = opDuplicate, delete = opDelete, hide = opHide, openMenu = openMenu } end

return Panel
