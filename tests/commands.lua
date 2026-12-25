-- Every command of every menu, as a first-time user would try it: with
-- nothing selected, with something selected, on an empty model. It must do or
-- say something, and what it does to the sprite is one step to undo.
-- Also: every command has a tip, and every key shown is really handled and
-- not one that macOS keeps for Aseprite's own menu.
local SRC = app.params.src .. "/"
local UI = dofile(SRC .. "../tests/lib_ui.lua"); local DLG = dofile(SRC .. "../tests/lib_dialog.lua")
DLG.install(UI)
local M = dofile(SRC.."mesh.lua"); local R = dofile(SRC.."render.lua")
local P = dofile(SRC.."panel.lua"); local prefs = {}; P.init(M,R,{preferences=prefs}); P._flat = true
local T = P._t(); local X = T.X
local alerts = 0
rawset(app, "alert", function() alerts = alerts + 1; return 2 end)
local bad = {}
local function fail(m) if not bad[m] then bad[m] = true; print("FAIL " .. m) end end
local S
local canvas = Image(640, 400, ColorMode.RGB)
local function paint() T.onPaint({ context = canvas.context }) end
local function doc(spr)
  local ok, p = pcall(function() return spr.properties("pixel3d") end)
  if not ok then return "gone" end
  local t = { p.mesh and M.deserialize(p.mesh) and tostring(p.rev and "") or "", tostring(spr.width), tostring(spr.height), tostring(#spr.frames) }
  local m = p.mesh and M.deserialize(p.mesh)
  for _, v in ipairs(m and m.verts or {}) do t[#t+1] = string.format("%.3f,%.3f,%.3f", v[1], v[2], v[3]) end
  for _, f in ipairs(m and m.faces or {}) do t[#t+1] = table.concat(f.v, " ") .. "@" .. f.o; for _, q in ipairs(f.uv or {}) do t[#t+1] = string.format("%.2f,%.2f", q[1], q[2]) end end
  for _, o in ipairs(m and m.objects or {}) do t[#t+1] = o.uid .. tostring(o.name) .. tostring(o.parent) .. (o.pivot and table.concat(o.pivot, ",") or "") end
  local a = p.anim
  if a then
    t[#t+1] = tostring(a.smooth) .. tostring(a.step) .. tostring(a.loop)
    local ids = {}; for uid in pairs(a.objs or {}) do ids[#ids+1] = uid end; table.sort(ids)
    for _, uid in ipairs(ids) do for _, k in ipairs(a.objs[uid]) do t[#t+1] = uid .. ":" .. k.f .. table.concat(k.t, ",") .. table.concat(k.q, ",") .. table.concat(k.s, ",") end end
  end
  for _, l in ipairs(X.allLayers(spr)) do t[#t+1] = l.name .. tostring(l.isVisible) end
  for _, c in ipairs(spr.cels) do local im = Image(spr.width, spr.height, ColorMode.RGB); im:drawImage(c.image, c.position); t[#t+1] = c.frameNumber .. im.bytes end
  return table.concat(t, "\n")
end
local function flat(v, d)
  if type(v) ~= "table" then return tostring(v) end
  if d > 2 then return "" end
  local t = {}; for k, x in pairs(v) do t[#t+1] = tostring(k) .. "=" .. flat(x, d + 1) end; table.sort(t); return table.concat(t, ";")
end
local function state()
  local t = { S.mode, S.objectTool, S.editTool, S.paintTool, tostring(S.active), flat(S.sel, 0), flat(S.objSel, 0), flat(S.uvSel, 0), flat(S.uvView, 0), flat(S.cam, 0), flat(prefs, 0),
    tostring(S.modal), tostring(S.slide), tostring(S.loopCut), tostring(S.adjust), tostring(S.menu), tostring(S.find), tostring(S.help), tostring(S.playTimer), tostring(app.frame and app.frame.frameNumber) }
  for _, k in ipairs({ "xray", "shading", "grid", "outlinerOpen", "paintWire", "snap", "gridStep", "pixelScale", "onion", "autoKey", "mirror", "paintMask", "pixelPerfect", "shapeFilled", "brush", "primSize", "gap" }) do t[#t+1] = k .. tostring(S[k]) end
  return table.concat(t, "|")
end
local function setup(kind, mode)
  while #app.sprites > 0 do app.sprites[1]:close() end
  if P.isOpen() then P.close() end
  for k in pairs(prefs) do prefs[k] = nil end
  prefs.stepsDone = true
  local spr = X.newSprite(64, 64); T.buildModel(spr, kind == "empty" and "empty" or "cube", 8, app.pixelColor.rgba(180, 170, 150))
  P.open(); S = P._state(); T.attach(spr, true); X.runDeferred(); paint()
  if kind == "sel" then
    T.add("cube"); T.add("sphere"); spr:newFrame(1); spr:newFrame(2); T.siteChange()
    T.setMode("object"); S.objSel = { [1] = true, [2] = true }; S.active = 2; app.frame = 1; T.siteChange(); X.insertKey()
  end
  S.adjust = nil
  T.setMode(mode)
  if kind == "sel" then
    if mode == "edit" then S.active = 2; T.setSelMode("face"); for i, f in ipairs(S.mesh.faces) do if f.o == 2 then S.sel.faces[i] = true break end end
    elseif mode == "uvedit" then for i, f in ipairs(S.mesh.faces) do if f.o == S.active then S.uvSel = { [i] = true } break end end end
  else S.objSel = {}; S.sel.faces, S.sel.edges, S.sel.verts = {}, {}, {}; S.uvSel = {} end
  X.runDeferred(); paint(); S.msg, S.msgError = nil, nil
  return spr
end
-- commands that only close, or that are meant to be quiet
local QUIET = { ["Close Panel"] = true, ["Undo"] = true, ["Redo"] = true,
  -- (Aseprite's own dialogs)
  ["Hue / Saturation..."] = true, ["Brightness / Contrast..."] = true, ["Color Curve..."] = true }
local n = 0
for _, mode in ipairs(COMMAND_MODES or { "object" }) do
  for _, kind in ipairs({ "none", "sel", "empty" }) do
    if not (app.params.kind and app.params.kind ~= kind) then
    local spr = setup(kind, mode)
    local names = {}
    for _, c in ipairs(X.commands()) do if c.mode == nil or c.mode == mode then names[#names+1] = c end end
    local clean = doc(spr)
    for _, c in ipairs(names) do
      if not QUIET[c.text] then
        n = n + 1
        local id = mode .. "/" .. kind .. ": " .. c.text
        if not c.tip and not c.text:match("^Reference") then fail("no tip: " .. c.text) end
        local s0, shown, al, count0 = state(), DLG.shown, alerts, #app.sprites
        S.msg, S.msgError = nil, nil
        DLG.next = function(d) if d.byId.cancel then d:press("cancel") end end
        local ok, err = pcall(c.action)
        if not ok then fail(id .. " error: " .. tostring(err)); spr = setup(kind, mode); clean = doc(spr)
        else
          S = P._state()
          if S.msg and (S.msg:find("Error") or S.msg:find("attempt to")) then fail(id .. " " .. S.msg) end
          local said, other = S.msg, #app.sprites ~= count0
          local edit = S.modal or S.slide or S.loopCut
          if S.modal then T.key({ code = "Escape" }) elseif S.slide then T.key({ code = "Escape" }) end
          local now = other and "" or doc(spr)
          -- (choosing what is chosen already may be quiet, and so may showing what is in view)
          local same = c.check and c.check() or c.text:find("^Frame ") or c.text == "Fit View" or c.text == X.E.TIPS[({ object = "object", edit = "edit", paint = "paint", uvedit = "uvedit" })[mode]][1]
          local quiet = state() == s0 and not said and not edit and not same and DLG.shown == shown and al == alerts and not other
          if quiet and now == clean then fail(id .. ": nothing happens, nothing is said") end
          if other then for i = #app.sprites, 1, -1 do if app.sprites[i] ~= spr then app.sprites[i]:close() end end; app.sprite = spr; T.siteChange()
          elseif now ~= clean then
            app.command.Undo(); T.siteChange(); X.runDeferred()
            if doc(spr) ~= clean then fail(id .. ": one undo does not take it back") end
          end
          if S.playTimer then X.togglePlay() end
          -- the same start for the next one
          if state() ~= s0 or doc(spr) ~= clean then spr = setup(kind, mode); clean = doc(spr) end
          paint()
        end
      end
    end
    end
  end
end
print("     " .. n .. " commands tried")
if n < 50 then fail("only " .. n .. " commands tried") end
-- (the other modes run as tests of their own, commands_*.lua, at the same time)
if COMMAND_MODES then if next(bad) then error("commands") end return end

-- keys: what the menus, tools and help show
local data; for _, d in ipairs({ (os.getenv("HOME") or "") .. "/Library/Application Support/Steam/steamapps/common/Aseprite/Aseprite.app/Contents/Resources/data", "/Applications/Aseprite.app/Contents/Resources/data" }) do if app.fs.isDirectory(d) then data = data or d end end
local taken = {}
if X.MAC and data then
  local f = io.open(data .. "/gui.xml"); local xml = f:read("a"); f:close()
  local inMenus = {}
  for c in xml:match("<menus>(.*)</menus>"):gmatch('command="(%w+)"') do inMenus[c] = true end
  for line in xml:gmatch("<key [^>]*>") do
    local c, sc, mac = line:match('command="(%w+)"'), line:match('shortcut="([^"]+)"'), line:match('mac="([^"]+)"')
    if c and sc and inMenus[c] and not sc:find("Space%+") then
      local k = mac or sc
      if k:find("%+.") or k:match("^F%d+$") then taken[k] = c end
    end
  end
end
local CODES = { ["."] = "Period", ["-"] = "Minus", ["="] = "Equal", ["["] = "BracketLeft", ["]"] = "BracketRight", ["/"] = "Slash", ["?"] = "Slash", ["`"] = "Backquote",
  Left = "ArrowLeft", Right = "ArrowRight", Home = "Home", Tab = "Tab", Enter = "Enter" }
local function event(k)
  local ev, rest = { stopPropagation = function(e) e.stopped = true end }, k
  while true do
    local m, r = rest:match("^(%a+)%+(.+)$")
    if not m then break end
    if m == "Ctrl" then ev.ctrlKey = true elseif m == "Shift" then ev.shiftKey = true elseif m == "Alt" then ev.altKey = true else return nil end
    rest = r
  end
  if rest == "?" then ev.shiftKey = true end
  local num = rest:match("^Num (%d)$")
  ev.code = CODES[rest] or (rest:match("^%a$") and "Key" .. rest) or (rest:match("^%d$") and "Digit" .. rest) or (num and "Numpad" .. num) or (rest:match("^F%d+$") and rest)
  return ev.code and ev or nil
end
local tried = 0
for _, mode in ipairs({ "object", "edit", "paint", "uvedit" }) do
  setup("sel", mode)
  local all = {}
  for _, c in ipairs(X.commands()) do if c.key and (c.mode == nil or c.mode == mode) then all[#all+1] = c end end
  for _, c in ipairs(all) do
    if taken[c.key] and not c.key:find("Cmd") then fail("key " .. c.key .. " (" .. c.text .. ") belongs to Aseprite's " .. taken[c.key] .. " on a Mac") end
    local ev = event(c.key)
    if ev and not (c.key:find("^Alt%+Shift%+G/")) then
      tried = tried + 1
      -- Redo needs something that was undone; then it must bring exactly that back
      local full
      if c.text == "Redo" then full = doc(app.sprite); T.key(event("Ctrl+Z")); if doc(app.sprite) == full then fail(mode .. ": Ctrl+Z undoes nothing") end end
      local s0, d0 = state(), DLG.shown
      S.msg = nil
      DLG.next = function(d) if d.byId.cancel then d:press("cancel") end end
      local b = doc(app.sprite)
      T.key(ev)
      if not ev.stopped then fail(mode .. ": key " .. c.key .. " (" .. c.text .. ") is not taken by the panel")
      elseif state() == s0 and DLG.shown == d0 and not S.msg and doc(app.sprite) == b and not (c.check and c.check()) then fail(mode .. ": key " .. c.key .. " (" .. c.text .. ") does nothing") end
      if full and doc(app.sprite) ~= full then fail(mode .. ": " .. c.key .. " does not bring back what was undone") end
      setup("sel", mode)
    end
  end
end
print("     " .. tried .. " keys tried")
-- rendering sprites has its key in every mode, on every system
for _, mode in ipairs({ "object", "edit", "paint", "uvedit" }) do
  for _, k in ipairs({ "F12", "Ctrl+Shift+R" }) do
    setup("sel", mode)
    local called, real = 0, X.renderSprites
    X.renderSprites = function() called = called + 1 end
    local ev = event(k); T.key(ev); X.renderSprites = real
    if called ~= 1 or not ev.stopped then fail(mode .. ": " .. k .. " does not open Render Sprites") end
  end
end
-- a Space typed into the search stays there, also when it is let go
setup("sel", "object")
local function press(code, up) local ev = event("A"); ev.code, ev.stopped = code, nil; if up then X.keyUp(ev) else T.key(ev) end; return ev.stopped end
if not (press("Slash") and S.find) then fail("/ opens the search") end
for _, c in ipairs({ "KeyR", "KeyE", "Space", "KeyS" }) do if not press(c) then fail("search lets " .. c .. " through") end end
for _, c in ipairs({ "Space", "KeyS" }) do if not press(c, true) then fail("letting go of " .. c .. " reaches Aseprite") end end
if S.find.q ~= "re s" then fail("search text: " .. S.find.q) end
press("Escape"); press("Escape", true)
T.setMode("paint")
if press("KeyC") or press("KeyC", true) then fail("a key the panel has no use for in Paint should reach Aseprite") end
if not press("Space") or not press("Space", true) then fail("Space reaches Aseprite") end
-- how the view was set up is remembered
S.grid, S.shading, S.gridStep, S.snap = not S.grid, not S.shading, 8, not S.snap
local was = tostring(S.grid) .. tostring(S.shading) .. S.gridStep .. tostring(S.snap)
P.close(); P.open(); S = P._state()
if tostring(S.grid) .. tostring(S.shading) .. S.gridStep .. tostring(S.snap) ~= was then fail("view settings are forgotten") end
if next(bad) then error("commands") end
print("ALL DONE")
