-- Pixel 3D: the floating panel (a non-modal Dialog, same idea as PixelLab's
-- windows). Everything here is wrapped in pcall: a bug shows up as a message
-- in the panel's status line instead of breaking Aseprite.
--
-- Where things live:
--   * texture  = the sprite itself (all visible layers, current frame)
--   * mesh     = sprite.properties("pixel3d").mesh, saved inside the .aseprite
--   * undo     = Aseprite's own undo: every mesh edit and every paint stroke is
--                one transaction, so Ctrl+Z works in the panel and in Aseprite.

local Panel = {}

local KEY = "pixel3d"
local M, R          -- mesh / render modules, set by Panel.init
local S = nil       -- panel state while open

local floor, abs, max, min = math.floor, math.abs, math.max, math.min
local V3 -- vector helpers

-------------------------------------------------------------------------------
-- helpers
-------------------------------------------------------------------------------
local function setStatus(text)
  if S and S.dlg then pcall(function() S.dlg:modify { id = "status", text = text } end) end
end

local function safe(fn)
  return function(...)
    local ok, err = pcall(fn, ...)
    if not ok then
      if S then
        S.stroke, S.modal, S.drag = nil, nil, nil
        S.busy = false
      end
      setStatus("Error: " .. tostring(err):gsub("^.-:%d+: ", ""))
      if S and S.dlg then pcall(function() S.dlg:repaint() end) end
    end
  end
end

local function repaint()
  if S and S.dlg then S.dirty = true; S.dlg:repaint() end
end

local function spriteAlive(spr)
  if not spr then return false end
  local ok = pcall(function() return spr.width end)
  return ok
end

local function isModel(spr)
  if not spriteAlive(spr) then return false end
  local ok, has = pcall(function() return spr.properties(KEY).mesh ~= nil end)
  return ok and has
end

local function emptySel(mode)
  return { mode = mode or "vert", verts = {}, faces = {} }
end

local function sanitizeSel()
  local sel = S.sel
  for vi in pairs(sel.verts) do if not S.mesh.verts[vi] then sel.verts[vi] = nil end end
  for fi in pairs(sel.faces) do if not S.mesh.faces[fi] then sel.faces[fi] = nil end end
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

-- write the mesh as one undoable step
local function commitMesh(label, extra)
  if app.sprite ~= S.sprite then
    error("switch to the model's tab first")
  end
  S.busy = true
  app.transaction(label, function()
    local p = S.sprite.properties(KEY)
    S.rev = (p.rev or 0) + 1
    p.mesh = M.serialize(S.mesh)
    p.rev = S.rev
    if extra then extra() end
  end)
  S.busy = false
  S.texDirty = true
  repaint()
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
-- attach / detach to sprites
-------------------------------------------------------------------------------
local function detachSprite()
  if S.sprite and S.spriteListener then
    pcall(function() S.sprite.events:off(S.spriteListener) end)
  end
  S.sprite, S.spriteListener, S.mesh, S.tex = nil, nil, nil, nil
  S.modal, S.stroke, S.drag = nil, nil, nil
end

local function onSpriteChange(ev)
  if not S or S.busy or not S.sprite then return end
  local p = S.sprite.properties(KEY)
  if p.mesh == nil then
    -- the mesh was undone away (e.g. undo past "create model")
    S.mesh = M.new(); S.rev = 0
  elseif (p.rev or 0) ~= S.rev then
    loadMesh()
    S.modal = nil
  end
  S.texDirty = true
  repaint()
end

local function attachSprite(spr)
  if S.sprite == spr then return end
  detachSprite()
  if not isModel(spr) then
    S.sel = emptySel(S.sel and S.sel.mode)
    repaint()
    return
  end
  S.sprite = spr
  S.sel = emptySel(S.sel and S.sel.mode)
  loadMesh()
  S.texDirty = true
  S.spriteListener = spr.events:on("change", safe(onSpriteChange))
  repaint()
end

local function onSiteChange()
  if not S then return end
  local spr = app.sprite
  if spr ~= S.sprite then
    attachSprite(spr)
  elseif S.sprite then
    -- frame or layer changed: texture may differ
    S.texDirty = true
    repaint()
  end
end

-------------------------------------------------------------------------------
-- camera helpers
-------------------------------------------------------------------------------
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
  local r = V3.len(V3.sub(mx, mn)) / 2
  S.cam.dist = max(8, r * 2.6)
end

local function setView(yaw, pitch)
  S.cam.yaw, S.cam.pitch = math.rad(yaw), math.rad(pitch)
  repaint()
end

-------------------------------------------------------------------------------
-- rendering into the canvas
-------------------------------------------------------------------------------
local function ensureBuffers(cw, ch)
  local ps = S.pixelScale
  local bw, bh = max(8, floor(cw / ps)), max(8, floor(ch / ps))
  if not S.B or S.B.w ~= bw or S.B.h ~= bh then
    S.B = R.newBuffers(bw, bh)
    S.img = Image(bw, bh, ColorMode.RGB)
    S.dirty = true
  end
end

