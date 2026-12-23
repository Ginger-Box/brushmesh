local M = dofile(app.params.src .. "/mesh.lua")
local function check(c,m) if not c then error("FAIL "..m,2) end print("ok "..m) end
for _,k in ipairs(M.SHAPES) do local m=M.new(); local o=M.addObject(m,"x"); local a=M.addPrimitive(m,k,16,o); local ok=M.unwrap(m,128,128,2,"smart"); check(#a>0 and ok, k.." faces "..#a) end
-- loop cut 3
local m=M.new(); local o=M.addObject(m,"c"); M.addPrimitive(m,"cube",16,o); M.unwrap(m,64,64,2,"smart")
local e = M.edgeList(m)[1]; local n0=#m.faces
local ne = M.loopCut(m, e, nil, 3); local c=0 for _ in pairs(ne) do c=c+1 end
check(#m.faces==n0+12 and c==12, "loopcut x3 -> faces "..#m.faces.." edges "..c)
check(#M.loopCutPreview(m, M.edgeList(m)[1], nil, 2) > 0, "preview segs")
-- subdivide all
local all={} for i=1,#m.faces do all[i]=true end
local nf=#m.faces; M.subdivide(m, all); check(#m.faces==nf*4, "subdivide "..nf.."->"..#m.faces)
-- inset
local m2=M.new(); local o2=M.addObject(m2,"c"); M.addPrimitive(m2,"cube",16,o2)
local inner, rig = M.inset(m2, {[5]=true}); check(#m2.faces==10, "inset faces "..#m2.faces)
-- symmetrize: cube offset so asymmetric
local m3=M.new(); local o3=M.addObject(m3,"c"); M.addPrimitive(m3,"cube",16,o3,{4,0,0}); M.unwrap(m3,64,64,2,"smart")
local all3={} for i=1,#m3.faces do all3[i]=true end
M.loopCut(m3, (function() for _,k in ipairs(M.edgeList(m3)) do local a,b=M.edgeVerts(k); local p,q=m3.verts[a],m3.verts[b]; if math.abs(p[1]-q[1])>1 then return k end end end)(), nil, 1)
local added = M.symmetrize(m3, o3, 1); local mn,mx=M.bounds(m3)
check(math.abs(mn[1]+mx[1])<1e-6, "symmetrize bounds "..mn[1].." "..mx[1].." added "..added)
-- mirror face + frame
local m4=M.new(); local o4=M.addObject(m4,"c"); M.addPrimitive(m4,"cube",16,o4); M.unwrap(m4,64,64,2,"smart")
local right; for fi,f in ipairs(m4.faces) do local c=M.faceCenter(m4,f) if c[1]>7 then right=fi end end
local left = M.mirrorFace(m4, right); check(left and M.faceCenter(m4,m4.faces[left])[1]<-7, "mirror face")
local fr = M.faceFrame(m4, m4.faces[right]); local r=M.uvRect(m4.faces[right])
local p = M.frameToWorld(fr, r.x+2.5, r.y+3.5); local u,v = M.frameToUV(fr, p)
check(math.abs(u-(r.x+2.5))<1e-6 and math.abs(v-(r.y+3.5))<1e-6, "frame roundtrip")
-- exports
local stl = M.toSTL(m4,"cube"); check(stl:find("facet normal"), "stl")
local ply = M.toPLY(m4,64,64,"t.png"); check(ply:find("element face 6"), "ply")
local g = M.toGLTF(m4,64,64,"\137PNG"); check(g:find('"magFilter":9728'), "gltf "..#g)
check(M.base64("Man")=="TWFu" and M.base64("Ma")=="TWE=", "b64")
local f=io.open(app.params.out.."/t.gltf","w"); f:write(g); f:close()
