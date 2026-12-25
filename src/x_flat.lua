-- Brushmesh: drawing on the model in 2D.
--   * Draw This View / Draw This Surface Flat: a normal sprite with a picture
--     of the model where every Aseprite tool works. The 3D panel moves aside
--     and shows the drawing on the model while it is made; one button (or
--     just going back to the model's tab) puts it into the texture.
--   * Put a Picture on the Model: any image as a sticker.
--
-- A drawing belongs to its model through a "link" (F.links[sprite id], a copy
-- sits in the drawing's sprite properties). How texels and picture pixels
-- meet: every visible texel looks up the pixel under its center, so nothing
-- has holes; a pixel no texel center falls on goes to the texel it shows.
-- Only pixels that differ from the picture at the start count.

return function(X)
local E, M, R, prefs = X.E, X.M, X.R, X.prefs
local V3 = M.vec
local dot, floor, ceil, min, max, abs = V3.dot, math.floor, math.ceil, math.min, math.max, math.abs
local KEY = E.KEY
local F = { links = {} }
X.flat = F
local function S() return E.S() end
local PAD, LIMIT = 4, 1024

local function on(name, default)   -- a remembered yes / no option
  local v = prefs[name]
  if v == nil then return default end
  return v
end

local function spriteById(id)
  for _, s in ipairs(app.sprites) do if s.id == id then return s end end
end

local function alive(spr) return spr ~= nil and (pcall(function() return spr.width end)) end

-------------------------------------------------------------------------------
-- faces in the picture: a common form for views and for unfolded surfaces.
-- g.faces[fi] = { X = {}, Y = {}, Z = {} } per corner, in camera space
-- (unfolded: picture pixels, Z = 0); g.V projects them
-------------------------------------------------------------------------------
local function project(V, x, y, z)
  if V.ortho then return V.cx + x * V.k, V.cy - y * V.k end
  return V.cx + x * V.focal / z, V.cy - y * V.focal / z
end

-- the renderer's triangles of a face (a fan), for texel -> corner weights
local function fan(f)
  local t, uv = {}, f.uv
  for k = 2, #uv - 1 do
    local a, b, c = uv[1], uv[k], uv[k + 1]
    local d1, e1, d2, e2 = b[1] - a[1], b[2] - a[2], c[1] - a[1], c[2] - a[2]
    local det = d1 * e2 - d2 * e1
    if abs(det) > 1e-9 then t[#t+1] = { a[1], a[2], d1 / det, e1 / det, d2 / det, e2 / det, 1, k, k + 1 } end
  end
  return t
end

-- weights of the texel point (u, v); a point outside is moved onto the face
-- (texels at a slanted edge belong to the face with only a part of them)
local function weights(tris, u, v)
  local best, b0, b1, b2, bt
  for i = 1, #tris do
    local t = tris[i]
    local x, y = u - t[1], v - t[2]
    local w1, w2 = x * t[6] - y * t[5], y * t[3] - x * t[4]
    local w0 = 1 - w1 - w2
    local m = min(w0, w1, w2)
    if not best or m > best then best, b0, b1, b2, bt = m, w0, w1, w2, t end
    if m >= -1e-7 then break end
  end
  if best < 0 then
    b0, b1, b2 = max(b0, 0), max(b1, 0), max(b2, 0)
    local s = b0 + b1 + b2
    b0, b1, b2 = b0 / s, b1 / s, b2 / s
  end
  return bt, b0, b1, b2
end

-- does face g cover the point (sx, sy) at depth z or nearer?
local function covers(G, gi, sx, sy, z)
  local g = G.faces[gi]
  if not g then return true end   -- (a face without texture)
  local V, n = G.V, #g.X
  local px, py = g.px, g.py
  if not px then
    px, py = {}, {}
    for k = 1, n do
      if not V.ortho and g.Z[k] < 0.05 then return true end
      px[k], py[k] = project(V, g.X[k], g.Y[k], g.Z[k])
    end
    g.px, g.py = px, py
  end
  for k = 2, n - 1 do
    local ax, ay, bx, by, cx, cy = px[1], py[1], px[k], py[k], px[k+1], py[k+1]
    local det = (bx - ax) * (cy - ay) - (cx - ax) * (by - ay)
    if abs(det) > 1e-9 then
      local w1 = ((sx - ax) * (cy - ay) - (cx - ax) * (sy - ay)) / det
      local w2 = ((bx - ax) * (sy - ay) - (sx - ax) * (by - ay)) / det
      local w0 = 1 - w1 - w2
      if w0 > 1e-4 and w1 > (k < n - 1 and -1e-6 or 1e-4) and w2 > (k > 2 and -1e-6 or 1e-4) then   -- (inner edges belong to it)
        local zg
        if V.ortho then zg = w0 * g.Z[1] + w1 * g.Z[k] + w2 * g.Z[k+1]
        else zg = 1 / (w0 / g.Z[1] + w1 / g.Z[k] + w2 / g.Z[k+1]) end
        if zg <= z + 1e-3 then return true end
      end
    end
  end
  return false
end

-- texel <-> pixel: { fi, x, y, p, sx, sy } lists (p: 1-based pixel). The first
-- `n` entries are texels with the pixel under them, the rest are pixels
-- that no texel center fell on, with the texel they show.
-- G = { V, B = {w, h, face, texel, depth}, faces, order }, o.through, o.graze
function F.map(G, o)
  local s = S()
  local mesh, B, V = s.mesh, G.B, G.V
  local W, H, face, texel, depth, tw = B.w, B.h, B.face, B.texel, B.depth, s.tex.w
  local efi, ex, ey, ep, esx, esy, n = {}, {}, {}, {}, {}, {}, 0
  local land, seen = {}, {}
  for p = 1, W * H do local fi = face[p]; if fi and fi > 0 then seen[fi] = true end end
  for _, fi in ipairs(G.order) do
    local f, g = mesh.faces[fi], G.faces[fi]
    if not (o.graze and g.cos and g.cos < 0.15) and (seen[fi] or g.front or o.through) then
      local tris = fan(f)
      local gx, gy, gz = g.X, g.Y, g.Z
      for _, r in ipairs(#tris > 0 and M.faceCover(f) or {}) do
        for x = r.x, r.x + r.w - 1 do
          local t, w0, w1, w2 = weights(tris, x + 0.5, r.y + 0.5)
          local a, b, c = t[7], t[8], t[9]
          local z = w0 * gz[a] + w1 * gz[b] + w2 * gz[c]
          if V.ortho or z > 0.05 then
            local sx, sy = project(V, w0 * gx[a] + w1 * gx[b] + w2 * gx[c], w0 * gy[a] + w1 * gy[b] + w2 * gy[c], z)
            local ix, iy = floor(sx + 1e-6), floor(sy + 1e-6)
            local p, use
            local inside = ix >= 0 and iy >= 0 and ix < W and iy < H
            if inside then p = iy * W + ix + 1 end
            local at = p and face[p]
            if at == fi then use = p
            elseif at and at > 0 and not o.flat and covers(G, at, sx, sy, z) then use = nil
            else
              -- the closest pixel that shows this face; corners and faces
              -- smaller than a pixel take what their neighbours take
              local bd, od, other
              for yy = max(0, iy - 1), min(H - 1, iy + 1) do
                for xx = max(0, ix - 1), min(W - 1, ix + 1) do
                  local q = yy * W + xx + 1
                  local gi = face[q]
                  local d = (xx + 0.5 - sx) ^ 2 + (yy + 0.5 - sy) ^ 2
                  if gi == fi then
                    if not bd or d < bd then bd, use = d, q end
                  elseif g.front and gi > 0 and (not od or d < od) and mesh.faces[gi].o == f.o
                    and abs(z - depth[q]) < 3 / (V.ortho and V.k or V.focal / z) then od, other = d, q end
                end
              end
              use = use or other
            end
            if not use and o.through then use = p end
            if use then
              n = n + 1
              efi[n], ex[n], ey[n], ep[n], esx[n], esy[n] = fi, x, r.y, use, sx, sy
              land[use] = true
            end
          end
        end
      end
    end
  end
  local m = n
  for p = 1, W * H do
    local fi = face[p]
    if fi and fi > 0 and not land[p] and texel[p] >= 0 then
      local g = G.faces[fi]
      if g and not (o.graze and g.cos and g.cos < 0.15) then
        local x, y = texel[p] % tw, texel[p] // tw
        if X.faceCells(fi)[y * 65536 + x] then
          m = m + 1
          efi[m], ex[m], ey[m], ep[m] = fi, x, y, p
          land[p] = true
        end
      end
    end
  end
  return { n = n, m = m, fi = efi, x = ex, y = ey, p = ep, sx = esx, sy = esy, land = land }
end

-- camera space of the shown faces; mesh = the model as posed
function F.viewFaces(V, mesh, shown)
  local G = { V = V, faces = {}, order = {} }
  local vx, vy, vz = {}, {}, {}
  for i, p in ipairs(mesh.verts) do vx[i], vy[i], vz[i] = R.toView(V, p) end
  for fi, f in ipairs(mesh.faces) do
    if shown[f.o] and f.uv then
      local g = { X = {}, Y = {}, Z = {} }
      for k, vi in ipairs(f.v) do g.X[k], g.Y[k], g.Z[k] = vx[vi], vy[vi], vz[vi] end
      local n, d = M.faceNormal(mesh, f), V.f
      if not V.ortho then d = V3.norm(V3.sub(M.faceCenter(mesh, f), V.eye)) end
      local c = dot(n, d)
      g.cos, g.front = abs(c), c < -1e-6
      G.faces[fi] = g
      G.order[#G.order+1] = fi
    end
  end
  return G
end

-------------------------------------------------------------------------------
-- the camera of a picture
-------------------------------------------------------------------------------
local AXES = { { "Right", { 1, 0, 0 } }, { "Left", { -1, 0, 0 } }, { "Top", { 0, 1, 0 } }, { "Bottom", { 0, -1, 0 } },
  { "Front", { 0, 0, 1 } }, { "Back", { 0, 0, -1 } } }

-- the size of a face's texels and how they lie on the screen axes r, u
local function texelLook(mesh, f, r, u)
  local fr = M.faceFrame(mesh, f)
  if not fr then return nil end
  local o = M.frameToWorld(fr, 0, 0)
  local du, dv = V3.sub(M.frameToWorld(fr, 1, 0), o), V3.sub(M.frameToWorld(fr, 0, 1), o)
  local cells = 0
  for _, run in ipairs(M.faceCover(f)) do cells = cells + run.w end
  return { size = (V3.len(du) + V3.len(dv)) / 2, lu = V3.len(du), lv = V3.len(dv), cells = cells,
    ax = dot(du, r), ay = dot(du, u), bx = dot(dv, r), by = dot(dv, u), ox = dot(o, r), oy = -dot(o, u) }
end

local function vote(t, key, weight, value)
  local e = t[key]
  if not e then e = { w = 0, v = value }; t[key] = e end
  e.w = e.w + weight
  if not t.best or e.w > t.best.w then t.best = e end
end

-- A camera for a picture of the shown objects from where the user looks.
-- Close to an axis or to a flat side it looks straight at it, and pixels lie
-- exactly on texels.
function F.camera(mesh, shown)
  local s = S()
  local _, _, vw, vh = E.viewport()
  local C = R.setup(s.cam, vw, vh)
  local back, name = { -C.f[1], -C.f[2], -C.f[3] }, "View"
  local persp = not s.cam.ortho and on("flatPersp", false)
  if not persp then
    local best = math.cos(math.rad(10))
    local dir
    for _, a in ipairs(AXES) do
      local d = dot(back, a[2])
      if d > best then best, dir, name = d, a[2], a[1] end
    end
    if not dir then
      -- the biggest flat side that nearly faces the camera
      local areas = {}
      for _, f in ipairs(mesh.faces) do
        if shown[f.o] and f.uv then
          local n = M.faceNormal(mesh, f)
          if dot(n, back) > best then
            vote(areas, string.format("%.3f %.3f %.3f", n[1], n[2], n[3]), abs(X.uvArea(f)), n)
          end
        end
      end
      dir = areas.best and areas.best.v
    end
    back = dir and V3.norm(dir) or back
  end
  local r
  if abs(back[2]) > 0.999 then
    r = abs(C.r[1]) >= abs(C.r[3]) and { C.r[1] < 0 and -1 or 1, 0, 0 } or { 0, 0, C.r[3] < 0 and -1 or 1 }
  else r = V3.norm({ back[3], 0, -back[1] }) end
  if persp then r = C.r end
  local f = { -back[1], -back[2], -back[3] }
  local u = persp and C.u or V3.cross(r, f)

  -- pixels as big as most texels, on their grid where the view is straight
  local straight, sizes = {}, {}
  for _, fc in ipairs(mesh.faces) do
    if shown[fc.o] and fc.uv then
      local facing = dot(M.faceNormal(mesh, fc), back)
      local t = facing > 0.05 and texelLook(mesh, fc, r, u)
      if t and t.size > 1e-6 then
        vote(sizes, string.format("%.3f", t.size), t.cells * facing, t.size)
        local turned = abs(t.ax) < abs(t.ay)
        local off = turned and max(abs(t.ax), abs(t.by)) or max(abs(t.ay), abs(t.bx))
        if facing > 0.9999 and abs(t.lu - t.lv) < 1e-3 * t.size and off < 1e-3 * t.size then
          local z = t.size
          local gx, gy = t.ox / z, t.oy / z
          gx, gy = gx - floor(gx + 1e-4), gy - floor(gy + 1e-4)
          vote(straight, string.format("%.3f %.2f %.2f", z, gx, gy), t.cells, { z, gx, gy })
        end
      end
    end
  end
  local size = straight.best and straight.best.v[1] or sizes.best and sizes.best.v or 1
  local k = 1 / size
  local gx, gy = 0, 0
  if straight.best and not persp then gx, gy = straight.best.v[2], straight.best.v[3]
  elseif on("flatDetail", false) then k = k * 2 end

  local V = { r = r, u = u, f = f, ortho = not persp, k = k, cx = 0, cy = 0, name = name }
  local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
  if persp then V.eye, V.focal = C.eye, k * s.cam.dist
  else V.eye, V.focal = V3.scale(back, 4000), 1 end
  local used = {}
  for _, fc in ipairs(mesh.faces) do if shown[fc.o] then for _, vi in ipairs(fc.v) do used[vi] = true end end end
  for vi in pairs(used) do
    local x, y, z = R.toView(V, mesh.verts[vi])
    if not persp or z > 0.05 then
      x, y = project(V, x, y, z)
      x0, y0, x1, y1 = min(x0, x), min(y0, y), max(x1, x), max(y1, y)
    else x0, y0, x1, y1 = -math.huge, -math.huge, math.huge, math.huge end
  end
  if persp then   -- no more than the 3D view shows
    local hx, hy = vw / 2 / C.focal * V.focal, vh / 2 / C.focal * V.focal
    x0, y0, x1, y1 = max(x0, -hx), max(y0, -hy), min(x1, hx), min(y1, hy)
  end
  if not (x0 < math.huge) or x1 < x0 or y1 < y0 then return nil, "Nothing of the model is in view" end
  V.cx = PAD - floor(x0 - gx + 1e-4) - gx
  V.cy = PAD - floor(y0 - gy + 1e-4) - gy
  V.w, V.h = ceil(x1 + V.cx - 1e-4) + PAD, ceil(y1 + V.cy - 1e-4) + PAD
  if V.w > LIMIT or V.h > LIMIT then
    return nil, "Too big for one picture (" .. V.w .. "x" .. V.h .. "). Select a part and turn on Draw Only Selected Objects"
  end
  V.straight = straight.best ~= nil and not persp
  return V
end

-------------------------------------------------------------------------------
-- surfaces folded flat, one texel = one pixel, upright
-------------------------------------------------------------------------------
-- fis: face numbers, the main one first. Returns G like a view's, and its
-- size; the buffer holds the picture.
function F.unfold(mesh, fis)
  local s = S()
  local set, order = {}, {}
  for _, fi in ipairs(fis) do set[fi] = true end
  local G = { faces = {}, order = order }
  local grid = {}              -- [y * 65536 + x] = face
  local texelAt = {}
  local tw, th = s.tex.w, s.tex.h
  local right, bottom = 0, 0

  -- draws a face with corners P ({x, y}) into cells; nil when it lies on others
  local function raster(fi, P)
    local f = mesh.faces[fi]
    local uv, cells, hits, total = f.uv, {}, 0, 0
    for k = 2, #P - 1 do
      local a, b, c = P[1], P[k], P[k+1]
      local det = (b[1]-a[1]) * (c[2]-a[2]) - (c[1]-a[1]) * (b[2]-a[2])
      if abs(det) > 1e-9 then
        for y = floor(min(a[2], b[2], c[2])), ceil(max(a[2], b[2], c[2])) - 1 do
          for x = floor(min(a[1], b[1], c[1])), ceil(max(a[1], b[1], c[1])) - 1 do
            local px, py = x + 0.5 - a[1], y + 0.5 - a[2]
            local w1 = (px * (c[2]-a[2]) - (c[1]-a[1]) * py) / det
            local w2 = ((b[1]-a[1]) * py - px * (b[2]-a[2])) / det
            local w0 = 1 - w1 - w2
            if w0 > -1e-6 and w1 > -1e-6 and w2 > -1e-6 then
              local key = (y + 32768) * 65536 + x + 32768
              if not cells[key] then
                total = total + 1
                if grid[key] then hits = hits + 1 end
                local u = floor(w0 * uv[1][1] + w1 * uv[k][1] + w2 * uv[k+1][1] + 1e-5)
                local v = floor(w0 * uv[1][2] + w1 * uv[k][2] + w2 * uv[k+1][2] + 1e-5)
                cells[key] = max(0, min(th - 1, v)) * tw + max(0, min(tw - 1, u)) + 1
              end
            end
          end
        end
      end
    end
    if hits > max(2, total * 0.05) then return nil end
    return cells
  end

  local done = {}
  local function place(fi, L, P, cells)
    done[fi] = true
    for key, ti in pairs(cells) do if not grid[key] then grid[key] = fi; texelAt[key] = ti - 1 end end
    order[#order+1] = fi
    local g = { X = {}, Y = {}, Z = {}, P = P, L = L, front = true }
    for k, p in ipairs(P) do
      g.X[k], g.Y[k], g.Z[k] = p[1], -p[2], 0
      right, bottom = max(right, p[1]), max(bottom, p[2])
    end
    G.faces[fi] = g
  end
  local function corners(fi, L)
    local P = {}
    for k, vi in ipairs(mesh.faces[fi].v) do
      local p = mesh.verts[vi]
      P[k] = { dot(p, L[1]) + L[3], dot(p, L[2]) + L[4] }
    end
    return P
  end

  for _, root in ipairs(fis) do
    local f = mesh.faces[root]
    if not done[root] and f and f.uv then
      -- picture axes = the texel axes of the first face, the way it stands
      local _, _, _, ua, va = M.projectFace(mesh, f)
      local fr = M.faceFrame(mesh, f)
      local ax, ay = ua, va
      local base, basis = nil, nil
      if fr then
        local o = M.frameToWorld(fr, 0, 0)
        local du, dv = V3.sub(M.frameToWorld(fr, 1, 0), o), V3.sub(M.frameToWorld(fr, 0, 1), o)
        -- (rows that read texel coordinates off a point of the plane)
        local g11, g12, g22 = dot(du, du), dot(du, dv), dot(dv, dv)
        local gd = g11 * g22 - g12 * g12
        local ru = V3.scale(V3.sub(V3.scale(du, g22), V3.scale(dv, g12)), 1 / gd)
        local rv = V3.scale(V3.sub(V3.scale(dv, g11), V3.scale(du, g12)), 1 / gd)
        local cu, cv = dot(du, ua) / math.sqrt(g11), dot(dv, ua) / math.sqrt(g22)
        if abs(cu) >= abs(cv) - 1e-6 then ax, ay = ru, rv else ax, ay = rv, ru; du, dv = dv, du end
        if dot(du, ua) < 0 then ax = V3.scale(ax, -1) end
        if dot(dv, va) < 0 then ay = V3.scale(ay, -1) end
        base, basis = o, true
      end
      base = base or mesh.verts[f.v[1]]
      local L = { ax, ay, -dot(base, ax), -dot(base, ay) }
      local P = corners(root, L)
      local mx, my = math.huge, math.huge
      for _, p in ipairs(P) do mx, my = min(mx, p[1]), min(my, p[2]) end
      -- islands next to each other; faces folded out may go left of it, the
      -- whole picture is moved to fit in the end
      L[3], L[4] = L[3] - floor(mx + 1e-4), L[4] - floor(my + 1e-4)
      local island = { { root, L } }
      local function shift(list, dx)
        for _, e in ipairs(list) do
          for _, p in ipairs(e[3]) do p[1] = p[1] + dx end
          e[2][3] = e[2][3] + dx
        end
      end
      island[1][3] = corners(root, L)
      -- first the outline of the island by itself, on an empty grid
      local outer, outerT, oright, obottom = grid, texelAt, right, bottom
      grid, texelAt, right, bottom = {}, {}, 0, 0
      place(root, L, island[1][3], raster(root, island[1][3]) or {})
      local at = 1
      while island[at] do
        local cur = island[at]
        at = at + 1
        local cf, cg = mesh.faces[cur[1]], cur[3]
        for _, e in ipairs(X.faceNeighbours(cur[1])) do
          local gi = e.gi
          if set[gi] and not done[gi] and mesh.faces[gi].uv then
            local gf = mesh.faces[gi]
            local va1, vb1 = cf.v[e.k], cf.v[e.k % #cf.v + 1]
            local A, Bp = mesh.verts[va1], mesh.verts[vb1]
            local a2, b2 = cg[e.k], cg[e.k % #cf.v + 1]
            local ed = V3.sub(Bp, A)
            local l = V3.len(ed)
            if l > 1e-6 then
              ed = V3.scale(ed, 1 / l)
              -- into the neighbour, away from the edge; in the picture: away from this face
              local c = V3.sub(M.faceCenter(mesh, gf), A)
              local w = V3.norm(V3.sub(c, V3.scale(ed, dot(c, ed))))
              local function into(face, L2)   -- how the picture axis runs into a face
                local cc = V3.sub(M.faceCenter(mesh, face), A)
                local ww = V3.norm(V3.sub(cc, V3.scale(ed, dot(cc, ed))))
                return dot(ww, L2[1]), dot(ww, L2[2])
              end
              local wx, wy = into(cf, cur[2])
              local ex, ey = (b2[1] - a2[1]) / l, (b2[2] - a2[2]) / l
              local L2 = { V3.add(V3.scale(ed, ex), V3.scale(w, -wx)), V3.add(V3.scale(ed, ey), V3.scale(w, -wy)), 0, 0 }
              L2[3], L2[4] = a2[1] - dot(A, L2[1]), a2[2] - dot(A, L2[2])
              local P2 = corners(gi, L2)
              local cells = raster(gi, P2)
              if cells then
                place(gi, L2, P2, cells)
                island[#island+1] = { gi, L2, P2 }
              end
            end
          end
        end
      end
      -- then beside the islands before it
      local ix, iy = math.huge, math.huge
      for _, e in ipairs(island) do for _, p in ipairs(e[3]) do ix, iy = min(ix, p[1]), min(iy, p[2]) end end
      ix, iy = floor(ix + 1e-4), floor(iy + 1e-4)
      local dx, dy = (oright > 0 and ceil(oright - 1e-4) + 2 or 0) - ix, -iy
      shift(island, dx)
      for _, e in ipairs(island) do
        for k, p in ipairs(e[3]) do p[2] = p[2] + dy; G.faces[e[1]].X[k], G.faces[e[1]].Y[k] = p[1], -p[2] end
      end
      local igrid, itexel = grid, texelAt
      grid, texelAt = outer, outerT
      for key, fi in pairs(igrid) do
        local k2 = key + dy * 65536 + dx
        grid[k2], texelAt[k2] = fi, itexel[key]
      end
      right, bottom = max(oright, right + dx), max(obottom, bottom + dy)
    end
  end
  if #order == 0 then return nil, "These faces have no texture yet" end

  local w, h = ceil(right - 1e-4) + 2 * PAD, ceil(bottom - 1e-4) + 2 * PAD
  if w > LIMIT or h > LIMIT then return nil, "Too big for one picture. Select fewer faces" end
  local B = { w = w, h = h, face = {}, texel = {}, depth = {} }
  for p = 1, w * h do B.face[p], B.texel[p], B.depth[p] = 0, -1, 0 end
  for key, fi in pairs(grid) do
    local x, y = key % 65536 - 32768 + PAD, key // 65536 - 32768 + PAD
    if x >= 0 and y >= 0 and x < w and y < h then B.face[y * w + x + 1], B.texel[y * w + x + 1] = fi, texelAt[key] end
  end
  G.V = { ortho = true, k = 1, cx = PAD, cy = PAD, w = w, h = h }
  G.B = B
  -- texels cut by a slanted edge get their pixel too
  for _, fi in ipairs(order) do
    local g, tris = G.faces[fi], fan(mesh.faces[fi])
    local uv, P = mesh.faces[fi].uv, nil
    for _, r in ipairs(#tris > 0 and M.faceCover(mesh.faces[fi]) or {}) do
      for x = r.x, r.x + r.w - 1 do
        -- (not moved onto the face: the pixel where the texel really lies)
        local t = tris[1]
        local dx, dy = x + 0.5 - t[1], r.y + 0.5 - t[2]
        local w1, w2 = dx * t[6] - dy * t[5], dy * t[3] - dx * t[4]
        local w0 = 1 - w1 - w2
        local px = floor(w0 * g.X[1] + w1 * g.X[t[8]] + w2 * g.X[t[9]] + PAD + 1e-6)
        local py = floor(-(w0 * g.Y[1] + w1 * g.Y[t[8]] + w2 * g.Y[t[9]]) + PAD + 1e-6)
        if px >= 0 and py >= 0 and px < w and py < h and #mesh.faces[fi].v <= 4 then
          local p = py * w + px + 1
          if B.face[p] == 0 then B.face[p], B.texel[p] = fi, r.y * tw + x end
        end
      end
    end
  end
  return G
end

-------------------------------------------------------------------------------
-- links
-------------------------------------------------------------------------------
-- the model as it stood when the picture was made
function F.meshOf(link)
  local s = S()
  return link.posed and X.posedMesh(max(1, min(#s.sprite.frames, link.frame))) or s.mesh
end

function F.shownOf(link, mesh)
  local shown, all = {}, true
  local at = {}
  for oi, o in ipairs((mesh or S().mesh).objects) do at[o.uid] = oi end
  for _, uid in ipairs(link.objs) do if at[uid] then shown[at[uid]] = true else all = false end end
  return shown, all
end

-- changes when the shape in the picture does (not when it is painted)
function F.shape(link, mesh)
  mesh = mesh or F.meshOf(link)
  local shown, all = F.shownOf(link, mesh)
  if not all then return "gone" end
  local h, n = 5381, 0
  local function face(fi)
    local f = mesh.faces[fi]
    if not f then h = h * 33 + 1; return end
    n = n + 1
    for _, vi in ipairs(f.v) do
      local p = mesh.verts[vi]
      for c = 1, 3 do h = (h * 33 + floor(p[c] * 512 + 0.5)) & 0xffffffffffff end
    end
  end
  if link.faces then for _, fi in ipairs(link.faces) do face(fi) end
  else for fi, f in ipairs(mesh.faces) do if shown[f.o] then face(fi) end end end
  return n .. ":" .. h
end

-- picture and map of a link for the model as it is now
function F.build(link)
  local s = S()
  local key = table.concat({ s.rev or 0, tostring(s.mesh), tostring(on("flatThrough", false)), tostring(on("flatGraze", true)), link.frame,
    s.sprite.width, s.sprite.height }, " ")
  if link.built and link.built.key == key then return link.built end
  if s.texDirty or not s.tex then E.refreshTexture() end
  local mesh = F.meshOf(link)
  local G, err
  if link.faces then
    G, err = F.unfold(mesh, link.faces)
    if not G then error(err, 0) end
    if G.B.w ~= link.w or G.B.h ~= link.h then error("This surface changed. Draw it again; this drawing stays open to copy from", 0) end
  else
    local shown = F.shownOf(link)
    local hidden = {}
    for oi in ipairs(mesh.objects) do if not shown[oi] then hidden[oi] = true end end
    G = F.viewFaces(link.V, mesh, shown)
    local B = R.newBuffers(link.w, link.h)
    R.render(B, link.V, { mesh = mesh, tex = s.tex, texByObj = s.texByObj, hidden = hidden, shading = false, sel = s.sel })
    G.B = B
  end
  local map = F.map(G, { through = on("flatThrough", false) and not link.faces, graze = on("flatGraze", true), flat = link.faces ~= nil })
  link.built = { key = key, G = G, map = map }
  return link.built
end

-- the model in exact texture colors
function F.picture(link, G)
  local s = S()
  local B, pix = G.B, {}
  for p = 1, B.w * B.h do
    local fi, c = B.face[p], 0
    if fi and fi > 0 then
      local ti = B.texel[p]
      c = ti >= 0 and (X.texOf(s.mesh.faces[fi].o).pix[ti + 1] or 0) or R.CLAY
      if c >> 24 == 0 then c = 0 end
    end
    pix[p] = c
  end
  return pix
end

local function toImage(pix, w, h)
  local rows, fmt = {}, "<" .. string.rep("I4", w)
  for y = 0, h - 1 do rows[#rows+1] = string.pack(fmt, table.unpack(pix, y * w + 1, y * w + w)) end
  local img = Image(w, h, ColorMode.RGB)
  img.bytes = table.concat(rows)
  return img
end

local function packRuns(pix)
  local out, last, n = {}, nil, 0
  for i = 1, #pix do
    if pix[i] == last then n = n + 1
    else
      if last then out[#out+1] = n; out[#out+1] = last end
      last, n = pix[i], 1
    end
  end
  out[#out+1] = n; out[#out+1] = last
  return out
end

local function unpackRuns(runs)
  local pix, n = {}, 0
  for i = 1, #runs, 2 do for _ = 1, runs[i] do n = n + 1; pix[n] = runs[i + 1] end end
  return pix
end

function F.linkOf(spr)
  if not alive(spr) then return nil end
  local link = F.links[spr.id]
  if link then return link end
  local ok, p = pcall(function() return spr.properties(KEY).flat end)
  if not ok or type(p) ~= "table" or not p.base then return nil end
  -- a drawing from a file, or the plugin was reloaded
  link = { spr = spr, id = spr.id, model = p.model, file = p.file, title = p.title, w = p.w, h = p.h, frame = p.frame, posed = p.posed,
    V = p.V, faces = p.faces, objs = p.objs or {}, shapeId = p.shapeId, cam = p.cam, base = unpackRuns(p.base), wrote = {}, dirty = true, stored = true }
  F.links[spr.id] = link
  link.applied = F.read(link) or ""
  return link
end

function F.modelOf(link)
  local spr = spriteById(link.model)
  -- (numbers of an earlier session mean nothing: those are looked up below)
  if spr and not link.stored and E.isModel(spr) then return spr end
  if (link.file or "") ~= "" then
    for _, s in ipairs(app.sprites) do if s.filename == link.file and E.isModel(s) then return s end end
  end
  if not link.stored then return nil end
  -- saved under a name later: an open model with exactly this shape
  link.tried = link.tried or {}
  for _, s in ipairs(app.sprites) do
    if not link.tried[s.id] and E.isModel(s) then
      link.tried[s.id] = true
      local ok, same = pcall(function() return F.shape(link, M.deserialize(s.properties(KEY).mesh)) == link.shapeId end)
      if ok and same then link.model, link.stored = s.id, nil; return s end
    end
  end
end

-- What the drawing shows now, compared with the picture it started from:
-- link.now = colors, link.ink = drawn over (even in the same color).
-- Returns the pixels' bytes; nil, why when it cannot be used.
function F.read(link)
  local spr = link.spr
  if not alive(spr) then return link.state end
  if spr.width ~= link.w or spr.height ~= link.h then
    return nil, "The drawing's canvas changed its size, so it no longer lines up with the model. Undo that (it was " .. link.w .. "x" .. link.h .. ")"
  end
  if spr.colorMode ~= ColorMode.RGB then return nil, "The drawing must stay in RGB: Sprite > Color Mode > RGB Color" end
  local fr = app.sprite == spr and app.frame and app.frame.frameNumber or link.at or 1
  fr = max(1, min(#spr.frames, fr))
  link.at = fr
  local img, ink = Image(link.w, link.h, ColorMode.RGB), Image(link.w, link.h, ColorMode.RGB)
  local tagged = false
  local function look(list)
    for _, l in ipairs(list) do
      local mine = false
      pcall(function() mine = l.properties(KEY).flat == true end)
      if l.isGroup then
        if l.isVisible then look(l.layers) end
      elseif l.isImage and not l.isTilemap and not l.isReference and (mine or l.isVisible) then
        local cel = l:cel(fr) or (mine and l:cel(1))
        if mine then
          -- dimmed or hidden to see better: still the model as it is
          tagged = true
          if cel then img:drawImage(cel.image, cel.position, 255, BlendMode.SRC) end
        elseif cel then
          local op = ((l.opacity or 255) * (cel.opacity or 255) + 127) // 255
          img:drawImage(cel.image, cel.position, op, l.blendMode or BlendMode.NORMAL)
          if tagged then ink:drawImage(cel.image, cel.position, op, BlendMode.NORMAL) end
        end
      end
    end
  end
  look(spr.layers)
  link.now, link.ink, link.tagged = X.readPixels(img), X.readPixels(ink), tagged
  link.state = img.bytes .. ink.bytes
  return link.state
end

-- which texels get which color: { [key] = { x, y, value, face } }, how many
-- drawn pixels missed the model
function F.evaluate(link)
  local s = S()
  local map = F.build(link).map
  local now, ink, base, tagged = link.now, link.ink, link.base, link.tagged
  local tw = s.tex.w
  local want, new = {}, {}
  local missed = 0
  for p = 1, link.w * link.h do
    local v, c = now[p], nil
    if v >> 24 == 0 then
      if tagged and base[p] ~= 0 then c = 0 end      -- erased
    elseif v ~= base[p] or ink[p] >> 24 > 0 then c = v end
    if c then
      new[p] = c
      if not map.land[p] then missed = missed + 1 end
    end
  end
  if next(new) == nil then return want, 0 end
  local faces = s.mesh.faces
  local list = {}
  for i = 1, map.m do
    local v = new[map.p[i]]
    if v then
      local fi = map.fi[i]
      local key = faces[fi].o * 2^32 // 1 | map.y[i] * tw + map.x[i]
      if not want[key] then
        local w = { map.x[i], map.y[i], v, fi }
        want[key] = w
        list[#list+1] = w
      end
    end
  end
  F.addMirror(list, want)
  return want, missed
end

-- Mirror X: the other side too, where nothing was drawn itself
function F.addMirror(list, want)
  local s = S()
  if not s.mirror then return end
  local keep = s.stroke
  s.stroke = { mirrors = {} }
  for _, w in ipairs(list) do
    local mx, my, gi = X.mirrorTexel(w[1], w[2], w[4])
    if mx and X.faceCells(gi)[my * 65536 + mx] then
      local key = s.mesh.faces[gi].o * 2^32 // 1 | my * s.tex.w + mx
      if not want[key] then want[key] = { mx, my, w[3], gi } end
    end
  end
  s.stroke = keep
end

function F.pending(link)
  if link.dirty then
    local st = F.read(link)
    if not st then return false end
  end
  return link.state ~= link.applied and link.state ~= link.skip
end

-------------------------------------------------------------------------------
-- making a drawing
-------------------------------------------------------------------------------
function F.create(link, title)
  local s = S()
  local model = s.sprite
  if app.sprite ~= model then error("switch to the model's tab first", 0) end
  link.model, link.file, link.frame, link.title, link.wrote = model.id, model.filename, X.curFrame(), title, {}
  link.posed = s.mode == "object" or (s.mode == "paint" and prefs.paintPose ~= false)
  link.objs = link.objs or {}
  local G = F.build(link).G
  local pix = F.picture(link, G)
  link.shapeId = F.shape(link)
  link.cam = { yaw = s.cam.yaw, pitch = s.cam.pitch, dist = s.cam.dist, ortho = s.cam.ortho, target = { table.unpack(s.cam.target) } }
  local img = toImage(pix, link.w, link.h)
  F.making = true
  local spr
  local ok, err = pcall(function()
    spr = Sprite(link.w, link.h, ColorMode.RGB)
    pcall(function() spr.filename = title .. " of " .. (app.fs.fileTitle(model.filename) ~= "" and app.fs.fileTitle(model.filename) or "model") end)
    app.transaction("Draw in 2D", function()
      pcall(function() spr:setPalette(model.palettes[1]) end)
      local l = spr.layers[1]
      l.name = "Model (unlock to erase or move)"
      spr.cels[1].image = img
      l.properties(KEY).flat = true
      l.isEditable = false
      spr:newLayer().name = "Draw here"
      local p = spr.properties(KEY)
      p.flat = { v = 1, model = link.model, file = link.file, title = title, w = link.w, h = link.h, frame = link.frame, posed = link.posed,
        V = link.V, faces = link.faces, objs = link.objs, shapeId = link.shapeId, cam = link.cam, base = packRuns(pix) }
    end)
    app.layer = spr.layers[2]
  end)
  F.making = false
  if not ok then
    if alive(spr) then pcall(function() spr:close() end) end
    pcall(function() app.sprite = model end)
    error(err, 0)
  end
  link.spr, link.id, link.base = spr, spr.id, pix
  F.links[spr.id] = link
  link.applied = F.read(link)
  link.dirty = true
  F.enter(link)
  pcall(app.refresh)
  F.showCanvas(link)
  E.say("Draw on the picture with any tool. The model shows it at once")
  return spr
end

-- D: what the camera sees
function F.drawView()
  local s = S()
  if not E.needModel() then return end
  if s.page then return end
  local hid, shown, objs = E.hiddenSet(), {}, {}
  local only = on("flatOnlySel", false)
  local sel = next(s.objSel) and s.objSel or { [s.active or 0] = true }
  for oi, o in ipairs(s.mesh.objects) do
    if not hid[oi] and (not only or sel[oi]) then shown[oi] = true; objs[#objs+1] = o.uid end
  end
  if #objs == 0 then E.say("Nothing to draw on: the objects are hidden", true); return end
  local mesh = X.displayMesh()
  local V, err = F.camera(mesh, shown)
  if not V then E.say(err, true); return end
  return F.create({ V = V, w = V.w, h = V.h, objs = objs }, V.name)
end

-- F: a surface, unfolded
function F.drawFaces(fis)
  local s = S()
  if #fis == 0 then return end
  local G, err = F.unfold(X.displayMesh(), fis)
  if not G then E.say(err, true); return end
  local used, objs = {}, {}
  for _, fi in ipairs(fis) do used[s.mesh.faces[fi].o] = true end
  for oi in pairs(used) do objs[#objs+1] = s.mesh.objects[oi].uid end
  return F.create({ faces = fis, w = G.B.w, h = G.B.h, objs = objs }, "Surface")
end

-- the faces that go with face fi: the selected ones when it is one of them,
-- else its flat surface; the clicked face leads
function F.surface(fi)
  local s = S()
  local set = fi and not s.sel.faces[fi] and X.flatPatch(fi) or s.sel.faces
  local out = {}
  if fi then out[1] = fi end
  local rest = {}
  for gi in pairs(set) do if gi ~= fi and s.mesh.faces[gi] and s.mesh.faces[gi].uv then rest[#rest+1] = gi end end
  if fi then table.sort(rest)
  else
    table.sort(rest, function(a, b)
      local x, y = abs(X.uvArea(s.mesh.faces[a])), abs(X.uvArea(s.mesh.faces[b]))
      if x == y then return a < b end
      return x > y
    end)
  end
  for _, gi in ipairs(rest) do out[#out+1] = gi end
  return out
end

function F.drawSurface()
  local s = S()
  if not E.needModel() or s.page then return end
  if s.mode == "edit" then
    local sel = X.selectedFaces and X.selectedFaces() or s.sel.faces
    local keep = s.sel.faces
    s.sel.faces = sel
    local fis = F.surface(nil)
    s.sel.faces = keep
    if #fis == 0 then E.say("Select the faces to draw on first"); return end
    return F.drawFaces(fis)
  end
  local h = s.mode == "paint" and s.hover
  if h and h.face then return F.drawFaces(F.surface(h.face)) end
  if s.mode ~= "paint" then E.setMode("paint") end
  E.setTool("flatface")
  E.say("Click the surface you want to draw on")
end

-------------------------------------------------------------------------------
-- putting it on the model
-------------------------------------------------------------------------------
function F.apply(link, auto)
  local s = S()
  local model = F.modelOf(link)
  if not model then E.say("The model of this drawing is not open", true); return false end
  -- read it while its own frame is the current one
  local state, why = F.read(link)
  if not state then E.say(why, true); return false end
  link.dirty = false
  F.making = true
  local ok, err = pcall(function()
    if app.sprite ~= model then app.sprite = model end
    F.leave()
    if s.sprite ~= model then E.attachSprite(model, true) end
    if link.frame > #model.frames then error("The frame this was drawn for is gone from the model", 0) end
    if app.frame.frameNumber ~= link.frame then app.frame = model.frames[link.frame] end
    s.texDirty = true
  end)
  F.making = false
  if not ok then error(err, 0) end
  local shape = F.shape(link)
  if shape == "gone" then
    link.skip = link.state
    E.say("An object of this drawing is gone from the model. The drawing stays open in its tab", true); return false
  end
  if shape ~= link.shapeId and (link.faces or auto) then
    link.skip = link.state
    E.say(link.faces and "This surface changed since. Draw it again; the drawing stays open to copy from"
      or "The model's shape changed since you started this drawing. Its button \"Put It on the Model\" puts it on anyway", true)
    return false
  end
  E.refreshTexture()
  local want, missed = F.evaluate(link)
  local faces, tw = s.mesh.faces, s.tex.w
  -- texels written before belong to that state of the model's layout
  if link.wroteRev ~= s.rev or link.wroteW ~= tw then link.wrote = {} end
  link.wroteRev, link.wroteW = s.rev, tw
  E.beginStroke()
  s.stroke.raw = true   -- exactly the drawn colors, whatever the current tool does
  -- the preview showed all of it: pixels selected on the texture before do not
  -- cut the drawing
  local changed, n, locked, skipped = {}, 0, {}, 0
  local wasFree = s.pxFree
  s.pxFree = true
  local wrote, werr = pcall(function()
  local free = {}
  local function open(fi)
    local o = faces[fi].o
    if free[o] == nil then
      local ok, l = pcall(X.faceLayer, fi)
      free[o] = ok and not X.layerClosed(l)
      if not free[o] then locked[#locked+1] = s.mesh.objects[o].name end
    end
    return free[o]
  end
  -- what was drawn, applied and then taken back in the drawing
  for key, w in pairs(link.wrote) do
    if not want[key] and open(w[4]) then
      if X.getTexel(w[1], w[2], w[4]) == w[3] and w.orig ~= w[3] then X.putTexel(w[1], w[2], w.orig, w[4], changed); n = n + 1 end
      link.wrote[key] = nil
    end
  end
  for key, w in pairs(want) do
    if not open(w[4]) then -- (named below)
    elseif not X.canTexel(w[4], w[1], w[2]) then skipped = skipped + 1
    else
      local old, before = X.getTexel(w[1], w[2], w[4]), link.wrote[key]
      if old >> 24 == 0 then old = 0 end
      if old ~= w[3] then X.putTexel(w[1], w[2], w[3], w[4], changed); n = n + 1 end
      w.orig = before and before[3] == old and before.orig or old
      link.wrote[key] = w
    end
  end
  end)
  s.pxFree = wasFree
  E.endStroke("Put Drawing on the Model")
  if not wrote then error(werr, 0) end
  if #locked == 0 then link.applied, link.skip = link.state, nil else link.skip = link.state end
  E.sceneChanged()
  local text
  if #locked > 0 then text = "Locked, not painted: " .. table.concat(locked, ", ") .. ". Unlock the layer and put it on again"
  elseif n > 0 then
    text = "Your drawing is on the model (" .. n .. " px). " .. X.K.undo .. " takes it off, its tab stays open"
    if missed > 0 then text = text .. ". " .. missed .. " px were beside the model" end
  elseif skipped > 0 then text = "Nothing changed"
  elseif next(want) then text = "The model already looks like your drawing"
  elseif missed > 0 then text = "Nothing changed: what you drew is beside the model"
  else text = "Nothing was drawn, the model stays as it is" end
  if skipped > 0 then text = text .. ". Only the selected faces took paint: Brush > Paint only selected faces is on" end
  E.say(text, #locked > 0)
  return n > 0
end

-- back to the model; the drawing stays in its tab
function F.cancel(link)
  link = link or S().flatLink
  local model = F.modelOf(link)
  F.read(link)
  link.skip = link.state
  local untouched = link.state == link.applied
  local spr = link.spr
  if model then app.sprite = model end
  if untouched and #spr.layers == 2 then
    -- nothing in it
    F.links[link.id] = nil
    spr:close()
    if model and app.sprite ~= model then app.sprite = model end
    E.say("Back to the model")
  else E.say("The model is unchanged. The drawing stays open in its tab") end
end

function F.closeFinished()
  local n = 0
  local at = app.sprite
  for id, link in pairs(F.links) do
    if alive(link.spr) and link.spr ~= at and F.read(link) and link.state == link.applied then
      F.links[id] = nil
      F.making = true
      pcall(function() link.spr:close() end)
      F.making = false
      n = n + 1
    end
  end
  if alive(at) and app.sprite ~= at then app.sprite = at end
  E.say(n == 0 and "No finished drawings are open" or n .. (n == 1 and " drawing" or " drawings") .. " closed")
end

-- coming back to the model's tab with new drawings: they land by themselves
function F.collect()
  local s = S()
  if not s or not s.sprite or app.sprite ~= s.sprite or s.page then return end
  for id, link in pairs(F.links) do
    if F.modelOf(link) == s.sprite and (alive(link.spr) or link.state) then
      if on("flatAuto", true) and F.pending(link) then F.apply(link, true) end
      if not alive(link.spr) then F.links[id] = nil end
    end
  end
end

-------------------------------------------------------------------------------
-- the panel while a drawing is the open tab: the model beside the canvas
-------------------------------------------------------------------------------
-- called for every tab the panel turns to; true = the panel stays on its model
function X.holdSprite(spr)
  if F.making then return true end
  local s = S()
  local link = spr and F.linkOf(spr)
  local model = link and F.modelOf(link)
  if not model then
    if s.page == F.page then F.leave() end
    return false
  end
  if s.sprite ~= model then
    F.leave()
    E.attachSprite(model, true)
    if link.cam then
      for k, v in pairs(link.cam) do s.cam[k] = k == "target" and { table.unpack(v) } or v end
    end
  end
  F.enter(link)
  return true
end

function F.enter(link)
  local s = S()
  if s.flatLink == link and s.page == F.page then return end
  F.leave()
  s.page, s.flatLink = F.page, link
  s.menu, s.find, s.help, s.loopCut, s.drag = nil, nil, nil, nil, nil
  link.dirty = true
  F.listenTo = link.spr
  F.listener = link.spr.events:on("change", E.safe(function()
    link.dirty = true
    E.requestPaint()
  end))
  s.texDirty, s.sceneDirty = true, true
  E.applyBounds()
  E.requestPaint()
end

function F.leave()
  if F.listener then
    pcall(function() F.listenTo.events:off(F.listener) end)
    F.listener, F.listenTo = nil, nil
  end
  local s = S()
  if not s or s.page ~= F.page then return end
  s.page, s.flatLink, s.drag, s.hover = nil, nil, nil, nil
  s.texDirty, s.sceneDirty = true, true
  E.applyBounds()
end

X.on("site", function()
  local s = S()
  if F.making then return end
  if s.page == F.page and app.sprite == s.sprite then F.leave(); E.sceneChanged() end
  if next(F.links) and app.sprite == s.sprite then X.defer(F.collect) end
end)
X.on("attach", function()
  if not F.making and next(F.links) and app.sprite == S().sprite then X.defer(F.collect) end
end)

-- the texture of the model on the drawing's frame, whatever tab is open
local frameNow = X.frameNow
function X.frameNow()
  local s = S()
  if s and s.page == F.page and s.flatLink then
    local n = #s.sprite.frames
    return s.sprite.frames[max(1, min(n, s.flatLink.frame))]
  end
  return frameNow()
end

-- (undoing a new frame in the drawing: see X.fixFrame in panel.lua)
local fixFrame = X.fixFrame
function X.fixFrame()
  local s = S()
  local spr, fr = app.sprite, app.frame
  if s.page == F.page and spr and spr == s.flatLink.spr and fr and (fr.frameNumber < 1 or fr.frameNumber > #spr.frames) then
    app.frame = spr.frames[#spr.frames]
  end
  return fixFrame()
end

-- beside the canvas, or only the bar with the buttons
function X.boundsNow(split)
  local s = S()
  if not s or s.page ~= F.page then return split end
  if on("flatSmall", false) then return 0.5, E.HEADER_H + 6 end
  return split > 0 and split or 0.58
end

-- the canvas side of the window shows the picture, as big as it fits
function F.showCanvas(link)
  if not app.isUIAvailable then return end
  X.defer(function()
    if app.sprite ~= link.spr then return end
    local b = S().dlg.bounds
    local W, H = app.window.width, app.window.height
    local room = max(60, b.x - 30)
    local z = max(1, min(32, floor(min(room / link.w, (b.height > 100 and b.height or H - 180) / link.h))))
    pcall(function()
      app.command.Zoom { action = "set", percentage = z * 100, focus = "center" }
      app.command.ScrollCenter()
      app.command.Scroll { direction = "right", units = "zoomed-pixel", quantity = max(0, floor((W / 2 - 22 - room / 2) / z)) }
    end)
  end)
end

-- the drawing over the texture the 3D view shows (nothing is written)
function F.preview(link)
  local s = S()
  if s.texDirty or not s.tex then
    E.refreshTexture()
    link.shown = nil
  end
  if link.dirty or not link.want then
    local state, why = F.read(link)
    link.dirty = false
    link.problem = why
    if state and F.shape(link) == link.shapeId then link.want, link.missed = F.evaluate(link)
    else
      if state then link.problem = "The model's shape changed since you started" end
      link.want = {}
    end
    if link.shown then E.refreshTexture() end
    link.shown = nil
  end
  if link.shown then return end
  link.shown = true
  s.sceneDirty = true
  local faces, tw = s.mesh.faces, s.tex.w
  s.texTouched = s.texTouched or {}
  local function put(w, v)
    local tex = X.texOf(faces[w[4]].o)
    tex.pix[w[2] * tw + w[1] + 1] = v
    s.texTouched[w[2]] = true
  end
  if link.wroteRev == s.rev and link.wroteW == tw then
    for key, w in pairs(link.wrote) do
      if not link.want[key] and X.texOf(faces[w[4]].o).pix[w[2] * tw + w[1] + 1] == w[3] then put(w, w.orig) end
    end
  end
  for _, w in pairs(link.want) do if X.canPaint(w[4]) then put(w, w[3]) end end
end

local function again()   -- an option changed: look at the drawing anew
  local link = S().flatLink
  if link then link.want = nil; S().texDirty = true; E.requestPaint() end
end

F.page = { hint = "Drag turns the model, wheel zooms | Enter puts the drawing on the model" }

function F.page.paint(gc)
  local s, T = S(), E.T
  local link = s.flatLink
  local HH, TW, SH = E.HEADER_H, E.TOOL_W, E.STATUS_H
  local small = on("flatSmall", false)
  local vx, vy, vw, vh = E.viewport()
  if not small then
    local mode = s.mode
    s.mode = "paint"
    local ok, err = pcall(function()
      F.preview(link)
      E.updateDisplay()
    end)
    s.mode = mode
    if ok then gc:drawImage(s.display, vx, vy)
    else
      gc.color = T.editorFace
      gc:fillRect(Rectangle(vx, vy, vw, vh))
      link.problem = tostring(err)
    end
    E.drawGizmo(gc)
    -- what this is, and what is wrong with it
    local text = link.problem or (link.faces and "Surface: " or link.title .. ": ") .. "what you draw shows here at once"
    if not link.problem and (link.missed or 0) > 0 then text = link.missed .. " px are beside the model and will be left out" end
    text = X.fit(gc, text, vw - 90)
    gc.color = Color { r = 0, g = 0, b = 0, a = 130 }
    gc:fillRect(Rectangle(vx + 6, vy + 4, E.textW(gc, text) + 10, E.textH(gc) + 6))
    gc.color = link.problem and Color { r = 255, g = 170, b = 90 } or Color { r = 235, g = 235, b = 235 }
    gc:fillText(text, vx + 11, vy + 7)
    -- options down the left side
    gc.color = T.workspace
    gc:fillRect(Rectangle(0, HH, TW, s.ch - HH - SH))
    E.button(gc, 1, HH + 2, TW - 2, 22, { icon = "mirror", style = "tool", active = s.mirror, tip = { "Mirror X", nil, "The drawing also goes on the other half of the model." },
      action = function() s.mirror = not s.mirror; again() end })
    if not link.faces then
      E.button(gc, 1, HH + 24, TW - 2, 22, { icon = "flatthrough", style = "tool", active = on("flatThrough", false),
        tip = { "Paint Through", nil, "The drawing also goes on the back and on everything behind it." },
        action = function() prefs.flatThrough = not on("flatThrough", false); again() end })
    end
  end
  gc.color = T.menuFace
  gc:fillRect(Rectangle(0, 0, s.cw, HH))
  local bh = HH - 4
  local x = 2
  local a, b = "Put It on the Model", "Back Without Changes"
  local tw = E.textW
  if tw(gc, a) + tw(gc, b) + 24 + 54 > s.cw then a, b = "Put It On", "Back" end
  x = E.button(gc, x, 2, tw(gc, a) + 12, bh, { label = a, active = true, action = function() F.apply(link) end,
    tip = { "Put It on the Model", "Enter", "Everything you drew lands on the texture, as one undo step. Going back to the model's tab does the same." } }) + 3
  E.button(gc, x, 2, tw(gc, b) + 12, bh, { label = b, action = function() F.cancel(link) end,
    tip = { "Back Without Changes", nil, "The model stays as it is. A drawing with something in it stays open in its tab." } })
  local rx = s.cw - 22
  E.button(gc, rx, 2, 20, bh, { icon = "close", tip = { "Close panel", nil, "The drawing stays linked to its model; open the panel again any time." }, action = function() X.Panel.close() end })
  E.button(gc, rx - 24, 2, 22, bh, { label = "3D", style = "set", active = not small, tip = { "3D View", nil, "Off = only this bar, more room for the canvas." },
    action = function() prefs.flatSmall = not on("flatSmall", false); s.texDirty = true; link.want = nil; E.applyBounds() end })
  if not small then E.drawStatus(gc); E.drawTooltip(gc) end
end

function F.page.down(ev)
  local s = S()
  local h = E.hitAt(ev.x, ev.y)
  if h and ev.button == MouseButton.LEFT then
    if h.id == "gizmo" then s.drag = { kind = "gizmo", x = ev.x, y = ev.y, sx = ev.x, sy = ev.y, action = h.action }
    else h.action(); E.requestPaint() end
    return
  end
  if E.inViewport(ev.x, ev.y) then
    s.drag = { kind = ev.shiftKey and "pan" or (ev.ctrlKey or ev.metaKey) and "zoom" or "orbit", x = ev.x, y = ev.y, lx = s.mouse.lx, ly = s.mouse.ly }
  end
end

function F.page.move(ev)
  local s = S()
  local d = s.drag
  if not d then
    local h = E.hitAt(ev.x, ev.y)
    local tip = h and h.tip or nil
    if tip ~= s.tipFor then
      -- (tips are new tables on every paint: the same title is the same tip)
      if not (tip and s.tipFor and tip[1] == s.tipFor[1]) then
        s.tipShow = false
        if s.tipTimer then pcall(function() s.tipTimer:stop(); if tip then s.tipTimer:start() end end) end
      end
      s.tipFor = tip
    end
    s.hoverTip = tip
    E.requestPaint()
    return
  end
  if d.kind == "gizmo" and abs(ev.x - d.sx) + abs(ev.y - d.sy) > 3 then d.kind = "orbit" end
  if d.kind ~= "gizmo" then E.lowresOn() end
  if d.kind == "orbit" then X.orbit(-(ev.x - d.x) * 0.01, (ev.y - d.y) * 0.01)
  elseif d.kind == "pan" then X.pan(ev.x - d.x, ev.y - d.y)
  elseif d.kind == "zoom" then X.zoom(1.01 ^ (ev.y - d.y), d.lx, d.ly) end
  d.x, d.y = ev.x, ev.y
end

function F.page.up()
  local s = S()
  local d = s.drag
  s.drag = nil
  if d and d.kind == "gizmo" then d.action() end
  if s.lowres then s.lowres = false; s.sceneDirty = true end
  E.requestPaint()
end

function F.page.wheel(ev)
  local s, dy = S(), ev.deltaY or 0
  E.lowresOn()
  if prefs.trackpad and not (ev.ctrlKey or ev.metaKey) and ev.precise ~= false then
    local dx = ev.deltaX or 0
    if ev.shiftKey then X.pan(-dx * 4, -dy * 4) else X.orbit(-dx * 0.03, -dy * 0.03) end
  elseif dy ~= 0 then X.zoom(dy > 0 and 1.12 or 1 / 1.12, s.mouse.lx, s.mouse.ly) end
  E.lowresOffLater()
end

function F.page.key(k, shift, ctrl)
  local s = S()
  if k == "enter" or k == "numpadenter" then F.apply(s.flatLink)
  elseif ctrl and k == "z" then if shift then app.command.Redo() else app.command.Undo() end
  elseif ctrl and k == "y" then app.command.Redo()
  elseif k == "home" then E.frameModel(); E.sceneChanged()
  elseif k == "num1" then E.setView(ctrl and 180 or 0, 0)
  elseif k == "num3" then E.setView(ctrl and -90 or 90, 0)
  elseif k == "num7" then E.setView(0, ctrl and -89.9 or 89.9)
  elseif k == "num5" then X.togglePersp()
  elseif k:match("^num[24689]$") then X.viewKey(k)
  elseif k ~= "escape" then return false end
  return true
end

-- the model is not open
local drawEmpty = X.drawEmpty
function X.drawEmpty(gc)
  local link = F.linkOf(app.sprite)
  if not link or F.modelOf(link) then return drawEmpty(gc) end
  local rows = {}
  if (link.file or "") ~= "" and app.fs.isFile(link.file) then
    rows[1] = { "Open the Model", app.fs.fileName(link.file), function()
      local spr = app.sprite
      app.open(link.file)
      if alive(spr) then app.sprite = spr end
    end }
  end
  rows[#rows+1] = { "Close This Panel", "or open the model's file and come back to this tab", function() X.Panel.close() end }
  X.drawChoices(gc, "This drawing belongs to a model that is not open", rows)
end

-------------------------------------------------------------------------------
-- pictures as stickers
-------------------------------------------------------------------------------
-- s.decal = { w, h, pix, name, scale (2 = twice, -2 = half), rot, flip }
local function visiblePart(spr)
  local img = Image(spr.width, spr.height, ColorMode.RGB)
  img:drawSprite(spr, app.sprite == spr and app.frame.frameNumber or 1)
  local sel = spr.selection
  if sel and not sel.isEmpty then
    local b = sel.bounds
    for it in img:pixels() do if not (b:contains(Point(it.x, it.y)) and sel:contains(it.x, it.y)) then it(0) end end
  end
  return img
end

F.CLICK_MSG = "Click on the model to put the picture there"
function F.setPicture(img, name)
  local s = S()
  if img.colorMode ~= ColorMode.RGB then
    local spr = app.sprite
    local rgb = Image(img.width, img.height, ColorMode.RGB)
    rgb:drawImage(img)
    img, app.sprite = rgb, spr
  end
  local w, h = img.width, img.height
  if w > 4096 or h > 4096 then E.say("This picture is too big (up to 4096 px)", true); return end
  local pix = X.readPixels(img)
  local x0, y0, x1, y1 = w, h, -1, -1
  for y = 0, h - 1 do
    for x = 0, w - 1 do
      if pix[y * w + x + 1] >> 24 > 0 then x0, y0, x1, y1 = min(x0, x), min(y0, y), max(x1, x), max(y1, y) end
    end
  end
  if x1 < 0 then E.say("There is nothing in this picture", true); return end
  local out, dw, dh = {}, x1 - x0 + 1, y1 - y0 + 1
  for y = y0, y1 do table.move(pix, y * w + x0 + 1, y * w + x1 + 1, #out + 1, out) end
  -- one picture pixel = one texel, unless it is far bigger than the model
  local ext = 16
  local mn, mx = M.bounds(s.mesh, s.active and E.activeVerts() or nil)
  if mn then for c = 1, 3 do ext = max(ext, mx[c] - mn[c]) end end
  local scale = 1
  if max(dw, dh) > 2 * ext then scale = -ceil(max(dw, dh) / ext) end
  s.decal = { w = dw, h = dh, pix = out, name = name, scale = scale, rot = 0, flip = false }
  if s.mode ~= "paint" then E.setMode("paint") end
  E.setTool("picture")
  E.say(F.CLICK_MSG)
  E.requestPaint()
end

function F.pickFile()
  local d = Dialog { title = "Put a Picture on the Model" }
  d:file { id = "file", label = "Picture", open = true, filetypes = { "png", "aseprite", "ase", "gif", "jpg", "jpeg", "bmp", "webp", "tga", "pcx", "qoi" } }
  d:button { id = "ok", text = "OK", focus = true }
  d:button { id = "cancel", text = "Cancel" }
  d:show(); X.keysLost()
  if d.data.ok and (d.data.file or "") ~= "" then F.loadFile(d.data.file) end
end

function F.loadFile(path)
  local model = app.sprite
  F.making, X.loading = true, true   -- (it is opened for a moment: palettes, layers and all)
  local img
  local ok = pcall(function()
    local spr = Sprite { fromFile = path }
    img = Image(spr.width, spr.height, ColorMode.RGB)
    img:drawSprite(spr, 1)
    spr:close()
  end)
  if alive(model) and app.sprite ~= model then app.sprite = model end
  F.making, X.loading = false, nil
  if not S() then return end
  if not ok or not img then E.say("This picture could not be opened: " .. app.fs.fileName(path), true); return end
  F.setPicture(img, app.fs.fileName(path))
end

function F.pictureItems()
  local s = S()
  local items = { { text = "Picture from a File...", action = F.pickFile } }
  -- (the clipboard is looked at only on a click: Aseprite asks for permission)
  items[#items+1] = { text = "What You Copied", tip = "The last thing copied with " .. (X.MAC and "Cmd" or "Ctrl") .. "+C in any sprite",
    action = function()
      local ok, img = pcall(function() return app.clipboard.hasImage and app.clipboard.image end)
      if not ok or not img then E.say("No picture to paste: copy one first, and allow the clipboard when Aseprite asks", true); return end
      F.setPicture(Image(img), "Copied")
    end }
  if s.sprite and app.sprite == s.sprite and not s.sprite.selection.isEmpty then
    items[#items+1] = { text = "The Selected Part of the Texture", action = function() F.setPicture(visiblePart(s.sprite), "Selection") end }
  end
  local br
  pcall(function() br = app.brush.type == BrushType.IMAGE and app.brush.image end)
  if br then items[#items+1] = { text = "Aseprite's Brush", action = function() F.setPicture(Image(br), "Brush") end } end
  local first = true
  for _, spr in ipairs(app.sprites) do
    if spr ~= s.sprite and not F.linkOf(spr) then
      if first then items[#items+1] = "-"; first = false end
      local name = app.fs.fileName(spr.filename)
      if name == "" then name = "Sprite" end
      local part = not spr.selection.isEmpty
      items[#items+1] = { text = "Open: " .. name .. (part and " (selected part)" or ""), action = function() F.setPicture(visiblePart(spr), name) end }
    end
  end
  return items
end

function F.decalSize(d)
  local w, h = d.w, d.h
  if d.rot % 2 == 1 then w, h = h, w end
  if d.scale > 0 then return w * d.scale, h * d.scale end
  return max(1, w // -d.scale), max(1, h // -d.scale)
end

-- color of the turned and scaled picture at (i, j)
function F.decalAt(d, i, j)
  if d.scale > 0 then i, j = i // d.scale, j // d.scale
  else local n = -d.scale; i, j = i * n + n // 2, j * n + n // 2 end
  local w, h = d.w, d.h
  if d.flip then i = (d.rot % 2 == 1 and h or w) - 1 - i end
  local r = d.rot
  if r == 1 then i, j = j, h - 1 - i
  elseif r == 2 then i, j = w - 1 - i, h - 1 - j
  elseif r == 3 then i, j = w - 1 - j, i end
  if i < 0 or j < 0 or i >= w or j >= h then return 0 end
  return d.pix[j * w + i + 1]
end

-- The texels a click would paint: { {x, y, value, face}, ... }. As a sticker it
-- lies on the texel grid of the surface and bends over the edges; "from the
-- view" it is projected like a slide.
function F.decalTexels(hit)
  local s = S()
  local d = s.decal
  local key = table.concat({ hit.face, hit.tx, hit.ty, d.scale, d.rot, tostring(d.flip), tostring(on("decalView", false)), tostring(s.mirror),
    s.rev or 0, X.viewId(), tostring(s.cam.ortho), s.B.w, X.curFrame() }, " ")
  if d.key == key and d.mesh == s.mesh then return d.list end
  local mesh = X.displayMesh()
  local f = mesh.faces[hit.face]
  local fr = M.faceFrame(mesh, f)
  local list = {}
  local sw, sh = F.decalSize(d)
  local i0, j0 = sw // 2, sh // 2
  if fr then
    local c = M.frameToWorld(fr, hit.tx + 0.5, hit.ty + 0.5)
    local px, py = R.project(s.V, c)
    local function dir(u, v)
      local x, y = R.project(s.V, M.frameToWorld(fr, hit.tx + 0.5 + u, hit.ty + 0.5 + v))
      if not x or not px then return 0, 0, 1 end
      return x - px, y - py, math.sqrt((x - px) ^ 2 + (y - py) ^ 2)
    end
    local ux, uy, ul = dir(0.1, 0)
    local vx, vy, vl = dir(0, 0.1)
    if not on("decalView", false) then
      -- upright and not mirrored, as seen from here
      local swap = abs(ux) / max(ul, 1e-9) < abs(vx) / max(vl, 1e-9) - 1e-6
      local a, b
      if swap then a, b = vx < 0 and -1 or 1, uy < 0 and -1 or 1
      else a, b = ux < 0 and -1 or 1, vy < 0 and -1 or 1 end
      local pts = {}
      for j = 0, sh - 1 do
        for i = 0, sw - 1 do
          local v = F.decalAt(d, i, j)
          if v >> 24 > 0 then
            local x, y = (i - i0) * a, (j - j0) * b
            if swap then x, y = y, x end
            pts[#pts+1] = { hit.tx + x, hit.ty + y, v }
          end
        end
      end
      list = X.spreadTexels(hit.face, pts)
    else
      local vk = X.viewId() .. (s.rev or 0) .. tostring(s.cam.ortho) .. s.B.w .. "x" .. s.B.h .. X.curFrame()
      if not F.viewMap or F.viewMap.key ~= vk or F.viewMap.mesh ~= s.mesh then
        local shown, hid = {}, E.hiddenSet()
        for oi in ipairs(mesh.objects) do if not hid[oi] then shown[oi] = true end end
        local G = F.viewFaces(s.V, mesh, shown)
        G.B = s.B
        F.viewMap = { key = vk, mesh = s.mesh, map = F.map(G, { graze = on("flatGraze", true) }) }
      end
      local map = F.viewMap.map
      -- a picture pixel is as big as a texel here, seen straight on
      local unit = V3.len(V3.sub(M.frameToWorld(fr, 1, 0), M.frameToWorld(fr, 0, 0)))
      local _, _, z = R.toView(s.V, c)
      unit = unit / R.unitsPerPixel(s.V, z)
      local ox, oy = px - (i0 + 0.5) * unit, py - (j0 + 0.5) * unit
      for i = 1, map.n do
        local x, y = floor((map.sx[i] - ox) / unit + 1e-6), floor((map.sy[i] - oy) / unit + 1e-6)
        if x >= 0 and y >= 0 and x < sw and y < sh then
          local v = F.decalAt(d, x, y)
          if v >> 24 > 0 then list[#list+1] = { map.x[i], map.y[i], v, map.fi[i] } end
        end
      end
    end
  end
  if s.mirror then
    local want, tw = {}, s.tex.w
    for _, w in ipairs(list) do want[s.mesh.faces[w[4]].o * 2^32 // 1 | w[2] * tw + w[1]] = w end
    F.addMirror(list, want)
    list = {}
    for _, w in pairs(want) do list[#list+1] = w end
  end
  d.key, d.mesh, d.list, d.over = key, s.mesh, list, nil
  return list
end

-- a see-through picture pixel over what is painted there
local function over(v, under)
  local a, ua = v >> 24, under >> 24
  if a == 255 or ua == 0 then return v end
  local ra = a + ua * (255 - a) // 255
  local function ch(sh)
    local c, u = v >> sh & 255, under >> sh & 255
    return floor((c * a + u * ua * (255 - a) / 255) / ra + 0.5)
  end
  return ra << 24 | ch(16) << 16 | ch(8) << 8 | ch(0)
end

function F.placePicture(hit)
  E.beginStroke()
  local changed = {}
  for _, w in ipairs(F.decalTexels(hit)) do
    X.putTexel(w[1], w[2], over(w[3], X.getTexel(w[1], w[2], w[4])), w[4], changed)
  end
  E.endStroke("Put Picture on the Model")
end

function F.scaleBy(d, dir)
  local n = d.scale + dir
  if n == 0 or n == -1 then n = dir > 0 and 1 or -2 end
  d.scale = max(-64, min(16, n))
  E.requestPaint()
end

local function decalOn() local s = S(); return s and s.mode == "paint" and s.paintTool == "picture" and s.decal and not s.page end

function F.openPictures()
  local s = S()
  E.openMenu("picture", s.mouse and s.mouse.x or 60, s.mouse and s.mouse.y or 60)
  s.menu.float = true
end

-- [ ] and Ctrl+wheel size the picture instead of the brush
local setBrushSize = X.setBrushSize
function X.setBrushSize(n)
  if not decalOn() then return setBrushSize(n) end
  F.scaleBy(S().decal, n < S().brush and -1 or 1)
end
local function sizeText(d) return d.scale > 0 and tostring(d.scale) or "1/" .. -d.scale end
function X.sizeNow() return decalOn() and sizeText(S().decal) or S().brush end

X.addTool("paint", { id = "picture", icon = {
    "###########", "#.........#", "#.......#.#", "#..#......#", "#.###.....#", "#####.#...#", "#########.#", "###########" },
  tip = { "Picture", "T", "Puts a picture on the model like a sticker: a file, what you copied, or another open sprite. Good for eyes, faces and logos." },
  hint = "Click puts the picture there | [ ] size | R rotate | X flip | V from the view | Esc done",
  use = function() if S().decal then E.setTool("picture") else F.openPictures() end end,
  down = function(_, lx, ly)
    local s = S()
    if not s.decal then F.openPictures(); return end
    local h = E.pickAt(lx, ly)
    if h and h.tx then
      if not X.canPaint(h.face) then X.maskNote(h) end
      F.placePicture(h)
    end
  end }, "pick")

X.addTool("paint", { id = "flatface", icon = {
    "########...", "#......#...", "#......#.##", "#......#.##", "#......###.", "#.....###..", "#....####..", "#....##.#..", "########..." },
  tip = { "Draw a Surface Flat", "Shift+D", "Click a surface: it opens as a flat picture where every Aseprite tool works, and what you draw lands on the model. Faces selected in Edit Mode open together." },
  hint = "Click a surface to draw on it in 2D | Esc back to the pencil",
  down = function(_, lx, ly)
    local h = E.pickAt(lx, ly)
    if h then S().paintTool = "draw"; F.drawFaces(F.surface(h.face)) end
  end }, "spray")
E.ICONS.flatthrough = { "####.....", "#..#.....", "#..#.#...", "#..#.##..", "#########", "#..#.##..", "#..#.#...", "#..#.....", "####....." }

-- the picture on the model before the click
X.onOverlay(function(gc, vx, vy)
  if not decalOn() then return end
  local s, T = S(), E.T
  local d, h = s.decal, s.hover
  if h and h.tx and s.mesh.faces[h.face] and s.B and not s.menu and not s.drag
    then
    local list = F.decalTexels(h)
    local B, tw = s.B, s.tex.w
    if not d.over or d.overB ~= B then
      local sets = {}
      local x0, y0, x1, y1 = B.w, B.h, -1, -1
      for _, w in ipairs(list) do
        local fb = X.canPaint(w[4]) and B.fbox[w[4]]
        if fb then
          if not sets[w[4]] then
            sets[w[4]] = {}
            x0, y0, x1, y1 = min(x0, fb[1]), min(y0, fb[2]), max(x1, fb[3]), max(y1, fb[4])
          end
          sets[w[4]][w[2] * tw + w[1]] = w[3]
        end
      end
      d.over, d.overB = {}, B
      if x1 >= x0 then
        local pix, n = {}, 0
        for y = y0, y1 do
          local row = y * B.w + 1
          for x = row + x0, row + x1 do
            local set = sets[B.face[x]]
            n = n + 1
            pix[n] = set and set[B.texel[x]] or 0
          end
        end
        d.over = { img = toImage(pix, x1 - x0 + 1, y1 - y0 + 1), x = x0, y = y0 }
      end
    end
    local o = d.over
    if o.img then
      local w, hh, ps = o.img.width, o.img.height, s.ps
      gc:drawImage(o.img, Rectangle(0, 0, w, hh), Rectangle(vx + o.x * ps, vy + o.y * ps, w * ps, hh * ps))
    end
  end
  -- its settings (a small panel has the keys only)
  local _, _, vw, vh = E.viewport()
  if vh < 190 or vw < 260 then return end
  local tw = E.textW
  local bw = 128
  local x, y = vx + 6, vy + 6
  gc.color = T.border
  gc:fillRect(Rectangle(x - 1, y - 1, bw + 2, 86))
  gc.color = T.face
  gc:fillRect(Rectangle(x, y, bw, 84))
  E.hit(x, y, bw, 84, function() end)
  gc.color = T.text
  local w, hh = F.decalSize(d)
  gc:fillText(X.fit(gc, d.name, bw - 10), x + 5, y + 4)
  gc.color = T.key
  gc:fillText(w .. " x " .. hh .. " px", x + 5, y + 16)
  E.button(gc, x + bw - 58, y + 14, 16, 14, { label = "-", tip = { "Smaller", "[" }, action = function() F.scaleBy(d, -1) end })
  gc.color = T.text
  local st = sizeText(d)
  gc:fillText(st, x + bw - 42 + (22 - tw(gc, st)) // 2, y + 16)
  E.button(gc, x + bw - 20, y + 14, 16, 14, { label = "+", tip = { "Bigger", "]" }, action = function() F.scaleBy(d, 1) end })
  local half = (bw - 11) // 2
  E.button(gc, x + 4, y + 31, half, 15, { label = "Rotate", tip = { "Rotate 90", "R" }, action = function() F.turn(d) end })
  E.button(gc, x + 7 + half, y + 31, half, 15, { label = "Flip", style = "btn", active = d.flip, tip = { "Flip", "X" }, action = function() d.flip = not d.flip end })
  E.button(gc, x + 4, y + 49, bw - 8, 15, { label = "Straight From the View", active = on("decalView", false),
    tip = { "Straight From the View", "V", "On = projected like a slide, good over many small faces. Off = a sticker that lies on the surface and bends over its edges." },
    action = function() prefs.decalView = not on("decalView", false) end })
  E.button(gc, x + 4, y + 66, half, 15, { label = "Other...", tip = { "Other picture", "T" }, action = F.openPictures })
  E.button(gc, x + 7 + half, y + 66, half, 15, { label = "Done", tip = { "Done", "Esc" }, action = function() s.paintTool = "draw" end })
end)

function F.turn(d)
  d.rot = (d.rot + (d.flip and 3 or 1)) % 4
  E.requestPaint()
end

-------------------------------------------------------------------------------
-- commands
-------------------------------------------------------------------------------
X.onKey(function(k, shift, ctrl, alt)
  local s = S()
  if s.mode == "uvedit" or ctrl or alt or s.page then return false end
  if shift then
    if k == "d" and s.mode == "paint" then F.drawSurface(); return true end
    return false
  end
  if s.mode == "paint" and s.paintTool == "flatface" and k == "escape" then s.paintTool = "draw"; return true end
  if decalOn() then
    local d = s.decal
    if k == "r" then F.turn(d); return true
    elseif k == "x" then d.flip = not d.flip; return true
    elseif k == "v" then prefs.decalView = not on("decalView", false); return true
    elseif k == "escape" then
      s.paintTool = "draw"
      if s.msg == F.CLICK_MSG then s.msg = nil end
      return true
    end
  end
  if k == "d" then F.drawView(); return true end
  if s.mode == "paint" then
    if k == "t" then F.openPictures(); return true end
  end
  return false
end)

local VIEW = { text = "Draw This View in 2D", key = "D", action = function() F.drawView() end }
X.menuAdd("view", { VIEW }, { before = "Perspective" })
X.menuAdd("brush", { VIEW,
  { text = "Put a Picture on the Model", sub = "picture" },
  { text = "2D Drawing Options", sub = "flatoptions" }, "-" }, { before = "Smaller Brush" })
X.menuAdd("object", { VIEW }, { before = "Rename" })
X.menuAdd("mesh", { { text = "Draw Selected Faces Flat", action = function() F.drawSurface() end } }, { before = "Separate to" })
X.menuAdd("context", function()
  local s = S()
  if s.mode ~= "paint" then return {} end
  return { VIEW, { text = "Draw This Surface Flat", key = "Shift+D", action = function() F.drawSurface() end },
    { text = "Put a Picture on the Model", sub = "picture" }, "-" }
end, { before = "Smaller Brush" })
X.menuAdd("picture", function() return F.pictureItems() end)
local function option(text, id, default, tip)
  return { text = text, tip = tip, check = function() return on(id, default) end, action = function() prefs[id] = not on(id, default) end, keep = true }
end
X.menuAdd("flatoptions", function()
  return {
    option("Draw Only Selected Objects", "flatOnlySel", false, "The other objects are left out of the picture and take no paint"),
    option("Paint Through to the Back", "flatThrough", false, "The drawing also goes on the back and on everything behind it"),
    option("Skip Surfaces Seen Edge-On", "flatGraze", true, "Surfaces you see almost from the side take no paint, so nothing smears"),
    option("Twice the Pixels in Angled Views", "flatDetail", false, "Straight views always have one pixel for each pixel of the texture"),
    option("Keep Perspective", "flatPersp", false, "Off = far and near parts have pixels of the same size"),
    option("Put It On When I Come Back", "flatAuto", true, "Going back to the model's tab puts the drawing on it. Off = only the button does"),
    "-",
    { text = "Close Finished Drawings", tip = "Closes the 2D drawings that are already on the model", action = F.closeFinished },
  }
end)

X.headButtons.paint = X.headButtons.paint or {}
table.insert(X.headButtons.paint, { label = "Draw 2D", tip = { "Draw This View in 2D", "D", "Opens what you see as a flat picture where every Aseprite tool works. What you draw lands on the model." },
  action = function() F.drawView() end })

for k, v in pairs({
  ["Draw This View"] = "What you see, as a flat picture where every Aseprite tool works. What you draw lands on the model",
  ["Draw This Surface"] = "The surface under the mouse as a flat, upright picture; what you draw lands on the model",
  ["Draw Selected Faces"] = "The selected faces folded flat in one picture; what you draw lands on the model",
  ["Put a Picture"] = "A file, a copied picture or another open sprite as a sticker: eyes, faces, logos",
  ["Picture from a File"] = "Any picture file; you then click where it goes",
  ["The Selected Part"] = "What is selected on the model's own canvas",
  ["Aseprite's Brush"] = "The custom brush that is active in Aseprite",
  ["Open: "] = "Another open sprite as a sticker on the model",
  ["2D Drawing Options"] = "What the 2D drawing shows and where it lands",
}) do X.MENU_TIPS[k] = v end
for k, v in pairs({
  ["Draw This View"] = "2d flat project projection paint canvas front side top screen selection text tools quick edit",
  ["Draw a Surface"] = "2d flat face project unfold canvas side texture paint tools text",
  ["Draw This Surface"] = "2d flat face project unfold canvas side texture paint tools text",
  ["Draw Selected Faces"] = "2d flat face project unfold canvas side texture paint tools text",
  ["Picture from a File"] = "decal sticker logo eyes face image stamp project import png",
  ["What You Copied"] = "decal sticker clipboard paste image stamp",
  ["The Selected Part"] = "decal sticker stamp copy clone",
  ["Open: "] = "decal sticker sprite image stamp",
  ["Close Finished"] = "2d drawing tabs",
  ["Paint Through"] = "back behind both sides project",
}) do X.FIND_WORDS[k] = v end
table.insert(X.HELP.paint, { "Draw 2D, then any tool", "text, selections, symmetry... drawn flat, shown on the model" })
end
