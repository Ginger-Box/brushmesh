-- Pixel 3D: software rasterizer.
-- Draws the mesh into a small pixel buffer (canvas size / pixel scale) with a
-- z-buffer, nearest-neighbour texture sampling and flat per-face shading.
-- The buffer is then blown up with integer scaling, which is where the
-- crisp "stepped" pixel look comes from.

local R = {}

local floor, ceil, min, max, sqrt, abs = math.floor, math.ceil, math.min, math.max, math.sqrt, math.abs
local NEAR = 0.05
R.BG = 0xff393939 -- Blender-like viewport grey (57,57,57)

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
-- color: 0xAABBGGRR, depth: view z, face: face index (0 = none),
-- texel: texture pixel index (y*texW + x) or -1
-------------------------------------------------------------------------------
function R.newBuffers(w, h)
  local n = w * h
  local B = { w = w, h = h, color = {}, depth = {}, face = {}, texel = {}, fbox = {},
              tplColor = {}, tplDepth = {}, tplZero = {}, tplNeg = {} }
  local bg = R.BG
  for i = 1, n do
    B.tplColor[i] = bg; B.tplDepth[i] = math.huge; B.tplZero[i] = 0; B.tplNeg[i] = -1
  end
  return B
end

-- Clears only what the last render touched: the rest is still background.
-- table.move runs in C, so this costs next to nothing.
local function clear(B)
  local W = B.w
  local d = B.drawn          -- { x0, y0, x1, y1 } of the last render, false = nothing drawn
  if d == nil then d = { 0, 0, W - 1, B.h - 1 } end
  if d then
    local x0, y0, x1, y1 = d[1], d[2], d[3], d[4]
    if x0 == 0 and x1 == W - 1 then
      local i, j = y0 * W + 1, (y1 + 1) * W
      table.move(B.tplColor, i, j, i, B.color)
      table.move(B.tplDepth, i, j, i, B.depth)
      table.move(B.tplZero, i, j, i, B.face)
      table.move(B.tplNeg, i, j, i, B.texel)
    else
      for y = y0, y1 do
        local i, j = y * W + x0 + 1, y * W + x1 + 1
        table.move(B.tplColor, i, j, i, B.color)
        table.move(B.tplDepth, i, j, i, B.depth)
        table.move(B.tplZero, i, j, i, B.face)
        table.move(B.tplNeg, i, j, i, B.texel)
      end
    end
  end
  B.fbox = {}
  B.fshade = {}
  B.fsel = {}
  if B.pshade == nil or next(B.pshade) ~= nil then B.pshade = {} end
end

-------------------------------------------------------------------------------
-- triangle rasterization: walks the two edges down the rows and fills the
-- span between them, stepping the attributes from pixel to pixel.
-- A pixel belongs to the triangle when its center is inside or on the edge, so
-- neighbours that share an edge leave no gap (the first one drawn keeps it).
-- q is 1/z in perspective and z itself in ortho; u, v are multiplied by 1/z in
-- perspective. as, bs, cs: light per corner (smooth light) or nil.
-------------------------------------------------------------------------------
local EDGE = 1e-5             -- pixels: a center this close to an edge counts as on it
local TIE = 1e-5              -- texels: a sample exactly between two texels takes the higher one
local NEARER = 1 + 1e-6       -- surfaces in the same plane: the first one drawn stays (no speckles)
local ORTHO_TIE = 1e-5

