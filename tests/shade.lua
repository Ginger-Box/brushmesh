-- Shade for Me: the shading layer of every object
local SRC = app.params.src .. "/"
local OUT = app.params.out or "/tmp"
NEXT_DATA = nil
local FakeDlg = {}
FakeDlg.__index = function(t,k) if k=="data" then return rawget(t,"_data") end if k=="bounds" then return Rectangle(0,0,10,10) end return function(self, a) return self end end
FakeDlg.__newindex = function(t,k,v) rawset(t,"_set_"..k, v) end
Dialog = function(o) local d = NEXT_DATA or {}; NEXT_DATA = nil; return setmetatable({_data=d}, FakeDlg) end
Timer = function(o) return { start=function() end, stop=function() end } end
local M = dofile(SRC.."mesh.lua"); local R = dofile(SRC.."render.lua")
local P = dofile(SRC.."panel.lua"); local prefs = { stepsDone = true }; P.init(M,R,{preferences=prefs})
local UI = dofile(SRC .. "../tests/lib_ui.lua")
local T = P._t(); local X = T.X; local E = X.E
local px = app.pixelColor
local RED, BLUE, GREEN, BASE = px.rgba(255,0,0), px.rgba(0,0,255), px.rgba(0,255,0), px.rgba(180,170,150)
local CW, CH = 900, 560
local S, spr
local function paint(save)
  local img = Image(CW,CH,ColorMode.RGB)
  if save then T.onPaint({context=UI.wrap(img.context)}); img:resize(CW*2, CH*2); img:saveAs(OUT.."/sh_"..save..".png")
  else P._flat = true; T.onPaint({context=img.context}); P._flat = nil end
end
local function check(c, m) if not c then error("FAIL: "..tostring(m)..(S and S.msg and (" ["..S.msg.."]") or ""), 2) end print("ok  "..tostring(m)) end
local function noErr(m) if S.msgError then error("FAIL: "..m..": "..tostring(S.msg), 2) end end
local function ev(x,y,extra) local e={x=x,y=y,button=MouseButton.LEFT}; for k,v in pairs(extra or {}) do e[k]=v end; return e end
local function key(code, extra) local e={code=code}; for k,v in pairs(extra or {}) do e[k]=v end; T.key(e); paint() end
local function fg(c) app.fgColor = Color{ r = c & 255, g = (c>>8)&255, b = (c>>16)&255, a = c>>24 } end
local function brush(n) P._brush = { type = BrushType.SQUARE, size = n }; S.brush = n end
local function at(p) local x, y = R.project(S.V, p); return 26 + x * S.ps, 22 + y * S.ps end
local function drag(a, b, extra) local x, y = at(a); local u, v = at(b)
  T.move(ev(x,y)); T.down(ev(x,y,extra)); T.move(ev((x+u)/2,(y+v)/2,extra)); T.move(ev(u,v,extra)); T.up(ev(u,v,extra)); paint() end
local function click(p, extra) drag(p, p, extra) end
local function model(kind, w, h, size)
  spr = X.newSprite(w or 64, h or 64); T.buildModel(spr, kind or "cube", size or 16, BASE)
  if not P.isOpen() then P.open() end
  S = P._state(); T.attach(spr, true); S.msg, S.msgError = nil, nil
  S.cam.yaw, S.cam.pitch, S.cam.ortho = 0.7, 0.5, true; S.grid = false
  T.setMode("object"); paint(); return spr
