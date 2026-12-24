-- Aseprite asks the user before a script may touch the clipboard: opening
-- menus, the search and dialogs must never do that by itself
local SRC = app.params.src .. "/"
local touched = 0
local real = app
local clip = setmetatable({}, { __index = function() touched = touched + 1 return nil end, __newindex = function() touched = touched + 1 end })
app = setmetatable({}, { __index = function(_, k) if k == "clipboard" then return clip end return real[k] end, __newindex = function(_, k, v) real[k] = v end })
local UI = dofile(SRC .. "../tests/lib_ui.lua"); local DLG = dofile(SRC .. "../tests/lib_dialog.lua")
DLG.install(UI)
local M, R, P = dofile(SRC .. "mesh.lua"), dofile(SRC .. "render.lua"), dofile(SRC .. "panel.lua")
P.init(M, R, { preferences = { stepsDone = true } })
local T = P._t(); local X = T.X
local function quiet(what) if touched > 0 then error("FAIL " .. what .. " touches the clipboard") end print("ok  " .. what) end
DLG.next = function(d) d:press("cancel") end; P.newModelDialog(); quiet("New 3D Model")
local pic = Sprite(16, 16); pic.cels[1].image:clear(app.pixelColor.rgba(200, 0, 0))
DLG.next = function(d) d:press("cancel") end; X.spriteDialog(); quiet("Make 3D from a Sprite")
local spr = X.newSprite(64, 64); T.buildModel(spr, "cube", 16, 0xff808080); P.open()
for _, m in ipairs({ "object", "edit", "paint", "uvedit" }) do T.setMode(m); X.commands(); X.openFind(); P._state().find = nil end
quiet("menus and search in every mode")
