-- Two things about living inside Aseprite's window:
-- 1. On a Mac the keys S, F, P, C, Enter and the arrows never reach the panel: they belong to
--    items of the system menu bar (Edit > Stroke, Edit > Fill, Frame >
--    Properties, Sprite > Canvas Size, Frame > Play Animation). Aseprite tells about the command before
--    it runs it: with the mouse over the panel it was the key, and the panel
--    gets it. (To click the menu itself the mouse has to leave the panel.)
-- 2. With the panel on one half, the texture is brought into the free half.
return function(X)
local E = X.E
local floor, max, min = math.floor, math.max, math.min

X.MENU_KEYS = { Stroke = "KeyS", Fill = "KeyF", FrameProperties = "KeyP", CanvasSize = "KeyC", PlayAnimation = "Enter",
  GotoNextFrame = "ArrowRight", GotoPreviousFrame = "ArrowLeft" }
local LETTER = { KeyS = "s", KeyF = "f", KeyP = "p", KeyC = "c" }

function X.mouseOnPanel()
  local S = E.S()
  local ok, on = pcall(function()
    local p, b = app.editor.mousePos, S.dlg.bounds
    return p.x >= b.x and p.y >= b.y and p.x < b.x + b.width and p.y < b.y + b.height
  end)
  return ok and on
end

-- Cmd+C, X, V over the panel (Ctrl on Windows, when a dialog took the keyboard) mean the panel too: Aseprite would copy, cut or
-- paste on the flat texture, all of a layer when nothing is selected there
local CLIP = { Copy = "c", Cut = "x", Paste = "v" }
local function clipKey(S, ev)
  local k = CLIP[ev.name]
  if S.busy or S.page or not X.mouseOnPanel() then return end
  ev:stopPropagation()
  if S.find or S.modal or S.slide or S.drag then return true
  elseif S.mode == "object" then
    if k == "c" then X.copyObjects() elseif k == "v" then X.pasteObjects() else E.say("To cut objects: copy, then delete them") end
  elseif S.mode == "paint" then
    if k == "v" then X.pastePixels() else X.copyPixels(k == "x") end
  else E.say("Copy and paste work in Object Mode (objects) and in Paint (pixels)") end
  E.requestPaint()
  return true
end

function X.stolenKey(ev)
  local S = E.S()
  if not S or X.clip.busy then return end
  if CLIP[ev.name] and clipKey(S, ev) then return end
  if ev.name == "Copy" or ev.name == "Cut" or ev.name == "CopyMerged" then X.clip.outside = true end
  if not X.MAC then return end
  local code = X.MENU_KEYS[ev.name]
  if not S or not code or S.busy or S.page then return end
  -- (a script's own call names its options, this plugin's too)
  if type(ev.params) == "table" and ev.params.ui ~= nil then return end
  if not X.mouseOnPanel() then return end
  -- Enter still plays and arrows step when the panel has no use for them
  local used = LETTER[code] ~= nil
  -- an open list or tool takes every key. Stopped at once: Enter may open a
  -- dialog from here, and whatever happens in it Aseprite must not play after
  if used or S.find or S.menu or S.modal or S.slide then used = true; ev:stopPropagation() end
  E.safe(E.onKeyDown) { code = code, key = LETTER[code] or "", shiftKey = false, ctrlKey = false, altKey = false, metaKey = false, stopPropagation = function() used = true end }
  -- (Aseprite's own step would take the keyboard away from the panel)
  if not used and S.sprite and ev.name:match("Frame$") and #S.sprite.frames > 1 then X.stepFrame(code == "ArrowRight" and 1 or -1); used = true end
  if used then ev:stopPropagation() end
  if not E.S() then return end
  X.held[LETTER[code] or code:lower()] = nil
  E.requestPaint()
end

local listener
function X.keysOff()
  if listener then pcall(function() app.events:off(listener) end); listener = nil end
end
function X.keysOn()
  X.keysOff()
  pcall(function() listener = app.events:on("beforecommand", E.safe(X.stolenKey)) end)
end

-- the texture in the free part beside the panel; left alone when it is seen
function X.showCanvas(rendered)
  local S = E.S()
  local spr = rendered or S and S.sprite
  if not spr or S.page or (X.prefs.split or 0) <= 0 then return end
  pcall(function()
    local ed, b = app.editor, S.dlg.bounds
    if not ed or ed.sprite ~= spr then return end
    local x, y, w, h = E.workspaceRect()
    w = b.x - x
    if w < 40 or h < 40 then return end
    -- where a texel is on the screen: mousePos lies on spritePos
    local function at(u, v) local m, q = ed.mousePos, ed.spritePos; return m.x + (u - q.x) * ed.zoom, m.y + (v - q.y) * ed.zoom end
    local x0, y0 = at(0, 0)
    local x1, y1 = at(spr.width, spr.height)
    local seen = max(0, min(x1, x + w) - max(x0, x)) * max(0, min(y1, y + h) - max(y0, y))
    if seen >= 0.2 * min((x1 - x0) * (y1 - y0), w * h) then return end
    local fit, z = 0.9 * min(w / spr.width, h / spr.height), 1
    for _, k in ipairs({ 1, 2, 3, 4, 5, 6, 8, 12, 16 }) do if k <= fit then z = k end end
    if fit < 1 then z = 0.5 end
    ed.zoom = z
    local cx, cy = at(spr.width / 2, spr.height / 2)
    local s = ed.scroll
    ed.scroll = Point(floor(s.x + (cx - x - w / 2) / z + 0.5), floor(s.y + (cy - y - h / 2) / z + 0.5))
    app.refresh()
  end)
end
X.on("attach", function() X.defer(function() X.showCanvas() end) end)
end
