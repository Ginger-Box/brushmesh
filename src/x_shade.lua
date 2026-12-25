-- Shade for Me: light, dark corners and bright edges as clean pixel-art steps,
-- on a paint layer "Shading" of every object (tag "shade", see x_layers.lua).
-- Running it again replaces that layer's pixels; its opacity, place and name
-- stay as the user left them.
--
-- For other modules: X.shadeModel(opts) -> number of objects, seconds
--   opts: see DEFAULT below (missing fields = the saved settings).

return function(X)
  local E, M, R = X.E, X.M, X.R
  local say = E.say
  local floor, abs, max, min, sqrt = math.floor, math.abs, math.max, math.min, math.sqrt
  local function st8() return E.S() end

  local LIGHTS = { "Top left", "Top right", "From the front", "From above", "As in the view now", "The scene's sun" }
  local COLORS = { "See-through (stays right when you repaint)", "Richer shades of your colors", "Only colors of the palette" }
  local WHO = { "Whole model", "Selected objects" }
  local CORNERS = { "Off", "Light", "Strong" }
  local DEFAULT = {
    light = LIGHTS[1], tones = 3, strength = 45, corners = CORNERS[2], size = 2, edges = true, dither = false,
    round = true, ground = false, colors = COLORS[1], who = WHO[1], flatView = true,
  }
  X.SHADE = { LIGHTS = LIGHTS, COLORS = COLORS, WHO = WHO, CORNERS = CORNERS, DEFAULT = DEFAULT }
  -- { name, what it sets }
  local LOOKS = {
    { "Clean (3 tones)", { tones = 3, strength = 45, corners = CORNERS[2], size = 2, edges = true, dither = false } },
    { "Bold (2 tones)", { tones = 2, strength = 45, corners = CORNERS[2], size = 2, edges = false, dither = false } },
    { "Rich (4 tones, dithered)", { tones = 4, strength = 55, corners = CORNERS[3], size = 3, edges = true, dither = true } },
    { "Soft (3 tones, faint)", { tones = 3, strength = 25, corners = CORNERS[2], size = 2, edges = false, dither = false } },
    { "Only corners and edges", { tones = 1, strength = 45, corners = CORNERS[3], size = 3, edges = true, dither = false } },
  }
  X.SHADE.LOOKS = LOOKS

  local function options(o)
    local out, saved = {}, X.prefs.shade or {}
    for k, v in pairs(DEFAULT) do
      out[k] = v
      if type(saved[k]) == type(v) then out[k] = saved[k] end
      if o and o[k] ~= nil then out[k] = o[k] end
    end
    out.tones = max(1, min(5, floor(out.tones)))
    out.size = max(1, min(8, floor(out.size)))
    return out
  end

  local function unit(x, y, z)
    local l = sqrt(x * x + y * y + z * z)
    if l < 1e-9 then return 0, 1, 0 end
    return x / l, y / l, z / l
  end

  local function lightDir(o)
    local S = st8()
    local k = o.light
    local sc = X.sceneProps()
    if k == LIGHTS[6] then local d = X.sunDir(sc); return unit(d[1], d[2], d[3]) end
    if k == LIGHTS[2] then return unit(0.5, 1, 0.3) end
    if k == LIGHTS[3] then return unit(-0.15, 0.6, 1) end
    if k == LIGHTS[4] then return unit(-0.12, 1, 0.08) end
    if k == LIGHTS[5] then
      local V = R.setup(S.cam, 64, 64)
      return unit(-0.4 * V.r[1] + 0.8 * V.u[1] - 0.45 * V.f[1], -0.4 * V.r[2] + 0.8 * V.u[2] - 0.45 * V.f[2],
        -0.4 * V.r[3] + 0.8 * V.u[3] - 0.45 * V.f[3])
    end
    return unit(-0.5, 1, 0.3)
  end

  -----------------------------------------------------------------------------
  -- 1. every texel of an object: where it is and which way it faces
  -----------------------------------------------------------------------------
  local COS_ROUND = math.cos(math.rad(50))
  local COS_EDGE = math.cos(math.rad(35))

  -- normals, corner normals of round parts, and who is across each edge
  local function surfaces(mesh, hid)
    local N, C, byVert, byEdge = {}, {}, {}, {}
    for fi, f in ipairs(mesh.faces) do
      if not hid[f.o] then
        N[fi], C[fi] = M.faceNormal(mesh, f), M.faceCenter(mesh, f)
        local n = #f.v
        for k, vi in ipairs(f.v) do
          local t = byVert[vi]
          if t then t[#t+1] = fi else byVert[vi] = { fi } end
          local key = M.ekey(vi, f.v[k % n + 1])
          local e = byEdge[key]
          if e then e[#e+1] = fi else byEdge[key] = { fi } end
        end
      end
    end
    return { N = N, C = C, byVert = byVert, byEdge = byEdge }
  end

  -- texels of one object as flat lists. A texel whose middle lies in a face
  -- belongs to it; one on a slanted border to the first face that touches it.
  local function gather(mesh, sf, oi, W, H)
    local G = { n = 0, ti = {}, fi = {}, x = {}, y = {}, z = {}, nx = {}, ny = {}, nz = {}, faces = {}, edges = {} }
    local taken, weak = {}, {}
    local function add(ti, fi, fr, cx, cy, corners, uv)
      local i = G.n + 1
      G.n = i
      -- (M.frameToWorld without the table)
      local du, dv = cx - fr.U0[1], cy - fr.U0[2]
      local a, b = (du * fr.dv2 - fr.du2 * dv) / fr.det, (fr.du1 * dv - du * fr.dv1) / fr.det
      local P0, e1, e2 = fr.P0, fr.e1, fr.e2
      G.ti[i], G.fi[i] = ti, fi
      G.x[i], G.y[i], G.z[i] = P0[1] + e1[1]*a + e2[1]*b, P0[2] + e1[2]*a + e2[2]*b, P0[3] + e1[3]*a + e2[3]*b
      if corners then
        -- blended between the corners (Wachspress weights: no fold on quads)
        local n = #uv
        local ar, sx, sy, sz = {}, 0, 0, 0
        for k = 1, n do
          local p, q = uv[k], uv[k % n + 1]
          ar[k] = max(0.02, abs((p[1] - cx) * (q[2] - cy) - (q[1] - cx) * (p[2] - cy)))
        end
        for k = 1, n do
          local w = corners.area[k] / (ar[k] * ar[(k - 2) % n + 1])
          local c = corners[k]
          sx, sy, sz = sx + c[1] * w, sy + c[2] * w, sz + c[3] * w
        end
        G.nx[i], G.ny[i], G.nz[i] = unit(sx, sy, sz)
      end
      taken[ti] = true
    end
    for fi, f in ipairs(mesh.faces) do
      local fr = f.o == oi and f.uv and #f.uv == #f.v and sf.N[fi] and M.faceFrame(mesh, f)
      if fr then
        local n, N, uv = #f.v, sf.N[fi], f.uv
        -- corners of round parts
        local corners, bent = { area = {} }, false
        for k, vi in ipairs(f.v) do
          local x, y, z = 0, 0, 0
          for _, gi in ipairs(sf.byVert[vi]) do
            local m = sf.N[gi]
            if mesh.faces[gi].o == oi and m[1]*N[1] + m[2]*N[2] + m[3]*N[3] >= COS_ROUND then x, y, z = x + m[1], y + m[2], z + m[3] end
          end
          x, y, z = unit(x, y, z)
          if x*N[1] + y*N[2] + z*N[3] < 0.999 then bent = true end
          corners[k] = { x, y, z }
          local p, q, r = uv[(k - 2) % n + 1], uv[k], uv[k % n + 1]
          corners.area[k] = abs((q[1] - p[1]) * (r[2] - p[2]) - (r[1] - p[1]) * (q[2] - p[2]))
        end
        if not bent then corners = nil end
        G.faces[#G.faces+1] = fi
        for _, r in ipairs(M.faceCover(f)) do
          if r.y >= 0 and r.y < H then
            for x = max(0, r.x), min(W, r.x + r.w) - 1 do
              local cx, cy = x + 0.5, r.y + 0.5
              local pos, neg = false, false
              for k = 1, n do
                local p, q = uv[k], uv[k % n + 1]
                local c = (q[1] - p[1]) * (cy - p[2]) - (q[2] - p[2]) * (cx - p[1])
                if c > 1e-6 then pos = true elseif c < -1e-6 then neg = true end
              end
              if pos and neg then weak[#weak+1] = { r.y * W + x, fi, fr, cx, cy, corners, uv }
              else add(r.y * W + x, fi, fr, cx, cy, corners, uv) end
            end
          end
        end
      end
    end
    for _, w in ipairs(weak) do if not taken[w[1]] then add(w[1], w[2], w[3], w[4], w[5], w[6], w[7]) end end
    -- outward edges of each face, as lines on the texture
    for _, fi in ipairs(G.faces) do
      local f = mesh.faces[fi]
      local n, N, C, list = #f.v, sf.N[fi], sf.C[fi], {}
      for k = 1, n do
        local a, b = f.uv[k], f.uv[k % n + 1]
        local dx, dy = b[1] - a[1], b[2] - a[2]
        local len = sqrt(dx * dx + dy * dy)
        for _, gi in ipairs(len > 0.5 and sf.byEdge[M.ekey(f.v[k], f.v[k % n + 1])] or {}) do
          local m = sf.N[gi]
          local cos = m[1]*N[1] + m[2]*N[2] + m[3]*N[3]
          if gi ~= fi and mesh.faces[gi].o == oi and cos < COS_EDGE then
            local c = sf.C[gi]
            local deep = 0
            for _, p in ipairs(f.uv) do deep = max(deep, abs((p[1] - a[1]) * dy - (p[2] - a[2]) * dx) / len) end
            -- (a bright line on a sliver would cover all of it)
            if deep >= 3.5 and (c[1] - C[1]) * N[1] + (c[2] - C[2]) * N[2] + (c[3] - C[3]) * N[3] < -1e-3 then
              list[#list+1] = { gi = gi, cos = cos, ax = a[1], ay = a[2], dx = dx / len, dy = dy / len, len = len }
            end
          end
        end
      end
      if #list > 0 then G.edges[fi] = list end
    end
    return G
  end

  -----------------------------------------------------------------------------
  -- 2. corners and contacts. A ball lies on the texel; the deeper something
  -- reaches into it, the darker. No random rays, so no noise.
  -----------------------------------------------------------------------------
  local function closest(px, py, pz, t)   -- squared distance to a triangle, and the way back from it
    local a, ab, ac = t.a, t.ab, t.ac
    local apx, apy, apz = px - a[1], py - a[2], pz - a[3]
    local d1 = ab[1]*apx + ab[2]*apy + ab[3]*apz
    local d2 = ac[1]*apx + ac[2]*apy + ac[3]*apz
    local v, w
    if d1 <= 0 and d2 <= 0 then v, w = 0, 0
    else
      local d3, d4 = d1 - t.abab, d2 - t.abac
      if d3 >= 0 and d4 <= d3 then v, w = 1, 0
      else
        local d5, d6 = d1 - t.abac, d2 - t.acac
        local vc = d1 * d4 - d3 * d2
        if vc <= 0 and d1 >= 0 and d3 <= 0 then v, w = d1 / (d1 - d3), 0
        elseif d6 >= 0 and d5 <= d6 then v, w = 0, 1
        else
          local vb = d5 * d2 - d1 * d6
          if vb <= 0 and d2 >= 0 and d6 <= 0 then v, w = 0, d2 / (d2 - d6)
          else
            local va = d3 * d6 - d5 * d4
            if va <= 0 and d4 - d3 >= 0 and d5 - d6 >= 0 then w = (d4 - d3) / ((d4 - d3) + (d5 - d6)); v = 1 - w
            else local s = 1 / (va + vb + vc); v, w = vb * s, vc * s end
          end
        end
      end
    end
    local x, y, z = apx - ab[1]*v - ac[1]*w, apy - ab[2]*v - ac[2]*w, apz - ab[3]*v - ac[3]*w
    return x*x + y*y + z*z, x, y, z
  end

  local function triangles(mesh, sf, ground)
    local T = {}
    local function tri(p, q, r, n, key, fi)
      local ab, ac = { q[1]-p[1], q[2]-p[2], q[3]-p[3] }, { r[1]-p[1], r[2]-p[2], r[3]-p[3] }
      T[#T+1] = { a = p, ab = ab, ac = ac, n = n, key = key, fi = fi, v = { p, q, r },
        abab = ab[1]^2 + ab[2]^2 + ab[3]^2, acac = ac[1]^2 + ac[2]^2 + ac[3]^2, abac = ab[1]*ac[1] + ab[2]*ac[2] + ab[3]*ac[3],
        x0 = min(p[1], q[1], r[1]), y0 = min(p[2], q[2], r[2]), z0 = min(p[3], q[3], r[3]),
        x1 = max(p[1], q[1], r[1]), y1 = max(p[2], q[2], r[2]), z1 = max(p[3], q[3], r[3]) }
    end
    for fi, f in ipairs(mesh.faces) do
      local n = sf.N[fi]
      if n then
        -- one wall counts once, however many faces it has
        local key = (floor(n[1] * 3 + 3.5) * 7 + floor(n[2] * 3 + 3.5)) * 7 + floor(n[3] * 3 + 3.5)
        for k = 2, #f.v - 1 do tri(mesh.verts[f.v[1]], mesh.verts[f.v[k]], mesh.verts[f.v[k + 1]], n, key, fi) end
      end
    end
    if ground then
      local y, a, b = ground, { -1e4, ground, -1e4 }, { -1e4, ground, 1e4 }
      local c, d = { 1e4, y, 1e4 }, { 1e4, y, -1e4 }
      tri(a, b, c, { 0, 1, 0 }, -1, 0); tri(a, c, d, { 0, 1, 0 }, -1, 0)
    end
    return T
  end

  local function occlusion(G, mesh, sf, T, r)
    local occ = {}
    local near, contact = {}, {}
    for _, fi in ipairs(G.faces) do
      local f, n = mesh.faces[fi], sf.N[fi]
      local p0 = mesh.verts[f.v[1]]
      local x0, y0, z0, x1, y1, z1 = math.huge, math.huge, math.huge, -math.huge, -math.huge, -math.huge
      for _, vi in ipairs(f.v) do
        local p = mesh.verts[vi]
        x0, y0, z0 = min(x0, p[1]), min(y0, p[2]), min(z0, p[3]); x1, y1, z1 = max(x1, p[1]), max(y1, p[2]), max(z1, p[3])
      end
      local reach, list, touch = 2 * r, {}, {}
      for _, t in ipairs(T) do
        if t.fi ~= fi and t.x0 < x1 + reach and t.x1 > x0 - reach and t.y0 < y1 + reach and t.y1 > y0 - reach
          and t.z0 < z1 + reach and t.z1 > z0 - reach then
          local hi, lo = -math.huge, math.huge
          for _, v in ipairs(t.v) do
            local d = (v[1] - p0[1]) * n[1] + (v[2] - p0[2]) * n[2] + (v[3] - p0[3]) * n[3]
            hi, lo = max(hi, d), min(lo, d)
          end
          if hi > 0.05 and lo < reach then list[#list+1] = t end
          if abs(hi) < 0.6 and abs(lo) < 0.6 and t.n[1]*n[1] + t.n[2]*n[2] + t.n[3]*n[3] < -0.9 then touch[#touch+1] = t end
        end
      end
      near[fi], contact[fi] = #list > 0 and list or nil, #touch > 0 and touch or nil
    end
    local rr = r * r
    for i = 1, G.n do
      local fi = G.fi[i]
      local list, touch = near[fi], contact[fi]
      if list or touch then
        local n = sf.N[fi]
        local px, py, pz = G.x[i], G.y[i], G.z[i]
        local o = 0
        if list then
          local x, y, z = px + n[1] * r, py + n[2] * r, pz + n[3] * r
          local best
          for k = 1, #list do
            local t = list[k]
            local dx = x < t.x0 and t.x0 - x or x > t.x1 and x - t.x1 or 0
            local dy = y < t.y0 and t.y0 - y or y > t.y1 and y - t.y1 or 0
            local dz = z < t.z0 and t.z0 - z or z > t.z1 and z - t.z1 or 0
            if dx*dx + dy*dy + dz*dz < rr then
              local d, vx, vy, vz = closest(x, y, z, t)
              if d < rr then
                d = sqrt(d)
                best = best or {}
                local b = best[t.key]
                if not b or d < b.d then
                  local l = max(d, 1e-6)
                  best[t.key] = { d = d, x = vx / l, y = vy / l, z = vz / l }
                end
              end
            end
          end
          if best then
            -- the nearest wall, and others only from another side: the two
            -- faces at one edge are not two walls
            local a
            for _, b in pairs(best) do if not a or b.d < a.d then a = b end end
            local second = r
            for _, b in pairs(best) do
              if b.d < second and a.x*b.x + a.y*b.y + a.z*b.z < 0.5 then second = b.d end
            end
            o = 1 - a.d / r * (second / r)
          end
        end
        for k = 1, touch and #touch or 0 do if closest(px, py, pz, touch[k]) < 0.36 then o = 1; break end end
        if o > 0 then occ[i] = o end
      end
    end
    return occ
  end

  -----------------------------------------------------------------------------
  -- 3. light and corners -> a tone per texel. 0 = the painted color, below
  -- darker, 1 = the bright edge
  -----------------------------------------------------------------------------
  local function tones(G, sf, occ, o, W)
    local lx, ly, lz = lightDir(o)
    local N, last = o.tones, o.tones - 1
    local function litOf(n) return floor((0.5 + 0.5 * (n[1]*lx + n[2]*ly + n[3]*lz)) * 1e5 + 0.5) / 1e5 end
    local L = {}
    for fi, n in pairs(sf.N) do L[fi] = litOf(n) end
    -- which edges get the light line: only the brighter side of each
    local lines = {}
    if o.edges then
      for fi, list in pairs(G.edges) do
        for _, e in ipairs(list) do
          local a, b = L[fi], L[e.gi]
          local ya, yb = sf.N[fi][2], sf.N[e.gi][2]
          local mine = a > b + 1e-4 or (abs(a - b) <= 1e-4 and (ya > yb + 1e-4 or (abs(ya - yb) <= 1e-4 and fi < e.gi)))
          -- (edges inside a round part are not there for the eye)
          -- the edge itself has to look toward the light
          local n, m = sf.N[fi], sf.N[e.gi]
          local x, y, z = unit(n[1] + m[1], n[2] + m[2], n[3] + m[3])
          if mine and 0.5 + 0.5 * (x*lx + y*ly + z*lz) >= 0.5 and (not o.round or e.cos < COS_ROUND) then lines[fi] = lines[fi] or {}; table.insert(lines[fi], e) end
        end
      end
    end
    local corner = o.corners == CORNERS[1] and 0 or o.corners == CORNERS[2] and 1 or 2
    local val, cnt, dark, lit = {}, {}, {}, {}
    for i = 1, G.n do
      local ti, fi = G.ti[i], G.fi[i]
      local l = L[fi]
      if o.round and G.nx[i] then l = 0.5 + 0.5 * (G.nx[i]*lx + G.ny[i]*ly + G.nz[i]*lz) end
      val[ti], cnt[ti] = (val[ti] or 0) + l, (cnt[ti] or 0) + 1
      if occ[i] then dark[ti] = max(dark[ti] or 0, occ[i]) end
      if lines[fi] then
        local cx, cy = ti % W + 0.5, ti // W + 0.5
        for _, e in ipairs(lines[fi]) do
          local px, py = cx - e.ax, cy - e.ay
          local along = px * e.dx + py * e.dy
          if along > -0.5 and along < e.len + 0.5 and abs(px * e.dy - py * e.dx) < 0.7 then lit[ti] = true; break end
        end
      end
    end
    -- checkered only where a tone fades into the next, never on flat sides
    local fades = {}
    if o.dither then for i = 1, G.n do if o.round and G.nx[i] then fades[G.ti[i]] = true end end end
    local out = {}
    for ti, v in pairs(val) do
      local odd = (ti % W + ti // W) % 2 == 0
      local t = v / cnt[ti] * N
      if fades[ti] and N > 1 then t = t + (odd and 0.14 or -0.14) end
      local lv = max(0, min(last, floor(t + 1e-6))) - last
      local d = corner > 0 and dark[ti]
      if d then
        if o.dither then d = d + (odd and 1 or -1) * 0.3 / o.size end
        if d > 0.72 and corner == 2 then lv = lv - 2 elseif d > 0.4 then lv = lv - 1 end
      end
      if lit[ti] and (dark[ti] or 0) < 0.25 then lv = lv + 1 end
      out[ti] = max(lv, -last - 1)          -- corners may go one tone below the darkest side
    end
    return out
  end

  -- how much light each tone has
  local function shadeOf(lv, o)
    local k = o.strength / 100
    if lv > 0 then return 1 + 0.4 * k end
    local d = max(1, o.tones - 1)
    if lv >= -d then return 1 + lv * k / d end
    return max(0.12, (1 - k) * 0.78)
  end

  -- pixels of the shading layer for one object: under = the paint below it
  local function colorize(tone, under, o, match)
    local W, H = under.width, under.height
    local row, rows, blank = {}, {}, string.rep("\0", W * 4)
    local fmt = "<" .. string.rep("I4", W)
    local byRow = {}
    for ti, lv in pairs(tone) do
      if lv ~= 0 then
        local y = ti // W
        local t = byRow[y]
        if t then t[#t+1] = ti else byRow[y] = { ti } end
      end
    end
    local glass, made = {}, {}
    local pack = app.pixelColor.rgba
    local function q(v) return max(0, min(255, floor(v * 255 + 0.5))) end
    for y = 0, H - 1 do
      local t = byRow[y]
      if not t then rows[#rows+1] = blank
      else
        for x = 1, W do row[x] = 0 end
        for _, ti in ipairs(t) do
          local lv, x = tone[ti], ti % W
          local p = under:getPixel(x, y)
          if p >> 24 > 0 then            -- holes stay holes
            local c
            if o.colors == COLORS[1] then
              c = glass[lv]
              if not c then
                local s = shadeOf(lv, o)
                -- hard light: below the middle it multiplies, above it lightens
                if s < 1 then local d = 1 - s; c = pack(q((s - 0.03 * d) / 2), q((s - 0.10 * d) / 2), q((s + 0.16 * d) / 2))
                else local a = s - 1; c = pack(q(0.5 + a * 0.55), q(0.5 + a * 0.5), q(0.5 + a * 0.34)) end
                glass[lv] = c
              end
            else
              local key = (p & 0xffffff) * 32 + lv + 16
              c = made[key]
              if not c then
                local s = shadeOf(lv, o)
                if match then
                  local m = match(p, s)
                  c = m[1]
                  -- a step that would not show takes the next color of the ramp
                  if c == match(p, 1)[1] and m[3] > 0.2 then c = m[2] end
                else c = R.shadeColor(p, s) end
                c = c & 0xffffff | 0xff000000
                made[key] = c
              end
            end
            row[x + 1] = c
          end
        end
        rows[#rows+1] = string.pack(fmt, table.unpack(row, 1, W))
      end
    end
    local img = Image(W, H, ColorMode.RGB)
    img.bytes = table.concat(rows)
    return img
  end

  -----------------------------------------------------------------------------
  -- all together. `cache` keeps the slow parts while the settings change
  -----------------------------------------------------------------------------
  local function targets(o)
    local S = st8()
    local hid, list = E.hiddenSet(), {}
    local only = o.who == WHO[2] and (next(S.objSel) and S.objSel or { [S.active or 0] = true })
    for oi in ipairs(S.mesh.objects) do if not hid[oi] and (not only or only[oi]) then list[#list+1] = oi end end
    return list
  end

  local function work(o, cache)
    local S = st8()
    local W, H = S.sprite.width, S.sprite.height
    if not cache.sf then cache.sf, cache.G, cache.occ = surfaces(S.mesh, E.hiddenSet()), {}, {} end
    local r = o.size / 0.6
    if not cache.T or cache.ground ~= o.ground then
      local y
      if o.ground then
        for fi in pairs(cache.sf.N) do for _, vi in ipairs(S.mesh.faces[fi].v) do y = min(y or math.huge, S.mesh.verts[vi][2]) end end
      end
      cache.T, cache.ground, cache.occ = triangles(S.mesh, cache.sf, y), o.ground, {}
    end
    if cache.r ~= r then cache.r, cache.occ = r, {} end
    local list, out = targets(o), {}
    for _, oi in ipairs(list) do
      local G = cache.G[oi] or gather(S.mesh, cache.sf, oi, W, H)
      cache.G[oi] = G
      local occ = {}
      if o.corners ~= CORNERS[1] then
        occ = cache.occ[oi] or occlusion(G, S.mesh, cache.sf, cache.T, r)
        cache.occ[oi] = occ
      end
      if G.n > 0 then out[#out+1] = { oi = oi, tone = tones(G, cache.sf, occ, o, W) } end
    end
    return out
  end

  local function matcher(o)
    if o.colors ~= COLORS[3] then return nil end
    local P = st8().sprite.palettes[1]
    if X.blankPalette(P) then return nil end
    local pal = {}
    for i = 0, #P - 1 do
      local c = P:getColor(i)
      if c.alpha == 255 then pal[#pal+1] = { c.red, c.green, c.blue } end
    end
    return #pal > 1 and R.paletteMatcher(pal) or nil
  end

  local function blendOf(o) return o.colors == COLORS[1] and BlendMode.HARD_LIGHT or BlendMode.NORMAL end

  local function texelCount()
    local S, n, hid = st8(), 0, E.hiddenSet()
    for _, f in ipairs(S.mesh.faces) do
      if not hid[f.o] and f.uv then local r = M.uvRect(f); n = n + r.w * r.h end
    end
    return min(n, S.sprite.width * S.sprite.height * 2)
  end

  function X.shadeModel(opts, cache)
    local S = st8()
    local t0 = os.clock()
    local o = options(opts)
    local list = work(o, cache or {})
    if #list == 0 then return 0, 0 end
    for _, e in ipairs(list) do
      local l = X.taggedLayer(e.oi, "shade")
      if l and X.layerClosed(l) == "locked" then
        S.texPreview = nil
        error("layer \"" .. l.name .. "\" of " .. S.mesh.objects[e.oi].name .. " is locked: unlock it first", 0)
      end
    end
    local match, frames = matcher(o), S.sprite.frames
    local keep, active = app.layer, S.active
    S.texPreview = nil
    X.layerEdit("Shade for Me", function()
      for _, e in ipairs(list) do
        local layer = X.taggedLayer(e.oi, "shade")
        local imgs, byUnder, distinct = {}, {}, 0
        for i, fr in ipairs(frames) do
          local under = X.objTexture(e.oi, fr, layer)
          local key = under.bytes
          if not byUnder[key] then byUnder[key] = colorize(e.tone, under, o, match); distinct = distinct + 1 end
          imgs[i] = byUnder[key]
        end
        if not layer then
          layer = X.addPaintLayer(e.oi, "Shading", { tag = "shade", top = true, blend = blendOf(o), select = false })
        else
          if layer.blendMode ~= blendOf(o) then layer.blendMode = blendOf(o) end
          -- one picture per frame again, whatever was linked before
          for i = #layer.cels, 1, -1 do S.sprite:deleteCel(layer.cels[i]) end
          if not X.layerShown(layer) then X.showLayer(layer) end
        end
        for i, fr in ipairs(frames) do X.setCelImage(layer, fr, imgs[i]) end
        if distinct == 1 and #frames > 1 then
          -- the same on every frame: linked, so touching it up once is enough
          local all = {}
          for i = 1, #frames do all[i] = i end
          pcall(function()
            app.layer = layer
            app.range.layers = { layer }
            app.range.frames = all
            app.command.LinkCels()
            app.range:clear()
          end)
        end
      end
      if keep then pcall(function() app.layer = keep end) end
    end)
    S.lastLayer, S.syncedActive = app.layer, active
    S.layerSig = nil
    if o.flatView and S.shading then S.shading, S.shadeOff = false, S.sprite; E.sceneChanged() end
    return #list, os.clock() - t0
  end

  -- the view's own Shading was turned off for that model only
  X.on("attach", function()
    local S = st8()
    if S.shadeOff and S.shadeOff ~= S.sprite then S.shadeOff = nil; S.shading = true end
  end)

  -- a picture of the result on the model, nothing is written yet
  function X.shadePreview(opts, cache)
    local S = st8()
    local o = options(opts)
    local frame, match, pv = X.frameNow(), matcher(o), {}
    S.texPreview = nil
    for _, e in ipairs(work(o, cache)) do
      local layer = X.taggedLayer(e.oi, "shade")
      pv[S.mesh.objects[e.oi].uid] = { layer = layer, img = colorize(e.tone, X.objTexture(e.oi, frame, layer), o, match), blend = blendOf(o) }
    end
    S.texPreview = pv
    S.texDirty = true
    E.sceneChanged()
  end

  local function done(n, o)
    if n == 0 then say("Nothing visible to shade"); return end
    say("Shaded on the layer \"Shading\"" .. (n > 1 and " of " .. n .. " objects" or "")
      .. " - paint on it, dim it or delete it; Shading Look... changes it"
      .. (st8().shading and "" or " (the view's own Shade is off)"))
  end

  -- big textures: say so first, then work
  local function soon(fn)
    if texelCount() < 50000 then fn(); return end
    say("Shading a big texture, this takes a few seconds...")
    E.requestPaint()
    X.shadeTimer = Timer { interval = 0.1, ontick = E.safe(function()
      X.shadeTimer:stop()
      fn()
      E.requestPaint()
    end) }
    X.shadeTimer:start()
  end

  local function ready()
    if not E.needModel() then return false end
    local S = st8()
    if #S.mesh.objects == 0 then say("Nothing to shade yet: add a shape first"); return false end
    if app.sprite ~= S.sprite then say("Switch to the model's tab first", true); return false end
    return true
  end

  function X.shadeForMe()
    if not ready() then return end
    soon(function() done(X.shadeModel()) end)
  end

  function X.shadeDialog()
    if not ready() then return end
    local S = st8()
    local o, cache = options(), {}
    local hadShading, sprite = S.shading, S.sprite
    local slow, timer = 0, nil
    local d
    local function read()
      local v = d.data
      for k in pairs(DEFAULT) do if v[k] ~= nil then o[k] = v[k] end end
    end
    local function show()
      if st8() ~= S or S.sprite ~= sprite then return end
      local t = os.clock()
      if o.flatView then S.shading = false else S.shading = hadShading end
      X.shadePreview(o, cache)
      slow = os.clock() - t
    end
    local function changed()
      read()
      if not timer then return end
      -- while a slider moves, big textures wait until it rests
      timer:stop()
      if slow < 0.06 then E.safe(show)() else timer:start() end
    end
    d = Dialog { title = "Shading Look" }
    local names = { "Choose a look..." }
    for _, l in ipairs(LOOKS) do names[#names+1] = l[1] end
    d:combobox { id = "look", label = "Look", options = names, option = names[1], onchange = function()
      for _, l in ipairs(LOOKS) do
        if l[1] == d.data.look then
          for k, v in pairs(l[2]) do
            o[k] = v
            if type(v) == "boolean" then d:modify { id = k, selected = v }
            elseif type(v) == "number" then d:modify { id = k, value = v }
            else d:modify { id = k, option = v } end
          end
        end
      end
      changed()
    end }
    d:separator { text = "Light" }
    d:combobox { id = "light", label = "Light", options = LIGHTS, option = o.light, onchange = changed }
    d:slider { id = "tones", label = "Tones", min = 1, max = 5, value = o.tones, onchange = changed }
    d:slider { id = "strength", label = "Strength %", min = 10, max = 80, value = max(10, min(80, floor(o.strength))), onchange = changed }
    d:check { id = "round", label = "Round shapes", text = "smooth over their faces", selected = o.round, onclick = changed }
    d:check { id = "dither", label = "Dither", text = "checker between tones", selected = o.dither, onclick = changed }
    d:separator { text = "Corners and edges" }
    d:combobox { id = "corners", label = "Dark corners", options = CORNERS, option = o.corners, onchange = changed }
    d:slider { id = "size", label = "Their size (px)", min = 1, max = 8, value = o.size, onchange = changed }
    d:check { id = "ground", label = "Ground", text = "dark where the model stands", selected = o.ground, onclick = changed }
    d:check { id = "edges", label = "Edges", text = "a light line on them", selected = o.edges, onclick = changed }
    d:separator { text = "Result" }
    d:combobox { id = "colors", label = "Colors", options = COLORS, option = o.colors, onchange = changed }
    d:combobox { id = "who", label = "Shade", options = WHO, option = o.who, onchange = changed }
    d:check { id = "flatView", label = "View", text = "turn its own Shading off", selected = o.flatView, onclick = changed }
    d:button { id = "ok", text = "Shade", focus = true }
    d:button { id = "cancel", text = "Cancel" }
    timer = Timer { interval = 0.2, ontick = function() timer:stop(); E.safe(show)() end }
    E.safe(show)()
    d:show(); X.keysLost()
    timer:stop()
    timer = nil
    if st8() ~= S then return end
    S.texPreview, S.texDirty = nil, true
    S.shading = hadShading
    E.sceneChanged()
    if not d.data.ok or S.sprite ~= sprite then return end
    read()
    local keep = {}
    for k in pairs(DEFAULT) do keep[k] = o[k] end
    X.prefs.shade = keep
    done(X.shadeModel(o, cache))
  end

  -- no preview may stay behind on another model
  X.on("detach", function() local S = st8(); if S then S.texPreview = nil end end)

  local function items()
    return { { text = "Shade for Me", action = X.shadeForMe }, { text = "Shading Look...", action = X.shadeDialog } }
  end
  X.menuAdd("layer", function() local l = items(); table.insert(l, 1, "-"); return l end)
  X.menuAdd("brush", function() local l = items(); l[#l+1] = "-"; return l end, { before = "Base Color" })
  X.menuAdd("render", items, { after = "Snapshot" })
  X.menuAdd("context", function() return st8().mode == "paint" and { items()[1] } or {} end, { after = "Paint Layer" })
  X.MENU_TIPS["Shade for Me"] = "Light, dark corners and bright edges in clean steps, on a layer of their own over your painting"
  X.MENU_TIPS["Shading Look"] = "Light direction, tones, corners, edges and colors of Shade for Me, with a live preview"
  local words = "light lighting shadow shadows shading ambient occlusion ao corners edges highlight bake dither auto automatic"
  X.FIND_WORDS["Shade for Me"] = words
  X.FIND_WORDS["Shading Look"] = words .. " settings options preset"
end
