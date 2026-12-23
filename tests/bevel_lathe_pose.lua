local M = dofile(app.params.src .. "/mesh.lua")
local function check(c, m) if not c then error("FAIL: "..m, 2) end print("ok  "..m) end
local function closed(mesh)
  local half = {}
  for _, f in ipairs(mesh.faces) do local n = #f.v
    for k = 1, n do local a, b = f.v[k], f.v[k % n + 1]; local key = a..">"..b; if half[key] then return false, "dup "..key end; half[key] = true end end
  for key in pairs(half) do local a, b = key:match("(%d+)>(%d+)"); if not half[b..">"..a] then return false, "open "..key end end
  return true
end
local function volume(mesh)
  local v = 0
  for _, f in ipairs(mesh.faces) do local p0 = mesh.verts[f.v[1]]
    for k = 2, #f.v - 1 do v = v + M.vec.dot(p0, M.vec.cross(mesh.verts[f.v[k]], mesh.verts[f.v[k+1]])) end end
  return v / 6
end
local function cube() local m = M.new(); M.addObject(m, "C"); M.addPrimitive(m, "cube", 16, 1, nil, {w=16,h=16,d=16}); return m end
-- one edge
local m = cube()
local f1 = m.faces[1]; local e = M.ekey(f1.v[1], f1.v[2])
local add = M.bevel(m, {[e]=true}, 2)
local ok, why = closed(m)
check(#m.faces == 7 and ok, "one edge: 7 faces, closed "..tostring(why))
check(volume(m) > 0 and volume(m) < 4096 and math.abs(volume(m) - (4096 - 2*2/2*16)) < 1e-6, "one edge volume "..volume(m))
-- all edges
m = cube()
local all = {}; for _, k in ipairs(M.edgeList(m)) do all[k] = true end
M.bevel(m, all, 2)
ok, why = closed(m)
check(#m.faces == 26 and ok, "all edges: "..#m.faces.." faces, closed "..tostring(why))
check(#m.verts == 24, "all edges: 24 verts "..#m.verts)
-- two edges at one corner
m = cube()
local f = m.faces[1]; local e1, e2 = M.ekey(f.v[1], f.v[2]), M.ekey(f.v[2], f.v[3])
M.bevel(m, {[e1]=true,[e2]=true}, 2)
ok, why = closed(m); check(ok, "two edges closed "..tostring(why).." faces "..#m.faces)
-- width clamp
m = cube(); M.bevel(m, all, 50); ok = closed(m); check(ok, "huge width clamps")
-- lathe
for _, prof in ipairs({ M.LATHE_DEFAULT, {{3,0},{3,8}}, {{0,0},{4,4},{0,8}}, {{6,8},{6,0}} }) do
  m = M.new(); M.addObject(m, "L")
  M.addPrimitive(m, "lathe", 16, 1, nil, { seg = 8, wpct = 100, hpct = 100, profile = prof })
  ok, why = closed(m)
  check(ok and volume(m) > 0, "lathe closed, outward ("..#prof.." pts) vol "..math.floor(volume(m)))
end
-- poses
local c = {0,0,0}
local P = M.poseIdentity()
P = M.poseCompose(P, c, { kind="grab", move={5,0,0} })
P = M.poseCompose(P, c, { kind="rotate", axis={0,1,0}, ang=math.pi/2, center={5,0,0} })
local p = M.posePoint(P, c, {1,0,0})
check(math.abs(p[1]-5) < 1e-9 and math.abs(p[3]+1) < 1e-9, string.format("pose grab+rotate %.2f %.2f %.2f", p[1], p[2], p[3]))
local keys = { {f=1, t={0,0,0}, q={1,0,0,0}, s={1,1,1}}, {f=5, t={8,0,0}, q=M.quat.axisAngle({0,1,0}, math.pi), s={2,2,2}} }
local mid = M.poseAt(keys, 3)
check(math.abs(mid.t[1]-4) < 1e-9 and math.abs(mid.s[1]-1.5) < 1e-9, "interpolates")
check(M.poseAt(keys, 9).t[1] == 8 and M.poseAt(keys, 0).t[1] == 0, "holds before/after")
print("ALL DONE")
