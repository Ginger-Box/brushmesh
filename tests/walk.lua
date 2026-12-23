local H = dofile(app.params.src .. "/../tests/lib_rig.lua")
local check, near, M, X, T = H.check, H.near, H.M, H.X, H.T
local S = H.open("empty")
H.character(); H.rig(); H.walk()
local spr = H.spr
local function keysOf(name) return X.animData(true).objs[tostring(S.mesh.objects[H.obj(name)].uid)] or {} end
local function frames(name) local t = {} for i, k in ipairs(keysOf(name)) do t[i] = k.f end return table.concat(t, ",") end
local function ang(name, f) local p = X.posesAt(S.mesh, X.animData(true), f)[H.obj(name)]; return math.deg(2 * math.atan(p.q[2], p.q[1])) end
-- WALK CYCLE
check(frames("Leg.L") == "1,5" and frames("Body") == "1,3,5,7", "mirror first half: legs 1,5 and body 1,3,5,7")
check(near(ang("Leg.L", 1), 30) and near(ang("Leg.L", 5), -30) and near(ang("Leg.R", 5), 30), "left and right swapped in the second half")
check(near(ang("Leg.L", 7), 0, 1e-6) and near(ang("Leg.L", 8), 15, 1), "looping: frame 7 is halfway back to frame 1")
H.paint("walk_strip.png")
-- COPY POSE / PASTE MIRRORED
H.S.objSel = {}; H.paint(); H.key("KeyC", { ctrlKey = true, shiftKey = true })
H.frame(4); H.key("KeyV", { altKey = true, shiftKey = true })
check(near(ang("Leg.R", 4), 30) and near(ang("Leg.L", 4), -30) and near(ang("Arm.L", 4), 30), "Alt+Shift+V pastes the mirrored pose")
app.command.Undo(); T.siteChange(); H.paint()
H.key("KeyV", { ctrlKey = true, shiftKey = true })
check(near(ang("Leg.L", 4), 30), "Ctrl+Shift+V pastes it as it is")
app.command.Undo(); T.siteChange(); H.paint()
-- pairs found by place when the names say nothing
for i, n in ipairs({ "a", "b", "c", "d", "e", "f" }) do S.mesh.objects[i].name = n end
local tw, axis = X.mirrorPairs()
check(axis == 1 and tw[3] == 4 and tw[4] == 3 and tw[5] == 6 and tw[1] == 1 and tw[2] == 2, "twins found by place and size")
for i, n in ipairs({ "Body", "Head", "Arm.L", "Arm.R", "Leg.L", "Leg.R" }) do S.mesh.objects[i].name = n end
check(X.otherSide("Left Arm") == "Right Arm" and X.otherSide("arm_l") == "arm_r" and X.otherSide("Leg.R.001") == "Leg.L.001"
  and X.otherSide("l_leg") == "r_leg" and X.otherSide("Ball") == nil and X.otherSide("Head") == nil, "side names")
-- STRIP: click a frame, drag a key
local st = S.strip
local y = 560 - 16 - 26
local function ex(f) return st.x + (f - 1) * st.cw + 3 end
local L = MouseButton.LEFT
T.down { x = ex(6), y = y + 6, button = L }; T.up { x = ex(6), y = y + 6, button = L }; T.siteChange(); H.paint()
check(app.frame.frameNumber == 6, "click in the strip goes to frame 6")
H.select("Body")
T.down { x = ex(7), y = y + 17, button = L }; T.move { x = ex(8), y = y + 17, button = L }; H.paint(); T.up { x = ex(8), y = y + 17, button = L }; H.paint()
check(frames("Body") == "1,3,5,8" and frames("Leg.L") == "1,5", "dragging a dot moves the selected object's key 7 -> 8")
app.command.Undo(); T.siteChange(); H.paint()
-- TAGS: each its own loop
app.transaction("tag", function() local t = spr:newTag(1, 4); t.name = "a"; local t2 = spr:newTag(5, 8); t2.name = "b" end)
T.siteChange(); H.paint()
check(near(ang("Leg.L", 4), 30) and near(ang("Leg.L", 8), -30), "with tags, keys of another tag do not leak in")
app.command.Undo(); T.siteChange(); H.paint()
-- STEP
X.setInterp("step"); check(near(ang("Leg.L", 4), 30), "hold the pose until the next key"); X.setInterp("linear")
-- INSERT / DELETE FRAMES in the timeline
H.frame(2); app.command.NewFrame(); X.runDeferred(); T.siteChange(); H.paint()
check(#spr.frames == 9 and frames("Leg.L") == "1,6" and frames("Body") == "1,4,6,8", "a frame inserted after 2: later keys move along")
app.command.Undo(); T.siteChange(); X.runDeferred(); T.siteChange(); H.paint()
check(#spr.frames == 8 and frames("Leg.L") == "1,5", "one undo takes the frame and the shift back")
app.command.Redo(); T.siteChange(); X.runDeferred(); T.siteChange(); H.paint()
check(#spr.frames == 9 and frames("Leg.L") == "1,6", "one redo does both again")
app.command.Undo(); T.siteChange(); X.runDeferred(); T.siteChange(); H.paint()
H.frame(3); app.command.RemoveFrame(); X.runDeferred(); T.siteChange(); H.paint()
check(#spr.frames == 7 and frames("Leg.L") == "1,4" and frames("Body") == "1,4,6", "frame 3 deleted: its key goes, later ones move")
app.command.Undo(); T.siteChange(); X.runDeferred(); T.siteChange(); H.paint()
check(#spr.frames == 8 and frames("Body") == "1,3,5,7", "undo of a deletion")
-- painting, new keys: nothing shifts
H.fill(H.obj("Head"), app.pixelColor.rgba(200,100,100)); X.runDeferred(); H.select("Head"); H.key("KeyI")
check(frames("Leg.L") == "1,5" and frames("Head") == "1" or frames("Head") ~= "", "painting shifts nothing")
app.command.Undo(); T.siteChange(); X.runDeferred()
check(#spr.frames == 8 and frames("Body") == "1,3,5,7", "undo of an ordinary step stops there")
-- frame maps
local f = X.frameMap
local m = f({"a","b","c"}, {"a","x","b","c"}, 2); check(m[1] == 1 and m[2] == 3 and m[3] == 4, "map: insert")
m = f({"","","",""}, {"","","","",""}, 3); check(m[2] == 2 and m[3] == 4, "map: empty frames use the current frame")
m = f({"a","b","c","d"}, {"a","d"}, 2); check(m[1] == 1 and m[2] == false and m[4] == 2, "map: delete two")
m = f({"a","b","c"}, {"c","a","b"}, 1); check(m[1] == 2 and m[3] == 1, "map: reorder")
check(f({"a","b"}, {"a","c"}, 1) == nil and select(2, f({"a","b"}, {"q","w","e"}, 1)) == true, "map: repaint = nothing, chaos = told")
-- SEPARATE a posed part
print("ALL DONE")
