-- Pixel 3D: the 3D viewport.
--
-- It is a title-less, non-modal dialog laid over Aseprite's workspace, so the
-- tool bar, palette, timeline and tabs stay usable around it. The dialog holds
-- a single canvas; the whole UI (header with menus, tool shelf, navigation
-- gizmo, status bar) is drawn inside that canvas, Blender style. No dialog
-- widgets are modified at runtime, so the window never re-lays itself out.
--
-- Where things live:
--   * texture = the sprite itself (all visible layers, current frame). The
--               normal Aseprite canvas shows it flat: that IS the UV layout.
--   * mesh    = sprite.properties("pixel3d").mesh, saved inside the .aseprite
--   * undo    = Aseprite's own: every mesh edit and paint stroke is one step.
--
-- Every callback runs inside pcall: a bug becomes a red line in the status
-- bar instead of breaking Aseprite.

local Panel = {}

local KEY = "pixel3d"
local M, R, V3
local prefs = {}
local S = nil

local floor, abs, max, min = math.floor, math.abs, math.max, math.min

-- layout (UI units)
local HEADER_H, TOOL_W, STATUS_H = 22, 30, 18
local GIZMO_R = 30

-- colors (Blender dark theme-ish)
local C = {
  header = Color { r = 48, g = 48, b = 48 },
  shelf = Color { r = 42, g = 42, b = 42 },
  status = Color { r = 36, g = 36, b = 36 },
  text = Color { r = 220, g = 220, b = 220 },
  dim = Color { r = 140, g = 140, b = 140 },
  btn = Color { r = 70, g = 70, b = 70 },
  btnHover = Color { r = 90, g = 90, b = 90 },
  active = Color { r = 71, g = 114, b = 179 },
  menu = Color { r = 24, g = 24, b = 24 },
  orange = Color { r = 255, g = 160, b = 40 },
  error = Color { r = 255, g = 110, b = 100 },
  x = Color { r = 230, g = 70, b = 90 },
  y = Color { r = 130, g = 200, b = 40 },
  z = Color { r = 70, g = 140, b = 240 },
  border = Color { r = 20, g = 20, b = 20 },
}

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

local function emptySel(mode) return { mode = mode or "vert", verts = {}, faces = {} } end

local function sanitizeSel()
  for vi in pairs(S.sel.verts) do if not S.mesh.verts[vi] then S.sel.verts[vi] = nil end end
  for fi in pairs(S.sel.faces) do if not S.mesh.faces[fi] then S.sel.faces[fi] = nil end end
end

