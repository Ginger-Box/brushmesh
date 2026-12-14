-- Pixel 3D: software rasterizer.
-- Draws the mesh into a small pixel buffer (canvas size / pixel scale) with a
-- z-buffer, nearest-neighbour texture sampling and flat per-face shading.
-- The buffer is then blown up with integer scaling, which is where the
-- crisp "stepped" pixel look comes from.

local R = {}

local floor, ceil, min, max, sqrt = math.floor, math.ceil, math.min, math.max, math.sqrt
local NEAR = 0.05

-------------------------------------------------------------------------------
-- camera
-------------------------------------------------------------------------------
function R.newCamera()
  return {
    yaw = math.rad(35), pitch = math.rad(25), dist = 48,
    target = { 0, 8, 0 }, fov = math.rad(50), ortho = false,
  }
end

-- Builds view basis + projection params for a buffer of size w x h.
function R.setup(cam, w, h)
  local cp, sp = math.cos(cam.pitch), math.sin(cam.pitch)
  local cy, sy = math.cos(cam.yaw), math.sin(cam.yaw)
  local back = { cp * sy, sp, cp * cy }                 -- from target to eye
  local eye = { cam.target[1] + back[1]*cam.dist, cam.target[2] + back[2]*cam.dist, cam.target[3] + back[3]*cam.dist }
  local f = { -back[1], -back[2], -back[3] }            -- forward
  local r = { -f[3], 0, f[1] }                          -- forward x up(0,1,0)
  local rl = sqrt(r[1]*r[1] + r[3]*r[3])
  if rl < 1e-6 then r = { 1, 0, 0 } else r = { r[1]/rl, 0, r[3]/rl } end
  local u = { r[2]*f[3]-r[3]*f[2], r[3]*f[1]-r[1]*f[3], r[1]*f[2]-r[2]*f[1] }
  local focal = (h / 2) / math.tan(cam.fov / 2)
  return {
    eye = eye, f = f, r = r, u = u, w = w, h = h,
    cx = w / 2, cy = h / 2, focal = focal,
    ortho = cam.ortho, k = focal / cam.dist,   -- ortho: pixels per unit
  }
end

function R.toView(V, p)
  local dx, dy, dz = p[1]-V.eye[1], p[2]-V.eye[2], p[3]-V.eye[3]
  return dx*V.r[1]+dy*V.r[2]+dz*V.r[3], dx*V.u[1]+dy*V.u[2]+dz*V.u[3], dx*V.f[1]+dy*V.f[2]+dz*V.f[3]
end

-- view space -> buffer coords (sx, sy, depth); returns nil when behind camera
function R.projectView(V, x, y, z)
  if V.ortho then
    return V.cx + x * V.k, V.cy - y * V.k, z
  end
  if z < NEAR then return nil end
  return V.cx + x * V.focal / z, V.cy - y * V.focal / z, z
end

function R.project(V, p)
  local x, y, z = R.toView(V, p)
  return R.projectView(V, x, y, z)
end

-- world units per buffer pixel at view depth z (used to turn mouse motion into movement)
function R.unitsPerPixel(V, z)
  if V.ortho then return 1 / V.k end
  return max(z, NEAR) / V.focal
end

-------------------------------------------------------------------------------
-- frame buffers
-------------------------------------------------------------------------------
function R.newBuffers(w, h)
  return { w = w, h = h, color = {}, depth = {}, face = {}, tu = {}, tv = {} }
end

local function clear(B, bg)
  local color, depth, face = B.color, B.depth, B.face
  local n = B.w * B.h
  for i = 1, n do color[i] = bg; depth[i] = math.huge; face[i] = 0 end
end

