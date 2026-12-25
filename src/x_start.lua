-- Brushmesh: from nothing to something paintable.
--   * Make 3D from This Sprite: a drawing gets a thickness (flat, rounded or puffy)
--   * Ready Models: character, animal, tree, house, sword, chest, car, potion
--   * the New 3D Model gallery, the empty page, the Add menu (Shift+A)
--
-- Everything here is built as a "kit" first, away from any sprite:
--   kit = { mesh, pix, w, h, anim }: the mesh has its UVs inside a w x h
--   picture `pix` (a list of rgba numbers); anim = keys per object index.
-- A kit can be drawn as a preview, become a new sprite, or be put into the
-- model that is open.
return function(X)
local M, R, E, prefs, Panel = X.M, X.R, X.E, X.prefs, X.Panel
local floor, ceil, abs, max, min, sqrt = math.floor, math.ceil, math.abs, math.max, math.min, math.sqrt
local V3 = M.vec
local function say(...) E.say(...) end
local rgb = app.pixelColor.rgba

-------------------------------------------------------------------------------
-- packing: whole pictures (fronts, backs, unfolded parts) stand in rows, thin
-- strips fill what is left beside and below them
-------------------------------------------------------------------------------
-- blocks: { w, h } get x, y. strips: chains of { len, h } pieces that may be cut
-- between pieces; every piece gets x, y. Returns w, h of the picture.
local function layout(blocks, chains, gap, step)
  local widest, area = 1, 0
  for _, b in ipairs(blocks) do widest = max(widest, b.w); area = area + (b.w + gap) * (b.h + gap) end
  for _, c in ipairs(chains) do
    for _, p in ipairs(c) do widest = max(widest, p.len); area = area + p.len * (p.h + gap) end
  end
  table.sort(chains, function(a, b)
    if a[1].h ~= b[1].h then return a[1].h > b[1].h end
    return a.n < b.n
  end)
  local function try(W, put)
    local regions, x, y, rowH, bottom = {}, 0, 0, 0, 0
    local function close()
      if rowH > 0 and x < W then regions[#regions+1] = { x = x, y = y, w = W - x, h = rowH } end
    end
    for _, b in ipairs(blocks) do
      if x > 0 and x + b.w > W then close(); y = y + rowH + gap; x, rowH = 0, 0 end
      if put then b.x, b.y = x, y end
      x = x + b.w + gap
      rowH = max(rowH, b.h)
      bottom = max(bottom, y + b.h)
    end
    close()
    regions[#regions+1] = { x = 0, y = bottom > 0 and bottom + gap or 0, w = W, h = math.huge }
    -- strips run through a region like text
    for _, r in ipairs(regions) do r.cx, r.cy, r.rh = 0, 0, 0 end
    local function room(r, len, h, join)
      -- the open line, else a new one
      if r.rh == h and r.cx + (join and -gap or 0) + len <= r.w then return true end
      return len <= r.w and r.cy + (r.rh > 0 and r.rh + gap or 0) + h <= r.h
    end
    for _, c in ipairs(chains) do
      local i, last = 1, nil
      while i <= #c do
        local p = c[i]
        local r
        if last and room(last, p.len, p.h, true) then r = last
        else for _, q in ipairs(regions) do if room(q, p.len, p.h) then r = q break end end end
        local back = r == last and last and gap or 0
        if r.rh == p.h and r.cx - back + p.len <= r.w then r.cx = r.cx - back
        else r.cy, r.cx, r.rh = r.cy + (r.rh > 0 and r.rh + gap or 0), 0, p.h end
        if put then p.x, p.y = r.x + r.cx, r.y + r.cy end
        r.cx = r.cx + p.len + gap
        bottom = max(bottom, r.y + r.cy + p.h)
        last = r
        i = i + 1
      end
    end
    return bottom
  end
  local function up(v) return max(step, ceil(v / step) * step) end
  local best, bw, bh
  local side = sqrt(area)
  local seen = {}
  local function test(w)
    w = up(max(w, widest))
    if seen[w] then return end
    seen[w] = true
    local h = up(try(w))
    local cost = w * h * sqrt(max(w, h) / min(w, h))
    if not best or cost < best then best, bw, bh = cost, w, h end
  end
  test(widest); test(widest * 2 + gap)
  for k = -2, 8 do test(side + k * step) end
  try(bw, true)
  return bw, bh
end

-------------------------------------------------------------------------------
-- a drawing with a thickness. The solid is a field of columns: every opaque
-- pixel is t px thick, the same to the front and to the back.
-------------------------------------------------------------------------------
-- which of the 8 cells around a point hang together (over their sides):
-- parts of the drawing that only touch at a corner stay separate there
local clusters = {}
local function clusterOf(mask, i)
  local c = clusters[mask]
  if not c then
    c = {}
    for s = 0, 7 do
      if mask >> s & 1 == 1 and not c[s] then
        local stack = { s }
        c[s] = s
        while #stack > 0 do
          local q = table.remove(stack)
          for b = 0, 2 do
            local n = q ~ (1 << b)
            if mask >> n & 1 == 1 and not c[n] then c[n] = s; stack[#stack+1] = n end
          end
        end
      end
    end
    clusters[mask] = c
  end
  return c[i]
end

-- exact distance of every solid pixel to the nearest empty one (1 = the edge)
local function distances(solid, w, h)
  local col, out, top = {}, {}, 0
  for x = 0, w - 1 do
    local d = 0
    for y = 0, h - 1 do d = solid[y * w + x + 1] and d + 1 or 0; col[y * w + x + 1] = d end
    d = 0
    for y = h - 1, 0, -1 do
      local i = y * w + x + 1
      d = solid[i] and d + 1 or 0
      if d < col[i] then col[i] = d end
    end
  end
  for y = 0, h - 1 do
    for x = 0, w - 1 do
      local i = y * w + x + 1
      local best = col[i] * col[i]
      if best > 0 then
        for s = -1, 1, 2 do
          local k = 1
          while k * k < best do
            local xx = x + s * k
            local g = xx >= 0 and xx < w and col[y * w + xx + 1] or 0
            local d = k * k + g * g
            if d < best then best = d end
            k = k + 1
          end
        end
      end
      out[i] = sqrt(best)
      if out[i] > top then top = out[i] end
    end
  end
  return out, top
end

-- layer = { name, w, h, pix } (w x h rgba numbers), o = { depth, shape =
-- "flat" | "edges" | "puffy", back = "copy" | "share" | "blank" }.
-- Returns the parts for extrudeKit or nil when nothing is opaque.
local function solidOf(layer, o)
  local W, H, pix = layer.w, layer.h, layer.pix
  local x0, y0, x1, y1 = W, H, -1, -1
  local limit = 128
  for pass = 1, 2 do
    for i = 1, W * H do
      if (pix[i] or 0) >> 24 >= limit then
        local x, y = (i - 1) % W, (i - 1) // W
        x0, x1, y0, y1 = min(x0, x), max(x1, x), min(y0, y), max(y1, y)
      end
    end
    if x1 >= 0 then break end
    limit = 1   -- a drawing in faint colors only
  end
  if x1 < 0 then return nil end
  local w, h = x1 - x0 + 1, y1 - y0 + 1
  local solid, col = {}, {}
  for y = 0, h - 1 do
    for x = 0, w - 1 do
      local p = pix[(y + y0) * W + x + x0 + 1] or 0
      local i = y * w + x + 1
      solid[i] = p >> 24 >= limit
      col[i] = p
    end
  end
  local D = max(1, floor(o.depth or 4))
  local t = {}
  if o.shape == "edges" or o.shape == "puffy" then
    local dist, top = distances(solid, w, h)
    local reach = o.shape == "edges" and min(D / 2, top) or top
    for i = 1, w * h do
      if solid[i] then
        local a = 1 - min(1, (dist[i] - 0.5) / max(0.5, reach - 0.5))
        local half = D / 2 * sqrt(max(0, 1 - a * a))
        -- whole pixels off the front and the back
        local k = floor(D / 2 - half + 0.5)
        t[i] = max(D % 2 == 0 and 2 or 1, D - 2 * k)
      else t[i] = 0 end
    end
  else
    for i = 1, w * h do t[i] = solid[i] and D or 0 end
  end
  return { name = layer.name, x = x0, y = y0, w = w, h = h, t = t, col = col, D = D, back = o.back or "copy", z = o.z or 0 }
end

-- equal cells of a w x h grid as rectangles { x0, y0, x1, y1, value }; the
-- cutting direction that needs fewer of them wins
local function rects(w, h, at)
  local function cut(turn)
    local out, open = {}, {}
    local A, B = turn and h or w, turn and w or h
    for b = 0, B - 1 do
      local now, a = {}, 0
      while a < A do
        local v
        if turn then v = at(b, a) else v = at(a, b) end
        local s = a
        a = a + 1
        if v ~= 0 then
          while a < A do
            local q
            if turn then q = at(b, a) else q = at(a, b) end
            if q ~= v then break end
            a = a + 1
          end
          local key = s * 65536 + a
          local r = open[key]
          if r and r[5] == v then r[4] = b + 1 else r = { s, b, a, b + 1, v }; out[#out+1] = r end
          now[key] = r
        end
      end
      open = now
    end
    if turn then for _, r in ipairs(out) do r[1], r[2], r[3], r[4] = r[2], r[1], r[4], r[3] end end
    return out
  end
  local a, b = cut(false), cut(true)
  return #b < #a and b or a
end

-- the outer walls of a solid: { x0, y0, x1, y1 (from, to: the solid is on the
-- left), z0, z1 (doubled depths), nx, ny, px = { pixel index per texel } }
local function wallsOf(s)
  local w, h, t = s.w, s.h, s.t
  local out = {}
  local function T(x, y) if x < 0 or y < 0 or x >= w or y >= h then return 0 end return t[y * w + x + 1] end
  for _, d in ipairs({ { 1, 0 }, { -1, 0 }, { 0, -1 }, { 0, 1 } }) do
    local dx, dy = d[1], d[2]
    local lines, len = dx ~= 0 and w or h, dx ~= 0 and h or w
    -- in the direction that keeps the solid on the left (seen from the front)
    local up = dx == 1 or dy == -1
    for l = 0, lines - 1 do
      local run
      for k = 0, len - 1 do
        local a = up and len - 1 - k or k
        local x, y
        if dx ~= 0 then x, y = l, a else x, y = a, l end
        local p, q = T(x, y), T(x + dx, y + dy)
        if p > q then
          if not run or run.p ~= p or run.q ~= q then run = { p = p, q = q, px = {}, from = a }; out[#out+1] = run
            run.dx, run.dy, run.l, run.up = dx, dy, l, up end
          run.px[#run.px+1] = y * w + x + 1
        else run = nil end
      end
    end
  end
  local walls = {}
  for _, r in ipairs(out) do
    local n = #r.px
    local a0 = r.up and r.from + 1 or r.from
    local a1 = r.up and a0 - n or a0 + n
    local c = (r.dx + r.dy > 0) and r.l + 1 or r.l
    local x0, y0, x1, y1
    if r.dx ~= 0 then x0, y0, x1, y1 = c, a0, c, a1 else x0, y0, x1, y1 = a0, c, a1, c end
    for i = 1, r.q == 0 and 1 or 2 do
      local z0, z1 = r.q, r.p
      if r.q == 0 then z0 = -r.p elseif i == 2 then z0, z1 = -r.p, -r.q end
      walls[#walls+1] = { x0 = x0, y0 = y0, x1 = x1, y1 = y1, z0 = z0, z1 = z1, nx = r.dx, ny = r.dy, px = r.px,
        len = n, h = (z1 - z0) // 2 }
    end
  end
  return walls
end

-- walls one after another around the outline: one strip on the texture
local function chainsOf(walls, no)
  local from, used, out = {}, {}, {}
  local function key(x, y, w) return x .. "," .. y .. "," .. w.z0 .. "," .. w.z1 end
  for _, w in ipairs(walls) do
    local k = key(w.x0, w.y0, w)
    from[k] = from[k] or {}
    table.insert(from[k], w)
  end
  for _, w in ipairs(walls) do
    if not used[w] then
      local c = { n = no + #out }
      while w do
        used[w] = true
        c[#c+1] = w
        local nxt
        for _, q in ipairs(from[key(w.x1, w.y1, w)] or {}) do if not used[q] then nxt = q break end end
        w = nxt
      end
      out[#out+1] = c
    end
  end
  return out
end

-- faces of one solid into the mesh. Corners of one face that lie on the side of
-- another become corners of that face too, so there are no cracks.
local function addSolid(mesh, s, oi, cx, by)
  local w, h, t = s.w, s.h, s.t
  local K, faces = 4096, {}
  local function add(px, py, pz, uv, dx, dy, dz) faces[#faces+1] = { px, py, pz, uv, dx, dy, dz } end
  local fb, bb = s.front, s.backAt
  for _, r in ipairs(s.rects) do
    local a, b, c, d, T = r[1], r[2], r[3], r[4], r[5]
    add({ a, c, c, a }, { d, d, b, b }, { T, T, T, T },
      { { fb.x + a, fb.y + d }, { fb.x + c, fb.y + d }, { fb.x + c, fb.y + b }, { fb.x + a, fb.y + b } }, 0, 0, -1)
    local function U(x) if s.back == "share" then return fb.x + x end return bb.x + w - x end
    local v = s.back == "share" and fb.y or bb.y
    add({ c, a, a, c }, { d, d, b, b }, { -T, -T, -T, -T },
      { { U(c), v + d }, { U(a), v + d }, { U(a), v + b }, { U(c), v + b } }, 0, 0, 1)
  end
  for _, q in ipairs(s.walls) do
    add({ q.x0, q.x1, q.x1, q.x0 }, { q.y0, q.y1, q.y1, q.y0 }, { q.z0, q.z0, q.z1, q.z1 },
      { { q.x, q.y + q.h }, { q.x + q.len, q.y + q.h }, { q.x + q.len, q.y }, { q.x, q.y } }, -q.nx, -q.ny, 0)
  end
  local function T(x, y) if x < 0 or y < 0 or x >= w or y >= h then return 0 end return t[y * w + x + 1] end
  -- the vertex id of a face at a point: (ix, iy, iz) = the solid cell it belongs to
  local function vkey(x, y, z, ix, iy, iz)
    local mask = 0
    for i = 0, 7 do
      local a = T(x - 1 + (i & 1), y - 1 + (i >> 1 & 1))
      local zc = z - 1 + (i >> 2) * 2
      if abs(zc) < a then mask = mask | 1 << i end
    end
    return (((x * K + y) * K + z + 2048) << 3) | (clusterOf(mask, ix + 2 * iy + 4 * iz) or 0)
  end
  local ids, onX, onY, onZ = {}, {}, {}, {}
  local base = #mesh.verts
  local function note(t2, k, v)
    local l = t2[k]
    if not l then l = { seen = {} }; t2[k] = l end
    if not l.seen[v] then l.seen[v] = true; l[#l+1] = v end
  end
  local function cell(f, x, y, z, mx, my, mz)
    -- towards the middle of the face, then into the solid
    local dx = f[5] ~= 0 and f[5] or (mx > x and 1 or -1)
    local dy = f[6] ~= 0 and f[6] or (my > y and 1 or -1)
    local dz = f[7] ~= 0 and f[7] or (mz > z and 1 or -1)
    return dx > 0 and 1 or 0, dy > 0 and 1 or 0, dz > 0 and 1 or 0
  end
  for _, f in ipairs(faces) do
    local px, py, pz = f[1], f[2], f[3]
    f.mx, f.my, f.mz = (px[1] + px[3]) / 2, (py[1] + py[3]) / 2, (pz[1] + pz[3]) / 2
    f.ids = {}
    for k = 1, 4 do
      local x, y, z = px[k], py[k], pz[k]
      local key = vkey(x, y, z, cell(f, x, y, z, f.mx, f.my, f.mz))
      if not ids[key] then
        mesh.verts[#mesh.verts+1] = { x + s.x - cx, by - (y + s.y), z / 2 + s.z }
        ids[key] = #mesh.verts
        note(onX, y * K + z + 2048, x); note(onY, x * K + z + 2048, y); note(onZ, x * K + y, z)
      end
      f.ids[k] = ids[key]
    end
  end
  for _, l in pairs(onX) do table.sort(l) end
  for _, l in pairs(onY) do table.sort(l) end
  for _, l in pairs(onZ) do table.sort(l) end
  for _, f in ipairs(faces) do
    local px, py, pz, uv = f[1], f[2], f[3], f[4]
    local v, u, clean = {}, {}, {}
    for k = 1, 4 do
      local n = k % 4 + 1
      v[#v+1], u[#u+1] = f.ids[k], uv[k]
      local a, b, l
      if px[k] ~= px[n] then a, b, l = px[k], px[n], onX[py[k] * K + pz[k] + 2048]
      elseif py[k] ~= py[n] then a, b, l = py[k], py[n], onY[px[k] * K + pz[k] + 2048]
      else a, b, l = pz[k], pz[n], onZ[px[k] * K + py[k]] end
      local lo, hi = min(a, b), max(a, b)
      local from = #v
      for i = 1, #l do
        local c = a < b and l[i] or l[#l + 1 - i]
        if c > lo and c < hi then
          local x, y, z = px[k], py[k], pz[k]
          if px[k] ~= px[n] then x = c elseif py[k] ~= py[n] then y = c else z = c end
          local id = ids[vkey(x, y, z, cell(f, x, y, z, f.mx, f.my, f.mz))]
          if id then
            local q = (c - a) / (b - a)
            v[#v+1] = id
            u[#u+1] = { uv[k][1] + (uv[n][1] - uv[k][1]) * q, uv[k][2] + (uv[n][2] - uv[k][2]) * q }
          end
        end
      end
      clean[k] = #v - from
    end
    -- faces are drawn as a fan from their first corner: from a corner without
    -- extra points beside it, or from the only extra point of a side, no
    -- triangle of the fan is flat
    local start, at = 1, 1
    for k = 1, 4 do
      if clean[k] == 1 or (clean[k] == 0 and clean[(k + 2) % 4 + 1] == 0) then start = at + clean[k]; break end
      at = at + 1 + clean[k]
    end
    if start > 1 then
      local v2, u2, n = {}, {}, #v
      for i = 1, n do v2[i], u2[i] = v[(start + i - 2) % n + 1], u[(start + i - 2) % n + 1] end
      v, u = v2, u2
    end
    mesh.faces[#mesh.faces+1] = { v = v, uv = u, o = oi }
  end
  return #mesh.verts - base
end

-- layers (bottom first) -> kit. every layer: { name, w, h, pix, o = options }
function X.extrudeKit(layers, gap)
  gap = gap or 1
  local solids, blocks, chains = {}, {}, {}
  local x0, x1, y1 = math.huge, -math.huge, -math.huge
  for _, l in ipairs(layers) do
    local s = solidOf(l, l.o)
    if s then
      solids[#solids+1] = s
      s.front = { w = s.w, h = s.h }
      blocks[#blocks+1] = s.front
      if s.back ~= "share" then s.backAt = { w = s.w, h = s.h }; blocks[#blocks+1] = s.backAt end
      s.walls = wallsOf(s)
      for _, c in ipairs(chainsOf(s.walls, #chains)) do chains[#chains+1] = c end
      s.rects = rects(s.w, s.h, function(x, y) return s.t[y * s.w + x + 1] end)
      x0, x1, y1 = min(x0, s.x), max(x1, s.x + s.w), max(y1, s.y + s.h)
    end
  end
  if #solids == 0 then return nil end
  local W, H = layout(blocks, chains, gap, 8)
  local pix = {}
  for i = 1, W * H do pix[i] = 0 end
  local mesh = M.new()
  local cx = floor((x0 + x1) / 2)
  for _, s in ipairs(solids) do
    local oi = M.addObject(mesh, s.name)
    addSolid(mesh, s, oi, cx, y1)
    local f, b = s.front, s.backAt
    -- a blank back keeps the outline, the rest gets the color used most
    local plain
    if s.back == "blank" then
      local n, top = {}, 0
      for y = 0, s.h - 1 do for x = 0, s.w - 1 do
        local i = y * s.w + x + 1
        local c = s.col[i]
        local inside = s.t[i] > 0 and x > 0 and y > 0 and x < s.w - 1 and y < s.h - 1
          and s.t[i - 1] > 0 and s.t[i + 1] > 0 and s.t[i - s.w] > 0 and s.t[i + s.w] > 0
        if inside then
          n[c] = (n[c] or 0) + 1
          if n[c] > top then top, plain = n[c], c end
        end
      end end
    end
    for y = 0, s.h - 1 do
      for x = 0, s.w - 1 do
        local i = y * s.w + x + 1
        if s.t[i] > 0 then
          local c = s.col[i]
          pix[(f.y + y) * W + f.x + x + 1] = c
          if b then
            if plain and x > 0 and y > 0 and x < s.w - 1 and y < s.h - 1
              and s.t[i - 1] > 0 and s.t[i + 1] > 0 and s.t[i - s.w] > 0 and s.t[i + s.w] > 0 then c = plain end
            pix[(b.y + y) * W + b.x + s.w - x] = c
          end
        end
      end
    end
    for _, q in ipairs(s.walls) do
      for k = 1, q.len do
        local c = s.col[q.px[k]]
        for y = q.y, q.y + q.h - 1 do pix[y * W + q.x + k] = c end
      end
    end
  end
  return { mesh = mesh, pix = pix, w = W, h = H }
end

-------------------------------------------------------------------------------
-- reading a drawing (never changes it)
-------------------------------------------------------------------------------
local function pixelsOf(img) return X.readPixels(img) end

local function layerImage(spr, l, frame)
  local img = Image(spr.width, spr.height, ColorMode.RGB)
  local cel = l:cel(frame)
  if not cel then return img end
  if l.isTilemap then
    local ts = l.tileset
    local g = ts.grid.tileSize
    for it in cel.image:pixels() do
      local ti = app.pixelColor.tileI(it())
      if ti > 0 then img:drawImage(ts:getTile(ti), Point(cel.position.x + it.x * g.width, cel.position.y + it.y * g.height)) end
    end
  else img:drawImage(cel.image, cel.position) end
  return img
end

-- pic = { sprite, frame } -> { w, h, whole = pixels, layers = { { name, pix } } }
function X.readPicture(spr, frame)
  local w, h = spr.width, spr.height
  local img = Image(w, h, ColorMode.RGB)
  img:drawSprite(spr, frame)
  local out = { w = w, h = h, whole = pixelsOf(img), layers = {}, title = app.fs.fileTitle(spr.filename or "") }
  local function visit(list, seen)
    for _, l in ipairs(list) do
      local on = seen and l.isVisible
      if l.isGroup then visit(l.layers, on)
      elseif on and l.isImage and not l.isReference then
        local e = { name = l.name, layer = l, pix = pixelsOf(layerImage(spr, l, frame)) }
        for i = 1, w * h do if e.pix[i] >> 24 > 0 then out.layers[#out.layers+1] = e break end end
      end
    end
  end
  visit(spr.layers, true)
  return out
end

-- pixels of one color that reach the picture's border from its corners are
-- its background: the corner color, or nil when there is no plain background
local function backgroundOf(pix, w, h)
  local c = pix[1]
  if c >> 24 == 0 or pix[w] ~= c or pix[(h - 1) * w + 1] ~= c or pix[w * h] ~= c then return nil end
  for i = 1, w * h do if pix[i] >> 24 == 0 then return nil end end
  local other = false
  for i = 1, w * h do if pix[i] ~= c then other = true break end end
  return other and c or nil
end

local function withoutBackground(pix, w, h, c)
  local out, stack = table.move(pix, 1, w * h, 1, {}), {}
  local function push(i) if out[i] == c then out[i] = 0; stack[#stack+1] = i end end
  for x = 1, w do push(x); push((h - 1) * w + x) end
  for y = 0, h - 1 do push(y * w + 1); push(y * w + w) end
  while #stack > 0 do
    local i = table.remove(stack)
    if i % w ~= 1 and w > 1 then push(i - 1) end
    if i % w ~= 0 then push(i + 1) end
    if i > w then push(i - w) end
    if i <= (h - 1) * w then push(i + w) end
  end
  return out
end

local function goodName(name, title)
  if name == nil or name == "" or name:match("^Layer%s*%d*$") or name:match("^Background") then name = title end
  if name == nil or name == "" or name:match("^Sprite%-%d+$") then name = "Sprite" end
  return name
end

-- o = { take = "whole" | "layers" | "layer", layer = the Layer, sel = selection
-- or nil, noBg = bool, depth, shape, back, per = { [i] = { depth, z } } }
function X.pictureKit(pic, o, gap)
  local list = {}
  if o.take == "layers" then list = pic.layers
  elseif o.take == "layer" then
    for _, l in ipairs(pic.layers) do if l.layer == o.layer then list = { l } end end
  else list = { { name = #pic.layers == 1 and pic.layers[1].name or pic.title, pix = pic.whole } } end
  local layers = {}
  for i, l in ipairs(list) do
    local pix = l.pix
    local bg = o.noBg and backgroundOf(pix, pic.w, pic.h)
    if bg then pix = withoutBackground(pix, pic.w, pic.h, bg) end
    if o.sel then
      if pix == l.pix then pix = table.move(pix, 1, pic.w * pic.h, 1, {}) end
      for y = 0, pic.h - 1 do for x = 0, pic.w - 1 do
        if not o.sel:contains(x, y) then pix[y * pic.w + x + 1] = 0 end
      end end
    end
    local per = o.per and o.per[i] or {}
    layers[i] = { name = goodName(l.name, pic.title), w = pic.w, h = pic.h, pix = pix,
      o = { depth = per.depth or o.depth, z = per.z, shape = o.shape, back = o.back } }
  end
  return X.extrudeKit(layers, gap)
end

-------------------------------------------------------------------------------
-- a kit as a small picture, as a new sprite, or inside the open model
-------------------------------------------------------------------------------
-- view = { w, h, yaw, pitch, zoom }: remembers its buffers. Returns an Image.
function X.drawKit(kit, view, bg)
  if not view.B then view.B, view.img = R.newBuffers(view.w, view.h), Image(view.w, view.h, ColorMode.RGB) end
  local mn, mx = M.bounds(kit.mesh)
  if not mn then view.img:clear(bg or 0); return view.img end
  local size = V3.sub(mx, mn)
  local cam = { yaw = view.yaw or math.rad(32), pitch = view.pitch or math.rad(20), fov = math.rad(30),
    ortho = false, target = V3.scale(V3.add(mn, mx), 0.5) }
  cam.dist = 100
  if not kit.fit or kit.fitFor ~= view then
    -- the whole model in view from every side
    local r = 0
    for _, v in ipairs(kit.mesh.verts) do r = max(r, V3.len(V3.sub(v, cam.target))) end
    kit.fit, kit.fitFor = r, view
  end
  local reach = view.tight and max(size[2] / 2 * 1.12, V3.len({ size[1], 0, size[3] }) / 2 * view.h / view.w) or kit.fit
  cam.dist = max(4, reach / math.sin(cam.fov / 2) * 1.04 * min(1.6, max(1, view.h / view.w))) / (view.zoom or 1)
  local tex = { w = kit.w, h = kit.h, pix = kit.pix }
  R.render(view.B, R.setup(cam, view.w, view.h), { mesh = kit.mesh, tex = tex, shading = true, sel = {}, editing = false })
  R.toImage(view.B, view.img, bg or 0)
  return view.img
end

-- (inside a transaction) the pixels of the kit's faces, one image per object
local function kitImages(kit, W, H, dx, dy)
  local out = {}
  for _, f in ipairs(kit.mesh.faces) do
    local rows = out[f.o]
    if not rows then rows = {}; out[f.o] = rows end
    for _, r in ipairs(M.faceCover(f)) do
      local row = rows[r.y]
      if not row then row = {}; rows[r.y] = row end
      for x = r.x, min(kit.w, r.x + r.w) - 1 do row[x] = kit.pix[r.y * kit.w + x + 1] or 0 end
    end
  end
  for oi, rows in pairs(out) do
    local parts, blank = {}, string.rep("\0\0\0\0", W)
    local left, right = string.rep("\0\0\0\0", dx), string.rep("\0\0\0\0", W - dx - kit.w)
    local fmt = "<" .. string.rep("I4", kit.w)
    for y = 0, H - 1 do
      local row = rows[y - dy]
      if row then
        local t = {}
        for x = 0, kit.w - 1 do t[x + 1] = row[x] or 0 end
        parts[y + 1] = left .. string.pack(fmt, table.unpack(t)) .. right
      else parts[y + 1] = blank end
    end
    local img = Image(W, H, ColorMode.RGB)
    img.bytes = table.concat(parts)
    out[oi] = img
  end
  return out
end

-- kit -> a new sprite with one layer per object. o = { size = smallest texture
-- side, palette, base = base color }
function X.kitSprite(kit, o)
  o = o or {}
  local W, H = max(kit.w, o.size or 0), max(kit.h, o.size or 0)
  local spr = X.newSprite(W, H)
  if o.palette then pcall(function() spr:setPalette(o.palette) end) end
  local ok, err = pcall(app.transaction, "Create 3D model", function()
    local imgs = kitImages(kit, W, H, 0, 0)
    for oi, ob in ipairs(kit.mesh.objects) do
      local l = oi == 1 and spr.layers[1] or spr:newLayer()
      l.name = ob.name
      l.properties(E.LKEY).obj = ob.uid
      local cel = l:cel(1)
      if cel then cel.image = imgs[oi] or Image(W, H, ColorMode.RGB); cel.position = Point(0, 0)
      else spr:newCel(l, 1, imgs[oi] or Image(W, H, ColorMode.RGB), Point(0, 0)) end
      -- new frames share the picture: paint once, seen on every frame
      if kit.anim then l.isContinuous = true end
    end
    local p = spr.properties(E.KEY)
    p.mesh = M.serialize(kit.mesh)
    p.rev = 1
    if o.base then p.base = o.base end
    if kit.anim then
      for _ = 2, kit.anim.frames do spr:newFrame(1) end
      for _, fr in ipairs(spr.frames) do fr.duration = kit.anim.duration end
      local tag = spr:newTag(1, kit.anim.frames)
      tag.name = kit.anim.name
      local objs = {}
      for oi, keys in pairs(kit.anim.keys) do objs[tostring(kit.mesh.objects[oi].uid)] = keys end
      p.anim = { smooth = false, step = false, loop = true, objs = objs }
    end
  end)
  if not ok then pcall(function() spr:close() end); error(err, 0) end
  app.sprite = spr
  pcall(function() app.frame = spr.frames[1]; app.layer = spr.layers[1] end)
  return spr
end

-- a free w x h spot between the UVs of the open model; the canvas grows when
-- there is none. Returns x, y, canvas w, canvas h
local function freeSpot(w, h, gap)
  local S = E.S()
  local W, H = S.sprite.width, S.sprite.height
  local used, uw, uh = {}, 0, 0
  for _, f in ipairs(S.mesh.faces) do
    if f.uv then
      for _, r in ipairs(M.faceCover(f)) do
        uw, uh = max(uw, r.x + r.w), max(uh, r.y + 1)
        if r.y >= 0 and r.y < H then
          for x = max(0, r.x), min(W, r.x + r.w) - 1 do used[r.y * W + x] = true end
        end
      end
    end
  end
  if uw == 0 then uw, uh = -gap, -gap end
  local GW, GH = w + gap, h + gap   -- (a spot at the edge needs no gap there)
  if w <= W and h <= H and W * H <= 1024 * 1024 then
    -- sums of the used pixels above and left of a point
    local sum = {}
    local P = W + gap + 1
    for i = 0, P - 1 do sum[i] = 0 end
    for y = 0, H + gap - 1 do
      local row = 0
      sum[(y + 1) * P] = 0
      for x = 0, W + gap - 1 do
        if x < W and y < H and used[y * W + x] then row = row + 1 end
        sum[(y + 1) * P + x + 1] = sum[y * P + x + 1] + row
      end
    end
    for y = 0, H - h do
      for x = 0, W - w do
        -- the spot and a gap around it
        local a, b = max(0, x - gap), max(0, y - gap)
        local c, d = x + GW, y + GH
        if sum[d * P + c] - sum[b * P + c] - sum[d * P + a] + sum[b * P + a] == 0 then return x, y, W, H end
      end
    end
  end
  local function up(v, m) return max(m, ceil(v / 16) * 16) end
  local rw, rh = up(uw + gap + w, W), up(h, H)
  local bw, bh = up(w, W), up(uh + gap + h, H)
  local function cost(a, b) return a * b * sqrt(max(a, b) / min(a, b)) end
  if cost(rw, rh) < cost(bw, bh) then return uw + gap, 0, rw, rh end
  return 0, uh + gap, bw, bh
end

local fresh = {}   -- layers made in the running model change, see X.sharePaint

-- kit -> new objects of the open model, beside what is there. One undo step.
function X.kitInsert(kit, label)
  if not E.needModel() then return false end
  local S = E.S()
  if S.sprite.colorMode ~= ColorMode.RGB then
    say("The texture must be RGB: Sprite > Color Mode > RGB Color", true)
    return false
  end
  if S.mode ~= "object" then E.setMode("object") end
  local gap = S.gap or 1
  local x, y, W, H = freeSpot(kit.w, kit.h, gap)
  if W > 2048 or H > 2048 then say("No room for this on the texture (max 2048 px)", true); return false end
  local grown = W > S.sprite.width or H > S.sprite.height
  local mn, mx = M.bounds(kit.mesh)
  local place = E.newPlacement(mx[1] - mn[1])
  if #S.mesh.faces > 0 then place = { ceil(place[1] - (mn[1] + mx[1]) / 2), 0, 0 } end
  local objs, uids = {}, {}
  S.busy, fresh = true, {}
  local ok, err = pcall(app.transaction, label, function()
    if grown then E.growCanvas(S.sprite, W, H) end
    local mesh = S.mesh
    local base = #mesh.verts
    for i, o in ipairs(kit.mesh.objects) do
      objs[i] = M.addObject(mesh, o.name)
      uids[o.uid] = mesh.objects[objs[i]].uid
    end
    for i, o in ipairs(kit.mesh.objects) do
      local n = mesh.objects[objs[i]]
      n.parent = o.parent and uids[o.parent] or nil
      n.pivot = o.pivot and V3.add(o.pivot, place) or nil
    end
    for _, v in ipairs(kit.mesh.verts) do mesh.verts[#mesh.verts+1] = V3.add(v, place) end
    for _, f in ipairs(kit.mesh.faces) do
      local n = { v = {}, uv = {}, o = objs[f.o] }
      for k, vi in ipairs(f.v) do n.v[k] = base + vi; n.uv[k] = { f.uv[k][1] + x, f.uv[k][2] + y } end
      mesh.faces[#mesh.faces+1] = n
    end
    S.objSel, S.active = {}, objs[1]
    for i, o in ipairs(kit.mesh.objects) do if not o.parent then S.objSel[objs[i]] = true; S.active = objs[i] end end
    E.commitMesh(label, function()
      local imgs = kitImages(kit, W, H, x, y)
      for i in ipairs(kit.mesh.objects) do
        local l = X.createObjLayer(objs[i])
        for _, fr in ipairs(S.sprite.frames) do
          -- every frame shows the same picture until it is painted on
          X.setCelImage(l, fr, imgs[i] or Image(W, H, ColorMode.RGB))
        end
      end
    end)
  end)
  S.busy = false
  if not ok then Panel._recover(); error(err, 0) end
  S.adjust = nil
  E.frameModel()
  E.sceneChanged()
  local what = kit.name or kit.mesh.objects[1].name
  say("Added " .. what .. (grown and " (the texture is now " .. W .. "x" .. H .. ")" or "") .. " - G moves it, Ctrl+Tab paints it")
  return true
end

-- Models whose frames share the paint (the ready walk): objects added later do
-- too. Called at the end of every model change, inside its transaction.
local createLayer = X.createObjLayer
function X.createObjLayer(oi)
  local l = createLayer(oi)
  fresh[#fresh+1] = l
  return l
end
function X.freshLayer(l) fresh[#fresh+1] = l end
function X.sharePaint()
  local spr, list = E.S().sprite, {}
  -- (a layer made outside a model change may be undone or deleted by now)
  for _, l in ipairs(fresh) do
    local ok, own = pcall(function() return l.sprite end)
    if ok and own == spr then list[#list+1] = l end
  end
  fresh = {}
  if #list == 0 or #spr.frames < 2 then return end
  local shared, new = false, {}
  for _, l in ipairs(list) do new[l.id] = true end
  for _, l in pairs(X.layerMap()) do if l.isContinuous and not new[l.id] then shared = true end end
  if not shared then return end
  local keepLayer, keepFrame, frames = app.layer, app.frame, {}
  for i = 1, #spr.frames do frames[i] = i end
  for _, l in ipairs(list) do
    -- (a copy of an object with a different picture per frame stays as it is)
    local one = l:cel(1)
    local same = one ~= nil and l.sprite == spr
    for i = 2, same and #spr.frames or 1 do
      local c = l:cel(i)
      if not c or c.position ~= one.position or not c.image:isEqual(one.image) then same = false break end
    end
    if same then
      l.isContinuous = true
      app.range.layers, app.range.frames = { l }, frames
      app.command.LinkCels()
      app.range:clear()
    end
  end
  app.layer, app.frame = keepLayer, keepFrame
end

-- a finished thing is there to be painted: straight to Paint, seen a little
-- from the side
function X.openToPaint(spr, msg)
  Panel.open()
  local S = E.S()
  if not S then return end
  E.attachSprite(spr, true)
  S.cam.yaw, S.cam.pitch, S.cam.ortho = math.rad(28), math.rad(16), false
  E.setMode("paint")
  E.setTool("draw")
  E.frameModel()
  S.stepObjects = #S.mesh.objects
  say(msg)
  E.sceneChanged()
end

-------------------------------------------------------------------------------
-- dialogs draw their pictures on the color of the 3D view
-------------------------------------------------------------------------------
local function viewColor()
  local ok, c = pcall(function() return app.theme.color["editor_face"] end)
  if ok and c and c.alpha > 0 then return c end
  return Color { r = 101, g = 85, b = 97 }
end

local function drawText(gc, s, x, y, c)
  gc.color = c
  gc:fillText(s, x, y)
end

-------------------------------------------------------------------------------
-- Make 3D from This Sprite
-------------------------------------------------------------------------------
local SHAPES = { { "Flat, like cut out of wood", "flat" }, { "Rounded edges", "edges" }, { "Puffy, like a balloon", "puffy" } }
local BACKS = { { "Same picture, painted on its own", "copy" }, { "Same pixels: paint the front, the back follows", "share" },
  { "Only the outline, the back is yours to paint", "blank" } }
local TAKES = { { "The whole picture as one object", "whole" }, { "Every layer as its own object", "layers" }, { "Only the current layer", "layer" } }
local function names(list) local t = {} for i, e in ipairs(list) do t[i] = e[1] end return t end
local function pick(list, v, col) for _, e in ipairs(list) do if e[col or 1] == v then return e end end return list[1] end

-- the drawings to choose from: open sprites that are no models, the clipboard
-- (looked at only when it is chosen: Aseprite asks the user for permission)
local function copied()
  local ok, img = pcall(function() return app.clipboard.hasImage and app.clipboard.image end)
  return ok and img or nil
end
local function pictures()
  local out = {}
  local function add(s)
    if s and not E.isModel(s) then
      for _, e in ipairs(out) do if e.sprite == s then return end end
      local name, n = app.fs.fileName(s.filename or ""), 1
      if name == "" then name = "Sprite" end
      local base = name
      for _, e in ipairs(out) do if e.name == name then n = n + 1; name = base .. " (" .. n .. ")" end end
      out[#out+1] = { name = name, sprite = s }
    end
  end
  add(app.sprite)
  for _, s in ipairs(app.sprites) do add(s) end
  out[#out+1] = { name = "Copied picture (clipboard)", clip = true }
  return out
end

local function models()
  local out = {}
  for _, s in ipairs(app.sprites) do
    if E.isModel(s) then out[#out+1] = { "Add to " .. app.fs.fileName(s.filename ~= "" and s.filename or "the open model"), s } end
  end
  return out
end

-- reads a picture() entry: pic, options that depend on it
local function readEntry(e)
  if e.image then
    local w, h = e.image.width, e.image.height
    local img = Image(w, h, ColorMode.RGB)
    img:drawImage(e.image, Point(0, 0))
    return { w = w, h = h, whole = pixelsOf(img), layers = {}, title = "Picture" }
  end
  local s = e.sprite
  local frame = s == app.sprite and app.frame and app.frame.sprite == s and app.frame.frameNumber or 1
  local pic = X.readPicture(s, frame)
  if s == app.sprite then pic.current = app.layer end
  pcall(function() if not s.selection.isEmpty then pic.sel = s.selection end end)
  pic.palette = s.palettes[1]
  return pic
end

-- the drawing becomes an object. o = { depth, shape, back, take, noBg, sel,
-- per, into = a model's sprite or nil }. Returns true when it is there.
function X.makeFromPicture(pic, o)
  local kit = X.pictureKit(pic, o, prefs.uvGap or 1)
  if not kit then say("There is nothing to see in that picture", true); return false end
  local name = kit.mesh.objects[1].name
  if o.into then
    app.sprite = o.into
    Panel.open()
    E.attachSprite(o.into, true)
    return X.kitInsert(kit, "Add " .. name .. " from a sprite")
  end
  local spr = X.kitSprite(kit, { palette = pic.palette })
  X.openToPaint(spr, "Your drawing is 3D now. Paint right on it; the original stays as it was")
  return true
end

function X.spriteDialog()
  local pics = pictures()
  if pics[1].clip then pics[1].image = copied() end
  if pics[1].clip and not pics[1].image then
    app.alert { title = "Brushmesh", text = { "Open or draw a picture first, or copy one (" .. X.K.mod .. "+C).", "Then choose this again: it becomes a 3D object." } }
    return
  end
  local targets = models()
  table.insert(targets, 1, { "A new 3D model", nil })
  local cur, pic, kit, note = pics[1], nil, nil, nil
  local W, H = 260, 170
  local view = { w = W, h = H, yaw = math.rad(32), pitch = math.rad(18), zoom = 1 }
  local o = { shape = prefs.startShape or "flat", back = prefs.startBack or "copy", take = "whole", noBg = true, useSel = true, per = {} }
  local d, drag, busy
  local MAXROWS = 6

  local function rebuild()
    if o.sel ~= nil and not o.useSel then o.sel = nil end
    if o.useSel then o.sel = pic.sel end
    kit = X.pictureKit(pic, o, prefs.uvGap or 1)
    note = kit and (#kit.mesh.faces .. " faces, texture " .. kit.w .. "x" .. kit.h) or "Nothing to see here"
    if d then d:repaint() end
  end
  -- layers stand out one pixel more than the one below
  local function layerDepths()
    o.per = {}
    if o.take ~= "layers" then return end
    for i in ipairs(pic.layers) do o.per[i] = { depth = o.depth + 2 * (i - 1), z = 0 } end
  end
  local function load(e)
    cur, pic = e, readEntry(e)
    o.depth = max(1, min(16, floor(min(pic.w, pic.h) / 8 + 0.5)))
    o.layer = pic.current
    o.take = "whole"
    layerDepths()
  end
  local function modify(t) if d then busy = true; pcall(function() d:modify(t) end); busy = false end end
  local function showRows()
    for i = 1, MAXROWS do
      local l = pic.layers[i]
      local on = o.take == "layers" and l ~= nil
      local p = o.per[i] or {}
      modify { id = "d" .. i, visible = on, text = tostring(p.depth or 1) }
      modify { id = "z" .. i, visible = on, text = tostring(p.z or 0) }
      if on then modify { id = "d" .. i, label = goodName(l.name, pic.title) } end
    end
    modify { id = "per", visible = o.take == "layers" and #pic.layers > 0 }
  end
  local function refresh()
    modify { id = "depth", value = o.depth }
    modify { id = "take", visible = #pic.layers > 1, option = pick(TAKES, o.take, 2)[1] }
    modify { id = "sel", visible = pic.sel ~= nil }
    modify { id = "bg", visible = backgroundOf(pic.whole, pic.w, pic.h) ~= nil }
    showRows()
  end
  load(cur)
  rebuild()
  d = Dialog { title = "Make 3D from a Sprite" }
  d:canvas { id = "view", width = W, height = H, autoscaling = true,
    onpaint = function(ev)
      local gc = ev.context
      local c = viewColor()
      gc.antialias = false
      gc.color = c
      gc:fillRect(Rectangle(0, 0, W, H))
      if kit then gc:drawImage(X.drawKit(kit, view, R.rgba(c.red, c.green, c.blue)), 0, 0) end
      local light = c.red + c.green + c.blue > 420
      local col = light and Color { r = 30, g = 30, b = 30 } or Color { r = 230, g = 226, b = 220 }
      drawText(gc, "Drag to turn it", 6, 5, col)
      drawText(gc, note or "", 6, H - 12, col)
    end,
    onmousedown = function(ev) drag = { ev.x, ev.y } end,
    onmousemove = function(ev)
      if not drag then return end
      view.yaw = view.yaw - (ev.x - drag[1]) * 0.012
      view.pitch = max(-1.5, min(1.5, view.pitch + (ev.y - drag[2]) * 0.012))
      drag = { ev.x, ev.y }
      d:repaint()
    end,
    onmouseup = function() drag = nil end,
    onwheel = function(ev) view.zoom = max(0.5, min(4, view.zoom * (ev.deltaY > 0 and 1 / 1.15 or 1.15))); d:repaint() end,
  }
  if #pics > 1 then
    d:combobox { id = "pic", label = "Picture", option = cur.name, options = (function() local t = {} for i, e in ipairs(pics) do t[i] = e.name end return t end)(),
      onchange = function()
        if busy then return end
        for _, e in ipairs(pics) do if e.name == d.data.pic then
          if e.clip then e.image = copied() end
          if e.clip and not e.image then
            modify { id = "pic", option = cur.name }
            app.alert { title = "Brushmesh", text = "No picture was copied yet." }
            return
          end
          load(e)
        end end
        refresh(); rebuild()
      end }
  end
  d:combobox { id = "take", label = "Take", option = TAKES[1][1], options = names(TAKES), visible = #pic.layers > 1,
    onchange = function()
      if busy then return end
      o.take = pick(TAKES, d.data.take)[2]
      layerDepths(); showRows(); rebuild()
    end }
  d:slider { id = "depth", label = "Thickness (px)", min = 1, max = 32, value = o.depth,
    onchange = function()
      if busy then return end
      local was = o.depth
      o.depth = d.data.depth
      for _, p in ipairs(o.per) do p.depth = max(1, p.depth + o.depth - was) end
      showRows(); rebuild()
    end }
  d:label { id = "per", text = "Per layer: thickness | how far to the front (px)", visible = false }
  for i = 1, MAXROWS do
    local l = pic.layers[i]
    for _, k in ipairs({ "d", "z" }) do
      d:number { id = k .. i, label = k == "d" and (l and goodName(l.name, pic.title) or "Layer " .. i) or nil, text = "0", decimals = 0, visible = false,
        onchange = function()
          if busy or not o.per[i] then return end
          local v = tonumber(d.data[k .. i]) or 0
          if k == "d" then o.per[i].depth = max(1, min(64, floor(v))) else o.per[i].z = max(-64, min(64, floor(v))) end
          rebuild()
        end }
    end
  end
  d:combobox { id = "shape", label = "Shape", option = pick(SHAPES, o.shape, 2)[1], options = names(SHAPES),
    onchange = function() o.shape = pick(SHAPES, d.data.shape)[2]; rebuild() end }
  d:combobox { id = "back", label = "Back", option = pick(BACKS, o.back, 2)[1], options = names(BACKS),
    onchange = function() o.back = pick(BACKS, d.data.back)[2]; rebuild() end }
  d:check { id = "sel", text = "Only what is selected", selected = true, visible = pic.sel ~= nil,
    onclick = function() o.useSel = d.data.sel; rebuild() end }
  d:check { id = "bg", text = "Leave out the plain background", selected = true, visible = backgroundOf(pic.whole, pic.w, pic.h) ~= nil,
    onclick = function() o.noBg = d.data.bg; rebuild() end }
  if #targets > 1 then
    local S = E.S()
    local first = targets[1][1]
    for _, t in ipairs(targets) do if S and S.sprite and t[2] == S.sprite then first = t[1] end end
    d:combobox { id = "into", label = "Make", option = first, options = names(targets) }
  end
  d:button { id = "ok", text = "Make It 3D", focus = true }
  d:button { id = "cancel", text = "Cancel" }
  refresh()
  X.showWithCanvas(d)
  local data = d.data
  if not data.ok or not kit then return end
  prefs.startShape, prefs.startBack = o.shape, o.back
  if #kit.mesh.faces > 6000 and app.alert { title = "Brushmesh", text = { "This makes " .. #kit.mesh.faces .. " faces, which can be slow to work with.",
      "Flat shape or a smaller picture makes fewer." }, buttons = { "Make It Anyway", "Cancel" } } ~= 1 then return end
  o.into = data.into and pick(targets, data.into)[2] or nil
  X.makeFromPicture(pic, o)
end

function Panel.spriteDialog() X.spriteDialog() end

-------------------------------------------------------------------------------
-- New 3D Model: a page of pictures, one click makes it
-------------------------------------------------------------------------------
local PLAIN = { { "cube", "Cube" }, { "sphere", "Sphere" }, { "cylinder", "Cylinder" }, { "cone", "Cone" },
  { "pyramid", "Pyramid" }, { "torus", "Torus" }, { "plane", "Plane" }, { "empty", "Empty" } }

-- one shape in the base color, for the pictures
local function plainKit(kind, color)
  local mesh = M.new()
  if kind ~= "empty" then M.addPrimitive(mesh, kind, 16, M.addObject(mesh, kind)) end
  for _, f in ipairs(mesh.faces) do f.uv = {}; for k = 1, #f.v do f.uv[k] = { 0.5, 0.5 } end end
  return { mesh = mesh, pix = { color }, w = 1, h = 1 }
end

function X.readyModel(id, animated)
  local kit = X.readyKit(id, animated, prefs.uvGap or 1)
  local spr = X.kitSprite(kit)
  prefs.startModel = id
  X.openToPaint(spr, animated and kit.anim and "Paint right on it, all frames share the paint. The play button makes it walk"
    or "Paint right on it. Object Mode (Ctrl+Tab) moves the parts")
  return spr
end

function X.plainModel(kind, size, tw, color)
  -- (kept in one spot: a shape that does not fit gets a bigger texture)
  local spr = X.newSprite(tw, tw)
  pcall(function() spr.layers[1].name = "Texture" end)
  local ok = E.buildModel(spr, kind, size, color)
  while not ok and spr.width < 1024 do
    spr:crop(0, 0, spr.width * 2, spr.height * 2)
    ok = E.buildModel(spr, kind, size, color)
  end
  if not ok then
    spr:close()
    app.alert { title = "Brushmesh", text = { "A shape of " .. size .. " px needs a texture bigger than 1024 px.", "Pick a smaller size." } }
    return
  end
  prefs.startModel = kind
  Panel.open()
  if E.S() then
    E.attachSprite(spr, true)
    if E.S().mode ~= "object" then E.setMode("object") end
    if kind ~= "empty" then say("Tab changes its shape, Ctrl+Tab paints on it, Shift+A adds more") end
  end
  return spr
end

local thumbs = {}
function X.thumb(id, w, h, color)
  local key = id .. ":" .. w .. "x" .. h .. ":" .. tostring(color)
  if not thumbs[key] then
    local kit = color and plainKit(id, color) or X.readyKit(id)
    thumbs[key] = Image(X.drawKit(kit, { w = w, h = h, yaw = math.rad(32), pitch = math.rad(20), tight = true, zoom = color and 0.8 or 0.95 }, 0))
  end
  return thumbs[key]
end

function Panel.newModelDialog()
  local CW, CH, GAP, TOP = 58, 62, 2, 13
  local W, H = 8 * CW + 7 * GAP + 4, 2 * (CH + TOP) + 16
  local cards = {}
  for i, m in ipairs(X.READY) do cards[#cards+1] = { id = m.id, name = m.name, tip = m.tip, ready = true, x = 2 + (i - 1) * (CW + GAP), y = TOP } end
  for i, p in ipairs(PLAIN) do
    cards[#cards+1] = { id = p[1], name = p[2], x = 2 + (i - 1) * (CW + GAP), y = TOP * 2 + CH,
      tip = p[1] == "empty" and "no shape yet, only the texture" or "a plain " .. p[1] .. " to model from" }
  end
  local d, hover, picked
  local sel = cards[9]
  for _, c in ipairs(cards) do if c.id == prefs.startModel then sel = c end end
  local base = Color { r = 180, g = 170, b = 150 }
  local function at(x, y) for _, c in ipairs(cards) do if x >= c.x and x < c.x + CW and y >= c.y and y < c.y + CH then return c end end end
  d = Dialog { title = "New 3D Model" }
  d:canvas { id = "view", width = W, height = H, autoscaling = true,
    onpaint = function(ev)
      local gc, T = ev.context, E.T
      if not T.text then return end
      gc.antialias = false
      gc.color = T.face
      gc:fillRect(Rectangle(0, 0, W, H))
      drawText(gc, "Ready models: click one and paint on it", 4, 2, T.heading)
      drawText(gc, "Plain shapes to model from", 4, TOP + CH + 2, T.heading)
      for _, c in ipairs(cards) do
        local mark = c == hover or c == sel
        gc.color = mark and T.selected or T.border
        gc:fillRect(Rectangle(c.x, c.y, CW, CH))
        gc.color = c == hover and T.menuHotFace or T.editorFace
        gc:fillRect(Rectangle(c.x + 1, c.y + 1, CW - 2, CH - 2))
        if c.id ~= "empty" then gc:drawImage(X.thumb(c.id, CW - 2, CH - 14, not c.ready and base.rgbaPixel or nil), c.x + 1, c.y + 1) end
        gc.color = c == sel and T.selected or T.menuFace
        gc:fillRect(Rectangle(c.x + 1, c.y + CH - 12, CW - 2, 11))
        local tw = gc:measureText(c.name).width
        drawText(gc, c.name, c.x + (CW - tw) // 2, c.y + CH - 11, c == sel and T.btnSelText or T.menuText)
      end
      local c = hover or sel
      drawText(gc, c.name .. ": " .. c.tip, 4, H - 11, T.text)
    end,
    onmousemove = function(ev)
      local c = at(ev.x, ev.y)
      if c ~= hover then hover = c; d:repaint() end
    end,
    onmouseup = function(ev)
      local c = at(ev.x, ev.y)
      if c and ev.button == MouseButton.LEFT then picked = c; d:close() end
    end,
  }
  d:check { id = "walk", label = "Ready models", text = "Character and Animal come with a walk (8 frames)", selected = prefs.startWalk == true }
  d:number { id = "size", label = "Plain shapes", text = tostring(prefs.startSize or 16), decimals = 0 }
  d:color { id = "color", color = base, onchange = function() base = d.data.color; d:repaint() end }
  d:combobox { id = "tex", label = "Texture", option = "64x64", options = { "32x32", "64x64", "128x128", "256x256" } }
  d:button { id = "ok", text = "Create", focus = true }
  d:button { id = "sprite", text = "Make 3D from a Sprite..." }
  d:button { id = "cancel", text = "Cancel" }
  if not E.T.text then pcall(Panel._loadTheme) end
  X.showWithCanvas(d)
  local data = d.data or {}
  if data.sprite then X.spriteDialog(); return end
  if not picked and not data.ok then return end
  picked = picked or sel
  prefs.startWalk = data.walk == true
  if picked.ready then X.readyModel(picked.id, data.walk); return end
  local size = max(1, floor(tonumber(data.size) or 16))
  prefs.startSize = size
  X.plainModel(picked.id, size, tonumber((data.tex or "64"):match("^(%d+)")) or 64, data.color and data.color.rgbaPixel or base.rgbaPixel)
end

-------------------------------------------------------------------------------
-- Add menu: the shape used last on top (Enter = that one at once), ready
-- models, a sprite. Shift+A opens it at the mouse.
-------------------------------------------------------------------------------
local items0 = X.menuItems0
function X.menuItems0(name)
  local items = items0(name)
  if name ~= "add" then return items end
  for i, it in ipairs(items) do
    if it == "-" then break end
    it.key = nil
    local run = it.action
    local word = it.text:match("^%a+")
    it.action = function() prefs.lastShape = word; run() end
    if word == (prefs.lastShape or "Cube") and i > 1 then table.remove(items, i); table.insert(items, 1, it) end
  end
  items[1].key = "Shift+A Enter"
  return items
end

function X.addMenuAtMouse()
  local S = E.S()
  local x, y = S.mouse and S.mouse.x or 60, S.mouse and S.mouse.y or 60
  E.openMenu("add", x - 30, y - 10)
  S.menu.float, S.menu.sel = true, 1
end

X.onKey(function(k, shift, ctrl, alt)
  local S = E.S()
  if k == "a" and shift and not ctrl and not alt and (S.mode == "object" or S.mode == "edit") then X.addMenuAtMouse(); return true end
end)

X.menuAdd("add", function()
  return { { text = "Ready Models", sub = "ready" },
    { text = "From a Sprite...", action = X.spriteDialog, tip = X.MENU_TIPS["Make 3D from"] }, "-" }
end, { before = "Size:" })
X.menuAdd("ready", function()
  local out = {}
  for _, m in ipairs(X.READY) do
    out[#out+1] = { text = m.name, tip = m.name .. ": " .. m.tip, action = function() X.kitInsert(X.readyKit(m.id, false, E.S().gap), "Add " .. m.name) end }
  end
  return out
end)
X.menuAdd("main", { { text = "Make 3D from a Sprite...", action = X.spriteDialog } }, { after = "New 3D Model" })
X.MENU_TIPS["New 3D Model"] = "Characters, a chest, a sword, a plain cube: click a picture and start painting"
X.MENU_TIPS["Make 3D from"] = "Gives a pixel drawing a thickness: the front shows it pixel by pixel, the sides take the colors of its edge"
X.FIND_WORDS["New 3D Model"] = "ready template character humanoid animal dog tree house sword chest car potion start"
X.FIND_WORDS["Make 3D from"] = "extrude drawing picture image item voxel thick depth puffy inflate layers"
X.FIND_WORDS["From a Sprite"] = X.FIND_WORDS["Make 3D from"]
X.FIND_WORDS["Character"] = "ready model person human humanoid player"
X.FIND_WORDS["Animal"] = "ready model dog cat horse"
for _, n in ipairs({ "Tree", "House", "Sword", "Chest", "Car", "Potion" }) do X.FIND_WORDS[n] = "ready model" end

-------------------------------------------------------------------------------
-- the empty page and the first steps
-------------------------------------------------------------------------------
-- (asked on every paint: the sprite is only looked at again when it changed)
local looked = {}
local function hasDrawing(spr)
  local ok, n = pcall(function() return spr.undoHistory.undoSteps end)
  local key = spr.id .. ":" .. (ok and n or 0) .. ":" .. #spr.cels
  if looked.key ~= key then
    looked.key, looked.yes = key, false
    for _, c in ipairs(spr.cels) do
      local okc, empty = pcall(function() return c.image:isEmpty() end)
      if not okc or not empty then looked.yes = true break end
    end
  end
  return looked.yes
end

function X.emptyRows()
  local spr = app.sprite
  local rows = {}
  local drawn = spr and hasDrawing(spr)
  local name = spr and app.fs.fileTitle(spr.filename or "") or ""
  if name == "" then name = "the open sprite" end
  if drawn then
    rows[#rows+1] = { "Make 3D from This Sprite...", name .. " gets a thickness; the original stays as it is", X.spriteDialog }
  end
  rows[#rows+1] = { "New 3D Model...", "a character, a chest, a sword or a plain cube, ready to paint on", function() Panel.newModelDialog() end }
  if spr then rows[#rows+1] = { "Use This Sprite as Texture...", name .. " is wrapped around a cube", E.convertSprite } end
  rows[#rows+1] = { "Import OBJ...", "a model from Blender, Blockbench and others", function() Panel.importOBJ() end }
  local _, _, vw = E.viewport()
  return rows, vw < 300 and "Paint right on a 3D model" or "Paint right on a 3D model with your brushes, palette and layers"
end

X.STEPS = {
  { "orbit", "Look around: drag with the right mouse button" },
  { "paint", "Paint right on the model (Ctrl+Tab)", function() E.setMode("paint") end },
  { "add", "Add a shape (Shift+A)", function() if E.S().mode ~= "object" then E.setMode("object") end; X.addMenuAtMouse() end },
  { "edit", "Change its form in Edit Mode (Tab)", function() E.setMode("edit") end },
  { "render", "Turn it into game sprites (" .. X.K.render .. ")", function() X.renderSprites() end },
  { "find", "Looking for something? " .. X.K.find .. " finds any command", function() X.openFind() end },
}

X.start = { pictures = pictures, readEntry = readEntry, layout = layout, solidOf = solidOf, freeSpot = freeSpot, backgroundOf = backgroundOf, rects = rects }
end