local function selectedVertsSet()
  if not S.mesh then return {} end
  return M.selectedVerts(S.mesh, S.sel)
end

-- brush preview: tint buffer pixels whose texel falls under the brush
local function drawBrushPreview()
  local h = S.hover
  if not (S.tool == "paint" and h and h.tx) then return end
  local B = S.B
  local r0 = floor((S.brush - 1) / 2)
  local x0, y0 = h.tx - r0, h.ty - r0
  local x1, y1 = x0 + S.brush - 1, y0 + S.brush - 1
  local tu, tv, color, face = B.tu, B.tv, B.color, B.face
  for i = 1, B.w * B.h do
    if face[i] == h.face then
      local u, v = tu[i], tv[i]
      if u and u >= x0 and u <= x1 and v >= y0 and v <= y1 then
        local c = color[i]
        local r, g, b = c & 0xff, (c >> 8) & 0xff, (c >> 16) & 0xff
        r, g, b = (r + 255) // 2, (g + 255) // 2, (b + 255) // 2
        color[i] = 0xff000000 | (b << 16) | (g << 8) | r
      end
    end
  end
end

local function renderScene(opts)
  opts = opts or {}
  if S.texDirty and S.sprite then refreshTexture() end
  S.V = R.setup(S.cam, S.B.w, S.B.h)
  R.render(S.B, S.V, {
    mesh = S.mesh, tex = S.tex, sel = S.sel, MeshLib = M,
    selVerts = selectedVertsSet(),
    editing = S.tool == "model" and not opts.clean,
    shading = S.shading, xray = S.xray,
    showGrid = S.grid and not opts.clean,
  })
  if not opts.clean then drawBrushPreview() end
end

local function onPaint(ev)
  local gc = ev.context
  gc.antialias = false
  local cw, ch = gc.width, gc.height
  S.cw, S.ch = cw, ch

  gc.color = Color { r = 46, g = 46, b = 52 }
  gc:fillRect(Rectangle(0, 0, cw, ch))

  if not S.sprite or not S.mesh then
    gc.color = Color { r = 200, g = 200, b = 210 }
    gc:fillText("No 3D model in the current tab.", 12, 14)
    gc:fillText("Press  New model  to start one, or", 12, 32)
    gc:fillText("Use this sprite  to turn the open sprite into one.", 12, 50)
    return
  end

  ensureBuffers(cw, ch)
  if S.dirty then
    renderScene()
    R.toImage(S.B, S.img)
    local ps = S.pixelScale
    S.display = Image(S.img)
    if ps > 1 then S.display:resize(S.B.w * ps, S.B.h * ps) end -- nearest neighbour
    S.dirty = false
  end
  gc:drawImage(S.display, 0, 0)

  -- box selection rectangle
  if S.drag and S.drag.kind == "box" and S.drag.moved then
    local d = S.drag
    gc.color = Color { r = 255, g = 255, b = 255 }
    gc:strokeRect(Rectangle(min(d.x0, d.x1), min(d.y0, d.y1), abs(d.x1 - d.x0) + 1, abs(d.y1 - d.y0) + 1))
  end

  -- header text
  gc.color = Color { r = 220, g = 220, b = 230 }
  local hdr
  if S.modal then
    local ax = S.modal.axisName and (" along " .. S.modal.axisName) or ""
    hdr = S.modal.kind:upper() .. ax .. "   X/Y/Z axis, click = OK, right click / Esc = cancel"
  elseif S.tool == "model" then
    hdr = "MODEL · " .. (S.sel.mode == "vert" and "vertices" or "faces")
  else
    hdr = "PAINT · " .. S.paintTool .. " · brush " .. S.brush
  end
  gc:fillText(hdr, 6, 4)
  gc.color = Color { r = 140, g = 140, b = 150 }
  gc:fillText((S.cam.ortho and "ortho" or "persp") .. (S.xray and " · x-ray" or ""), 6, ch - 16)
end

-------------------------------------------------------------------------------
-- painting
-------------------------------------------------------------------------------
local function pickAt(mx, my)
  if not S.B or not S.mesh then return nil end
  local ps = S.pixelScale
  local bx, by = floor(mx / ps), floor(my / ps)
  if bx < 0 or by < 0 or bx >= S.B.w or by >= S.B.h then return nil end
  local i = by * S.B.w + bx + 1
  local fi = S.B.face[i]
  if not fi or fi == 0 then return nil end
  return { face = fi, tx = S.B.tu[i], ty = S.B.tv[i] }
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
  S.stroke = { layer = layer, frame = frame, img = img, last = nil, changed = false }
end

local function strokePixel(x, y, value, rect)
  if x < rect.x or y < rect.y or x >= rect.x + rect.w or y >= rect.y + rect.h then return end
  if x < 0 or y < 0 or x >= S.tex.w or y >= S.tex.h then return end
  S.stroke.img:drawPixel(x, y, value)
  S.tex.pix[y * S.tex.w + x + 1] = value
  S.stroke.changed = true
end

