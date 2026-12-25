-- a model that was never saved is offered a real folder, not a bare name
local H = dofile(app.params.src .. "/../tests/lib_rig.lua")
local X, T = H.X, H.T
H.open("empty"); H.character()
local real, got = Dialog, nil
Dialog = function(o)
  local d = real(o)
  return setmetatable({}, { __index = function(_, k)
    if k == "file" then return function(_, w) got = w.filename; return d end end
    local v = d[k]
    return type(v) == "function" and function(_, ...) return v(d, ...) end or v
  end })
end
pcall(function() NEXT_DATA = { ok = false }; T.export() end)
Dialog = real
H.check(got and app.fs.filePath(got) ~= "", "export starts in a folder: " .. tostring(got))
