-- Pixel 3D: software rasterizer.
-- Draws the mesh into a small pixel buffer (canvas size / pixel scale) with a
-- z-buffer, nearest-neighbour texture sampling and flat per-face shading.
-- The buffer is then blown up with integer scaling, which is where the
-- crisp "stepped" pixel look comes from.

local R = {}

local floor, ceil, min, max, sqrt = math.floor, math.ceil, math.min, math.max, math.sqrt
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

-- table.move runs in C: clearing 500k cells costs about a millisecond
local function clear(B)
  local n = B.w * B.h
  table.move(B.tplColor, 1, n, 1, B.color)
  table.move(B.tplDepth, 1, n, 1, B.depth)
  table.move(B.tplZero, 1, n, 1, B.face)
  table.move(B.tplNeg, 1, n, 1, B.texel)
  B.fbox = {}
  B.fshade = {}
  B.fsel = {}
  B.pshade = {}
end

-------------------------------------------------------------------------------
-- triangle rasterization (perspective-correct UVs, incremental edge functions)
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

  local fb = B.fbox[fi]
  if not fb then B.fbox[fi] = { x0, y0, x1, y1 }
  else
    if x0 < fb[1] then fb[1] = x0 end
    if y0 < fb[2] then fb[2] = y0 end
    if x1 > fb[3] then fb[3] = x1 end
    if y1 > fb[4] then fb[4] = y1 end
  end

  local ortho = V.ortho
  local wa = ortho and 1 or 1 / a[3]
  local wb = ortho and 1 or 1 / b[3]
  local wc = ortho and 1 or 1 / c[3]
  local inv = 1 / area
  -- barycentric weights are linear in x and y: step them instead of recomputing
  local d0x, d0y = (by - cy) * inv, (cx - bx) * inv
  local d1x, d1y = (cy - ay) * inv, (ax - cx) * inv

  local hasUV = a[4] ~= nil and tex ~= nil
  -- smooth light: a shade per corner, blended across the triangle
  local vsh = a[6] ~= nil
  local sc, sA, sB = 0, 0, 0
  if vsh then sc, sA, sB = c[6], a[6] - c[6], b[6] - c[6] end
  local pshade = B.pshade
  -- attributes premultiplied by 1/w, expressed as A = Ac + w0*(Aa-Ac) + w1*(Ab-Ac)
  local iwc, iwA, iwB = wc, wa - wc, wb - wc
  local zc, zA, zB = c[3]*wc, a[3]*wa - c[3]*wc, b[3]*wb - c[3]*wc
  local uc, uA, uB, vc, vA, vB = 0, 0, 0, 0, 0, 0
  if hasUV then
    uc, uA, uB = c[4]*wc, a[4]*wa - c[4]*wc, b[4]*wb - c[4]*wc
    vc, vA, vB = c[5]*wc, a[5]*wa - c[5]*wc, b[5]*wb - c[5]*wc
  end

  local color, depth, face, texel = B.color, B.depth, B.face, B.texel
  local texW, texH, texPix = 0, 0, nil
  if hasUV then texW, texH, texPix = tex.w, tex.h, tex.pix end
  local ck1, ck2 = opts.checker[1], opts.checker[2]
  local tintSel = opts.selected
  local flat
  do
    local r = floor(opts.baseR * shade); local g = floor(opts.baseG * shade); local bl = floor(opts.baseB * shade)
    if tintSel then r = (r * 3 + 255) // 4; g = (g * 3 + 150) // 4; bl = (bl * 3) // 4 end
    flat = 0xff000000 | (min(255, bl) << 16) | (min(255, g) << 8) | min(255, r)
  end
  local eps = -1e-7

  for y = y0, y1 do
    local py = y + 0.5
    local px = x0 + 0.5
    local w0 = ((bx - px) * (cy - py) - (by - py) * (cx - px)) * inv
    local w1 = ((cx - px) * (ay - py) - (cy - py) * (ax - px)) * inv
    local idx = y * W + x0 + 1
    for x = x0, x1 do
      local w2 = 1 - w0 - w1
      if w0 >= eps and w1 >= eps and w2 >= eps then
        local iw = iwc + w0 * iwA + w1 * iwB
        local z = (zc + w0 * zA + w1 * zB) / iw
        if z < depth[idx] then
          depth[idx] = z
          face[idx] = fi
          if vsh then
            shade = sc + w0 * sA + w1 * sB
            pshade[idx] = shade
          elseif pshade then
            pshade[idx] = nil
          end
          if hasUV then
            local txi = floor((uc + w0 * uA + w1 * uB) / iw)
            local tyi = floor((vc + w0 * vA + w1 * vB) / iw)
            if txi < 0 then txi = 0 elseif txi >= texW then txi = texW - 1 end
            if tyi < 0 then tyi = 0 elseif tyi >= texH then tyi = texH - 1 end
            local ti = tyi * texW + txi
            texel[idx] = ti
            local p = texPix[ti + 1] or 0
            local al = (p >> 24) & 0xff
            local r, g, bl
            if al == 0 then
              local ck = ((txi + tyi) % 2 == 0) and ck1 or ck2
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
            if tintSel then r = (r * 3 + 255) // 4; g = (g * 3 + 150) // 4; bl = (bl * 3) // 4 end
            if r > 255 then r = 255 end
            if g > 255 then g = 255 end
            if bl > 255 then bl = 255 end
            color[idx] = 0xff000000 | (bl << 16) | (g << 8) | r
          else
            texel[idx] = -1
            if vsh then
              local r = min(255, floor(opts.baseR * shade))
              local g = min(255, floor(opts.baseG * shade))
              local bl = min(255, floor(opts.baseB * shade))
              color[idx] = 0xff000000 | (bl << 16) | (g << 8) | r
            else
              color[idx] = flat
            end
          end
        end
      end
      w0 = w0 + d0x; w1 = w1 + d1x
      idx = idx + 1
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
-- main render
-- state: { mesh, tex = {w,h,pix}, sel, showWire, xray, shading, editing, showGrid }
-------------------------------------------------------------------------------
function R.render(B, V, st)
  local mesh = st.mesh
  clear(B)

  -- light: a headlight from the upper left (view space) by default, or a
  -- fixed sun in world space (st.sun = direction towards the light)
  -- L = the direction the light travels: from upper left, behind the camera
  local L = { 0.45, -0.65, 0.6 }
  if st.sun then
    local d = st.sun
    L = { -(d[1]*V.r[1] + d[2]*V.r[2] + d[3]*V.r[3]), -(d[1]*V.u[1] + d[2]*V.u[2] + d[3]*V.u[3]),
          -(d[1]*V.f[1] + d[2]*V.f[2] + d[3]*V.f[3]) }
  end
  local ll = sqrt(L[1]*L[1] + L[2]*L[2] + L[3]*L[3])
  L = { L[1]/ll, L[2]/ll, L[3]/ll }
  local amb = st.ambient or 0.55
  local bands = st.bands or 0

  local opts = { baseR = 170, baseG = 150, baseB = 160, checker = R.CHECKER }
  local verts = mesh.verts

  -- view-space vertex cache
  local vv = {}
  for i, p in ipairs(verts) do
    local x, y, z = R.toView(V, p)
    vv[i] = { x, y, z }
  end

  local MeshLib = st.MeshLib
  local hidden = st.hidden or {}
  -- smooth light (sprite rendering): corner normals averaged over faces that
  -- meet at less than ~50 degrees, so boxes stay crisp and round parts blend
  local corner
  if st.smooth and V.ortho then
    corner = {}
    local fn, byVert = {}, {}
    for fi, f in ipairs(mesh.faces) do
      if not hidden[f.o] then
        fn[fi] = MeshLib.faceNormal(mesh, f)
        for _, vi in ipairs(f.v) do
          byVert[vi] = byVert[vi] or {}
          table.insert(byVert[vi], fi)
        end
      end
    end
    local cosLimit = math.cos(math.rad(50))
    for fi, n0 in pairs(fn) do
      local f = mesh.faces[fi]
      local list = {}
      for k, vi in ipairs(f.v) do
        local sx, sy, sz = 0, 0, 0
        for _, gi in ipairs(byVert[vi]) do
          local n = fn[gi]
          if n[1]*n0[1] + n[2]*n0[2] + n[3]*n0[3] >= cosLimit then sx, sy, sz = sx + n[1], sy + n[2], sz + n[3] end
        end
        local l = sqrt(sx*sx + sy*sy + sz*sz)
        if l < 1e-9 then sx, sy, sz, l = n0[1], n0[2], n0[3], 1 end
        list[k] = { sx / l, sy / l, sz / l }
      end
      corner[fi] = list
    end
  end
  local function shadeOf(n, backface)
    local nx = n[1]*V.r[1] + n[2]*V.r[2] + n[3]*V.r[3]
    local ny = n[1]*V.u[1] + n[2]*V.u[2] + n[3]*V.u[3]
    local nz = n[1]*V.f[1] + n[2]*V.f[2] + n[3]*V.f[3]
    local d = -(nx*L[1] + ny*L[2] + nz*L[3])
    if backface then d = -d end
    d = max(0, d)
    local sh = amb + (1 - amb) * d
    if backface then sh = sh * 0.6 end
    return sh
  end
  for fi, f in ipairs(mesh.faces) do
   if not hidden[f.o] then
    local n = MeshLib.faceNormal(mesh, f)
    local nx = n[1]*V.r[1] + n[2]*V.r[2] + n[3]*V.r[3]
    local ny = n[1]*V.u[1] + n[2]*V.u[2] + n[3]*V.u[3]
    local nz = n[1]*V.f[1] + n[2]*V.f[2] + n[3]*V.f[3]
    local backface = nz > 0
    if st.shading then
      local d = -(nx*L[1] + ny*L[2] + nz*L[3])
      if backface then d = -d end
      d = max(0, d)
      if bands > 1 then d = floor(d * bands + 0.5) / bands end  -- flat pixel-art steps
      st._shade = amb + (1 - amb) * d
      if backface then st._shade = st._shade * 0.6 end
    else
      st._shade = backface and 0.7 or 1
    end

    local poly = {}
    local cs
    if corner and corner[fi] and st.shading then
      cs = {}
      local lo, hi = math.huge, -math.huge
      for k, n in ipairs(corner[fi]) do
        cs[k] = shadeOf(n, backface)
        lo, hi = min(lo, cs[k]), max(hi, cs[k])
      end
      if hi - lo < 0.01 then cs = nil end   -- a flat face: one shade
    end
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
        sp[k] = { sx, sy, z, p[4], p[5], cs and cs[k] }
      end
      if sp then
        opts.selected = st.editing and st.sel.mode == "face" and st.sel.faces[fi] and f.o == st.active
        B.fshade[fi] = st._shade
        B.fsel[fi] = opts.selected and true or false
        local hasUV = f.uv ~= nil
        local tex = hasUV and ((st.texByObj and st.texByObj[f.o]) or st.tex) or nil
        for k = 2, #sp - 1 do
          rasterTri(B, V, sp[1], sp[k], sp[k+1], fi, st._shade, tex, opts)
        end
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

