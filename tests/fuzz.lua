-- random input: keys, clicks, drags, menus, undo, timeline changes, tab
-- switches. After every step: no Lua error, and (when no edit is running) the
-- model in memory equals the model in the sprite.
-- (longer run: script params seeds, steps, seed; verbose prints every step)
local SRC = app.params.src .. "/"
local SEEDS, STEPS = tonumber(app.params.seeds) or 6, tonumber(app.params.steps) or 160
local SEED0 = tonumber(app.params.seed) or 1
local FakeDlg = {}
FakeDlg.__index = function(t,k)
  if k=="data" then return {} end
  if k=="bounds" then return Rectangle(0,0,10,10) end
  return function(self, a) return self end
end
FakeDlg.__newindex = function(t,k,v) end
local handlers
local repaints = 0
Dialog = function(o) local dlg = setmetatable({}, FakeDlg)
  rawset(dlg, "repaint", function() repaints = repaints + 1 end)
  rawset(dlg, "canvas", function(self, c) if c.id == "view" and c.onkeydown then handlers = c end return self end)
  return dlg end
local timers = {}
Timer = function(o) local t = { interval=o.interval, ontick=o.ontick }
  t.start=function(s) s.on=true end; t.stop=function(s) s.on=false end
  timers[#timers+1]=t; return t end
local M = dofile(SRC.."mesh.lua"); local R = dofile(SRC.."render.lua")
local P = dofile(SRC.."panel.lua"); local prefs = {}; P.init(M,R,{preferences=prefs})
P._flat = true
local T = P._t(); local X = T.X
local rnd = math.random
local OUT = app.params.out or "/tmp"
rawset(app, "alert", function() return 1 end)
local canvas = Image(360, 280, ColorMode.RGB)
local function paint() handlers.onpaint({context=canvas.context}) end
local log
local function note(...) log[#log+1] = table.concat({...}, " "); if app.params.verbose then print("# " .. log[#log]) end end
local function flat(m)
  local t = {}
  for _, v in ipairs(m.verts) do t[#t+1] = string.format("%.3f,%.3f,%.3f", v[1], v[2], v[3]) end
  for _, f in ipairs(m.faces) do
    local uv = {}
    for _, q in ipairs(f.uv or {}) do uv[#uv+1] = string.format("%.3f,%.3f", q[1], q[2]) end
    t[#t+1] = table.concat(f.v, " ") .. "@" .. f.o .. ":" .. table.concat(uv, " ")
  end
  for _, o in ipairs(m.objects) do t[#t+1] = o.uid end  -- (a renamed layer reaches the sprite's copy with the next edit)
  return table.concat(t, "\n")
end
local KEYS = { "KeyA","KeyB","KeyC","KeyD","KeyE","KeyF","KeyG","KeyH","KeyI","KeyJ","KeyL","KeyM","KeyN","KeyP","KeyR","KeyS","KeyT","KeyU","KeyV",
  "KeyX","KeyY","KeyZ","Digit1","Digit2","Digit3","Tab","Escape","Enter","Minus","Equal","ArrowLeft","ArrowRight","ArrowUp","ArrowDown","Home","Delete","BracketLeft","BracketRight","Numpad5","Numpad7" }
local function mods() local r = rnd(10); return { shiftKey = r == 1 or r == 2, ctrlKey = r == 3 or r == 4, altKey = r == 5 } end
local function E(t) local m = mods(); for k, v in pairs(m) do t[k] = v end; return t end
local function pos() return rnd(26, 359), rnd(22, 262) end
local ops = {
  { 30, function() local k = KEYS[rnd(#KEYS)]; local e = E{code=k}; note("key", k, e.shiftKey and "shift" or e.ctrlKey and "ctrl" or e.altKey and "alt" or "")
      local stopped; e.stopPropagation = function() stopped = true end; handlers.onkeydown(e)
      if not stopped and k == "KeyZ" and e.ctrlKey then app.command.Undo() end end },
  { 22, function() local x, y = pos(); local e = E{x=x,y=y,button=rnd(12)==1 and MouseButton.RIGHT or MouseButton.LEFT}; note("click", x, y)
      handlers.onmousemove(e); handlers.onmousedown(e); handlers.onmouseup(e) end },
  { 16, function() local x, y = pos(); local e = E{x=x,y=y,button=rnd(6)==1 and MouseButton.RIGHT or MouseButton.LEFT}; local n = rnd(1, 4)
      note("drag", x, y, n); handlers.onmousemove(e); handlers.onmousedown(e)
      for i = 1, n do e.x, e.y = pos(); handlers.onmousemove(e); if rnd(3) == 1 then paint() end end
      if rnd(12) == 1 then note(" undo in drag"); app.command.Undo() end
      if rnd(12) == 1 then local e2 = E{code=KEYS[rnd(#KEYS)], stopPropagation=function() end}; note(" key in drag", e2.code); handlers.onkeydown(e2) end
      handlers.onmouseup(e) end },
  { 8, function() local x, y = pos(); local e = E{x=x,y=y,deltaY=rnd(2)==1 and 1 or -1}; note("wheel"); handlers.onwheel(e) end },
  { 5, function() note("undo"); app.command.Undo() end },
  { 3, function() note("redo"); app.command.Redo() end },
  { 5, function() local s = ({"object","edit","edit","paint","uvedit"})[rnd(5)]; note("mode", s); T.setMode(s) end },
  { 6, function() -- a random menu item (no dialogs that make new sprites)
      local S = P._state(); if S.modal or S.slide or not S.mesh or S.page then return end
      local names = S.mode == "edit" and {"mesh","uv","select","add"} or S.mode == "object" and {"object","add","animate","uv"} or S.mode == "uvedit" and {"uvs"} or {"view"}
      T.openMenu(names[rnd(#names)], 30, 22); local it = S.menu.items[rnd(#S.menu.items)]; S.menu = nil
      if it ~= "-" and not it.text:find("%.%.%.") and not it.text:find("Size:") then note("menu", it.text); handlers.onmousedown{x=-1,y=-1,button=99}
        S.menu = { name="x", items={it}, x=0, y=0, rect={x=0,y=0,w=10,h=10} }; it._y = 0; it._h = 10; handlers.onmousedown{x=1,y=1,button=MouseButton.LEFT} end end },
  { 3, function() local s = app.sprite; if #s.frames < 6 then note("new frame"); s:newFrame(rnd(#s.frames)) end end },
  { 1, function() local s = app.sprite; if #s.frames > 1 then note("del frame"); s:deleteFrame(rnd(#s.frames)) end end },
  { 4, function() note("frame"); app.frame = app.sprite.frames[rnd(#app.sprite.frames)] end },
  { 3, function() if #app.sprite.layers > 0 then note("layer"); app.layer = app.sprite.layers[rnd(#app.sprite.layers)] end end },
  { 1, function() if #app.sprite.layers > 0 then note("del layer"); app.sprite:deleteLayer(app.sprite.layers[rnd(#app.sprite.layers)]) end end },
  { 2, function() if #app.sprite.layers > 0 then local l = app.sprite.layers[rnd(#app.sprite.layers)]; note("eye"); l.isVisible = not l.isVisible end end },
  { 1, function() if #app.sprite.layers > 0 then note("rename"); app.sprite.layers[rnd(#app.sprite.layers)].name = "L" .. rnd(3) end end },
  { 1, function() note("link"); app.range.layers = {app.sprite.layers[1]}; app.range.frames = app.sprite.frames; app.command.LinkCels() end },
  { 1, function() local s = app.sprite; if s.width > 60 then note("crop"); s:crop(0, 0, s.width - rnd(20), s.height - rnd(20)) end end },
  { 1, function() note("select"); app.sprite.selection = Selection(Rectangle(rnd(9), 1, 9, 9)) end },
  { 2, function() local n = #app.sprites; if n > 1 then note("tab"); app.sprite = app.sprites[rnd(n)] end end },
  { 2, function() note("ticks"); for _, t in ipairs(timers) do if t.on then t.ontick() end end end },
  { 3, function() note("new layer"); app.command.NewLayer { name = "L" .. rnd(9) } end },
  { 1, function() note("dup layer"); app.command.DuplicateLayer() end },
  { 1, function() local l = app.layer; if l and l.parent == app.sprite then note("group"); local g = app.sprite:newGroup(); l.parent = g end end },
  { 2, function() local ls = X.allLayers(app.sprite); if #ls > 0 then local l = ls[rnd(#ls)]; note("restack"); l.stackIndex = rnd(#l.parent.layers) end end },
  { 1, function() local l = app.layer; if l and l.isImage then note("look"); l.opacity = rnd(0, 255); l.blendMode = ({ BlendMode.NORMAL, BlendMode.MULTIPLY, BlendMode.HARD_LIGHT })[rnd(3)] end end },
  { 4, function() local S = P._state(); if S.modal or S.slide or S.stroke or not S.mesh or not S.active then return end
      local n = rnd(7); note("paint layer", n)
      if n <= 3 then X.newPaintLayer() elseif n == 4 then X.mergePaintLayer() elseif n == 5 then X.deletePaintLayer() elseif n == 6 then X.setLayerOpacity(rnd(0, 255)) else X.shadeForMe() end end },
  { 6, function() -- animation: keys, poses, loop, play
      local S = P._state(); if S.modal or S.slide or S.drag or not S.mesh or S.mode ~= "object" then return end
      local k = ({ "insertKey", "copyPose", "pastePose", "toggleLoop", "mirrorCycle", "togglePlay", "newFrame", "moveKeys", "step" })[rnd(9)]
      note("anim", k)
      if k == "moveKeys" then X.moveKeys(rnd(4), rnd(4)) elseif k == "step" then X.stepFrame(rnd(2) == 1 and 1 or -1)
      elseif X[k] then X[k]() end end },
  { 5, function() -- a stroke over the model
      local S = P._state(); if S.modal or S.slide or S.drag or not S.mesh then return end
      T.setMode("paint"); S.paintTool = ({ "draw", "draw", "erase", "fill", "line", "rect", "blur", "spray" })[rnd(8)]; note("paint", S.paintTool)
      local e = E{x=rnd(120, 240),y=rnd(90, 200),button=MouseButton.LEFT}; handlers.onmousemove(e); handlers.onmousedown(e)
      for _ = 1, 3 do e.x, e.y = e.x + rnd(-20, 20), e.y + rnd(-20, 20); handlers.onmousemove(e) end
      if rnd(6) == 1 then note(" tab in stroke"); app.sprite = app.sprites[rnd(#app.sprites)] end
      handlers.onmouseup(e) end },
  { 2, function() -- drawing on the flat texture in Aseprite itself
      local l = app.layer; if not l or not l.isImage then return end
      note("2D stroke"); app.useTool{ tool="pencil", color=Color{r=rnd(255),g=9,b=9}, points={Point(rnd(40),rnd(40)),Point(rnd(40),rnd(40))} } end },
  { 1, function() -- save, close the tab, open the file again
      local s = app.sprite; note("save + reopen file"); local file = OUT .. "/fuzz_" .. SEED0 .. ".aseprite"
      s:saveCopyAs(file); local before = flat(M.deserialize(s.properties("pixel3d").mesh)); local n = #app.sprites
      if rnd(2) == 1 then note(" panel closed meanwhile"); P.close() end
      s:close(); local s2 = app.open(file); app.sprite = s2; if not P.isOpen() then P.open() end
      if flat(M.deserialize(s2.properties("pixel3d").mesh)) ~= before then error("the file lost the model") end end },
  { 1, function() local s = app.sprite; note("reverse frames"); if #s.frames > 1 then app.range.frames = s.frames; app.command.ReverseFrames() end end },
  { 1, function() note("reopen"); P.close(); for _, t in ipairs(timers) do if t.on then error("leaked timer") end end; timers = {}; P.open() end },
}
local total = 0; for i, o in ipairs(ops) do if (","..(app.params.skip or "")..","):find(","..i..",") then o[1] = 0 end total = total + o[1] end
local failed = 0
for seed = SEED0, SEED0 + SEEDS - 1 do
  math.randomseed(seed); log = {}
  while app.sprite do app.sprite:close() end
  for i = 1, 2 do local s = Sprite(64,64); T.buildModel(s, i == 1 and "cube" or "cylinder", 16, 0xff96aab4) end
  if not P.isOpen() then P.open() end
  T.attach(app.sprite, true); paint()
  local ok, err = pcall(function()
    for step = 1, STEPS do
      -- (small models keep the run short)
      local S = P._state()
      if S.page and rnd(3) == 1 then   -- a 2D drawing is open: draw, go back
        local s, link, r = app.sprite, S.flatLink, rnd(5)
        if r <= 2 and #s.layers > 1 and s.layers[2].isImage then note("draw 2D")
          local im = Image(s.width, s.height, ColorMode.RGB); im:clear(Rectangle(rnd(s.width) - 1, rnd(s.height) - 1, rnd(9), rnd(9)), 0xff000000 + rnd(0xffffff))
          local c = s.layers[2]:cel(app.frame); if c then c.image = im; c.position = Point(0, 0) else s:newCel(s.layers[2], app.frame, im, Point(0, 0)) end
        elseif r == 3 then note("put on"); handlers.onkeydown{ code = "Enter", stopPropagation = function() end }
        elseif r == 4 then note("back"); T.X.flat.cancel(link)
        else note("close 2D"); s:close(); if not app.sprite then app.sprite = app.sprites[1] end end
        paint(); S = P._state()
      end
      if S.mesh and not S.page and #S.mesh.faces > 500 and not S.modal and not S.slide then T.setMode("object"); S.objSel = {}; for oi = 2, #S.mesh.objects do S.objSel[oi] = true end; note("trim")
        if #S.mesh.objects == 1 then S.objSel = {[1]=true} end; T.delete() end
      if not S.page and (not S.sprite or #S.mesh.objects == 0) then S.mode = "object"; note("cube"); T.add("cube") end
      local r = rnd(total)
      for _, o in ipairs(ops) do r = r - o[1]; if r <= 0 then o[2](); break end end
      if #app.sprites > 2 and not app.sprite.properties("pixel3d").mesh then note("(a snapshot: closed)"); app.sprite:close(); app.sprite = app.sprites[1] end
      if not P.isOpen() then note("(closed by a click)"); P.open() end
      paint()
      S = P._state()
      if S.msgError then
        local m = S.msg; S.msg, S.msgError = nil, nil
        if m:find("attempt to") or m:find("bad arg") or m:find("internal") or m:find("deleted") or m:find("invalid") or m:find("expected") then error(m) end
      end
      if S.busy then error("busy stuck") end
      if S.sprite ~= app.sprite and app.sprite.properties("pixel3d").mesh and not (S.page and S.flatLink.spr == app.sprite) then error("wrong sprite") end
      if not S.modal and not S.slide and not (S.drag) and S.mesh then
        if S.afterCommit then error("stale afterCommit") end
        local p = S.sprite.properties("pixel3d")
        if S.rev ~= (p.rev or 0) then error("rev " .. S.rev .. " vs " .. tostring(p.rev)) end
        for uid, keys in pairs(p.anim and p.anim.objs or {}) do
          local last = 0
          for _, k in ipairs(keys) do
            if k.f <= last then error("keys out of order or doubled") end
            last = k.f
            for _, v in ipairs({ k.t[1], k.t[2], k.t[3], k.q[1], k.q[2], k.q[3], k.q[4], k.s[1], k.s[2], k.s[3] }) do if v ~= v or math.abs(v) == math.huge then error("NaN key") end end
          end
        end
        if flat(S.mesh) ~= flat(p.mesh and M.deserialize(p.mesh) or M.new()) then error("model in memory differs from the sprite") end
        for _, q in ipairs(S.mesh.verts) do for k = 1, 3 do if q[k] ~= q[k] or math.abs(q[k]) == math.huge then error("NaN vertex") end end end
        for _, f in ipairs(S.mesh.faces) do for _, vi in ipairs(f.v) do if not S.mesh.verts[vi] then error("face without vertex") end end end
        if #S.mesh.verts > 0 and S.mode ~= "object" and S.active and not S.mesh.objects[S.active] then error("stale active") end
      end
      -- the picture kept up to date while painting = made from scratch
      if S.mesh then X.pullLayers() end   -- (eyes are looked up by a timer)
      if S.mesh and S.mode ~= "uvedit" and not S.stroke and not S.texDirty and rnd(8) == 1 then
        for oi in ipairs(S.mesh.objects) do if S.texByObj[oi] and #X.layerStack(oi) > 0 then
          local a, b = S.texByObj[oi].pix, X.readPixels(X.objTexture(oi, X.frameNow()))
          for i = 1, #b do if a[i] ~= b[i] then error("texture of object " .. oi .. " is stale at " .. i) end end
        end end
      end
      for _, c in ipairs(app.sprite.cels) do if c.image.colorMode ~= app.sprite.colorMode then error("wrong image") end end
    end
  end)
  if ok then print("ok  seed " .. seed)
  else failed = failed + 1; print("FAIL seed " .. seed .. " step " .. #log .. ": " .. tostring(err)); print("     last: " .. table.concat(log, " | ", math.max(1, #log - 11))) end
end
-- nothing moves by itself: no repaint while nobody touches anything, and no
-- timer is left when the panel is closed
do
  local S = P._state()
  if S.playTimer then X.togglePlay() end
  if S.modal then handlers.onkeydown{ code = "Escape", stopPropagation = function() end } end
  for _ = 1, 5 do for _, t in ipairs(timers) do if t.on then t.ontick() end end; paint() end
  repaints = 0
  for _ = 1, 40 do for _, t in ipairs(timers) do if t.on then t.ontick() end end end
  if repaints > 0 then failed = failed + 1; print("FAIL " .. repaints .. " repaints while idle") end
  P.close()
  for _, t in ipairs(timers) do if t.on then failed = failed + 1; print("FAIL a timer runs after closing, interval " .. tostring(t.interval)) end end
end
if failed > 0 then error(failed .. " seeds failed") end
print("ALL DONE")
