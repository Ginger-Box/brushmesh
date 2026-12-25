-- Brushmesh: the ready models (Add > Ready Models, New 3D Model). Each is a list
-- of parts = objects with names, parents and pivots, made of the plugin's own
-- shapes; X.readyKit(id) builds it as a kit (see x_start.lua).
--
-- part = { name, color, parent = name, pivot = {x,y,z}, shapes... }
-- shape = { "box", w, h, d, x, y, z, top = {w, d}, shift = dz of the top }
--       | { "prism", points, depth, x, y, z, axis, caps }  (convex outline)
--       | { "cylinder" | "cone" | "sphere" | "lathe", params, x, y, z, axis, top }
-- x, y, z = middle of the bottom. color = rgba or fn(x, y, z, nx, ny, nz, u, v) of a
-- pixel's place on the model (u, v: its place on the face, from the middle). Models look towards +z, the left side is +x.
return function(X)
local M = X.M
local floor, abs, max, min, ceil = math.floor, math.abs, math.max, math.min, math.ceil
local function hex(c) return app.pixelColor.rgba(c >> 16 & 255, c >> 8 & 255, c & 255) end

local skin, skin2 = hex(0xeec39a), hex(0xd9a066)
local dark, wood, wood2, bark = hex(0x323c39), hex(0x8f563b), hex(0x663931), hex(0x663931)
local ink, white = hex(0x222034), hex(0xf4f4f0)
local gold, gold2, steel, steel2 = hex(0xe8b23c), hex(0xb57b2a), hex(0xcbdbfc), hex(0x9badb7)

local function near(a, b) return abs(a - b) < 0.6 end