end
local function count(l, c, fr) local cel, n = l:cel(fr or 1), 0; if cel then for it in cel.image:pixels() do if it() == c then n = n + 1 end end end return n end
local function faceBy(nx,ny,nz,oi) for fi,f in ipairs(S.mesh.faces) do local n=M.faceNormal(S.mesh,f); if f.o==(oi or 1) and n[1]*nx+n[2]*ny+n[3]*nz>0.99 then return fi end end end
-- what the model shows on its faces = what Aseprite's canvas shows there
local function agree(m)
  paint(); noErr(m)
  local ref = Image(spr.width, spr.height, ColorMode.RGB); ref:drawSprite(spr, X.curFrame())
  local bad, n, hid = 0, 0, E.hiddenSet()
  for fi, f in ipairs(S.mesh.faces) do if f.uv and not hid[f.o] then
    for k in pairs(X.faceCells(fi)) do local x, y = k%65536, k//65536
      n = n + 1
      if (S.texByObj[f.o].pix[y*spr.width+x+1] or 0) ~= ref:getPixel(x,y) then bad = bad + 1 end end end end
  check(bad == 0 and n > 0, m .. ": model = canvas (" .. bad .. " of " .. n .. " differ)")
end
-- colors the model shows, by 3D place: { ["x,y,z"] = color } (independent of UVs)
local function looks(oi)
  if S.texDirty then E.refreshTexture() end
  local t = {}
  for _, f in ipairs(S.mesh.faces) do if (not oi or f.o == oi) and f.uv then
    local fr, tex = M.faceFrame(S.mesh, f), S.texByObj[f.o]
    local nn = M.faceNormal(S.mesh, f)
    M.faceTexels(f, function(x, y) local p = M.frameToWorld(fr, x+.5, y+.5)
      t[string.format("%.1f,%.1f,%.1f,%.0f%.0f%.0f", p[1]+1e-6, p[2]+1e-6, p[3]+1e-6, nn[1], nn[2], nn[3])] = tex.pix[y*spr.width+x+1] end)
  end end
  return t
