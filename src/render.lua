-- Brushmesh: software rasterizer.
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
        if d <= bestD and (xray or R.depthOK(B, sx, sy, z) or R.ownFaceAt(B, mesh, sx, sy, i)) then best, bestD = i, d end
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
  local near = z - 1.5 * (V.ortho and 1 / V.k or z / V.focal)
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
  if V.ortho then return 1, -1 / V.k end
  return 1 - 1 / V.focal, 0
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
  if d and not xray then
    local l, t, r, b = d[1], d[2], d[3] + 1, d[4] + 1
    if x0 >= l and x1 >= l and y0 >= t and y1 >= t and x0 <= r and x1 <= r and y0 <= b and y1 <= b then c0, c1 = 0, 1
    else c0, c1 = clipT(x0, y0, x1, y1, l, t, r, b) end
  end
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
      if runB > runA then      -- (a single point is not a line)
        out[o+1], out[o+2], out[o+3], out[o+4] = (x0 + dx * runA) * ps, (y0 + dy * runA) * ps, (x0 + dx * runB) * ps, (y0 + dy * runB) * ps
        o = o + 4
      end
      runA = nil
    end
  end
  if c1 < t1 then
    if not runA then runA = c1 end
    runB = t1
  end
  if runA and runB > runA then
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
      local W, H, depth = B.w, B.h, B.depth
      for i = 1, #E, 5 do
        for j = i, i + 1 do
          local vi = E[j]
          if not seen[vi] then
            seen[vi] = true
            if IZ[vi] then
              local x, y = SX[vi], SY[vi]
              local vis = xray
              if not vis and x >= 0 and y >= 0 and x < W and y < H then
                vis = Z[vi] * k + a <= depth[(y // 1 * W + x // 1 | 0) + 1]
              end
              if vis or R.depthOK(B, x, y, Z[vi]) or R.ownFaceAt(B, mesh, x, y, vi) then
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

-- the visible edge nearest to a buffer point (within maxD buffer pixels), out of a list of edge keys
function R.pickEdge(B, V, mesh, keys, bx, by, maxD, xray)
  local sx, sy = {}, {}
  local verts = mesh.verts
  local best, bestD = nil, maxD
  for i = 1, #keys do
    local key = keys[i]
    local a, b = key // 1048576, key % 1048576
    local ax, cx = sx[a], sx[b]
    if ax == nil then local x, y = R.project(V, verts[a]); ax = x or false; sx[a], sy[a] = ax, y end
    if cx == nil then local x, y = R.project(V, verts[b]); cx = x or false; sx[b], sy[b] = cx, y end
    if ax and cx then
      -- the box around the edge is a quick no for nearly all of them
      local ay, cy = sy[a], sy[b]
      if not (ax < bx - bestD and cx < bx - bestD or ax > bx + bestD and cx > bx + bestD
        or ay < by - bestD and cy < by - bestD or ay > by + bestD and cy > by + bestD) then
        local d = R.edgeDistance(B, V, verts[a], verts[b], bx, by, xray)
        if d < bestD then best, bestD = key, d end
      end
    end
  end
  return best
end

-------------------------------------------------------------------------------
-- sprite baking: draws a posed model into a clean pixel-art frame.
-- It has its own small rasterizer: every sprite pixel is made of 2x2 or 4x4
-- samples that vote for one painted color, so edges sit where the shape
-- covers half a pixel and textures don't sparkle when scaled down.
-------------------------------------------------------------------------------
local huge = math.huge
local BAYER4 = { 0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5 }
local BAYER2 = { 0, 2, 3, 1 }
local CORNERS = { { 0, 0 }, { 1, 0 }, { 0, 1 }, { 1, 1 } }

local function rgbOf(p) return p & 0xff, (p >> 8) & 0xff, (p >> 16) & 0xff end
local function pack(r, g, b, a)
  return ((a or 255) << 24) | (b << 16) | (g << 8) | r
end

-- Oklab (perceptual) of an sRGB color, and back
local function lin(c) c = c / 255; return c <= 0.04045 and c / 12.92 or ((c + 0.055) / 1.055) ^ 2.4 end
local function unlin(c)
  c = max(0, min(1, c))
  c = c <= 0.0031308 and c * 12.92 or 1.055 * c ^ (1 / 2.4) - 0.055
  return floor(c * 255 + 0.5)
end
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
local function fromOklab(L, a, b)
  local l = (L + 0.3963377774 * a + 0.2158037573 * b) ^ 3
  local m = (L - 0.1055613458 * a - 0.0638541728 * b) ^ 3
  local s = (L - 0.0894841775 * a - 1.2914855480 * b) ^ 3
  return pack(unlin(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s),
              unlin(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
              unlin(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s))
end

-- sRGB times k is about k^2.2 in linear light; Oklab L goes with its cube root
local SHADE_L = 0.73
R.OUTLINE_SHADE = 0.3

-- how badly color q continues the ramp of `base` (hue and saturation only).
-- Shadows may drift toward purple and lights toward yellow, as painters do;
-- the other way, or into grey, costs more.
local function rampCost(base, q)
  local C = sqrt(base.a * base.a + base.b * base.b)
  local Cq = sqrt(q.a * q.a + q.b * q.b)
  if C < 0.03 then return 2 * ((q.a - base.a) ^ 2 + (q.b - base.b) ^ 2) end   -- greys stay grey
  local ux, uy = base.a / C, base.b / C
  local along, across = q.a * ux + q.b * uy, q.b * ux - q.a * uy
  local want = C * min(1, 0.6 + 0.4 * q.L / max(base.L, 0.05))
  local e = (along - want) / max(C, 0.06)
  local cost = (along < want and 0.012 or 0.004) * e * e
  -- the drift painters use: toward (0.35, -0.94) = purple when darker
  local toPurple = -uy * 0.35 - ux * 0.94
  local good = across * toPurple * (q.L < base.L and 1 or -1) > 0
  return cost + (good and 0.9 or 2.2) * across * across
end

--[[
  Palette shading. Every palette color gets a ramp: the colors that make its
  shadows and lights. match(texel, shade) -> { color, other, t, L }: the ramp
  color for that much light, the ramp neighbour it leans to, and how far
  (0..0.5, for dithering).
]]
-- (also returns a function: color -> its ramp, dark to light, of { pix = color })
function R.paletteMatcher(pal)
  local P = {}
  for i, c in ipairs(pal) do
    local L, a, b = oklab(c[1], c[2], c[3])
    P[i] = { L = L, a = a, b = b, pix = pack(c[1], c[2], c[3]) }
  end
  local n, darkest = #P, P[1]
  for _, q in ipairs(P) do if q.L < darkest.L then darkest = q end end
  local nearest, ramps = {}, {}
  local function nearestOf(p)
    local key = p & 0xffffff
    local hit = nearest[key]
    if hit then return hit end
    local L, a, b = oklab(rgbOf(p))
    local bd = math.huge
    for i = 1, n do
      local q = P[i]
      local d = (q.L - L) ^ 2 + 1.5 * ((q.a - a) ^ 2 + (q.b - b) ^ 2)
      if d < bd then bd, hit = d, i end
    end
    nearest[key] = hit
    return hit
  end
  local function rampOf(bi)
    local r = ramps[bi]
    if r then return r end
    local base = P[bi]
    r = { base }
    for _, dir in ipairs({ -1, 1 }) do
      local cur = base
      while true do
        local best, bc
        for i = 1, n do
          local q = P[i]
          local step = (q.L - cur.L) * dir
          if step > 0.035 then
            local hue = rampCost(base, q)
            -- lights must fit well; shadows may go further, down to black
            local limit = dir > 0 and 0.004 or 0.012 + 0.03 * max(0, 1 - q.L / max(base.L, 0.05))
            local c = hue + 0.12 * (step - 0.1) ^ 2
            if hue < limit and (not bc or c < bc) then best, bc = q, c end
          end
        end
        if not best then break end
        if dir < 0 then table.insert(r, 1, best) else r[#r+1] = best end
        cur = best
      end
    end
    -- outlines need something darker than every shadow
    if darkest.L < r[1].L - 0.035 then table.insert(r, 1, darkest) end
    ramps[bi] = r
    return r
  end
  local cache = {}
  R._ramp = function(p) return rampOf(nearestOf(p)) end   -- for tests
  return function(tex, shade)
    shade = shade or 1
    local sq = floor(shade * 64 + 0.5)
    local key = (tex & 0xffffff) * 256 + sq
    local hit = cache[key]
    if hit then return hit end
    local bi = nearestOf(tex)
    local base, ramp = P[bi], rampOf(bi)
    local Lt = base.L * (sq / 64) ^ SHADE_L
    local A, ai = ramp[1], 1
    for i, q in ipairs(ramp) do if abs(q.L - Lt) < abs(A.L - Lt) then A, ai = q, i end end
    local B = ramp[ai + (Lt < A.L and -1 or 1)]
    local t = B and min(0.5, abs(Lt - A.L) / abs(B.L - A.L)) or 0
    if B and B.L - A.L > 0.2 and Lt > A.L then t = 0 end   -- lone bright dots look like noise
    B = B or A
    hit = { A.pix, B.pix, t }
    cache[key] = hit
    return hit
  end, function(p) return rampOf(nearestOf(p)) end
end

-- the same without a palette: every painted color gets a small ramp of its
-- own (steps of light, shadows a bit cooler and richer)
-- color p with s times the light: darker = cooler and richer, lighter = warmer
function R.shadeColor(p, s)
  local L, a, b = oklab(rgbOf(p))
  local L2 = L * s ^ SHADE_L
  if s > 1 then L2 = min(L2, L + (1 - L) * 0.5) end
  local C = sqrt(a * a + b * b)
  local k = (s < 1 and 0.92 or 0.85) * (L2 / max(L, 0.01)) ^ 0.5
  local drift = min(0.02, C * 0.25) * (1 - s)
  return fromOklab(L2, a * k + drift * 0.35, b * k - drift * 0.94)
end

local STEPS = { 0.3, 0.5, 0.68, 0.84, 1, 1.17 }
function R.rampMatcher()
  local cache, made = {}, {}
  local function shadeOf(p, s)
    if s == 1 then return p | 0xff000000 end
    local key = (p & 0xffffff) * 8 + floor(s * 5)
    if not made[key] then made[key] = R.shadeColor(p, s) end
    return made[key]
  end
  return function(tex, shade)
    shade = shade or 1
    local key = (tex & 0xffffff) * 256 + floor(shade * 64 + 0.5)
    local hit = cache[key]
    if hit then return hit end
    local ai = 1
    for i, s in ipairs(STEPS) do if abs(s - shade) < abs(STEPS[ai] - shade) then ai = i end end
    local bi = ai + (shade < STEPS[ai] and -1 or 1)
    local t = STEPS[bi] and min(0.5, abs(shade - STEPS[ai]) / abs(STEPS[bi] - STEPS[ai])) or 0
    hit = { shadeOf(tex, STEPS[ai]), shadeOf(tex, STEPS[bi] or STEPS[ai]), t }
    cache[key] = hit
    return hit
  end
end

-- light made for sprites, seen from the camera's side: what faces you has
-- the painted color, tops and the left side are lighter, the right darker
function R.spriteLight(V, contrast)
  local fx, fz = -V.f[1], -V.f[3]                  -- toward the viewer, level
  local l = sqrt(fx * fx + fz * fz)
  if l < 1e-3 then fx, fz = -V.u[1], -V.u[3]; l = sqrt(fx * fx + fz * fz) end
  fx, fz = fx / l, fz / l
  contrast = contrast or 1
  return function(n)
    local s = 0.85 - 0.28 * (n[1] * V.r[1] + n[3] * V.r[3]) + 0.34 * n[2] + 0.15 * (n[1] * fx + n[3] * fz)
    return max(0.12, 1 + (s - 1) * contrast)
  end
end

-- the 3D view's light (camera light or the scene's sun)
function R.sceneLight(V, sun, ambient, bands)
  local d = sun or { -(0.45*V.r[1] - 0.65*V.u[1] + 0.6*V.f[1]), -(0.45*V.r[2] - 0.65*V.u[2] + 0.6*V.f[2]), -(0.45*V.r[3] - 0.65*V.u[3] + 0.6*V.f[3]) }
  local l = sqrt(d[1]^2 + d[2]^2 + d[3]^2)
  local x, y, z = d[1] / l, d[2] / l, d[3] / l
  ambient = ambient or 0.55
  return function(n)
    local k = max(0, n[1]*x + n[2]*y + n[3]*z)
    if bands and bands > 1 then k = floor(k * bands + 0.5) / bands end
    return ambient + (1 - ambient) * k
  end
end

-- one triangle into the sample buffer. a, b, c = { x, y, z, u, v, shade }
local function bakeTri(G, a, b, c, fi, tex, clampR)
  local ax, ay, bx, by, cx, cy = a[1], a[2], b[1], b[2], c[1], c[2]
  local area = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)
  if abs(area) < 1e-9 then return end
  local W, H = G.w, G.h
  local y0 = max(0, ceil(min(ay, by, cy) - 0.5))
  local y1 = min(H - 1, ceil(max(ay, by, cy) - 0.5) - 1)
  local inv = 1 / area
  local d0x, d1x = (by - cy) * inv, (cy - ay) * inv
  local d2x = -d0x - d1x
  local zA, zB, zC = a[3], b[3], c[3]
  local dz = d0x * zA + d1x * zB + d2x * zC
  local u0, u1, v0, v1 = clampR[1], clampR[2], clampR[3], clampR[4]
  local hasUV = tex and a[4]
  local uA, uB, uC, vA, vB, vC = a[4] or 0, b[4] or 0, c[4] or 0, a[5] or 0, b[5] or 0, c[5] or 0
  local du, dv = d0x * uA + d1x * uB + d2x * uC, d0x * vA + d1x * vB + d2x * vC
  local sA, sB, sC = a[6], b[6], c[6]
  local smooth = sA ~= nil
  local ds = smooth and d0x * sA + d1x * sB + d2x * sC or 0
  local depth, face, color, shade = G.depth, G.face, G.color, G.shade
  local pix, tw = hasUV and tex.pix, hasUV and tex.w
  local row0, row1 = G.row0, G.row1
  for y = y0, y1 do
    local py = y + 0.5
    -- weights at x = 0, then the span where all three are inside
    local w0 = ((bx) * (cy - py) - (by - py) * (cx)) * inv
    local w1 = ((cx) * (ay - py) - (cy - py) * (ax)) * inv
    local w2 = 1 - w0 - w1
    local lo, hi = 0, W
    if d0x > 0 then lo = max(lo, -w0 / d0x) elseif d0x < 0 then hi = min(hi, -w0 / d0x) elseif w0 < 0 then hi = -1 end
    if d1x > 0 then lo = max(lo, -w1 / d1x) elseif d1x < 0 then hi = min(hi, -w1 / d1x) elseif w1 < 0 then hi = -1 end
    if d2x > 0 then lo = max(lo, -w2 / d2x) elseif d2x < 0 then hi = min(hi, -w2 / d2x) elseif w2 < 0 then hi = -1 end
    local xs, xe = ceil(lo - 0.5), min(W - 1, ceil(hi - 0.5) - 1)
    if xs <= xe then
      if xs < row0[y] then row0[y] = xs end
      if xe > row1[y] then row1[y] = xe end
      local px = xs + 0.5
      w0, w1, w2 = w0 + d0x * px, w1 + d1x * px, w2 + d2x * px
      local z = w0 * zA + w1 * zB + w2 * zC
      local u, v = w0 * uA + w1 * uB + w2 * uC, w0 * vA + w1 * vB + w2 * vC
      local s = smooth and w0 * sA + w1 * sB + w2 * sC or nil
      local idx = y * W + xs + 1
      for i = idx, idx + xe - xs do
        if z < depth[i] then
          local p = 0xffa096aa          -- no UVs: neutral grey
          if hasUV then
            -- never past the face's own pixels (neighbours on the texture)
            local tx, ty = u // 1, v // 1
            if tx < u0 then tx = u0 elseif tx > u1 then tx = u1 end
            if ty < v0 then ty = v0 elseif ty > v1 then ty = v1 end
            p = pix[ty * tw + tx + 1] or 0
          end
          if p >> 24 >= 128 then        -- transparent pixels are holes
            depth[i] = z; face[i] = fi; color[i] = p & 0xffffff; shade[i] = s
          end
        end
        z, u, v = z + dz, u + du, v + dv
        if smooth then s = s + ds end
      end
    end
  end
end

--[[
  Draws one sprite frame; returns pixels (list, false = empty; the next call
  reuses it) and their box.
  st: mesh, MeshLib, hidden, texOf(oi) -> { w, h, pix }
  V:  r, u, f (view axes), k = pixels per unit, ox, oy = where the world
      origin lands, w, h = size in pixels
  o:  light(normal) -> shade or nil, smooth, ss (samples per side), match
      (R.paletteMatcher / R.rampMatcher), dither 0 | 2 | 4, anchor[oi] =
      { x, y } pixel the dither pattern sticks to, lines, clean,
      outline "outside" | "inside", outlineColor, corners
]]
function R.bakeFrame(st, V, o)
  local mesh, ML, hidden = st.mesh, st.MeshLib, st.hidden or {}
  local ss, w, h = o.ss or 4, V.w, V.h
  local G = o.buffer
  if not G or G.w ~= w * ss or G.h ~= h * ss then
    G = { w = w * ss, h = h * ss, pw = w, depth = {}, face = {}, color = {}, shade = {}, row0 = {}, row1 = {},
      base = {}, pf = {}, sh = {}, soft = {}, cov = {}, mark = {}, c = {}, px0 = {}, px1 = {} }
    local depth, face, color, shade = G.depth, G.face, G.color, G.shade
    for i = 1, G.w * G.h do depth[i] = huge; face[i] = 0; color[i] = 0; shade[i] = false end
    local base, pf, sh, soft, cov, mark, c = G.base, G.pf, G.sh, G.soft, G.cov, G.mark, G.c
    for i = 1, w * h do base[i] = false; pf[i] = false; sh[i] = 1; soft[i] = false; cov[i] = 0; mark[i] = false; c[i] = false end
    for y = 0, G.h - 1 do G.row0[y] = huge; G.row1[y] = -1 end
    for y = -1, h do G.px0[y] = huge; G.px1[y] = -1 end
    o.buffer = G
  end
  -- only what the last frame touched is wiped (color and shade are read
  -- where there is a face, so they can stay)
  do
    local depth, face, row0, row1 = G.depth, G.face, G.row0, G.row1
    for y = 0, G.h - 1 do
      if row1[y] >= 0 then
        for i = y * G.w + row0[y] + 1, y * G.w + row1[y] + 1 do depth[i] = huge; face[i] = 0 end
        row0[y] = huge; row1[y] = -1
      end
    end
    local base, pf, soft, cov, mark, c = G.base, G.pf, G.soft, G.cov, G.mark, G.c
    for y = 0, h - 1 do
      if G.px1[y] >= 0 then
        -- (an outline goes one further)
        for i = y * w + max(0, G.px0[y] - 1) + 1, y * w + min(w - 1, G.px1[y] + 1) + 1 do
          base[i] = false; pf[i] = false; soft[i] = false; cov[i] = 0; mark[i] = false; c[i] = false
        end
        G.px0[y] = huge; G.px1[y] = -1
      end
    end
    for i in pairs(G.extra or {}) do c[i] = false end
    G.extra = {}
  end

  local vr, vu, vf, ks = V.r, V.u, V.f, V.k * ss
  local P = {}
  for i, p in ipairs(mesh.verts) do
    P[i] = { V.ox * ss + (p[1]*vr[1] + p[2]*vr[2] + p[3]*vr[3]) * ks,
             V.oy * ss - (p[1]*vu[1] + p[2]*vu[2] + p[3]*vu[3]) * ks,
             p[1]*vf[1] + p[2]*vf[2] + p[3]*vf[3] }
  end
  local faces, N, byVert = mesh.faces, {}, {}
  for fi, f in ipairs(faces) do
    if not hidden[f.o] then
      N[fi] = ML.faceNormal(mesh, f)
      if o.smooth and o.light then
        for _, vi in ipairs(f.v) do
          local t = byVert[vi]
          if t then t[#t+1] = fi else byVert[vi] = { fi } end
        end
      end
    end
  end
  local fshade, plane, rounded = {}, {}, {}
  local cosLimit = math.cos(math.rad(50))
  for fi, n in pairs(N) do
    local f = faces[fi]
    local away = n[1]*vf[1] + n[2]*vf[2] + n[3]*vf[3]
    if abs(away) > 0.004 then                 -- edge-on faces only leave slivers
      local sign = away > 0 and -1 or 1
      local function lit(m)
        if not o.light then return 1 end
        return sign == 1 and o.light(m) or o.light({ -m[1], -m[2], -m[3] }) * 0.8
      end
      fshade[fi] = lit(n)
      -- depth over the screen, per pixel (for overlap lines)
      local c = P[f.v[1]]
      local gx = -(n[1]*vr[1] + n[2]*vr[2] + n[3]*vr[3]) / away / V.k
      local gy = (n[1]*vu[1] + n[2]*vu[2] + n[3]*vu[3]) / away / V.k
      plane[fi] = { c[3] - gx * c[1] / ss - gy * c[2] / ss, gx, gy }
      -- round parts: a shade per corner, averaged over faces that meet at
      -- less than 50 degrees (boxes stay crisp)
      local cs
      if o.smooth and o.light then
        local lo, hi = math.huge, -math.huge
        cs = {}
        for k, vi in ipairs(f.v) do
          local x, y, z = 0, 0, 0
          for _, gi in ipairs(byVert[vi]) do
            local m = N[gi]
            if m[1]*n[1] + m[2]*n[2] + m[3]*n[3] >= cosLimit then x, y, z = x + m[1], y + m[2], z + m[3] end
          end
          local l = sqrt(x*x + y*y + z*z)
          cs[k] = l > 1e-9 and lit({ x / l, y / l, z / l }) or fshade[fi]
          lo, hi = min(lo, cs[k]), max(hi, cs[k])
        end
        if hi - lo < 0.01 then cs = nil else rounded[fi] = true end
      end
      local tex = f.uv and st.texOf(f.o)
      local clampR = { 0, 0, 0, 0 }
      if tex then
        local u0, v0, u1, v1 = math.huge, math.huge, -math.huge, -math.huge
        for _, uv in ipairs(f.uv) do
          u0, v0, u1, v1 = min(u0, uv[1]), min(v0, uv[2]), max(u1, uv[1]), max(v1, uv[2])
        end
        u0, v0 = max(0, floor(u0 + 0.01)), max(0, floor(v0 + 0.01))
        clampR = { u0, max(u0, min(tex.w, ceil(u1 - 0.01)) - 1), v0, max(v0, min(tex.h, ceil(v1 - 0.01)) - 1) }
      end
      local sp = {}
      for k, vi in ipairs(f.v) do
        local p, uv = P[vi], f.uv and f.uv[k]
        sp[k] = { p[1], p[2], p[3], uv and uv[1], uv and uv[2], cs and cs[k] }
      end
      for k = 2, #sp - 1 do bakeTri(G, sp[1], sp[k], sp[k + 1], fi, tex, clampR) end
    end
  end

  ----- samples -> pixels
  local GW, gface, gcolor, gshade = G.w, G.face, G.color, G.shade
  local base, sh, pf, soft, cov = G.base, G.sh, G.pf, G.soft, G.cov
  local need = ss * ss / 2
  local weak = {}              -- details that lost the vote: { color, samples, x }
  local Lof = o.Lof or {}
  o.Lof = Lof
  local function light(c)
    local l = Lof[c]
    if not l then l = oklab(rgbOf(c)); Lof[c] = l end
    return l
  end
  local x0, y0, x1, y1 = w, h, -1, -1
  local function resolve(x, y, i)
    -- the object covering most of the pixel, then its most common color
    -- (one that stands out, like an eye, wins with a little less)
    local objs, first = {}, y * ss * GW + x * ss
    for yy = 0, ss - 1 do
      local r = first + yy * GW
      for s = r + 1, r + ss do
        local fi = gface[s]
        if fi ~= 0 then local ob = faces[fi].o; objs[ob] = (objs[ob] or 0) + 1 end
      end
    end
    local bo, bn = nil, 0
    for ob, n in pairs(objs) do if n > bn or (n == bn and ob < bo) then bo, bn = ob, n end end
    local cols, nc, main, mn = {}, 0, nil, 0
    for yy = 0, ss - 1 do
      local r = first + yy * GW
      for s = r + 1, r + ss do
        local fi = gface[s]
        if fi ~= 0 and faces[fi].o == bo then
          local c = gcolor[s]
          local n = (cols[c] or 0) + 1
          if n == 1 then nc = nc + 1 end
          cols[c] = n
          if n > mn or (n == mn and c < main) then main, mn = c, n end
        end
      end
    end
    if nc > 1 then
      local Lm, bw, bc = light(main), mn, main
      for c, n in pairs(cols) do
        local wt = n * (1 + 0.9 * max(0, abs(light(c) - Lm) - 0.15))
        if wt > bw or (wt == bw and c < bc) then bw, bc = wt, c end
      end
      local lose, ln = nil, ss * ss * 0.1
      for c, n in pairs(cols) do
        if c ~= bc and abs(light(c) - light(bc)) > 0.3 and (n > ln or (n == ln and lose and c < lose)) then lose, ln = c, n end
      end
      if lose then weak[i] = { lose, ln, x } end
      main = bc
    end
    local fn, bf, bfn, ssum, sn = {}, nil, 0, 0, 0
    for yy = 0, ss - 1 do
      local r = first + yy * GW
      for s = r + 1, r + ss do
        local fi = gface[s]
        if fi ~= 0 and faces[fi].o == bo then
          if gshade[s] then ssum = ssum + gshade[s]; sn = sn + 1 end
          if gcolor[s] == main then
            local n = (fn[fi] or 0) + 1
            fn[fi] = n
            if n > bfn or (n == bfn and fi < bf) then bf, bfn = fi, n end
          end
        end
      end
    end
    base[i] = main | 0xff000000
    pf[i] = bf
    if rounded[bf] and sn > 0 then sh[i] = ssum / sn; soft[i] = true else sh[i] = fshade[bf] end
    if x < x0 then x0 = x end
    if x > x1 then x1 = x end
    if y < y0 then y0 = y end
    if y > y1 then y1 = y end
  end
  -- parts thinner than a pixel: keep the pixels along their middle, so a
  -- blade stays one line instead of falling apart
  local thin, few = {}, need * 0.35
  local row0, row1, px0, px1 = G.row0, G.row1, G.px0, G.px1
  for y = 0, h - 1 do
    local r0, r1 = huge, -1
    for yy = y * ss, y * ss + ss - 1 do
      if row0[yy] < r0 then r0 = row0[yy] end
      if row1[yy] > r1 then r1 = row1[yy] end
    end
    if r1 >= 0 then
      r0, r1 = r0 // ss, r1 // ss
      px0[y], px1[y] = r0, r1
      for x = r0, r1 do
        local first = y * ss * GW + x * ss
        local s1 = first + 1
        local f0, c0 = gface[s1], gcolor[s1]
        local n = 0
        local one = f0 ~= 0                    -- one face, one color
        if ss == 2 then
          local s3 = s1 + GW
          local fb, fc, fd = gface[s1 + 1], gface[s3], gface[s3 + 1]
          if one and fb == f0 and fc == f0 and fd == f0 then
            n = 4
            one = gcolor[s1 + 1] == c0 and gcolor[s3] == c0 and gcolor[s3 + 1] == c0
          else
            one = false
            n = (f0 ~= 0 and 1 or 0) + (fb ~= 0 and 1 or 0) + (fc ~= 0 and 1 or 0) + (fd ~= 0 and 1 or 0)
          end
        else
          for yy = 0, ss - 1 do
            local r = first + yy * GW
            for s = r + 1, r + ss do
              local fi = gface[s]
              if fi ~= 0 then n = n + 1 end
              if one and (fi ~= f0 or gcolor[s] ~= c0) then one = false end
            end
          end
        end
        if n > 0 then
          local i = y * w + x + 1
          cov[i] = n
          if one then
            base[i], pf[i] = c0 | 0xff000000, f0
            if rounded[f0] then
              local sum = 0
              for yy = 0, ss - 1 do
                local r = first + yy * GW
                for s = r + 1, r + ss do sum = sum + gshade[s] end
              end
              sh[i] = sum / n; soft[i] = true
            else sh[i] = fshade[f0] end
            if x < x0 then x0 = x end
            if x > x1 then x1 = x end
            if y < y0 then y0 = y end
            if y > y1 then y1 = y end
          elseif n >= need then resolve(x, y, i)
          elseif n >= few then thin[#thin+1] = { x, y, i } end
        end
      end
    end
  end
  do
    local all = thin
    thin = {}
    for _, t in ipairs(all) do
      local x, y, i = t[1], t[2], t[3]
      local n = cov[i]
      local l, r = x > 0 and cov[i - 1] or 0, x < w - 1 and cov[i + 1] or 0
      local u, d = y > 0 and cov[i - w] or 0, y < h - 1 and cov[i + w] or 0
      if (l < need and r < need and n > l and n >= r and l + n + r >= need * 0.7 and u + d > 0 and u < need * 2 and d < need * 2 and l + r <= n)
        or (u < need and d < need and n > u and n >= d and u + n + d >= need * 0.7 and l + r > 0 and u + d <= n) then
        thin[#thin+1] = t
      end
    end
  end
  for _, t in ipairs(thin) do resolve(t[1], t[2], t[3]) end
  if x1 < 0 then return nil end
  local function filled(x, y) return x >= 0 and y >= 0 and x < w and y < h and base[y * w + x + 1] ~= false end
  -- a detail split between neighbours (an eye on the border of 2 or 4
  -- pixels) goes to the one that has most of it, instead of vanishing
  local keep = {}
  local spots, seen = {}, {}         -- the 2x2 blocks with such a detail, in reading order
  for i, e in pairs(weak) do
    local wx, wy = e[3], (i - 1) // w
    for yy = wy - 1, wy do for xx = wx - 1, wx do
      local key = (yy + 1) * (w + 2) + xx + 1
      if not seen[key] and xx >= x0 - 1 and yy >= y0 - 1 and xx <= x1 and yy <= y1 then seen[key] = true; spots[#spots+1] = key end
    end end
  end
  table.sort(spots)
  for _, key in ipairs(spots) do
    local x, y = key % (w + 2) - 1, key // (w + 2) - 1
    do
      for _, at in ipairs(CORNERS) do
        local e = weak[(y + at[2]) * w + x + at[1] + 1]
        if e and e[3] == x + at[1] then
          local c, sum, best, bn = e[1], 0, nil, 0
          for _, a2 in ipairs(CORNERS) do
            local i = (y + a2[2]) * w + x + a2[1] + 1
            local q = weak[i]
            if q and q[1] == c and q[3] == x + a2[1] then
              sum = sum + q[2]
              if q[2] > bn then best, bn = i, q[2] end
            end
          end
          if sum >= need then
            local there = false       -- already drawn next to it?
            for yy = y - 1, y + 2 do
              for xx = x - 1, x + 2 do
                if filled(xx, yy) and base[yy * w + xx + 1] == c | 0xff000000 then there = true end
              end
            end
            if not there then keep[best] = c | 0xff000000 end
          end
          break
        end
      end
    end
  end
  for i, c in pairs(keep) do base[i] = c end

  if o.clean then
    -- a pixel sticking out of the body on its own (the ends of thin parts,
    -- one pixel wide, stay)
    local function sides(x, y)
      return (filled(x - 1, y) and 1 or 0) + (filled(x + 1, y) and 1 or 0)
           + (filled(x, y - 1) and 1 or 0) + (filled(x, y + 1) and 1 or 0)
    end
    local drop = {}
    for y = y0, y1 do
      for x = max(x0, px0[y]), min(x1, px1[y]) do
        local i = y * w + x + 1
        if base[i] and not (x > 0 and x < w - 1 and base[i - 1] and base[i + 1]) then
          local nb = sides(x, y)
          if nb == 0 then drop[#drop+1] = i
          elseif nb == 1 then
            for d = 1, 4 do
              local xx, yy = x + R.DIRS8[d][1], y + R.DIRS8[d][2]
              if filled(xx, yy) and sides(xx, yy) >= 3 then drop[#drop+1] = i end
            end
          end
        end
      end
    end
    for _, i in ipairs(drop) do base[i] = false end
  end
  local match = o.match
  local function darker(p, k)
    local r, g, b = rgbOf(p)
    -- darker and a bit cooler, the usual pixel-art shadow shift
    return pack(floor(r * k * 0.92), floor(g * k * 0.96), min(255, floor(b * k + 12)))
  end
  local mark = G.mark
  if o.lines then
    -- where a part passes in front of another, the pixel behind gets darker.
    -- Both surfaces are continued across the border first, so slopes and
    -- corners don't count as a jump
    for y = y0, y1 do
      for x = max(x0, px0[y]), min(x1, px1[y]) do
        local i = y * w + x + 1
        local fi = base[i] and pf[i]
        if fi and (pf[i - 1] ~= fi or pf[i + 1] ~= fi or pf[i - w] ~= fi or pf[i + w] ~= fi) then
          local A = plane[fi]
          local zi = A[1] + A[2] * (x + 0.5) + A[3] * (y + 0.5)
          for d = 1, 4 do
            local ex, ey = R.DIRS8[d][1], R.DIRS8[d][2]
            local xx, yy = x + ex, y + ey
            if filled(xx, yy) then
              local j = yy * w + xx + 1
              local fj = pf[j]
              if fj ~= fi then
                local B = plane[fj]
                local zj = B[1] + B[2] * (xx + 0.5) + B[3] * (yy + 0.5)
                local thr = faces[fj].o ~= faces[fi].o and 1.4 or 2.5
                if zi - (zj - B[2] * ex - B[3] * ey) > thr and zi + A[2] * ex + A[3] * ey - zj > thr then mark[i] = true break end
              end
            end
          end
        end
      end
    end
  end
  ----- colors
  local c = G.c
  local lastP, lastK, lastM
  local dither = match and o.dither or 0
  for y = y0, y1 do
    for x = max(x0, px0[y]), min(x1, px1[y]) do
      local i = y * w + x + 1
      local p = base[i]
      if p then
        local k = sh[i] * (mark[i] and 0.6 or 1)
        if match then
          local m = lastM
          if p ~= lastP or k ~= lastK then m = match(p, k); lastP, lastK, lastM = p, k, m end
          local col = m[1]
          if dither > 0 and soft[i] and m[3] > 0.28 and not mark[i] then
            -- a narrow band around the border between two tones; the pattern
            -- sticks to the part, so it does not crawl when the part moves
            local a = o.anchor and o.anchor[faces[pf[i]].o]
            local ax, ay = x - (a and a[1] or 0), y - (a and a[2] or 0)
            local t = 0.12 + (m[3] - 0.28) * 1.7273
            local th
            if dither == 4 then th = (BAYER4[(ay % 4) * 4 + ax % 4 + 1] + 0.5) / 16
            else th = (BAYER2[(ay % 2) * 2 + ax % 2 + 1] + 0.5) / 4 end
            if m[2] > m[1] then th = 1 - th end   -- both sides of the border share one grid
            if t > th then col = m[2] end
          end
          c[i] = col
        elseif k ~= 1 then
          local r, g, b = rgbOf(p)
          c[i] = pack(min(255, floor(r * k + 0.5)), min(255, floor(g * k + 0.5)), min(255, floor(b * k + 0.5)))
        else c[i] = p end
      end
    end
  end
  if o.clean and match then
    -- a lone pixel of another tone (not of another paint) joins its neighbours
    local fix = {}
    for y = y0 + 1, y1 - 1 do
      for x = max(x0 + 1, px0[y]), min(x1 - 1, px1[y]) do
        local i = y * w + x + 1
        local me = c[i]
        if me and not mark[i] and not (dither > 0 and soft[i]) then
          local a, b, d, e = c[i - 1], c[i + 1], c[i - w], c[i + w]
          if a ~= me and b ~= me and d ~= me and e ~= me then
            for _, j in ipairs({ i - 1, i + 1, i - w }) do
              local q, n = c[j], 0
              if q and base[j] == base[i] then
                if a == q then n = n + 1 end
                if b == q then n = n + 1 end
                if d == q then n = n + 1 end
                if e == q then n = n + 1 end
                if n >= 3 then fix[#fix+1] = { i, q } break end
              end
            end
          end
        end
      end
    end
    for _, e in ipairs(fix) do c[e[1]] = e[2] end
  end
  if o.outline then
    local outside, nd = o.outline == "outside", o.corners and 8 or 4
    local put = {}
    local x2, y2 = x1, y1
    for y = max(0, y0 - 1), min(h - 1, y2 + 1) do
      for x = max(0, x0 - 1), min(w - 1, x2 + 1) do
        local i = y * w + x + 1
        local here = base[i] ~= false
        -- (a quick look: nothing next to an empty pixel, all around a full one)
        local maybe
        if outside then
          maybe = not here and (base[i - 1] or base[i + 1] or base[i - w] or base[i + w]
            or nd == 8 and (base[i - w - 1] or base[i - w + 1] or base[i + w - 1] or base[i + w + 1]))
        else
          maybe = here and (x == 0 or x == w - 1 or y == 0 or y == h - 1 or not (base[i - 1] and base[i + 1] and base[i - w] and base[i + w])
            or nd == 8 and not (base[i - w - 1] and base[i - w + 1] and base[i + w - 1] and base[i + w + 1]))
        end
        if maybe then
          local best, bl
          for d = 1, nd do
            local xx, yy = x + R.DIRS8[d][1], y + R.DIRS8[d][2]
            if filled(xx, yy) ~= here then
              local src = base[here and i or yy * w + xx + 1]
              local col = o.outlineColor or (match and match(src, R.OUTLINE_SHADE)[1]) or darker(src, 0.4)
              local l = light(col & 0xffffff)
              if not bl or l < bl then best, bl = col, l end     -- between two parts: the darker line
              if here then break end
            end
          end
          if best then
            put[#put+1] = i; put[#put+1] = best
            x0, x1, y0, y1 = min(x0, x), max(x1, x), min(y0, y), max(y1, y)
          end
        end
      end
    end
    local extra = G.extra
    for k = 1, #put, 2 do c[put[k]] = put[k + 1]; extra[put[k]] = true end
  end
  return c, x0, y0, x1, y1
end
R.DIRS8 = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 }, { 1, 1 }, { -1, 1 }, { 1, -1 }, { -1, -1 } }

return R
