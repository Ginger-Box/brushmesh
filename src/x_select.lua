-- Pixel selection on the model. There is only one selection: the sprite's own,
-- so what is selected here is selected on the flat canvas, for Aseprite's
-- commands too, and the other way round. Also moving, copying and pasting
-- pixels over the surface.
return function(X)

local E = X.E
local M, R = X.M, X.R
local floor, abs, max, min = math.floor, math.abs, math.max, math.min
local function S() return E.S() end
local OBJ = 2^32

-------------------------------------------------------------------------------
-- the selection: s.pxSel = { cells = { [y * 65536 + x] = true } or nil, id }
-------------------------------------------------------------------------------
local nextId = 0
local function state()
  local s = S()
  local st = s.pxSel
  if not st or st.sprite ~= s.sprite then
    nextId = nextId + 1
    st = { sprite = s.sprite, dirty = true, id = nextId, n = 0, changes = 0 }
    s.pxSel = st
  end
  return st
end

local function store(st, cells, n, b)
  nextId = nextId + 1
  st.cells, st.n, st.id, st.faces = cells, n, nextId, nil
  st.b = b
end

local function readSel()
  local st = state()
  local spr = st.sprite
  if not st.dirty then return st end
  st.dirty = false
  local sel = spr.selection
  if sel.isEmpty then
    if st.cells then store(st, nil, 0) end
    st.b = nil
    return st
  end
  local b = sel.bounds
  local cells, n, same = {}, 0, st.cells ~= nil
  local old = st.cells or {}
  for y = max(0, b.y), min(spr.height, b.y + b.height) - 1 do
    for x = max(0, b.x), min(spr.width, b.x + b.width) - 1 do
      if sel:contains(x, y) then
        local k = y * 65536 + x
        cells[k] = true; n = n + 1
        if not old[k] then same = false end
      end
    end
  end
  if not same or n ~= st.n then store(st, cells, n) end
  st.b = b
  return st
end

-- the selected texels, nil when nothing is selected
function X.selCells() return S().sprite and readSel().cells or nil end
function X.selId() return S().sprite and readSel().id or 0 end

X.on("change", function()
  local s = S()
  local st = s.pxSel
  if not st then return end
  st.changes = st.changes + 1
  if not s.busy then st.dirty = true end
end)
X.on("commit", function() if S().pxSel then S().pxSel.dirty = true end end)

-- Aseprite does not tell everything: compare the box now and then
local function checkSel()
  local s = S()
  local st = state()
  local ok, b, e = pcall(function() local q = s.sprite.selection; return q.bounds, q.isEmpty end)
  if not ok then return end
  if e then if st.cells then st.dirty = true end
  elseif not st.b or st.b.x ~= b.x or st.b.y ~= b.y or st.b.width ~= b.width or st.b.height ~= b.height then st.dirty = true end
end

