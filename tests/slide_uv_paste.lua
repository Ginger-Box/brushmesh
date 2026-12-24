local SRC = app.params.src .. "/"
local OUT = app.params.out or "/tmp"
NEXT_DATA = nil
local FakeDlg = {}
FakeDlg.__index = function(t,k) if k=="data" then return rawget(t,"_data") end if k=="bounds" then return Rectangle(0,0,10,10) end return function(self, a) return self end end
FakeDlg.__newindex = function(t,k,v) rawset(t,"_set_"..k, v) end
Dialog = function(o) local d = NEXT_DATA or {}; NEXT_DATA = nil; return setmetatable({_data=d}, FakeDlg) end
Timer = function(o) return { start=function() end, stop=function() end } end
local M = dofile(SRC.."mesh.lua"); local R = dofile(SRC.."render.lua")
local P = dofile(SRC.."panel.lua"); local prefs = {}; P.init(M,R,{preferences=prefs})
P._flat = true
local T = P._t()
local function cnt(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
local function check(c, m) if not c then error("FAIL: "..m, 2) end print("ok  "..m) end

local spr = Sprite(64,64,ColorMode.RGB)
T.buildModel(spr, "cube", 16, app.pixelColor.rgba(180,170,150))
assert(pcall(P.open))
local S = P._state()
local CW, CH = 900, 560
local function paint(save)
  local img = Image(CW,CH,ColorMode.RGB)
  local t0=os.clock(); T.onPaint({context=img.context}); local dt=(os.clock()-t0)*1000
  if save then img:saveAs(OUT.."/"..save) end
  if S.msg and S.msgError then print("  ERR:", S.msg) end
  return dt
end
local function ev(x,y,btn,extra) local e={x=x,y=y,button=btn or MouseButton.LEFT}; for k,v in pairs(extra or {}) do e[k]=v end; return e end
local function key(code, extra) local e={code=code}; for k,v in pairs(extra or {}) do e[k]=v end; T.key(e); paint() end
local function layerOf(oi) return T.layerMap()[S.mesh.objects[oi].uid] end
local function opaqueIn(layer, oi)
  local cel = layer:cel(1); if not cel then return 0, 0 end
  local img = Image(spr.width, spr.height, ColorMode.RGB); img:drawImage(cel.image, cel.position)
  local op, tot = 0, 0
  for _, f in ipairs(S.mesh.faces) do if f.o == oi then local r = M.uvRect(f)
    for y=r.y,r.y+r.h-1 do for x=r.x,r.x+r.w-1 do tot=tot+1; if (img:getPixel(x,y)>>24)>0 then op=op+1 end end end end end
  return op, tot
end


check(#spr.layers == 1 and layerOf(1) == spr.layers[1], "model layer tagged for Cube ("..spr.layers[1].name..")")
key("KeyA", {shiftKey=true}); key("Enter")
paint()
local function screenOf(p) local sx, sy = R.project(S.V, p); return 26 + sx*S.ps, 22 + sy*S.ps end
key("Home"); S.cam.yaw = 0.6; S.cam.pitch = 0.4; S.sceneDirty = true; paint()
-- loop cut from Object Mode via the menu action (setMode bug)
T.setMode("object"); S.objSel = {[1]=true}; S.active = 1
T.armLoopCut(); paint()
check(S.mode == "edit" and S.loopCut, "loop cut arms from Object Mode")
-- pick a vertical edge on the front
local a, b
for _, k in ipairs(M.edgeList(S.mesh, function(f) return f.o == 1 end)) do
  local p, q = M.edgeVerts(k); local P, Q = S.mesh.verts[p], S.mesh.verts[q]
  if P[3] > 7 and Q[3] > 7 and math.abs(P[1]-Q[1]) < 0.01 and P[1] > 7 then a, b = P, Q end
end
local ex, ey = screenOf({(a[1]+b[1])/2,(a[2]+b[2])/2,(a[3]+b[3])/2})
local nf = #S.mesh.faces
T.move(ev(ex, ey)); T.down(ev(ex, ey)); T.up(ev(ex, ey)); paint()
check(S.slide ~= nil, "slide starts after the click")
-- move the mouse toward the top end
local tx, ty = screenOf(b[2] > a[2] and b or a)
T.move(ev(ex + (tx-ex)*0.5, ey + (ty-ey)*0.5)); paint()
check(math.abs(S.slide.t - 0.75) < 0.07, string.format("slide follows mouse t=%.2f", S.slide.t))
check(math.abs(S.slide.t * 16 - math.floor(S.slide.t * 16 + 0.5)) < 1e-6, "slide snaps to whole pixels")
-- every new vertex at the same height (consistent side)
local ys = {}
for vi = #S.slide.backup.verts + 1, #S.mesh.verts do ys[#ys+1] = S.mesh.verts[vi][2] end
local same = true; for _, y in ipairs(ys) do if math.abs(y - ys[1]) > 1e-6 then same = false end end
check(#ys == 4 and same and math.abs(ys[1] - 8) > 0.5, "cut stays level across the ring at y="..ys[1])
T.down(ev(ex, ey)); T.up(ev(ex, ey)); paint()
check(S.slide == nil and #S.mesh.faces == nf + 4, "click places the cut")
app.command.Undo(); paint(); check(#S.mesh.faces == nf, "undo removes the cut")
-- UV editor: drag a corner
T.setMode("uvedit"); paint()
local f1 = S.mesh.faces[1]; local u0 = { f1.uv[1][1], f1.uv[1][2] }
S.uvSel = { [1] = true }; paint()
local vw = S.uvView
local cx, cy = 26 + vw.ox + u0[1]*vw.zoom, 22 + vw.oy + u0[2]*vw.zoom
T.down(ev(cx, cy)); T.move(ev(cx + 2*vw.zoom, cy + vw.zoom)); T.up(ev(cx + 2*vw.zoom, cy + vw.zoom)); paint()
local u1 = S.mesh.faces[1].uv[1]
check(u1[1] == u0[1] + 2 and u1[2] == u0[2] + 1, string.format("corner dragged %d,%d -> %d,%d", u0[1], u0[2], u1[1], u1[2]))
app.command.Undo(); paint(); check(S.mesh.faces[1].uv[1][1] == u0[1], "undo corner")
T.setMode("object"); paint()
-- copy / paste with pixels
local red = app.pixelColor.rgba(255,0,0)
app.transaction("dot", function() local l = layerOf(1); local img = Image(l:cel(1).image); local r = M.uvRect(S.mesh.faces[1])
  local p = l:cel(1).position; img:drawPixel(r.x+2-p.x, r.y+3-p.y, red); l:cel(1).image = img end)
S.texDirty = true
local fr1 = M.faceFrame(S.mesh, S.mesh.faces[1]); local r1 = M.uvRect(S.mesh.faces[1])
local P = M.frameToWorld(fr1, r1.x+2.5, r1.y+3.5)
S.objSel = {[1]=true}; S.active = 1
local n0 = #S.mesh.objects
key("KeyC", {ctrlKey=true}); key("KeyV", {ctrlKey=true})
local no = #S.mesh.objects
check(no == n0 + 1 and S.active == no, "paste makes a new object")
local pf; for fi, f in ipairs(S.mesh.faces) do if f.o == no then pf = pf or fi end end
local u, v = M.frameToUV(M.faceFrame(S.mesh, S.mesh.faces[pf]), P)
local l2 = layerOf(no); local p2 = l2:cel(1).position
check(l2:cel(1).image:getPixel(math.floor(u)-p2.x, math.floor(v)-p2.y) == red, "pasted object keeps its painting")
-- into another sprite
local spr2 = Sprite(32, 32, ColorMode.RGB)
T.buildModel(spr2, "cube", 8, app.pixelColor.rgba(100,100,100)); app.sprite = spr2; T.siteChange(); paint()
key("KeyV", {ctrlKey=true}); paint()
check(#S.mesh.objects == 2 and #spr2.layers == 2, "paste into another model: "..#S.mesh.objects.." objects, "..#spr2.layers.." layers")
print("ALL DONE")