local function paintDab(hit)
  local f = S.mesh.faces[hit.face]
  if not f or not f.uv or not hit.tx then return end
  local rect = M.uvRect(f)
  local value = S.paintTool == "eraser" and 0 or app.fgColor.rgbaPixel
  local r0 = floor((S.brush - 1) / 2)
  for dy = 0, S.brush - 1 do
    for dx = 0, S.brush - 1 do
      strokePixel(hit.tx - r0 + dx, hit.ty - r0 + dy, value, rect)
    end
  end
end

-- walk screen pixels between two mouse points so fast strokes have no gaps
local function paintLine(x0, y0, x1, y1)
  local steps = max(abs(x1 - x0), abs(y1 - y0)) / max(1, S.pixelScale)
  steps = max(1, floor(steps))
  for i = 0, steps do
    local t = i / steps
    local hit = pickAt(x0 + (x1 - x0) * t, y0 + (y1 - y0) * t)
    if hit then paintDab(hit) end
  end
end

local function endStroke()
  local st = S.stroke
  S.stroke = nil
  if not st or not st.changed then return end
  S.busy = true
  app.transaction("Paint 3D", function()
    local cel = st.layer:cel(st.frame)
    if cel then
      cel.image = st.img
      cel.position = Point(0, 0)
    else
      S.sprite:newCel(st.layer, st.frame, st.img, Point(0, 0))
    end
  end)
  S.busy = false
  S.texDirty = true
  app.refresh()
  repaint()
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
  local stack, seen = { { hit.tx, hit.ty } }, {}
  while #stack > 0 do
    local p = table.remove(stack)
    local x, y = p[1], p[2]
    local k = y * 100000 + x
    if not seen[k] and x >= rect.x and y >= rect.y and x < rect.x + rect.w and y < rect.y + rect.h
      and x >= 0 and y >= 0 and x < img.width and y < img.height and img:getPixel(x, y) == target then
      seen[k] = true
      strokePixel(x, y, value, rect)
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
local function clickSelect(mx, my, shift)
  local ps = S.pixelScale
  local sel = S.sel
  if not shift then sel.verts, sel.faces = {}, {} end
  if sel.mode == "vert" then
    local vi = R.pickVertex(S.B, S.V, S.mesh, mx / ps, my / ps, max(2, 9 / ps), S.xray)
    if vi then
      if shift and sel.verts[vi] then sel.verts[vi] = nil else sel.verts[vi] = true end
    end
  else
    local hit = pickAt(mx, my)
    if hit then
      if shift and sel.faces[hit.face] then sel.faces[hit.face] = nil else sel.faces[hit.face] = true end
    end
  end
  repaint()
end

local function boxSelect(d, shift)
  local ps = S.pixelScale
  local x0, x1 = min(d.x0, d.x1) / ps, max(d.x0, d.x1) / ps
  local y0, y1 = min(d.y0, d.y1) / ps, max(d.y0, d.y1) / ps
  local sel = S.sel
  if not shift then sel.verts, sel.faces = {}, {} end
  if sel.mode == "vert" then
    for i, p in ipairs(S.mesh.verts) do
      local vis, sx, sy = R.vertexVisible(S.B, S.V, p, S.xray)
      if vis and sx >= x0 and sx <= x1 and sy >= y0 and sy <= y1 then sel.verts[i] = true end
    end
  else
    -- faces visible inside the box (or any, with x-ray) whose center is inside
    local seen = {}
    local B = S.B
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
  repaint()
end

local function selectAll()
  local sel = S.sel
  local any = next(sel.verts) or next(sel.faces)
  sel.verts, sel.faces = {}, {}
  if not any then
    if sel.mode == "vert" then
      for i in ipairs(S.mesh.verts) do sel.verts[i] = true end
    else
      for i in ipairs(S.mesh.faces) do sel.faces[i] = true end
    end
  end
  repaint()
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
  if S.sel.mode == "vert" then
    S.sel.verts = vs
  else
    for fi, f in ipairs(S.mesh.faces) do
      if vs[f.v[1]] then S.sel.faces[fi] = true end
    end
  end
  repaint()
end

local function setSelMode(mode)
  if S.sel.mode == mode then return end
  local sel = S.sel
  if S.mesh then
    if mode == "face" then
      -- faces whose vertices are all selected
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
  repaint()
end

-------------------------------------------------------------------------------
-- modal transforms (G / R / S, Blender style)
-------------------------------------------------------------------------------
local AXES = { x = { 1, 0, 0 }, y = { 0, 1, 0 }, z = { 0, 0, 1 } }

local function startModal(kind, opts)
  opts = opts or {}
  if not S.mesh then return end
  local set = M.selectedVerts(S.mesh, S.sel)
  if next(set) == nil then setStatus("Select something first"); return end
  local orig = {}
  for vi in pairs(set) do local v = S.mesh.verts[vi]; orig[vi] = { v[1], v[2], v[3] } end
  local center = M.center(S.mesh, set)
  local V = S.V or R.setup(S.cam, S.B.w, S.B.h)
  local csx, csy, cz = R.project(V, center)
  local h = S.hover or { mx = S.cw / 2, my = S.ch / 2 }
  S.modal = {
    kind = kind, set = set, orig = orig, center = center,
    csx = csx or S.B.w / 2, csy = csy or S.B.h / 2, cz = cz or S.cam.dist,
    sx = h.mx / S.pixelScale, sy = h.my / S.pixelScale,
    backup = opts.backup, label = opts.label or kind,
    axis = opts.axis, axisName = opts.axisName,
  }
  repaint()
