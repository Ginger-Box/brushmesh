-- Painting on the model like on Aseprite's canvas: what the brush will hit
-- (exact pixels, exact color), color alpha and ink, "paint all alike", and the
-- tools Shade, Gradient, Pattern and Replace Color.
return function(X)

local E = X.E
local M, R = X.M, X.R
local floor, abs, max, min, ceil = math.floor, math.abs, math.max, math.min, math.ceil
local function S() return E.S() end
local prefs = X.prefs
local OBJ = 2^32           -- texel keys that tell objects apart: object * OBJ + index

-------------------------------------------------------------------------------
-- which way is up on a face: so that copies stand upright on every side
-------------------------------------------------------------------------------
-- up direction of a face seen from outside: the world's up; on floors and
-- ceilings the direction away from the front
local function upOf(n)
  local u = abs(n[2]) > 0.9 and { 0, 0, n[2] > 0 and -1 or 1 } or { 0, 1, 0 }
  local d = u[1] * n[1] + u[2] * n[2] + u[3] * n[3]
  u = { u[1] - n[1] * d, u[2] - n[2] * d, u[3] - n[3] * d }
  local l = math.sqrt(u[1]^2 + u[2]^2 + u[3]^2)
  return { u[1] / l, u[2] / l, u[3] / l }
end
local function cross(a, b) return { a[2]*b[3]-a[3]*b[2], a[3]*b[1]-a[1]*b[3], a[1]*b[2]-a[2]*b[1] } end
local function dot(a, b) return a[1]*b[1] + a[2]*b[2] + a[3]*b[3] end

-- things that stay the same until the mesh changes
function X.meshCache(name)
  local s = S()
  local c = s.pxCache
  if not c or c.mesh ~= s.mesh or c.rev ~= s.rev then c = { mesh = s.mesh, rev = s.rev }; s.pxCache = c end
  if not c[name] then c[name] = {} end
  return c[name]
end

-- { right.u, right.v, down.u, down.v } of a face, each -1, 0 or 1: how the
-- picture as you see it (right, down) lies on the texture
function X.faceAxes(fi)
  local c = X.meshCache("axes")
  if c[fi] then return c[fi] end
  local mesh = S().mesh
  local f = mesh.faces[fi]
  local fr = M.faceFrame(mesh, f)
  local a = { 1, 0, 0, 1 }
  if fr then
    local n = M.faceNormal(mesh, f)
    local up = upOf(n)
    local right = cross(up, n)
    local function dir(d)
      local u, v = M.frameToUV(fr, { fr.P0[1] + d[1], fr.P0[2] + d[2], fr.P0[3] + d[3] })
      return u - fr.U0[1], v - fr.U0[2]
    end
    local ru, rv = dir(right)
    local du, dv = dir({ -up[1], -up[2], -up[3] })
    if abs(ru) + abs(dv) >= abs(rv) + abs(du) then a = { ru < 0 and -1 or 1, 0, 0, dv < 0 and -1 or 1 }
    else a = { 0, rv < 0 and -1 or 1, du < 0 and -1 or 1, 0 } end
  end
  c[fi] = a
  return a
end

