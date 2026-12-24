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
local X = T.X
T.setMode("object")
app.transaction("frames", function() spr:newFrame(1); spr:newFrame(2); spr:newFrame(3) end)
-- animate object 2: x +12 between frame 1 and 4
S.objSel = {[2]=true}; S.active = 2
app.frame = spr.frames[1]; T.siteChange(); key("KeyI")
app.frame = spr.frames[4]; T.siteChange(); paint()
key("KeyG"); local m = S.modal
for vi, o in pairs(m.orig) do S.mesh.verts[vi] = {o[1]+12, o[2], o[3]} end
m.op = { kind = "grab", move = {12,0,0} }; T.confirm(); paint()
local uid2 = tostring(S.mesh.objects[2].uid)
check(#X.animData().objs[uid2] == 2, "object 2 animated")
-- onion skin draws (frame 2 has both neighbours)
app.frame = spr.frames[2]; T.siteChange(); paint("p11_onion.png")
check(S.onionLines and S.onionLines[1] and #S.onionLines[1].lines > 0 and #S.onionLines[3].lines > 0, "onion skin lines for frames 1 and 3")
local t0 = os.clock(); for i = 1, 20 do S.sceneDirty = true; paint() end
print(string.format("   paint with onion: %.1f ms", (os.clock()-t0)*50))
-- duplicate: the copy gets the keys, moving it moves its whole animation
app.frame = spr.frames[4]; T.siteChange(); paint()
local undoBefore = nil
S.objSel = {[2]=true}; S.active = 2
key("KeyD", {shiftKey=true})
local m2 = S.modal
check(m2 and m2.anim and m2.anim.dupKeys, "duplicate starts a move with the keys")
for vi, o in pairs(m2.orig) do S.mesh.verts[vi] = {o[1], o[2], o[3]+20} end
m2.op = { kind = "grab", move = {0,0,20} }; T.confirm(); paint()
local no = #S.mesh.objects
local uidN = tostring(S.mesh.objects[no].uid)
local kN = X.animData().objs[uidN]
check(kN and #kN == 2 and kN[1].t[3] == 20 and kN[2].t[3] == 20 and kN[2].t[1] == 12, "copy has the keys, shifted by the move")
check(#S.mesh.objects == 3, "copy committed (3 objects)")
-- one undo removes copy and its keys together
app.command.Undo(); T.siteChange(); paint()
check(#S.mesh.objects == 2 and not X.animData().objs[uidN], "one undo removes copy + keys")
-- copy / paste keeps keys
S.objSel = {[2]=true}; S.active = 2
key("KeyC", {ctrlKey=true}); key("KeyV", {ctrlKey=true})
local np = #S.mesh.objects
check(np == 3 and X.animData().objs[tostring(S.mesh.objects[np].uid)], "paste keeps the animation")
app.command.Undo(); T.siteChange(); paint()
-- export glTF with animation (it would ask before replacing files)
for _, n in ipairs({ "anim_export.gltf", "pose_export.obj", "pose_export.mtl", "pose_export.png" }) do os.remove(OUT .. "/" .. n) end
NEXT_DATA = { ok=true, fmt="glTF (one file, texture inside)", path=OUT.."/anim_export", unit="16", hidden=false, anim=true, pose=true }
T.export()
local f = io.open(OUT.."/anim_export.gltf"); local txt = f:read("a"); f:close()
check(txt:find('"animations"') and txt:find('"path":"translation"'), "glTF has an animation")
-- OBJ in the current pose
app.frame = spr.frames[4]; T.siteChange(); paint()
NEXT_DATA = { ok=true, fmt="OBJ (+ MTL + PNG)", path=OUT.."/pose_export", unit="1", hidden=false, anim=true, pose=true }
T.export()
local f2 = io.open(OUT.."/pose_export.obj"); local obj = f2:read("a"); f2:close()
local maxX = -1e9
for x in obj:gmatch("\nv (%-?[%d%.]+) ") do maxX = math.max(maxX, tonumber(x)) end
local restMax = -1e9; for _, v in ipairs(S.mesh.verts) do restMax = math.max(restMax, v[1]) end
check(math.abs(maxX - (restMax + 12)) < 0.01, string.format("OBJ uses frame 4 pose (max x %.1f, rest %.1f)", maxX, restMax))
print("ALL DONE")