end

local function rotateAround(p, c, axis, ang)
  local v = V3.sub(p, c)
  local cs, sn = math.cos(ang), math.sin(ang)
  local k = axis
  local kxv = V3.cross(k, v)
  local kdv = V3.dot(k, v)
  local r = {
    v[1]*cs + kxv[1]*sn + k[1]*kdv*(1-cs),
    v[2]*cs + kxv[2]*sn + k[2]*kdv*(1-cs),
    v[3]*cs + kxv[3]*sn + k[3]*kdv*(1-cs),
  }
  return V3.add(c, r)
end

local function updateModal(mx, my, ctrl)
  local m = S.modal
  if not m then return end
  local V = S.V
  local bx, by = mx / S.pixelScale, my / S.pixelScale
  local snap = S.snap ~= (ctrl == true)
  local mesh = S.mesh

  if m.kind == "grab" then
    local dx, dy = bx - m.sx, by - m.sy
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
    m.info = string.format("%.1f, %.1f, %.1f", move[1], move[2], move[3])

  elseif m.kind == "rotate" then
    local a0 = math.atan(m.sy - m.csy, m.sx - m.csx)
    local a1 = math.atan(by - m.csy, bx - m.csx)
    local ang = a1 - a0
    local axis = m.axis or V.f
    if m.axis and V3.dot(axis, V.f) < 0 then ang = -ang end
    if snap then local st = math.rad(15); ang = floor(ang / st + 0.5) * st end
    for vi, o in pairs(m.orig) do mesh.verts[vi] = rotateAround(o, m.center, axis, ang) end
    m.info = string.format("%d°", floor(math.deg(ang) + 0.5))

  elseif m.kind == "scale" then
    local d0 = math.sqrt((m.sx - m.csx)^2 + (m.sy - m.csy)^2)
    local d1 = math.sqrt((bx - m.csx)^2 + (by - m.csy)^2)
    local s = d0 > 0.5 and d1 / d0 or 1
    if snap then s = floor(s * 4 + 0.5) / 4 end
    for vi, o in pairs(m.orig) do
      local p = { o[1], o[2], o[3] }
      for k = 1, 3 do
        local axisOnly = m.axis and m.axis[k] == 0
        if not axisOnly then p[k] = m.center[k] + (o[k] - m.center[k]) * s end
      end
      mesh.verts[vi] = p
    end
    m.info = string.format("x%.2f", s)
  end
  setStatus(m.kind .. "  " .. (m.info or ""))
  repaint()
end

local function confirmModal()
  local m = S.modal
  if not m then return end
  S.modal = nil
  commitMesh(m.label)
  setStatus("")
end

local function cancelModal()
  local m = S.modal
  if not m then return end
  S.modal = nil
  if m.backup then
    S.mesh = m.backup
    sanitizeSel()
  else
    for vi, o in pairs(m.orig) do S.mesh.verts[vi] = o end
  end
  setStatus("cancelled")
  repaint()
end

local function setModalAxis(name)
  local m = S.modal
  if not m then return end
  if m.axisName == name then m.axis, m.axisName = nil, nil
  else m.axis, m.axisName = AXES[name], name end
  if S.hover then updateModal(S.hover.mx, S.hover.my) end
  repaint()
end

-------------------------------------------------------------------------------
-- operations (buttons and keys)
-------------------------------------------------------------------------------
local function needModel()
  if not S.mesh then setStatus("Open or create a 3D model first"); return false end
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
  if not ok then setStatus(info.failed .. " faces did not fit the texture: make the sprite bigger and press U") end
end

local function opExtrude()
  if not needModel() then return end
  if S.sel.mode ~= "face" then setSelMode("face") end
  if next(S.sel.faces) == nil then setStatus("Select faces to extrude"); return end
  local backup = M.copy(S.mesh)
  local nsel, dir = M.extrude(S.mesh, S.sel)
  if not nsel then return end
  S.sel.faces = nsel
  startModal("grab", { backup = backup, label = "Extrude", axis = dir, axisName = "normal" })
end

local function opDuplicate()
  if not needModel() then return end
  if S.sel.mode ~= "face" then setSelMode("face") end
  if next(S.sel.faces) == nil then setStatus("Select faces to duplicate"); return end
  local backup = M.copy(S.mesh)
  S.sel.faces = M.duplicate(S.mesh, S.sel)
  startModal("grab", { backup = backup, label = "Duplicate" })
end

local function opDelete()
  if not needModel() then return end
  M.delete(S.mesh, S.sel)
  S.sel.verts, S.sel.faces = {}, {}
  commitMesh("Delete")
end