local function count(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end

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

local function frameModel()
  local mesh = S.mesh
  if not mesh or #mesh.verts == 0 then
    S.cam.target = { 0, 8, 0 }; S.cam.dist = 48; return
  end
  local mn = { math.huge, math.huge, math.huge }
  local mx = { -math.huge, -math.huge, -math.huge }
  for _, v in ipairs(mesh.verts) do
    for k = 1, 3 do mn[k] = min(mn[k], v[k]); mx[k] = max(mx[k], v[k]) end
  end
  S.cam.target = { (mn[1]+mx[1])/2, (mn[2]+mx[2])/2, (mn[3]+mx[3])/2 }
  S.cam.dist = max(8, V3.len(V3.sub(mx, mn)) / 2 * 2.6)
end

local function attachSprite(spr, force)
  if S.sprite == spr and not force then return end
  detachSprite()
  S.sel = emptySel(S.sel and S.sel.mode)
  if isModel(spr) then
    S.sprite = spr
    loadMesh()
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
-- window placement: margins around Aseprite's workspace, remembered
-------------------------------------------------------------------------------
-- default margins for your mirrored layout (tools left, palette right,
-- timeline bottom). Fine-tune with menu > Panel position...
local DEFAULT_MARGINS = { l = 24, t = 50, r = 76, b = 136 }

local function margins()
  local m = prefs.margins
  if type(m) ~= "table" then return DEFAULT_MARGINS end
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

local function positionDialog()
  local m = margins()
  local d = Dialog { title = "Pixel 3D panel position" }
  d:label { text = "Space Aseprite keeps around the 3D view (UI pixels):" }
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
    prefs.margins = nil; prefs.split = 0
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

local function renderScene(opts)
  opts = opts or {}
  if S.texDirty and S.sprite then refreshTexture() end
  S.V = R.setup(S.cam, S.B.w, S.B.h)
  R.render(S.B, S.V, {
    mesh = S.mesh, tex = S.tex, sel = S.sel, MeshLib = M,
    selVerts = M.selectedVerts(S.mesh, S.sel),
    editing = S.mode == "edit" and not opts.clean,
    shading = S.shading, xray = S.xray,
    showGrid = S.grid and not opts.clean,
  })
end

local function updateDisplay()
  ensureBuffers()
  if S.sceneDirty then
    renderScene()
    R.toImage(S.B, S.img)
    if S.ps > 1 then
      S.display = Image(S.img)
      S.display:resize(S.B.w * S.ps, S.B.h * S.ps)  -- nearest neighbour
    else
      S.display = S.img
    end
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
  if not fi or fi == 0 then return nil end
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
local function clickSelect(lx, ly, shift)
  local ps = S.ps
  local sel = S.sel
  if not shift then sel.verts, sel.faces = {}, {} end
  if sel.mode == "vert" then
    local vi = R.pickVertex(S.B, S.V, S.mesh, lx / ps, ly / ps, max(2, 9 / ps), S.xray)
    if vi then
      if shift and sel.verts[vi] then sel.verts[vi] = nil else sel.verts[vi] = true end
    end
  else
    local hit = pickAt(lx, ly)
    if hit then
      if shift and sel.faces[hit.face] then sel.faces[hit.face] = nil else sel.faces[hit.face] = true end
    end
  end
  sceneChanged()
end

local function boxSelect(d)
  local ps = S.ps
  local x0, x1 = min(d.x0, d.x1) / ps, max(d.x0, d.x1) / ps
  local y0, y1 = min(d.y0, d.y1) / ps, max(d.y0, d.y1) / ps
  local sel = S.sel
  if not d.shift then sel.verts, sel.faces = {}, {} end
  if sel.mode == "vert" then
    for i, p in ipairs(S.mesh.verts) do
      local vis, sx, sy = R.vertexVisible(S.B, S.V, p, S.xray)
      if vis and sx >= x0 and sx <= x1 and sy >= y0 and sy <= y1 then sel.verts[i] = true end
    end
  else
    local seen, B = {}, S.B
    for y = max(0, floor(y0)), min(B.h - 1, floor(y1)) do
      for x = max(0, floor(x0)), min(B.w - 1, floor(x1)) do
        local fi = B.face[y * B.w + x + 1]
        if fi and fi > 0 then seen[fi] = true end
      end
    end
    for fi, f in ipairs(S.mesh.faces) do
      local sx, sy = R.project(S.V, M.faceCenter(S.mesh, f))
      if sx and sx >= x0 and sx <= x1 and sy >= y0 and sy <= y1 and (S.xray or seen[fi]) then
        sel.faces[fi] = true
      end
    end
  end
  sceneChanged()
end

local function selectAll()
  local sel = S.sel
  local any = next(sel.verts) or next(sel.faces)
  sel.verts, sel.faces = {}, {}
  if not any then
    if sel.mode == "vert" then for i in ipairs(S.mesh.verts) do sel.verts[i] = true end
    else for i in ipairs(S.mesh.faces) do sel.faces[i] = true end end
  end
  sceneChanged()
end

local function selectLinked()
  local vs = M.selectedVerts(S.mesh, S.sel)
  local grown = true
  while grown do
    grown = false
    for _, f in ipairs(S.mesh.faces) do
      local touch = false
      for _, vi in ipairs(f.v) do if vs[vi] then touch = true break end end
      if touch then
        for _, vi in ipairs(f.v) do if not vs[vi] then vs[vi] = true; grown = true end end
      end
    end
  end
  if S.sel.mode == "vert" then S.sel.verts = vs
  else for fi, f in ipairs(S.mesh.faces) do if vs[f.v[1]] then S.sel.faces[fi] = true end end end
  sceneChanged()
end

local function setSelMode(mode)
  if S.sel.mode == mode then return end
  local sel = S.sel
  if S.mesh then
    if mode == "face" then
      local nf = {}
      for fi, f in ipairs(S.mesh.faces) do
        local all = true
        for _, vi in ipairs(f.v) do if not sel.verts[vi] then all = false break end end
        if all then nf[fi] = true end
      end
      sel.faces = nf
    else
      sel.verts = M.selectedVerts(S.mesh, sel)
    end
  end
  sel.mode = mode
  sceneChanged()
end

-------------------------------------------------------------------------------
-- transforms (G / R / S as in Blender, or drag with the Move/Rotate/Scale tools)
-------------------------------------------------------------------------------
local AXES = { x = { 1, 0, 0 }, y = { 0, 1, 0 }, z = { 0, 0, 1 } }

local function startModal(kind, opts)
  opts = opts or {}
  if not S.mesh then return false end
  local set = M.selectedVerts(S.mesh, S.sel)
  if next(set) == nil then say("Select something first"); return false end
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
  if m.backup then S.mesh = m.backup; sanitizeSel()
  else for vi, o in pairs(m.orig) do S.mesh.verts[vi] = o end end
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
  if not S.mesh then say("Open or create a 3D model first (menu menu)"); return false end
  if S.modal then confirmModal() end
  return true
end

local function opAddPrimitive(kind)
  if not needModel() then return end
  local added = M.addPrimitive(S.mesh, kind, S.primSize)
  S.sel.faces, S.sel.verts = {}, {}
  for _, fi in ipairs(added) do
    S.sel.faces[fi] = true
    for _, vi in ipairs(S.mesh.faces[fi].v) do S.sel.verts[vi] = true end
  end
  local ok, info = M.unwrap(S.mesh, S.sprite.width, S.sprite.height, S.gap, "smart")
  commitMesh("Add " .. kind)
  if not ok then say(info.failed .. " faces did not fit the texture: enlarge the canvas and press U", true) end
end

local function opExtrude(drag)
  if not needModel() then return end
  if S.sel.mode ~= "face" then setSelMode("face") end
  if next(S.sel.faces) == nil then say("Select faces to extrude"); return end
  local backup = M.copy(S.mesh)
  local nsel, dir = M.extrude(S.mesh, S.sel)
  if not nsel then return end
  S.sel.faces = nsel
  startModal("grab", { backup = backup, label = "Extrude", axis = dir, axisName = "normal",
    drag = drag, mx = drag and drag.lx, my = drag and drag.ly })
end

local function opDuplicate()
  if not needModel() then return end
  if S.sel.mode ~= "face" then setSelMode("face") end
  if next(S.sel.faces) == nil then say("Select faces to duplicate"); return end
  local backup = M.copy(S.mesh)
  S.sel.faces = M.duplicate(S.mesh, S.sel)
  startModal("grab", { backup = backup, label = "Duplicate" })
end

local function opDelete()
  if not needModel() then return end
  if next(S.sel.verts) == nil and next(S.sel.faces) == nil then return end
  M.delete(S.mesh, S.sel)
  S.sel.verts, S.sel.faces = {}, {}
  commitMesh("Delete")
end

local function opMerge()
  if not needModel() then return end
  if M.merge(S.mesh, M.selectedVerts(S.mesh, S.sel)) then
    S.sel.verts, S.sel.faces = {}, {}
    commitMesh("Merge")
  else say("Select 2+ vertices to merge") end
end

local function opMakeFace()
  if not needModel() then return end
  local V = S.V or R.setup(S.cam, S.B.w, S.B.h)
  if M.makeFace(S.mesh, M.selectedVerts(S.mesh, S.sel), V.f) then
    M.unwrap(S.mesh, S.sprite.width, S.sprite.height, S.gap, "smart")
    commitMesh("Make face")
  else say("Select 3+ vertices to make a face") end
end

local function opFlip()
  if not needModel() then return end
  M.flip(S.mesh, S.sel)
  commitMesh("Flip normals")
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
    local ok, info = M.unwrap(S.mesh, S.sprite.width, S.sprite.height, S.gap, "smart")
    commitMesh("Unwrap")
    if ok then say(info.placed > 0 and ("Unwrapped " .. info.placed .. " new faces") or "Nothing new to unwrap")
    else say(info.failed .. " faces did not fit: enlarge the canvas (Sprite > Canvas Size), then U", true) end
  end
end

local function setMode(mode)
  if S.modal then confirmModal() end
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

-------------------------------------------------------------------------------
-- snapshot / export / new model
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
  if shape ~= "empty" then M.addPrimitive(mesh, shape, size) end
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
  "NAVIGATE  MMB / RMB drag orbit | Shift+drag pan | wheel zoom | drag the axis gizmo",
  "VIEWS     numpad 1 / 3 / 7 front, right, top (Ctrl = opposite) | numpad 5 persp | Home frame",
  "EDIT      1 vertex | 3 face | click / drag select (Shift adds) | A all | L linked",
  "          G move | R rotate | S scale, then X / Y / Z | click OK | RMB / Esc cancel | Ctrl no snap",
  "          E extrude | Shift+D duplicate | X delete | M merge | F make face | N flip | U unwrap",
  "          Shift+A add cube | Z x-ray | Tab Edit / Paint",
  "PAINT     B draw | E erase | G fill | I or Alt+click pick | [ ] or Ctrl+wheel radius",
  "          paints on the active layer and frame | Ctrl+Z undo (shared with Aseprite)",
  "TEXTURE   the sprite in Aseprite's own canvas is the UV layout: draw there too.",
  "          Split splits the workspace so you can see both side by side.",
}

