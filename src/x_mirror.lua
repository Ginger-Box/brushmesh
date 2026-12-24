-- Mirror (Shift+M / Shift+X): everything done to one side of an object also
-- happens on the other side.
--
-- Where the mirror stands is worked out per object, nobody has to set it up:
--   * the object has a twin on the other side ("Arm.L" / "Arm.R", or the same
--     shape across the middle): the twin follows;
--   * else the plane that most of the object's own faces mirror across: the
--     middle of the model (x = 0), else the object's own middle.
--
-- How the modeling operations are mirrored: the panel runs them through X.MM.
-- Here every one of them works on the selection together with its mirror image
-- (or once per side, when a side is a unit: merge, connect, bridge...), so
-- both sides keep their own texels and pixels. X.mirFinish then makes both
-- sides equal to the last bit; faces an operation cut differently on the two
-- sides are taken from the side that was edited.
return function(X)
  local M, R, E = X.M, X.R, X.E
  local floor, abs, max, min = math.floor, math.abs, math.max, math.min
  local ekey, edgeVerts, P = M.ekey, M.edgeVerts, M.poly
  local EK = 1048576
  local TOL, CELL = 0.01, 0.05
  local FAIL = "Mirror cannot keep both sides equal there, so nothing was changed. Turn Mirror off for this step"

  local function axisOf(S) return S.mirrorAxis or 1 end
  local function axisName(S) return axisOf(S) == 3 and "Z" or "X" end
  local function reflect(p, axis, c)
    local q = { p[1], p[2], p[3] }
    q[axis] = 2 * c - q[axis]
    return q
  end

  -----------------------------------------------------------------------------
  -- which face and vertex mirrors which
  -----------------------------------------------------------------------------
  -- objs = { [object] = true }. seeds: pairs known already, { {fi, gi, off} }.
  -- apart: two objects that mirror each other, nothing mirrors inside one.
  -- Result: v[vertex] = twin (itself: in the middle), f[face] = twin,
  -- off[face]: corner k lies opposite the twin's corner (off - k) % n + 1;
  -- flat[face]: lies in the mirror plane; score 0..1, full: all of it mirrors.
  local function pairUp(mesh, objs, axis, c, seeds, apart)
    local verts, faces = mesh.verts, mesh.faces
    local list, vf, he, used = {}, {}, {}, {}
    for fi, f in ipairs(faces) do
      if objs[f.o] then
        list[#list+1] = fi
        local n = #f.v
        for k = 1, n do
          local a = f.v[k]
          used[a] = true
          local l = vf[a]
          if l then l[#l+1] = fi else vf[a] = { fi } end
          local key = a * EK + f.v[k % n + 1]
          l = he[key]
          if l then l[#l+1] = fi else he[key] = { fi } end
        end
      end
    end
    local cells = {}
    local function cell(ix, iy, iz) return ((ix & 0x1FFFFF) << 42) | ((iy & 0x1FFFFF) << 21) | (iz & 0x1FFFFF) end
    for vi in pairs(used) do
      local p = verts[vi]
      local key = cell(floor(p[1] / CELL), floor(p[2] / CELL), floor(p[3] / CELL))
      local l = cells[key]
      if l then l[#l+1] = vi else cells[key] = { vi } end
    end
    local function near(vi, wi)
      local p, q = verts[vi], verts[wi]
      for k = 1, 3 do
        if abs((k == axis and 2 * c - p[k] or p[k]) - q[k]) > TOL then return false end
      end
      return true
    end
    local known = {}
    local function candidates(vi)
      local r = known[vi]
      if r then return r end
      r = {}
      local q = reflect(verts[vi], axis, c)
      for ix = floor((q[1] - TOL) / CELL), floor((q[1] + TOL) / CELL) do
        for iy = floor((q[2] - TOL) / CELL), floor((q[2] + TOL) / CELL) do
          for iz = floor((q[3] - TOL) / CELL), floor((q[3] + TOL) / CELL) do
            for _, wi in ipairs(cells[cell(ix, iy, iz)] or {}) do if near(vi, wi) then r[#r+1] = wi end end
          end
        end
      end
      table.sort(r)
      known[vi] = r
      return r
    end
    local tw, fp, off, queue, paired = {}, {}, {}, {}, 0
    local function try(fi, gi, o, ask)
      if fp[fi] or fp[gi] or (apart and faces[fi].o == faces[gi].o) then return false end
      local a, b = faces[fi].v, faces[gi].v
      local n = #a
      if #b ~= n then return false end
      for k = 1, n do
        local v, w = a[k], b[(o - k) % n + 1]
        if (tw[v] or w) ~= w or (tw[w] or v) ~= v or not near(v, w) then return false end
      end
      -- (a face onto itself: its own corners have to agree as well)
      if fi == gi then
        for k = 1, n do local j = (o - k) % n + 1; if a[(o - j) % n + 1] ~= a[k] then return false end end
      end
      if ask then return true end
      for k = 1, n do
        local v, w = a[k], b[(o - k) % n + 1]
        tw[v] = w; tw[w] = v
      end
      fp[fi], fp[gi], off[fi], off[gi] = gi, fi, o, o
      paired = paired + (fi == gi and 1 or 2)
      queue[#queue+1] = fi
      return true
    end
    -- from a pair on over its edges to the neighbours
    local function flood()
      while #queue > 0 do
        local fi = table.remove(queue)
        local a = faces[fi].v
        local n = #a
        for k = 1, n do
          local x, y = a[k], a[k % n + 1]
          for _, ni in ipairs(he[y * EK + x] or {}) do
            if not fp[ni] then
              local b = faces[ni].v
              local at
              for i = 1, #b do if b[i] == y and b[i % #b + 1] == x then at = i end end
              for _, gi in ipairs(at and he[tw[x] * EK + tw[y]] or {}) do
                if not fp[gi] and #faces[gi].v == #b then
                  local g = faces[gi].v
                  local j
                  for i = 1, #g do if g[i] == tw[x] and g[i % #g + 1] == tw[y] then j = i end end
                  -- b[at] = y lies opposite g[j + 1]
                  if try(ni, gi, (j + at - 1) % #b + 1) then break end
                end
              end
            end
          end
        end
      end
    end
    for _, s in ipairs(seeds or {}) do try(s[1], s[2], s[3]) end
    flood()
    local flat, un, flats = {}, {}, 0
    for _, fi in ipairs(list) do
      local lies = not apart
      for _, vi in ipairs(lies and faces[fi].v or {}) do if abs(verts[vi][axis] - c) > TOL then lies = false break end end
      if lies then flat[fi] = true end
    end
    -- first the faces with only one possible twin, then the rest (faces that
    -- lie on top of each other)
    for round = 1, 2 do
      for _, fi in ipairs(list) do
        if not fp[fi] and not flat[fi] then
          local a, n, bg, bo = faces[fi].v, 0, nil, nil
          for _, w in ipairs(candidates(a[1])) do
            for _, gi in ipairs(vf[w] or {}) do
              local g = faces[gi].v
              for j = 1, #g do
                if n < 3 - round and g[j] == w and try(fi, gi, j, true) then n = n + 1; bg, bo = gi, j end
              end
            end
          end
          if n == 1 then try(fi, bg, bo); flood() end
        end
      end
    end
    for _, fi in ipairs(list) do
      if not fp[fi] then
        if flat[fi] then
          flats = flats + 1
          for _, vi in ipairs(faces[fi].v) do tw[vi] = tw[vi] or vi end
        else un[#un+1] = fi end
      end
    end
    -- single corners of a side that is built differently
    if #un > 0 then
      for vi in pairs(used) do
        if not tw[vi] then
          local l = candidates(vi)
          if #l == 1 and not tw[l[1]] and #candidates(l[1]) == 1 and not apart then tw[vi] = l[1]; tw[l[1]] = vi end
        end
      end
    end
    return { v = tw, f = fp, off = off, flat = flat, un = un, list = list, paired = paired,
      score = #list > 0 and paired / #list or 0, full = paired > 0 and paired + flats == #list }
  end
  X.mirPair = pairUp

  -----------------------------------------------------------------------------
  -- where the mirror of an object stands
  -----------------------------------------------------------------------------
  local function bounds(mesh, oi) return M.bounds(mesh, M.objectVerts(mesh, { [oi] = true })) end

  -- the planes worth trying for an object on its own, best guess first
  local function planes(mesh, oi, axis)
    local out, seen = {}, {}
    local function put(c)
      if not c then return end
      c = floor(c * 1024 + 0.5) / 1024
      if not seen[c] then seen[c] = true; out[#out+1] = c end
    end
    put(0)
    -- most corners with the same height and depth have their middle there
    local a1, a2 = axis % 3 + 1, (axis + 1) % 3 + 1
    local rows, votes, best = {}, {}, nil
    for vi in pairs(M.objectVerts(mesh, { [oi] = true })) do
      local p = mesh.verts[vi]
      local key = (floor(p[a1] * 64 + 0.5) << 32) ~ (floor(p[a2] * 64 + 0.5) & 0xFFFFFFFF)
      local r = rows[key]
      if not r then rows[key] = { p[axis], p[axis] } else r[1] = min(r[1], p[axis]); r[2] = max(r[2], p[axis]) end
    end
    for _, r in pairs(rows) do
      if r[2] - r[1] > TOL then
        local m = floor((r[1] + r[2]) * 512 + 0.5) / 1024
        votes[m] = (votes[m] or 0) + 1
      end
    end
    for m, n in pairs(votes) do if not best or n > votes[best] or (n == votes[best] and abs(m) < abs(best)) then best = m end end
    put(best)
    local mn, mx = bounds(mesh, oi)
    if mn then put((mn[axis] + mx[axis]) / 2) end
    local o = mesh.objects[oi]
    if o.pivot then put(o.pivot[axis]) end
    return out
  end

  -- { axis, c (the plane), obj, twin (object) or nil, v, f, off, score, full }
  function X.mirInfo(oi)
    local S = E.S()
    if not S or not S.mesh then return nil end
    oi = oi or S.active
    local axis = axisOf(S)
    local cache = S.mirCache
    if not cache or cache.axis ~= axis or cache.rev ~= S.rev or cache.alone ~= S.mirrorAlone then
      cache = { axis = axis, rev = S.rev, alone = S.mirrorAlone }
      S.mirCache = cache
    end
    if cache[oi] then return cache[oi] end
    -- (an edit that runs: the model as it was before)
    local b = S.modal and S.modal.backup or S.slide and S.slide.backup
    local mesh = b and (b.mesh or b) or S.modal and S.modal.anim and S.modal.anim.rest or S.mesh
    local o = mesh.objects[oi]
    if not o then return nil end
    local mn, mx = bounds(mesh, oi)
    if not mn then return nil end
    local best
    local function own(i)
      local top
      for _, c in ipairs(planes(mesh, i, axis)) do
        local p = pairUp(mesh, { [i] = true }, axis, c)
        -- (away from the middle of the model it has to be more than chance)
        if (c == 0 or p.score >= 0.5) and p.score > (top and top.score + 1e-9 or 0) then top = p; p.c = c end
        if p.full then break end
      end
      return top
    end
    -- the same part on the other side of the model
    if not S.mirrorAlone then
      local named, name = nil, X.otherSide(o.name)
      for i, q in ipairs(mesh.objects) do if i ~= oi and name and q.name == name then named = i end end
      local function twin(i, c, want)
        local p = pairUp(mesh, { [oi] = true, [i] = true }, axis, c, nil, true)
        local n, all = 0, 0
        for _, fi in ipairs(p.list) do
          if mesh.faces[fi].o == oi then
            all = all + 1
            if p.f[fi] and mesh.faces[p.f[fi]].o == i then n = n + 1 end
          end
        end
        local cross = p.score > 0 and n / max(1, all) or 0
        if cross >= want and (not best or cross > best.score) then best = p; p.c, p.twin, p.score, p.full = c, i, cross, p.full and n == all end
      end
      local par = M.parentOf(mesh, oi)
      local pp = par and own(par)
      local tries = { 0, pp and pp.full and pp.c ~= 0 and pp.c or nil }
      if named then
        local a, b2 = bounds(mesh, named)
        if a then tries[#tries+1] = floor((mn[axis] + mx[axis] + a[axis] + b2[axis]) * 256 + 0.5) / 1024 end
        for _, c in ipairs(tries) do if not (best and best.full) then twin(named, c, 0.25) end end
      else
        for _, c in ipairs(tries) do
          if not best and (mn[axis] >= c - TOL or mx[axis] <= c + TOL) then
            for i in ipairs(mesh.objects) do
              local a, b2 = bounds(mesh, i)
              if i ~= oi and not best and a and abs(2 * c - a[axis] - mx[axis]) < TOL and abs(2 * c - b2[axis] - mn[axis]) < TOL then twin(i, c, 1) end
            end
          end
        end
      end
    end
    best = best or own(oi)
    if not best then
      best = { v = {}, f = {}, off = {}, flat = {}, un = {}, score = 0, full = false,
        c = (mn[axis] < 0 and mx[axis] > 0) and 0 or (mn[axis] + mx[axis]) / 2 }
    end
    best.axis, best.obj = axis, oi
    best.objs = { [oi] = true, [best.twin or oi] = true }
    best.nv, best.nf = #mesh.verts, #mesh.faces
    best.pos = {}
    for vi in pairs(M.objectVerts(mesh, best.objs)) do local p = mesh.verts[vi]; best.pos[vi] = { p[1], p[2], p[3] } end
    cache[oi] = best
    return best
  end

  -- one line about what the mirror does with this object
  function X.mirText(oi)
    local S = E.S()
    local info = oi and X.mirInfo(oi)
    if not info then return nil end
    local head = "Mirror " .. axisName(S) .. ": "
    local name = S.mesh.objects[oi].name
    if info.twin then
      local t = S.mesh.objects[info.twin]
      local l = S.mode == "paint" and X.activePaintLayer(info.twin)
      if l and not l.isEditable then return head .. t.name .. " is locked, it stays as it is" end
      return head .. (t and t.name or "the twin") .. (info.full and " follows" or " follows where both are equal")
    end
    if info.full then return head .. (info.c == 0 and "both sides" or "both sides of " .. name) end
    if info.score > 0 then return head .. "only the parts that have a twin" end
    return head .. name .. " has no equal sides (Mirror menu: Symmetrize)"
  end

  -----------------------------------------------------------------------------
  -- keeping hold of elements while an operation renumbers them
  -----------------------------------------------------------------------------
  local function index(list) local at = {} for i, v in ipairs(list) do at[v] = i end return at end

  -- sel = { verts, edges, faces } (each may be missing) -> function(mesh) that
  -- gives the same elements in the numbering of then
  local function hold(mesh, sel)
    local vs, es, fs = {}, {}, {}
    for vi in pairs(sel.verts or {}) do vs[#vs+1] = mesh.verts[vi] end
    for k in pairs(sel.edges or {}) do
      local a, b = edgeVerts(k)
      if mesh.verts[a] and mesh.verts[b] then es[#es+1] = { mesh.verts[a], mesh.verts[b] } end
    end
    for fi in pairs(sel.faces or {}) do
      local f = mesh.faces[fi]
      if f then
        local t = { f = f }
        for k, vi in ipairs(f.v) do t[k] = mesh.verts[vi] end
        fs[#fs+1] = t
      end
    end
    return function(m2)
      local out = { mode = sel.mode, verts = {}, edges = {}, faces = {} }
      local at = index(m2.verts)
      for _, v in ipairs(vs) do if at[v] then out.verts[at[v]] = true end end
      for _, e in ipairs(es) do if at[e[1]] and at[e[2]] then out.edges[ekey(at[e[1]], at[e[2]])] = true end end
      if #fs > 0 then
        local fat, lost = index(m2.faces), nil
        for _, t in ipairs(fs) do
          if fat[t.f] then out.faces[fat[t.f]] = true
          else lost = lost or {}; lost[#lost+1] = t end
        end
        if lost then   -- a new table for the same corners
          local byKey = {}
          local function key(ids) table.sort(ids); return table.concat(ids, ",") end
          for fi, f in ipairs(m2.faces) do byKey[key({ table.unpack(f.v) })] = fi end
          for _, t in ipairs(lost) do
            local ids = {}
            for k = 1, #t do ids[#ids+1] = at[t[k]] end
            local fi = #ids == #t and byKey[key(ids)]
            if fi then out.faces[fi] = true end
          end
        end
      end
      return out
    end
  end

  local function seedList(mesh, p)
    local s = {}
    for fi, gi in pairs(p.f) do
      if fi <= gi then s[#s+1] = { mesh.faces[fi], mesh.faces[gi], p.off[fi], #mesh.faces[fi].v } end
    end
    return s
  end
  local function seedIndex(mesh, seeds)
    local at, out = index(mesh.faces), {}
    for _, s in ipairs(seeds or {}) do
      local a, b = at[s[1]], at[s[2]]
      if a and b and #s[1].v == s[4] and #s[2].v == s[4] then out[#out+1] = { a, b, s[3] } end
    end
    table.sort(out, function(p, q) return p[1] < q[1] end)
    return out
  end

  -----------------------------------------------------------------------------
  -- a mirrored operation: start, finish
  -----------------------------------------------------------------------------
  local function twinsOf(sel, info)
    local out = { mode = sel.mode, verts = {}, edges = {}, faces = {} }
    for vi in pairs(sel.verts or {}) do if info.v[vi] then out.verts[info.v[vi]] = true end end
    for k in pairs(sel.edges or {}) do
      local a, b = edgeVerts(k)
      a, b = info.v[a], info.v[b]
      if a and b then out.edges[ekey(a, b)] = true end
    end
    for fi in pairs(sel.faces or {}) do if info.f[fi] then out.faces[info.f[fi]] = true end end
    return out
  end
  local KINDS = { "verts", "edges", "faces" }
  local function join(a, b)
    local out = { mode = a.mode, verts = {}, edges = {}, faces = {} }
    for _, kind in ipairs(KINDS) do
      for k in pairs(a[kind] or {}) do out[kind][k] = true end
      for k in pairs(b[kind] or {}) do out[kind][k] = true end
    end
    return out
  end

  -- nil: run the plain operation. ctx: info, sel, twin (selection), all (both),
  -- same (the selection is its own mirror image), lead (+1 / -1: the edited side)
  -- grows: the operation builds out of the faces, which a face lying on the
  -- mirror line itself can only do to one side
  local function begin(mesh, sel, grows)
    local S = E.S()
    if not (S and S.mesh == mesh and S.mode == "edit" and S.active) then return nil end
    S.mirPend, S.mirPost, S.mirFor, S.mirDone = nil, nil, nil, nil
    if not S.mirror then return nil end
    local info = X.mirInfo(S.active)
    if not info or info.score == 0 then return nil end
    local twin = twinsOf(sel, info)
    local same, any = true, false
    for _, kind in ipairs(KINDS) do
      for k in pairs(sel[kind] or {}) do if not twin[kind][k] then same = false end end
      if next(twin[kind]) then any = true end
    end
    if grows and info.full and not info.twin then
      for fi in pairs(sel.faces or {}) do
        if info.flat[fi] then error("Mirror cannot pull out a face that lies on the mirror line. Turn Mirror off for this step", 0) end
      end
    end
    if not any and next(sel.verts or sel.edges or sel.faces or {}) then return nil end
    local lead, seen = 1, false
    for vi in pairs(join({ mode = "vert", verts = sel.verts and M.selectedVerts(mesh, { mode = "vert", verts = sel.verts }) },
      { verts = join({ verts = sel.edges and M.selectedVerts(mesh, { mode = "edge", edges = sel.edges }) },
        { verts = sel.faces and M.selectedVerts(mesh, { mode = "face", faces = sel.faces }) }).verts }).verts) do
      local d = mesh.verts[vi][info.axis] - info.c
      if d > TOL then lead, seen = 1, true break elseif d < -TOL and not seen then lead, seen = -1, true end
    end
    return { info = info, sel = sel, twin = twin, all = join(sel, twin), same = same, lead = lead, mesh = mesh,
      seeds = seedList(mesh, info), axis = info.axis, c = info.c }
  end

  local function wide(filter, info)
    if not info.twin or not filter then return filter end
    return function(f) return f.o == info.obj or f.o == info.twin end
  end

  -- which side an element is on: 1 = the edited one, -1 = the other, 0 = middle
  local function sideOfFace(ctx, mesh, f)
    if ctx.info.twin then return f.o == ctx.info.twin and -1 or 1 end
    local pos, neg = false, false
    for _, vi in ipairs(f.v) do
      local d = (mesh.verts[vi][ctx.axis] - ctx.c) * ctx.lead
      if d > 1e-4 then pos = true elseif d < -1e-4 then neg = true end
    end
    return pos and neg and 0 or pos and 1 or neg and -1 or 0, not pos and not neg
  end
  local function vertSides(ctx, mesh)
    if not ctx.info.twin then
      return function(vi) local d = (mesh.verts[vi][ctx.axis] - ctx.c) * ctx.lead; return d > 1e-4 and 1 or d < -1e-4 and -1 or 0 end
    end
    local other = M.objectVerts(mesh, { [ctx.info.twin] = true })
    return function(vi) return other[vi] and -1 or 1 end
  end
  -- drops what lies on the other side (unless both sides were selected)
  local function leading(ctx, mesh, set, kind)
    if ctx.same and not ctx.info.twin or not set then return set end
    local out, side = {}, kind ~= "faces" and vertSides(ctx, mesh)
    for k in pairs(set) do
      if kind == "faces" then if sideOfFace(ctx, mesh, mesh.faces[k]) >= 0 then out[k] = true end
      elseif kind == "verts" then if side(k) >= 0 then out[k] = true end
      else local a, b = edgeVerts(k); if side(a) + side(b) >= 0 then out[k] = true end end
    end
    return out
  end

  -- makes the other side equal again where an operation cut it differently
  local function repair(mesh, ctx, p)
    local verts, axis, c, lead = mesh.verts, ctx.axis, ctx.c, ctx.lead
    local info = ctx.info
    local function d(vi) return (verts[vi][axis] - c) * lead end
    local gone, new, cuts, old = {}, {}, {}, {}
    local function remember(f)
      if f.uv and #f.uv == #f.v then
        local fr = M.faceFrame(mesh, f)
        if fr then
          local ids, uv = {}, {}
          for k, vi in ipairs(f.v) do local q = verts[vi]; ids[k] = { q[1], q[2], q[3] }; uv[k] = f.uv[k] end
          old[#old+1] = { fr = fr, n = M.faceNormal(mesh, f), p = verts[f.v[1]], c = M.faceCenter(mesh, f), pts = ids, uv = uv }
        end
      end
    end
    for _, fi in ipairs(p.un) do
      local f = mesh.faces[fi]
      local s = sideOfFace(ctx, mesh, f)
      if s == 1 then new[#new+1] = f
      elseif s == -1 then gone[f] = true; remember(f)
      else
        -- lies across the middle: the edited half stays
        gone[f] = true
        remember(f)
        local n = #f.v
        local nv, nuv = {}, f.uv and {} or nil
        for k = 1, n do
          local a, b = f.v[k], f.v[k % n + 1]
          local da, db = d(a), d(b)
          if da >= -1e-4 then nv[#nv+1] = a; if nuv then nuv[#nuv+1] = f.uv[k] end end
          if (da > 1e-4 and db < -1e-4) or (da < -1e-4 and db > 1e-4) then
            local key = ekey(a, b)
            if not cuts[key] then
              local lo, hi = edgeVerts(key)
              local q = P.lerp2({ 0, 0 }, { 0, 0 }, 0)
              local t = d(lo) / (d(lo) - d(hi))
              for i = 1, 3 do q[i] = verts[lo][i] + (verts[hi][i] - verts[lo][i]) * t end
              q[axis] = c
              verts[#verts+1] = q
              cuts[key] = #verts
            end
            nv[#nv+1] = cuts[key]
            if nuv then nuv[#nuv+1] = P.cleanUV(P.lerp2(f.uv[k], f.uv[k % n + 1], da / (da - db))) end
          end
        end
        for _, piece in ipairs(P.splitRepeats(nv, nuv)) do
          if M.vec.len(P.newell(verts, piece.v)) > 1e-6 then
            local s0 = P.fanStart(verts, piece.v) or 1
            local g = { v = P.rotated(piece.v, s0), uv = piece.uv and P.rotated(piece.uv, s0), o = f.o }
            new[#new+1] = g
          end
        end
      end
    end
    local keep, have = {}, {}
    for _, f in ipairs(mesh.faces) do if not gone[f] then keep[#keep+1] = f; have[f] = true end end
    for _, f in ipairs(new) do if not have[f] then keep[#keep+1] = f end end
    mesh.faces = keep
    -- faces across the middle that stay share the new corners there
    if next(cuts) then
      for _, f in ipairs(keep) do
        if info.objs[f.o] then
          local n, nv, nuv, any = #f.v, {}, f.uv and {} or nil, false
          for k = 1, n do
            local a, b = f.v[k], f.v[k % n + 1]
            nv[#nv+1] = a
            if nuv then nuv[#nuv+1] = f.uv[k] end
            local x = cuts[ekey(a, b)]
            if x then
              any = true
              nv[#nv+1] = x
              if nuv then nuv[#nuv+1] = P.cleanUV(P.lerp2(f.uv[k], f.uv[k % n + 1], d(a) / (d(a) - d(b)))) end
            end
          end
          if any then f.v, f.uv = nv, nuv end
        end
      end
    end
    -- corners of the other side: known twins, free ones in the right place, new ones
    local free, fresh = {}, {}
    local side = vertSides(ctx, mesh)
    for _, f in ipairs(keep) do
      if info.objs[f.o] then for _, vi in ipairs(f.v) do if not p.v[vi] and side(vi) == -1 then free[vi] = true end end end
    end
    local live = {}
    for _, f in ipairs(keep) do for _, vi in ipairs(f.v) do live[vi] = true end end
    local function other(vi)
      if fresh[vi] then return fresh[vi] end
      local w = p.v[vi]
      if w and not live[w] then w = nil end
      if not w and not info.twin and abs(d(vi)) <= 1e-4 then w = vi end
      if not w then
        local q = reflect(verts[vi], axis, c)
        for u in pairs(free) do
          local r = verts[u]
          if abs(r[1] - q[1]) + abs(r[2] - q[2]) + abs(r[3] - q[3]) < TOL then w = u; free[u] = nil break end
        end
        if not w then verts[#verts+1] = q; w = #verts end
      end
      fresh[vi] = w
      return w
    end
    for _, f in ipairs(new) do
      local n = #f.v
      local g = { v = { other(f.v[1]) }, o = info.twin and (f.o == info.obj and info.twin or info.obj) or f.o }
      for k = n, 2, -1 do g.v[#g.v+1] = other(f.v[k]) end
      -- its texels: where that spot of the old surface had them
      if f.uv then
        local cc, nn = M.faceCenter(mesh, g), M.faceNormal(mesh, g)
        local best, bd
        for _, e in ipairs(old) do
          if M.vec.dot(e.n, nn) > 0.999 and abs(M.vec.dot(M.vec.sub(cc, e.p), nn)) < 0.02 then
            local dd = M.vec.len(M.vec.sub(cc, e.c))
            -- the face has to lie on the old one
            local inside = true
            for i = 1, #e.pts do
              local a, b = e.pts[i], e.pts[i % #e.pts + 1]
              if M.vec.dot(M.vec.cross(M.vec.sub(b, a), M.vec.sub(cc, a)), nn) < -1e-6 then inside = false break end
            end
            if inside and (not bd or dd < bd) then best, bd = e, dd end
          end
        end
        if best then
          g.uv = {}
          for k, vi in ipairs(g.v) do local u, v = M.frameToUV(best.fr, verts[vi]); g.uv[k] = P.cleanUV { u, v } end
        end
      end
      mesh.faces[#mesh.faces+1] = g
    end
    M.cleanup(mesh)
  end

  -- how often an edge is used: more than twice means faces inside the model
  local function crowded(mesh, objs)
    local uses, n = {}, 0
    for _, f in ipairs(mesh.faces) do
      if objs[f.o] then
        for k, vi in ipairs(f.v) do
          local key = ekey(vi, f.v[k % #f.v + 1])
          uses[key] = (uses[key] or 0) + 1
          if uses[key] == 3 then n = n + 1 end
        end
      end
    end
    return n
  end

  -- both sides met in the middle: `set` = the vertices that arrived there
  local function weld(mesh, ctx, tw, set)
    if ctx.info.twin or not next(set) then return end
    local into, touched, any = {}, {}, false
    for vi in pairs(set) do
      local w = tw[vi]
      if w and w ~= vi and not into[vi] and not into[w] then into[max(vi, w)] = min(vi, w); any = true end
    end
    if not any then return end
    local try = { verts = mesh.verts, faces = {}, objects = mesh.objects }
    for fi, f in ipairs(mesh.faces) do
      local g = f
      for _, vi in ipairs(f.v) do
        if into[vi] or set[vi] then
          touched[fi] = true
          g = { v = {}, uv = f.uv, o = f.o }
          for k, x in ipairs(f.v) do g.v[k] = into[x] or x end
          break
        end
      end
      try.faces[fi] = g
    end
    M.tidyFaces(try, touched)
    if crowded(try, ctx.info.objs) > crowded(mesh, ctx.info.objs) then return end
    mesh.faces = try.faces
    M.cleanup(mesh)
  end

  -- after an operation: equal to the last bit, or an error (the caller's
  -- model is then read again from the sprite)
  local function finish(mesh, ctx, tw, arrived)
    local S, info, axis, c = E.S(), ctx.info, ctx.axis, ctx.c
    local held = hold(mesh, { verts = S.sel.verts, edges = S.sel.edges, faces = S.sel.faces })
    if arrived then weld(mesh, ctx, tw, arrived) end
    local p = pairUp(mesh, info.objs, axis, c, seedIndex(mesh, ctx.seeds), info.twin)
    if info.full and not p.full and #p.list > 0 then
      repair(mesh, ctx, p)
      p = pairUp(mesh, info.objs, axis, c, seedIndex(mesh, ctx.seeds), info.twin)
      if not p.full then error(FAIL, 0) end
    end
    local side = vertSides(ctx, mesh)
    for vi, w in pairs(p.v) do
      if w == vi then mesh.verts[vi][axis] = c
      elseif side(vi) > 0 or (side(vi) == 0 and vi < w) then
        local a, b = mesh.verts[vi], mesh.verts[w]
        for k = 1, 3 do b[k] = a[k] end
        b[axis] = 2 * c - a[axis]
      end
    end
    local r = held(mesh)
    S.sel.verts, S.sel.edges, S.sel.faces = r.verts, r.edges, r.faces
    S.mirPend, S.mirPost, S.mirFor, S.mirDone = nil, nil, nil, nil
    S.mirDone = true
  end

  -- finish, with a set of results renumbered along the way
  local function finishWith(mesh, ctx, set, kind)
    if not set then finish(mesh, ctx); return nil end
    local h = hold(mesh, { [kind] = set })
    finish(mesh, ctx)
    return h(mesh)[kind]
  end

  -- `tw` for a mesh whose new parts still lie on top of the old ones
  local function live(mesh, ctx, seeds)
    local S = E.S()
    local list = seedIndex(mesh, ctx.seeds)
    for _, s in ipairs(seeds or {}) do list[#list+1] = s end
    ctx.p = pairUp(mesh, ctx.info.objs, ctx.axis, ctx.c, list, ctx.info.twin)
    ctx.seeds = seedList(mesh, ctx.p)
    S.mirPost, S.mirFor = ctx, mesh
  end

  -----------------------------------------------------------------------------
  -- the operations
  -----------------------------------------------------------------------------
  local MM = X.MM

  -- one run over both sides, then finish; result = a set of elements
  local function both(kind, run, grows)
    return function(mesh, set, ...)
      local ctx = begin(mesh, { [kind] = set }, grows)
      if not ctx then return run(mesh, set, nil, ...) end
      return run(mesh, ctx.all[kind], ctx, ...)
    end
  end

  function MM.delete(mesh, sel)
    local ctx = begin(mesh, sel.mode == "face" and { faces = sel.faces } or sel.mode == "edge" and { edges = sel.edges } or { verts = sel.verts })
    if not ctx then return M.delete(mesh, sel) end
    ctx.all.mode = sel.mode
    M.delete(mesh, ctx.all)
    finish(mesh, ctx)
  end

  function MM.flip(mesh, sel)
    local ctx = begin(mesh, { faces = sel.faces })
    M.flip(mesh, ctx and ctx.all or sel)
    if ctx then finish(mesh, ctx) end
  end

  MM.subdivide = both("faces", function(mesh, faces, ctx)
    local out = M.subdivide(mesh, faces)
    if not ctx then return out end
    out = finishWith(mesh, ctx, out, "faces")
    return leading(ctx, mesh, out, "faces")
  end)

  MM.solidify = both("faces", function(mesh, faces, ctx, t, filter)
    if not ctx then return M.solidify(mesh, faces, t, filter) end
    local added, why = M.solidify(mesh, faces, t, wide(filter, ctx.info))
    if not added then return nil, why end
    added = finishWith(mesh, ctx, added, "faces")
    return leading(ctx, mesh, added, "faces")
  end, true)

  local function dissolve(kind, run)
    MM[run] = both(kind, function(mesh, set, ctx, filter, ...)
      if not ctx then return M[run](mesh, set, filter, ...) end
      local had = #mesh.faces
      local n, out = M[run](mesh, set, wide(filter, ctx.info), ...)
      if n == 0 then return n, out end
      out = finishWith(mesh, ctx, out, "faces")
      -- (cut up again to get both sides equal: that is no dissolve)
      if #mesh.faces >= had and run == "dissolve" then error(FAIL, 0) end
      return n, leading(ctx, mesh, out, "faces")
    end)
  end
  dissolve("edges", "dissolve")
  dissolve("verts", "dissolveVerts")

  MM.bevel = both("edges", function(mesh, keys, ctx, width, filter, segs)
    if not ctx then return M.bevel(mesh, keys, width, filter, segs) end
    local added, used = M.bevel(mesh, keys, width, wide(filter, ctx.info), segs)
    if not added then return nil, used end
    added = finishWith(mesh, ctx, added, "faces")
    return leading(ctx, mesh, added, "faces"), used, added, ctx.info.twin
  end)

  function MM.extrude(mesh, sel)
    local ctx = begin(mesh, { faces = sel.faces }, true)
    if not ctx then return M.extrude(mesh, sel) end
    local nsel, dir = M.extrude(mesh, ctx.all)
    if not nsel then return nil end
    live(mesh, ctx)
    -- the direction of the edited side (both sides at once: the common one)
    if not ctx.same or not dir then
      local s = { 0, 0, 0 }
      for fi in pairs(nsel) do
        local f = mesh.faces[fi]
        if sideOfFace(ctx, mesh, f) >= 0 and (sideOfFace(ctx, mesh, f) == 1 or ctx.sel.faces[fi]) then s = M.vec.add(s, M.faceNormal(mesh, f)) end
      end
      dir = M.vec.len(s) > 1e-3 and M.vec.norm(s) or nil
    end
    return leading(ctx, mesh, nsel, "faces"), dir
  end

  function MM.extrudeEdges(mesh, keys, o)
    local ctx = begin(mesh, { edges = keys })
    if not ctx then return M.extrudeEdges(mesh, keys, o) end
    local nedges, nverts, dup = M.extrudeEdges(mesh, ctx.all.edges, o)
    live(mesh, ctx)
    for a, b in pairs(dup) do local t = ctx.info.v[a]; if t and dup[t] then ctx.p.v[b] = dup[t] end end
    return leading(ctx, mesh, nedges, "edges"), leading(ctx, mesh, nverts, "verts"), dup
  end

  function MM.duplicate(mesh, sel)
    local ctx = begin(mesh, { faces = sel.faces }, true)
    if not ctx then return M.duplicate(mesh, sel) end
    local info, across = ctx.info, false
    for fi in pairs(ctx.all.faces) do if info.f[fi] == fi then across = true end end
    local at, runs = {}, { ctx.all }
    -- (each side on its own: copies do not hang on the middle)
    if not across and not info.twin then
      local lead, rest = {}, {}
      for fi in pairs(ctx.all.faces) do
        if not info.f[fi] and ctx.sel.faces[fi] or sideOfFace(ctx, mesh, mesh.faces[fi]) == 1 then lead[fi] = true else rest[fi] = true end
      end
      runs = { { faces = lead }, { faces = rest } }
    end
    local nsel, seeds = {}, {}
    for _, r in ipairs(runs) do
      local list = {}
      for fi in pairs(r.faces) do list[#list+1] = fi end
      table.sort(list)
      local base = #mesh.faces
      for fi in pairs(#list > 0 and M.duplicate(mesh, r) or {}) do nsel[fi] = true end
      for i, fi in ipairs(list) do at[fi] = base + i end
    end
    for fi, n in pairs(at) do local g = info.f[fi]; if g and at[g] and fi <= g then seeds[#seeds+1] = { n, at[g], info.off[fi] } end end
    live(mesh, ctx, seeds)
    return leading(ctx, mesh, nsel, "faces")
  end

  MM.inset = both("faces", function(mesh, faces, ctx)
    local inner, rig = M.inset(mesh, faces)
    if not ctx then return inner, rig end
    live(mesh, ctx)
    return leading(ctx, mesh, inner, "faces"), rig
  end)

  -- cuts faces that lie across the middle in two (both halves can then be
  -- split differently but equal)
  local function cutMiddle(mesh, ctx, faces)
    local info, axis, c = ctx.info, ctx.axis, ctx.c
    if info.twin then return end
    local verts = mesh.verts
    local function d(vi) return verts[vi][axis] - c end
    local cuts, todo, exists = {}, {}, {}
    for _, key in ipairs(M.edgeList(mesh)) do exists[key] = true end
    for fi in pairs(faces) do
      local f = mesh.faces[fi]
      if info.f[fi] == fi and #f.v > 3 then
        local n, spots, mid = #f.v, 0, {}
        for k = 1, n do
          local a, b = d(f.v[k]), d(f.v[k % n + 1])
          if abs(a) < 1e-4 then mid[#mid+1] = f.v[k] end
          if abs(a) < 1e-4 or a * b < 0 and abs(b) >= 1e-4 then spots = spots + 1 end
        end
        if spots == 2 and not (#mid == 2 and exists[ekey(mid[1], mid[2])]) then todo[#todo+1] = fi end
      end
    end
    table.sort(todo)
    for _, fi in ipairs(todo) do
      local f = mesh.faces[fi]
      for k, a in ipairs(f.v) do
        local b = f.v[k % #f.v + 1]
        if d(a) * d(b) < 0 and abs(d(a)) >= 1e-4 and abs(d(b)) >= 1e-4 and not cuts[ekey(a, b)] then
          local q = { 0, 0, 0 }
          for i = 1, 3 do q[i] = (verts[a][i] + verts[b][i]) / 2 end
          q[axis] = c
          verts[#verts+1] = q
          cuts[ekey(a, b)] = #verts
        end
      end
    end
    for _, f in ipairs(mesh.faces) do
      if f.o == info.obj then
        local n, nv, nuv, any = #f.v, {}, f.uv and {} or nil, false
        for k = 1, n do
          local a, b = f.v[k], f.v[k % n + 1]
          nv[#nv+1] = a
          if nuv then nuv[#nuv+1] = f.uv[k] end
          if cuts[ekey(a, b)] then
            any = true
            nv[#nv+1] = cuts[ekey(a, b)]
            if nuv then nuv[#nuv+1] = P.cleanUV(P.lerp2(f.uv[k], f.uv[k % n + 1], 0.5)) end
          end
        end
        if any then f.v, f.uv = nv, nuv end
      end
    end
    for _, fi in ipairs(todo) do
      local f = mesh.faces[fi]
      local halves = {}
      for s = 1, -1, -2 do
        local g = { v = {}, uv = f.uv and {} or nil, o = f.o }
        -- (corners of one side follow each other, starting on the middle)
        local n, from = #f.v, nil
        for k = 1, n do if abs(d(f.v[k])) < 1e-4 and d(f.v[k % n + 1]) * s > 1e-4 then from = k end end
        for i = 0, n - 1 do
          local k = from and (from - 1 + i) % n + 1
          if k and (d(f.v[k]) * s > 1e-4 or abs(d(f.v[k])) < 1e-4) then
            g.v[#g.v+1] = f.v[k]
            if g.uv then g.uv[#g.uv+1] = f.uv[k] end
          end
        end
        halves[#halves+1] = g
      end
      if #halves[1].v >= 3 and #halves[2].v >= 3 then
        mesh.faces[fi] = halves[1]
        mesh.faces[#mesh.faces+1] = halves[2]
        faces[#mesh.faces] = true
      end
    end
    return #todo > 0
  end

  function MM.triangulate(mesh, set)
    local ctx = begin(mesh, { faces = set })
    if not ctx then return M.triangulate(mesh, set) end
    local faces, info = ctx.all.faces, ctx.info
    local p = info
    if cutMiddle(mesh, ctx, faces) then p = pairUp(mesh, info.objs, ctx.axis, ctx.c, seedIndex(mesh, ctx.seeds)) end
    -- one side is split, the other one gets the same cuts
    local src, copy, left = {}, {}, {}
    for fi in pairs(faces) do
      local gi = p.f[fi]
      -- (one that lies across the middle and could not be cut there stays)
      if not gi or (gi == fi and #mesh.faces[fi].v == 3) then src[fi] = true
      elseif gi == fi then left[fi] = true
      elseif not src[gi] and not copy[gi] then
        local s = sideOfFace(ctx, mesh, mesh.faces[fi])
        local a, b = fi, gi
        if s == -1 or (s == 0 and gi < fi) then a, b = gi, fi end
        src[a] = true; copy[b] = a
      end
    end
    local was = {}
    for fi in pairs(src) do was[fi] = mesh.faces[fi]; mesh.faces[fi].src = fi end
    -- (a cut along the middle would belong to both sides at once)
    local taken = {}
    for _, fi in pairs(copy) do
      local mid = {}
      for _, vi in ipairs(was[fi].v) do if p.v[vi] == vi then mid[#mid+1] = vi end end
      for i = 1, #mid do for j = i + 1, #mid do taken[ekey(mid[i], mid[j])] = true end end
    end
    local out, add = M.triangulate(mesh, src, taken), {}
    for fi in pairs(src) do was[fi].src = nil end
    local parts = {}
    for fi in pairs(left) do out[fi] = true end
    for fi in pairs(out) do
      local f = mesh.faces[fi]
      if f.src then parts[f.src] = parts[f.src] or {}; table.insert(parts[f.src], fi); f.src = nil end
    end
    for gi, fi in pairs(copy) do
      if #was[fi].v > 3 then
        local a, g, n = was[fi].v, mesh.faces[gi], #was[fi].v
        local at = {}
        for k, vi in ipairs(a) do at[vi] = k end
        table.sort(parts[fi])
        for i, ti in ipairs(parts[fi]) do
          local t = { v = {}, uv = g.uv and {} or nil, o = g.o }
          for k, x in ipairs({ 1, 3, 2 }) do
            local j = (p.off[fi] - at[mesh.faces[ti].v[x]]) % n + 1
            t.v[k] = g.v[j]
            if t.uv then t.uv[k] = { g.uv[j][1], g.uv[j][2] } end
          end
          if i == 1 then mesh.faces[gi] = t else add[#add+1] = t end
        end
      end
      out[gi] = true
    end
    for _, t in ipairs(add) do mesh.faces[#mesh.faces+1] = t; out[#mesh.faces] = true end
    out = finishWith(mesh, ctx, out, "faces")
    return leading(ctx, mesh, out, "faces")
  end

  -- operations where each side is one unit
  local function overlap(ctx, kind)
    for k in pairs(ctx.sel[kind]) do if ctx.twin[kind][k] then return true end end
    return false
  end

  function MM.merge(mesh, set)
    local ctx = begin(mesh, { verts = set })
    if not ctx then return M.merge(mesh, set) end
    if ctx.same or overlap(ctx, "verts") then
      local ok, vi = M.merge(mesh, ctx.all.verts)
      if not ok then return false end
      local r = finishWith(mesh, ctx, vi and { [vi] = true } or {}, "verts")
      return true, (next(r))
    end
    local h = hold(mesh, { verts = ctx.twin.verts })
    local ok, vi = M.merge(mesh, set)
    if not ok then return false end
    local mine = hold(mesh, { verts = vi and { [vi] = true } or {} })
    M.merge(mesh, h(mesh).verts)
    local r = finishWith(mesh, ctx, mine(mesh).verts, "verts")
    return true, (next(r))
  end

  function MM.makeFace(mesh, set, dir, oi)
    local ctx = begin(mesh, { verts = set })
    if not ctx or not next(ctx.twin.verts) then return M.makeFace(mesh, set, dir, oi) end
    local fi, why = M.makeFace(mesh, set, dir, oi)
    if not fi then return nil, why end
    if not ctx.same then
      local n = 0
      for _ in pairs(set) do n = n + 1 end
      for _ in pairs(ctx.twin.verts) do n = n - 1 end
      local d2 = dir and { dir[1], dir[2], dir[3] }
      if d2 then d2[ctx.axis] = -d2[ctx.axis] end
      if n == 0 then M.makeFace(mesh, ctx.twin.verts, d2, ctx.info.twin or oi) end
    end
    local r = finishWith(mesh, ctx, { [fi] = true }, "faces")
    return (next(r)) or true
  end

  function MM.connect(mesh, set, filter)
    local ctx = begin(mesh, { verts = set })
    if not ctx then return M.connect(mesh, set, filter) end
    local new, why = M.connect(mesh, set, filter)
    if not new then return nil, why end
    -- (connecting only adds vertices, their numbers stay)
    if not ctx.same then M.connect(mesh, ctx.twin.verts, wide(filter, ctx.info)) end
    return finishWith(mesh, ctx, new, "edges")
  end

  function MM.bridge(mesh, sel, filter, opts)
    local kind = sel.mode == "face" and "faces" or "edges"
    local ctx = begin(mesh, { [kind] = sel[kind], mode = sel.mode })
    if not ctx then return M.bridge(mesh, sel, filter, opts) end
    local function run(set, o) return M.bridge(mesh, { mode = sel.mode, [kind] = set }, wide(filter, ctx.info), o) end
    local back = { twist = -(opts and opts.twist or 0), segs = opts and opts.segs }
    local first, second = sel[kind], ctx.twin[kind]
    if ctx.same then
      local added = run(first, opts)
      if added then return finishWith(mesh, ctx, added, "faces") end
      -- two loops on each side: each side on its own
      first = leading({ info = ctx.info, lead = ctx.lead, axis = ctx.axis, c = ctx.c }, mesh, sel[kind], kind)
      second = twinsOf({ [kind] = first }, ctx.info)[kind]
    end
    local h = hold(mesh, { [kind] = second })
    local added, why = run(first, opts)
    if not added then return nil, why end
    local mine = hold(mesh, { faces = added })
    run(h(mesh)[kind], back)
    return finishWith(mesh, ctx, mine(mesh).faces, "faces")
  end

  function MM.array(mesh, set, count, off)
    local ctx = begin(mesh, { faces = set })
    if not ctx then return M.array(mesh, set, count, off) end
    local info, lead, rest = ctx.info, {}, {}
    for fi in pairs(set) do
      local g = info.f[fi]
      if not (g and g ~= fi and set[g]) or sideOfFace(ctx, mesh, mesh.faces[fi]) == 1 then lead[fi] = true end
    end
    for fi in pairs(lead) do
      local g = info.f[fi]
      if g and (g ~= fi or abs(off[ctx.axis]) > 1e-9) then rest[g] = true end
    end
    local added = M.array(mesh, lead, count, off)
    local o2 = { off[1], off[2], off[3] }
    o2[ctx.axis] = -o2[ctx.axis]
    if next(rest) then M.array(mesh, rest, count, o2) end
    return finishWith(mesh, ctx, added, "faces")
  end

  -- where the cut has to go on the twin's edge
  local function cutPlan(mesh, ctx, key, filter, cuts, slide)
    local info = ctx.info
    local lo, hi = edgeVerts(key)
    local a, b = info.v[lo], info.v[hi]
    if not a or not b then return slide end
    local tkey = ekey(a, b)
    local t = slide
    local back = a > b              -- the twin runs the other way
    if type(t) == "number" and back then t = 1 - t end
    local ring = M.edgeRing(mesh, key, filter)
    if not ring[tkey] then return slide, tkey, t end
    if type(slide) ~= "number" or abs(slide - 0.5) < 1e-9 then return slide end
    local pair = { min(slide, 1 - slide), max(slide, 1 - slide) }
    if tkey == key then return a == lo and slide or pair end
    -- the ring runs through the twin edge: does the cut land in the same place there?
    local trial, n0 = M.copy(mesh), #mesh.verts
    M.loopCut(trial, key, filter, 1, slide)
    local p, q = mesh.verts[lo], mesh.verts[hi]
    local want = reflect({ p[1] + (q[1] - p[1]) * slide, p[2] + (q[2] - p[2]) * slide, p[3] + (q[3] - p[3]) * slide }, ctx.axis, ctx.c)
    for vi = n0 + 1, #trial.verts do
      if M.vec.len(M.vec.sub(trial.verts[vi], want)) < TOL then return slide end
    end
    return pair
  end

  function MM.loopCut(mesh, key, filter, cuts, slide)
    local ctx = begin(mesh, { edges = { [key] = true } })
    if not ctx then return M.loopCut(mesh, key, filter, cuts, slide) end
    local mine, tkey, t2 = cutPlan(mesh, ctx, key, filter, cuts, slide)
    local edges = M.loopCut(mesh, key, filter, cuts, mine)
    if not edges then return nil end
    if tkey then M.loopCut(mesh, tkey, wide(filter, ctx.info), cuts, t2) end
    E.S().mirPend = ctx
    return edges
  end

  function MM.loopCutPreview(mesh, key, filter, cuts)
    local segs = M.loopCutPreview(mesh, key, filter, cuts)
    local ctx = begin(mesh, { edges = { [key] = true } })
    if ctx then
      local t = next(ctx.twin.edges)
      if t and not M.edgeRing(mesh, key, filter)[t] then
        for _, s in ipairs(M.loopCutPreview(mesh, t, wide(filter, ctx.info), cuts)) do segs[#segs+1] = s end
      end
    end
    return segs
  end

  function MM.slideRig(mesh, keys, filter)
    local ctx = begin(mesh, { edges = keys })
    if not ctx then return M.slideRig(mesh, keys, filter) end
    local rig, why = M.slideRig(mesh, ctx.all.edges, wide(filter, ctx.info))
    if not rig then return nil, why end
    local axis, c, tw = ctx.axis, ctx.c, ctx.info.v
    local function opposite(g, h)
      if not g or not h then return not g and not h end
      return M.vec.len(M.vec.sub(reflect(g.p, axis, c), h.p)) < 2 * TOL
    end
    for vi, it in pairs(rig.items) do
      local w = tw[vi]
      if w == vi and not ctx.info.twin then
        -- the middle stays in the middle
        for s = 1, 2 do if it[s] and abs(it[s].p[axis] - c) > TOL then it[s] = nil end end
      elseif w and rig.items[w] and vi < w then
        local o = rig.items[w]
        if not (opposite(it[1], o[1]) and opposite(it[2], o[2])) and opposite(it[1], o[2]) and opposite(it[2], o[1]) then
          o[1], o[2] = o[2], o[1]
        end
      end
    end
    rig.can = { false, false }
    for _, it in pairs(rig.items) do for s = 1, 2 do if it[s] then rig.can[s] = true end end end
    if not rig.can[1] and not rig.can[2] then return nil, "the edges in the middle stay there while Mirror is on" end
    E.S().mirPend = ctx
    return rig
  end

  function MM.addPrimitive(mesh, kind, size, oi, offset, params)
    local S = E.S()
    local ctx = S and S.mode == "edit" and oi == S.active and begin(mesh, {})
    if not ctx then return M.addPrimitive(mesh, kind, size, oi, offset, params) end
    local info, axis, c = ctx.info, ctx.axis, ctx.c
    local v0 = #mesh.verts
    local mn0, mx0 = bounds(mesh, oi)
    local added = M.addPrimitive(mesh, kind, size, oi, offset, params)
    if #added == 0 then return added end
    local lo, hi = math.huge, -math.huge
    for vi = v0 + 1, #mesh.verts do local x = mesh.verts[vi][axis]; lo, hi = min(lo, x), max(hi, x) end
    ctx.lead = (lo + hi) / 2 >= c and 1 or -1
    local over = lo < c - 1e-6 and hi > c + 1e-6
    if over then
      -- over the middle: it goes right into the middle, both halves equal (or
      -- in line with the part that has a twin)
      local a, b = c, c
      if info.twin then a, b = mn0[axis], mx0[axis] end
      for vi = v0 + 1, #mesh.verts do local p = mesh.verts[vi]; p[axis] = p[axis] - (offset and offset[axis] or 0) + (a + b) / 2 end
    end
    if info.twin or not over then
      local vmap = {}
      for vi = v0 + 1, #mesh.verts do mesh.verts[#mesh.verts+1] = reflect(mesh.verts[vi], axis, c); vmap[vi] = #mesh.verts; if vi - v0 == #mesh.verts - vi then break end end
      for _, fi in ipairs(added) do
        local f = mesh.faces[fi]
        local g = { v = { vmap[f.v[1]] }, o = info.twin or oi }
        for k = #f.v, 2, -1 do g.v[#g.v+1] = vmap[f.v[k]] end
        mesh.faces[#mesh.faces+1] = g
      end
    end
    local set = {}
    for _, fi in ipairs(added) do set[fi] = true end
    set = finishWith(mesh, ctx, set, "faces")
    added = {}
    for fi in pairs(set) do added[#added+1] = fi end
    table.sort(added)
    return added
  end

  -----------------------------------------------------------------------------
  -- moving, turning, scaling
  -----------------------------------------------------------------------------
  function X.mirTwins(set, orig)
    local S = E.S()
    local ctx = S.mirFor == S.mesh and S.mirPost or nil
    local tw = ctx and ctx.p.v
    if not ctx then
      ctx = begin(S.mesh, { verts = set })
      if not ctx then return nil end
      tw = ctx.info.v
      ctx.p = ctx.info
      S.mirPost, S.mirFor = ctx, S.mesh
    end
    local axis, c, twin = ctx.axis, ctx.c, ctx.info.twin
    local twins, middle = {}, {}
    for vi in pairs(set) do
      local t = tw[vi]
      local d = (orig[vi][axis] - c) * ctx.lead
      if t == vi then if not twin then middle[vi] = true end
      elseif t and (not set[t] or d > 1e-6 or (abs(d) <= 1e-6 and vi < t)) then twins[vi] = t end
    end
    return twins, middle, ctx
  end

  function X.mirFollow(m)
    local S = E.S()
    local mesh, ctx = S.mesh, m.mir
    local axis, c = ctx.axis, ctx.c
    for vi in pairs(m.middle) do mesh.verts[vi][axis] = c end
    for vi, t in pairs(m.twins) do
      local p = mesh.verts[vi]
      -- the sides stop where they meet
      if not ctx.info.twin then
        local d = m.orig[vi][axis] - c
        local s = abs(d) > TOL and (d > 0 and 1 or -1) or ctx.lead
        if (p[axis] - c) * s < 0 then p[axis] = c end
      end
      mesh.verts[t] = reflect(p, axis, c)
    end
  end

  -- a confirmed move (before its faces get new texture spots)
  function X.mirConfirm(m)
    local S = E.S()
    local ctx = m.mir or (S.mirFor == S.mesh and S.mirPost) or nil
    if not ctx then return end
    local mesh, arrived = S.mesh, {}
    for vi, o in pairs(m.orig) do
      local x = mesh.verts[vi][ctx.axis]
      if abs(x - ctx.c) < 1e-6 and abs(o[ctx.axis] - ctx.c) > TOL and m.twins then arrived[vi] = true end
    end
    local held = {}
    for vi, o in pairs(m.orig) do held[mesh.verts[vi]] = o end
    ctx.seeds = seedList(mesh, ctx.p)
    finish(mesh, ctx, ctx.p.v, arrived)
    m.orig = {}
    for vi, v in ipairs(mesh.verts) do if held[v] then m.orig[vi] = held[v] end end
  end

  -- what is still open when the model is saved: cuts and slides, and edits
  -- that only moved corners (typed positions, other modules)
  function X.mirBeforeCommit(label)
    local S = E.S()
    local pend, done = S.mirPend, S.mirDone
    S.mirPend, S.mirDone = nil, nil
    -- (corners that lie on top of each other can break a bevel)
    local function fine(t, n) for k = 1, n do if not (abs(t[k]) < 1e7) then error("That does not work where corners lie on top of each other: merge them first (M)", 0) end end end
    for _, p in ipairs(S.mesh.verts) do fine(p, 3) end
    for _, f in ipairs(S.mesh.faces) do for _, u in ipairs(f.uv or {}) do fine(u, 2) end end
    local info = S.mirCache and S.mirCache.rev == S.rev and S.mirCache.axis == axisOf(S) and S.mirCache[S.active or 0]
    if S.mirror and S.mode == "edit" and not done and pend and S.mirror and pend.info == info then
      finish(S.mesh, pend)
    elseif S.mirror and S.mode == "edit" and not done and not pend and info and info.full
      and #S.mesh.verts == info.nv and #S.mesh.faces == info.nf then
      local mesh, moved, any = S.mesh, {}, false
      for vi, o in pairs(info.pos) do
        local p = mesh.verts[vi]
        if abs(p[1] - o[1]) + abs(p[2] - o[2]) + abs(p[3] - o[3]) > 1e-9 then moved[vi] = true end
      end
      for vi in pairs(moved) do
        local t = info.v[vi]
        if t == vi and not info.twin then mesh.verts[vi][info.axis] = info.c
        elseif t and not moved[t] then mesh.verts[t] = reflect(mesh.verts[vi], info.axis, info.c) end
      end
    end
    S.mirDone, S.mirPost, S.mirFor, S.mirCache = nil, nil, nil, nil
  end

  -- Object Mode: the twin object makes the same move, mirrored
  function X.mirObjects()
    local S = E.S()
    local out, any = {}, false
    for _, oi in ipairs(X.selectedRoots()) do
      local info = X.mirInfo(oi)
      if info and info.twin and not S.objSel[info.twin] then out[oi] = { info.twin, info.axis, info.c }; any = true end
    end
    return any and out or nil
  end
  local function withTwins(name)
    local plain = X[name]
    X[name] = function(m) X.mirNow = m.anim and m.anim.twins; local ok, err = pcall(plain, m); X.mirNow = nil; if not ok then error(err, 0) end end
  end
  withTwins("previewModal"); withTwins("finishAnimModal")
  local applyOp = X.applyOp
  function X.applyOp(mesh, data, op, fr, dupKeys)
    local a, b, c = applyOp(mesh, data, op, fr, dupKeys)
    local S = E.S()
    if X.mirNow then
      local sel, act = S.objSel, S.active
      for _, t in pairs(X.mirNow) do
        local axis, pl = t[2], t[3]
        local o = { kind = op.kind, ang = op.ang and -op.ang, s = op.s, move = op.move and reflect(op.move, axis, 0),
          axis = op.axis and reflect(op.axis, axis, 0), center = op.center and reflect(op.center, axis, pl) }
        S.objSel = { [t[1]] = true }
        local ok, x, y, z = pcall(applyOp, mesh, data, o, fr, dupKeys)
        S.objSel, S.active = sel, act
        if not ok then error(x, 0) end
        a, b, c = a or x, b or y, c or z
      end
    end
    return a, b, c
  end

  -----------------------------------------------------------------------------
  -- painting
  -----------------------------------------------------------------------------
  -- Painting a paint layer of Arm.L paints the one with the same name on
  -- Arm.R: this returns the active object's twin, the twin's layer (nil = it
  -- has none yet) and the layer painted on.
  local ownLayer = X.activePaintLayer
  local function mate(S)
    if not S.mirror or S.mirrorAlone or not S.active then return end
    local info = X.mirInfo(S.active)
    local t = info and info.twin and S.mesh.objects[info.twin]
    local l = t and ownLayer(S.active)
    if not l then return end
    local stacks, base = X.layerStacks()
    if l == base[S.mesh.objects[S.active].uid] then
      if base[t.uid] then return info.twin, base[t.uid], l end
      return
    end
    for _, m in ipairs(stacks[t.uid] or {}) do
      if m ~= base[t.uid] and m.name == l.name then return info.twin, m, l end
    end
    return info.twin, nil, l
  end
  function X.activePaintLayer(oi)
    local S = E.S()
    if S.mirror and oi ~= S.active then
      local twin, m = mate(S)
      if twin == oi and m then return m end
    end
    return ownLayer(oi)
  end
  -- a stroke starts: the twin gets the paint layer it is missing
  function X.beforeStroke()
    local S = E.S()
    if S.mode ~= "paint" or not S.mirror then return end
    local twin, m, l = mate(S)
    if not twin or m or X.layerClosed(l) or X.layerClosed(X.objLayer(twin)) == "locked" then return end
    X.addPaintLayer(twin, l.name, { select = false, top = true, opacity = l.opacity, blend = l.blendMode, tag = l.properties("pixel3d").tag })
  end

  -- a twin whose layer is locked is left alone, the part itself can be painted
  local function lockedTwin(info)
    local l = info and info.twin and X.activePaintLayer(info.twin)
    return l and X.layerClosed(l) == "locked"
  end
  -- the texel opposite texel (x, y) of face fi: x, y, face (nil = none)
  local function opposite(cache, x, y, fi)
    local S = E.S()
    local mesh = S.mesh
    local m = cache[fi]
    if m == nil then
      m = false
      local f = mesh.faces[fi]
      local info = f and X.mirInfo(f.o)
      local fa = info and not lockedTwin(info) and M.faceFrame(mesh, f)
      if fa then
        m = { fa = fa, info = info }
        local gi = info.f[fi]
        if gi then m[1] = { gi = gi, fb = M.faceFrame(mesh, mesh.faces[gi]) }
        else
          -- the other side is cut differently: any face in the right place
          local n, p = reflect(M.faceNormal(mesh, f), info.axis, 0), reflect(fa.P0, info.axis, info.c)
          for i, g in ipairs(mesh.faces) do
            if g.o == (info.twin or f.o) and g.uv and M.vec.dot(M.faceNormal(mesh, g), n) > 0.999
              and abs(M.vec.dot(M.vec.sub(mesh.verts[g.v[1]], p), n)) < 0.25 then
              m[#m+1] = { gi = i, fb = M.faceFrame(mesh, g) }
            end
          end
        end
      end
      cache[fi] = m
    end
    if not m then return nil end
    local p = reflect(M.frameToWorld(m.fa, x + 0.5, y + 0.5), m.info.axis, m.info.c)
    for _, e in ipairs(m) do
      if e.fb then
        local u, v = M.frameToUV(e.fb, p)
        u, v = floor(u + 1e-6), floor(v + 1e-6)
        if #m == 1 or X.faceCells(e.gi)[v * 65536 + u] then return u, v, e.gi, e.fb end
      end
    end
  end
  function X.mirrorTexel(x, y, fi)
    local u, v, gi = opposite(E.S().stroke.mirrors, x, y, fi)
    return u, v, gi
  end
  -- "only selected faces": the twins of selected faces take paint as well
  local inMask = X.inMask
  function X.inMask(fi)
    if inMask(fi) then return true end
    local S = E.S()
    if not S.mirror then return false end
    local info = X.mirInfo(S.mesh.faces[fi].o)
    return info ~= nil and info.f[fi] ~= nil and inMask(info.f[fi])
  end

  -----------------------------------------------------------------------------
  -- what is seen: the mirror, the twins of the selection, the second brush
  -----------------------------------------------------------------------------
  local function drawing(S)
    local O = S.O
    if S.mirDraw and S.mirDraw.O == O then return S.mirDraw end
    local d = { O = O, plane = {}, edges = {}, dots = {} }
    S.mirDraw = d
    local V, B, ps, mesh = S.V, S.B, S.ps, S.mesh
    local oi = S.active
    local info = oi and mesh.objects[oi] and X.mirInfo(oi)
    if not info or not V then return d end
    d.text = X.mirText(oi)
    -- the outline of the mirror around the object, hidden behind the model
    local mn, mx
    for vi in pairs(M.objectVerts(mesh, info.objs)) do
      local p = mesh.verts[vi]
      mn, mx = mn or { p[1], p[2], p[3] }, mx or { p[1], p[2], p[3] }
      for k = 1, 3 do mn[k] = min(mn[k], p[k]); mx[k] = max(mx[k], p[k]) end
    end
    if mn and info.score > 0 then
      local a, b = info.axis == 1 and 3 or 1, 2
      local pad = max(2, (mx[a] - mn[a] + mx[b] - mn[b]) * 0.06)
      local function at(u, v) local p = { 0, 0, 0 }; p[info.axis] = info.c; p[a] = u; p[b] = v; return p end
      local q = { at(mn[a] - pad, mn[b] - pad), at(mx[a] + pad, mn[b] - pad), at(mx[a] + pad, mx[b] + pad), at(mn[a] - pad, mx[b] + pad) }
      local N = 40
      for i = 1, 4 do
        local p0, p1 = q[i], q[i % 4 + 1]
        local lx, ly
        for s = 0, N do
          local p = { 0, 0, 0 }
          for k = 1, 3 do p[k] = p0[k] + (p1[k] - p0[k]) * s / N end
          local sx, sy, z = R.project(V, p)
          local seen = sx and R.depthOK(B, sx, sy, z)
          if seen and lx then d.plane[#d.plane+1] = { lx * ps, ly * ps, sx * ps, sy * ps } end
          lx, ly = seen and sx, sy
        end
      end
    end
    if S.mode ~= "edit" or info.score == 0 then return d end
    local ctx = S.mirFor == mesh and S.mirPost or nil
    local tw, fw = ctx and ctx.p.v or info.v, ctx and ctx.p.f or info.f
    if not ctx and (S.modal or S.slide) then tw, fw = {}, {} end
    local function edge(a, b)
      local p, q = mesh.verts[a], mesh.verts[b]
      if not p or not q then return end
      local ax, ay, az = R.project(V, p)
      local bx, by, bz = R.project(V, q)
      if not ax or not bx then return end
      if S.xray or R.depthOK(B, (ax + bx) / 2, (ay + by) / 2, (az + bz) / 2) then d.edges[#d.edges+1] = { ax * ps, ay * ps, bx * ps, by * ps } end
    end
    local sel = S.sel
    if sel.mode == "vert" then
      for vi in pairs(sel.verts) do
        local t = tw[vi]
        if t and not sel.verts[t] and mesh.verts[t] then
          local vis, sx, sy = R.vertexVisible(B, V, mesh.verts[t], S.xray)
          if vis then d.dots[#d.dots+1] = { sx * ps, sy * ps } end
        end
      end
    elseif sel.mode == "edge" then
      for k in pairs(sel.edges) do
        local a, b = edgeVerts(k)
        a, b = tw[a], tw[b]
        if a and b and not sel.edges[ekey(a, b)] then edge(a, b) end
      end
    else
      for fi in pairs(sel.faces) do
        local g = fw[fi] and not sel.faces[fw[fi]] and mesh.faces[fw[fi]]
        if g then for k = 1, #g.v do edge(g.v[k], g.v[k % #g.v + 1]) end end
      end
    end
    return d
  end

  local LINE, SOFT = Color { r = 235, g = 80, b = 95, a = 190 }, Color { r = 255, g = 190, b = 110, a = 170 }
  local ZLINE = Color { r = 80, g = 135, b = 245, a = 190 }
  X.onOverlay(function(gc, vx, vy)
    local S = E.S()
    if not S.mirror or not S.O or not S.mesh or not S.active then return end
    if S.mode == "object" then
      -- only worth a word when another object goes along
      local names = {}
      for _, t in pairs((S.modal and S.modal.anim and S.modal.anim.twins) or (not S.modal and X.mirObjects()) or {}) do
        names[#names+1] = S.mesh.objects[t[1]].name
      end
      if #names > 0 then X.mirLabel(gc, vx, vy + 48, "Mirror " .. axisName(S) .. ": " .. (#names == 1 and names[1] or #names .. " objects") .. " follows") end
      return
    end
    local d = drawing(S)
    E.strokeSegs(gc, d.plane, axisOf(S) == 3 and ZLINE or LINE, 1, vx, vy)
    E.strokeSegs(gc, d.edges, SOFT, 2, vx, vy)
    gc.color = SOFT
    for _, p in ipairs(d.dots) do gc:fillRect(Rectangle(floor(vx + p[1]) - 2, floor(vy + p[2]) - 2, 5, 5)) end
    if d.text then X.mirLabel(gc, vx, vy + 24, d.text) end
    if S.mode == "paint" and S.mouse and not S.menu then X.mirBrush(gc, vx, vy) end
  end)

  function X.mirLabel(gc, vx, y, text)
    gc.color = Color { r = 0, g = 0, b = 0, a = 110 }
    gc:fillRect(Rectangle(vx + 6, y, E.textW(gc, text) + 10, E.textH(gc) + 6))
    gc.color = Color { r = 255, g = 170, b = 175 }
    gc:fillText(text, vx + 11, y + 3)
  end

  -- where the other half of the stroke lands
  local HOVER = { draw = true, erase = true, spray = true, blur = true, line = true, rect = true, ellipse = true }
  function X.mirBrush(gc, vx, vy)
    local S = E.S()
    if not HOVER[S.paintTool] or not S.mouse.lx then return end
    local h = E.pickAt(S.mouse.lx, S.mouse.ly)
    if not h or not h.tx then return end
    S.mirHover = S.mirHover and S.mirHover.rev == S.rev and S.mirHover.info == S.mirCache and S.mirHover or { rev = S.rev, info = S.mirCache, map = {} }
    local u, v, gi, fb = opposite(S.mirHover.map, h.tx, h.ty, h.face)
    if not u or (gi == h.face and u == h.tx and v == h.ty) or not X.faceCells(gi)[v * 65536 + u] then return end
    local mesh = X.displayMesh()
    local fr = M.faceFrame(mesh, mesh.faces[gi])
    if not fr then return end
    local n = S.brush or 1
    local x0, y0 = u - n // 2, v - n // 2
    local pts, seen = {}, true
    for i, q in ipairs({ { x0, y0 }, { x0 + n, y0 }, { x0 + n, y0 + n }, { x0, y0 + n } }) do
      local sx, sy = R.project(S.V, M.frameToWorld(fr, q[1], q[2]))
      if not sx then return end
      pts[i] = { sx * S.ps, sy * S.ps }
    end
    local sx, sy, z = R.project(S.V, M.frameToWorld(fr, u + 0.5, v + 0.5))
    if not sx or not R.depthOK(S.B, sx, sy, z) then return end
    local segs = {}
    for i = 1, 4 do local a, b = pts[i], pts[i % 4 + 1]; segs[i] = { a[1], a[2], b[1], b[2] } end
    E.strokeSegs(gc, segs, Color { r = 255, g = 255, b = 255, a = 170 }, 1, vx, vy)
  end

  -----------------------------------------------------------------------------
  -- commands
  -----------------------------------------------------------------------------
  function X.toggleMirror(axis)
    local S = E.S()
    axis = type(axis) == "number" and axis or axisOf(S)
    if S.mirror and axis ~= axisOf(S) then S.mirrorAxis = axis else S.mirror = not S.mirror; S.mirrorAxis = axis end
    if not S.mirror then E.say("Mirror off")
    else
      local info = S.mesh and S.active and X.mirInfo(S.active)
      local extra = ""
      if info and not info.twin and not info.full then
        local name = S.mesh.objects[S.active].name
        extra = info.score > 0 and (". " .. name .. " is not the same on both sides: parts without a twin change alone")
          or (". " .. name .. " has no equal sides yet: Symmetrize in the Mirror menu makes them")
      end
      E.say((S.active and X.mirText(S.active) or "Mirror " .. axisName(S) .. " on") .. extra)
    end
    E.sceneChanged()
  end

  -- the other half of the active object becomes a copy of this one
  function X.opSymmetrize(from)
    local S = E.S()
    if not E.needActive() then return end
    local side = from == -1 and -1 or 1
    local axis, info = axisOf(S), X.mirInfo(S.active)
    local mn, mx = bounds(S.mesh, S.active)
    if not mn then return end
    -- (an object across the middle of the model is mirrored there)
    local c = info and not info.twin and info.score >= 0.25 and info.c
      or (mn[axis] < -TOL and mx[axis] > TOL) and 0 or (mn[axis] + mx[axis]) / 2
    local vs = M.objectVerts(S.mesh, { [S.active] = true })
    local function shift(back)
      for vi, p in ipairs(S.mesh.verts) do
        if vs == nil or vs[vi] then
          if back then p[axis] = p[axis] * side + c else p[axis] = (p[axis] - c) * side end
        end
      end
    end
    shift()
    local n = M.symmetrize(S.mesh, S.active, axis)
    vs = M.objectVerts(S.mesh, { [S.active] = true })
    shift(true)
    local plus, minus = (side == 1 and "+" or "-") .. axisName(S), (side == 1 and "-" or "+") .. axisName(S)
    if not n then E.loadMesh(); E.say("Nothing on the " .. plus .. " side to mirror"); return end
    S.sel.verts, S.sel.edges, S.sel.faces = {}, {}, {}
    S.mirDone = true
    E.commitMesh("Symmetrize")
    E.say("Symmetrized: the " .. minus .. " side now mirrors the " .. plus .. " side (" .. n .. " faces, sharing their pixels)")
  end

  -- (inside a transaction) new faces take the pixels of the faces they copy:
  -- list = { { fi, old = UVs of the source in the same corner order, src, dst } }
  function X.mirCopyPixels(list)
    local S = E.S()
    local groups, order = {}, {}
    for _, e in ipairs(list) do
      local key = e.src.uid .. ">" .. e.dst.uid
      if not groups[key] then groups[key] = { src = e.src, dst = e.dst }; order[#order+1] = key end
      table.insert(groups[key], e)
    end
    for _, key in ipairs(order) do
      local g, di = groups[key]
      for i, o in ipairs(S.mesh.objects) do if o == g.dst then di = i end end
      if di then
        local stacks, map = X.layerStacks()
        -- (paint layers a replaced twin had: their pixels belong to the old faces)
        for _, l in ipairs(stacks[g.dst.uid] or {}) do
          if l ~= map[g.dst.uid] then
            local ok, p = pcall(function() return l.properties("pixel3d") end)
            if ok and p.over == g.dst.uid then S.sprite:deleteLayer(l) end
          end
        end
        local rects = {}
        for _, e in ipairs(g) do
          local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
          for _, q in ipairs(e.old) do x0, y0, x1, y1 = min(x0, q[1]), min(y0, q[2]), max(x1, q[1]), max(y1, q[2]) end
          x0, y0 = floor(x0), floor(y0)
          rects[#rects+1] = { from = { x = x0, y = y0, w = math.ceil(x1) - x0, h = math.ceil(y1) - y0 } }
        end
        -- every layer of the stack, pixel by pixel
        rects.copy = function(sl, dl)
          for _, fr in ipairs(S.sprite.frames) do if sl:cel(fr) or dl:cel(fr) then
            local from, to = X.celImage(sl, fr), X.celImage(dl, fr)
            for _, e in ipairs(g) do
              local f = S.mesh.faces[e.fi]
              local fn = f and f.uv and M.uvAffine(f.uv, e.old)
              if fn then
                local clamp = X.clampTo(e.old)
                for _, r in ipairs(M.faceCover(f)) do for x = r.x, r.x + r.w - 1 do
                  local u, v = fn(x + 0.5, r.y + 0.5)
                  local sx, sy = clamp(floor(u + 1e-6), floor(v + 1e-6))
                  if sx >= 0 and sy >= 0 and sx < from.width and sy < from.height and x >= 0 and r.y >= 0 and x < to.width and r.y < to.height then
                    to:drawPixel(x, r.y, from:getPixel(sx, sy))
                  end
                end end
              end
            end
            X.setCelImage(dl, fr, to)
          end end
        end
        X.copyStack(stacks[g.src.uid], map[g.src.uid], di, rects, false)
      end
    end
  end

  -- "Arm.L" -> "Arm.R" with shape, painting, pivot and keys; an object that is
  -- there already is replaced
  function X.opMirrorCopy()
    local S = E.S()
    if not E.needActive() then return end
    local mesh, axis = S.mesh, axisOf(S)
    local list = {}
    for oi in pairs(S.mode == "object" and S.objSel or { [S.active] = true }) do list[#list+1] = oi end
    table.sort(list)
    if #list == 0 then E.say("Select the part to copy to the other side"); return end
    local chosen, plan = {}, {}
    for _, oi in ipairs(list) do chosen[oi] = true end
    for _, oi in ipairs(list) do
      local mn, mx = bounds(mesh, oi)
      local info = X.mirInfo(oi)
      local c = info and info.twin and info.c or 0
      local par = M.parentOf(mesh, oi)
      if not (info and info.twin) and par and not chosen[par] then
        local pi = X.mirInfo(par)
        if pi and pi.full and not pi.twin then c = pi.c end
      end
      if mn then
        if mn[axis] < c - TOL and mx[axis] > c + TOL and not (info and info.twin) then
          E.say(mesh.objects[oi].name .. " sits in the middle: move it to one side first"); return
        end
        if info and info.twin and chosen[info.twin] then E.say("Select one side only, the other one becomes its mirror"); return end
        plan[#plan+1] = { oi = oi, c = c, twin = info and info.twin, plus = (mn[axis] + mx[axis]) / 2 > c }
      end
    end
    -- the same names, so that both are found as a pair from now on
    for _, e in ipairs(plan) do
      local o = mesh.objects[e.oi]
      local name = X.otherSide(o.name)
      if not name then
        name = o.name
        o.name = M.uniqueName(mesh, name .. (e.plus and ".L" or ".R"))
        name = X.otherSide(o.name) or name
      end
      if not e.twin then
        for i, q in ipairs(mesh.objects) do if q.name == name and i ~= e.oi then e.twin = i end end
      end
      e.name = name
    end
    local data, copies, twinOf = X.animData(), {}, {}
    for _, e in ipairs(plan) do
      if not e.twin then e.twin = M.addObject(mesh, e.name); mesh.objects[e.twin].name = e.name end
      twinOf[mesh.objects[e.oi].uid] = mesh.objects[e.twin].uid
    end
    for _, e in ipairs(plan) do
      local src, dst = mesh.objects[e.oi], mesh.objects[e.twin]
      local keep = {}
      for _, f in ipairs(mesh.faces) do if f.o ~= e.twin then keep[#keep+1] = f end end
      mesh.faces = keep
      local vmap = {}
      for fi = 1, #mesh.faces do
        local f = mesh.faces[fi]
        if f.o == e.oi then
          local g = { v = {}, o = e.twin }
          local old = f.uv and {} or nil
          for i = 1, #f.v do
            local k = i == 1 and 1 or #f.v + 2 - i
            local vi = f.v[k]
            if not vmap[vi] then mesh.verts[#mesh.verts+1] = reflect(mesh.verts[vi], axis, e.c); vmap[vi] = #mesh.verts end
            g.v[i] = vmap[vi]
            if old then old[i] = { f.uv[k][1], f.uv[k][2] } end
          end
          if f.uv and M.isForeignUV(f) then g.uv = {}; for i, u in ipairs(old) do g.uv[i] = { u[1], u[2] } end end
          mesh.faces[#mesh.faces+1] = g
          if old then copies[#copies+1] = { f = g, old = old, src = src, dst = dst } end
        end
      end
      dst.pivot = src.pivot and reflect(src.pivot, axis, e.c) or nil
      dst.parent = src.parent and (twinOf[src.parent] or src.parent) or nil
      local par = src.parent and not twinOf[src.parent] and M.parentOf(mesh, e.oi)
      if par then
        local pi = X.mirInfo(par)
        if pi and pi.twin then dst.parent = mesh.objects[pi.twin].uid end
      end
      local keys = data.objs[tostring(src.uid)]
      if keys then
        local l = {}
        for i, k in ipairs(keys) do l[i] = M.mirrorPose(k, axis); l[i].f = k.f end
        data.objs[tostring(dst.uid)] = l
      else data.objs[tostring(dst.uid)] = nil end
    end
    M.cleanup(mesh)
    S.sel.verts, S.sel.edges, S.sel.faces = {}, {}, {}
    S.mirDone = true
    local names = {}
    for _, e in ipairs(plan) do names[#names+1] = e.name end
    E.commitMesh("Mirror to Other Side", function()
      local at = index(S.mesh.faces)
      for _, e in ipairs(copies) do e.fi = at[e.f] end
      X.mirCopyPixels(copies)
      X.animStore(data)
    end)
    S.animCache = nil
    E.sceneChanged()
    E.say(table.concat(names, ", ") .. (#names == 1 and " is" or " are") .. " now the mirror image. With Mirror on, both change together")
  end

  -- Separate: hands cut off a body become two objects that mirror each other.
  -- Returns { { faces, object, name }, ... }
  function X.mirSeparate(mesh, faces, oi)
    local name = mesh.objects[oi].name
    local ctx = begin(mesh, { faces = faces })
    if not ctx then return { { faces, oi, name } } end
    local info, lead, rest = ctx.info, {}, {}
    local function on(set) local vs = {}; for fi in pairs(set) do for _, vi in ipairs(mesh.faces[fi].v) do vs[vi] = true end end return vs end
    if info.twin then
      E.S().mirDone = true
      return { { ctx.sel.faces, oi, name }, { ctx.twin.faces, info.twin, mesh.objects[info.twin].name } }
    end
    local apart = true
    for fi in pairs(ctx.all.faces) do
      local g = info.f[fi]
      if g == fi or not g then apart = false end
      if sideOfFace(ctx, mesh, mesh.faces[fi]) == 1 then lead[fi] = true else rest[fi] = true end
    end
    local a, b = on(lead), on(rest)
    for vi in pairs(a) do if b[vi] then apart = false end end
    E.S().mirDone = true
    if not apart or not next(rest) then return { { ctx.all.faces, oi, name } } end
    local L, Rr = ".L", ".R"
    if ctx.lead == -1 then L, Rr = Rr, L end
    return { { lead, oi, name .. " part" .. L }, { rest, oi, name .. " part" .. Rr } }
  end

  local function twinItem()
    local S = E.S()
    local on = not S.mirrorAlone
    return { text = "Twin Object Follows", check = function() return on end, action = function()
      S.mirrorAlone = on
      E.say(S.mirrorAlone and "Mirror stays inside each object" or "Mirror also changes the same part on the other side (Arm.L and Arm.R)")
      E.sceneChanged()
    end }
  end
  X.menuAdd("mirror", function()
    local S = E.S()
    local n = axisName(S)
    return {
      { text = "Mirror X (left / right)", key = axisOf(S) == 1 and X.K.mirror or nil, check = function() return S.mirror and axisOf(S) == 1 end, action = function() X.toggleMirror(1) end },
      { text = "Mirror Z (front / back)", key = axisOf(S) == 3 and X.K.mirror or nil, check = function() return S.mirror and axisOf(S) == 3 end, action = function() X.toggleMirror(3) end },
      twinItem(),
      "-",
      { text = "Copy to Other Side", action = X.opMirrorCopy },
      { text = "Symmetrize (+" .. n .. " to -" .. n .. ")", action = function() X.opSymmetrize(1) end },
      { text = "Symmetrize (-" .. n .. " to +" .. n .. ")", action = function() X.opSymmetrize(-1) end },
    }
  end)
  local function sub() return { { text = "Mirror", sub = "mirror" } } end
  X.menuAdd("mesh", sub, { after = "Mirror X editing" })
  X.menuAdd("brush", sub, { after = "Mirror X Painting" })
  X.menuAdd("object", sub, { after = "Set Pivot" })
  local tips = {
    ["Mirror X"] = "Whatever you do on one side also happens on the other: shape and painting",
    ["Mirror Z"] = "The same for front and back",
    ["Twin Object"] = "On: editing or painting Arm.L also changes Arm.R. Off: mirror inside the object only",
    ["Copy to Other Side"] = "Makes Arm.R out of Arm.L: shape, painting, pivot and keys. An old Arm.R is replaced",
    ["Symmetrize"] = "One half of the object becomes a mirror copy of the other half",
  }
  for k, v in pairs(tips) do X.MENU_TIPS[k] = v end
  X.FIND_WORDS["Mirror Z"] = "symmetry front back both sides"
  X.FIND_WORDS["Copy to Other Side"] = "mirror symmetry duplicate flip left right arm leg twin"
  X.FIND_WORDS["Twin Object"] = "mirror symmetry left right arm leg"
  E.TIPS.mirror[3] = "Everything you do on one side also happens on the other: shape and painting. The red outline shows where the mirror stands. A part with a twin (Arm.L, Arm.R) changes the twin too. Front / back and more: Mirror in the menus."
end
