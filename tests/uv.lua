local M = dofile(app.params.src .. "/mesh.lua")
local function check(c, m) if not c then error("FAIL: "..m, 2) end print("ok  "..m) end
local function cnt(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
local function bbox(mesh)
  local x0,y0,x1,y1=1e9,1e9,-1e9,-1e9
  for _,f in ipairs(mesh.faces) do local r=M.uvRect(f); x0=math.min(x0,r.x);y0=math.min(y0,r.y);x1=math.max(x1,r.x+r.w);y1=math.max(y1,r.y+r.h) end
  return x0,y0,x1,y1
end
-- cube -> one cross island
local m = M.new(); local oi = M.addObject(m,"Cube"); M.addPrimitive(m,"cube",16,oi)
local ok, info = M.unwrap(m, 64, 64, 1, "new", {style="islands"})
local x0,y0,x1,y1 = bbox(m)
print("cube bbox", x0,y0,x1,y1)
check(ok and (x1-x0)*(y1-y0) == 64*48 or (x1-x0)*(y1-y0)==48*64, "cube unfolds into a cross 64x48")
-- handedness: every face, seen from outside, must not be mirrored
local function cross(a,b) return {a[2]*b[3]-a[3]*b[2], a[3]*b[1]-a[1]*b[3], a[1]*b[2]-a[2]*b[1]} end
local function dot(a,b) return a[1]*b[1]+a[2]*b[2]+a[3]*b[3] end
local bad = 0
for fi,f in ipairs(m.faces) do
  local fr = M.faceFrame(m,f); local n = M.faceNormal(m,f)
  local c = M.faceCenter(m,f)
  local u0,v0 = M.frameToUV(fr, c)
  -- world direction of +u and +v (image right / down)
  local pu = M.frameToWorld(fr, u0+1, v0); local pv = M.frameToWorld(fr, u0, v0+1)
  local du = {pu[1]-c[1],pu[2]-c[2],pu[3]-c[3]}; local dv = {pv[1]-c[1],pv[2]-c[2],pv[3]-c[3]}
  -- viewed from outside: right x up = n ; up = -down  => right x down = -n
  if dot(cross(du,dv), n) > 0 then bad = bad + 1 end
end
check(bad == 0, "no face mirrored (bad="..bad..")")
-- shared edges continue across the cross: count island = 1 via shared uv edges
-- two cubes in 64x64 must fail (64x48 each) and not change anything
local m2 = M.copy(m); local o2 = M.addObject(m2,"C2"); M.addPrimitive(m2,"cube",16,o2,{30,0,0})
local before = {}; for fi,f in ipairs(m2.faces) do before[fi] = f.uv and f.uv[1][1] end
local ok2 = M.unwrap(m2, 64, 64, 1, "new", {style="islands"})
local unchanged = true; for fi,f in ipairs(m2.faces) do if (f.uv and f.uv[1][1]) ~= before[fi] then unchanged=false end end
check(not ok2 and unchanged, "failed unwrap changes nothing")
local ok3, info3 = M.unwrap(m2, 64, 112, 1, "new", {style="islands"})
check(ok3 and #info3.placedFaces == 6, "second cube fits below")
-- tight size / fresh mode remap
local ok4, info4 = M.unwrap(m2, 64, 112, 1, "all")
check(ok4, "repack all ok, remaps "..#info4.remap)
-- affine
local fn = M.uvAffine({{0,0},{2,0},{2,2},{0,2}}, {{10,10},{10,12},{8,12},{8,10}})
local a,b = fn(0.5,0.5); check(math.abs(a-9.5)<1e-6 and math.abs(b-10.5)<1e-6, "uv affine (rotated)")
-- sphere / cylinder / torus / mixed scene timing
local big = M.new()
for i,sh in ipairs({"sphere","cylinder","torus","cone","pyramid","cube","plane"}) do local o=M.addObject(big,sh); M.addPrimitive(big,sh,16,o,{i*20,0,0}) end
local t0=os.clock(); local w=64; local okb
for _=1,60 do okb = M.unwrap(big, w, w, 1, "new"); if okb then break end; w = w + 16 end
print(string.format("mixed scene %d faces -> %dx%d in %.0f ms", #big.faces, w, w, (os.clock()-t0)*1000))
local used = 0; for _,f in ipairs(big.faces) do local r=M.uvRect(f); used = used + r.w*r.h end
print(string.format("fill ratio %.0f%%", used/(w*w)*100))
check(okb, "mixed scene packs")
-- extruded L shape: cube + extrude top face
-- strips: cube stays 6 squares (compact), cylinder side is one strip
local c = M.new(); local o1 = M.addObject(c,"Cube"); M.addPrimitive(c,"cube",16,o1)
M.unwrap(c, 64, 64, 1, "new")
local x0,y0,x1,y1 = bbox(c); check((x1-x0)*(y1-y0) <= 50*33, "strips: cube packs 3x2 ("..(x1-x0).."x"..(y1-y0)..")")
local cy = M.new(); local o2 = M.addObject(cy,"Cyl"); M.addPrimitive(cy,"cylinder",16,o2)
M.unwrap(cy, 128, 64, 1, "new")
local sideY, sameRow = nil, true
for _,f in ipairs(cy.faces) do if #f.v == 4 then local r = M.uvRect(f); sideY = sideY or r.y; if r.y ~= sideY then sameRow = false end end end
check(sameRow, "strips: cylinder side is one band")
print("ALL DONE")
