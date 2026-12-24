-- Frames added, removed, moved, reversed or copied while the 3D panel is
-- closed (or in another session): the keys must be on their frames again.
local SRC = app.params.src .. "/"
local OUT = app.params.out or "/tmp"
local FakeDlg = {}
FakeDlg.__index = function(t,k) if k=="data" then return {} end if k=="bounds" then return Rectangle(0,0,10,10) end return function(self) return self end end
Dialog = function() return setmetatable({}, FakeDlg) end
Timer = function() return { start=function() end, stop=function() end } end
local M = dofile(SRC.."mesh.lua"); local R = dofile(SRC.."render.lua")
local P = dofile(SRC.."panel.lua"); P.init(M,R,{preferences={}}); P._flat = true
local T = P._t(); local X = T.X
local function check(c, m) if not c then error("FAIL: "..m, 2) end end
local function paint() local img=Image(320,240,ColorMode.RGB); T.onPaint({context=img.context}) end
local S, uid
local function open(spr) app.sprite = spr; P.open(); S = P._state(); X.runDeferred(); paint(); uid = tostring(S.mesh.objects[1].uid) end
-- one key per frame in `keys`; its x says which frame it was made on
local function model(n, keys, linked)
  while app.sprite do app.sprite:close() end
  local spr = X.newSprite(48, 48); T.buildModel(spr, "cube", 8, app.pixelColor.rgba(180,170,150))
  open(spr); S.objSel = {[1]=true}; S.active = 1
  for i = 2, n do app.frame = spr.frames[i-1]; app.command.NewFrame{ content = linked and "cellinked" or "frame" } end
  X.runDeferred()
  local data = X.animData(); data.objs[uid] = {}
  for _, f in ipairs(keys) do table.insert(data.objs[uid], { f=f, t={f,0,0}, q={1,0,0,0}, s={1,1,1} }) end
  X.animWrite(data, "keys")
  -- the truth: a pixel in the corner says which frame this was
  if not linked then for i = 1, n do local c = spr.layers[1]:cel(i); local im = Image(c.image); im:drawPixel(0, 0, app.pixelColor.rgba(i,0,0)); c.image = im end end
  return spr
