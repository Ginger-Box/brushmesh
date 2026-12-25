-- exports rigged, animated models and has tests/gltf_check.py take them apart
local H = dofile(app.params.src .. "/../tests/lib_rig.lua")
local check, M, X, T = H.check, H.M, H.X, H.T
local S = H.open("empty")
local run; function run(file, expected)
  local cmd = string.format("python3 '%s' '%s' %s 2>&1", app.params.src .. "/../tests/gltf_check.py", file, expected and ("'" .. expected .. "'") or "")
  local p = assert(io.popen(cmd)); local out = p:read("a"); p:close()
  if app.os.windows and out:find("Python was not found") then print("ok  NOT CHECKED, no Python here: " .. file .. " | " .. tostring(expected))
  else check(out:match("^glTF ok"), out:gsub("%s+$", "")) end
  if file:find("%.gltf$") then
    run(file:gsub("%.gltf$", ".glb"), expected)
    local a, b = app.fs.fileSize(file), app.fs.fileSize((file:gsub("%.gltf$", ".glb")))
    check(b < a, "the .glb is smaller: " .. b .. " / " .. a)
  end
end
local function export(name, o)
  local d = { ok = true, fmt = X.EXPORT[2], path = H.OUT .. "/" .. name, unit = "16", hidden = false, anim = true, pose = true }
  for k, v in pairs(o or {}) do d[k] = v end
  os.remove(d.path .. ".gltf")   -- (it would ask before replacing it)
  NEXT_DATA = d; T.export()
  -- the same as .glb: everything the checker asks of the text file
  local b = {}; for k, v in pairs(d) do b[k] = v end
  b.fmt = X.EXPORT[1]; os.remove(d.path .. ".glb"); NEXT_DATA = b; T.export()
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
run(export("g_walk"), expect("g_walk", { { "Animation-loop", 1, 8 } }))
app.transaction("tags", function() H.spr:newTag(1, 4).name = "walk"; H.spr:newTag(5, 8).name = "att\"ack\\" end)
T.siteChange(); H.paint()
run(export("g_tags"), expect("g_tags", { { "walk-loop", 1, 4 }, { 'att"ack\\-loop', 5, 8 } }))
X.setInterp("step"); run(export("g_step")); X.setInterp("smooth"); run(export("g_smooth"))
-- a hidden parent: its node stays, so the rest does not fall off
S.mesh.objects[H.obj("Body")].hidden = true; T.layerMap()[S.mesh.objects[H.obj("Body")].uid].isVisible = false
T.siteChange(); H.paint()
run(export("g_hidden"), expect("g_hidden", { { "walk-loop", 1, 4 } }))
-- names: a tag that says loop already, two tags with one name, a tag without a name
app.transaction("tags", function()
  while #H.spr.tags > 0 do H.spr:deleteTag(H.spr.tags[1]) end
  H.spr:newTag(1, 2).name = "RunLoop"; H.spr:newTag(3, 4).name = "a"; H.spr:newTag(5, 6).name = "a"; H.spr:newTag(7, 8).name = ""
end)
T.siteChange()
local got = {}; for _, c in ipairs(X.gltfAnim().clips) do got[#got+1] = c.name end
check(table.concat(got, "|") == "RunLoop|a-loop|a 2-loop|Animation-loop", "clip names: " .. table.concat(got, "|"))
S.mesh.objects[H.obj("Body")].hidden = false; T.layerMap()[S.mesh.objects[H.obj("Body")].uid].isVisible = true
T.siteChange(); H.paint(); H.frame(1)
-- the same model as OBJ on this frame, for blender_import.py
for _, e in ipairs({ "obj", "mtl", "png" }) do os.remove(H.OUT .. "/g_obj." .. e) end
NEXT_DATA = { ok = true, fmt = X.EXPORT[3], path = H.OUT .. "/g_obj.obj", unit = "16", hidden = false, pose = true }; T.export()
local mtl = io.open(H.OUT .. "/g_obj.mtl"):read("a")
check(mtl:find("map_Kd g_obj.png", 1, true) and app.fs.isFile(H.OUT .. "/g_obj.png"), "OBJ: texture next to the file")
print("ALL DONE")
