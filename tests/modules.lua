-- the hooks feature modules (src/x_*.lua) use
local SRC = app.params.src .. "/"
local FakeDlg = {}
FakeDlg.__index = function(t,k) if k=="data" then return {} end if k=="bounds" then return Rectangle(0,0,10,10) end return function(self) return self end end
Dialog = function() return setmetatable({}, FakeDlg) end
Timer = function() return { start=function() end, stop=function() end } end
local M = dofile(SRC.."mesh.lua"); local R = dofile(SRC.."render.lua")
local P = dofile(SRC.."panel.lua"); P.init(M,R,{preferences={}}); P._flat = true
local T = P._t(); local X = T.X
local function check(c, m) if not c then error("FAIL: "..m, 2) end print("ok  "..m) end
local spr = X.newSprite(64, 64)
T.buildModel(spr, "cube", 16, app.pixelColor.rgba(180,170,150)); P.open()
local S = P._state()
local log = {}
X.addTool("paint", { id="tst", icon={ "###", "#.#", "###" }, tip={ "Test", nil, "t" }, hint="test hint",
  down=function() log[#log+1]="down"; return true end, move=function() log[#log+1]="move" end,
  up=function() log[#log+1]="up" end, cancel=function() log[#log+1]="cancel" end }, "fill")
X.menuAdd("brush", { { text="Test Item", action=function() log[#log+1]="item" end } }, { after="Bigger Brush" })
X.menuAdd("testsub", function() return { { text="Sub", action=function() end } } end)
X.onKey(function(k) if k=="y" then log[#log+1]="key"; return true end end)
X.onOverlay(function() log.over = true end)
local modes, commits = {}, 0
X.on("mode", function(m) modes[#modes+1]=m end); X.on("commit", function() commits=commits+1 end)
local function paint() local img=Image(640,400,ColorMode.RGB); T.onPaint({context=img.context}) end
paint(); T.setMode("paint"); X.useTool("tst"); paint()
check(S.paintTool=="tst" and log.over and modes[#modes]=="paint", "tool, overlay, mode event")
local function ev(x,y) return { x=x, y=y, button=MouseButton.LEFT } end
T.down(ev(300,200)); T.move(ev(310,200)); T.up(ev(310,200))
T.down(ev(300,200)); T.key({ code="Escape" }); T.up(ev(300,200))
T.key({ code="KeyY" })
check(table.concat(log," ")=="down move up down cancel key", "tool drag, cancel, key: "..table.concat(log," "))
local at, big; for i, it in ipairs(T.menuItems("brush")) do if it~="-" then if it.text=="Test Item" then at=i elseif it.text=="Bigger Brush" then big=i end end end
check(at==big+1 and #T.menuItems("testsub")==1, "menu items")
T.setMode("object"); T.add("cube"); check(commits>0, "commit event")