local function rasterTri(B, persp, fi, shade, sel, tex, flat,
                         ax, ay, aq, au, av, bx, by, bq, bu, bv, cx, cy, cq, cu, cv, as, bs, cs)
  local area = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)
  if area > -1e-9 and area < 1e-9 then return end
  -- corners from top to bottom
  local tx, ty, mx, my, lx, ly = ax, ay, bx, by, cx, cy
  if my < ty then tx, ty, mx, my = mx, my, tx, ty end
  if ly < my then
    mx, my, lx, ly = lx, ly, mx, my
    if my < ty then tx, ty, mx, my = mx, my, tx, ty end
  end
  local W = B.w
  local y0, y1 = -((0.5 - ty) // 1), (ly - 0.5) // 1
  if y0 < 0 then y0 = 0 end
  if y1 > B.h - 1 then y1 = B.h - 1 end
  if y0 > y1 then return end
  local sLong = (lx - tx) / (ly - ty)
  local sTop = my > ty and (mx - tx) / (my - ty) or 0
  local sLow = ly > my and (lx - mx) / (ly - my) or 0

  -- attribute planes: value = base + dx * x + dy * y at the center of pixel (x, y)
  local inv = 1 / area
  local k1, k2, k3, k4 = (by - cy) * inv, (cy - ay) * inv, (cx - bx) * inv, (ax - cx) * inv
  local ox, oy = 0.5 - cx, 0.5 - cy
  local d1, d2 = aq - cq, bq - cq
  local qx, qy = d1 * k1 + d2 * k2, d1 * k3 + d2 * k4
  local q0 = cq + qx * ox + qy * oy
  local ux, uy, u0, vx, vy, v0
  local texW, texH, pix
  if tex then
    d1, d2 = au - cu, bu - cu
    ux, uy = d1 * k1 + d2 * k2, d1 * k3 + d2 * k4
    u0 = cu + ux * ox + uy * oy
    d1, d2 = av - cv, bv - cv
    vx, vy = d1 * k1 + d2 * k2, d1 * k3 + d2 * k4
    v0 = cv + vx * ox + vy * oy
    texW, texH, pix = tex.w, tex.h, tex.pix
  end
  local color, depth, face, texel = B.color, B.depth, B.face, B.texel
  local shadeTexel = R.shadeTexel
  -- most neighbouring pixels show the same texel or the same color: keep the last
  local lastX, lastY, ti, lastP, col = -1, -1, 0, -1, 0
  local simple = tex and not sel and shade <= 1

  for y = y0 | 0, y1 | 0 do
    local yc = y + 0.5
    local xl = tx + (yc - ty) * sLong
    local xr
    if yc < my then xr = tx + (yc - ty) * sTop else xr = mx + (yc - my) * sLow end
    if xl > xr then xl, xr = xr, xl end
    xl, xr = -((0.5 + EDGE - xl) // 1), (xr - 0.5 + EDGE) // 1
    if xl < 0 then xl = 0 end
    if xr > W - 1 then xr = W - 1 end
    if xl <= xr then
      local row = y * W + 1
      local q = q0 + qy * y + qx * xl
      if as then
        -- smooth light (ortho only): a shade per pixel, remembered for the baker
        d1, d2 = as - cs, bs - cs
        local sx = d1 * k1 + d2 * k2
        local s = cs + sx * ox + (d1 * k3 + d2 * k4) * (oy + y) + sx * xl
        local u, v
        if tex then u, v = u0 + uy * y + ux * xl + TIE, v0 + vy * y + vx * xl + TIE end
        local pshade = B.pshade
        for idx = row + (xl | 0), row + (xr | 0) do
          if q + ORTHO_TIE < depth[idx] then
            depth[idx] = q
            face[idx] = fi
            pshade[idx] = s
            if tex then
              local x, yy = u // 1, v // 1
              if x < 0 then x = 0 elseif x >= texW then x = texW - 1 end
              if yy < 0 then yy = 0 elseif yy >= texH then yy = texH - 1 end
              ti = (yy * texW + x) | 0
              texel[idx] = ti
              color[idx] = shadeTexel(pix[ti + 1] or 0, x | 0, yy | 0, s, sel)
            else
              texel[idx] = -1
              color[idx] = R.shadeTexel(R.CLAY, 0, 0, s)
            end
          end
          q = q + qx; s = s + sx
          if tex then u = u + ux; v = v + vx end
        end
      elseif not tex then
        local pshade = B.pshade
        for idx = row + (xl | 0), row + (xr | 0) do
          local z, near = q, q + ORTHO_TIE
          if persp then z = 1 / q; near = z * NEARER end
          if near < depth[idx] then
            depth[idx] = z
            face[idx] = fi
            texel[idx] = -1
            color[idx] = flat
            pshade[idx] = nil
          end
          q = q + qx
        end
      elseif persp then
        local u, v = u0 + uy * y + ux * xl, v0 + vy * y + vx * xl
        for idx = row + (xl | 0), row + (xr | 0) do
          local z = 1 / q
          if z * NEARER < depth[idx] then
            depth[idx] = z
            face[idx] = fi
            local x, yy = (u * z + TIE) // 1, (v * z + TIE) // 1
            if x ~= lastX or yy ~= lastY then
              lastX, lastY = x, yy
              if x < 0 then x = 0 elseif x >= texW then x = texW - 1 end
              if yy < 0 then yy = 0 elseif yy >= texH then yy = texH - 1 end
              ti = (yy * texW + x) | 0
              local p = pix[ti + 1] or 0
              if p ~= lastP then
                if simple and p >= 0xff000000 then
                  lastP = p
                  col = 0xff000000 | (((p >> 16 & 0xff) * shade) // 1 | 0) << 16
                    | (((p >> 8 & 0xff) * shade) // 1 | 0) << 8 | (((p & 0xff) * shade) // 1 | 0)
                else
                  lastP = -1
                  col = shadeTexel(p, x | 0, yy | 0, shade, sel)
                end
              end
            end
            texel[idx] = ti
            color[idx] = col
          end
          q = q + qx; u = u + ux; v = v + vx
        end
      else
        local u, v = u0 + uy * y + ux * xl + TIE, v0 + vy * y + vx * xl + TIE
        local pshade = B.pshade
        for idx = row + (xl | 0), row + (xr | 0) do
          if q + ORTHO_TIE < depth[idx] then
            depth[idx] = q
            face[idx] = fi
            local x, yy = u // 1, v // 1
            if x ~= lastX or yy ~= lastY then
              lastX, lastY = x, yy
              if x < 0 then x = 0 elseif x >= texW then x = texW - 1 end
              if yy < 0 then yy = 0 elseif yy >= texH then yy = texH - 1 end
              ti = (yy * texW + x) | 0
              local p = pix[ti + 1] or 0
              if p ~= lastP then
                if simple and p >= 0xff000000 then
                  lastP = p
                  col = 0xff000000 | (((p >> 16 & 0xff) * shade) // 1 | 0) << 16
                    | (((p >> 8 & 0xff) * shade) // 1 | 0) << 8 | (((p & 0xff) * shade) // 1 | 0)
                else
                  lastP = -1
                  col = shadeTexel(p, x | 0, yy | 0, shade, sel)
                end
              end
            end
            texel[idx] = ti
            color[idx] = col
            pshade[idx] = nil
          end
          q = q + qx; u = u + ux; v = v + vx
        end
      end
    end
  end
end

-- clip a view-space polygon { x, y, z, u, v } against the near plane (perspective only)
local function clipNear(poly)
  local out = {}
  local n = #poly
  for i = 1, n do
    local a, b = poly[i], poly[i % n + 1]
    local ain, bin = a[3] >= NEAR, b[3] >= NEAR
    if ain then out[#out+1] = a end
    if ain ~= bin then
      local t = (NEAR - a[3]) / (b[3] - a[3])
      out[#out+1] = { a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, NEAR,
                      a[4] + (b[4] - a[4]) * t, a[5] + (b[5] - a[5]) * t }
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
R.CHECKER = { 200, 185 }

-- color of one textured screen pixel (same math as the rasterizer)
function R.shadeTexel(p, txi, tyi, shade, sel)
  local ck1 = R.CHECKER[1]
  local al = (p >> 24) & 0xff
  local r, g, bl
  if al == 0 then
    local ck = ((txi + tyi) % 2 == 0) and ck1 or R.CHECKER[2]
    r, g, bl = ck, ck, ck
  else
    r, g, bl = p & 0xff, (p >> 8) & 0xff, (p >> 16) & 0xff
    if al < 255 then
      r = (r * al + ck1 * (255 - al)) // 255
      g = (g * al + ck1 * (255 - al)) // 255
      bl = (bl * al + ck1 * (255 - al)) // 255
    end
  end
  r, g, bl = floor(r * shade), floor(g * shade), floor(bl * shade)
  if sel then r = (r * 3 + 255) // 4; g = (g * 3 + 150) // 4; bl = (bl * 3) // 4 end
  if r > 255 then r = 255 end
  if g > 255 then g = 255 end
  if bl > 255 then bl = 255 end
  return 0xff000000 | (bl << 16) | (g << 8) | r
end

-------------------------------------------------------------------------------
-- what the renderer remembers about a model between frames: face normals, the
-- list of edges and the vertices as seen by the last camera. Every render checks
-- it against the mesh itself (cheaper than computing it again), so meshes can be
-- edited in place without telling anyone.
-------------------------------------------------------------------------------
local geoCache = setmetatable({}, { __mode = "k" })

local function geometry(mesh)
  local G = geoCache[mesh.faces]
  if not G then
    G = { px = {}, py = {}, pz = {}, X = {}, Y = {}, Z = {}, sx = {}, sy = {}, iz = {},
          nx = {}, ny = {}, nz = {}, nd = {}, v1 = {}, v2 = {}, v3 = {}, v4 = {}, more = {}, o = {},
          shape = 0, topo = 0, nf = 0, nv = 0 }
    geoCache[mesh.faces] = G
  end
  return G
end

-- brings normals up to date; G.topo / G.shape count changes of faces / positions
local function syncGeometry(G, mesh)
  local verts, faces = mesh.verts, mesh.faces
  local px, py, pz = G.px, G.py, G.pz
  local nv, nf = #verts, #faces
  local moved, movedAll = nil, G.nv ~= nv
  for i = 1, nv do
    local p = verts[i]
    local x, y, z = p[1], p[2], p[3]
    if x ~= px[i] or y ~= py[i] or z ~= pz[i] then
      px[i], py[i], pz[i] = x, y, z
      moved = moved or {}
      moved[i] = true
    end
  end
  for i = nv + 1, G.nv do px[i] = nil end
  G.nv = nv
  local topo = G.nf ~= nf
  local v1, v2, v3, v4, more, fo = G.v1, G.v2, G.v3, G.v4, G.more, G.o
  local nx, ny, nz, nd = G.nx, G.ny, G.nz, G.nd
  for fi = 1, nf do
    local f = faces[fi]
    local v = f.v
    local a, b, c, d = v[1], v[2], v[3], v[4] or 0
    local stale = movedAll
    if a ~= v1[fi] or b ~= v2[fi] or c ~= v3[fi] or d ~= v4[fi] or f.o ~= fo[fi] then
      v1[fi], v2[fi], v3[fi], v4[fi], fo[fi] = a, b, c, d, f.o
      stale, topo = true, true
    end
    local m = more[fi]
    if v[5] or m then
      local same = m ~= nil and #m == #v
      if same then for k = 5, #v do if m[k] ~= v[k] then same = false break end end end
      if not same then
        more[fi] = v[5] and table.move(v, 1, #v, 1, {}) or nil
        stale, topo = true, true
      end
      if moved and not stale then for k = 5, #v do if moved[v[k]] then stale = true break end end end
    end
    if moved and not stale then stale = moved[a] or moved[b] or moved[c] or moved[d] end
    if stale then
      -- Newell's method, as in mesh.lua's faceNormal, without the garbage
      local x, y, z, mx, my, mz = 0, 0, 0, 0, 0, 0
      local n = #v
      local q = v[n]
      local x0, y0, z0 = px[q], py[q], pz[q]
      for k = 1, n do
        q = v[k]
        local x1, y1, z1 = px[q], py[q], pz[q]
        x = x + (y0 - y1) * (z0 + z1)
        y = y + (z0 - z1) * (x0 + x1)
        z = z + (x0 - x1) * (y0 + y1)
        mx, my, mz = mx + x1, my + y1, mz + z1
        x0, y0, z0 = x1, y1, z1
      end
      local l = sqrt(x*x + y*y + z*z)
      if l < 1e-9 then x, y, z = 0, 0, 0 else x, y, z = x / l, y / l, z / l end
      nx[fi], ny[fi], nz[fi] = x, y, z
      nd[fi] = (x * mx + y * my + z * mz) / n   -- plane offset at the face's center
    end
  end
  G.nf = nf
  if topo then G.topo = G.topo + 1 end
  if topo or moved or movedAll then G.shape = G.shape + 1 end
end

-- the vertices as seen by the camera, and where they land in the buffer
-- (iz: 1/z in perspective, false behind the camera; z itself in ortho)
local function viewVerts(G, V)
  local px, py, pz, X, Y, Z, SX, SY, IZ = G.px, G.py, G.pz, G.X, G.Y, G.Z, G.sx, G.sy, G.iz
  local ex, ey, ez = V.eye[1], V.eye[2], V.eye[3]
  local r1, r2, r3, u1, u2, u3 = V.r[1], V.r[2], V.r[3], V.u[1], V.u[2], V.u[3]
  local f1, f2, f3 = V.f[1], V.f[2], V.f[3]
  local cx, cy, focal, k, persp = V.cx, V.cy, V.focal, V.k, not V.ortho
  for i = 1, G.nv do
    local dx, dy, dz = px[i] - ex, py[i] - ey, pz[i] - ez
    local x, y, z = dx*r1 + dy*r2 + dz*r3, dx*u1 + dy*u2 + dz*u3, dx*f1 + dy*f2 + dz*f3
    X[i], Y[i], Z[i] = x, y, z
    if persp then
      if z >= NEAR then
        local iz = 1 / z
        SX[i], SY[i], IZ[i] = cx + x * focal * iz, cy - y * focal * iz, iz
      else IZ[i] = false end
    else SX[i], SY[i], IZ[i] = cx + x * k, cy - y * k, z end
  end
  G.V = V
end

local function setKey(set)
  local t = {}
  for k, v in pairs(set or {}) do if v then t[#t+1] = tostring(k) end end
  table.sort(t)
  return table.concat(t, ",")
end

-- unique edges of the visible faces (of one object, or all): a flat list of
-- vertex a, vertex b, edge key, face, other face (0 = none)
local function edgesOf(G, mesh, hidden, only)
  local key = G.topo .. "|" .. setKey(hidden) .. "|" .. tostring(only)
  if G.edgeKey == key then return G.edges end
  local at, E, n = {}, {}, 0
  for fi, f in ipairs(mesh.faces) do
    if not hidden[f.o] and (not only or f.o == only) then
      local v = f.v
      local a = v[#v]
      for k = 1, #v do
        local b = v[k]
        local ek = a < b and a * 1048576 + b or b * 1048576 + a
        local e = at[ek]
        if not e then
          at[ek] = n
          E[n+1], E[n+2], E[n+3], E[n+4], E[n+5] = ek // 1048576, ek % 1048576, ek, fi, 0
          n = n + 5
        elseif E[e+5] == 0 then E[e+5] = fi end
        a = b
      end
    end
  end
  G.edgeKey, G.edges = key, E
  return E
end

-- smooth light (sprite rendering): corner normals averaged over faces that
-- meet at less than ~50 degrees, so boxes stay crisp and round parts blend
local function cornerNormals(G, mesh, hidden)
  local key = G.topo .. "|" .. G.shape .. "|" .. setKey(hidden)
  if G.cornerKey == key then return G.corner end
  local corner, byVert = {}, {}
  local nx, ny, nz = G.nx, G.ny, G.nz
  for fi, f in ipairs(mesh.faces) do
    if not hidden[f.o] then
      for _, vi in ipairs(f.v) do
        local l = byVert[vi]
        if not l then l = {}; byVert[vi] = l end
        l[#l+1] = fi
      end
    end
  end
  local cosLimit = math.cos(math.rad(50))
  for fi, f in ipairs(mesh.faces) do
    if not hidden[f.o] then
      local ax, ay, az = nx[fi], ny[fi], nz[fi]
      local list = {}
      for k, vi in ipairs(f.v) do
        local sx, sy, sz = 0, 0, 0
        for _, gi in ipairs(byVert[vi]) do
          local x, y, z = nx[gi], ny[gi], nz[gi]
          if x*ax + y*ay + z*az >= cosLimit then sx, sy, sz = sx + x, sy + y, sz + z end
        end
        local l = sqrt(sx*sx + sy*sy + sz*sz)
        if l < 1e-9 then sx, sy, sz, l = ax, ay, az, 1 end
        list[k] = { sx / l, sy / l, sz / l }
      end
      corner[fi] = list
    end
  end
  G.cornerKey, G.corner = key, corner
  return corner
end

-------------------------------------------------------------------------------
-- main render
-- state: { mesh, tex = {w,h,pix}, sel, showWire, xray, shading, editing, showGrid }
-------------------------------------------------------------------------------
R.CLAY = rgba(170, 150, 160)   -- faces without a texture

function R.render(B, V, st)
  local mesh = st.mesh
  clear(B)
  local G = geometry(mesh)
  syncGeometry(G, mesh)
  B.V = V

  -- light: a headlight from the upper left (view space) by default, or a
  -- fixed sun in world space (st.sun = direction towards the light)
  -- lx, ly, lz = the direction towards the light, in world space
  local lx, ly, lz
  local r, u, f = V.r, V.u, V.f
  if st.sun then lx, ly, lz = st.sun[1], st.sun[2], st.sun[3]
  else
    local a, b, c = -0.45, 0.65, -0.6
    lx, ly, lz = a*r[1] + b*u[1] + c*f[1], a*r[2] + b*u[2] + c*f[2], a*r[3] + b*u[3] + c*f[3]
  end
  local ll = sqrt(lx*lx + ly*ly + lz*lz)
  lx, ly, lz = lx / ll, ly / ll, lz / ll
  local amb = st.ambient or 0.55
  local bands = st.bands or 0
  local shading = st.shading

  local persp = not V.ortho
  local W, H = B.w, B.h
  viewVerts(G, V)
  local X, Y, Z, SX, SY, IZ = G.X, G.Y, G.Z, G.sx, G.sy, G.iz

  local hidden = st.hidden or {}
  local corner = st.smooth and V.ortho and shading and cornerNormals(G, mesh, hidden) or nil
  local tintSet = st.editing and st.sel.mode == "face" and st.sel.faces or nil
  local active = st.active
  local fshade, fsel, fbox = B.fshade, B.fsel, B.fbox
  local pool = B.boxPool
  if not pool then pool = {}; B.boxPool = pool end
  local nx, ny, nz, nd = G.nx, G.ny, G.nz, G.nd
  local fx, fy, fz = f[1], f[2], f[3]
  local ed = 0
  if persp then fx, fy, fz = -V.eye[1], -V.eye[2], -V.eye[3]; ed = 1 end
  local bx0, by0, bx1, by1 = W, H, -1, -1   -- everything drawn

  local function drawFace(fi, face, back)
    local v, uv = face.v, face.uv
    local n = #v
    local clip = false
    local minx, miny, maxx, maxy = math.huge, math.huge, -math.huge, -math.huge
    for k = 1, n do
      local vi = v[k]
      if not IZ[vi] then clip = true break end
      local x, y = SX[vi], SY[vi]
      if x < minx then minx = x end
      if x > maxx then maxx = x end
      if y < miny then miny = y end
      if y > maxy then maxy = y end
    end
    local poly
    if clip then
      poly = {}
      for k = 1, n do
        local vi = v[k]
        local t = uv and uv[k]
        poly[k] = { X[vi], Y[vi], Z[vi], t and t[1] or 0, t and t[2] or 0 }
      end
      poly = clipNear(poly)
      n = #poly
      if n < 3 then return end
      minx, miny, maxx, maxy = math.huge, math.huge, -math.huge, -math.huge
      for k = 1, n do
        local p = poly[k]
        local iz = 1 / p[3]
        local x, y = V.cx + p[1] * V.focal * iz, V.cy - p[2] * V.focal * iz
        p[1], p[2], p[3] = x, y, iz
        minx, maxx, miny, maxy = min(minx, x), max(maxx, x), min(miny, y), max(maxy, y)
      end
    end
    -- a slightly generous box: every pixel whose center may be inside
    minx, miny, maxx, maxy = minx // 1, miny // 1, maxx // 1, maxy // 1
    if minx < 0 then minx = 0 end
    if miny < 0 then miny = 0 end
    if maxx > W - 1 then maxx = W - 1 end
    if maxy > H - 1 then maxy = H - 1 end
    if not (minx <= maxx and miny <= maxy) then return end
    minx, miny, maxx, maxy = minx | 0, miny | 0, maxx | 0, maxy | 0
    local box = pool[fi]
    if not box then box = {}; pool[fi] = box end
    box[1], box[2], box[3], box[4] = minx, miny, maxx, maxy
    fbox[fi] = box
    if minx < bx0 then bx0 = minx end
    if miny < by0 then by0 = miny end
    if maxx > bx1 then bx1 = maxx end
    if maxy > by1 then by1 = maxy end

    local shade
    if shading then
      local d = nx[fi]*lx + ny[fi]*ly + nz[fi]*lz
      if back then d = -d end
      if d < 0 then d = 0 end
      if bands > 1 then d = floor(d * bands + 0.5) / bands end  -- flat pixel-art steps
      shade = amb + (1 - amb) * d
      if back then shade = shade * 0.6 end
    else shade = back and 0.7 or 1 end
    local cs
    if corner then
      cs = {}
      local lo, hi = math.huge, -math.huge
      for k, c in ipairs(corner[fi]) do
        local d = c[1]*lx + c[2]*ly + c[3]*lz
        if back then d = -d end
        local s = amb + (1 - amb) * max(0, d)
        if back then s = s * 0.6 end
        cs[k] = s
        lo, hi = min(lo, s), max(hi, s)
      end
      if hi - lo < 0.01 then cs = nil end   -- a flat face: one shade
    end
    local sel = tintSet ~= nil and tintSet[fi] and face.o == active or false
    fshade[fi] = shade
    fsel[fi] = sel and true or false
    local tex = uv and ((st.texByObj and st.texByObj[face.o]) or st.tex) or nil
    local flat = not tex and R.shadeTexel(R.CLAY, 0, 0, shade, sel) or nil

    if poly then
      local a = poly[1]
      local aq = a[3]
      for k = 2, n - 1 do
        local b, c = poly[k], poly[k + 1]
        rasterTri(B, true, fi, shade, sel, tex, flat,
          a[1], a[2], aq, a[4] * aq, a[5] * aq, b[1], b[2], b[3], b[4] * b[3], b[5] * b[3],
          c[1], c[2], c[3], c[4] * c[3], c[5] * c[3])
      end
      return
    end
    local a, b = v[1], v[2]
    local ax, ay, aq, bx, by, bq = SX[a], SY[a], IZ[a], SX[b], SY[b], IZ[b]
    local au, av, bu, bv = 0, 0, 0, 0
    if tex then
      local t = uv[1]; au, av = t[1], t[2]
      t = uv[2]; bu, bv = t[1], t[2]
      if persp then au, av, bu, bv = au * aq, av * aq, bu * bq, bv * bq end
    end
    for k = 3, n do
      local c = v[k]
      local cx, cy, cq = SX[c], SY[c], IZ[c]
      local cu, cv = 0, 0
      if tex then
        local t = uv[k]; cu, cv = t[1], t[2]
        if persp then cu, cv = cu * cq, cv * cq end
      end
      rasterTri(B, persp, fi, shade, sel, tex, flat, ax, ay, aq, au, av, bx, by, bq, bu, bv, cx, cy, cq, cu, cv,
        cs and cs[1], cs and cs[k - 1], cs and cs[k])
      bx, by, bq, bu, bv = cx, cy, cq, cu, cv
    end
  end

  -- faces turned to the camera first: what they cover is then skipped quickly.
  -- (in perspective "turned to the camera" depends on where the face is)
  local backs, nb = {}, 0
  local faces = mesh.faces
  for fi = 1, G.nf do
    local face = faces[fi]
    if not hidden[face.o] then
      if nx[fi] * fx + ny[fi] * fy + nz[fi] * fz + nd[fi] * ed > 0 then
        nb = nb + 1; backs[nb] = fi
      else drawFace(fi, face, false) end
    end
  end
  for i = 1, nb do local fi = backs[i]; drawFace(fi, faces[fi], true) end
  B.drawn = bx1 >= 0 and { bx0, by0, bx1, by1 } or false
end

-- pack the color buffer into an Aseprite Image in one call. Only the part with
-- the model in it changes from frame to frame; the rest is ready-made background.
-- bg: a color for the empty pixels (0 = transparent) instead of the viewport's grey
function R.toImage(B, img, bg)
  local W, H, color = B.w, B.h, B.color
  local bgRow = B.bgRow
  if not bgRow then bgRow = string.pack("<I4", R.BG):rep(W); B.bgRow = bgRow end
  if bg then bgRow = string.pack("<I4", bg):rep(W) end
  local d = B.drawn
  if d == nil then d = { 0, 0, W - 1, H - 1 } end
  if not d then img.bytes = bgRow:rep(H) return end
  local x0, y0, x1, y1 = d[1], d[2], d[3], d[4]
  local parts, n = { bgRow:rep(y0) }, 1
  local left, right = bgRow:sub(1, x0 * 4), bgRow:sub(1, (W - 1 - x1) * 4)
  if bg then
    local face = B.face
    for y = y0, y1 do for i = y * W + x0 + 1, y * W + x1 + 1 do if face[i] == 0 then color[i] = bg end end end
  end
  local pack, unpack = string.pack, table.unpack
  local fmt = "<" .. string.rep("I4", x1 - x0 + 1)
  for y = y0, y1 do
    local o = y * W + 1
    parts[n+1], parts[n+2], parts[n+3] = left, pack(fmt, unpack(color, o + x0, o + x1)), right
    n = n + 3
  end
  parts[n+1] = bgRow:rep(H - 1 - y1)
  img.bytes = table.concat(parts)
end

-- nearest visible vertex to buffer point (bx,by) within radius (buffer px);
-- `allow` (optional) is a set of vertex indices that may be picked
function R.pickVertex(B, V, mesh, bx, by, radius, xray, allow)
  local best, bestD = nil, radius * radius
  for i, p in ipairs(mesh.verts) do
    if not allow or allow[i] then
      local sx, sy, z = R.project(V, p)
      if sx then
        local d = (sx - bx)^2 + (sy - by)^2
        if d <= bestD and (xray or R.depthOK(B, sx, sy, z)) then best, bestD = i, d end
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
  return R.depthOK(B, sx, sy, z), sx, sy
end

-- is a point at view depth z in front of (or on) what the buffer shows?
-- Checks the cell and its neighbours so points on silhouettes stay visible.
-- The slack is what a few buffer pixels cover at that depth, so it is as strict
-- for a one-unit part as for a huge one.
function R.depthOK(B, sx, sy, z)
  local W, H, depth, V = B.w, B.h, B.depth, B.V
  local ix, iy = floor(sx), floor(sy)
  local near = z - 2.5 * (V.ortho and 1 / V.k or z / V.focal)
  for y = max(0, iy - 1), min(H - 1, iy + 1) do
    for x = max(0, ix - 1), min(W - 1, ix + 1) do
      if near <= depth[y * W + x + 1] then return true end
    end
  end
  return false
end

-- does the buffer show a face that uses vertex vi at (or right next to) this point?
function R.ownFaceAt(B, mesh, sx, sy, vi)
  local W, H, face = B.w, B.h, B.face
  local ix, iy = floor(sx), floor(sy)
  for y = max(0, iy - 1), min(H - 1, iy + 1) do
    for x = max(0, ix - 1), min(W - 1, ix + 1) do
      local f = mesh.faces[face[y * W + x + 1]]
      if f then for _, v in ipairs(f.v) do if v == vi then return true end end end
    end
  end
  return false
end

-------------------------------------------------------------------------------
-- overlay: grid, wireframe and vertices are not drawn into the chunky pixel
-- buffer (where thin lines break up) but returned as crisp screen-space
-- segments in canvas units. They are still hidden behind faces using the
-- buffer's depth.
-------------------------------------------------------------------------------
-- the part t0..t1 of a segment inside a box, or nil
local function clipT(x0, y0, x1, y1, bx0, by0, bx1, by1)
  local t0, t1 = 0, 1
  local dx, dy = x1 - x0, y1 - y0
  if dx == 0 then
    if x0 < bx0 or x0 > bx1 then return nil end
  else
    local a, b = (bx0 - x0) / dx, (bx1 - x0) / dx
    if a > b then a, b = b, a end
    if a > t0 then t0 = a end
    if b < t1 then t1 = b end
  end
  if dy == 0 then
    if y0 < by0 or y0 > by1 then return nil end
  else
    local a, b = (by0 - y0) / dy, (by1 - y0) / dy
    if a > b then a, b = b, a end
    if a > t0 then t0 = a end
    if b < t1 then t1 = b end
  end
  if t0 > t1 then return nil end
  return t0, t1
end

-- how far behind the surface (in view depth) a line may be and still count as
-- lying on it: what one or two buffer pixels cover there. z -> z * k + a
local function wireSlack(V)
  if V.ortho then return 1, -2 / V.k end
  return 1 - 2 / V.focal, 0
end

-- Appends the visible parts of a projected segment to `out` as x0, y0, x1, y1
-- (canvas units). q0, q1: 1/z in perspective, z in ortho. f1, f2: faces that
-- own the line (it is never hidden by them). A point at depth z counts as
-- z * (k + z * k2) + a when it is compared with the picture.
local function runs(B, persp, x0, y0, q0, x1, y1, q1, ps, xray, k, k2, a, f1, f2, out)
  local W, H = B.w, B.h
  local t0, t1 = 0, 1
  if x0 < 0 or y0 < 0 or x1 < 0 or y1 < 0 or x0 > W or x1 > W or y0 > H or y1 > H then
    t0, t1 = clipT(x0, y0, x1, y1, 0, 0, W, H)
    if not t0 then return end
  end
  local dx, dy = x1 - x0, y1 - y0
  local o = #out
  -- outside of what the model covers everything is visible
  local c0, c1
  local d = B.drawn
  if d and not xray then c0, c1 = clipT(x0, y0, x1, y1, d[1], d[2], d[3] + 1, d[4] + 1) end
  if c0 then
    if c0 < t0 then c0 = t0 end
    if c1 > t1 then c1 = t1 end
  end
  if not c0 or c0 > c1 then
    out[o+1], out[o+2] = (x0 + dx * t0) * ps, (y0 + dy * t0) * ps
    out[o+3], out[o+4] = (x0 + dx * t1) * ps, (y0 + dy * t1) * ps
    return
  end
  local depth, face = B.depth, B.face
  local n = -(-(sqrt(dx * dx + dy * dy) * (c1 - c0) * ps / 2) // 1)
  if n < 1 then n = 1 elseif n > 3000 then n = 3000 end
  local dt, dq = (c1 - c0) / n, q1 - q0
  local runA, runB = nil, nil
  if c0 > t0 then runA, runB = t0, c0 end
  for i = 0, n | 0 do
    local t = c0 + dt * i
    local x, y = (x0 + dx * t) // 1, (y0 + dy * t) // 1
    if x < 0 then x = 0 elseif x >= W then x = W - 1 end
    if y < 0 then y = 0 elseif y >= H then y = H - 1 end
    local idx = (y * W + x) | 0
    idx = idx + 1
    local fi = face[idx]
    local vis = fi == 0 or fi == f1 or fi == f2
    if not vis then
      local z = q0 + dq * t
      if persp then z = 1 / z end
      vis = z * (k + z * k2) + a <= depth[idx]
    end
    if vis then
      if not runA then runA = t end
      runB = t
    elseif runA then
      out[o+1], out[o+2], out[o+3], out[o+4] = (x0 + dx * runA) * ps, (y0 + dy * runA) * ps, (x0 + dx * runB) * ps, (y0 + dy * runB) * ps
      o = o + 4
      runA = nil
    end
  end
  if c1 < t1 then
    if not runA then runA = c1 end
    runB = t1
  end
  if runA then
    out[o+1], out[o+2], out[o+3], out[o+4] = (x0 + dx * runA) * ps, (y0 + dy * runA) * ps, (x0 + dx * runB) * ps, (y0 + dy * runB) * ps
  end
end

-- the same for a segment given in view space (cut at the near plane first)
local function viewRuns(B, V, ax, ay, az, bx, by, bz, ps, xray, k, k2, a, f1, f2, out)
  if V.ortho then
    return runs(B, false, V.cx + ax * V.k, V.cy - ay * V.k, az, V.cx + bx * V.k, V.cy - by * V.k, bz,
      ps, xray, k, k2, a, f1, f2, out)
  end
  if az < NEAR and bz < NEAR then return end
  if az < NEAR then
    local t = (NEAR - az) / (bz - az)
    ax, ay, az = ax + (bx-ax)*t, ay + (by-ay)*t, NEAR
  elseif bz < NEAR then
    local t = (NEAR - bz) / (az - bz)
    bx, by, bz = bx + (ax-bx)*t, by + (ay-by)*t, NEAR
  end
  local fa, fb = V.focal / az, V.focal / bz
  runs(B, true, V.cx + ax * fa, V.cy - ay * fa, 1 / az, V.cx + bx * fb, V.cy - by * fb, 1 / bz,
    ps, xray, k, k2, a, f1, f2, out)
end

-- visible runs of a 3D segment, appended to the flat list `out` as x0, y0, x1, y1 (canvas units)
function R.segmentRuns(B, V, p, q, ps, xray, out)
  local ax, ay, az = R.toView(V, p)
  local bx, by, bz = R.toView(V, q)
  local k, a = wireSlack(V)
  viewRuns(B, V, ax, ay, az, bx, by, bz, ps, xray, k, 0, a, 0, 0, out)
end

-- the floor: a round patch of lines around the camera target that fades out in
-- two steps. Its spacing follows the zoom; where lines would get closer than a
-- few pixels (toward the horizon) only every 2nd, 4th or 8th one is drawn.
local function floorGrid(B, V, st, ps, O)
  local dist = st.camDist or 64
  local step = 8
  while dist * 4 / step > 48 do step = step * 2 end
  while step > 1 and dist < step * 3 do step = step // 2 end
  local reach = min(max(st.gridReach or 0, dist * 4), step * 48)
  local tx, tz = st.camTarget and st.camTarget[1] or 0, st.camTarget and st.camTarget[3] or 0
  local r1, r2, r3 = reach * 0.5, reach * 0.75, reach
  -- lines on the floor give way to surfaces lying on it, so a model's bottom or
  -- a ground plane is not crossed by them: one pixel of the floor's own slope
  local k, k2, a = 1 + 1e-5, 0, 0
  if V.ortho then a = min(1e6, abs(V.u[2]) / max(1e-9, abs(V.f[2])) / V.k)
  else k2 = min(1e6, abs(V.u[2]) / max(1e-9, abs(V.eye[2]) * V.focal)) end

  local ex, ey, ez = V.eye[1], V.eye[2], V.eye[3]
  local r, u, f = V.r, V.u, V.f
  -- a line at offset c, from s0 to s1; along = "x" or "z" direction
  local function line(alongX, c, s0, s1, out)
    local ax, az, bx, bz
    if alongX then ax, az, bx, bz = s0 - ex, c - ez, s1 - ex, c - ez
    else ax, az, bx, bz = c - ex, s0 - ez, c - ex, s1 - ez end
    viewRuns(B, V, ax*r[1] - ey*r[2] + az*r[3], ax*u[1] - ey*u[2] + az*u[3], ax*f[1] - ey*f[2] + az*f[3],
      bx*r[1] - ey*r[2] + bz*r[3], bx*u[1] - ey*u[2] + bz*u[3], bx*f[1] - ey*f[2] + bz*f[3],
      ps, false, k, k2, a, 0, 0, out)
  end
  -- canvas pixels between a line and the next one, seen at its point s
  local function gap(alongX, c, s, ds)
    local x0, y0, x1, y1, x2, y2
    if alongX then
      x0, y0 = R.project(V, { s, 0, c }); x1, y1 = R.project(V, { s, 0, c + step }); x2, y2 = R.project(V, { s + ds, 0, c })
    else
      x0, y0 = R.project(V, { c, 0, s }); x1, y1 = R.project(V, { c + step, 0, s }); x2, y2 = R.project(V, { c, 0, s + ds })
    end
    if not x0 or not x1 or not x2 then return 99 end
    local lx, ly = x2 - x0, y2 - y0
    local l = sqrt(lx * lx + ly * ly)
    if l < 1e-6 then return 0 end
    return abs((x1 - x0) * ly - (y1 - y0) * lx) / l * ps
  end
  local function part(alongX, c, s0, s1, out)
    if s1 - s0 < 1e-6 then return end
    local g = gap(alongX, c, (s0 + s1) / 2, step)
    local i = floor(c / step + 0.5)
    if g < 0.7 then return end
    if g < 1.5 and i % 8 ~= 0 or g < 3 and i % 4 ~= 0 or g < 5 and i % 2 ~= 0 then return end
    line(alongX, c, s0, s1, out)
  end
  O.gridFar, O.gridFade = {}, {}
  local function family(alongX, cc, sc)   -- cc: center across the lines, sc: center along them
    for i = ceil((cc - r3) / step), floor((cc + r3) / step) do
      local c = i * step
      if i ~= 0 then
        local d = (c - cc) ^ 2
        local h1, h2, h3 = sqrt(max(0, r1*r1 - d)), sqrt(max(0, r2*r2 - d)), sqrt(max(0, r3*r3 - d))
        -- zoomed in below 8 units, the lines of the usual grid stay stronger
        local core = (step < 8 and c % 8 ~= 0) and O.gridFar or O.grid
        part(alongX, c, sc - h3, sc - h2, O.gridFade)
        part(alongX, c, sc - h2, sc - h1, O.gridFar)
        part(alongX, c, sc - h1, sc + h1, core)
        part(alongX, c, sc + h1, sc + h2, O.gridFar)
        part(alongX, c, sc + h2, sc + h3, O.gridFade)
      end
    end
  end
  family(true, tz, tx)
  family(false, tx, tz)
  local hx, hz = sqrt(max(0, r3*r3 - tz*tz)), sqrt(max(0, r3*r3 - tx*tx))
  if hx > 0 then line(true, 0, tx - hx, tx + hx, O.axisX) end
  if hz > 0 then line(false, 0, tz - hz, tz + hz, O.axisZ) end
end

--[[
  st: mesh, MeshLib, editing, sel, active, hidden, xray, showGrid, objSel (object mode outline),
      showVerts, showFaceDots, wireAll
  Returns { grid, gridFar, gridFade, axisX, axisZ, edges, edgesSel = flat lists x0, y0, x1, y1, ...;
            verts, vertsSel, dots, dotsSel = { {x, y}, ... }; outline, outlineActive = { {x, y, w, h}, ... } }
]]
function R.overlay(B, V, st, ps)
  local O = { grid = {}, axisX = {}, axisZ = {}, edges = {}, edgesSel = {},
              verts = {}, vertsSel = {}, dots = {}, dotsSel = {}, outline = {}, outlineActive = {} }
  local mesh = st.mesh
  if st.showGrid then floorGrid(B, V, st, ps, O) end
  local hidden = st.hidden or {}
  local persp = not V.ortho
  if st.editing or st.wireAll then
    local G = geometry(mesh)
    if G.V ~= V then syncGeometry(G, mesh); viewVerts(G, V) end
    local X, Y, Z, SX, SY, IZ = G.X, G.Y, G.Z, G.sx, G.sy, G.iz
    local act = st.editing and st.active or nil
    local selV = st.editing and st.selVerts or {}
    local selE = st.editing and st.sel.mode == "edge" and st.sel.edges or nil
    local xray = st.editing and st.xray
    local k, a = wireSlack(V)
    local E = edgesOf(G, mesh, hidden, act)
    local edges, edgesSel = O.edges, O.edgesSel
    for i = 1, #E, 5 do
      local va, vb = E[i], E[i+1]
      local isSel
      if selE then isSel = selE[E[i+2]] else isSel = selV[va] and selV[vb] end
      local out = isSel and edgesSel or edges
      if IZ[va] and IZ[vb] then
        runs(B, persp, SX[va], SY[va], IZ[va], SX[vb], SY[vb], IZ[vb], ps, xray, k, 0, a, E[i+3], E[i+4], out)
      else
        viewRuns(B, V, X[va], Y[va], Z[va], X[vb], Y[vb], Z[vb], ps, xray, k, 0, a, E[i+3], E[i+4], out)
      end
    end
    if act and st.sel.mode == "vert" then
      local seen, sel = {}, st.sel.verts
      for i = 1, #E, 5 do
        for j = i, i + 1 do
          local vi = E[j]
          if not seen[vi] then
            seen[vi] = true
            if IZ[vi] then
              local x, y = SX[vi], SY[vi]
              if xray or R.depthOK(B, x, y, Z[vi]) or R.ownFaceAt(B, mesh, x, y, vi) then
                local t = sel[vi] and O.vertsSel or O.verts
                t[#t+1] = { x * ps, y * ps }
              end
            end
          end
        end
      end
    elseif act and st.sel.mode == "face" then
      local sel, face = st.sel.faces, B.face
      for fi, f in ipairs(mesh.faces) do
        if f.o == act and not hidden[act] then
          local sx, sy, z = R.project(V, st.MeshLib.faceCenter(mesh, f))
          if sx then
            local ix, iy = floor(sx), floor(sy)
            local own = ix >= 0 and iy >= 0 and ix < B.w and iy < B.h and face[iy * B.w + ix + 1] == fi
            if xray or own or R.depthOK(B, sx, sy, z) then
              local t = sel[fi] and O.dotsSel or O.dots
              t[#t+1] = { sx * ps, sy * ps }
            end
          end
        end
      end
    end
  end
  -- object mode: pixel outline around the selected objects
  if st.objSel and next(st.objSel) and B.drawn then
    local faces, face, W, H = mesh.faces, B.face, B.w, B.h
    local cls = { [0] = 0 }
    local bx0, by0, bx1, by1 = W, H, -1, -1
    for fi = 1, #faces do
      local o = faces[fi].o
      if st.objSel[o] then
        cls[fi] = (o == st.active) and 2 or 1
        local fb = B.fbox[fi]
        if fb then
          if fb[1] < bx0 then bx0 = fb[1] end
          if fb[2] < by0 then by0 = fb[2] end
          if fb[3] > bx1 then bx1 = fb[3] end
          if fb[4] > by1 then by1 = fb[4] end
        end
      else cls[fi] = 0 end
    end
    local lists = { O.outline, O.outlineActive }
    -- borders are collected as runs: `open` holds the vertical ones by column
    local open = {}
    local function put(c, x, y, w, h) local t = lists[c]; t[#t+1] = { x, y, w, h } end
    local function column(x, y, c)       -- border right of pixel x in row y (c = 0: none)
      local e = open[x]
      if e then
        if e[1] == c then return end
        local px = x < 0 and 0 or (x + 1) * ps - 1
        put(e[1], px, e[2] * ps, 2, (y - e[2]) * ps)
        open[x] = nil
      end
      if c > 0 then open[x] = { c, y } end
    end
    local X0, Y0, X1, Y1 = max(0, bx0 - 1), max(0, by0 - 1), min(W - 1, bx1 + 1), min(H - 1, by1 + 1)
    for y = Y0, Y1 do
      local row = y * W + 1
      local below = y < H - 1 and W or nil
      local hc, hx = 0, 0
      local here = cls[face[row + X0]]
      if X0 == 0 then column(-1, y, here) end
      if y == 0 then
        for x = X0, X1 do
          local c = cls[face[row + x]]
          if c > 0 then put(c, x * ps, 0, ps, 2) end
        end
      end
      for x = X0, X1 do
        local i = row + x
        local right = x < W - 1 and cls[face[i + 1]] or 0
        local down = below and cls[face[i + below]] or 0
        if here ~= right then column(x, y, here > right and here or right)
        elseif open[x] then column(x, y, 0) end
        local c = 0
        if here ~= down then c = here > down and here or down end
        if c ~= hc then
          if hc > 0 then put(hc, hx * ps, (y + 1) * ps - 1, (x - hx) * ps, 2) end
          hc, hx = c, x
        end
        here = right
      end
      if hc > 0 then put(hc, hx * ps, (y + 1) * ps - 1, (X1 + 1 - hx) * ps, 2) end
    end
    for x in pairs(open) do column(x, Y1 + 1, 0) end
  end
  return O
end

-- distance (buffer px) from point to the projected edge, and whether it is visible there
function R.edgeDistance(B, V, p, q, bx, by, xray)
  local ax, ay, az = R.project(V, p)
  local cx, cy, cz = R.project(V, q)
  if not ax or not cx then return math.huge end
  local dx, dy = cx - ax, cy - ay
  local l2 = dx*dx + dy*dy
  local t = l2 > 1e-9 and ((bx - ax)*dx + (by - ay)*dy) / l2 or 0
  if t < 0 then t = 0 elseif t > 1 then t = 1 end
  local px, py = ax + dx*t, ay + dy*t
  local d = math.sqrt((px - bx)^2 + (py - by)^2)
  if not xray then
    local z
    if V.ortho then z = az + (cz - az) * t else z = 1 / (1/az + (1/cz - 1/az) * t) end
    if not R.depthOK(B, px, py, z) then return math.huge end
  end
  return d
end

-------------------------------------------------------------------------------
-- sprite baking: turns a rendered buffer into a clean pixel-art frame
-- opts: pal = { {r,g,b}, ... } (snap to these colors), dither = 0 | 2 | 4,
--   clean = drop stray silhouette pixels, lines = dark lines where parts
--   overlap, outline = nil | "outside" | "inside", outlineColor = pixel or
--   nil (a darker shade of the edge color), corners = 8-way outline,
--   bg = pixel or nil, x0, y0, w, h = the part of the buffer to bake
-------------------------------------------------------------------------------
local BAYER4 = { 0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5 }
local BAYER2 = { 0, 2, 3, 1 }

local function rgbOf(p) return p & 0xff, (p >> 8) & 0xff, (p >> 16) & 0xff end
local function pack(r, g, b, a)
  return ((a or 255) << 24) | (b << 16) | (g << 8) | r
end

-- Oklab (perceptual) of an sRGB color; shading by a factor k scales L, a
-- and b alike (by cbrt-ish), so a/L and b/L describe the "ramp" a color is on
local function lin(c) c = c / 255; return c <= 0.04045 and c / 12.92 or ((c + 0.055) / 1.055) ^ 2.4 end
local function oklab(r, g, b)
  r, g, b = lin(r), lin(g), lin(b)
  local l = (0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b) ^ (1 / 3)
  local m = (0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b) ^ (1 / 3)
  local s = (0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b) ^ (1 / 3)
  return 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
         1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
         0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
end
R.oklab = oklab

-- Palette shading. For a texel color and a light factor: the texel's own
-- palette color sets the ramp (hue), the light sets how bright; the result is
-- the palette color on that ramp nearest in brightness (plus the runner-up
-- and how far toward it, for dithering).
function R.paletteMatcher(pal)
  local P = {}
  for i, c in ipairs(pal) do
    local L, a, b = oklab(c[1], c[2], c[3])
    local Ld = math.max(L, 0.08)
    P[i] = { L = L, a = a, b = b, ca = a / Ld, cb = b / Ld, pix = pack(c[1], c[2], c[3]) }
  end
  local n = #P
  local nearest = {}
  local function nearestOf(p)
    local key = p & 0xffffff
    local hit = nearest[key]
    if hit then return hit end
    local L, a, b = oklab(rgbOf(p))
    local bd = math.huge
    for i = 1, n do
      local q = P[i]
      local d = (q.L - L) ^ 2 + (q.a - a) ^ 2 + (q.b - b) ^ 2
      if d < bd then bd, hit = d, i end
    end
    nearest[key] = hit
    return hit
  end
  local cache = {}
  return function(tex, shade)
    shade = shade or 1
    local sq = math.floor(shade * 64 + 0.5)
    local key = (tex & 0xffffff) * 128 + sq
    local hit = cache[key]
    if hit then return hit end
    local base = P[nearestOf(tex)]
    -- sRGB factor k is about k^2.2 in linear light, Oklab L goes with its cube root
    local Lt = base.L * (sq / 64) ^ 0.73
    local d1, d2, i1, i2 = math.huge, math.huge, 1, 1
    for i = 1, n do
      local q = P[i]
      local d = (q.L - Lt) ^ 2 + 0.6 * ((q.ca - base.ca) ^ 2 + (q.cb - base.cb) ^ 2)
      if d < d1 then d2, i2 = d1, i1; d1, i1 = d, i
      elseif d < d2 then d2, i2 = d, i end
    end
    local A, B = P[i1], P[i2]
    local t = 0
    -- dither only toward a color of the same ramp on the other side of Lt
    local sameRamp = (A.ca - B.ca) ^ 2 + (A.cb - B.cb) ^ 2 < 0.02
    if sameRamp and (B.L - Lt) * (A.L - Lt) < 0 and math.abs(B.L - A.L) > 1e-6 then
      t = math.min(0.5, math.abs(Lt - A.L) / math.abs(B.L - A.L))
    end
    hit = { A.pix, B.pix, t }
    cache[key] = hit
    return hit
  end
end

local DIRS4 = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }
local DIRS8 = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 }, { 1, 1 }, { -1, 1 }, { 1, -1 }, { -1, -1 } }

-- returns the box of non-empty pixels (x0, y0, x1, y1) or nil
function R.bake(B, img, opts)
  local W = B.w
  local w, h = img.width, img.height
  local face, color, depth = B.face, B.color, B.depth
  local pshade, fshade = B.pshade or {}, B.fshade or {}
  local HUGE = math.huge
  -- only the part with something in it (plus room for the outline)
  local ax0, ay0, ax1, ay1 = w, h, -1, -1
  for y = 0, h - 1 do
    local row = y * W
    for x = 0, w - 1 do
      if face[row + x + 1] ~= 0 then
        if x < ax0 then ax0 = x end
        if x > ax1 then ax1 = x end
        if y < ay0 then ay0 = y end
        ay1 = y
      end
    end
  end
  local bg = opts.bg
  if ax1 < 0 then
    if bg then img:clear(bg) end
    return nil
  end
  ax0, ay0 = max(0, ax0 - 2), max(0, ay0 - 2)
  ax1, ay1 = min(w - 1, ax1 + 2), min(h - 1, ay1 + 2)
  local c, dz, sh, smooth = {}, {}, {}, {}
  for y = ay0, ay1 do
    for x = ax0, ax1 do
      local bi = y * W + x + 1
      local i = y * w + x + 1
      local fi = face[bi]
      if fi ~= 0 then
        c[i] = color[bi]; dz[i] = depth[bi]
        local ps = pshade[bi]
        sh[i] = ps or fshade[fi] or 1
        if ps then smooth[i] = true end
      else c[i] = 0; dz[i] = HUGE end
    end
  end
  local function filled(x, y)
    return x >= ax0 and y >= ay0 and x <= ax1 and y <= ay1 and c[y * w + x + 1] ~= 0
  end
  if opts.clean then
    -- stray pixels: at most one filled neighbour (spikes and specks)
    local drop = {}
    for y = ay0, ay1 do
      for x = ax0, ax1 do
        if c[y * w + x + 1] ~= 0 then
          local nb = (filled(x - 1, y) and 1 or 0) + (filled(x + 1, y) and 1 or 0)
                   + (filled(x, y - 1) and 1 or 0) + (filled(x, y + 1) and 1 or 0)
          if nb <= 1 then drop[#drop+1] = y * w + x + 1 end
        end
      end
    end
    for _, i in ipairs(drop) do c[i] = 0; dz[i] = HUGE end
  end
  local function darker(p, k)
    local r, g, b = rgbOf(p)
    -- darker and a bit cooler, the usual pixel-art shadow shift
    return pack(floor(r * k * 0.92), floor(g * k * 0.96), min(255, floor(b * k + 12)))
  end
  if opts.lines then
    -- the far side of a depth jump gets a darker pixel
    local thr = opts.lineDepth or 2.5
    local mark = {}
    for y = ay0, ay1 do
      for x = ax0, ax1 do
        local i = y * w + x + 1
        if c[i] ~= 0 then
          local z = dz[i]
          for d = 1, 4 do
            local o = DIRS4[d]
            local xx, yy = x + o[1], y + o[2]
            if filled(xx, yy) and z - dz[yy * w + xx + 1] > thr then mark[#mark+1] = i break end
          end
        end
      end
    end
    for _, i in ipairs(mark) do c[i] = darker(c[i], 0.55); sh[i] = (sh[i] or 1) * 0.55 end
  end
  local match = opts.pal and #opts.pal > 0 and R.paletteMatcher(opts.pal) or nil
  if match then
    local dither = opts.dither or 0
    for y = ay0, ay1 do
      for x = ax0, ax1 do
        local i = y * w + x + 1
        local p = c[i]
        if p ~= 0 then
          -- back out the light: texel color + light factor
          local k = sh[i] or 1
          if k > 0.05 and k ~= 1 then
            local r, g, b = rgbOf(p)
            p = pack(min(255, floor(r / k + 0.5)), min(255, floor(g / k + 0.5)), min(255, floor(b / k + 0.5)))
          end
          local m = match(p, k)
          -- dithering only where the light changes across a surface
          local t = smooth[i] and m[3] or 0
          local th = 1
          if dither == 4 then th = (BAYER4[(y % 4) * 4 + x % 4 + 1] + 0.5) / 16
          elseif dither == 2 then th = (BAYER2[(y % 2) * 2 + x % 2 + 1] + 0.5) / 4 end
          c[i] = (t > th) and m[2] or m[1]
        end
      end
    end
  end
  local outline = opts.outline
  if outline then
    local dirs = opts.corners and DIRS8 or DIRS4
    local nd = #dirs
    local outside = outline == "outside"
    local put = {}
    for y = ay0, ay1 do
      for x = ax0, ax1 do
        local i = y * w + x + 1
        local here = c[i] ~= 0
        if outside ~= here then
          for d = 1, nd do
            local o = dirs[d]
            local xx, yy = x + o[1], y + o[2]
            local there = filled(xx, yy)
            if there ~= here then
              local src = here and c[i] or c[yy * w + xx + 1]
              local col = opts.outlineColor
              if not col then col = match and match(src, 0.3)[1] or darker(src, 0.4) end
              put[#put+1] = i; put[#put+1] = col
              break
            end
          end
        end
      end
    end
    for k = 1, #put, 2 do c[put[k]] = put[k + 1] end
  end
  -- write the whole image in one go
  local fill = bg or 0
  local bx0, by0, bx1, by1 = w, h, -1, -1
  local out = {}
  local n = w * h
  for i = 1, n do out[i] = fill end
  for y = ay0, ay1 do
    for x = ax0, ax1 do
      local i = y * w + x + 1
      local p = c[i]
      if p ~= 0 then
        out[i] = p
        if x < bx0 then bx0 = x end
        if x > bx1 then bx1 = x end
        if y < by0 then by0 = y end
        if y > by1 then by1 = y end
      end
    end
  end
  local parts = {}
  local fmt = "<" .. string.rep("I4", w)
  for y = 0, h - 1 do parts[#parts+1] = string.pack(fmt, table.unpack(out, y * w + 1, y * w + w)) end
  img.bytes = table.concat(parts)
  if bx1 < 0 then return nil end
  return bx0, by0, bx1, by1
end

return R
