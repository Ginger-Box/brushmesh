KEEP = nil   -- the image being drawn on: made on the spot, it can be freed in use, and Aseprite crashes on Windows
-- The panel driven with mouse and keys: menus, submenus, search, right click,
-- camera, reference pictures, messages. Pictures: tests/out/ui_in_*.png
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
local UI = dofile(SRC .. "../tests/lib_ui.lua")
local T = P._t()
local S
local CW, CH = 900, 520
local function paint(save)
  local img = Image(CW,CH,ColorMode.RGB)
  T.onPaint({context=UI.wrap(img.context)})
  if save then img:resize(CW*2, CH*2); img:saveAs(OUT.."/ui_"..save..".png")
    for _, p in ipairs(UI.problems(CW, CH)) do print("  "..save.." "..p) end end
  if S and S.msg and S.msgError then print("  ERR:", S.msg); S.msg=nil end
end
local function check(c, m) if not c then error("FAIL: "..m, 2) end print("ok  "..m) end
local function ev(x,y,btn,extra) local e={x=x,y=y,button=btn or MouseButton.LEFT}; for k,v in pairs(extra or {}) do e[k]=v end; return e end
local function key(code, extra) local e={code=code}; for k,v in pairs(extra or {}) do e[k]=v end; T.key(e) end