-- the selection as one of Aseprite's
local function toSelection(cells)
  local rows = {}
  for k in pairs(cells) do
    local y = k // 65536
    local r = rows[y]
    if not r then r = {}; rows[y] = r end
    r[#r+1] = k % 65536
  end
  local sel = Selection()
  for y, r in pairs(rows) do
    table.sort(r)
    local a = r[1]
    for i = 1, #r do
      if r[i + 1] ~= r[i] + 1 then sel:add(Rectangle(a, y, r[i] - a + 1, 1)); a = r[i + 1] end
    end
  end
  return sel
end

-- makes these texels the selection (nil or {} = none), one undo step
function X.setPixelSel(cells, label)
  local s = S()
  local st = readSel()
  if cells and not next(cells) then cells = nil end
  local n, same = 0, true
  for k in pairs(cells or {}) do n = n + 1; if not (st.cells and st.cells[k]) then same = false end end
  if same and n == st.n then return false end
  if app.sprite ~= s.sprite then error("switch to the model's tab first", 0) end
  local was = s.busy
  s.busy = true
  local ok, err = pcall(app.transaction, label or "Select on Model", function()
    if cells then s.sprite.selection = toSelection(cells) else s.sprite.selection:deselect() end
  end)
  s.busy = was
  if not ok then error(err, 0) end
  store(st, cells, n, cells and s.sprite.selection.bounds or nil)
  st.dirty = false
  if cells then X.followSel() end
  if not was then pcall(app.refresh) end
  E.requestPaint()
  return true
end

-- faces with selected texels: { [fi] = { key, ... } }, stacked ones too
function X.selFaces()
  local s = S()
  local st = readSel()
  local c = st.faces
  if c and c.mesh == s.mesh and c.rev == s.rev then return c.list end
  local list = {}
  if st.cells then
    for fi, f in ipairs(s.mesh.faces) do
      if f.uv then
        local l
        for k in pairs(X.faceCells(fi)) do
          if st.cells[k] then l = l or {}; l[#l+1] = k end
        end
        list[fi] = l
      end
    end
  end
  st.faces = { mesh = s.mesh, rev = s.rev, list = list }
  return list
end

-- Aseprite's commands work on the active layer: make it one with selected pixels
function X.followSel()
  local s = S()
  local n = {}
  for fi, l in pairs(X.selFaces()) do local o = s.mesh.faces[fi].o; n[o] = (n[o] or 0) + #l end
  if s.active and n[s.active] or not next(n) then return end
  local best
  for o, k in pairs(n) do if not best or k > n[best] or (k == n[best] and o < best) then best = o end end
  s.active = best
  s.objSel = { [best] = true }
end

-------------------------------------------------------------------------------
-- the mask: all painting stays inside the selection
-------------------------------------------------------------------------------
local PUT_MSG = "Click puts the pixels down"
local can0 = X.canTexel
function X.canTexel(fi, x, y)
  if not can0(fi, x, y) then return false end
  local s = S()
  if s.pxFree then return true end
  local st = s.pxSel
  if not st or st.dirty or st.sprite ~= s.sprite then st = readSel() end
  local c = st.cells
  return c == nil or c[y * 65536 + x] == true
end

local note0 = X.maskNote
function X.maskNote(hit)
  if hit and hit.face and not X.canPaint(hit.face) then return note0(hit) end
  E.say("Only the selected pixels take paint (Esc selects nothing)")
end

-------------------------------------------------------------------------------
-- outline
-------------------------------------------------------------------------------
local BLACK, WHITE = Color { r = 0, g = 0, b = 0 }, Color { r = 255, g = 255, b = 255 }
local function drawSelection(gc, vx, vy)
  local s = S()
  if s.float and s.float.hit then return end
  local t = s.pxTemp                -- while selecting: the result so far
  local st = readSel()
  local cells = st.cells
  if t then cells = t.cells end
  if not cells or not s.tex then return end
  local id = t and t.id or st.id
  local c = s.pxLines
  if not c or c.id ~= id or c.view ~= s.O then
    local tw = s.tex.w
    local faces = t and s.B.fbox or X.selFaces()
    -- texel index -> selected
    local on = c and c.id == id and c.tw == tw and c.on
    if not on then
      on = {}
      for k in pairs(cells) do on[(k // 65536) * tw + k % 65536] = true end
    end
    c = { id = id, view = s.O, tw = tw, on = on, border = X.texelBorder(faces, function() return on end) }
    s.pxLines = c
  end
  X.drawBorder(gc, vx, vy, c.border, BLACK, WHITE)
end

-------------------------------------------------------------------------------
-- choosing texels
-------------------------------------------------------------------------------
local function op(ev) return ev.shiftKey and ev.altKey and "and" or ev.shiftKey and "add" or ev.altKey and "sub" or "new" end

function X.combineSel(base, cells, how)
  if how == "new" then return cells end
  local out = {}
  if how == "and" then
    for k in pairs(cells) do if base and base[k] then out[k] = true end end
    return out
  end
  for k in pairs(base or {}) do out[k] = true end
  for k in pairs(cells) do out[k] = how == "add" or nil end
  return out
end

local function temp(cells)
  nextId = nextId + 1
  S().pxTemp = { cells = cells, id = nextId }
end

local function count(n) return n .. (n == 1 and " pixel" or " pixels") .. " selected" end
local function done(cells)
  S().pxTemp = nil
  if X.setPixelSel(cells) then
    local n = readSel().n
    E.say(n > 0 and count(n) or "Nothing selected")
  end
end

-- the texels of a rectangle on face fi's plane, continuing over the edges
function X.rectCells(fi, ax, ay, bx, by)
  local x0, y0, x1, y1 = min(ax, bx), min(ay, by), max(ax, bx) + 1, max(ay, by) + 1
  local out = {}
  X.unfoldAround(fi, function(gi, Q)
    local r = M.uvRect(S().mesh.faces[gi])
    -- the rectangle on gi's part of the texture (Q turns or mirrors: transpose = inverse)
    local bx0, by0, bx1, by1 = math.huge, math.huge, -math.huge, -math.huge
    for i = 0, 3 do
      local x, y = (i % 2 == 0 and x0 or x1) - Q[5], (i < 2 and y0 or y1) - Q[6]
      local u, v = Q[1] * x + Q[3] * y, Q[2] * x + Q[4] * y
      bx0, by0, bx1, by1 = min(bx0, u), min(by0, v), max(bx1, u), max(by1, v)
    end
    local cells
    local hit = gi == fi
    for y = max(r.y, floor(by0)), min(r.y + r.h - 1, floor(by1)) do
      for x = max(r.x, floor(bx0)), min(r.x + r.w - 1, floor(bx1)) do
        local px, py = Q[1] * (x + 0.5) + Q[2] * (y + 0.5) + Q[5] + 1e-6, Q[3] * (x + 0.5) + Q[4] * (y + 0.5) + Q[6] + 1e-6
        if px >= x0 and px < x1 and py >= y0 and py < y1 then
          cells = cells or X.faceCells(gi)
          local k = y * 65536 + x
          if cells[k] then out[k] = true; hit = true end
        end
      end
    end
    return hit
  end)
  return out
end

-- the texels you see whose middle lies inside a shape on the screen
-- (box in view units, inside(x, y) -> bool)
function X.screenCells(x0, y0, x1, y1, inside)
  local s = S()
  local B, V, ps = s.B, s.V, s.ps
  local mesh = X.displayMesh()
  local out = {}
  for fi, fb in pairs(B.fbox) do
    local f = mesh.faces[fi]
    if f and f.uv and fb[1] * ps <= x1 and (fb[3] + 1) * ps >= x0 and fb[2] * ps <= y1 and (fb[4] + 1) * ps >= y0 then
      local fr = M.faceFrame(mesh, f)
      for k in pairs(fr and X.faceCells(fi) or {}) do
        local bx, by = R.project(V, M.frameToWorld(fr, k % 65536 + 0.5, k // 65536 + 0.5))
        if bx and inside(bx * ps, by * ps) then
          -- not behind something
          local cx, cy = floor(bx), floor(by)
          for yy = max(0, cy - 1), min(B.h - 1, cy + 1) do
            for xx = max(0, cx - 1), min(B.w - 1, cx + 1) do
              if B.face[yy * B.w + xx + 1] == fi then out[k] = true end
            end
          end
        end
      end
    end
  end
  return out
end

local function pixAt(fi, x, y)
  local t = E.texFor(fi)
  local v = t.pix[y * t.w + x + 1] or 0
  return (v >> 24) == 0 and 0 or v
end

-- connected texels of one color, over all edges of the object
function X.wandCells(hit, everywhere)
  local s = S()
  local mesh = s.mesh
  local target = pixAt(hit.face, hit.tx, hit.ty)
  local out = {}
  if everywhere then
    local o = mesh.faces[hit.face].o
    for fi, f in ipairs(mesh.faces) do
      if f.o == o and f.uv then
        for k in pairs(X.faceCells(fi)) do if pixAt(fi, k % 65536, k // 65536) == target then out[k] = true end end
      end
    end
    return out
  end
  local folds, seen = X.meshCache("folds"), {}
  local stack = { hit.tx, hit.ty, hit.face }
  while #stack > 0 do
    local n = #stack
    local x, y, fi = stack[n - 2], stack[n - 1], stack[n]
    stack[n], stack[n - 1], stack[n - 2] = nil, nil, nil
    local k = y * 65536 + x
    local sf = seen[fi]
    if not sf then sf = {}; seen[fi] = sf end
    if not sf[k] and x >= 0 and y >= 0 then
      sf[k] = true
      if X.faceCells(fi)[k] then
        if pixAt(fi, x, y) == target then
          out[k] = true
          n = #stack
          stack[n+1], stack[n+2], stack[n+3], stack[n+4], stack[n+5], stack[n+6] = x + 1, y, fi, x - 1, y, fi
          stack[n+7], stack[n+8], stack[n+9], stack[n+10], stack[n+11], stack[n+12] = x, y + 1, fi, x, y - 1, fi
        end
      else
        -- just past an edge: the same place on the face folded out there
        local fl = folds[fi]
        if not fl then
          fl = {}
          for _, e in ipairs(X.faceNeighbours(fi)) do
            local A = X.foldOver(fi, e)
            if A then fl[#fl+1] = { e.gi, A } end
          end
          folds[fi] = fl
        end
        for _, t in ipairs(fl) do
          local A = t[2]
          local px, py = x + 0.5 - A[5], y + 0.5 - A[6]
          local gx, gy = floor(A[1] * px + A[3] * py + 1e-6), floor(A[2] * px + A[4] * py + 1e-6)
          if gx >= 0 and gy >= 0 and X.faceCells(t[1])[gy * 65536 + gx] then
            n = #stack
            stack[n+1], stack[n+2], stack[n+3] = gx, gy, t[1]
          end
        end
      end
    end
  end
  return out
end

local function cellsOf(faces)
  local out = {}
  for fi in pairs(faces) do for k in pairs(X.faceCells(fi)) do out[k] = true end end
  return out
end

local function objectFaces(o)
  local out = {}
  for fi, f in ipairs(S().mesh.faces) do if f.o == o and f.uv then out[fi] = true end end
  return out
end

local function sameSet(a, b)
  for k in pairs(a) do if b[k] == nil then return false end end
  for k in pairs(b) do if a[k] == nil then return false end end
  return true
end

-- a click with the wand or the face tool; the same click again takes more
local function clickArea(tool, ev, lx, ly)
  local s = S()
  local hit = E.pickAt(lx, ly)
  if not (hit and hit.tx) then if op(ev) == "new" then done(nil) end return end
  local how = op(ev)
  local st = readSel()
  local ag = s.pxAgain
  local level, base = 1, st.cells
  if ag and ag.tool == tool and ag.id == st.id and ag.how == how and ag.mesh == s.mesh and ag.face == hit.face
    and (tool == "selface" or (ag.tx == hit.tx and ag.ty == hit.ty)) then
    level, base = ag.level + 1, ag.base
  end
  local cells, text
  if tool == "wand" then
    cells = X.wandCells(hit, level > 1)
    text = level > 1 and "everywhere on this object" or "click again: everywhere on this object"
  else
    local sets = { { [hit.face] = true }, X.flatPatch(hit.face), objectFaces(s.mesh.faces[hit.face].o) }
    if sameSet(sets[1], sets[2]) then table.remove(sets, 1) end
    level = min(level, #sets)
    cells = cellsOf(sets[level])
    text = level == #sets and "the whole object" or #sets == 3 and level == 1 and "click again: the whole flat side" or "click again: the whole object"
  end
  X.setPixelSel(X.combineSel(base, cells, how))
  st = readSel()
  E.say(count(st.n) .. " - " .. text)
  s.pxAgain = { tool = tool, id = st.id, how = how, mesh = s.mesh, face = hit.face, tx = hit.tx, ty = hit.ty, level = level, base = base }
end

-------------------------------------------------------------------------------
-- pixels in the hand: s.float = { pts = { {x, y, color}, ... } seen upright
-- from the grabbed pixel, src = texels they were cut from, restore = what the
-- last move had covered }
-------------------------------------------------------------------------------
-- Copying uses Aseprite's own Copy command, and pasting what was copied on the
-- model the picture kept here: a script that touches the clipboard itself makes
-- Aseprite ask the user. It is only read for something copied elsewhere (the
-- command is seen in x_keys.lua).
X.clip = {
  get = function()
    if X.clip.own and not X.clip.outside then return X.clip.own end
    local ok, img, sel = pcall(function()
      local c = app.clipboard.content
      return c and c.image or app.clipboard.image, c and c.selection
    end)
    if ok and img then return img, sel end
    return X.clip.own
  end,
  set = function(img)
    X.clip.own, X.clip.outside = img, nil
    X.clip.busy = true
    pcall(function() app.command.Copy() end)
    X.clip.busy = nil
  end,
}

local function reader(live)
  if live then return function(x, y, fi) return X.getTexel(x, y, fi) end end
  return function(x, y, fi) local t = E.texFor(fi); return t.pix[y * t.w + x + 1] or 0 end
end

-- lifts the selected texels connected with face fi, seen from texel (tx, ty)
function X.liftPixels(fi, tx, ty, read)
  local sel = X.selFaces()
  local ax = X.faceAxes(fi)
  local owner, col, src = {}, {}, {}
  X.unfoldAround(fi, function(gi, Q)
    local l = sel[gi]
    if l then
      local set = {}
      for _, k in ipairs(l) do set[k] = true end
      local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
      for _, k in ipairs(l) do
        local x, y = k % 65536 + 0.5, k // 65536 + 0.5
        local px, py = Q[1] * x + Q[2] * y + Q[5], Q[3] * x + Q[4] * y + Q[6]
        x0, y0, x1, y1 = min(x0, px), min(y0, py), max(x1, px), max(y1, py)
      end
      -- from the flat picture back to the face, so that no holes appear
      for py = floor(y0 - 0.5), floor(y1 + 0.5) do
        for px = floor(x0 - 0.5), floor(x1 + 0.5) do
          local pk = py * OBJ + px
          if not owner[pk] then
            local qx, qy = px + 0.5 - Q[5], py + 0.5 - Q[6]
            local x, y = floor(Q[1] * qx + Q[3] * qy + 1e-6), floor(Q[2] * qx + Q[4] * qy + 1e-6)
            if set[y * 65536 + x] then
              owner[pk] = gi
              col[#col+1] = { px, py, read(x, y, gi) }
            end
          end
        end
      end
      for _, k in ipairs(l) do
        local x, y = k % 65536, k // 65536
        local px = floor(Q[1] * (x+0.5) + Q[2] * (y+0.5) + Q[5] + 1e-6)
        local py = floor(Q[3] * (x+0.5) + Q[4] * (y+0.5) + Q[6] + 1e-6)
        if owner[py * OBJ + px] == gi then src[#src+1] = { x, y, gi } end
      end
    end
    return true
  end, true)
  local pts = {}
  for _, c in ipairs(col) do
    local dx, dy = c[1] - tx, c[2] - ty
    pts[#pts+1] = { ax[1] * dx + ax[2] * dy, ax[3] * dx + ax[4] * dy, c[3] }
  end
  return pts, src
end

-- everything a float changes when it is put down at a hit:
-- { [key] = { x, y, fi, value, old } } and the texels it lands on
local function plan(fl, hit, read)
  local s = S()
  local out, landed = {}, {}
  local cells
  local function change(x, y, fi, fn)
    cells = X.faceCells(fi)
    if not cells[y * 65536 + x] or not X.canPaint(fi) then return end
    local k = s.mesh.faces[fi].o * OBJ + y * 65536 + x
    local e = out[k]
    if not e then local v = read(x, y, fi); e = { x, y, fi, v, v }; out[k] = e end
    e[4] = fn(e[4], e)
  end
  for _, r in ipairs(fl.restore or {}) do change(r[1], r[2], r[3], function(_, e) e[5] = r[4]; return r[4] end) end
  X.withStroke(function()
    -- both mirrored halves selected: each moves by itself
    local each = X.eachPainted
    if fl.src and (s.mirror or s.alike) then
      local own = {}
      for _, p in ipairs(fl.src) do own[p[2] * 65536 + p[1]] = true end
      for _, p in ipairs(fl.src) do
        for _, t in ipairs(X.twins(p[1], p[2], p[3]) or {}) do
          if own[t[2] * 65536 + t[1]] then each = function(x, y, fi, fn) fn(x, y, fi) end end
        end
      end
    end
    for _, p in ipairs(fl.src or {}) do
      if not fl.copy then each(p[1], p[2], p[3], function(x, y, fi) change(x, y, fi, function() return 0 end) end) end
    end
    if not hit then return end
    local ax = X.faceAxes(hit.face)
    local pts = {}
    for i, p in ipairs(fl.pts) do
      pts[i] = { hit.tx + ax[1] * p[1] + ax[3] * p[2], hit.ty + ax[2] * p[1] + ax[4] * p[2], p[3] }
    end
    for _, p in ipairs(X.spreadTexels(hit.face, pts, fl.src ~= nil)) do
      landed[p[2] * 65536 + p[1]] = true
      if (p[3] >> 24) & 0xff > 0 then
        each(p[1], p[2], p[4], function(x, y, fi) change(x, y, fi, function(d) return X.over(d, p[3]) end) end)
      end
    end
  end)
  return out, landed
end

local function dropFloat(text)
  local s = S()
  if not s.float then return end
  if s.float.back and s.paintTool == "movepix" then s.paintTool = s.float.back end
  s.float = nil
  if text then E.say(text) end
  E.requestPaint()
end

-- puts the pixels down: one undo step, together with the selection
function X.placePixels(fl, hit, label)
  local s = S()
  if fl.src and not fl.copy and X.anyClosed(fl.src) then return end
  local st = readSel()
  local before = st.cells
  s.pxFree = true
  local ok, err = pcall(function()
    app.transaction(label, function()
      E.beginStroke()
      s.stroke.raw = true
      local todo, landed = plan(fl, hit, reader(true))
      local changed, restore = {}, {}
      for _, e in pairs(todo) do
        restore[#restore+1] = { e[1], e[2], e[3], e[5] }
        if X.getTexel(e[1], e[2], e[3]) ~= e[4] then X.putTexel(e[1], e[2], e[4], e[3], changed) end
      end
      E.endStroke()
      if hit then
        local cells = {}
        if fl.src and not fl.copy then
          -- selected pixels that were not part of the move stay selected
          for k in pairs(before or {}) do cells[k] = true end
          for _, p in ipairs(fl.src) do cells[p[2] * 65536 + p[1]] = nil end
          for _, k in ipairs(fl.was or {}) do cells[k] = nil end
        end
        local was = {}
        for k in pairs(landed) do cells[k] = true; was[#was+1] = k end
        X.setPixelSel(cells, label)
        -- the next move starts from what lay under these pixels
        if not fl.stamp then
          s.pxLast = { pts = fl.pts, src = fl.src or {}, copy = fl.copy, restore = restore, hit = hit, was = was, pasted = fl.src == nil }
        end
      end
    end)
  end)
  s.pxFree, s.stroke = nil, nil
  if not ok then s.busy = false; s.texDirty = true; E.sceneChanged(); error(err, 0) end
  if s.pxLast then
    s.pxLast.id, s.pxLast.changes, s.pxLast.mesh, s.pxLast.rev, s.pxLast.frame = readSel().id, st.changes, s.mesh, s.rev, X.curFrame()
  end
end

-- the pixels under `hit`, ready to move. What was moved last and not touched
-- since is taken up again, together with what it had covered.
function X.grabPixels(hit)
  local s = S()
  local st = readSel()
  local l = s.pxLast
  if l and l.id == st.id and l.changes == st.changes and l.mesh == s.mesh and l.rev == s.rev and l.frame == X.curFrame() then
    local x, y = X.texelSeenFrom(l.hit.face, hit.face, hit.tx, hit.ty)
    if x and (l.hit.face == hit.face or sameSet({ table.unpack(X.faceAxes(hit.face)) }, { table.unpack(X.faceAxes(l.hit.face)) }) and
      table.concat(X.faceAxes(hit.face)) == table.concat(X.faceAxes(l.hit.face))) then
      local ax = X.faceAxes(l.hit.face)
      local dx, dy = x - l.hit.tx, y - l.hit.ty
      local cx, cy = ax[1] * dx + ax[2] * dy, ax[3] * dx + ax[4] * dy
      local pts = {}
      for i, p in ipairs(l.pts) do pts[i] = { p[1] - cx, p[2] - cy, p[3] } end
      return { pts = pts, src = l.src, copy = l.copy, restore = l.restore, was = l.was, frame = l.frame }
    end
  end
  s.stroke = nil
  E.beginStroke()
  local ok, pts, src = pcall(X.liftPixels, hit.face, hit.tx, hit.ty, reader(true))
  s.stroke = nil
  if not ok then error(pts, 0) end
  return { pts = pts, src = src, frame = X.curFrame() }
end

-- a selected texel to hold on to: the one under the mouse, else one in the
-- middle of the face with the most of them
local function handle()
  local s = S()
  local st = readSel()
  if not st.cells then E.say("Select some pixels first: S, Q or W"); return nil end
  local h = s.hover
  if h and h.tx and st.cells[h.ty * 65536 + h.tx] then return { face = h.face, tx = h.tx, ty = h.ty } end
  local best, list
  for fi, l in pairs(X.selFaces()) do
    local vis = s.B and s.B.fbox[fi] and 1e6 or 0
    if not best or #l + vis > best[1] or (#l + vis == best[1] and fi < best[2]) then best, list = { #l + vis, fi }, l end
  end
  if not best then E.say("The selection is not on the model"); return nil end
  local sx, sy = 0, 0
  for _, k in ipairs(list) do sx = sx + k % 65536; sy = sy + k // 65536 end
  sx, sy = sx / #list, sy / #list
  local bk, bd
  for _, k in ipairs(list) do
    local d = (k % 65536 - sx) ^ 2 + (k // 65536 - sy) ^ 2
    if not bd or d < bd or (d == bd and k < bk) then bk, bd = k, d end
  end
  return { face = best[2], tx = bk % 65536, ty = bk // 65536 }
end

local function box(pts)
  local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
  for _, p in ipairs(pts) do x0, y0, x1, y1 = min(x0, p[1]), min(y0, p[2]), max(x1, p[1]), max(y1, p[2]) end
  return x0, y0, x1, y1
end

-- "cw", "ccw", "h", "v": turns the pixels in the hand around the grabbed one,
-- or the selected ones on the spot
local TURN = {
  cw = function(x, y) return -y, x end, ccw = function(x, y) return y, -x end,
  h = function(x, y) return -x, y end, v = function(x, y) return x, -y end,
}
function X.turnPixels(how)
  local s = S()
  local fl, hit = s.float, nil
  if not fl then
    hit = handle()
    if not hit then return end
    fl = X.grabPixels(hit)
  end
  if #fl.pts == 0 then E.say("Nothing to turn there"); return end
  local x0, y0, x1, y1 = box(fl.pts)
  local pts = {}
  for i, p in ipairs(fl.pts) do local x, y = TURN[how](p[1], p[2]); pts[i] = { x, y, p[3] } end
  local a0, b0, a1, b1 = box(pts)
  -- keep the middle where it was
  local mx, my = floor((x0 + x1 - a0 - a1) / 2), floor((y0 + y1 - b0 - b1) / 2)
  if hit or how == "h" or how == "v" then for _, p in ipairs(pts) do p[1], p[2] = p[1] + mx, p[2] + my end end
  fl.pts, fl.shown, fl.turned = pts, nil, true
  if hit then X.placePixels(fl, hit, (how == "h" or how == "v") and "Flip Pixels" or "Turn Pixels") end
  E.requestPaint()
end

function X.nudgePixels(dx, dy)
  local hit = handle()
  if not hit then return end
  local fl = X.grabPixels(hit)
  for i, p in ipairs(fl.pts) do fl.pts[i] = { p[1] + dx, p[2] + dy, p[3] } end
  X.placePixels(fl, hit, "Move Pixels")
end

function X.copyPixels(cut)
  local s = S()
  local hit = handle()
  if not hit then return end
  if cut and X.anyClosed({ { hit.tx, hit.ty, hit.face } }) then return end
  local pts, src, _
  local ok = pcall(function()
    E.beginStroke()
    pts, src = X.liftPixels(hit.face, hit.tx, hit.ty, reader(true))
  end)
  s.stroke = nil
  if not ok then
    if cut then X.faceLayer(hit.face) end           -- says why
    pts, src = X.liftPixels(hit.face, hit.tx, hit.ty, reader(false))
  end
  local x0, y0, x1, y1 = box(pts)
  local img = Image(x1 - x0 + 1, y1 - y0 + 1, ColorMode.RGB)
  for _, p in ipairs(pts) do img:drawPixel(p[1] - x0, p[2] - y0, p[3]) end
  X.clip.set(img)
  local all = 0
  local seen = {}
  for fi, l in pairs(X.selFaces()) do
    for _, k in ipairs(l) do
      local kk = s.mesh.faces[fi].o * OBJ + k
      if not seen[kk] then seen[kk] = true; all = all + 1 end
    end
  end
  local part = #src < all and " (only the connected part)" or ""
  if cut then
    X.placePixels({ pts = {}, src = src }, nil, "Cut Pixels")
    E.say("Cut " .. #pts .. " pixels" .. part)
  else E.say("Copied " .. #pts .. " pixels" .. part .. ", " .. X.K.mod .. "+V pastes them anywhere on the model") end
end

function X.pastePixels()
  local s = S()
  local img, sel = X.clip.get()
  if not img then E.say("Nothing to paste: copy some pixels first, in any sprite"); return end
  local pts = {}
  local w, h = img.width, img.height
  local cx, cy = (w - 1) // 2, (h - 1) // 2
  local mode, clear = img.colorMode, img.spec.transparentColor
  local pal = mode == ColorMode.INDEXED and s.sprite.palettes[1]
  if mode == ColorMode.TILEMAP then E.say("Tiles cannot be pasted on the model"); return end
  local b = sel and not sel.isEmpty and sel.bounds
  if b and (b.width ~= w or b.height ~= h) then b = nil end
  for y = 0, h - 1 do
    for x = 0, w - 1 do
      local c = img:getPixel(x, y)
      if pal then
        if c == clear or c >= #pal then c = 0 else c = pal:getColor(c).rgbaPixel end
      elseif mode == ColorMode.GRAY then
        local v = c & 0xff
        c = (((c >> 8) & 0xff) << 24) | (v << 16) | (v << 8) | v
      end
      if (c >> 24) & 0xff > 0 and (not b or sel:contains(b.x + x, b.y + y)) then pts[#pts+1] = { x - cx, y - cy, c } end
    end
  end
  if #pts == 0 then E.say("The copied pixels are all transparent"); return end
  if s.mode ~= "paint" then E.setMode("paint") end
  local back = s.float and s.float.back or s.paintTool
  s.paintTool = "movepix"
  s.float = { pts = pts, frame = X.curFrame(), back = back }
  E.say(PUT_MSG)
  E.requestPaint()
end

-- the selected texels as { x, y, face }, each once
local function selected()
  local s = S()
  local out, seen, hid = {}, {}, E.hiddenSet()
  for fi, l in pairs(X.selFaces()) do
    local o = s.mesh.faces[fi].o
    if not hid[o] then
      for _, k in ipairs(l) do
        local kk = o * OBJ + k
        if not seen[kk] then seen[kk] = true; out[#out+1] = { k % 65536, k // 65536, fi } end
      end
    end
  end
  return out
end

function X.fillPixels(clear)
  local s = S()
  if not readSel().cells then E.say("Select some pixels first: S, Q or W"); return end
  local list = selected()
  if #list == 0 then E.say("The selection is not on the visible model"); return end
  if X.anyClosed(list) then return end
  E.beginStroke()
  local v, changed = clear and 0 or app.fgColor.rgbaPixel, {}
  local was = s.paintTool
  s.paintTool = clear and "erase" or "fill"
  local ok, err = pcall(function() for _, p in ipairs(list) do E.strokePixel(p[1], p[2], v, changed, p[3]) end end)
  s.paintTool = was
  if not ok then error(err, 0) end
  E.endStroke()
end

function X.selectAllPixels()
  local s = S()
  if readSel().cells then done(nil); return end
  if #s.mesh.faces == 0 then E.say("The model is empty: add a shape first"); return end
  local all, hid = {}, E.hiddenSet()
  for fi, f in ipairs(s.mesh.faces) do if f.uv and not hid[f.o] then all[fi] = true end end
  done(cellsOf(all))
end

function X.invertPixels()
  local s = S()
  if #s.mesh.faces == 0 then E.say("The model is empty: add a shape first"); return end
  local sel, out, hid = readSel().cells or {}, {}, E.hiddenSet()
  for fi, f in ipairs(s.mesh.faces) do
    if f.uv and not hid[f.o] then for k in pairs(X.faceCells(fi)) do if not sel[k] then out[k] = true end end end
  end
  done(out)
end

-- the faces selected in Edit Mode as pixels
function X.selectEditFaces()
  local s = S()
  local fs = {}
  for fi in pairs(s.sel.faces) do if s.mesh.faces[fi] and s.mesh.faces[fi].uv then fs[fi] = true end end
  if not next(fs) then E.say("Select faces in Edit Mode (Tab, 3) first"); return end
  if s.mode ~= "paint" then E.setMode("paint") end
  done(cellsOf(fs))
end

-- one of Aseprite's color commands on every layer with selected pixels
function X.runOnSelection(name, params)
  local s = S()
  if #s.mesh.faces == 0 then E.say("The model is empty: add a shape first"); return end
  local layers, seen = {}, {}
  for fi in pairs(X.selFaces()) do
    local o = s.mesh.faces[fi].o
    if not seen[o] then
      seen[o] = true
      local l = X.activePaintLayer(o)
      if l and not X.layerClosed(l) then layers[#layers+1] = l end
    end
  end
  X.followSel()
  X.pushActiveLayer()
  if #layers > 1 then pcall(function() app.range.layers = layers end) end
  local ok, err = pcall(function() app.command[name](params) end)
  if #layers > 1 then pcall(function() app.range:clear() end); s.syncedActive = nil; X.pushActiveLayer() end
  if not ok then error(err, 0) end
  s.texDirty = true
  E.sceneChanged()
end

-------------------------------------------------------------------------------
-- tools
-------------------------------------------------------------------------------
-- (Alt belongs to these tools: noPick)
local drag        -- the gesture that runs
local function overSelection(hit) local c = X.selCells(); return hit and hit.tx and c and c[hit.ty * 65536 + hit.tx] end

local function startMove(ev, hit, copy)
  local s = S()
  s.float = X.grabPixels(hit)
  local fl = s.float
  if copy then
    -- the original stays where it is now
    fl.copy, fl.restore, fl.was = true, nil, nil
  end
  fl.drag, fl.from = true, hit
end

local function floatHit(fl)
  local h = S().hover
  if h and h.tx then fl.hit = { face = h.face, tx = h.tx, ty = h.ty } end
  return fl.hit
end

local function moveKey(k, shift)
  if not S().float then return false end
  if k == "r" then X.turnPixels(shift and "ccw" or "cw")
  elseif k == "h" then X.turnPixels("h")
  elseif k == "v" then X.turnPixels("v")
  else return false end
  return true
end

local function endMove(ev, lx, ly)
  local s = S()
  local fl = s.float
  if not fl then return end
  local hit = floatHit(fl)
  s.float = nil
  if s.msg == PUT_MSG then s.msg = nil end
  local f = fl.from
  if not hit or (hit.face == f.face and hit.tx == f.tx and hit.ty == f.ty and not fl.turned) then return end
  X.placePixels(fl, hit, fl.copy and "Copy Pixels" or "Move Pixels")
end

-- wraps a selecting tool: dragging what is selected moves it, as in Aseprite
local function selTool(def)
  local down, move, up = def.down, def.move, def.up
  def.noPick = true
  function def.down(ev, lx, ly)
    local s = S()
    local hit = E.pickAt(lx, ly)
    if op(ev) == "new" and not def.noMove and overSelection(hit) then
      drag = { kind = "move", x = lx, y = ly }
      startMove(ev, hit, false)
      return true
    end
    drag = { kind = "select", x = lx, y = ly, how = op(ev), base = X.selCells(), hit = hit and hit.tx and hit or nil }
    down(ev, lx, ly)
    return true
  end
  function def.move(ev, lx, ly)
    if not drag then return end
    if abs(lx - drag.x) + abs(ly - drag.y) > 3 then drag.moved = true end
    if drag.kind == "move" then
      if drag.moved then S().float.live = true end
      return
    end
    if move then move(ev, lx, ly) end
  end
  function def.up(ev, lx, ly)
    local d = drag
    drag = nil
    if not d then return end
    if d.kind == "move" then
      if not d.moved then S().float = nil end
      if d.moved then endMove(ev, lx, ly); return end
      -- a plain click inside the selection: what the tool does with a click
      drag = { kind = "select", x = lx, y = ly, how = "new", base = X.selCells(), hit = E.pickAt(lx, ly), click = true }
      down(ev, lx, ly)
      d = drag; drag = nil
    end
    if up then up(ev, lx, ly, d) end
    S().pxTemp = nil
  end
  function def.cancel() drag = nil; S().pxTemp, S().float = nil, nil; E.requestPaint() end
  def.key = moveKey
  X.addTool("paint", def, def.after)
end

local function pointsIn(poly)      -- even-odd test on a closed screen line
  return function(x, y)
    local c, n = false, #poly
    local j = n
    for i = 1, n do
      local a, b = poly[i], poly[j]
      if (a[2] > y) ~= (b[2] > y) and x < (b[1] - a[1]) * (y - a[2]) / (b[2] - a[2]) + a[1] then c = not c end
      j = i
    end
    return c
  end
end

local MODS = " | Shift adds, Alt takes away"
selTool({ id = "selrect", theme = "tool_rectangular_marquee", after = "",
  icon = { "##.###.##", "#.......#", ".........", "#.......#", "#.......#", "#.......#", ".........", "#.......#", "##.###.##" },
  tip = { "Select Pixels", "S", "Drag a rectangle of pixels on the model; it goes on around the edges. Started beside the model it takes everything you see in the box. Paint then stays inside the selection, here and on the flat canvas. Drag selected pixels to move them." },
  hint = "Drag selects" .. MODS .. " | drag the selection to move it | " .. X.K.mod .. "+C X V | Esc = none",
  down = function() end,
  move = function(ev, lx, ly)
    local d = drag
    if not d.moved then return end
    if d.hit then
      local x, y = X.aim(d.hit.face, lx, ly)
      if not x or (x == d.bx and y == d.by) then return end
      d.bx, d.by = x, y
      d.cells = X.rectCells(d.hit.face, d.hit.tx, d.hit.ty, x, y)
      temp(X.combineSel(d.base, d.cells, d.how))
    else d.x1, d.y1 = lx, ly end
  end,
  up = function(ev, lx, ly, d)
    if d.hit and d.cells then done(X.combineSel(d.base, d.cells, d.how))
    elseif not d.hit and d.moved then
      local x0, y0, x1, y1 = min(d.x, lx), min(d.y, ly), max(d.x, lx), max(d.y, ly)
      done(X.combineSel(d.base, X.screenCells(x0, y0, x1, y1, function(x, y) return x >= x0 and x <= x1 and y >= y0 and y <= y1 end), d.how))
    elseif d.how == "new" then done(nil) end
  end })

selTool({ id = "lasso", theme = "tool_lasso", after = "selrect",
  icon = { "..#####..", ".#.....#.", "#.......#", "#.......#", ".#.....#.", "..#####..", "..#......", ".#.......", "..##....." },
  tip = { "Lasso", "Q", "Draw a line around the pixels you want. It takes what you see inside of it, on every face and object." },
  hint = "Draw around the pixels" .. MODS .. " | drag the selection to move it | Esc = none",
  down = function(ev, lx, ly) drag.line = { { lx, ly } } end,
  move = function(ev, lx, ly)
    local l = drag.line
    if abs(lx - l[#l][1]) + abs(ly - l[#l][2]) >= 2 then l[#l+1] = { lx, ly } end
  end,
  up = function(ev, lx, ly, d)
    if #d.line > 2 then
      local x0, y0, x1, y1 = box(d.line)
      done(X.combineSel(d.base, X.screenCells(x0, y0, x1, y1, pointsIn(d.line)), d.how))
    elseif d.how == "new" then done(nil) end
  end })

local function brushSel(lx, ly)
  local d = drag
  local mask = X.brushMask()
  local new = false
  X.walk(d, d.lx or lx, d.ly or ly, lx, ly, function(hit)
    for _, p in ipairs(X.dabTexels(hit, mask)) do
      local k = p[2] * 65536 + p[1]
      if not d.cells[k] then d.cells[k] = true; new = true end
    end
  end)
  d.lx, d.ly = lx, ly
  if new then temp(X.combineSel(d.base, d.cells, d.how)) end
end
selTool({ id = "selbrush", brush = true, noMove = true, after = "lasso",
  icon = { "......##.", ".....#..#", "....#..#.", "...#..#..", "..#..#...", ".##.#....", "####.....", "###......", "........." },
  tip = { "Brush Select", "Shift+Q", "Paint over the pixels you want with the brush; every stroke adds, with Alt it takes away." },
  hint = "Paint adds to the selection | Alt takes away | [ ] size | Esc = none",
  down = function(ev, lx, ly)
    drag.how = ev.altKey and "sub" or "add"
    drag.cells = {}
    brushSel(lx, ly)
  end,
  move = function(ev, lx, ly) brushSel(lx, ly) end,
  up = function(ev, lx, ly, d) if next(d.cells) then done(X.combineSel(d.base, d.cells, d.how)) elseif not d.hit then done(nil) end end })

for _, t in ipairs({
  { id = "wand", theme = "tool_magic_wand", after = "selbrush",
    icon = { "......#..", "....#.#.#", ".....#.#.", "....#.#.#", "...##.#..", "..##.....", ".##......", "##.......", "#........" },
    tip = { "Magic Wand", "W", "Selects the pixels of one color that touch each other, also around the edges. Click the same pixel again to take that color on the whole object." },
    hint = "Click selects a color, click again = on the whole object" .. MODS .. " | Esc = none" },
  { id = "selface", after = "wand",
    icon = { "...###...", "..#####..", "#########", "#.#####.#", "#..###..#", "#...#...#", ".#..#..#.", "..#.#.#..", "...###..." },
    tip = { "Select Face", "3", "Click a face to select its pixels. Click again for the whole flat side, then for the whole object." },
    hint = "Click selects a face, click again = more" .. MODS .. " | Esc = none" } }) do
  local id = t.id
  t.down = function() end
  t.up = function(ev, lx, ly, d) if not d.moved then clickArea(id, ev, lx, ly) end end
  t.dbl = function(ev, lx, ly)      -- (when Aseprite sends a double click instead of a second one)
    local s = S()
    if not (s.pxAgain and s.pxAgain.id == readSel().id and s.pxAgain.level > 1) then clickArea(id, ev, lx, ly) end
  end
  selTool(t)
end

X.addTool("paint", { id = "movepix", theme = "tool_move", noPick = true, icon = "move",
  tip = { "Move Pixels", "V", "Drags the selected pixels over the surface and around edges; they stay upright on every side. Alt+drag leaves a copy. While you hold them: R turns, H and V flip. Arrow keys move by one pixel." },
  hint = "Drag moves the selected pixels | Alt+drag copies | R turn, H V flip while dragging | arrows = 1 pixel",
  down = function(ev, lx, ly)
    local s = S()
    local hit = E.pickAt(lx, ly)
    local fl = s.float
    if fl then
      s.hover = hit
      if not (hit and hit.tx) then E.say("Point at the model, Esc lets go"); return end
      fl.stamp = ev.shiftKey
      X.placePixels(fl, { face = hit.face, tx = hit.tx, ty = hit.ty }, "Paste Pixels")
      if ev.shiftKey then E.say("Shift+click again puts down another one, Esc ends") else dropFloat() end
      return
    end
    if not X.selCells() then E.say("Select some pixels first: S, Q or W"); return end
    if not overSelection(hit) then E.say("Drag the selected pixels"); return end
    drag = { kind = "move", x = lx, y = ly }
    startMove(ev, hit, ev.altKey)
    return true
  end,
  move = function(ev, lx, ly)
    if abs(lx - drag.x) + abs(ly - drag.y) > 3 then drag.moved = true end
    if drag.moved and S().float then S().float.live = true end
  end,
  up = function(ev, lx, ly)
    local d = drag
    drag = nil
    if d and d.moved then endMove(ev, lx, ly) else S().float = nil end
  end,
  cancel = function() drag = nil; S().float = nil; E.requestPaint() end,
  key = moveKey }, "selface")
X.addToolGroup("select", { "selrect", "lasso", "selbrush", "wand", "selface", "movepix" })

-------------------------------------------------------------------------------
-- drawing
-------------------------------------------------------------------------------
local function drawFloat(gc, vx, vy)
  local s = S()
  local fl = s.float
  if not fl or (fl.drag and not fl.live) then return end
  if s.paintTool ~= "movepix" and not fl.drag or fl.frame ~= X.curFrame() then dropFloat("The pixels in your hand were let go"); return end
  local hit = floatHit(fl)
  if not hit then return end          -- not over the model yet
  local c = fl.shown
  local key = hit.face .. " " .. hit.tx .. " " .. hit.ty
  if not c or c.key ~= key or c.view ~= s.O or c.tex ~= s.texByObj then
    s.pxFree = true
    local ok, todo, landed = pcall(plan, fl, hit, reader(false))
    s.pxFree = nil
    if not ok then error(todo, 0) end
    local faces, tw = {}, s.tex.w
    -- every face that shows these texels
    local byObj = {}
    for _, e in pairs(todo) do
      local o = s.mesh.faces[e[3]].o
      byObj[o] = byObj[o] or {}
      byObj[o][e[2] * tw + e[1]] = e[4]
    end
    for fi in pairs(s.B.fbox) do faces[fi] = byObj[s.mesh.faces[fi].o] end
    local on = {}
    for k in pairs(landed) do on[(k // 65536) * tw + k % 65536] = true end
    c = { key = key, view = s.O, tex = s.texByObj, ghost = X.ghostImage(faces),
      border = X.texelBorder(s.B.fbox, function() return on end) }
    fl.shown = c
  end
  if c.ghost then gc:drawImage(c.ghost.img, vx + c.ghost.x, vy + c.ghost.y) end
  X.drawBorder(gc, vx, vy, c.border, BLACK, WHITE)
end

X.onOverlay(function(gc, vx, vy)
  local s = S()
  if s.mode ~= "paint" then s.float, s.pxTemp = nil, nil; return end
  if not s.stroke then checkSel() end
  drawFloat(gc, vx, vy)
  drawSelection(gc, vx, vy)
  local d = drag
  if d and s.drag and s.drag.kind == "tool" and d.kind == "select" and d.moved then
    if d.line and #d.line > 1 then
      local segs = {}
      for i = 1, #d.line do local a, b = d.line[i], d.line[i % #d.line + 1]; segs[i] = { a[1], a[2], b[1], b[2] } end
      E.strokeSegs(gc, segs, BLACK, 3, vx, vy)
      E.strokeSegs(gc, segs, WHITE, 1, vx, vy)
    elseif d.x1 and not d.hit then
      gc.color = WHITE
      gc:strokeRect(Rectangle(vx + min(d.x, d.x1), vy + min(d.y, d.y1), abs(d.x1 - d.x) + 1, abs(d.y1 - d.y) + 1))
    end
  end
end)

local function forget()
  local s = S()
  if not s then return end
  drag = nil
  s.float, s.pxTemp, s.pxSel, s.pxLast, s.pxAgain, s.pxLines = nil, nil, nil, nil, nil, nil
end
X.on("detach", forget)
X.on("mode", function() local s = S(); drag = nil; if s.float then dropFloat() end; s.pxTemp = nil end)
-- an undo while pixels are in the hand: they may not exist any more
X.on("change", function(ev) if type(ev) == "table" and ev.fromUndo and S().float then drag = nil; dropFloat("The pixels in your hand were let go") end end)

-------------------------------------------------------------------------------
-- menu, keys, help
-------------------------------------------------------------------------------
local function place()
  local s = S()
  local hit = s.float and floatHit(s.float)
  if not hit then E.say("Point at the model first"); return end
  X.placePixels(s.float, hit, "Paste Pixels")
  dropFloat()
end
local function turnItems()
  local f = S().float ~= nil
  return {
    { text = "Turn Pixels 90 Degrees", key = f and "R" or nil, action = function() X.turnPixels("cw") end },
    { text = "Flip Pixels Left-Right", key = f and "H" or nil, action = function() X.turnPixels("h") end },
    { text = "Flip Pixels Up-Down", key = f and "V" or nil, action = function() X.turnPixels("v") end },
  }
end
X.menuAdd("pixels", function()
  local items = {
    { text = "Select All / No Pixels", key = "A", action = X.selectAllPixels },
    { text = "Invert Pixel Selection", key = "Ctrl+I", action = X.invertPixels },
    { text = "Select Pixels of Edit Mode's Faces", action = X.selectEditFaces },
    "-",
    { text = "Cut Pixels", key = X.K.mod .. "+X", action = function() X.copyPixels(true) end },
    { text = "Copy Pixels", key = X.K.mod .. "+C", action = function() X.copyPixels() end },
    { text = "Paste Pixels", key = X.K.mod .. "+V", action = X.pastePixels },
    { text = "Clear Pixels", key = "Del", action = function() X.fillPixels(true) end },
    { text = "Fill Selected Pixels", key = "F", action = function() X.fillPixels() end },
    "-",
  }
  for _, it in ipairs(turnItems()) do items[#items+1] = it end
  for _, it in ipairs({ "-",
    { text = "Hue / Saturation...", action = function() X.runOnSelection("HueSaturation") end },
    { text = "Brightness / Contrast...", action = function() X.runOnSelection("BrightnessContrast") end },
    { text = "Color Curve...", action = function() X.runOnSelection("ColorCurve") end } }) do items[#items+1] = it end
  return items
end)
X.menuAdd("context", function()
  local s = S()
  if s.mode ~= "paint" then return {} end
  if s.float then
    local items = turnItems()
    items[#items+1] = { text = "Put Down", key = "Click", action = place }
    items[#items+1] = { text = "Let Go", key = "Esc", action = function() dropFloat() end }
    items[#items+1] = "-"
    return items
  end
  local items = X.selCells() and X.pick("pixels", { "Cut", "Copy", "Paste", "Clear", "Fill", "Turn", "Flip Pixels L", "Flip Pixels U", "-", "Invert", "Select All" })
    or X.pick("pixels", { "Paste", "Select All" })
  items[#items+1] = "-"
  return items
end, { before = "Tool" })
for k, v in pairs({
  ["Select All / No Pixels"] = "Everything on the visible objects, or nothing when something is selected",
  ["Select Pixels of"] = "The faces you selected in Edit Mode become a pixel selection",
  ["Copy Pixels"] = "Goes to Aseprite's clipboard: paste it here, on the canvas or in another sprite",
  ["Paste Pixels"] = "Puts what you copied in any sprite onto the model; it follows the mouse, a click puts it down",
  ["Cut Pixels"] = "Copies the selected pixels and makes their place transparent",
  ["Invert Pixel"] = "What is selected and what is not change places, on the visible objects",
  ["Flip Pixels"] = "Mirrors the selected pixels, or the ones in your hand",
  ["Clear Pixels"] = "Makes the selected pixels transparent",
  ["Fill Selected"] = "With the foreground color",
  ["Turn Pixels"] = "Turns the selected pixels, or the ones in your hand",
  ["Hue / Saturation"] = "Aseprite's own dialog, on the selected pixels of every object",
  ["Brightness / Contrast"] = "Aseprite's own dialog, on the selected pixels of every object",
  ["Color Curve"] = "Aseprite's own dialog, on the selected pixels of every object",
}) do X.MENU_TIPS[k] = v end
for k, v in pairs({
  ["Select All / No"] = "deselect none everything", ["Invert Pixel"] = "inverse selection", ["Paste Pixels"] = "decal stamp sticker clipboard image",
  ["Copy Pixels"] = "clipboard", ["Clear Pixels"] = "delete erase", ["Turn Pixels"] = "rotate", ["Flip Pixels"] = "mirror",
  ["Hue / Saturation"] = "color adjust recolor", ["Select Pixels"] = "marquee rectangle mask", ["Magic Wand"] = "same color mask",
  ["Lasso"] = "free selection mask", ["Brush Select"] = "quick selection mask", ["Select Face"] = "polygon surface mask", ["Move Pixels"] = "drag shift offset",
}) do X.FIND_WORDS[k] = v end

local TOOL_KEYS = { s = "selrect", q = "lasso", w = "wand", v = "movepix", ["3"] = "selface" }
local ARROWS = { arrowleft = { -1, 0 }, arrowright = { 1, 0 }, arrowup = { 0, -1 }, arrowdown = { 0, 1 }, left = { -1, 0 }, right = { 1, 0 }, up = { 0, -1 }, down = { 0, 1 } }
X.onKey(function(k, shift, ctrl, alt)
  local s = S()
  if s.mode ~= "paint" then return false end
  if s.float then
    if k == "escape" or (ctrl and k == "z") then dropFloat("Let go")
    elseif k == "enter" or k == "numpadenter" then place()
    elseif not ctrl and moveKey(k, shift) then -- done there
    else return false end
    return true
  end
  if k == "escape" then
    if not X.selCells() then return false end
    done(nil)
  elseif ctrl and k == "c" then X.copyPixels()
  elseif ctrl and k == "x" then X.copyPixels(true)
  elseif ctrl and k == "v" then X.pastePixels()
  elseif ctrl and k == "i" then X.invertPixels()
  elseif ctrl or alt then return false
  elseif k == "q" and shift then s.paintTool = "selbrush"
  elseif TOOL_KEYS[k] and not shift then s.paintTool = TOOL_KEYS[k]
  elseif k == "a" and not shift then X.selectAllPixels()
  elseif k == "f" and not shift then X.fillPixels()
  elseif (k == "delete" or k == "backspace") and X.selCells() then X.fillPixels(true)
  elseif ARROWS[k] and X.selCells() then local d = ARROWS[k]; local n = shift and 8 or 1; X.nudgePixels(d[1] * n, d[2] * n)
  else return false end
  return true
end)

local ph = X.HELP.paint
ph[#ph+1] = { "Drag selected pixels", "move them over the model" }
ph[#ph+1] = { "Arrows", "move them by 1 pixel, Shift by 8" }
ph[#ph+1] = { "R, H, V with pixels in the hand", "turn, flip" }
ph[#ph+1] = { "Shift+click when pasting", "put down several" }
end