end
local function keysNow() local t = {}; for _, k in ipairs(X.animData().objs[uid] or {}) do t[#t+1] = k.t[1]..">"..k.f end return table.concat(t, " ") end
local function truth(spr, keys)
  local t = {}
  for i = 1, #spr.frames do local c = spr.layers[1]:cel(i); if c then local f = app.pixelColor.rgbaR(c.image:getPixel(0,0)); for _, k in ipairs(keys) do if k == f and not t["s"..k] then t[#t+1]=k..">"..i; t["s"..k]=true end end end end
  return table.concat(t, " ")
end
local ALL = {1,2,3,4,5,6}
local function closedOp(spr, fn) P.close(); fn(); open(spr) end
local function sel(spr, l) local f = {}; for _, i in ipairs(l) do f[#f+1] = spr.frames[i] end; app.range.frames = f end

local spr = model(6, ALL)
closedOp(spr, function() app.frame = 1; app.command.NewFrame() end)
check(keysNow() == "1>1 2>3 3>4 4>5 5>6 6>7", "copy of frame 1: "..keysNow())
app.command.Undo(); T.siteChange(); X.runDeferred()      -- (the keys)
closedOp(spr, function() app.command.Undo() end)
check(keysNow() == "1>1 2>2 3>3 4>4 5>5 6>6", "undo of both: "..keysNow())
closedOp(spr, function() spr:deleteFrame(3); app.frame = 1; app.command.NewFrame{content="empty"} end)
check(keysNow() == "1>1 2>3 4>4 5>5 6>6", "deleted + empty one: "..keysNow())
print("ok  copy, undo, delete with an empty frame")

spr = model(6, ALL)
closedOp(spr, function() sel(spr, {1,2,3,4,5,6}); app.command.ReverseFrames() end)
check(keysNow() == "6>1 5>2 4>3 3>4 2>5 1>6", "reversed: "..keysNow())
spr = model(6, ALL)
closedOp(spr, function() sel(spr, {2,3,4}); app.command.ReverseFrames() end)
check(keysNow() == truth(spr, ALL), "part reversed: "..keysNow())
print("ok  reversed")

-- save, close the file, change it without the panel, open again
spr = model(6, ALL)
local file = OUT .. "/frames_closed.aseprite"; spr:saveAs(file); P.close(); spr:close()
spr = app.open(file); spr:deleteFrame(2); app.frame = 4; app.command.NewFrame(); spr:saveAs(file); spr:close()
spr = app.open(file); open(spr)
check(keysNow() == "1>1 3>2 4>3 5>4 6>6", "another session: "..keysNow()); check(spr.isModified, "changed")
spr:saveAs(file); P.close(); spr:close(); spr = app.open(file); open(spr)
check(keysNow() == "1>1 3>2 4>3 5>4 6>6" and not spr.isModified, "opened again, nothing to do: "..keysNow())
print("ok  save, load, other session")

-- a file from an older version: no numbers. Same session: still followed.
spr = model(6, ALL)
do local p = spr.properties("pixel3d"); local a = p.anim; a.frames = nil; p.anim = a; for _, c in ipairs(spr.cels) do c.properties("pixel3d").t = nil end end
closedOp(spr, function() end); check(keysNow() == "1>1 2>2 3>3 4>4 5>5 6>6" and not spr.properties("pixel3d").anim.frames, "old file is left alone")
closedOp(spr, function() spr:deleteFrame(1) end); check(keysNow() == "2>1 3>2 4>3 5>4 6>5", "old file, same session: "..keysNow())
check(spr.properties("pixel3d").anim.frames, "numbers now")
print("ok  older files")

-- linked cels: all frames look alike
spr = model(6, {1,6}, true)
closedOp(spr, function() spr:deleteFrame(3) end)
check(keysNow() == "1>1 6>6" and S.msgError, "linked: kept, and said so: "..keysNow().." "..tostring(S.msg))
spr = model(6, {1,6}, true); app.frame = spr.frames[6]; spr.frames[6].duration = 0.5; spr.frames[1].duration = 0.5
closedOp(spr, function() end); check(keysNow() == "1>1 6>6" and not S.msgError, "linked, untouched: silent")
-- linked run, but the end is a picture of its own
spr = model(6, {1,5,6}, true)
do local c = spr.layers[1]:cel(6); spr:deleteCel(c); spr:newCel(spr.layers[1], 6, Image(48,48), Point(0,0)); X.animWrite(X.animData(), "x") end
closedOp(spr, function() spr:deleteFrame(2) end)
check(keysNow() == "1>1 5>4 6>5" and S.msgError, "linked + one own: "..keysNow().." "..tostring(S.msg))
print("ok  linked cels")

-- another layer deleted / added, cels repainted: nothing moves
spr = model(6, ALL)
closedOp(spr, function() local l = spr:newLayer(); for i=1,6 do spr:newCel(l, i, Image(4,4), Point(0,0)) end; local c = spr.layers[1]:cel(2); c.image = Image(48,48) end)
check(keysNow() == "1>1 2>2 3>3 4>4 5>5 6>6" and not S.msgError, "layer, repaint: "..keysNow()..tostring(S.msg))
closedOp(spr, function() app.frame = 3; app.layer = spr.layers[1]; app.command.ClearCel() end)
check(keysNow() == "1>1 2>2 3>3 4>4 5>5 6>6" and not S.msgError, "cleared cel: "..keysNow())
closedOp(spr, function() spr:deleteFrame(5) end); check(keysNow() == "1>1 2>2 3>3 4>4 6>5", "delete after that: "..keysNow())
print("ok  layers and cels")

-- random: many operations at once, against the marked pictures
for seed = 1, 25 do
  math.randomseed(seed)
  spr = model(6, ALL); local log = {}
  closedOp(spr, function()
    for _ = 1, math.random(1, 4) do
      local n = #spr.frames; local a = math.random(n); local k = math.random(4)
      if k == 1 and n > 2 then spr:deleteFrame(a); log[#log+1] = "del "..a
      elseif k == 2 then app.frame = a; app.command.NewFrame{content="empty"}; log[#log+1] = "empty after "..a
      elseif k == 3 then local b = math.random(a, n); sel(spr, {table.unpack((function() local t={} for i=a,b do t[#t+1]=i end return t end)())}); app.command.ReverseFrames(); log[#log+1] = "rev "..a.."-"..b
      else local im = {}; for i = 1, n do local c = spr.layers[1]:cel(i); im[i] = c end
        sel(spr, {a}); if a > 1 then app.range.frames = {spr.frames[a]}; spr:newEmptyFrame(1); local c = spr.layers[1]:cel(a+1); if c then c.frameNumber = 1 end; spr:deleteFrame(a+1); log[#log+1] = "front "..a end end
    end
  end)
  -- (a deleted frame's key may go to an empty frame at its place)
  local t = truth(spr, ALL)
  for part in t:gmatch("%S+") do check((" "..keysNow().." "):find(" "..part.." ", 1, true), "seed "..seed..": "..table.concat(log, ", ").."\n want "..t.."\n got  "..keysNow()) end
  P.close(); app.command.Undo(); open(spr)
end
print("ok  random")
-- time on a long film with several layers
spr = model(6, ALL)
for _ = 1, 5 do local l = spr:newLayer(); spr:newCel(l, 1, Image(8,8), Point(0,0)) end
app.transaction("f", function() for i = 1, 194 do spr:newFrame(1) end end); X.runDeferred(); X.animWrite(X.animData(), "x")
P.close(); spr:deleteFrame(3)
local t0 = os.clock(); open(spr); print(string.format("     200 frames x 6 layers: %.0f ms", (os.clock()-t0)*1000)); check(os.clock()-t0 < 1.5, "slow")
do -- a key past the end of the timeline never lands on top of another
  local data = { objs = { a = { { f = 1 }, { f = 3, n = "moved" }, { f = 5, n = "past" } }, b = { { f = 5, n = "past" }, { f = 6 } } } }
  T.X.moveKeysAlong(data, { [1] = 1, [2] = 2, [3] = 5, [4] = false })
  local l = data.objs.a
  assert(#l == 2 and l[2].f == 5 and l[2].n == "moved" and #data.objs.b == 2, "one key per frame")
end
print("ALL DONE")
