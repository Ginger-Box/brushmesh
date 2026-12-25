-- "Show Them" after a render: the panel closes, the sprites stay in front on
-- their first frame, the model stays open, and the panel opens on it again
local SRC = app.params.src .. "/"
local UI = dofile(SRC .. "../tests/lib_ui.lua"); local DLG = dofile(SRC .. "../tests/lib_dialog.lua"); DLG.install(UI)
local P = dofile(SRC.."panel.lua"); local prefs = {}
P.init(dofile(SRC.."mesh.lua"), dofile(SRC.."render.lua"), { preferences = prefs }); local T = P._t(); local X = T.X
local model = X.kitSprite(X.readyKit("chest"), {}); P.open(); T.attach(model, true); X.runDeferred()
assert(P.isOpen(), "the panel is open")
local out = Sprite(26, 26); for _ = 2, 8 do out:newEmptyFrame() end
app.sprite = out; app.frame = out.frames[8]
X.showRendered()
assert(not P.isOpen(), "the panel closes")
assert(app.sprite.id == out.id, "the sprites stay in front")
assert(app.frame.frameNumber == 1, "first frame, not " .. app.frame.frameNumber)
app.sprite = model; P.open(); X.runDeferred()
assert(P.isOpen() and P._state().sprite.id == model.id, "the panel opens on the model again")
P.close(); out:close(); model:close()
print("ALL DONE")