local function opMerge()
  if not needModel() then return end
  local set = M.selectedVerts(S.mesh, S.sel)
  if M.merge(S.mesh, set) then
    S.sel.verts, S.sel.faces = {}, {}
    commitMesh("Merge")
  else
    setStatus("Select 2+ vertices to merge")
  end
end

local function opMakeFace()
  if not needModel() then return end
  local set = M.selectedVerts(S.mesh, S.sel)
  local V = S.V or R.setup(S.cam, S.B.w, S.B.h)
  local fi = M.makeFace(S.mesh, set, V.f)
  if fi then
    M.unwrap(S.mesh, S.sprite.width, S.sprite.height, S.gap, "smart")
    commitMesh("Make face")
  else
    setStatus("Select 3+ vertices to make a face")
  end
end

local function opFlip()
  if not needModel() then return end
  M.flip(S.mesh, S.sel)
  commitMesh("Flip normals")
end

-- carry the pixels of moved islands along, on every cel of every layer
local function movePixels(moves)
  if #moves == 0 then return end
  for _, cel in ipairs(S.sprite.cels) do
    if cel.layer.isImage then
      local full = Image(S.sprite.width, S.sprite.height, cel.image.colorMode)
      full:drawImage(cel.image, cel.position)
      local out = Image(full)
      for _, mv in ipairs(moves) do  -- clear old spots first
        for y = 0, mv.from.h - 1 do for x = 0, mv.from.w - 1 do
          out:drawPixel(mv.from.x + x, mv.from.y + y, 0)
        end end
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
    -- forget current layout so everything is packed again
    local olds = {}
    for fi, f in ipairs(S.mesh.faces) do olds[fi] = f.uv end
    local ok, info = M.unwrap(S.mesh, S.sprite.width, S.sprite.height, S.gap, "all")
    commitMesh("Repack UVs", function() movePixels(info.moves) end)
    setStatus(ok and "Repacked" or (info.failed .. " faces did not fit the texture"))
  else
    local ok, info = M.unwrap(S.mesh, S.sprite.width, S.sprite.height, S.gap, "smart")
    commitMesh("Unwrap")
    if ok then
      setStatus(info.placed > 0 and ("Unwrapped " .. info.placed .. " new faces") or "Nothing new to unwrap")
    else
      setStatus(info.failed .. " faces did not fit: enlarge the canvas (Sprite > Canvas Size) and press U")
    end
  end
end

local function setTool(tool)
  if S.modal then confirmModal() end
  S.tool = tool
  pcall(function()
    S.dlg:modify { id = "tool_model", selected = tool == "model" }
    S.dlg:modify { id = "tool_paint", selected = tool == "paint" }
  end)
  repaint()
end

local function setPaintTool(t)
  S.paintTool = t
  setTool("paint")
end

local function undo()
  if app.sprite ~= S.sprite then return end
  S.modal = nil
  app.command.Undo()
end

local function redo()
  if app.sprite ~= S.sprite then return end
  app.command.Redo()
end

-------------------------------------------------------------------------------
-- snapshot / export
-------------------------------------------------------------------------------
local function snapshot()
  if not needModel() then return end
  renderScene { clean = true }
  -- background -> transparent
  local B = S.B
  local bg = R.rgba(46, 46, 52)
  for i = 1, B.w * B.h do if B.face[i] == 0 then B.color[i] = 0 end end
  local img = Image(B.w, B.h, ColorMode.RGB)
  R.toImage(B, img)
  local spr = Sprite(B.w, B.h, ColorMode.RGB)
  spr.cels[1].image = img
  app.refresh()
  S.dirty = true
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
  local ppu = tonumber(d.data.unit) or 16
  local obj = M.toOBJ(S.mesh, S.sprite.width, S.sprite.height, name, 1 / max(1, ppu))
  local f = assert(io.open(path, "w")); f:write(obj); f:close()
  local mtl = "newmtl texture\nKd 1 1 1\nmap_Kd " .. name .. ".png\n"
  f = assert(io.open(base .. ".mtl", "w")); f:write(mtl); f:close()
  local tex = Image(S.sprite.width, S.sprite.height, ColorMode.RGB)
  tex:drawSprite(S.sprite, (app.frame and app.frame.sprite == S.sprite) and app.frame.frameNumber or 1)
  tex:saveAs(base .. ".png")
  setStatus("Exported " .. name .. ".obj / .mtl / .png")
end

-------------------------------------------------------------------------------
-- new model / convert
-------------------------------------------------------------------------------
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
  local ok = buildModel(spr, d.data.shape, size, fill)
  if not ok then app.alert("The shape did not fit into the texture. Pick a bigger texture or a smaller size.") end
  Panel.open()
  if S then attachSprite(spr); frameModel(); repaint() end
end