end
local function sameLooks(a, b) local d, n = 0, 0 for k, v in pairs(a) do n = n + 1; if b[k] ~= v then d = d + 1 end end return d == 0 and n > 0, d.." of "..n.." differ" end
local function place(oi, x) local vs = M.objectVerts(S.mesh, {[oi]=true}); local mn, mx = M.bounds(S.mesh, vs); for vi in pairs(vs) do S.mesh.verts[vi][1] = S.mesh.verts[vi][1] + x - (mn[1]+mx[1])/2 end T.commit('move'); paint() end
local function names() local t = {} for _, l in ipairs(X.allLayers(spr)) do t[#t+1] = l.name end return table.concat(t, " ") end


local function shadeL(oi) return X.taggedLayer(oi, "shade") end
local function hist(l, fr) local h, n = {}, 0; for it in l:cel(fr or 1).image:pixels() do local v = it(); if v>>24 > 0 then if not h[v] then h[v] = 0; n = n + 1 end h[v] = h[v] + 1 end end return h, n end
-- texels that differ from all neighbours of their face
local function specks(oi)
  local pix, n, all = S.texByObj[oi].pix, 0, 0
  for fi, f in ipairs(S.mesh.faces) do if f.o == oi then local c = X.faceCells(fi)
    for k in pairs(c) do local x, y = k%65536, k//65536; local same, any = false, 0
      for _, d in ipairs({{1,0},{-1,0},{0,1},{0,-1}}) do if c[(y+d[2])*65536+x+d[1]] then any = any + 1; if pix[(y+d[2])*spr.width+x+d[1]+1] == pix[y*spr.width+x+1] then same = true end end end
      all = all + 1; if any > 2 and not same then n = n + 1 end end end end
  return n, all
end

---- one click
model("cube", 128, 128); T.add("cylinder"); S.adjust = nil; place(2, 14); T.add("sphere"); S.adjust = nil; place(3, -16); paint()
local base = Image(X.objLayer(1):cel(1).image)
local nl = #spr.layers; T.setMode("paint"); local keep = app.layer; paint()
X.shadeForMe(); paint(); noErr("shade")
check(#spr.layers == nl + 3 and shadeL(1) and shadeL(2) and shadeL(3), "one layer per object: " .. names())
check(X.objLayer(1):cel(1).image:isEqual(base) and app.layer == keep and not S.shading, "the painting is untouched, the active layer stays: " .. S.msg)
agree("shaded")
do local h, n = hist(shadeL(1)); check(n >= 3 and n <= 5, "clean tones: " .. n) end
for oi = 1, 3 do local n, all = specks(oi); check(n <= all * 0.004, "no specks on object " .. oi .. ": " .. n .. " of " .. all) end
-- contact: the two cubes' sides that touch get darker near the other object
app.command.Undo(); paint(); check(#spr.layers == nl, "one undo"); app.command.Redo(); paint(); check(#spr.layers == nl + 3, "redo"); agree("redo")
-- top lighter than front lighter than right side
local function mid(nx, ny, nz) local f = S.mesh.faces[faceBy(nx,ny,nz)]; local r = M.uvRect(f); return S.texByObj[1].pix[(r.y+r.h//2)*spr.width+r.x+r.w//2+1] end
local function lum(p) return (p&255) + ((p>>8)&255) + ((p>>16)&255) end
check(lum(mid(0,1,0)) > lum(mid(0,0,1)) and lum(mid(0,0,1)) > lum(mid(1,0,0)) and mid(0,1,0) == BASE, "top, front and side have their own tone, the lit one is the painted color")
paint("one")
---- again: the same layer
shadeL(1).opacity = 128; shadeL(1).name = "My shade"; X.shadeForMe(); paint(); noErr("again")
check(#spr.layers == nl + 3 and shadeL(1).opacity == 128 and shadeL(1).name == "My shade", "again: updated, opacity and name stay")
shadeL(1).opacity = 255; shadeL(2).isVisible = false; X.shadeForMe(); check(shadeL(2).isVisible, "a hidden one is shown again")
shadeL(2).isEditable = false; local okk, err = pcall(X.shadeModel); check(not okk and err:find("locked"), "a locked one is left alone: " .. tostring(err)); shadeL(2).isEditable = true; S.busy = false
-- repainting below keeps the shading (see-through)
X.setPaintLayer(X.objLayer(1)); S.paintTool = "fill"; fg(RED); click({ 4, 12, 8 }); paint(); check(not S.msg:find("covers"), "painting under it shows"); agree("repainted")
check(mid(0,0,1) ~= RED and (mid(0,0,1) & 255) > 100, "shade over the new color")

---- colors
for _, c in ipairs(X.SHADE.COLORS) do for _, look in ipairs(X.SHADE.LOOKS) do
  local o = { colors = c }; for k, v in pairs(look[2]) do o[k] = v end
  X.shadeModel(o); agree(look[1] .. ", " .. c)
end end
do local has = {}; for i = 0, #spr.palettes[1]-1 do has[spr.palettes[1]:getColor(i).rgbaPixel] = true end
  X.shadeModel({ colors = X.SHADE.COLORS[3], tones = 5 }); local h, bad = hist(shadeL(1)), 0; for c in pairs(h) do if not has[c] then bad = bad + 1 end end check(bad == 0, "palette colors only")
  check(shadeL(1).blendMode == BlendMode.NORMAL, "normal blend") end
for i, l in ipairs(X.SHADE.LIGHTS) do X.shadeModel({ light = l }); noErr(l) end
app.transaction("sun", function() spr.properties("pixel3d").scene = { light = "sun", az = 90, el = 10 } end); X.shadeModel({ light = X.SHADE.LIGHTS[6] }); paint(); check(lum(mid(1,0,0)) > lum(mid(0,0,-1)), "the scene's sun from the right")
-- only the selection
model("cube", 128, 128); T.add("cube"); S.adjust = nil; paint(); S.objSel = { [2] = true }; X.shadeModel({ who = X.SHADE.WHO[2] }); check(not shadeL(1) and shadeL(2), "selected objects only")
S.mesh.objects[1].hidden = true; X.objLayer(1).isVisible = false; X.pullLayers(); X.shadeModel(); check(not shadeL(1), "hidden objects are left out"); X.objLayer(1).isVisible = true; X.pullLayers()

---- holes stay holes, other paint layers count
model("cube", 64, 64); T.setMode("paint"); S.paintTool = "erase"; brush(4); click({ 0, 8, 8 }); X.addPaintLayer(1, "Over"); S.paintTool = "draw"; fg(RED); click({ 8, 8, 0 }); X.shadeModel({ colors = X.SHADE.COLORS[2] }); paint(); agree("holes")
do local f = S.mesh.faces[faceBy(0,0,1)]; local n = 0; for k in pairs(X.faceCells(faceBy(0,0,1))) do if S.texByObj[1].pix[k//65536*spr.width+k%65536+1] == 0 then n = n + 1 end end check(n == 16, "a hole of 16 px stays: " .. n) end
do local h = hist(shadeL(1)); local red = 0; for c, n in pairs(h) do if (c&255) > 2*((c>>8)&255) then red = red + n end end check(red == 16, "the shade of a paint layer above is made of its color: " .. red) end

---- odd UVs, tiny and stacked faces, empty model
model("sphere", 64, 64, 6); X.shadeModel({ size = 8 }); agree("tiny")
model("cube", 256, 256); T.setMode("uvedit"); X.uvKey("a"); X.uvApply("rot"); X.uvApply("scale", 2); X.uvApply("flipx"); T.setMode("object"); noErr("uv"); X.shadeModel(); agree("turned and scaled UVs"); check(({hist(shadeL(1))})[2] >= 3, "still toned")
prefs.uvStack = true; model("cube", 64, 64); prefs.uvStack = nil; X.shadeModel(); agree("stacked faces")
model("torus", 128, 128); X.shadeModel({ corners = "Strong", ground = true }); agree("torus")
model("empty", 64, 64); X.shadeForMe(); check(S.msg:find("Nothing"), S.msg)
---- concave: an L of two cubes in one object
model("cube", 128, 128); T.add("cube"); S.adjust = nil; place(2, 16); S.objSel = { [1] = true, [2] = true }; S.active = 1; T.join(); paint()
for vi, p in ipairs(S.mesh.verts) do if p[1] > 8.5 or (vi > 8) then p[2] = p[2] * 0.5 end end T.commit("low"); X.shadeModel({ edges = false }); paint(); noErr("L")
do local fr = S.mesh.faces; local n = 0; for fi, f in ipairs(fr) do local nn = M.faceNormal(S.mesh, f); local c = M.faceCenter(S.mesh, f); if nn[2] > 0.9 and c[2] < 9 then
    local frm = M.faceFrame(S.mesh, f); local near, far = M.frameToUV(frm, { 8.5, 8, 0.5 }); local a = S.texByObj[1].pix[math.floor(far)*spr.width+math.floor(near)+1]; near, far = M.frameToUV(frm, { 20.5, 8, 0.5 }); local b = S.texByObj[1].pix[math.floor(far)*spr.width+math.floor(near)+1]
    if lum(a) < lum(b) then n = n + 1 end end end check(n == 1, "darker where the wall meets the step") end
paint("L")

---- frames
model("cube", 64, 64); X.newFrame(); X.newFrame(); X.shadeModel(); paint(); noErr("frames")
do local l = shadeL(1); check(#l.cels == 3 and l:cel(1).image.id == l:cel(3).image.id, "the same on all frames: linked cels") end
X.shadeModel(); check(#shadeL(1).cels == 3 and #spr.layers == 2, "again with frames")
app.frame = spr.frames[2]; T.siteChange(); T.setMode("paint"); X.setPaintLayer(X.objLayer(1)); S.paintTool = "draw"; brush(5); fg(BLUE); click({ 0, 8, 8 }); X.shadeModel({ colors = X.SHADE.COLORS[2] }); agree("frame 2"); app.frame = spr.frames[1]; T.siteChange(); agree("frame 1")
do local l = shadeL(1); check(not l:cel(1).image:isEqual(l:cel(2).image) and l:cel(1).image:isEqual(l:cel(3).image), "each frame has its own shade") end

---- the dialog: live preview, nothing written until OK
model("cube", 64, 64); S.shading = true; paint()
do
  local handlers, onShow = {}, nil
  local Old = Dialog
  local function fake(ok)
    Dialog = function() local dlg = { data = { ok = ok } }
      return setmetatable(dlg, { __index = function(_, k) return function(self, a)
        if k == "show" then onShow(self) elseif k == "modify" then self.data[a.id] = a.option or a.value or (a.selected ~= nil and a.selected)
        elseif type(a) == "table" and a.id and k ~= "button" then local v = a.option; if v == nil then v = a.value end; if v == nil then v = a.selected end; self.data[a.id] = v; handlers[a.id] = a.onchange or a.onclick end
        return self end end }) end
  end
  local n0, before = #spr.layers, { table.unpack(S.texByObj[1].pix) }
  local function differs() paint(); local d = 0; for i, p in ipairs(S.texByObj[1].pix) do if p ~= before[i] then d = d + 1 end end return d end
  local seen = {}
  onShow = function(d) seen[1] = differs(); d.data.look = X.SHADE.LOOKS[2][1]; handlers.look(); seen[2] = differs(); check(d.data.tones == 2 and d.data.edges == false, "a look sets the sliders"); d.data.strength = 80; handlers.strength(); seen[3] = differs(); check(#spr.layers == n0, "nothing is written") end
  fake(false); X.shadeDialog(); check(seen[1] > 100 and seen[2] > 100, "live preview on the model"); check(differs() == 0 and S.shading and #spr.layers == n0, "Cancel leaves no trace")
  fake(true); X.shadeDialog(); noErr("dialog"); agree("dialog"); check(#spr.layers == n0 + 1 and prefs.shade.tones == 2 and prefs.shade.strength == 80, "OK shades and remembers")
  onShow = function(d) paint(); check(differs() > 0, "preview over the existing layer") end; fake(false); X.shadeDialog(); agree("cancel over the existing layer"); prefs.shade = nil
  Dialog = Old
end
---- in the menus
do local n = 0; for _, c in ipairs(X.commands()) do if (c.text == "Shade for Me" or c.text == "Shading Look...") then n = n + 1 end end check(n == 2, "commands") 
  for _, w in ipairs({ "light", "shadow", "ambient occlusion" }) do local hitc = false; for _, e in ipairs(X.findMatches(X.commands(), w)) do if (e.c or e).text == "Shade for Me" then hitc = true end end check(hitc, "found with \"" .. w .. "\"") end end
CW, CH = 640, 400; T.setMode("paint"); T.openMenu("brush", 100, 22); paint("brush"); S.menu = nil; T.openMenu("layer", 100, 22); paint("layer"); S.menu = nil

---- the view's Shading stays off for this model only
do local a = model("cube", 64, 64, 16); S.shading = true; X.shadeModel({ flatView = true }); check(S.shading == false, "own Shading off on the shaded model"); local keep = {}; X.keepView(S)
local b = X.newSprite(64, 64); T.buildModel(b, "cube", 16, app.pixelColor.rgba(180,170,150)); app.sprite = b; T.attach(b, true); check(S.shading == true, "the next model is shaded by the view") end

---- speed
model("cube", 128, 128, 38); T.add("sphere"); S.adjust = nil; paint(); do local t = os.clock(); X.shadeModel({ corners = "Strong", size = 8 }); t = os.clock() - t; print(string.format("  %dx%d: %.2f s", spr.width, spr.height, t)); check(t < 1, "128x128 in under a second") end
model("sphere", 1024, 1024, 150); S.primSize = 100; T.add("cube"); S.adjust = nil; paint(); check(#S.mesh.faces > 20, "big model: " .. #S.mesh.faces .. " faces"); do local t = os.clock(); X.shadeModel({ corners = "Strong", size = 8 }); t = os.clock() - t; print(string.format("  %dx%d: %.2f s", spr.width, spr.height, t)); check(t < 5, "1024x1024 in a few seconds")
  local said; local TT = Timer; Timer = function(o) return { start = function() said = S.msg; o.ontick() end, stop = function() end } end; X.shadeForMe(); Timer = TT; check(said and said:find("few seconds"), "big ones say so first"); noErr("big") end
