-- exports rigged, animated models and has tests/gltf_check.py take them apart
local H = dofile(app.params.src .. "/../tests/lib_rig.lua")
local check, M, X, T = H.check, H.M, H.X, H.T
local S = H.open("empty")
local function run(file, expected)
  local cmd = string.format("python3 '%s' '%s' %s 2>&1", app.params.src .. "/../tests/gltf_check.py", file, expected and ("'" .. expected .. "'") or "")
  local p = assert(io.popen(cmd)); local out = p:read("a"); p:close()
  check(out:match("^glTF ok"), out:gsub("%s+$", ""))
end
local function export(name, o)
  local d = { ok = true, fmt = "glTF (one file, texture inside)", path = H.OUT .. "/" .. name, unit = "16", hidden = false, anim = true, pose = true }
  for k, v in pairs(o or {}) do d[k] = v end
  NEXT_DATA = d; T.export()
  return H.OUT .. "/" .. name .. ".gltf"
end
-- where the export must put sample points, from the panel's own poses
local function expect(name, clips)
  local f = io.open(H.OUT .. "/" .. name .. ".txt", "w")
  for _, c in ipairs(clips) do
    local t = 0
    for fr = c[2], c[3] do
      local W = X.worldAt(S.mesh, X.animData(true), fr)
      for oi, o in ipairs(S.mesh.objects) do
        local pv, p = M.pivotOf(S.mesh, oi), nil
        p = { pv[1] + 3, pv[2] - 5, pv[3] + 2 }
        local w = W[oi] and M.xf.apply(W[oi], p) or p
        f:write(string.format("%s %.6f %s %f %f %f %f %f %f\n", c[1], t, (o.name:gsub("%s", "_")), 3/16, -5/16, 2/16, w[1]/16, w[2]/16, w[3]/16))
      end
      t = t + H.spr.frames[fr].duration
    end
  end
  f:close()
  return H.OUT .. "/" .. name .. ".txt"
end
H.character(); H.rig()
run(export("g_rest"))
H.walk()
H.select("Head"); H.frame(3); H.key("KeyI"); H.op { kind = "scale", s = {1.5,1.5,1.5} }; H.op { kind = "rotate", axis = {0,1,0}, ang = 1 }
run(export("g_walk"), expect("g_walk", { { "Animation", 1, 8 } }))
app.transaction("tags", function() H.spr:newTag(1, 4).name = "walk"; H.spr:newTag(5, 8).name = "att\"ack\\" end)
T.siteChange(); H.paint()
run(export("g_tags"), expect("g_tags", { { "walk", 1, 4 }, { 'att"ack\\', 5, 8 } }))
X.setInterp("step"); run(export("g_step")); X.setInterp("smooth"); run(export("g_smooth"))
-- a hidden parent: its node stays, so the rest does not fall off
S.mesh.objects[H.obj("Body")].hidden = true; T.layerMap()[S.mesh.objects[H.obj("Body")].uid].isVisible = false
T.siteChange(); H.paint()
run(export("g_hidden"), expect("g_hidden", { { "walk", 1, 4 } }))
print("ALL DONE")