-- nearest visible vertex to buffer point (bx,by) within radius (buffer px);
-- `allow` (optional) is a set of vertex indices that may be picked
function R.pickVertex(B, V, mesh, bx, by, radius, xray, allow)
  local best, bestD = nil, radius * radius
  for i, p in ipairs(mesh.verts) do
    if not allow or allow[i] then
      local sx, sy, z = R.project(V, p)
      if sx then
        local d = (sx - bx)^2 + (sy - by)^2
        if d <= bestD and (xray or R.depthOK(B, sx, sy, z, 0.5)) then best, bestD = i, d end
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
  return R.depthOK(B, sx, sy, z, 0.5), sx, sy
end

-- is a point at view depth z in front of (or on) what the buffer shows?
-- Checks the cell and its neighbours so points on silhouettes stay visible.
function R.depthOK(B, sx, sy, z, bias)
  local W, H, depth = B.w, B.h, B.depth
  local ix, iy = floor(sx), floor(sy)
  local tol = bias + z * 0.02
  for dy = -1, 1 do
    local y = iy + dy
    if y >= 0 and y < H then
      for dx = -1, 1 do
        local x = ix + dx
        if x >= 0 and x < W and z <= depth[y * W + x + 1] + tol then return true end
      end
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
-- clip segment (x0,y0)-(x1,y1) to [0,W]x[0,H]; returns t0, t1 or nil
local function clipT(x0, y0, x1, y1, W, H)
  local t0, t1 = 0, 1
  local dx, dy = x1 - x0, y1 - y0
  local function edge(p, q)
    if p == 0 then return q >= 0 end
    local r = q / p
    if p < 0 then
      if r > t1 then return false end
      if r > t0 then t0 = r end
    else
      if r < t0 then return false end
      if r < t1 then t1 = r end
    end
    return true
  end
  if edge(-dx, x0) and edge(dx, W - x0) and edge(-dy, y0) and edge(dy, H - y0) then
    return t0, t1
  end
  return nil
