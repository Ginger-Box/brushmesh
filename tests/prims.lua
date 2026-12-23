local M = dofile(app.params.src .. "/mesh.lua")
local m = M.new(); local o = M.addObject(m,"S"); M.addPrimitive(m,"sphere",16,o)
for _, st in ipairs({"faces","strips","islands"}) do
  local mm = M.copy(m)
  M.unwrap(mm, 128, 128, 1, "new", {style=st})
  local bad = 0
  for fi,f in ipairs(mm.faces) do
    local n=#f.uv; local pos,neg=false,false
    for k=1,n do local a,b,c=f.uv[k],f.uv[k%n+1],f.uv[(k+1)%n+1]
      local cr=(b[1]-a[1])*(c[2]-b[2])-(b[2]-a[2])*(c[1]-b[1]); if cr>1e-6 then pos=true elseif cr<-1e-6 then neg=true end end
    if pos and neg then bad=bad+1; if bad==1 then local t={} for _,uv in ipairs(f.uv) do t[#t+1]=string.format("(%.2f,%.2f)",uv[1],uv[2]) end
      local p = M.projectFace(mm, f); local t2={} for _,uv in ipairs(p) do t2[#t2+1]=string.format("(%.2f,%.2f)",uv[1],uv[2]) end
      print(st, fi, table.concat(t," "), "proj", table.concat(t2," ")) end end
  end
  print(st, "twisted", bad)
end
-- normals outward for every primitive
for _, sh in ipairs(M.SHAPES) do
  local mm = M.new(); local o = M.addObject(mm, sh); M.addPrimitive(mm, sh, 16, o)
  local mn, mx = M.bounds(mm); local c = {(mn[1]+mx[1])/2,(mn[2]+mx[2])/2,(mn[3]+mx[3])/2}
  local bad, twisted = 0, 0
  for _, f in ipairs(mm.faces) do
    local n = M.faceNormal(mm, f); local fc = M.faceCenter(mm, f)
    local d = (fc[1]-c[1])*n[1]+(fc[2]-c[2])*n[2]+(fc[3]-c[3])*n[3]
    if sh ~= "plane" and sh ~= "torus" and d < -1e-6 then bad = bad + 1 end
  end
  print(sh, "faces", #mm.faces, "inward", bad)
end