-------------------------------------------------------------------------------
-- triangle rasterization (perspective-correct UVs)
-- verts: {sx, sy, z, u, v}
-------------------------------------------------------------------------------
local function rasterTri(B, V, a, b, c, fi, shade, tex, opts)
  local ax, ay, bx, by, cx, cy = a[1], a[2], b[1], b[2], c[1], c[2]
  local area = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)
  if area > -1e-9 and area < 1e-9 then return end
  local W, H = B.w, B.h
  local x0 = max(0, floor(min(ax, bx, cx)))
  local x1 = min(W - 1, ceil(max(ax, bx, cx)))
  local y0 = max(0, floor(min(ay, by, cy)))
  local y1 = min(H - 1, ceil(max(ay, by, cy)))
  if x0 > x1 or y0 > y1 then return end

  -- per-vertex 1/w weights (w = z in perspective, 1 in ortho)
  local ortho = V.ortho
  local wa = ortho and 1 or 1 / a[3]
  local wb = ortho and 1 or 1 / b[3]
  local wc = ortho and 1 or 1 / c[3]
  local ua, va, ub, vb, uc, vc = a[4]*wa, a[5]*wa, b[4]*wb, b[5]*wb, c[4]*wc, c[5]*wc
  local za, zb, zc = a[3]*wa, b[3]*wb, c[3]*wc
  local inv = 1 / area

  local color, depth, face, tu, tv = B.color, B.depth, B.face, B.tu, B.tv
  local texW, texH, texPix = tex and tex.w or 0, tex and tex.h or 0, tex and tex.pix
  local hasUV = a[4] ~= nil and tex ~= nil
  local baseR, baseG, baseB = opts.baseR, opts.baseG, opts.baseB
  local checker = opts.checker
  local tintSel = opts.selected

  for y = y0, y1 do
    local py = y + 0.5
    local row = y * W
    for x = x0, x1 do
      local px = x + 0.5
      local w0 = ((bx - px) * (cy - py) - (by - py) * (cx - px)) * inv
      local w1 = ((cx - px) * (ay - py) - (cy - py) * (ax - px)) * inv
      local w2 = 1 - w0 - w1
      if w0 >= -1e-7 and w1 >= -1e-7 and w2 >= -1e-7 then
        local iw = w0 * wa + w1 * wb + w2 * wc
        local z = (w0 * za + w1 * zb + w2 * zc) / iw
        local idx = row + x + 1
        if z < depth[idx] then
          depth[idx] = z
          face[idx] = fi
          local r, g, bl, al
          if hasUV then
            local u = (w0 * ua + w1 * ub + w2 * uc) / iw
            local v = (w0 * va + w1 * vb + w2 * vc) / iw
            local txi, tyi = floor(u), floor(v)
            if txi < 0 then txi = 0 elseif txi >= texW then txi = texW - 1 end
            if tyi < 0 then tyi = 0 elseif tyi >= texH then tyi = texH - 1 end
            tu[idx], tv[idx] = txi, tyi
            local p = texPix[tyi * texW + txi + 1] or 0
            al = (p >> 24) & 0xff
            if al == 0 then
              local c = ((txi + tyi) % 2 == 0) and checker[1] or checker[2]
              r, g, bl = c, c, c
            else
              r, g, bl = p & 0xff, (p >> 8) & 0xff, (p >> 16) & 0xff
              if al < 255 then -- blend over neutral
                local c = checker[1]
                r = (r * al + c * (255 - al)) // 255
                g = (g * al + c * (255 - al)) // 255
                bl = (bl * al + c * (255 - al)) // 255
              end
            end
          else
            tu[idx], tv[idx] = nil, nil
            r, g, bl = baseR, baseG, baseB
          end
          r, g, bl = floor(r * shade), floor(g * shade), floor(bl * shade)
          if tintSel then
            r = (r * 3 + 255) // 4; g = (g * 3 + 150) // 4; bl = (bl * 3) // 4
          end
          if r > 255 then r = 255 end
          if g > 255 then g = 255 end
          if bl > 255 then bl = 255 end
          color[idx] = 0xff000000 | (bl << 16) | (g << 8) | r
        end
      end
    end
  end
end

