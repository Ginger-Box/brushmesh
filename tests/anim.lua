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
-- BEVEL from Edit Mode, all edges of the cube, then adjust the width
T.setMode("edit"); T.setSelMode("edge")
for _, k in ipairs(M.edgeList(S.mesh)) do S.sel.edges[k] = true end
key("KeyB", {ctrlKey=true})
check(#S.mesh.faces == 32, "Ctrl+B bevels all 12 edges -> 26 faces ("..#S.mesh.faces..")")
check(S.adjust and S.adjust.title == "Adjust Bevel", "bevel adjust box")
local holes = 0
for _, f in ipairs(S.mesh.faces) do if not f.uv then holes = holes + 1 end end
check(holes == 0, "every face has UVs")
paint("p10_bevel.png")
local v0 = S.mesh.verts[1][1]
T.adjust("w", 2)   -- +1 px
check(#S.mesh.faces == 32 and S.adjust.params.w == 3, "width adjusted to 3")
app.command.Undo(); T.reload = nil
paint()
-- LATHE
T.setMode("object")
local nobj = #S.mesh.objects
X.latheDialog({ profile = {{0,0},{4,0},{6,3},{3,9},{3,12},{5,13}}, seg = 10 })
check(#S.mesh.objects == nobj + 1 and S.mesh.objects[#S.mesh.objects].name:match("Lathe"), "lathe object added")
check(S.adjust and S.adjust.kind == "lathe", "lathe adjust box")
local nf = #S.mesh.faces
T.adjust("seg", 2)
check(S.adjust.params.seg == 12 and #S.mesh.faces > nf, "lathe sides 10 -> 12")
paint("p10_lathe.png")
-- ANIMATION
T.setMode("object")
app.transaction("frames", function() spr:newFrame(1); spr:newFrame(2); spr:newFrame(3) end)
check(#spr.frames == 4, "4 frames")
local L = #S.mesh.objects
S.objSel = {[L]=true}; S.active = L
app.frame = spr.frames[1]; T.siteChange(); paint()
key("KeyI")
local data = X.animData()
local uid = tostring(S.mesh.objects[L].uid)
check(data.objs[uid] and #data.objs[uid] == 1 and data.objs[uid][1].f == 1, "I inserts a key on frame 1")
app.frame = spr.frames[4]; T.siteChange(); paint()
-- move it 10 along x with G X
local restX = S.mesh.verts[S.mesh.faces[#S.mesh.faces].v[1]][1]
T.startModal = T.startModal
key("KeyG"); key("KeyX")
S.modal.op = nil
-- drive the modal: fake the move directly through the op
local m = S.modal
for vi, o in pairs(m.orig) do S.mesh.verts[vi] = {o[1]+10, o[2], o[3]} end
m.op = { kind = "grab", move = {10,0,0} }
T.confirm(); paint()
data = X.animData()
check(#data.objs[uid] == 2 and data.objs[uid][2].f == 4 and data.objs[uid][2].t[1] == 10, "moving on frame 4 keys it")
check(S.mesh.verts[S.mesh.faces[#S.mesh.faces].v[1]][1] == restX, "rest shape unchanged")
local pm = X.posedMesh(3)
local pv = pm.verts[S.mesh.faces[#S.mesh.faces].v[1]]
check(math.abs(pv[1] - (restX + 20/3)) < 1e-6, string.format("frame 3 in between: %.2f", pv[1]))
-- rotate on frame 4 (around its own center)
local m2
key("KeyR"); m2 = S.modal
m2.op = { kind = "rotate", axis = {0,1,0}, ang = math.pi/2, center = m2.center }
T.confirm(); paint()
data = X.animData()
local q = data.objs[uid][2].q
check(math.abs(q[1] - math.cos(math.pi/4)) < 1e-6 and math.abs(data.objs[uid][2].t[1] - 10) < 1e-6, "rotation keyed, position kept")
-- undo removes the rotation key
app.command.Undo(); T.siteChange(); paint()
check(math.abs(X.animData().objs[uid][2].q[1] - 1) < 1e-6, "undo restores the key")
-- unanimated object still moves its shape when auto-key is off
S.objSel = {[1]=true}; S.active = 1
local before = S.mesh.verts[S.mesh.faces[1].v[1]][1]
key("KeyG"); local m3 = S.modal
for vi, o in pairs(m3.orig) do S.mesh.verts[vi] = {o[1]+4, o[2], o[3]} end
m3.op = { kind = "grab", move = {4,0,0} }
T.confirm(); paint()
check(S.mesh.verts[S.mesh.faces[1].v[1]][1] == before + 4 and not X.animData().objs[tostring(S.mesh.objects[1].uid)], "unanimated object moves its shape")
-- Alt+I deletes key on frame 4
S.objSel = {[L]=true}; S.active = L
key("KeyI", {altKey=true})
check(#X.animData().objs[uid] == 1, "Alt+I deletes the key here")
key("KeyZ", {ctrlKey=true})
S.objSel = {[L]=true}; S.active = L
key("KeyI", {shiftKey=true})
check(#X.animData().objs[uid] == 1, "Shift+I deletes the key too (Alt+I never arrives on a Mac)")
key("KeyZ", {ctrlKey=true})
-- edit mode shows rest
T.setMode("edit"); paint("p10_edit.png"); T.setMode("object"); paint("p10_obj.png")
-- frame stepping
app.frame = spr.frames[1]; T.siteChange()
key("ArrowRight"); check(app.frame.frameNumber == 2, "Right arrow: next frame")
-- RENDER all frames x 4 directions
NEXT_DATA = { ok=true, views="4 directions", anim="All frames", pitch=30, scale="2", light="Smooth light (round parts get gradients)",
  colors="Any colors", dither="No dithering", outline="Outside, darker shade", lines=true, clean=true, trim=true, bg=false, ms="100" }
T.renderSprites()
local out = app.sprite
check(#out.frames == 16 and #out.tags == 4 and out.tags[2].fromFrame.frameNumber == 5 and out.tags[2].toFrame.frameNumber == 8, "4 dirs x 4 frames, tags span frames")
local function strip(spr, name, zoom, from, to)
  from, to = from or 1, to or #spr.frames
  local n = to - from + 1
  local img = Image(spr.width * n, spr.height, ColorMode.RGB)
  for i = from, to do local cel = spr.layers[1]:cel(i); if cel then img:drawImage(cel.image, Point((i-from)*spr.width + cel.position.x, cel.position.y)) end end
  local big = Image(img); big:resize(img.width*zoom, img.height*zoom)
  local bg = Image(big.width, big.height, ColorMode.RGB); bg:clear(app.pixelColor.rgba(60,60,80)); bg:drawImage(big, Point(0,0))
  bg:saveAs(OUT.."/"..name)
end
strip(out, "p10_anim.png", 2, 1, 4)
-- preview path
app.sprite = spr; T.siteChange(); paint()
local res = X.bakeSprites({ views="8 directions", previewOnly=true, previewView=3, scale=1, light="Scene light (flat facets)", colors="Any colors", outline="No outline", trim=true })
check(res and #res.images == 1, "preview bakes one image")
print("ALL DONE")