local function convertSprite()
  local spr = app.sprite
  if not spr then setStatus("Open a sprite first"); return end
  if isModel(spr) then attachSprite(spr); return end
  if spr.colorMode ~= ColorMode.RGB then setStatus("Convert the sprite to RGB first (Sprite > Color Mode)"); return end
  local res = app.alert {
    title = "Pixel 3D",
    text = { "Turn \"" .. app.fs.fileTitle(spr.filename) .. "\" into a 3D model?",
             "Its image becomes the texture. A cube is added; you can undo this." },
    buttons = { "Yes", "Cancel" } }
  if res ~= 1 then return end
  buildModel(spr, "cube", S and S.primSize or 16, nil)
  S.sprite = nil
  attachSprite(spr)
  frameModel(); repaint()
end

-------------------------------------------------------------------------------
-- input
-------------------------------------------------------------------------------
local function onMouseDown(ev)
  S.hover = S.hover or {}
  S.hover.mx, S.hover.my = ev.x, ev.y
  if not S.mesh then return end

  if S.modal then
    if ev.button == MouseButton.LEFT then confirmModal() else cancelModal() end
    return
  end

  local orbitBtn = ev.button == MouseButton.RIGHT or ev.button == MouseButton.MIDDLE
    or (ev.button == MouseButton.LEFT and S.space)
  if orbitBtn then
    S.drag = { kind = ev.shiftKey and "pan" or "orbit", x = ev.x, y = ev.y }
    return
  end
  if ev.button ~= MouseButton.LEFT then return end

  if S.tool == "model" then
    S.drag = { kind = "box", x0 = ev.x, y0 = ev.y, x1 = ev.x, y1 = ev.y, moved = false, shift = ev.shiftKey }
  else
    local hit = pickAt(ev.x, ev.y)
    if ev.altKey or S.paintTool == "picker" then
      if hit then pickColor(hit) end
      return
    end
    if S.paintTool == "fill" then
      if hit then fillAt(hit) end
      return
    end
    beginStroke()
    if hit then paintDab(hit) end
    S.stroke.lastX, S.stroke.lastY = ev.x, ev.y
    S.drag = { kind = "paint" }
    repaint()
  end
end

local function onMouseMove(ev)
  S.hover = pickAt(ev.x, ev.y) or {}
  S.hover.mx, S.hover.my = ev.x, ev.y
  if not S.mesh then return end

  if S.modal then updateModal(ev.x, ev.y, ev.ctrlKey); return end

  local d = S.drag
  if d and d.kind == "orbit" then
    S.cam.yaw = S.cam.yaw - (ev.x - d.x) * 0.01
    S.cam.pitch = max(-1.55, min(1.55, S.cam.pitch + (ev.y - d.y) * 0.01))
    d.x, d.y = ev.x, ev.y
    repaint()
  elseif d and d.kind == "pan" then
    local V = S.V or R.setup(S.cam, S.B.w, S.B.h)
    local upp = R.unitsPerPixel(V, S.cam.dist) / S.pixelScale
    local dx, dy = (ev.x - d.x) * upp, (ev.y - d.y) * upp
    local t = S.cam.target
    S.cam.target = { t[1] - V.r[1]*dx + V.u[1]*dy, t[2] - V.r[2]*dx + V.u[2]*dy, t[3] - V.r[3]*dx + V.u[3]*dy }
    d.x, d.y = ev.x, ev.y
    repaint()
  elseif d and d.kind == "box" then
    d.x1, d.y1 = ev.x, ev.y
    if abs(d.x1 - d.x0) + abs(d.y1 - d.y0) > 3 then d.moved = true end
    S.dlg:repaint()
  elseif d and d.kind == "paint" and S.stroke then
    paintLine(S.stroke.lastX, S.stroke.lastY, ev.x, ev.y)
    S.stroke.lastX, S.stroke.lastY = ev.x, ev.y
    repaint()
  elseif S.tool == "paint" then
    repaint() -- brush preview follows the mouse
  end
end

local function onMouseUp(ev)
  local d = S.drag
  S.drag = nil
  if not d or not S.mesh then return end
  if d.kind == "box" then
    if d.moved then boxSelect(d, d.shift) else clickSelect(ev.x, ev.y, d.shift) end
  elseif d.kind == "paint" then
    endStroke()
  end
  repaint()
end

local function onWheel(ev)
  local dy = ev.deltaY or 0
  if ev.ctrlKey or ev.metaKey then
    S.brush = max(1, min(16, S.brush + (dy > 0 and -1 or 1)))
    pcall(function() S.dlg:modify { id = "brush", value = S.brush } end)
  else
    S.cam.dist = max(2, min(2000, S.cam.dist * (dy > 0 and 1.12 or 1 / 1.12)))
  end
  repaint()
end

local function keyName(ev)
  local code = ev.code or ""
  local k = code:match("^Key(%a)$")
  if k then return k:lower() end
  local dgt = code:match("^Digit(%d)$") or code:match("^Numpad(%d)$")
  if dgt then return dgt end
  if code ~= "" then return code:lower() end
  return (ev.key or ""):lower()
end