-- clip a view-space polygon against the near plane (perspective only)
local function clipNear(poly)
  local out = {}
  local n = #poly
  for i = 1, n do
    local a, b = poly[i], poly[i % n + 1]
    local ain, bin = a[3] >= NEAR, b[3] >= NEAR
    if ain then out[#out+1] = a end
    if ain ~= bin then
      local t = (NEAR - a[3]) / (b[3] - a[3])
      local p = {}
      for k = 1, 5 do
        if a[k] then p[k] = a[k] + (b[k] - a[k]) * t end
      end
      out[#out+1] = p
    end
  end
  return out
end

-------------------------------------------------------------------------------
-- lines (Bresenham, depth tested) -- they come out as proper pixel-art lines
-------------------------------------------------------------------------------
local function plot(B, x, y, z, col, bias)
  if x < 0 or y < 0 or x >= B.w or y >= B.h then return end
  local idx = y * B.w + x + 1
  if z == nil or z <= B.depth[idx] + bias + z * 0.015 then B.color[idx] = col end
end

local function line2D(B, x0, y0, z0, x1, y1, z1, col, bias)
  x0, y0, x1, y1 = floor(x0), floor(y0), floor(x1), floor(y1)
  local dx, dy = math.abs(x1 - x0), -math.abs(y1 - y0)
  local sx, sy = x0 < x1 and 1 or -1, y0 < y1 and 1 or -1
  local err = dx + dy
  local steps = max(dx, -dy)
  if steps > 4000 then return end
  local i = 0
  while true do
    local t = steps > 0 and i / steps or 0
    local z = z0 and (z0 + (z1 - z0) * t) or nil
    plot(B, x0, y0, z, col, bias)
    if x0 == x1 and y0 == y1 then break end
    local e2 = 2 * err
    if e2 >= dy then err = err + dy; x0 = x0 + sx end
    if e2 <= dx then err = err + dx; y0 = y0 + sy end
    i = i + 1
  end
end

-- 3D line with near clipping; depth tested unless xray
function R.line3D(B, V, p, q, col, xray, bias)
  local ax, ay, az = R.toView(V, p)
  local bx, by, bz = R.toView(V, q)
  if not V.ortho then
    if az < NEAR and bz < NEAR then return end
    if az < NEAR then
      local t = (NEAR - az) / (bz - az)
      ax, ay, az = ax + (bx-ax)*t, ay + (by-ay)*t, NEAR
    elseif bz < NEAR then
      local t = (NEAR - bz) / (az - bz)
      bx, by, bz = bx + (ax-bx)*t, by + (ay-by)*t, NEAR
    end
  end
  local x0, y0, z0 = R.projectView(V, ax, ay, az)
  local x1, y1, z1 = R.projectView(V, bx, by, bz)
  if not x0 or not x1 then return end
  if xray then z0, z1 = nil, nil end
  line2D(B, x0, y0, z0, x1, y1, z1, col, bias or 0.15)
end

local function rgba(r, g, b, a) return ((a or 255) << 24) | (b << 16) | (g << 8) | r end
R.rgba = rgba

-------------------------------------------------------------------------------
-- main render
-- state: { mesh, tex = {w,h,pix}, sel, showWire, xray, shading, editing, showGrid }
-------------------------------------------------------------------------------
function R.render(B, V, st)
  local mesh = st.mesh
  local bg = rgba(46, 46, 52)
  clear(B, bg)

  -- headlight from upper left, in view space
  local L = { -0.45, 0.65, -0.6 }
  local ll = sqrt(L[1]*L[1] + L[2]*L[2] + L[3]*L[3])
  L = { L[1]/ll, L[2]/ll, L[3]/ll }

  local opts = { baseR = 170, baseG = 150, baseB = 160, checker = { 200, 185 } }
  local verts = mesh.verts

  -- view-space vertex cache
  local vv = {}
  for i, p in ipairs(verts) do
    local x, y, z = R.toView(V, p)
    vv[i] = { x, y, z }
  end

  local MeshLib = st.MeshLib
  for fi, f in ipairs(mesh.faces) do
    local n = MeshLib.faceNormal(mesh, f)
    local nx = n[1]*V.r[1] + n[2]*V.r[2] + n[3]*V.r[3]
    local ny = n[1]*V.u[1] + n[2]*V.u[2] + n[3]*V.u[3]
    local nz = n[1]*V.f[1] + n[2]*V.f[2] + n[3]*V.f[3]
    local backface = nz > 0
    if st.shading then
      local d = -(nx*L[1] + ny*L[2] + nz*L[3])
      if backface then d = -d end
      st._shade = 0.55 + 0.45 * max(0, d)
      if backface then st._shade = st._shade * 0.6 end
    else
      st._shade = backface and 0.7 or 1
    end

    local poly = {}
    for k, vi in ipairs(f.v) do
      local p = vv[vi]
      local uv = f.uv and f.uv[k]
      poly[k] = { p[1], p[2], p[3], uv and uv[1], uv and uv[2] }
    end
    if not V.ortho then poly = clipNear(poly) end
    if #poly >= 3 then
      local sp = {}
      for k, p in ipairs(poly) do
        local sx, sy, z = R.projectView(V, p[1], p[2], p[3])
        if not sx then sp = nil break end
        sp[k] = { sx, sy, z, p[4], p[5] }
      end
      if sp then
        opts.selected = st.editing and st.sel.mode == "face" and st.sel.faces[fi]
        local hasUV = f.uv ~= nil
        local tex = hasUV and st.tex or nil
        for k = 2, #sp - 1 do
          rasterTri(B, V, sp[1], sp[k], sp[k+1], fi, st._shade, tex, opts)
        end
      end
    end
  end

  -- floor grid + axes
  if st.showGrid then
    local gcol = rgba(70, 70, 80)
    local step, ext = 8, 64
    for i = -ext, ext, step do
      if i ~= 0 then
        R.line3D(B, V, { i, 0, -ext }, { i, 0, ext }, gcol, false, 0.3)
        R.line3D(B, V, { -ext, 0, i }, { ext, 0, i }, gcol, false, 0.3)
      end
    end
    R.line3D(B, V, { -ext, 0, 0 }, { ext, 0, 0 }, rgba(170, 60, 60), false, 0.3)
    R.line3D(B, V, { 0, 0, -ext }, { 0, 0, ext }, rgba(60, 90, 180), false, 0.3)
  end

  -- wireframe and vertices while modeling
  if st.editing then
    local wcol = rgba(20, 20, 24)
    local scol = rgba(255, 150, 40)
    local selV = st.selVerts or {}
    local drawn = {}
    for _, f in ipairs(mesh.faces) do
      local n = #f.v
      for k = 1, n do
        local a, b = f.v[k], f.v[k % n + 1]
        local key = a < b and (a * 1000003 + b) or (b * 1000003 + a)
        if not drawn[key] then
          drawn[key] = true
          local col = (selV[a] and selV[b]) and scol or wcol
          R.line3D(B, V, verts[a], verts[b], col, st.xray)
        end
      end
    end
    if st.sel.mode == "vert" then
      for i, p in ipairs(verts) do
        local sx, sy, z = R.project(V, p)
        if sx then
          local col = st.sel.verts[i] and scol or rgba(240, 240, 240)
          local x, y = floor(sx), floor(sy)
          local zz = st.xray and nil or z
          plot(B, x, y, zz, col, 0.3)
          plot(B, x + 1, y, zz, col, 0.3)
          plot(B, x, y + 1, zz, col, 0.3)
          plot(B, x + 1, y + 1, zz, col, 0.3)
        end
      end
    end
  end
end

-- pack the color buffer into an Aseprite Image in one call
function R.toImage(B, img)
  local parts = {}
  local color = B.color
  local pack = string.pack
  local rowFmt = "<" .. string.rep("I4", B.w)
  for y = 0, B.h - 1 do
    local o = y * B.w
    parts[#parts+1] = pack(rowFmt, table.unpack(color, o + 1, o + B.w))
  end
  img.bytes = table.concat(parts)
end

-- nearest visible vertex to buffer point (bx,by) within radius (buffer px)
function R.pickVertex(B, V, mesh, bx, by, radius, xray)
  local best, bestD = nil, radius * radius
  for i, p in ipairs(mesh.verts) do
    local sx, sy, z = R.project(V, p)
    if sx then
      local d = (sx - bx)^2 + (sy - by)^2
      if d <= bestD then
        local visible = true
        if not xray then
          local ix, iy = floor(sx), floor(sy)
          if ix >= 0 and iy >= 0 and ix < B.w and iy < B.h then
            visible = z <= B.depth[iy * B.w + ix + 1] + 0.5
          end
        end
        if visible then best, bestD = i, d end
      end
    end
  end
  return best
end

function R.vertexVisible(B, V, p, xray)
  local sx, sy, z = R.project(V, p)
  if not sx then return false end
  if xray then return true, sx, sy end
  local ix, iy = floor(sx), floor(sy)
  if ix < 0 or iy < 0 or ix >= B.w or iy >= B.h then return false end
  return z <= B.depth[iy * B.w + ix + 1] + 0.5, sx, sy
end

return R