prefs.pixelScale = 2
assert(pcall(P.open)); S = P._state()
local spr = app.sprite or Sprite(64,64,ColorMode.RGB)
CW,CH=640,400
T.buildModel(spr, "cube", 16, app.pixelColor.rgba(180,170,150)); T.attach(spr, true)
paint("in_steps")
local function hitOf(f) for _,h in ipairs(S.hits) do if f(h) then return h end end end
local function click(x,y,btn,extra) T.move(ev(x,y,btn,extra)); T.down(ev(x,y,btn,extra)); if P._state() then T.up(ev(x,y,btn,extra)); paint() end end
local function rowOf(m, text) for i,it in ipairs(m.items) do if it~="-" and it.text:sub(1,#text)==text then return i,it end end end
local function noErr(m) check(not S.msgError, m .. (S.msgError and (": " .. tostring(S.msg)) or "")) end

-- header: title click opens, sliding switches, submenu opens on hover, click runs
local hv = hitOf(function(h) return h.menu=="view" end)
click(hv.x+4, 8); check(S.menu and S.menu.name=="view", "click on View opens it")
local ho = hitOf(function(h) return h.menu=="object" end)
T.move(ev(ho.x+4, 8)); paint(); check(S.menu.name=="object", "sliding along the header switches menus")
T.move(ev(hv.x+4, 8)); paint()
local i, it = rowOf(S.menu, "Look From"); T.move(ev(S.menu.rect.x+30, it._y+5)); paint("in_submenu")
check(S.menu.child and S.menu.child.name=="viewpoint", "submenu opens on hover")
local r = S.menu.child.rect; check(r.x+r.w <= CW and r.y+r.h <= CH, "submenu inside the panel")
local _, top = rowOf(S.menu.child, "Top"); click(r.x+30, top._y+5)
check(not S.menu and S.cam.pitch > 1.5 and S.cam.ortho, "Top runs: looks down, flat projection")
-- orbit brings perspective back
T.down(ev(300,200,MouseButton.RIGHT)); T.move(ev(310,190,MouseButton.RIGHT)); T.move(ev(340,150,MouseButton.RIGHT)); T.up(ev(340,150,MouseButton.RIGHT)); paint()
check(not S.menu and not S.cam.ortho and S.cam.pitch < 1.5, "right drag orbits (no menu), perspective is back")
click(hv.x+4, 8); click(hv.x+4, 8); check(not S.menu, "second click on the title closes")
-- keyboard in menus
click(hv.x+4, 8); key("ArrowDown"); key("ArrowDown"); key("ArrowDown"); key("ArrowRight"); paint()
check(S.menu.child and S.menu.child.sel == 1, "arrow keys walk into a submenu")
key("Enter"); paint(); check(not S.menu and math.abs(S.cam.pitch) < 0.01, "Enter runs Front")
key("Numpad1", {ctrlKey=true}); check(math.abs(math.cos(S.cam.yaw)+1) < 0.01, "Ctrl+Num 1 = back")
-- short panel: every row of every menu can be reached with the wheel
CW,CH=380,260; paint()
for _, md in ipairs(T.X.MODES) do T.setMode(md[1]); paint()
  for _, name in ipairs(T.X.MENUS[md[1]]) do
    T.openMenu(name:lower(), 100, 22); paint()
    local got = {}
    for _ = 1, 40 do for k, x in ipairs(S.menu.items) do if x ~= "-" and x._y then got[k]=true
        if x._y + 16 > CH then error("row below the panel: "..x.text) end end end
      T.wheel(ev(S.menu.rect.x+20, S.menu.rect.y+40, nil, {deltaY=1})); paint() end
    for k, x in ipairs(S.menu.items) do if x ~= "-" and not got[k] then error("FAIL unreachable "..name.." "..x.text) end end
    S.menu=nil
  end end
check(true, "all menu rows reachable at 380x260")

-- the header never overlaps itself, at any width, in any mode
for w = 200, 760, 7 do CW=w
  for _, md in ipairs(T.X.MODES) do T.setMode(md[1]); paint()
    local hs = {}
    for _, h in ipairs(S.hits) do if h.y < 22 and h.x+h.w > 0 then hs[#hs+1]=h end end
    for a=1,#hs do for b=a+1,#hs do
      if hs[a].x < hs[b].x+hs[b].w and hs[b].x < hs[a].x+hs[a].w then
        error("FAIL header overlap at "..w.." "..md[1]) end end
      if hs[a].x+hs[a].w > w or hs[a].x < 0 then error("FAIL header outside "..w) end end
    -- status bar: hint and info do not touch
    local st = {}; for _, t in ipairs(UI.texts) do if t.y > CH-16 and #t.s>0 then st[#st+1]=t end end
    for a=1,#st do for b=a+1,#st do if st[a].x < st[b].x+st[b].w and st[b].x < st[a].x+st[a].w then error("FAIL status overlap at "..w.." "..md[1]..": "..st[a].s.." / "..st[b].s) end end end
  end end
check(true, "header and status bar never overlap, 200..760 px wide")

-- search
CW,CH=640,400; T.setMode("object"); paint()
local function find(str) key("F3"); for c in str:gmatch(".") do key(c==" " and "Space" or "Key"..c:upper()) end; paint(); return S.find.list[1] and S.find.list[1].c.text end
for q, want in pairs({ dithering="Render Sprites", light="Scene", bevel="Bevel", loop="Loop Cut", symmetrize="Symmetrize", mirror="Mirror X",
    keyframe="Insert Keyframe", export="Export", ["pack tight"]="Pack Tight", onion="Onion", spray="Spray", undo="Undo", grid="Floor grid", reference="Reference" }) do
  local got = find(q); check(got and got:find(want,1,true), "search '"..q.."' -> "..tostring(got)); key("Escape") end
check(find("spray")=="Spray", "search from Object Mode"); key("Enter"); paint()
check(S.mode=="paint" and S.paintTool=="spray" and not S.find, "Enter runs a command of another mode")
key("F3"); check(S.find.list[1].c.text=="Spray", "last command comes first"); paint("in_find_recent"); key("Escape")
T.setMode("object"); key("F3"); key("KeyZ"); key("KeyQ"); key("KeyQ"); key("Enter"); check(S.find, "Enter with no match does nothing"); paint("in_find_none"); key("Escape")
local other; for _, c in ipairs(T.X.commands()) do if c.text:find("Bevel",1,true) then other = c end end
check(other and other.mode=="edit" and S.mode=="object", "commands know their mode; the mode is kept")
-- keys that do arrive on a Mac
key("Slash"); check(S.find, "/ opens the search"); key("Escape")
for _, m in ipairs({ "object", "edit", "paint" }) do
  T.setMode(m); local was = S.mirror
  key("KeyM", {shiftKey=true}); check(S.mirror ~= was, "Shift+M toggles Mirror X in "..m); key("KeyM", {shiftKey=true})
end
T.setMode("object")
do
  local stopped = false
  T.key({ code="KeyQ", stopPropagation=function() stopped = true end })
  check(stopped, "a letter without a command does not reach Aseprite")
end
T.openMenu("view", 100, 22); key("KeyB"); check(S.find and S.find.q=="b" and not S.menu, "typing in a menu searches"); key("Escape")

-- right click
key("Home"); T.setView(35, 25); S.objSel = {}; paint()
local V = S.V; local vx, vy = 26, 22
local function scr(p) local x,y = R.project(R.setup(S.cam,S.B.w,S.B.h), p); return vx+x*S.ps, vy+y*S.ps end
local x, y = scr({0,8,0})
click(x, y, MouseButton.RIGHT); check(S.menu and S.menu.name=="context" and S.objSel[1], "right click selects the object and opens the menu")
paint("in_context"); check(rowOf(S.menu,"Duplicate") and rowOf(S.menu,"Delete"), "object menu")
key("Escape"); check(not S.menu, "Esc closes")
S.objSel={}; click(60, 60, MouseButton.RIGHT); check(S.menu and rowOf(S.menu,"Add"), "right click on nothing: Add..."); paint("in_context_empty"); S.menu=nil
T.setMode("edit"); T.setSelMode("face"); click(x, y, MouseButton.RIGHT); check(S.menu and rowOf(S.menu,"Extrude") and next(S.sel.faces), "face menu"); paint("in_context_face"); S.menu=nil
T.setMode("paint"); click(x, y, MouseButton.RIGHT); local ti, titem = rowOf(S.menu,"Tool"); check(ti, "paint menu")
T.move(ev(S.menu.rect.x+20, titem._y+4)); paint("in_context_paint"); check(#S.menu.child.items >= 9, "paint tools in the menu"); S.menu=nil
T.setMode("uvedit"); paint(); click(vx+S.uvView.ox+8*S.uvView.zoom, vy+S.uvView.oy+8*S.uvView.zoom, MouseButton.RIGHT)
check(S.menu and next(S.uvSel) and not S.drag, "UV menu selects the piece"); paint("in_context_uv"); S.menu=nil
T.setMode("edit"); T.armLoopCut(); click(x, y, MouseButton.RIGHT); check(not S.loopCut and not S.menu, "right click cancels a loop cut")
noErr("no errors so far")

-- object list
T.setMode("object"); T.add("sphere"); paint(); S.adjust=nil
local nb = #S.mesh.objects
T.setMode("paint"); paint(); local ox, oy = T.outlinerRect(); click(ox+40, oy+4); check(S.mode=="paint" and S.active==1, "list click keeps Paint mode")
T.setMode("uvedit"); paint(); ox, oy = T.outlinerRect(); click(ox+40, oy+20); check(S.mode=="uvedit" and S.active==2, "list click in UV shows that object")
click(ox+40, oy+4, MouseButton.RIGHT); check(S.menu and S.menu.name=="context" and S.mode=="object" and S.objSel[1], "right click on a list row"); S.menu=nil

-- camera: zoom keeps the point under the mouse, orbit keeps the selection in place
T.setMode("object"); S.objSel={}; key("Home"); paint()
for _, ortho in ipairs({ false, true }) do
  S.cam.ortho = ortho; S.autoPersp=nil; paint()
  local p = {6,16,6}; local ax, ay = scr(p)
  T.move(ev(ax,ay)); for _=1,6 do T.wheel(ev(ax,ay,nil,{deltaY=-1})) end
  local bx, by = scr(p); check(math.abs(ax-bx)+math.abs(ay-by) < 3, string.format("zoom to mouse ortho=%s: moved %.2f px", tostring(ortho), math.abs(ax-bx)+math.abs(ay-by)))
end
S.lowres=false; S.cam.ortho=false; key("Home"); S.objSel={[2]=true}; paint()
local c = T.X.orbitCenter(); local ax, ay = scr(c)
T.down(ev(300,200,MouseButton.MIDDLE)); T.move(ev(380,170,MouseButton.MIDDLE)); T.move(ev(450,230,MouseButton.MIDDLE)); T.up(ev(450,230,MouseButton.MIDDLE)); paint()
local bx, by = scr(c); check(math.abs(ax-bx)+math.abs(ay-by) < 3, string.format("orbit around the selection: center moved %.2f px", math.abs(ax-bx)+math.abs(ay-by)))
local d0=S.cam.dist; T.down(ev(300,200,MouseButton.RIGHT,{ctrlKey=true})); T.move(ev(300,150,MouseButton.RIGHT,{ctrlKey=true})); T.up(ev(300,150)); check(S.cam.dist<d0 and not S.menu, "Ctrl + right drag zooms")
key("Numpad4"); key("Backquote"); check(S.menu.name=="viewpoint", "` opens the list of views"); S.menu=nil
local tall = {W=CW,H=CH}; CW,CH=240,600; paint(); key("Home"); paint("in_tall")
local mnx, mxx = 1e9, -1e9; for _, v in ipairs(S.mesh.verts) do local px = scr(v); mnx=math.min(mnx,px); mxx=math.max(mxx,px) end
check(mnx >= 26 and mxx <= CW, string.format("Frame All fits a tall panel %.0f..%.0f", mnx, mxx)); CW,CH=tall.W,tall.H; paint()

-- messages: long ones wrap above the bar and go away
S.msg="The outline needs at least 2 points, and this sentence is made longer so that it has to be wrapped into more lines"; S.msgError=true; S.msgAt=os.time()
T.onPaint({context=UI.wrap((function() KEEP=Image(CW,CH,ColorMode.RGB); return KEEP.context end)())}); local parts=0; for _,t in ipairs(UI.texts) do if S.msg:find(t.s,1,true) and #t.s>10 then parts=parts+1 end end
check(parts>=2, "a long message is wrapped"); S.msgError=false; paint("in_message")
S.msg="old"; S.msgError=false; S.msgAt=os.time()-60; paint(); local seen; for _,t in ipairs(UI.texts) do if t.s=="old" then seen=true end end; check(not seen, "old messages disappear"); S.msg=nil

-- reference picture
local ref = Image(32,32,ColorMode.RGB); ref:clear(app.pixelColor.rgba(0,200,0)); for i=0,15 do for j=0,31 do ref:putPixel(i,j,app.pixelColor.rgba(200,0,0)) end end
local path = OUT.."/_ref.png"; ref:saveAs(path)
local nu = #spr.layers
T.X.refSave("front", { path=path, size=48, x=0, y=24, op=100, over=false })
S.outlinerOpen=false; S.grid=false; S.objSel={}
local function pix(px,py) local img=Image(CW,CH,ColorMode.RGB); T.onPaint({context=UI.wrap(img.context)}); return img:getPixel(math.floor(px),math.floor(py)) end
key("Numpad1"); key("Home"); paint(); check(not S.refNow, "the file is read after the repaint, not inside it"); T.X.runDeferred(); paint("in_ref_front")
local red, green = app.pixelColor.rgba(200,0,0), app.pixelColor.rgba(0,200,0)
local lx, ly = scr({-20,4,0}); local rx = scr({10,4,0})
check(pix(lx,ly)==red and pix(rx,ly)==green, "picture shows behind the model in Front view")
local mx,my = scr({0,8,8}); check(pix(mx,my)~=red and pix(mx,my)~=green, "the model covers it")
key("Numpad1",{ctrlKey=true}); paint("in_ref_back"); lx = scr({-20,4,0}); rx = scr({10,4,0}); check(pix(lx,ly)==red and pix(rx,ly)==green, "mirrored from behind")
key("Numpad3"); check(not S.refNow or pix(lx,ly)~=red, "not in Right view")
key("Numpad1"); T.X.orbit(0.3,0.2); paint(); check(not S.refNow and (R.BG>>24)==255, "hidden when turned away")
key("Numpad1"); T.X.refSave("front", { path=path, size=48, x=0, y=24, op=50, over=true }); paint("in_ref_over"); app.command.Undo(); paint(); check(T.X.refs().front.op==100, "undo restores the reference")
T.X.refSave("front", { path="/nope/x.png", size=48 }); T.onPaint({context=UI.wrap((function() KEEP=Image(CW,CH,ColorMode.RGB); return KEEP.context end)())}); T.X.runDeferred(); check(S.msgError and S.msg:find("not found",1,true), "missing file does not break the view")
S.msg=nil; S.msgError=nil
NEXT_DATA = { ok=true, path=path, size="20", x="1", y="10", op=40, over=true }; T.X.refDialog("top"); paint()
check(T.X.refs().top and T.X.refs().top.size==20 and T.X.refs().top.over and not S.refEdit and S.refNow, "reference dialog saves and shows Top"); noErr("dialog without errors")
local t0=os.clock(); for _=1,20 do S.sceneDirty=true; T.onPaint({context=(function() KEEP=Image(CW,CH,ColorMode.RGB); return KEEP.context end)()}) end
print(string.format("  20 frames %.0f ms", (os.clock()-t0)*1000))
key("F1"); paint("in_help"); T.wheel(ev(300,200,nil,{deltaY=1})); check(S.help.scroll>0, "help scrolls"); key("Escape"); check(not S.help, "help closes")
for _, h in ipairs(T.X.helpSections()) do local k={} for _, l in ipairs(h) do if k[l[1]] then error("FAIL key twice in "..h.title..": "..l[1]) end k[l[1]]=true end end
check(true, "help sheet: no key listed twice in a section")

-- every shape of the New Model dialog fits its default texture; indexed sprites can be converted
for _, sh in ipairs({ "cube","plane","cylinder","sphere","cone","pyramid","torus","empty" }) do local sp=Sprite(64,64,ColorMode.RGB); check(T.buildModel(sp, sh, 16, 0xff808080), "new model: "..sh); sp:close() end
local ix = Sprite(16,16,ColorMode.INDEXED); app.command.ChangePixelFormat { ui=false, format="rgb" }; check(ix.colorMode==ColorMode.RGB, "indexed to RGB")