local function onKeyDown(ev)
  local k = keyName(ev)
  local ctrl = ev.ctrlKey or ev.metaKey
  local handled = true

  if k == "space" then S.space = true
  elseif S.modal then
    if k == "x" or k == "y" or k == "z" then setModalAxis(k)
    elseif k == "escape" then cancelModal()
    elseif k == "enter" or k == "return" or k == "numpadenter" then confirmModal()
    else handled = false end
  elseif ctrl and k == "z" then if ev.shiftKey then redo() else undo() end
  elseif ctrl and k == "y" then redo()
  elseif k == "tab" then setTool(S.tool == "model" and "paint" or "model")
  elseif k == "1" then if ctrl then setView(180, 0) else setView(0, 0) end
  elseif k == "3" then if ctrl then setView(-90, 0) else setView(90, 0) end
  elseif k == "7" then if ctrl then setView(0, -89.9) else setView(0, 89.9) end
  elseif k == "5" then S.cam.ortho = not S.cam.ortho; repaint()
  elseif k == "home" or k == "period" or k == "numpaddecimal" then frameModel(); repaint()
  elseif S.tool == "model" then
    if k == "g" then startModal("grab", { label = "Move" })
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
    elseif k == "q" then setSelMode(S.sel.mode == "vert" and "face" or "vert")
    elseif k == "z" then S.xray = not S.xray; repaint()
    else handled = false end
  else -- paint tool keys (same letters as Aseprite)
    if k == "b" then setPaintTool("pencil")
    elseif k == "e" then setPaintTool("eraser")
    elseif k == "g" then setPaintTool("fill")
    elseif k == "i" then setPaintTool("picker")
    elseif k == "bracketleft" then S.brush = max(1, S.brush - 1); repaint()
    elseif k == "bracketright" then S.brush = min(16, S.brush + 1); repaint()
    elseif k == "z" then S.xray = not S.xray; repaint()
    else handled = false end
  end
  if handled then pcall(function() ev:stopPropagation() end) end
end

local function onKeyUp(ev)
  if keyName(ev) == "space" then S.space = false end
end

-------------------------------------------------------------------------------
-- help
-------------------------------------------------------------------------------
local HELP = {
  "MOUSE   right/middle drag or Space+drag = orbit · +Shift = pan · wheel = zoom",
  "VIEW    1 front · 3 right · 7 top (Ctrl = opposite) · 5 persp/ortho · Home frame · Z x-ray",
  "MODEL   click / drag box select (Shift adds) · Q vertex/face · A all · L linked",
  "        G move · R rotate · S scale  (then X/Y/Z, click OK, Esc cancel, Ctrl no snap)",
  "        E extrude · Shift+D duplicate · X delete · M merge · F make face · N flip",
  "        Shift+A add cube · U unwrap new faces",
  "PAINT   Tab switch tool · B pencil · E eraser · G fill · I / Alt+click pick color",
  "        Ctrl+wheel or [ ] brush size · paints on the active layer and frame",
  "UNDO    Ctrl+Z / Ctrl+Shift+Z (shared with Aseprite)",
  "The texture is the sprite itself: you can also draw on it in the normal canvas.",
}

local function showHelp()
  local d = Dialog { title = "Pixel 3D keys" }
  for _, l in ipairs(HELP) do d:label { text = l }; d:newrow() end
  d:button { text = "OK" }
  d:show { wait = false }
end

-------------------------------------------------------------------------------
-- open / close
-------------------------------------------------------------------------------
function Panel.close()
  if not S then return end
  local st = S
  pcall(function() if st.siteListener then app.events:off(st.siteListener) end end)
  pcall(function() if st.sprite and st.spriteListener then st.sprite.events:off(st.spriteListener) end end)
  S = nil
  pcall(function() st.dlg:close() end)
end