local function showHelp()
  local d = Dialog { title = "Pixel 3D keys" }
  for _, l in ipairs(HELP) do d:label { text = l }; d:newrow() end
  d:button { text = "OK" }
  d:show { wait = false }
end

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
  if name == "mode" then
    return {
      { text = "Edit Mode", key = "Tab", check = function() return S.mode == "edit" end, action = function() setMode("edit") end },
      { text = "Texture Paint", key = "Tab", check = function() return S.mode == "paint" end, action = function() setMode("paint") end },
    }
  elseif name == "view" then
    local items = {
      { text = "Frame All", key = "Home", action = function() frameModel(); sceneChanged() end },
      { text = "Front", key = "Num1", action = function() setView(0, 0) end },
      { text = "Right", key = "Num3", action = function() setView(90, 0) end },
      { text = "Top", key = "Num7", action = function() setView(0, 89.9) end },
      { text = "Perspective / Ortho", key = "Num5", check = function() return not S.cam.ortho end,
        action = function() S.cam.ortho = not S.cam.ortho; sceneChanged() end },
      "-",
      { text = "X-Ray", key = "Z", check = function() return S.xray end, action = function() S.xray = not S.xray; sceneChanged() end },
      { text = "Shading", check = function() return S.shading end, action = function() S.shading = not S.shading; sceneChanged() end },
      { text = "Floor grid", check = function() return S.grid end, action = function() S.grid = not S.grid; sceneChanged() end },
      { text = "Snap", key = "Ctrl inverts", check = function() return S.snap end, action = function() S.snap = not S.snap end },
      "-",
    }
    for _, it in ipairs(pixelSizeItems()) do items[#items+1] = it end
    return items
  elseif name == "select" then
    return {
      { text = "All / None", key = "A", action = selectAll },
      { text = "Linked", key = "L", action = selectLinked },
      "-",
      { text = "Vertex mode", key = "1", check = function() return S.sel.mode == "vert" end, action = function() setSelMode("vert") end },
      { text = "Face mode", key = "3", check = function() return S.sel.mode == "face" end, action = function() setSelMode("face") end },
    }
  elseif name == "add" then
    return {
      { text = "Cube", key = "Shift A", action = function() opAddPrimitive("cube") end },
      { text = "Plane", action = function() opAddPrimitive("plane") end },
      { text = "Cylinder", action = function() opAddPrimitive("cylinder") end },
      "-",
      { text = "Size: " .. S.primSize .. " px  (smaller)", action = function() S.primSize = max(2, S.primSize - 2) end, keep = true },
      { text = "Size: " .. S.primSize .. " px  (bigger)", action = function() S.primSize = S.primSize + 2 end, keep = true },
    }
  elseif name == "mesh" then
    return {
      { text = "Move", key = "G", action = function() startModal("grab", { label = "Move" }) end },
      { text = "Rotate", key = "R", action = function() startModal("rotate", { label = "Rotate" }) end },
      { text = "Scale", key = "S", action = function() startModal("scale", { label = "Scale" }) end },
      "-",
      { text = "Extrude Faces", key = "E", action = function() opExtrude() end },
      { text = "Duplicate", key = "Shift D", action = opDuplicate },
      { text = "Merge at Center", key = "M", action = opMerge },
      { text = "Make Face", key = "F", action = opMakeFace },
      { text = "Flip Normals", key = "N", action = opFlip },
      "-",
      { text = "Delete", key = "X", action = opDelete },
    }
  elseif name == "uv" then
    return {
      { text = "Unwrap New Faces", key = "U", action = function() opUnwrap("smart") end },
      { text = "Repack All (moves pixels)", action = function() opUnwrap("all") end },
    }
  elseif name == "brush" then
    return {
      { text = "Draw", key = "B", check = function() return S.paintTool == "draw" end, action = function() S.paintTool = "draw" end },
      { text = "Erase", key = "E", check = function() return S.paintTool == "erase" end, action = function() S.paintTool = "erase" end },
      { text = "Fill face", key = "G", check = function() return S.paintTool == "fill" end, action = function() S.paintTool = "fill" end },
      { text = "Pick color", key = "I", check = function() return S.paintTool == "pick" end, action = function() S.paintTool = "pick" end },
    }
  elseif name == "main" then
    return {
      { text = "New 3D Model...", action = function() Panel.newModelDialog() end },
      { text = "Use This Sprite as Model", action = convertSprite },
      "-",
      { text = "Snapshot View to New Sprite", action = snapshot },
      { text = "Export OBJ...", action = exportOBJ },
      "-",
      { text = "Split with texture", key = "Split", check = function() return (prefs.split or 0) > 0 end, action = toggleSplit },
      { text = "Panel Position...", action = positionDialog },
      { text = "Keys...", action = showHelp },
      "-",
      { text = "Close Panel", action = function() Panel.close() end },
    }
  end
  return {}
end

local function openMenu(name, x, y)
  S.menu = { name = name, x = x, y = y, items = menuItems(name) }
end

-------------------------------------------------------------------------------
-- drawing the UI
-------------------------------------------------------------------------------
local function textW(gc, s) local ok, sz = pcall(function() return gc:measureText(s) end); return ok and sz.width or #s * 6 end

local function hit(x, y, w, h, action, opts)
  S.hits[#S.hits+1] = { x = x, y = y, w = w, h = h, action = action, tip = opts and opts.tip, id = opts and opts.id }
end

local function isHover(x, y, w, h)
  local m = S.mouse
  return m and m.x >= x and m.y >= y and m.x < x + w and m.y < y + h
end

local function button(gc, x, y, label, action, opts)
  opts = opts or {}
  local w = opts.w or (textW(gc, label) + 12)
  local h = HEADER_H - 4
  local active = opts.active
  gc.color = active and C.active or (isHover(x, y, w, h) and C.btnHover or (opts.flat and C.header or C.btn))
  gc:fillRect(Rectangle(x, y, w, h))
  gc.color = C.text
  if opts.icon then
    local cx, cy = x + w // 2, y + h // 2
    if opts.icon == "vert" then
      gc:strokeRect(Rectangle(cx - 5, cy - 5, 10, 10)); gc:fillRect(Rectangle(cx - 7, cy - 7, 4, 4))
    elseif opts.icon == "face" then
      gc:strokeRect(Rectangle(cx - 5, cy - 5, 10, 10)); gc:fillRect(Rectangle(cx - 3, cy - 3, 7, 7))
    elseif opts.icon == "burger" then
      for i = -1, 1 do gc:fillRect(Rectangle(cx - 5, cy + i * 4 - 1, 10, 2)) end
    elseif opts.icon == "close" then
      gc.strokeWidth = 2
      gc:beginPath(); gc:moveTo(cx - 4, cy - 4); gc:lineTo(cx + 4, cy + 4); gc:stroke()
      gc:beginPath(); gc:moveTo(cx + 4, cy - 4); gc:lineTo(cx - 4, cy + 4); gc:stroke()
      gc.strokeWidth = 1
    end
  else
    gc:fillText(label, x + (w - textW(gc, label)) // 2, y + 3)
  end
  hit(x, y, w, h, action, opts)
  return x + w
end

-- tiny vector icons for the tool shelf
local function icon(gc, name, x, y, s)
  gc.color = C.text
  gc.strokeWidth = 1
  local function line(x0, y0, x1, y1) gc:beginPath(); gc:moveTo(x + x0*s, y + y0*s); gc:lineTo(x + x1*s, y + y1*s); gc:stroke() end
  if name == "select" then
    gc:strokeRect(Rectangle(x + 2*s//10, y + 2*s//10, 6*s//10, 6*s//10))
    line(0.55, 0.55, 0.95, 0.95)
  elseif name == "move" then
    line(0.5, 0.1, 0.5, 0.9); line(0.1, 0.5, 0.9, 0.5)
    line(0.5, 0.1, 0.38, 0.24); line(0.5, 0.1, 0.62, 0.24)
    line(0.9, 0.5, 0.76, 0.38); line(0.9, 0.5, 0.76, 0.62)
  elseif name == "rotate" then
    gc:beginPath(); gc:oval(Rectangle(x + s//6, y + s//6, s*2//3, s*2//3)); gc:stroke()
    line(0.75, 0.15, 0.85, 0.32)
  elseif name == "scale" then
    gc:strokeRect(Rectangle(x + s//10, y + s//10, s*8//10, s*8//10))
    gc:fillRect(Rectangle(x + s//10, y + s*5//10, s*4//10, s*4//10))
  elseif name == "extrude" then
    gc:strokeRect(Rectangle(x + s//10, y + s*55//100, s*8//10, s*35//100))
    line(0.5, 0.5, 0.5, 0.08); line(0.5, 0.08, 0.36, 0.22); line(0.5, 0.08, 0.64, 0.22)
  elseif name == "draw" then
    line(0.15, 0.85, 0.8, 0.2); line(0.25, 0.9, 0.9, 0.3); line(0.15, 0.85, 0.25, 0.9)
  elseif name == "erase" then
    gc:strokeRect(Rectangle(x + s//6, y + s//3, s*2//3, s//3))
    gc:fillRect(Rectangle(x + s//6, y + s//3, s//3, s//3))
  elseif name == "fill" then
    gc:strokeRect(Rectangle(x + s//5, y + s//4, s//2, s//2))
    gc:beginPath(); gc:oval(Rectangle(x + s*7//10, y + s*55//100, s//5, s//4)); gc:fill()
  elseif name == "pick" then
    line(0.2, 0.8, 0.65, 0.35)
    gc:beginPath(); gc:oval(Rectangle(x + s*55//100, y + s//10, s*35//100, s*35//100)); gc:fill()
  end
end

local EDIT_TOOLS = {
  { id = "select", tip = "Select Box  (drag = box, click = pick, Shift adds)" },
  { id = "move", tip = "Move  (drag the selection | G)" },
  { id = "rotate", tip = "Rotate  (drag | R)" },
  { id = "scale", tip = "Scale  (drag | S)" },
  { id = "extrude", tip = "Extrude  (drag on selected faces | E)" },
}
local PAINT_TOOLS = {
  { id = "draw", tip = "Draw  (B)" },
  { id = "erase", tip = "Erase  (E)" },
  { id = "fill", tip = "Fill face  (G)" },
  { id = "pick", tip = "Pick color  (I or Alt+click)" },
}

local function drawShelf(gc)
  gc.color = C.shelf
  gc:fillRect(Rectangle(0, HEADER_H, TOOL_W, S.ch - HEADER_H - STATUS_H))
  local tools = S.mode == "edit" and EDIT_TOOLS or PAINT_TOOLS
  local y = HEADER_H + 6
  local sz = TOOL_W - 8
  for _, t in ipairs(tools) do
    local active = (S.mode == "edit" and S.editTool == t.id) or (S.mode == "paint" and S.paintTool == t.id)
    gc.color = active and C.active or (isHover(4, y, sz, sz) and C.btnHover or C.btn)
    gc:fillRect(Rectangle(4, y, sz, sz))
    icon(gc, t.id, 4 + 3, y + 3, sz - 6)
    local id = t.id
    hit(4, y, sz, sz, function()
      if S.mode == "edit" then S.editTool = id else S.paintTool = id end
    end, { tip = t.tip })
    y = y + sz + 4
  end
end

local function drawHeader(gc)
  gc.color = C.header
  gc:fillRect(Rectangle(0, 0, S.cw, HEADER_H))
  local x, y = 4, 2
  x = button(gc, x, y, S.mode == "edit" and "Edit Mode" or "Texture Paint",
    function() openMenu("mode", 4, HEADER_H) end) + 6

  if S.mode == "edit" then
    x = button(gc, x, y, "", function() setSelMode("vert") end, { icon = "vert", active = S.sel.mode == "vert", w = 20, tip = "Vertex select (1)" })
    x = button(gc, x + 1, y, "", function() setSelMode("face") end, { icon = "face", active = S.sel.mode == "face", w = 20, tip = "Face select (3)" }) + 8
  end

  local menus = S.mode == "edit" and { "View", "Select", "Add", "Mesh", "UV" } or { "View", "Brush" }
  for _, name in ipairs(menus) do
    local mx = x
    x = button(gc, x, y, name, function() openMenu(name:lower(), mx, HEADER_H) end, { flat = true })
  end

  -- right side, from the right edge leftwards
  local rx = S.cw - 4
  local function rbutton(label, action, opts)
    opts = opts or {}
    local w = opts.w or (textW(gc, label) + 12)
    rx = rx - w
    button(gc, rx, y, label, action, opts)
    rx = rx - 2
  end
  rbutton("", function() Panel.close() end, { icon = "close", w = 20, tip = "Close the 3D panel" })
  rbutton("", function() openMenu("main", S.cw - 230, HEADER_H) end, { icon = "burger", w = 20, tip = "Model, export, panel" })
  rbutton("Split", toggleSplit, { active = (prefs.split or 0) > 0, tip = "Split: texture on the left, 3D on the right" })
  rx = rx - 6
  rbutton("Shade", function() S.shading = not S.shading; sceneChanged() end, { active = S.shading, tip = "Lighting on / off" })
  rbutton("X-ray", function() S.xray = not S.xray; sceneChanged() end, { active = S.xray, tip = "See through (Z)" })

  if S.mode == "paint" then
    rx = rx - 6
    rbutton("+", function() S.brush = min(32, S.brush + 1) end, { w = 18 })
    local label = "Radius " .. S.brush
    local w = textW(gc, label) + 8
    rx = rx - w
    gc.color = C.text
    gc:fillText(label, rx + 4, y + 3)
    rx = rx - 2
    rbutton("-", function() S.brush = max(1, S.brush - 1) end, { w = 18 })
    -- current color (from Aseprite)
    rx = rx - 22
    local fg = app.fgColor
    gc.color = Color { r = fg.red, g = fg.green, b = fg.blue }
    gc:fillRect(Rectangle(rx, y + 1, 18, HEADER_H - 6))
    gc.color = C.border
    gc:strokeRect(Rectangle(rx, y + 1, 18, HEADER_H - 6))
  end
end

local function statusHint()
  if S.modal then
    local ax = S.modal.axisName and ("  along " .. S.modal.axisName:upper()) or ""
    return (S.modal.info or S.modal.kind) .. ax .. "     X / Y / Z axis | LMB confirm | RMB / Esc cancel | Ctrl no snap"
  end
  if S.tooltip then return S.tooltip end
  if S.mode == "edit" then
    return "LMB select | MMB / RMB orbit | Shift pan | wheel zoom | G R S E | Tab paint"
  end
  return "LMB paint | Alt+LMB pick | MMB / RMB orbit | Ctrl+wheel radius | Tab edit"
end

local function drawStatus(gc)
  local y = S.ch - STATUS_H
  gc.color = C.status
  gc:fillRect(Rectangle(0, y, S.cw, STATUS_H))
  gc.color = C.dim
  gc:fillText(statusHint(), 6, y + 3)
  local right = ""
  if S.mesh then
    right = "Verts " .. #S.mesh.verts .. " | Faces " .. #S.mesh.faces
    if S.tex then right = right .. " | " .. S.tex.w .. "x" .. S.tex.h end
  end
  if S.msg then
    gc.color = S.msgError and C.error or C.orange
    local w = textW(gc, S.msg)
    gc:fillText(S.msg, S.cw - w - textW(gc, right) - 24, y + 3)
  end
  gc.color = C.dim
  gc:fillText(right, S.cw - textW(gc, right) - 8, y + 3)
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
  return vx + vw - GIZMO_R - 10, vy + GIZMO_R + 10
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
    local g, col = it.g, C[it.g.col]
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
      gc.color = C.border
      gc:fillText(g.label, floor(it.x - textW(gc, g.label) / 2), floor(it.y - 6))
    end
    local gg = g
    hit(floor(it.x - r), floor(it.y - r), r * 2, r * 2, function() setView(gg.yaw, gg.pitch) end,
      { tip = "View along " .. (gg.label ~= "" and "+" or "-") .. ({ x = "X", y = "Y", z = "Z" })[gg.col], id = "gizmo" })
  end
  -- two small buttons under the ball: persp/ortho and frame
  local by = cy + GIZMO_R + 6
  local bx = cx - 22
  gc.color = isHover(bx, by, 20, 18) and C.btnHover or C.btn
  gc:fillRect(Rectangle(bx, by, 20, 18))
  gc.color = C.text
  gc:fillText(S.cam.ortho and "O" or "P", bx + 6, by + 3)
  hit(bx, by, 20, 18, function() S.cam.ortho = not S.cam.ortho; sceneChanged() end, { tip = "Perspective / Orthographic (numpad 5)" })
  bx = cx + 2
  gc.color = isHover(bx, by, 20, 18) and C.btnHover or C.btn
  gc:fillRect(Rectangle(bx, by, 20, 18))
  gc.color = C.text
  gc:fillText("F", bx + 6, by + 3)
  hit(bx, by, 20, 18, function() frameModel(); sceneChanged() end, { tip = "Frame the model (Home)" })
end

local function drawMenu(gc)
  local m = S.menu
  if not m then return end
  local w = 120
  for _, it in ipairs(m.items) do
    if it ~= "-" then w = max(w, textW(gc, it.text) + textW(gc, it.key or "") + 48) end
  end
  local h = 0
  for _, it in ipairs(m.items) do h = h + (it == "-" and 6 or 18) end
  local x = min(m.x, S.cw - w - 2)
  local y = m.y
  m.rect = { x = x, y = y, w = w, h = h + 4 }
  gc.color = C.menu
  gc:fillRect(Rectangle(x, y, w, h + 4))
  gc.color = C.border
  gc:strokeRect(Rectangle(x, y, w, h + 4))
  local yy = y + 2
  for _, it in ipairs(m.items) do
    if it == "-" then
      gc.color = C.btn
      gc:fillRect(Rectangle(x + 6, yy + 2, w - 12, 1))
      yy = yy + 6
    else
      if isHover(x, yy, w, 18) then
        gc.color = C.active
        gc:fillRect(Rectangle(x + 1, yy, w - 2, 18))
      end
      gc.color = C.text
      if it.check and it.check() then gc:fillRect(Rectangle(x + 7, yy + 6, 6, 6)) end
      gc:fillText(it.text, x + 20, yy + 3)
      if it.key then
        gc.color = C.dim
        gc:fillText(it.key, x + w - textW(gc, it.key) - 8, yy + 3)
      end
      it._y = yy
      yy = yy + 18
    end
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

local function onPaint(ev)
  local gc = ev.context
  gc.antialias = false
  S.cw, S.ch = gc.width, gc.height
  S.hits = {}

  local vx, vy, vw, vh = viewport()
  if S.sprite and S.mesh then
    updateDisplay()
    gc:drawImage(S.display, vx, vy)
    drawBrushPreview(gc, vx, vy)
    if S.drag and S.drag.kind == "box" and S.drag.moved then
      local d = S.drag
      gc.color = Color { r = 255, g = 255, b = 255 }
      gc:strokeRect(Rectangle(vx + min(d.x0, d.x1), vy + min(d.y0, d.y1), abs(d.x1 - d.x0) + 1, abs(d.y1 - d.y0) + 1))
    end
    drawGizmo(gc)
  else
    gc.color = Color { r = 57, g = 57, b = 57 }
    gc:fillRect(Rectangle(vx, vy, vw, vh))
    gc.color = C.text
    gc:fillText("No 3D model in this tab.", vx + 16, vy + 16)
    gc:fillText("menu  >  New 3D Model...   or   Use This Sprite as Model", vx + 16, vy + 36)
  end
  drawShelf(gc)
  drawHeader(gc)
  drawStatus(gc)
  drawMenu(gc)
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

local function onMouseDown(ev)
  setMouse(ev)
  local x, y = ev.x, ev.y

  -- open menu: click item or close
  if S.menu then
    local m = S.menu
    local r = m.rect
    if r and x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h then
      for _, it in ipairs(m.items) do
        if it ~= "-" and it._y and y >= it._y and y < it._y + 18 then
          if not it.keep then S.menu = nil end
          it.action()
          if it.keep and S and S.menu then S.menu.items = menuItems(S.menu.name) end
          break
        end
      end
    else
      S.menu = nil
    end
    if S then requestPaint() end
    return
  end

  if S.modal then
    if ev.button == MouseButton.LEFT then confirmModal() else cancelModal() end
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
  if S.mode == "edit" then
    S.drag = { kind = "press", tool = S.editTool, x0 = lx, y0 = ly, x1 = lx, y1 = ly, moved = false, shift = ev.shiftKey }
  else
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
  end
end

local function onMouseMove(ev)
  setMouse(ev)
  local lx, ly = S.mouse.lx, S.mouse.ly
  local h = hitAt(ev.x, ev.y)
  S.tooltip = h and h.tip or nil
  S.hover = (S.mode == "paint" and inViewport(ev.x, ev.y)) and pickAt(lx, ly) or nil

  if S.modal then updateModal(lx, ly, ev.ctrlKey); return end

  local d = S.drag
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
        if next(S.sel.verts) == nil and next(S.sel.faces) == nil then clickSelect(d.x0, d.y0, false) end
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
  elseif d.kind == "orbit" or d.kind == "pan" then
    if S.lowres then S.lowres = false; S.sceneDirty = true end
  end
  requestPaint()
end

local function onWheel(ev)
  setMouse(ev)
  if S.menu then return end
  local dy = ev.deltaY or 0
  if dy == 0 then return end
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
  local handled = true

  if k == "escape" then
    if S.menu then S.menu = nil elseif S.modal then cancelModal() end
  elseif S.menu then
    handled = false
  elseif S.modal then
    if k == "x" or k == "y" or k == "z" then setModalAxis(k)
    elseif k == "enter" or k == "numpadenter" then confirmModal()
    else handled = false end
  elseif ctrl and k == "z" then if ev.shiftKey then redo() else undo() end
  elseif ctrl and k == "y" then redo()
  elseif k == "tab" then setMode(S.mode == "edit" and "paint" or "edit")
  elseif k == "num1" then if ctrl then setView(180, 0) else setView(0, 0) end
  elseif k == "num3" then if ctrl then setView(-90, 0) else setView(90, 0) end
  elseif k == "num7" then if ctrl then setView(0, -89.9) else setView(0, 89.9) end
  elseif k == "num5" then S.cam.ortho = not S.cam.ortho; sceneChanged()
  elseif k == "home" or k == "numpaddecimal" then frameModel(); sceneChanged()
  elseif not S.mesh then handled = false
  elseif S.mode == "edit" then
    if k == "1" then setSelMode("vert")
    elseif k == "3" or k == "2" then setSelMode("face")
    elseif k == "g" then startModal("grab", { label = "Move" })
    elseif k == "r" then startModal("rotate", { label = "Rotate" })
    elseif k == "s" then startModal("scale", { label = "Scale" })
    elseif k == "e" then opExtrude()
    elseif k == "d" and ev.shiftKey then opDuplicate()
    elseif k == "x" or k == "delete" or k == "backspace" then opDelete()
    elseif k == "a" and ev.shiftKey then opAddPrimitive("cube")
    elseif k == "a" then selectAll()
    elseif k == "l" then selectLinked()
    elseif k == "m" then opMerge()
    elseif k == "f" then opMakeFace()
    elseif k == "n" then opFlip()
    elseif k == "u" then opUnwrap("smart")
    elseif k == "z" then S.xray = not S.xray; sceneChanged()
    else handled = false end
  else
    if k == "b" then S.paintTool = "draw"
    elseif k == "e" then S.paintTool = "erase"
    elseif k == "g" then S.paintTool = "fill"
    elseif k == "i" then S.paintTool = "pick"
    elseif k == "bracketleft" then S.brush = max(1, S.brush - 1)
    elseif k == "bracketright" then S.brush = min(32, S.brush + 1)
    elseif k == "z" then S.xray = not S.xray; sceneChanged()
    else handled = false end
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
  S = {
    mode = "edit", editTool = "select", paintTool = "draw", brush = 1,
    pixelScale = tonumber(prefs.pixelScale) or 2,
    shading = true, xray = false, grid = true, snap = true,
    primSize = 16, gap = 2,
    cam = R.newCamera(), sel = emptySel("vert"),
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
    onwheel = safe(onWheel),
    onkeydown = safe(onKeyDown),
  }
  -- the timer finishes a progressive (low-res) render after zooming stops
  pcall(function()
    S.timer = Timer { interval = 0.2, ontick = safe(function()
      if not S then return end
      S.timer:stop()
      if S.lowres and not S.drag then S.lowres = false; sceneChanged() end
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
  key = onKeyDown, wheel = onWheel, extrude = opExtrude, unwrap = opUnwrap, setMode = setMode,
  setSelMode = setSelMode, confirm = confirmModal, add = opAddPrimitive, snapshot = snapshot,
  buildModel = buildModel, attach = attachSprite } end

return Panel