end

-- visible runs of a 3D segment; appends {x0,y0,x1,y1} (canvas units) to out
function R.segmentRuns(B, V, p, q, ps, xray, bias, out)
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
  local x0, y0 = R.projectView(V, ax, ay, az)
  local x1, y1 = R.projectView(V, bx, by, bz)
  if not x0 or not x1 then return end
  local W, H = B.w, B.h
  local t0, t1 = clipT(x0, y0, x1, y1, W, H)
  if not t0 then return end
  local i0 = V.ortho and az or 1 / az
  local i1 = V.ortho and bz or 1 / bz
  local function at(t)
    local x, y = x0 + (x1 - x0) * t, y0 + (y1 - y0) * t
    local iv = i0 + (i1 - i0) * t
    return x, y, V.ortho and iv or 1 / iv
  end
  if xray then
    local sx, sy = at(t0)
    local ex, ey = at(t1)
    out[#out+1] = { sx * ps, sy * ps, ex * ps, ey * ps }
    return
  end
  local len = math.sqrt((x1 - x0)^2 + (y1 - y0)^2) * (t1 - t0) * ps
  local n = max(1, ceil(len / 2))
  if n > 3000 then n = 3000 end
  local depth = B.depth
  local runA, runB
  for i = 0, n do
    local t = t0 + (t1 - t0) * i / n
    local x, y, z = at(t)
    local ix, iy = floor(x), floor(y)
    if ix >= W then ix = W - 1 end
    if iy >= H then iy = H - 1 end
    local vis = ix >= 0 and iy >= 0 and z <= depth[iy * W + ix + 1] + bias + z * 0.02
    if vis then
      if not runA then runA = t end
      runB = t
    elseif runA then
      local sx, sy = at(runA)
      local ex, ey = at(runB)
      out[#out+1] = { sx * ps, sy * ps, ex * ps, ey * ps }
      runA = nil
    end
  end
  if runA then
    local sx, sy = at(runA)
    local ex, ey = at(runB)
    out[#out+1] = { sx * ps, sy * ps, ex * ps, ey * ps }
  end
end

--[[
  st: mesh, MeshLib, editing, sel, active, hidden, xray, showGrid, objSel (object mode outline),
      showVerts, showFaceDots, wireAll
  Returns { grid = {segs}, axisX, axisZ, edges, edgesSel, verts, vertsSel, dots, dotsSel, outline }
]]
function R.overlay(B, V, st, ps)
  local O = { grid = {}, axisX = {}, axisZ = {}, edges = {}, edgesSel = {},
              verts = {}, vertsSel = {}, dots = {}, dotsSel = {}, outline = {}, outlineActive = {} }
  local mesh, ML = st.mesh, st.MeshLib
  if st.showGrid then
    -- the floor reaches far past the view: its size follows the zoom, the
    -- line spacing doubles when zoomed out so there are never too many lines
    local dist = st.camDist or 64
    local reach = math.max(st.gridReach or 0, dist * 4, 128)
    local step = 8
    while reach / step > 48 do step = step * 2 end
    local ext = math.ceil(reach / step) * step
    -- centered under the camera target (snapped to the lines), so it never ends
    local cx = math.floor((st.camTarget and st.camTarget[1] or 0) / step + 0.5) * step
    local cz = math.floor((st.camTarget and st.camTarget[3] or 0) / step + 0.5) * step
    -- the outer half of the floor is drawn fainter (fades toward the horizon)
    O.gridFar = {}
    local mid = math.ceil(ext / 2 / step) * step
    local function line(x0, z0, x1, z1, far)
      R.segmentRuns(B, V, { x0, 0, z0 }, { x1, 0, z1 }, ps, false, 0.3, far and O.gridFar or O.grid)
    end
    for i = -ext, ext, step do
      local farLine = math.abs(i) > mid
      if cx + i ~= 0 then
        line(cx + i, cz - ext, cx + i, cz - mid, true)
        line(cx + i, cz - mid, cx + i, cz + mid, farLine)
        line(cx + i, cz + mid, cx + i, cz + ext, true)
      end
      if cz + i ~= 0 then
        line(cx - ext, cz + i, cx - mid, cz + i, true)
        line(cx - mid, cz + i, cx + mid, cz + i, farLine)
        line(cx + mid, cz + i, cx + ext, cz + i, true)
      end
    end
    R.segmentRuns(B, V, { cx - ext, 0, 0 }, { cx + ext, 0, 0 }, ps, false, 0.3, O.axisX)
    R.segmentRuns(B, V, { 0, 0, cz - ext }, { 0, 0, cz + ext }, ps, false, 0.3, O.axisZ)
  end
  local hidden = st.hidden or {}
  if st.editing then
    local act = st.active
    local function mine(f) return f.o == act and not hidden[f.o] end
    local selV = st.selVerts or {}
    local selE = st.sel.mode == "edge" and st.sel.edges or nil
    for _, key in ipairs(ML.edgeList(mesh, mine)) do
      local a, b = ML.edgeVerts(key)
      local isSel
      if selE then isSel = selE[key] else isSel = selV[a] and selV[b] end
      R.segmentRuns(B, V, mesh.verts[a], mesh.verts[b], ps, st.xray, 0.15, isSel and O.edgesSel or O.edges)
    end
    if st.sel.mode == "vert" then
      local used = ML.objectVerts(mesh, { [act] = true })
      for i, p in ipairs(mesh.verts) do
        if used[i] then
          local vis, sx, sy = R.vertexVisible(B, V, p, st.xray)
          if vis then
            local t = st.sel.verts[i] and O.vertsSel or O.verts
            t[#t+1] = { sx * ps, sy * ps }
          end
        end
      end
    elseif st.sel.mode == "face" then
      for fi, f in ipairs(mesh.faces) do
        if mine(f) then
          local c = ML.faceCenter(mesh, f)
          local vis, sx, sy = R.vertexVisible(B, V, c, st.xray)
          if vis then
            local t = st.sel.faces[fi] and O.dotsSel or O.dots
            t[#t+1] = { sx * ps, sy * ps }
          end
        end
      end
    end
  elseif st.wireAll then
    local function vis(f) return not hidden[f.o] end
    for _, key in ipairs(ML.edgeList(mesh, vis)) do
      local a, b = ML.edgeVerts(key)
      R.segmentRuns(B, V, mesh.verts[a], mesh.verts[b], ps, false, 0.15, O.edges)
    end
  end
  -- object mode: pixel outline around the selected objects
  if st.objSel and next(st.objSel) then
    local faces, face, W, H = mesh.faces, B.face, B.w, B.h
    local cls = {}
    for fi, f in ipairs(faces) do
      if st.objSel[f.o] then cls[fi] = (f.o == st.active) and 2 or 1 end
    end
    local function c(i) local fi = face[i]; return fi > 0 and cls[fi] or 0 end
    local bx0, by0, bx1, by1 = math.huge, math.huge, -1, -1
    for fi in pairs(cls) do
      local fb = B.fbox[fi]
      if fb then
        bx0, by0 = min(bx0, fb[1]), min(by0, fb[2])
        bx1, by1 = max(bx1, fb[3]), max(by1, fb[4])
      end
    end
    for y = max(0, by0 - 1), min(H - 1, by1 + 1) do
      local row = y * W
      for x = max(0, bx0 - 1), min(W - 1, bx1 + 1) do
        local i = row + x + 1
        local a = c(i)
        local r = x < W - 1 and c(i + 1) or 0
        local d = y < H - 1 and c(i + W) or 0
        if a ~= r then
          local t = (max(a, r) == 2) and O.outlineActive or O.outline
          t[#t+1] = { (x + 1) * ps - 1, y * ps, 2, ps }
        end
        if a ~= d then
          local t = (max(a, d) == 2) and O.outlineActive or O.outline
          t[#t+1] = { x * ps, (y + 1) * ps - 1, ps, 2 }
        end
        if x == 0 and a > 0 then
          local t = a == 2 and O.outlineActive or O.outline
          t[#t+1] = { 0, y * ps, 2, ps }
        end
        if y == 0 and a > 0 then
          local t = a == 2 and O.outlineActive or O.outline
          t[#t+1] = { x * ps, 0, ps, 2 }
        end
      end
    end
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
    if not R.depthOK(B, px, py, z, 0.3) then return math.huge end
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