function Panel.open()
  if S then
    attachSprite(app.sprite)
    return
  end
  S = {
    tool = "model", paintTool = "pencil", brush = 1,
    pixelScale = 3, shading = true, xray = false, grid = true, snap = true,
    primSize = 16, gap = 2,
    cam = R.newCamera(), sel = emptySel("vert"),
    dirty = true, texDirty = true, cw = 480, ch = 360,
  }
  local dlg = Dialog {
    title = "Pixel 3D",
    onclose = function()
      if S then
        local st = S
        pcall(function() if st.siteListener then app.events:off(st.siteListener) end end)
        pcall(function() if st.sprite and st.spriteListener then st.sprite.events:off(st.spriteListener) end end)
        S = nil
      end
    end,
  }
  S.dlg = dlg

  dlg:button { text = "New model", onclick = safe(function() Panel.newModelDialog() end) }
  dlg:button { text = "Use this sprite", onclick = safe(convertSprite) }
  dlg:button { text = "?", onclick = safe(showHelp) }
  dlg:newrow()
  dlg:check { id = "tool_model", text = "Model", selected = true, onclick = safe(function() setTool("model") end) }
  dlg:check { id = "tool_paint", text = "Paint", selected = false, onclick = safe(function() setTool("paint") end) }
  dlg:button { text = "Vertex", onclick = safe(function() setSelMode("vert") end) }
  dlg:button { text = "Face", onclick = safe(function() setSelMode("face") end) }

  dlg:canvas {
    id = "view", width = 480, height = 360, autoscaling = true, focus = true,
    onpaint = safe(onPaint),
    onmousedown = safe(onMouseDown),
    onmousemove = safe(onMouseMove),
    onmouseup = safe(onMouseUp),
    onwheel = safe(onWheel),
    onkeydown = safe(onKeyDown),
    onkeyup = safe(onKeyUp),
  }

  dlg:separator { text = "Model" }
  dlg:button { text = "+Cube", onclick = safe(function() opAddPrimitive("cube") end) }
  dlg:button { text = "+Plane", onclick = safe(function() opAddPrimitive("plane") end) }
  dlg:button { text = "+Cylinder", onclick = safe(function() opAddPrimitive("cylinder") end) }
  dlg:number { id = "psize", text = "16", decimals = 0,
    onchange = safe(function() S.primSize = max(1, floor(tonumber(dlg.data.psize) or 16)) end) }
  dlg:newrow()
  dlg:button { text = "Move G", onclick = safe(function() startModal("grab", { label = "Move" }) end) }
  dlg:button { text = "Rotate R", onclick = safe(function() startModal("rotate", { label = "Rotate" }) end) }
  dlg:button { text = "Scale S", onclick = safe(function() startModal("scale", { label = "Scale" }) end) }
  dlg:button { text = "Extrude E", onclick = safe(opExtrude) }
  dlg:newrow()
  dlg:button { text = "Delete X", onclick = safe(opDelete) }
  dlg:button { text = "Merge M", onclick = safe(opMerge) }
  dlg:button { text = "Face F", onclick = safe(opMakeFace) }
  dlg:button { text = "Flip N", onclick = safe(opFlip) }
  dlg:newrow()
  dlg:button { text = "Unwrap new U", onclick = safe(function() opUnwrap("smart") end) }
  dlg:button { text = "Repack all", onclick = safe(function() opUnwrap("all") end) }

  dlg:separator { text = "Paint" }
  dlg:button { text = "Pencil B", onclick = safe(function() setPaintTool("pencil") end) }
  dlg:button { text = "Eraser E", onclick = safe(function() setPaintTool("eraser") end) }
  dlg:button { text = "Fill G", onclick = safe(function() setPaintTool("fill") end) }
  dlg:button { text = "Pick I", onclick = safe(function() setPaintTool("picker") end) }
  dlg:newrow()
  dlg:slider { id = "brush", label = "Brush", min = 1, max = 16, value = 1,
    onchange = safe(function() S.brush = dlg.data.brush; repaint() end) }

  dlg:separator { text = "View" }
  dlg:button { text = "Front", onclick = safe(function() setView(0, 0) end) }
  dlg:button { text = "Right", onclick = safe(function() setView(90, 0) end) }
  dlg:button { text = "Top", onclick = safe(function() setView(0, 89.9) end) }
  dlg:button { text = "Frame", onclick = safe(function() frameModel(); repaint() end) }
  dlg:button { text = "Persp/Ortho", onclick = safe(function() S.cam.ortho = not S.cam.ortho; repaint() end) }
  dlg:newrow()
  dlg:check { id = "shading", text = "Shading", selected = true, onclick = safe(function() S.shading = dlg.data.shading; repaint() end) }
  dlg:check { id = "xray", text = "X-ray", selected = false, onclick = safe(function() S.xray = dlg.data.xray; repaint() end) }
  dlg:check { id = "grid", text = "Grid", selected = true, onclick = safe(function() S.grid = dlg.data.grid; repaint() end) }
  dlg:check { id = "snap", text = "Snap", selected = true, onclick = safe(function() S.snap = dlg.data.snap end) }
  dlg:newrow()
  dlg:slider { id = "pscale", label = "Pixel size", min = 1, max = 8, value = 3,
    onchange = safe(function() S.pixelScale = dlg.data.pscale; S.B = nil; repaint() end) }

  dlg:separator()
  dlg:button { text = "Snapshot to sprite", onclick = safe(snapshot) }
  dlg:button { text = "Export OBJ", onclick = safe(exportOBJ) }
  dlg:button { text = "Undo", onclick = safe(undo) }
  dlg:button { text = "Redo", onclick = safe(redo) }
  dlg:newrow()
  dlg:label { id = "status", text = "Right-drag to orbit · ? for keys" }

  S.siteListener = app.events:on("sitechange", safe(onSiteChange))
  dlg:show { wait = false }
  attachSprite(app.sprite)
  if S and S.mesh then frameModel() end
  repaint()
end

function Panel.init(meshLib, renderLib)
  M, R = meshLib, renderLib
  V3 = M.vec
end

-- for tests
Panel._state = function() return S end
Panel._t = function() return { onPaint=onPaint, down=onMouseDown, move=onMouseMove, up=onMouseUp, key=onKeyDown, wheel=onWheel, extrude=opExtrude, unwrap=opUnwrap, setTool=setTool, setSelMode=setSelMode, confirm=confirmModal, add=opAddPrimitive, snapshot=snapshot, buildModel=buildModel, attach=attachSprite } end

return Panel