-------------------------------------------------------------------------------
-- "Paint all alike": strokes repeat on every face of the same form and size
-------------------------------------------------------------------------------
-- { { gi, A, B }, ... }: A takes texel coordinates of fi to those of gi, B back
function X.alikeFaces(fi)
  local c = X.meshCache("alike")
  if c[fi] then return c[fi] end
  local out = {}
  c[fi] = out
  local mesh = S().mesh
  local f = mesh.faces[fi]
  local n = #f.v
  local function pts(g) local p = {} for k, v in ipairs(g.v) do p[k] = mesh.verts[v] end return p end
  local function dist(a, b) return math.sqrt((a[1]-b[1])^2 + (a[2]-b[2])^2 + (a[3]-b[3])^2) end
  local P = pts(f)
  -- corners in the face's own upright coordinates
  local function flat(g, Q)
    local nn = M.faceNormal(mesh, g)
    local up = upOf(nn)
    local right = cross(up, nn)
    local r = {}
    for k = 1, #Q do r[k] = { dot(Q[k], right), dot(Q[k], up) } end
    return r
  end
  local Pf = flat(f, P)
  -- three corners that span the texture piece best
  local i3, best = nil, 1e-4
  for i = 2, n - 1 do for j = i + 1, n do
    local a, b, d = f.uv[1], f.uv[i], f.uv[j]
    local ar = abs((b[1]-a[1]) * (d[2]-a[2]) - (d[1]-a[1]) * (b[2]-a[2]))
    if ar > best then best, i3 = ar, { 1, i, j } end
  end end
  if not i3 then return out end
  local function affine(U, V)   -- three points to three points
    local x1, y1, x2, y2 = U[2][1]-U[1][1], U[2][2]-U[1][2], U[3][1]-U[1][1], U[3][2]-U[1][2]
    local det = x1 * y2 - x2 * y1
    if abs(det) < 1e-6 then return nil end
    local p1, q1, p2, q2 = V[2][1]-V[1][1], V[2][2]-V[1][2], V[3][1]-V[1][1], V[3][2]-V[1][2]
    local a, b = (p1 * y2 - p2 * y1) / det, (p2 * x1 - p1 * x2) / det
    local d, e = (q1 * y2 - q2 * y1) / det, (q2 * x1 - q1 * x2) / det
    return { a, b, d, e, V[1][1] - a * U[1][1] - b * U[1][2], V[1][2] - d * U[1][1] - e * U[1][2] }
  end
  for gi, g in ipairs(mesh.faces) do
    if gi ~= fi and g.o == f.o and #g.v == n and g.uv then
      local Q = pts(g)
      local Qf = flat(g, Q)
      local bestS, bestD
      for s = 0, n - 1 do
        local same = true
        for i = 1, n do
          for j = i + 1, n do
            if abs(dist(P[i], P[j]) - dist(Q[(i-1+s) % n + 1], Q[(j-1+s) % n + 1])) > 0.02 then same = false break end
          end
          if not same then break end
        end
        if same then
          -- of all turns that fit, the one that keeps up up
          local d = 0
          for i = 1, n do
            local k, k2 = i % n + 1, (i-1+s) % n + 1
            local a1, a2 = Pf[i], Pf[k]
            local b1, b2 = Qf[k2], Qf[(k-1+s) % n + 1]
            d = d + abs((a2[1]-a1[1]) - (b2[1]-b1[1])) + abs((a2[2]-a1[2]) - (b2[2]-b1[2]))
          end
          if not bestD or d < bestD - 1e-6 then bestS, bestD = s, d end
        end
      end
      if bestS then
        local U, V = {}, {}
        for q, i in ipairs(i3) do U[q], V[q] = f.uv[i], g.uv[(i-1+bestS) % n + 1] end
        local A, B = affine(U, V), affine(V, U)
        if A and B then out[#out+1] = { gi, A, B } end
      end
    end
  end
  return out
end

-- calls fn(x, y, gi) for the texels that match texel (x, y) of face fi
function X.eachAlike(x, y, fi, fn)
  for _, t in ipairs(X.alikeFaces(fi)) do
    local gi, A, B = t[1], t[2], t[3]
    local cells = X.faceCells(gi)
    local cx, cy = A[1] * (x+0.5) + A[2] * (y+0.5) + A[5], A[3] * (x+0.5) + A[4] * (y+0.5) + A[6]
    local rx, ry = (abs(A[1]) + abs(A[2])) / 2, (abs(A[3]) + abs(A[4])) / 2
    local any = false
    if rx > 0.51 or ry > 0.51 then   -- finer pixels there: all that lie inside
      for yy = floor(cy - ry), floor(cy + ry) do for xx = floor(cx - rx), floor(cx + rx) do
        local bx, by = B[1] * (xx+0.5) + B[2] * (yy+0.5) + B[5], B[3] * (xx+0.5) + B[4] * (yy+0.5) + B[6]
        if floor(bx + 1e-6) == x and floor(by + 1e-6) == y and cells[yy * 65536 + xx] then fn(xx, yy, gi); any = true end
      end end
    end
    if not any then
      local xx, yy = floor(cx + 1e-6), floor(cy + 1e-6)
      if cells[yy * 65536 + xx] then fn(xx, yy, gi) end
    end
  end
end

local twins0 = X.twins
function X.twins(x, y, fi)
  local s = S()
  local t = twins0(x, y, fi)
  if not s.alike then return t end
  local out, seen = {}, { [(y * 65536 + x) * 65536 + fi] = true }
  local function put(xx, yy, gi)
    local k = (yy * 65536 + xx) * 65536 + gi
    if not seen[k] then seen[k] = true; out[#out+1] = { xx, yy, gi } end
  end
  X.eachAlike(x, y, fi, put)
  for _, m in ipairs(t or {}) do
    put(m[1], m[2], m[3])
    X.eachAlike(m[1], m[2], m[3], put)
  end
  return out
end

function X.toggleAlike()
  local s = S()
  s.alike = not s.alike
  E.say(s.alike and "Strokes repeat on every face of the same form and size" or "Strokes stay where you paint")
  E.requestPaint()
end

-------------------------------------------------------------------------------
-- ink: the alpha of the color, and Aseprite's own opacity and ink settings
-------------------------------------------------------------------------------
-- src over dst as Aseprite blends it
function X.over(dst, src, op)
  local sa = (src >> 24) & 0xff
  if op and op < 255 then sa = (sa * op + 127) // 255 end
  if sa == 0 then return dst end
  local da = (dst >> 24) & 0xff
  if sa == 255 then return src | 0xff000000 end
  if da == 0 then return (src & 0xffffff) | (sa << 24) end
  local ra = sa + da - (sa * da + 127) // 255
  local function mix(sh)
    local d, c = (dst >> sh) & 0xff, (src >> sh) & 0xff
    local v = d + (c - d) * sa / ra
    return max(0, min(255, floor(v + 0.5)))
  end
  return (ra << 24) | (mix(16) << 16) | (mix(8) << 8) | mix(0)
end

-- { op, copy, lock }: opacity and ink of Aseprite's current tool
function X.ink()
  local s = S()
  local st = s.stroke
  if st and st.ink then return st.ink end
  local ink = { op = 255 }
  pcall(function()
    local t = app.preferences.tool(app.tool.id)
    local op, kind = tonumber(t.opacity), tonumber(t.ink)
    if op and op >= 0 and op < 255 then ink.op = op end
    if Ink then
      ink.copy = kind == Ink.COPY_COLOR
      ink.lock = kind == Ink.LOCK_ALPHA
    end
  end)
  if X.testInk then ink = X.testInk end
  if st then st.ink = ink end
  return ink
end

-- what a texel holds after painting `src` on `dst`
function X.inkOver(dst, src, soft)
  local ink = X.ink()
  if ink.copy then return src end
  if ink.lock then
    local da = (dst >> 24) & 0xff
    if da == 0 then return dst end
    return (X.over(dst | 0xff000000, src, ink.op) & 0xffffff) | (da << 24)
  end
  local sa = (src >> 24) & 0xff
  if sa == 255 and ink.op == 255 then return src end
  if sa == 0 and not soft and ink.op == 255 then return 0 end     -- the "transparent" color erases, as in Aseprite
  return X.over(dst, src, ink.op)
end

-- tools whose color is laid over the texel; "soft": a see-through color leaves
-- it alone. All others write exactly what they computed.
X.INKED = { draw = "simple", spray = "simple", line = "simple", rect = "simple", ellipse = "simple", fill = "simple",
  gradient = "soft", pattern = "soft", replace = "simple" }

-- the value of a texel before this stroke: a stroke lays its color on once,
-- however often it passes
function X.baseTexel(x, y, fi)
  local s = S()
  local st = s.stroke
  st.base = st.base or {}
  local k = s.mesh.faces[fi].o * OBJ + y * 65536 + x
  local v = st.base[k]
  if v == nil then v = X.getTexel(x, y, fi); st.base[k] = v end
  return v
end

local put0 = X.putTexel
function X.putTexel(x, y, value, fi, changed)
  local s = S()
  local how = X.INKED[s.paintTool]
  if how and s.stroke and not s.stroke.raw then
    local ink = X.ink()
    if ((value >> 24) & 0xff) < 255 or ink.op < 255 or ink.lock then
      if x < 0 or y < 0 or x >= s.tex.w or y >= s.tex.h or not X.faceCells(fi)[y * 65536 + x] then return end
      value = X.inkOver(X.baseTexel(x, y, fi), value, how == "soft")
    end
  end
  return put0(x, y, value, fi, changed)
end

-------------------------------------------------------------------------------
-- pictures over the model: texels in other colors, outlines along texel borders
-------------------------------------------------------------------------------
-- faces = { [fi] = { [texel index] = color } }: an image of the view with only
-- these texels, shaded like the model
function X.ghostImage(faces)
  local s = S()
  local B = s.B
  local W, tw = B.w, s.tex.w
  local face, texel = B.face, B.texel
  local x0, y0, x1, y1 = W, B.h, -1, -1
  local col = {}
  for fi, set in pairs(faces) do
    local fb = B.fbox[fi]
    if fb then
      local sh, sel = B.fshade[fi] or 1, B.fsel[fi]
      local made = {}
      for y = fb[2], fb[4] do
        local row = y * W + 1
        for x = fb[1], fb[3] do
          local i = row + x
          if face[i] == fi then
            local ti = texel[i]
            local v = set[ti]
            if v then
              local c = made[ti]
              if not c then c = R.shadeTexel(v, ti % tw, ti // tw, sh, sel); made[ti] = c end
              col[i] = c
              if x < x0 then x0 = x end
              if x > x1 then x1 = x end
              if y < y0 then y0 = y end
              if y > y1 then y1 = y end
            end
          end
        end
      end
    end
  end
  if x1 < 0 then return nil end
  local w, h = x1 - x0 + 1, y1 - y0 + 1
  local fmt, parts, line = "<" .. string.rep("I4", w), {}, {}
  for y = y0, y1 do
    local o = y * W + x0
    for k = 1, w do line[k] = col[o + k] or 0 end
    parts[#parts+1] = string.pack(fmt, table.unpack(line, 1, w))
  end
  local img = Image(w, h, ColorMode.RGB)
  img.bytes = table.concat(parts)
  if s.ps > 1 then img:resize(w * s.ps, h * s.ps) end
  return { img = img, x = x0 * s.ps, y = y0 * s.ps }
end

-- the border of a set of texels as thin rectangles: two lists, for dashes.
-- sets(fi) -> { [texel index] = anything }: the texels wanted on that face
function X.texelBorder(faces, sets)
  local s = S()
  local B, ps = s.B, s.ps
  local W, H = B.w, B.h
  local face, texel = B.face, B.texel
  -- (one array for all calls: a new number instead of clearing it)
  local mark, rows = B.mark, {}
  if not mark then
    mark = table.move(B.tplZero, 1, W * H, 1, {})
    B.mark, B.markNo = mark, 0
  end
  local no = B.markNo + 1
  B.markNo = no
  for fi in pairs(faces) do
    local fb, set = B.fbox[fi], sets(fi)
    if fb and set then
      for y = fb[2], fb[4] do
        local row = y * W + 1
        local a, b
        for i = row + fb[1], row + fb[3] do
          if face[i] == fi and set[texel[i]] ~= nil then
            mark[i] = no
            a = a or i
            b = i
          end
        end
        if a then
          a, b = a - row, b - row
          local r = rows[y]
          if not r then rows[y] = { a, b } else
            if a < r[1] then r[1] = a end
            if b > r[2] then r[2] = b end
          end
        end
      end
    end
  end
  local a, b = {}, {}
  local D = 4                              -- length of a dash in screen pixels
  local function add(x, y, w, h)
    -- cut into dashes that run on from cell to cell
    if w > h then
      while w > 0 do
        local n = min(w, D - (x + y) % D)
        local l = ((x + y) // D) % 2 == 0 and a or b
        l[#l+1] = Rectangle(x, y, n, h)
        x, w = x + n, w - n
      end
    else
      while h > 0 do
        local n = min(h, D - (x + y) % D)
        local l = ((x + y) // D) % 2 == 0 and a or b
        l[#l+1] = Rectangle(x, y, w, n)
        y, h = y + n, h - n
      end
    end
  end
  for y, r in pairs(rows) do
    local top, bottom
    for x = r[1], r[2] + 1 do
      local i = y * W + x + 1
      local m = x <= r[2] and mark[i] == no
      -- (inside of the area there is nothing to draw)
      if not (m and not top and not bottom and mark[i - 1] == no and mark[i + 1] == no and mark[i - W] == no and mark[i + W] == no and x > 0 and x < W - 1) then
      local t = m and (y == 0 or mark[i - W] ~= no)
      local u = m and (y == H - 1 or mark[i + W] ~= no)
      if t then top = top or x elseif top then add(top * ps, y * ps, (x - top) * ps, 1); top = nil end
      if u then bottom = bottom or x elseif bottom then add(bottom * ps, y * ps + ps - 1, (x - bottom) * ps, 1); bottom = nil end
      if m then
        if x == 0 or mark[i - 1] ~= no then add(x * ps, y * ps, 1, ps) end
        if x == W - 1 or mark[i + 1] ~= no then add(x * ps + ps - 1, y * ps, 1, ps) end
      end
      end
    end
  end
  return { a, b }
end

function X.drawBorder(gc, vx, vy, border, c1, c2)
  for i = 1, 2 do
    gc.color = i == 1 and c1 or c2
    for _, r in ipairs(border[i]) do gc:fillRect(Rectangle(vx + r.x, vy + r.y, r.width, r.height)) end
  end
end

-- adds a texel to a table of faces and everything painted along with it
function X.eachPainted(x, y, fi, fn)
  fn(x, y, fi)
  for _, t in ipairs(X.twins(x, y, fi) or {}) do fn(t[1], t[2], t[3]) end
end

-- mirrorTexel keeps its answers in the stroke; outside of one they are kept here
function X.withStroke(fn)
  local s = S()
  if s.stroke then return fn() end
  local c = X.meshCache("mirrors")
  s.stroke = { mirrors = c, ghost = true, frame = X.frameNow() }
  local ok, err = pcall(fn)
  s.stroke = nil
  if not ok then error(err, 0) end
end

-------------------------------------------------------------------------------
-- hover: exactly the texels a click changes, in the color they will get
-------------------------------------------------------------------------------
local OUTLINE_ONLY = { blur = true, pick = true, spray = true, selbrush = true, selrect = true, wand = true, replace = true, movepix = true }
local ONE = { fill = true, pick = true, selrect = true, wand = true, replace = true, movepix = true }

local function brushKey()
  local ok, k = pcall(function()
    local b = X.Panel._brush or app.brush
    local t = tostring(b.type) .. ":" .. tostring(b.size) .. ":" .. tostring(b.angle)
    if b.type == BrushType.IMAGE and b.image then t = t .. ":" .. b.image.width .. ":" .. b.image.bytes end
    return t
  end)
  return ok and k or ""
end

function X.drawBrushPreview(gc, vx, vy)
  local s = S()
  local h = s.hover
  if s.mode ~= "paint" or not (h and h.tx) or s.menu or s.find or s.help or s.float then return end
  local tool = s.paintTool
  local def = X.toolDefs["paint:" .. tool]
  if not s.tex or not s.B.fbox[h.face] or (def and not def.brush and not def.preview) then return end
  if s.stroke and s.stroke.shape then return end      -- the shape itself is on screen
  local fg, bg = app.fgColor.rgbaPixel, app.bgColor.rgbaPixel
  local ink = X.ink()
  local pc = s.brushPreview
  local key = table.concat({ h.face, h.tx, h.ty, s.brush, tool, s.rev or 0, fg, bg, ink.op, s.stroke and 1 or 0,
    s.mirror and 1 or 0, s.alike and 1 or 0, s.lastShift and 1 or 0, X.selId and X.selId() or 0, X.optionKey and X.optionKey() or "", brushKey() }, " ")
  if not pc or pc.key ~= key or pc.view ~= s.O or pc.tex ~= s.texByObj then
    local faces = {}
    local tw = s.tex.w
    local function put(x, y, fi, v)
      if not X.canTexel(fi, x, y) then return end
      local l = faces[fi]
      if not l then l = {}; faces[fi] = l end
      l[y * tw + x] = v or false
    end
    local solid = not OUTLINE_ONLY[tool]
    X.withStroke(function()
      if def and def.preview then
        solid = def.preview(h, put) ~= false
        return
      end
      local mask
      if ONE[tool] then mask = { { 0, 0 } }
      elseif tool == "spray" then
        mask = {}
        local r = max(1, s.brush)
        for y = -r, r do for x = -r, r do if x * x + y * y <= r * r + 0.5 then mask[#mask+1] = { x, y } end end end
      else mask = X.brushMask() end
      for _, p in ipairs(X.dabTexels(h, mask)) do
        X.eachPainted(p[1], p[2], p[4], function(x, y, fi)
          local v
          if solid then
            if tool == "erase" then v = 0
            else v = X.inkOver(E.texFor(fi).pix[y * tw + x + 1] or 0, p[3] or fg) end
          end
          put(x, y, fi, v)
        end)
      end
    end)
    pc = { key = key, view = s.O, tex = s.texByObj }
    -- (while painting the stroke shows itself; only the outline goes along)
    if solid and not s.stroke then pc.ghost = X.ghostImage(faces) end
    pc.border = X.texelBorder(faces, function(fi) return faces[fi] end)
    s.brushPreview = pc
  end
  if pc.ghost then gc:drawImage(pc.ghost.img, vx + pc.ghost.x, vy + pc.ghost.y) end
  X.drawBorder(gc, vx, vy, pc.border, Color { r = 255, g = 255, b = 255, a = 200 }, Color { r = 0, g = 0, b = 0, a = 200 })
end

-------------------------------------------------------------------------------
-- small helpers of the tools
-------------------------------------------------------------------------------
-- calls fn(hit) for every texel the mouse passed from (x0, y0) to (x1, y1);
-- mem keeps the last hit from call to call
function X.walk(mem, x0, y0, x1, y1, fn)
  local s = S()
  local steps = max(1, floor(max(abs(x1 - x0), abs(y1 - y0)) / max(1, s.ps)))
  for i = 0, steps do
    local t = i / steps
    local hit = E.pickAt(x0 + (x1 - x0) * t, y0 + (y1 - y0) * t)
    if hit and hit.tx then
      local last = mem.last
      if last and last.face == hit.face then
        if last.tx ~= hit.tx or last.ty ~= hit.ty then
          local pts = X.shapeTexels("line", last.tx, last.ty, hit.tx, hit.ty)
          for k = 2, #pts do fn({ face = hit.face, tx = pts[k][1], ty = pts[k][2] }) end
        end
      else fn(hit) end
      mem.last = hit
    else mem.last = nil end
  end
end

-- where a point of the view lies on the plane of a face, in texels (fractions)
function X.planeAt(fi, lx, ly)
  local s = S()
  local V, mesh = s.V, X.displayMesh()
  local fr = M.faceFrame(mesh, mesh.faces[fi])
  if not fr then return nil end
  local bx, by = lx / s.ps, ly / s.ps
  local px, py, pz = R.toView(V, fr.P0)
  local function dir(e) return dot(e, V.r), dot(e, V.u), dot(e, V.f) end
  local ax, ay, az = dir(fr.e1)
  local cx, cy, cz = dir(fr.e2)
  local a1, b1, r1, a2, b2, r2
  if V.ortho then
    a1, b1, r1 = ax, cx, (bx - V.cx) / V.k - px
    a2, b2, r2 = ay, cy, (V.cy - by) / V.k - py
  else
    local m, n = (bx - V.cx) / V.focal, (V.cy - by) / V.focal
    a1, b1, r1 = ax - m * az, cx - m * cz, m * pz - px
    a2, b2, r2 = ay - n * az, cy - n * cz, n * pz - py
  end
  local det = a1 * b2 - b1 * a2
  if abs(det) < 1e-9 then return nil end
  local a, b = (r1 * b2 - b1 * r2) / det, (a1 * r2 - r1 * a2) / det
  if not V.ortho and pz + a * az + b * cz <= 0.01 then return nil end
  return fr.U0[1] + fr.du1 * a + fr.du2 * b, fr.U0[2] + fr.dv1 * a + fr.dv2 * b
end

-- the texel of face fi's plane the mouse points at: over the model it follows
-- the surface around the edges, beside it the face goes on
function X.aim(fi, lx, ly)
  local hit = E.pickAt(lx, ly)
  if hit and hit.tx then
    local x, y = X.texelSeenFrom(fi, hit.face, hit.tx, hit.ty)
    if x then return x, y, hit end
  end
  local u, v = X.planeAt(fi, lx, ly)
  if not u or abs(u) > 20000 or abs(v) > 20000 then return nil end
  return floor(u), floor(v), hit
end

-- the texels a surface tool works on when face fi is clicked: the selected
-- ones, else the flat surface (whole = the object). { [fi] = cells }
function X.region(fi, whole)
  local s = S()
  local o = s.mesh.faces[fi].o
  local out = {}
  if whole or (X.selCells and X.selCells()) then
    for gi, g in ipairs(s.mesh.faces) do if g.o == o and g.uv then out[gi] = X.faceCells(gi) end end
  else
    for gi in pairs(X.flatPatch(fi)) do out[gi] = X.faceCells(gi) end
  end
  return out
end

local function noteIfMasked(hit)
  if hit and hit.tx and not X.canTexel(hit.face, hit.tx, hit.ty) then X.maskNote(hit) return true end
end

-- the sprite's palette as { {r, g, b}, ... } and color -> index
function X.palette()
  local s = S()
  local p = s.sprite.palettes[1]
  local list, at, key = {}, {}, {}
  for i = 0, min(#p, 512) - 1 do
    local c = p:getColor(i)
    if c.alpha > 0 then
      list[#list+1] = { c.red, c.green, c.blue }
      local v = c.red | (c.green << 8) | (c.blue << 16)
      at[v] = at[v] or #list
      key[#key+1] = v
    end
  end
  return list, at, table.concat(key, ",")
end

-------------------------------------------------------------------------------
-- Shade: one step lighter / darker along the color's ramp
-------------------------------------------------------------------------------
-- dir 1 = lighter, -1 = darker. Steps back lead where one came from.
function X.shadeStep(p, dir)
  local s = S()
  local a = p & 0xff000000
  if a == 0 then return p end
  local c = s.shadeCache
  local pal, at, key = nil, nil, nil
  if not c or not s.stroke or s.stroke.shadeCache ~= c then
    pal, at, key = X.palette()
    if not c or c.key ~= key then
      local ramp
      if #pal > 0 then local _; _, ramp = R.paletteMatcher(pal) end
      c = { key = key, at = at, ramp = ramp, up = {}, down = {}, match = R.rampMatcher() }
      s.shadeCache = c
    end
    if s.stroke then s.stroke.shadeCache = c end
  end
  local q = p & 0xffffff
  local map, back = dir > 0 and c.up or c.down, dir > 0 and c.down or c.up
  local v = map[q]
  if not v then
    if c.at[q] and c.ramp then
      local ramp = c.ramp(p)
      local i
      for k, e in ipairs(ramp) do if (e.pix & 0xffffff) == q then i = k end end
      v = i and ramp[i + dir] and (ramp[i + dir].pix & 0xffffff) or q
    else
      v = c.match(q, dir > 0 and 1.17 or 0.84)[1] & 0xffffff
      if v == q and dir > 0 then      -- near black: a push out of it
        v = min(255, (q & 0xff) + 14) | (min(255, ((q >> 8) & 0xff) + 14) << 8) | (min(255, (q >> 16) + 18) << 16)
      end
    end
    map[q] = v
    if v ~= q and back[v] == nil then back[v] = q end
  end
  return v | a
end

local function shadeDir(shift) return ((prefs.shadeDark == true) ~= (shift == true)) and -1 or 1 end

local shade = { id = "shade", brush = true,
  icon = { ".....#.....", ".#.......#.", "....###....", "...##..#...", "#..##..#..#", "...##..#...", "....###....", ".#.......#.", ".....#....." },
  tip = { "Shade", "H", "Makes pixels one step lighter, with Shift one step darker, along the ramp of your palette. Colors that are not in the palette get cooler shadows and warmer lights. One stroke changes a pixel once; go over it again for the next step." },
  hint = "Drag = one step lighter | Shift+drag = darker | [ ] size | Right drag orbits" }
do
  local function dab(hit)
    local s = S()
    local st = s.stroke
    for _, p in ipairs(X.dabTexels(hit, st.mask)) do
      X.eachPainted(p[1], p[2], p[4], function(x, y, fi)
        local k = s.mesh.faces[fi].o * OBJ + y * 65536 + x
        if not st.done[k] and X.canTexel(fi, x, y) and X.faceCells(fi)[y * 65536 + x] then
          st.done[k] = true
          local v = X.paintedTexel(x, y, fi)
          local w = X.shadeStep(v, st.dir)
          if w ~= v then X.putTexel(x, y, w, fi, st.now) end
        end
      end)
    end
  end
  local function go(lx, ly)
    local s = S()
    local st = s.stroke
    if not st then return end
    st.now = {}
    X.walk(st, st.lx or lx, st.ly or ly, lx, ly, dab)
    st.lx, st.ly = lx, ly
    E.recolorAll(st.now)
  end
  function shade.down(ev, lx, ly)
    local s = S()
    noteIfMasked(E.pickAt(lx, ly))
    E.beginStroke()
    s.stroke.mask, s.stroke.done, s.stroke.dir = X.brushMask(), {}, shadeDir(ev.shiftKey)
    go(lx, ly)
    return true
  end
  function shade.move(ev, lx, ly) go(lx, ly) end
  function shade.up() E.endStroke() end
  function shade.cancel() X.cancelStroke() end
  function shade.preview(h, put)
    local s = S()
    local tw = s.tex.w
    for _, p in ipairs(X.dabTexels(h, X.brushMask())) do
      X.eachPainted(p[1], p[2], p[4], function(x, y, fi)
        put(x, y, fi, X.shadeStep(E.texFor(fi).pix[y * tw + x + 1] or 0, shadeDir(s.lastShift)))
      end)
    end
  end
end

-------------------------------------------------------------------------------
-- Gradient with ordered dithering
-------------------------------------------------------------------------------
local BAYER = {}
do
  local function make(n)
    if n == 1 then return { [0] = { [0] = 0 } } end
    local h, out = make(n // 2), {}
    for y = 0, n - 1 do
      out[y] = {}
      for x = 0, n - 1 do
        local q = ({ [0] = 0, 2, 3, 1 })[(y // (n // 2)) * 2 + x // (n // 2)]
        out[y][x] = 4 * h[y % (n // 2)][x % (n // 2)] + q
      end
    end
    return out
  end
  for _, n in ipairs({ 2, 4, 8 }) do
    local m = make(n)
    BAYER[n] = m
    for y = 0, n - 1 do for x = 0, n - 1 do m[y][x] = (m[y][x] + 0.5) / (n * n) end end
  end
end

local GRAD = { two = "Two colors", ramp = "Palette colors", smooth = "Smooth" }
local function gradStyle() return GRAD[prefs.gradStyle] and prefs.gradStyle or "two" end
local function gradDither() local d = tonumber(prefs.gradDither) or 4; return BAYER[d] and d or 0 end

-- the colors a gradient runs through
function X.gradColors()
  local a, b = app.fgColor.rgbaPixel, app.bgColor.rgbaPixel
  local style = gradStyle()
  if style == "ramp" then
    local pal, at = X.palette()
    local i, j = at[a & 0xffffff], at[b & 0xffffff]
    if i and j and i ~= j then
      local l = {}
      for k = i, j, i < j and 1 or -1 do l[#l+1] = pal[k][1] | (pal[k][2] << 8) | (pal[k][3] << 16) | 0xff000000 end
      return l
    end
    return { a, b }, "Palette colors: choose both colors from the palette"
  end
  return { a, b }, nil, style == "smooth"
end

local function lerp(a, b, t)
  local function ch(sh) local p, q = (a >> sh) & 0xff, (b >> sh) & 0xff; return floor(p + (q - p) * t + 0.5) end
  -- a see-through end gives no color of its own
  if (a >> 24) == 0 then return (b & 0xffffff) | (ch(24) << 24) end
  if (b >> 24) == 0 then return (a & 0xffffff) | (ch(24) << 24) end
  return ch(0) | (ch(8) << 8) | (ch(16) << 16) | (ch(24) << 24)
end

local gradient = { id = "gradient", theme = "tool_gradient", preview = false,
  icon = { "#########", "########.", "#######.#", "####.#.#.", "###.#.#..", "#.#.#...#", ".#...#...", "#........", "........." },
  tip = { "Gradient", "Shift+G", "Drag from where the foreground color starts to where the background color is reached. It fills the flat surface you start on and every surface you drag over, or the selected pixels. Shift = straight or diagonal." },
  hint = "Drag = foreground to background color, also around edges | Shift = straight | Esc cancels" }
do
  -- the texels of the faces taken in so far, with their place on the start plane
  local function collect(st)
    local g = st.grad
    local list, seen = {}, {}
    local o = S().mesh.faces[g.face].o
    X.unfoldAround(g.face, function(gi, Q)
      local cells = g.region[gi]
      if cells then
        for k in pairs(cells) do
          local x, y = k % 65536, k // 65536
          if not seen[k] and X.canTexel(gi, x, y) then
            seen[k] = true
            list[#list+1] = { x, y, gi, Q[1] * (x+0.5) + Q[2] * (y+0.5) + Q[5], Q[3] * (x+0.5) + Q[4] * (y+0.5) + Q[6], 0 }
          end
        end
      end
      return true
    end, true)
    g.list = list
  end
  local function draw(lx, ly, shift)
    local s = S()
    local st = s.stroke
    local g = st and st.grad
    if not g then return end
    local bx, by, hit = X.aim(g.face, lx, ly)
    if bx then g.bx, g.by = bx, by end
    if hit and not g.region[hit.face] and s.mesh.faces[hit.face].o == s.mesh.faces[g.face].o and not (X.selCells and X.selCells()) then
      for gi in pairs(X.flatPatch(hit.face)) do g.region[gi] = X.faceCells(gi) end
      collect(st)
    end
    local ex, ey = g.bx, g.by
    if shift then ex, ey = X.shapeEnd("line", g.ax, g.ay, ex, ey) end
    local dx, dy = ex - g.ax, ey - g.ay
    local len = dx * dx + dy * dy
    local cols, smooth, n = g.cols, g.smooth, g.dither
    local steps = #cols - 1
    local B = BAYER[n]
    local a0x, a0y = g.ax + 0.5, g.ay + 0.5
    local changed = {}
    local mix = {}
    for _, c in ipairs(g.list) do
      local px, py = c[4], c[5]
      local t = len > 0 and ((px - a0x) * dx + (py - a0y) * dy) / len or 0
      if t < 0 then t = 0 elseif t > 1 then t = 1 end
      local v
      if smooth then
        -- 32 steps, dithered between them
        local q = t * 32
        local i = floor(q)
        if B and q - i > B[floor(py) % n][floor(px) % n] then i = i + 1 end
        v = mix[i]
        if not v then v = lerp(cols[1], cols[2], i / 32); mix[i] = v end
      else
        local q = t * steps
        local i = min(floor(q), steps - 1)
        if q - i > (B and B[floor(py) % n][floor(px) % n] or 0.5) then i = i + 1 end
        v = cols[i + 1]
      end
      if c[6] ~= v then c[6] = v; E.strokePixel(c[1], c[2], v, changed, c[3]) end
    end
    E.recolorAll(changed)
  end
  function gradient.down(ev, lx, ly)
    local s = S()
    local hit = E.pickAt(lx, ly)
    if not (hit and hit.tx) then return end
    if noteIfMasked(hit) then return end
    local cols, note, smooth = X.gradColors()
    if note then E.say(note) end
    E.beginStroke()
    s.stroke.grad = { face = hit.face, ax = hit.tx, ay = hit.ty, bx = hit.tx, by = hit.ty, region = X.region(hit.face),
      cols = cols, smooth = smooth, dither = gradDither() }
    collect(s.stroke)
    return true
  end
  function gradient.move(ev, lx, ly) draw(lx, ly, ev.shiftKey) end
  function gradient.up(ev, lx, ly)
    local g = S().stroke and S().stroke.grad
    if g and g.bx == g.ax and g.by == g.ay then X.cancelStroke(); E.say("Drag to draw a gradient"); return end
    E.endStroke()
  end
  function gradient.cancel() X.cancelStroke() end
end

-------------------------------------------------------------------------------
-- Pattern fill. A pattern is a picture that repeats ('#' = background color),
-- laid out in the space of the model, so it goes on from face to face.
-------------------------------------------------------------------------------
X.PATTERNS = {
  { "bricks", "Bricks", {
    ".......#", ".......#", ".......#", "########",
    "...#....", "...#....", "...#....", "########" } },
  { "planks", "Planks", {
    "...............#................",
    ".............#.#.#..............",
    "...............#................",
    "...............#................",
    "################################",
    "...............................#",
    ".#...........................#.#",
    "...............................#",
    "...............................#",
    "################################" } },
  { "stone", "Stones" },
  { "tiles", "Tiles", {
    ".......#", ".......#", ".......#", ".......#", ".......#", ".......#", ".......#", "########" } },
  { "checker", "Checker", { "....####", "....####", "....####", "....####", "####....", "####....", "####....", "####...." } },
  { "grass", "Grass", {
    "................",
    "..#.#...........",
    "...#............",
    "...........#....",
    ".........#.#....",
    "..........#.....",
    "................",
    "#..............#",
    ".....#..........",
    ".....#.......#.#",
    "..............#.",
    ".........#......",
    "................",
    "..#....#.#......",
    "..#.....#.......",
    "................" } },
  { "noise", "Noise" },
  { "dither", "Fine Dots", { ".#", "#." } },
}
-- stones: every pixel belongs to the nearest of a few fixed points (the tile
-- wraps around), a joint runs where the next pixel belongs to another stone
do
  local n = 16
  local at = { { 2.5, 2.5 }, { 8, 1.5 }, { 13.5, 3.5 }, { 5.5, 7.5 }, { 11, 8.5 }, { 0.5, 9.5 }, { 7, 13 }, { 13.5, 13 } }
  local function stone(x, y)
    local best, bd
    for i, p in ipairs(at) do
      local dx, dy = abs(x - p[1]), abs(y - p[2])
      dx, dy = min(dx, n - dx), min(dy, n - dy)
      local d = dx * dx + dy * dy * 1.4
      if not bd or d < bd then best, bd = i, d end
    end
    return best
  end
  local rows = {}
  for y = 0, n - 1 do
    local r = {}
    for x = 0, n - 1 do
      local me = stone(x, y)
      r[#r+1] = (stone((x + 1) % n, y) ~= me or stone(x, (y + 1) % n) ~= me) and "#" or "."
    end
    rows[#rows+1] = table.concat(r)
  end
  for _, p in ipairs(X.PATTERNS) do if p[1] == "stone" then p[3] = rows end end
end
local function pattern()
  for _, p in ipairs(X.PATTERNS) do if p[1] == prefs.pattern then return p end end
  return X.PATTERNS[1]
end
local function patternSize() return prefs.patternBig and 2 or 1 end

-- for a face: fn(x, y) -> true where the pattern has the background color
function X.patternOn(fi, pat, size)
  local mesh = S().mesh
  local f = mesh.faces[fi]
  local fr = M.faceFrame(mesh, f)
  if not fr then return function() return false end end
  local n = M.faceNormal(mesh, f)
  local up = upOf(n)
  local side = cross(up, n)
  -- the same direction for opposite faces, so that everything meets at the edges
  local big = 1
  for k = 2, 3 do if abs(side[k]) > abs(side[big]) + 1e-4 then big = k end end
  if side[big] < 0 then side = { -side[1], -side[2], -side[3] } end
  local down = { -up[1], -up[2], -up[3] }
  if n[2] < -0.9 then down = up end          -- undersides: like the floor above
  -- pixels per unit
  local dens = math.sqrt(abs(fr.det)) / math.sqrt(math.sqrt(max(1e-9, fr.gd)))
  if abs(dens - 1) < 0.02 then dens = 1 end
  local pic = pat[3]
  local checker = pat[1] == "checker" or pat[1] == "dither"
  local cell = pat[1] == "checker" and 4 or 1
  return function(x, y)
    local p = M.frameToWorld(fr, x + 0.5, y + 0.5)
    if checker and max(abs(n[1]), abs(n[2]), abs(n[3])) > 0.999 then
      -- cubes in space: matches around every corner
      local q = cell * size / dens
      local k = 0
      for i = 1, 3 do k = k + floor((p[i] - n[i] * 0.5 / dens) / q + 1e-4) end
      return k % 2 == 1
    end
    local u, v = floor(dot(p, side) * dens / size + 1e-4), floor(dot(p, down) * dens / size + 1e-4)
    if not pic then
      -- loose grains: one in five, now and then two in a row
      local function h(a, b) local z = math.sin(a * 127.1 + b * 311.7 + big * 17.3) * 43758.5453; return z - floor(z) end
      return h(u, v) < 0.17 or h(u - 1, v) < 0.05
    end
    local row = pic[v % #pic + 1]
    local c = u % #row + 1
    return row:sub(c, c) == "#"
  end
end

local function patternTexels(fi, whole, fn)
  local fg, bg = app.fgColor.rgbaPixel, app.bgColor.rgbaPixel
  local pat, size = pattern(), patternSize()
  for gi, cells in pairs(X.region(fi, whole)) do
    local on
    for k in pairs(cells) do
      local x, y = k % 65536, k // 65536
      if X.canTexel(gi, x, y) then
        on = on or X.patternOn(gi, pat, size)
        fn(x, y, gi, on(x, y) and bg or fg)
      end
    end
  end
end

local pattool = { id = "pattern",
  icon = { "####.####", "####.####", ".........", "##.####.#", "##.####.#", ".........", "####.####", "####.####" },
  tip = { "Pattern Fill", "P", "Fills a flat surface, or the selected pixels, with bricks, planks, stones and so on in the foreground and background color. The pattern goes on over the edges. Shift+click fills the whole object." },
  hint = "Click fills the surface | Shift+click = the whole object | the pattern is chosen above the model" }
function pattool.down(ev, lx, ly)
  local hit = E.pickAt(lx, ly)
  if not (hit and hit.tx) or noteIfMasked(hit) then return end
  E.beginStroke()
  local changed, todo = {}, {}
  patternTexels(hit.face, ev.shiftKey, function(x, y, fi, v) todo[#todo+1] = { x, y, v, fi } end)
  local s = S()
  -- (a mirror image of a pattern would not meet the pattern next to it)
  for _, p in ipairs(todo) do X.putTexel(p[1], p[2], p[3], p[4], changed) end
  for _, p in ipairs(todo) do
    for _, t in ipairs(X.twins(p[1], p[2], p[4]) or {}) do
      local k = s.mesh.faces[t[3]].o * OBJ + t[2] * 65536 + t[1]
      if not (s.stroke.base and s.stroke.base[k]) and not changed[t[2] * s.tex.w + t[1]] then X.putTexel(t[1], t[2], p[3], t[3], changed) end
    end
  end
  E.endStroke()
end
function pattool.preview(h, put)
  local s = S()
  local tw = s.tex.w
  patternTexels(h.face, s.lastShift, function(x, y, fi, v)
    if s.B.fbox[fi] then put(x, y, fi, X.inkOver(E.texFor(fi).pix[y * tw + x + 1] or 0, v, true)) end
  end)
end

-------------------------------------------------------------------------------
-- Replace Color: one color of the whole object
-------------------------------------------------------------------------------
function X.replaceColor(from, to, objs)
  local s = S()
  local n, changed = 0, {}
  for fi, f in ipairs(s.mesh.faces) do
    if f.uv and objs[f.o] then
      for k in pairs(X.faceCells(fi)) do
        local x, y = k % 65536, k // 65536
        if X.canTexel(fi, x, y) and X.paintedTexel(x, y, fi) == from then X.putTexel(x, y, to, fi, changed); n = n + 1 end
      end
    end
  end
  return n
end

local replace = { id = "replace", brush = true,
  icon = { "####.....", "#..#.....", "#..#..#..", "####..##.", "..######.", "......##.", ".....####", ".....####", ".....####" },
  tip = { "Replace Color", "K", "Click a color on the model: it becomes the foreground color everywhere on that object, or in the selected pixels. Shift+click = on all objects." },
  hint = "Click a color: all of it on this object turns into the foreground color | Shift+click = on every object" }
function replace.down(ev, lx, ly)
  local s = S()
  local hit = E.pickAt(lx, ly)
  if not (hit and hit.tx) or noteIfMasked(hit) then return end
  E.beginStroke()
  local from, to = X.paintedTexel(hit.tx, hit.ty, hit.face), app.fgColor.rgbaPixel
  if from == to then s.stroke = nil; E.say("This is the foreground color already"); return end
  local objs = { [s.mesh.faces[hit.face].o] = true }
  if ev.shiftKey then
    local hid = E.hiddenSet()
    for oi in ipairs(s.mesh.objects) do
      local l = X.activePaintLayer(oi)
      if l and not X.layerClosed(l) and not hid[oi] then objs[oi] = true end
    end
  end
  local n = X.replaceColor(from, to, objs)
  E.endStroke()
  E.say(n .. (n == 1 and " pixel" or " pixels") .. " changed color")
end

X.addTool("paint", shade, "erase")
X.addTool("paint", gradient, "fill")
X.addTool("paint", pattool, "gradient")
X.addTool("paint", replace, "pattern")
X.addToolGroup("draw", { "draw", "spray" })
X.addToolGroup("shade", { "shade", "blur" })
X.addToolGroup("fill", { "fill", "gradient", "pattern", "replace" })
X.addToolGroup("shape", { "line", "rect", "ellipse" })

-------------------------------------------------------------------------------
-- options of the current tool, over the top left corner of the view
-------------------------------------------------------------------------------
-- tool id -> function returning { { label, menu = name | action, active, tip }, ... }
X.toolOptions = {}
local function setPref(k, v) prefs[k] = v; E.requestPaint() end
local function gradItems()
  local out = {}
  for _, st in ipairs({ "two", "ramp", "smooth" }) do
    out[#out+1] = { text = "Gradient: " .. GRAD[st], tip = ({ two = "Only the foreground and background color, mixed by dithering",
      ramp = "Goes through the palette colors that lie between the two", smooth = "Makes new colors in between" })[st],
      check = function() return gradStyle() == st end, action = function() setPref("gradStyle", st) end }
  end
  return out
end
local function ditherItems()
  local out = {}
  for _, d in ipairs({ 0, 2, 4, 8 }) do
    out[#out+1] = { text = d == 0 and "Dither: None" or ("Dither: " .. d .. "x" .. d), tip = "The dot pattern between two colors of a gradient",
      check = function() return gradDither() == d end, action = function() setPref("gradDither", d) end }
  end
  return out
end
local function patternItems()
  local out = {}
  for _, p in ipairs(X.PATTERNS) do
    out[#out+1] = { text = "Pattern: " .. p[2], tip = "Pattern Fill uses this one, in the foreground and background color",
      check = function() return pattern() == p end, action = function() setPref("pattern", p[1]); if S().mode == "paint" then S().paintTool = "pattern" end end }
  end
  out[#out+1] = "-"
  out[#out+1] = { text = "Pattern Twice as Big", tip = "Every dot of the pattern is 2 x 2 pixels", check = function() return prefs.patternBig == true end,
    action = function() setPref("patternBig", not prefs.patternBig) end }
  return out
end
X.menuAdd("gradstyle", gradItems)
X.menuAdd("graddither", ditherItems)
X.menuAdd("patterns", patternItems)
X.menuAdd("brush", { { text = "Pattern", sub = "patterns" }, { text = "Gradient Colors", sub = "gradstyle" }, { text = "Gradient Dithering", sub = "graddither" } },
  { before = "Mirror X" })
X.menuAdd("brush", { { text = "Paint All Alike", key = "J", check = function() return S().alike end, action = X.toggleAlike } }, { after = "Mirror X" })
X.MENU_TIPS["Paint All Alike"] = "Every stroke repeats on all faces of the same form and size, e.g. the 4 sides of a box"
X.FIND_WORDS["Paint All Alike"] = "same faces repeat sides instances copy symmetry"
X.FIND_WORDS["Shade"] = "lighten darken shading ink dodge burn ramp"
X.FIND_WORDS["Gradient"] = "dither blend fade bayer"
X.FIND_WORDS["Dither: "] = "gradient bayer"
X.FIND_WORDS["Pattern"] = "texture bricks planks stone tiles checker grass noise wood wall"
X.FIND_WORDS["Replace Color"] = "swap recolor change"

local MIRROR_TIP, ALIKE_TIP = E.TIPS.mirror, { "Paint all alike", "J", "Every stroke repeats on all faces of the same form and size: paint one side of a box and get all four, each the right way up." }
local FILLED = { label = "Filled", tip = { "Filled", nil, "Rectangles and ellipses are filled instead of outlined." } }
X.toolOptions.gradient = function() return {
  { label = GRAD[gradStyle()], menu = "gradstyle", tip = { "Gradient colors", nil, "Only the two colors, the palette colors between them, or new colors." } },
  { label = gradDither() == 0 and "No dither" or ("Dither " .. gradDither() .. "x" .. gradDither()), menu = "graddither", tip = { "Dithering", nil, "The dot pattern between two colors." } } } end
X.toolOptions.pattern = function() return {
  { label = pattern()[2], menu = "patterns", tip = { "Pattern", nil, "Bricks, planks, stones, tiles, checker, grass, noise." } },
  { label = "x2", active = prefs.patternBig, action = function() setPref("patternBig", not prefs.patternBig) end, tip = { "Twice as big", nil, "Every dot of the pattern is 2 x 2 pixels." } } } end
X.toolOptions.shade = function() return {
  { label = "Lighter", active = not prefs.shadeDark, action = function() setPref("shadeDark", false) end, tip = { "Lighter", nil, "The brush lightens; Shift darkens." } },
  { label = "Darker", active = prefs.shadeDark == true, action = function() setPref("shadeDark", true) end, tip = { "Darker", nil, "The brush darkens; Shift lightens." } } } end
local function filled() return { { label = FILLED.label, tip = FILLED.tip, active = S().shapeFilled, action = function() S().shapeFilled = not S().shapeFilled end } } end
X.toolOptions.rect, X.toolOptions.ellipse = filled, filled

-- changes when an option that the hover picture depends on does
function X.optionKey() return tostring(prefs.pattern) .. (prefs.patternBig and "2" or "1") .. (prefs.shadeDark and "d" or "l") end

local PAINTS = { draw = true, erase = true, spray = true, blur = true, shade = true, line = true, rect = true, ellipse = true, fill = true, gradient = true, pattern = true, movepix = true }
X.onOverlay(function(gc, vx, vy)
  local s = S()
  if s.mode ~= "paint" or #s.mesh.objects == 0 then return end
  local list = {}
  local f = X.toolOptions[s.paintTool]
  if f then for _, o in ipairs(f()) do o.style = "btn"; list[#list+1] = o end end
  if PAINTS[s.paintTool] then
    list[#list+1] = { label = "Mirror", gap = f ~= nil, active = s.mirror, tip = MIRROR_TIP, action = X.toggleMirror }
    list[#list+1] = { label = "All alike", active = s.alike, tip = ALIKE_TIP, action = X.toggleAlike }
  end
  local _, _, vw = E.viewport()
  local right = vx + vw - (s.outlinerOpen and X.outW() + 8 or 0) - 70      -- (the view ball)
  local x, y, h = vx + 4, vy + 4, 16
  for _, o in ipairs(list) do
    local w = E.textW(gc, o.label) + 12
    if o.gap then x = x + 6 end
    if x + w > right then break end
    local mx = x
    E.button(gc, x, y, w, h, { label = o.label, active = o.active or (o.menu and s.menu and s.menu.name == o.menu), tip = o.tip, menu = o.menu,
      action = o.action or function() E.openMenu(o.menu, mx, y + h); s.menu.float = true end })
    x = x + w + 1
  end
end)

X.onKey(function(k, shift, ctrl, alt)
  local s = S()
  if s.mode ~= "paint" or ctrl or alt or s.float then return false end
  if k == "h" and not shift then s.paintTool = "shade"
  elseif k == "g" and shift then s.paintTool = "gradient"
  elseif k == "p" and not shift then s.paintTool = "pattern"
  elseif k == "k" and not shift then s.paintTool = "replace"
  elseif k == "j" and not shift then X.toggleAlike()
  else return false end
  return true
end)

local ph = X.HELP.paint
ph[#ph+1] = { "Shift + Shade", "darker instead of lighter" }
ph[#ph+1] = { "Shift + Pattern, Replace Color", "the whole object / every object" }
ph[#ph+1] = { "Click a used tool, right click", "the other tools behind that button" }
end
