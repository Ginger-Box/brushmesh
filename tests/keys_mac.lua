-- x_keys.lua: keys the Mac menu bar takes away come back as keys of the panel;
-- paint layers of a ready walk are shared by all frames
local L = dofile(app.params.src .. "/../tests/lib_paint.lua")
local X, T, P = L.X, L.T, L.P
local M, UI = L.M, L.UI
L.open(64, 64, "cube", 16); L.paint()
local S = L.S
X.MAC = true
local on = true; X.mouseOnPanel = function() return on end
local function cmd(name, params) local ev = { name = name, params = params or {}, stopPropagation = function(e) e.stopped = true end }; X.stolenKey(ev); L.paint(); return ev.stopped end
T.setMode("object"); S.objSel = { [1] = true }; S.active = 1; S.mouse = { x = 200, y = 150, lx = 174, ly = 128 }
L.check(cmd("Stroke") and S.modal and S.modal.kind == "scale", "S = scale"); T.key { code = "Escape" }
cmd("Stroke"); L.check(cmd("PlayAnimation") and not S.modal, "Enter confirms"); L.check(not cmd("PlayAnimation"), "Enter with nothing to confirm plays")
on = false; L.check(not cmd("Stroke") and not S.modal, "mouse elsewhere: Aseprite's own"); on = true
L.check(not cmd("CanvasSize", { ui = false }), "a script's command passes")
L.check(not cmd("Undo"), "other commands pass")
X.openFind(); cmd("Stroke"); cmd("FrameProperties"); cmd("Fill"); cmd("CanvasSize"); L.check(S.find.q == "spfc", "typed into the search: " .. S.find.q); S.find = nil
T.setMode("paint"); S.paintTool = "draw"; cmd("Stroke"); L.check(S.paintTool == "selrect", "S = select"); cmd("FrameProperties"); L.check(S.paintTool == "pattern", "P = pattern")
T.setMode("object"); S.objSel = { [1] = true }
L.check(cmd("Copy"), "Cmd+C taken"); L.check(cmd("Paste") and #S.mesh.objects == 2, "Cmd+V pastes the object")
if S.modal then T.key { code = "Enter" } end
L.check(cmd("Cut") and #S.mesh.objects == 2 and S.msg:find("delete"), "Cmd+X in Object Mode never cuts the texture")
T.setMode("edit"); L.check(cmd("Cut"), "nor in Edit Mode")
X.MAC = false; L.check(cmd("Copy") and not cmd("Stroke"), "Windows: Ctrl+C is taken after a dialog, menu letters are not"); X.MAC = true
do   -- Windows: a spare Enter stays in the panel, or Aseprite plays and keeps the keyboard
  X.MAC = false; local stopped, n = false, #S.sprite.frames
  local function enter() stopped = false; T.key { code = "Enter", key = "", stopPropagation = function() stopped = true end } end
  enter(); L.check(stopped and not S.playTimer, "Windows: spare Enter, one frame: nothing happens")
  S.sprite:newFrame(1); enter(); L.check(stopped and S.playTimer, "Windows: spare Enter plays"); enter(); L.check(not S.playTimer, "and stops")
  while #S.sprite.frames > n do S.sprite:deleteFrame(#S.sprite.frames) end; X.MAC = true
end
S.noKeys = nil; X.renameObject(1); L.check(S.noKeys, "after a dialog the status bar says to click the view")
T.down({ x = 200, y = 150, button = MouseButton.LEFT }); T.up({ x = 200, y = 150, button = MouseButton.LEFT }); L.check(not S.noKeys, "a click brings the keys back")
T.setMode("paint"); on = false; X.clip.outside = nil; cmd("Copy"); L.check(X.clip.outside, "a copy on the canvas is noticed"); on = true
T.setMode("paint"); S.find, S.help = nil, nil
T.key { code = "NumpadDivide", key = "/" }; L.check(S.find, "/ finds"); S.find = nil
T.key { code = "NumpadDivide", key = "/", shiftKey = true }; L.check(S.help and not S.find, "Shift+/ on a Mac: help"); S.help = nil
T.key { code = "Digit7", key = "?", shiftKey = true }; L.check(S.help, "? of another keyboard layout"); S.help = nil
-- the ready walk
while app.sprite do app.sprite:close() end
X.readyModel("character", true); S = P._state(); L.S = S; L.paint()
local spr = S.sprite; L.check(#spr.frames == 8, "8 frames")
local l = X.addPaintLayer(1, "Details"); L.paint()
L.check(l.isContinuous and #l.cels == 8, "a new paint layer reaches all frames")
local img = Image(spr.width, spr.height, ColorMode.RGB); img:drawPixel(3, 3, 0xff0000ff)
app.transaction(function() X.setCelImage(l, spr.frames[2], img) end)
for _, m in ipairs { "paint", "edit", "object" } do
  T.setMode(m); app.frame = 2; L.paint()
  local kept; T.key { code = "ArrowRight", stopPropagation = function() kept = true end }
  L.check(kept and app.frame.frameNumber == 3, "arrow key steps in " .. m)
  kept = nil; T.key { code = "ArrowUp", stopPropagation = function() kept = true end }; L.check(kept, "arrow up stays here in " .. m)
end
T.setMode("paint")
app.frame = 1; L.paint(); L.check(cmd("GotoNextFrame") and app.frame.frameNumber == 2, "arrow: the panel steps, so it keeps the keyboard")
L.check(cmd("GotoPreviousFrame") and app.frame.frameNumber == 1, "and back")
for i = 1, 8 do L.check(l:cel(i).image:getPixel(3, 3) == 0xff0000ff, "painted once, seen on frame " .. i) end
-- Enter in the command search: Aseprite does not play, even when the command fails
T.key { code = "Slash", key = "/" }
L.check(S.find ~= nil, "the search is open")
local run = X.findRun
X.findRun = function() S.find = nil; error("refused") end
local ev = { name = "PlayAnimation", params = {}, stopPropagation = function(e) e.stopped = true end }
X.stolenKey(ev); L.check(ev.stopped and S.msgError, "Enter stays here when the command fails")
X.findRun = run; S.msg, S.msgError = nil, nil