X.READY = {}
local function model(id, name, tip, parts, anim)
  X.READY[#X.READY+1] = { id = id, name = name, tip = tip, parts = parts, anim = anim }
end

-------------------------------------------------------------------------------
do
  local shirt, shirt2, pants, boot, hair = hex(0x5b6ee1), hex(0x4a55b8), hex(0x5a5566), hex(0x45283c), hex(0x7a4428)
  local function arm(side)
    return { "Arm." .. (side > 0 and "L" or "R"), function(x, y) return y > 13 and shirt or y > 12 and shirt2 or skin end,
      { "box", 3, 9, 3, side * 5.5, 9, 0 }, parent = "Body", pivot = { side * 5.5, 17, 0 } }
  end
  local function leg(side)
    return { "Leg." .. (side > 0 and "L" or "R"), function(x, y) return y < 3 and boot or pants end,
      { "box", 3, 9, 4, side * 2, 0, 0 }, { "box", 3, 2, 1, side * 2, 0, 2.5 }, parent = "Body", pivot = { side * 2, 9, 0 } }
  end
  model("character", "Character", "a person of 7 parts with joints, ready for poses and walking", {
    { "Body", function(x, y, z, nx, ny) if y < 10 then return ny < 0 and pants or wood2 end return shirt end,
      { "box", 8, 9, 5, 0, 9, 0 }, pivot = { 0, 9, 0 } },
    { "Head", function(x, y, z, nx, ny, nz)
        if nz > 0.9 and y > 21 and y < 23 and near(abs(x), 2.5) then return ink end
        if nz > 0.9 and y < 20 and y > 19 and abs(x) < 1 then return skin2 end
        return skin end,
      { "box", 10, 9, 9, 0, 18, 0 }, parent = "Body", pivot = { 0, 18, 0 } },
    { "Hair", hair, { "box", 11, 4, 10, 0, 24, 0 }, { "box", 11, 6, 3, 0, 18, -3.5 }, parent = "Head", pivot = { 0, 24, 0 } },
    arm(1), arm(-1), leg(1), leg(-1),
  }, { name = "Walk", frames = 8, duration = 0.1,
    turn = { ["Leg.L"] = { 32, -32 }, ["Leg.R"] = { -32, 32 }, ["Arm.L"] = { -28, 28 }, ["Arm.R"] = { 28, -28 } },
    bob = "Body" })
end

-------------------------------------------------------------------------------
do
  local fur, fur2, cream = hex(0xd9803a), hex(0xb8622b), hex(0xf4dcb4)
  local function leg(name, x, z)
    return { name, function(_, y) return y < 2 and cream or fur end, { "box", 3, 7, 3, x, 0, z }, parent = "Body", pivot = { x, 7, z } }
  end
  model("animal", "Animal", "a dog on four legs with joints; reshape it into a cat, a fox, a horse", {
    { "Body", function(x, y, z, nx, ny) if ny < -0.5 or (y < 8 and nx ~= 0) then return cream end return fur end,
      { "box", 8, 7, 15, 0, 6, 0 }, pivot = { 0, 9, 0 } },
    { "Head", function(x, y, z, nx, ny, nz)
        if nz > 0.9 and y > 15 and y < 17 and near(abs(x), 2.5) and z < 13 then return ink end
        if z > 13 or (z > 12.4 and abs(x) < 2 and y < 14) then
          if nz > 0.9 and y > 13 and abs(x) < 1 then return ink end
          if ny > 0.9 and z > 14 and abs(x) < 1 then return ink end
          return cream
        end
        if ny < -0.9 then return cream end
        return fur end,
      { "box", 8, 8, 7, 0, 11, 9 }, { "box", 4, 3, 3, 0, 11, 14 }, parent = "Body", pivot = { 0, 13, 6 } },
    { "Ear.L", function(x, y, z, nx, ny, nz) return nz > 0.5 and cream or fur2 end,
      { "box", 3, 3, 2, 2.5, 19, 8, top = { 1, 1 } }, parent = "Head", pivot = { 2.5, 19, 8 } },
    { "Ear.R", function(x, y, z, nx, ny, nz) return nz > 0.5 and cream or fur2 end,
      { "box", 3, 3, 2, -2.5, 19, 8, top = { 1, 1 } }, parent = "Head", pivot = { -2.5, 19, 8 } },
    leg("Leg.FL", 2.5, 5.5), leg("Leg.FR", -2.5, 5.5), leg("Leg.BL", 2.5, -5.5), leg("Leg.BR", -2.5, -5.5),
    { "Tail", function(x, y) return y > 17 and cream or fur end,
      { "box", 3, 7, 3, 0, 12, -8, top = { 2, 2 }, shift = -3 }, parent = "Body", pivot = { 0, 12, -8 } },
  }, { name = "Walk", frames = 8, duration = 0.1,
    turn = { ["Leg.FL"] = { 28, -28 }, ["Leg.BR"] = { 28, -28 }, ["Leg.FR"] = { -28, 28 }, ["Leg.BL"] = { -28, 28 }, Tail = { 8, -8 } },
    bob = "Body" })
end

-------------------------------------------------------------------------------
do
  local g1, g2, g3 = hex(0x37946e), hex(0x5aa84c), hex(0x8fc850)
  model("tree", "Tree", "a pine; every tier is its own object", {
    { "Trunk", bark, { "cylinder", { seg = 6, r = 3, h = 8 }, 0, 0, 0, top = 0.75 }, pivot = { 0, 0, 0 } },
    { "Branches Low", g1, { "cone", { seg = 8, r = 11, h = 14 }, 0, 6, 0 }, parent = "Trunk", pivot = { 0, 6, 0 } },
    { "Branches Middle", g2, { "cone", { seg = 8, r = 9, h = 12 }, 0, 13, 0 }, parent = "Branches Low", pivot = { 0, 13, 0 } },
    { "Branches Top", g3, { "cone", { seg = 8, r = 6, h = 11 }, 0, 20, 0 }, parent = "Branches Middle", pivot = { 0, 20, 0 } },
  })
end

-------------------------------------------------------------------------------
do
  local wall, wall2, roof, roof2, glass, stone = hex(0xe8d8b8), hex(0xb89a72), hex(0xb0433c), hex(0x8a2f35), hex(0x6fb7d8), hex(0x8a8a92)
  local function window(u, y, u0, y0)
    local a, b = abs(u - u0), abs(y - y0)
    if a > 3 or b > 3 then return nil end
    if a > 2 or b > 2 then return wood2 end
    return glass
  end
  model("house", "House", "walls, roof, chimney and a door that opens", {
    { "Walls", function(x, y, z, nx, ny, nz)
        if ny < -0.9 then return stone end
        if y < 2 then return stone end
        local c
        if abs(nx) > 0.9 then c = window(z, y, z > 0 and 5 or -5, 8)
        elseif nz > 0.9 then c = window(x, y, 6, 8) or (abs(x) < 2 and abs(y - 17) < 2 and glass) or nil
        elseif nz < -0.9 then c = window(x, y, x > 0 and 5 or -5, 8) end
        if c then return c end
        local u = abs(nx) > 0.9 and abs(z) > 9 or abs(nz) > 0.9 and abs(x) > 11
        if u or (y > 13 and y < 14) then return wall2 end
        return wall end,
      { "prism", { { -12, 0 }, { 12, 0 }, { 12, 14 }, { 0, 23 }, { -12, 14 } }, 20, 0, 0, 0 }, pivot = { 0, 0, 0 } },
    { "Roof", function(x, y, z, nx, ny, nz) if ny > 0.5 then return roof end return ny < -0.5 and wood2 or roof2 end,
      { "prism", { { -16, 11 }, { 0, 23 }, { 16, 11 }, { 16, 13.5 }, { 0, 25.5 }, { -16, 13.5 } }, 26, 0, 0, 0,
        caps = { { 1, 2, 5, 6 }, { 2, 3, 4, 5 } } }, parent = "Walls", pivot = { 0, 23, 0 } },
    { "Chimney", function(x, y, z, nx, ny) if ny > 0.9 then return ink end return y > 27 and stone or roof2 end,
      { "box", 4, 11, 4, 8, 18, -5 }, parent = "Walls", pivot = { 8, 18, -5 } },
    { "Door", function(x, y, z, nx, ny, nz) if nz > 0.9 and near(x, -2.5) and near(y, 5.5) then return gold end return wood end,
      { "box", 6, 10, 1, -4, 0, 10.5 }, parent = "Walls", pivot = { -7, 0, 10 } },
  })
end

-------------------------------------------------------------------------------
model("sword", "Sword", "blade, guard, grip and pommel; turns around the grip", {
  { "Grip", function(x, y) return floor(y) % 2 == 0 and wood2 or wood end, { "box", 2, 7, 2, 0, 3, 0 }, pivot = { 0, 6, 0 } },
  { "Blade", function(x, y, z, nx, ny, nz) if abs(nz) > 0.9 and abs(x) < 1 and y < 28 then return steel2 end return steel end,
    { "prism", { { -2, 0 }, { 2, 0 }, { 2, 17 }, { 0, 20 }, { -2, 17 } }, 1, 0, 12, 0 }, parent = "Grip", pivot = { 0, 12, 0 } },
  { "Guard", function(x, y, z, nx, ny, nz) return abs(x) > 4 and gold2 or gold end, { "box", 10, 2, 3, 0, 10, 0 }, parent = "Grip", pivot = { 0, 11, 0 } },
  { "Pommel", function(x, y, z, nx, ny, nz) if abs(nz) > 0.9 and abs(x) < 1 and y > 1 and y < 2.5 then return hex(0xc83a48) end return gold end,
    { "box", 4, 3, 3, 0, 0, 0 }, parent = "Grip", pivot = { 0, 3, 0 } },
})

-------------------------------------------------------------------------------
do
  local function band(x) return abs(x) > 6 and abs(x) < 8 end
  model("chest", "Chest", "the lid opens at its hinge: select it and press R X", {
    { "Chest", function(x, y, z, nx, ny, nz)
        if ny > 0.9 then return ink end
        if band(x) and abs(nx) < 0.5 then return gold end
        if abs(nx) > 0.5 and abs(z) > 5 then return wood2 end
        if y < 1 or y > 9 then return wood2 end
        return wood end,
      { "box", 20, 10, 14, 0, 0, 0 }, pivot = { 0, 0, 0 } },
    { "Lid", function(x, y, z, nx, ny, nz)
        if ny < -0.9 then return ink end
        if abs(nx) > 0.5 then return y < 11 and wood2 or wood end
        if band(x) then return gold end
        if y < 11 and abs(nz) > 0.9 then return wood2 end
        return wood end,
      { "prism", { { -7, 0 }, { 7, 0 }, { 7, 2 }, { 4, 6 }, { -4, 6 }, { -7, 2 } }, 20, 0, 10, 0, axis = "x" },
      parent = "Chest", pivot = { 0, 10, -7 } },
    { "Lock", function(x, y, z, nx, ny, nz) if nz > 0.9 and abs(x) < 1 and y < 10 and y > 8 then return ink end return gold end,
      { "box", 4, 4, 1, 0, 8, 7.5 }, parent = "Lid", pivot = { 0, 11, 7 } },
  })
end

-------------------------------------------------------------------------------
do
  local paint, paint2, glass, tyre, rim, lamp, back = hex(0xd04648), hex(0xa83240), hex(0x7cc4e0), hex(0x33323c), hex(0xb8c4cc), hex(0xfbf0a0), hex(0xf06050)
  local function wheel(name, x, z)
    return { name, function(_, _, _, nx, _, _, u, v)
        if abs(nx) > 0.9 and u * u + v * v < 5 then return rim end return tyre end,
      { "cylinder", { seg = 8, r = 4 / math.cos(math.pi / 8), h = 3 }, x, 0, z, axis = "x" }, parent = "Body", pivot = { x, 4, z } }
  end
  model("car", "Car", "the wheels turn: select one and press R X", {
    { "Body", function(x, y, z, nx, ny, nz)
        if ny < -0.9 then return tyre end
        if nz > 0.9 then
          if y > 5 and y < 7 and abs(x) > 3 and abs(x) < 6 then return lamp end
          if y < 4 then return steel2 end
        elseif nz < -0.9 then
          if y > 5 and y < 7 and abs(x) > 3 and abs(x) < 6 then return back end
          if y < 4 then return steel2 end
        elseif abs(nx) > 0.9 and y < 4 then return paint2 end
        return paint end,
      { "box", 14, 6, 28, 0, 3, 0 }, pivot = { 0, 3, 0 } },
    { "Cabin", function(x, y, z, nx, ny, nz)
        if ny > 0.9 then return paint end
        if y > 14 then return paint end
        if abs(nx) > 0.5 then return (abs(z + 2) < 1.1 or z > 4.5 or z < -8.5) and paint or glass end
        return abs(x) > 4.6 and paint or glass end,
      { "box", 12, 6, 15, 0, 9, -2, top = { 10, 9 }, shift = -1 }, parent = "Body", pivot = { 0, 9, -2 } },
    wheel("Wheel.FL", 6.5, 8.5), wheel("Wheel.FR", -6.5, 8.5), wheel("Wheel.BL", 6.5, -8.5), wheel("Wheel.BR", -6.5, -8.5),
  })
end

-------------------------------------------------------------------------------
do
  local glass, glass2, drink, drink2, foam = hex(0xb8d8e8), hex(0x8fb4cc), hex(0xc83a78), hex(0x9a2866), hex(0xf08ab0)
  model("potion", "Potion", "a round bottle with a cork; paint the drink another color", {
    { "Bottle", function(x, y, z, nx, ny, nz)
        if ny < -0.9 then return drink2 end
        if y < 3 then return drink2 end
        if y < 9 then return drink end
        if y < 10 then return foam end
        if y > 17.9 then return glass2 end
        return glass end,
      { "lathe", { seg = 8, profile = { { 5, 0 }, { 9, 4 }, { 9, 9 }, { 5, 14 }, { 3, 15 }, { 3, 18 }, { 4, 18 }, { 4, 20 } } }, 0, 0, 0 }, pivot = { 0, 0, 0 } },
    { "Cork", function(x, y, z, nx, ny) return ny > 0.9 and skin2 or wood end,
      { "cylinder", { seg = 8, r = 2.5, h = 4 }, 0, 20, 0 }, parent = "Bottle", pivot = { 0, 20, 0 } },
  })
end

-------------------------------------------------------------------------------
-- building
-------------------------------------------------------------------------------
local function addShape(mesh, s, oi)
  local first = #mesh.verts + 1
  local firstF = #mesh.faces + 1
  local x, y, z
  if s[1] == "box" then
    M.addPrimitive(mesh, "cube", 1, oi, nil, { w = s[2], h = s[3], d = s[4] })
    x, y, z = s[5], s[6], s[7]
    if s.top then
      for i = first + 4, first + 7 do
        local v = mesh.verts[i]
        v[1], v[3] = v[1] * s.top[1] / s[2], v[3] * s.top[2] / s[4] + (s.shift or 0)
      end
    end
  elseif s[1] == "prism" then
    local pts, d = s[2], s[3] / 2
    x, y, z = s[4], s[5], s[6]
    local n = #pts
    for k = 1, 2 do
      for _, p in ipairs(pts) do mesh.verts[#mesh.verts+1] = { p[1], p[2], k == 1 and d or -d } end
    end
    local b = first - 1
    local caps = s.caps
    if not caps then caps = { {} }; for i = 1, n do caps[1][i] = i end end
    -- (the outline may run either way: `turn` keeps the outside out)
    local area = 0
    for i = 1, n do local p, q = pts[i], pts[i % n + 1]; area = area + p[1] * q[2] - q[1] * p[2] end
    local function face(v)
      if area < 0 then local r = {}; for i = #v, 1, -1 do r[#r+1] = v[i] end; v = r end
      mesh.faces[#mesh.faces+1] = { v = v, o = oi }
    end
    for _, c in ipairs(caps) do
      local v = {}
      for i, k in ipairs(c) do v[i] = b + k end
      face(v)
      v = {}
      for i = #c, 1, -1 do v[#v+1] = b + n + c[i] end
      face(v)
    end
    for i = 1, n do local j = i % n + 1; face({ b + n + i, b + n + j, b + j, b + i }) end
  else
    M.addPrimitive(mesh, s[1], 1, oi, nil, s[2])
    x, y, z = s[3], s[4], s[5]
    if type(s.top) == "number" then
      local hi = -math.huge
      for i = first, #mesh.verts do hi = max(hi, mesh.verts[i][2]) end
      for i = first, #mesh.verts do
        local v = mesh.verts[i]
        if v[2] > hi - 0.01 then v[1], v[3] = v[1] * s.top, v[3] * s.top end
      end
    end
  end
  for i = first, #mesh.verts do
    local v = mesh.verts[i]
    if s.axis == "x" then
      -- a quarter turn: a prism's outline then lies in z and y, a cylinder on its side
      if s[1] == "prism" then v[1], v[3] = -v[3], v[1]
      else v[1], v[2] = v[2] - s[2].h / 2, floor(s[2].r + 0.01) - v[1] end
    end
    v[1], v[2], v[3] = v[1] + x, v[2] + y, v[3] + z
  end
  return firstF
end

-- unfolds a box into a cross (left, front, right, back; top and bottom above):
-- easy to read on the flat texture. Returns w, h.
local function unfoldBox(mesh, from)
  local function put(i, pts, x, y)
    local f = mesh.faces[from + i - 1]
    f.uv = {}
    for k, p in ipairs(pts) do f.uv[k] = { p[1] + x, p[2] + y } end
  end
  -- order of the box: front, back, right, left, top, bottom
  local p, w, h = {}, {}, {}
  for i = 1, 6 do p[i], w[i], h[i] = M.snapFace(mesh, mesh.faces[from + i - 1]) end
  local top, row = max(h[5], h[6]), max(h[1], h[2], h[3], h[4])
  put(4, p[4], 0, top + row - h[4])
  put(1, p[1], w[4], top + row - h[1])
  put(3, p[3], w[4] + w[1], top + row - h[3])
  put(2, p[2], w[4] + w[1] + w[3], top + row - h[2])
  put(5, p[5], w[4] + floor((w[1] - w[5]) / 2), top - h[5])
  put(6, p[6], w[4] + max(w[1], w[5]), top - h[6])
  return max(w[4] + w[1] + w[3] + w[2], w[4] + max(w[1], w[5]) + w[6]), top + row
end

function X.readyKit(id, animated, gap)
  local def
  for _, m in ipairs(X.READY) do if m.id == id then def = m end end
  if not def then return nil end
  gap = gap or 1
  local mesh, blocks, colors, boxes, byName = M.new(), {}, {}, true, {}
  for _, p in ipairs(def.parts) do
    local oi = M.addObject(mesh, p[1])
    byName[p[1]] = oi
    local o = mesh.objects[oi]
    o.pivot = p.pivot and { p.pivot[1], p.pivot[2], p.pivot[3] } or nil
    o.parent = p.parent and mesh.objects[byName[p.parent]].uid or nil
    for i = 3, #p do
      local from = addShape(mesh, p[i], oi)
      blocks[#blocks+1] = { from = from, to = #mesh.faces, i = #blocks + 1 }
      colors[from] = p[2]
      if p[i][1] ~= "box" then boxes = false end
    end
  end
  local W, H
  if boxes then
    for _, b in ipairs(blocks) do b.w, b.h = unfoldBox(mesh, b.from) end
    -- tall pieces first; twins (left and right) keep standing side by side
    table.sort(blocks, function(a, b) if a.h ~= b.h then return a.h > b.h end return a.i < b.i end)
    W, H = X.start.layout(blocks, {}, gap, 8)
    for _, b in ipairs(blocks) do
      for fi = b.from, b.to do
        for _, u in ipairs(mesh.faces[fi].uv) do u[1], u[2] = u[1] + b.x, u[2] + b.y end
      end
    end
  else
    local _, _, w, h = M.unwrapSized(mesh, 16, 16, 8, gap, "fresh", { style = "strips", rotate = false, srcW = 16, srcH = 16, budget = 0.01 })
    W, H = w, h
  end
  local pix, color = {}, nil
  for i = 1, W * H do pix[i] = 0 end
  for fi, f in ipairs(mesh.faces) do
    color = colors[fi] or color
    local n, fr, box = M.faceNormal(mesh, f), M.faceFrame(mesh, f), M.uvRect(f)
    for _, r in ipairs(M.faceCover(f)) do
      for x = r.x, min(W, r.x + r.w) - 1 do
        local c = color
        if type(c) == "function" then
          local p = M.frameToWorld(fr, x + 0.5, r.y + 0.5)
          c = c(p[1], p[2], p[3], n[1], n[2], n[3], x + 0.5 - box.x - box.w / 2, r.y + 0.5 - box.y - box.h / 2)
        end
        if r.y < H then pix[r.y * W + x + 1] = c end
      end
    end
  end
  local kit = { mesh = mesh, pix = pix, w = W, h = H, name = def.name }
  if animated and def.anim then
    local a = def.anim
    local half = a.frames // 2
    local keys = {}
    local function key(f, deg, y)
      local r = math.rad(deg) / 2
      return { f = f, t = { 0, y, 0 }, q = { math.cos(r), math.sin(r), 0, 0 }, s = { 1, 1, 1 } }
    end
    for name, t in pairs(a.turn) do keys[byName[name]] = { key(1, t[1], 0), key(1 + half, t[2], 0) } end
    -- the body is lowest when the legs are apart
    local q = half // 2
    keys[byName[a.bob]] = { key(1, 0, -1), key(1 + q, 0, 0), key(1 + half, 0, -1), key(1 + half + q, 0, 0) }
    kit.anim = { name = a.name, frames = a.frames, duration = a.duration, keys = keys }
  end
  return kit
end
end
