-- shared mesh checks for the modeling tests: dofile(HERE.."/lib_meshcheck.lua")(M)
return function(M)
  local C = {}
  local V = M.vec
  function C.cnt(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end
  -- every directed edge once, and its opposite once
  function C.closed(mesh, filter)
    local half = {}
    for fi, f in ipairs(mesh.faces) do
      if not filter or filter(f) then
        local n = #f.v
        for k = 1, n do
          local key = f.v[k] .. ">" .. f.v[k % n + 1]
          if half[key] then return false, "edge twice " .. key .. " faces " .. half[key] .. "," .. fi end
          half[key] = fi
        end
      end
    end
    for key in pairs(half) do
      local a, b = key:match("(%d+)>(%d+)")
      if not half[b .. ">" .. a] then return false, "open " .. key .. " face " .. half[key] end
    end
    return true
  end
  -- volume from the triangle fans that are drawn (tells winding and holes)
  function C.volume(mesh)
    local v = 0
    for _, f in ipairs(mesh.faces) do
      local p0 = mesh.verts[f.v[1]]
      for k = 2, #f.v - 1 do v = v + V.dot(p0, V.cross(mesh.verts[f.v[k]], mesh.verts[f.v[k + 1]])) end
    end
    return v / 6
  end
  -- two faces with the same corners, back to back
  function C.lens(mesh)
    local seen = {}
    for _, f in ipairs(mesh.faces) do
      local ids = {}
      for k, vi in ipairs(f.v) do ids[k] = vi end
      table.sort(ids)
      local key = table.concat(ids, ",")
      if seen[key] then return true end
      seen[key] = true
    end
    return false
  end
  local function fin(x) return type(x) == "number" and x == x and math.abs(x) < 1e6 end
  -- indices, no repeated corner, no orphans, no doubled faces, sane UVs;
  -- flat = also no faces without area. Returns nil or what is wrong.
  function C.problem(mesh, flat)
    local used, seen = {}, {}
    for fi, f in ipairs(mesh.faces) do
      if #f.v < 3 then return "face " .. fi .. " has " .. #f.v .. " corners" end
      local at, ids = {}, {}
      for k, vi in ipairs(f.v) do
        if not mesh.verts[vi] then return "face " .. fi .. " bad index " .. tostring(vi) end
        if at[vi] then return "face " .. fi .. " repeats a vertex" end
        at[vi] = true; used[vi] = true; ids[k] = vi
      end
      table.sort(ids)
      -- same vertices in the same direction = the same face twice
      local start = 1
      for k, vi in ipairs(f.v) do if vi == ids[1] then start = k end end
      local key = table.concat(ids, ",") .. ">" .. f.v[start % #f.v + 1]
      if seen[key] then return "face " .. fi .. " doubles " .. seen[key] end
      seen[key] = fi
      if not mesh.objects[f.o] then return "face " .. fi .. " has no object" end
      if f.uv then
        if #f.uv ~= #f.v then return "face " .. fi .. " uv count" end
        for _, u in ipairs(f.uv) do if not (fin(u[1]) and fin(u[2])) then return "face " .. fi .. " bad uv" end end
      end
      if flat and V.len(M.faceNormal(mesh, f)) < 0.5 then return "face " .. fi .. " has no area" end
    end
    for i, v in ipairs(mesh.verts) do
      if not used[i] then return "vertex " .. i .. " unused" end
      if not (fin(v[1]) and fin(v[2]) and fin(v[3])) then return "vertex " .. i .. " not finite" end
    end
  end
  function C.str(mesh)
    local function s(t) if type(t) == "table" then local o = {} for i, x in ipairs(t) do o[i] = s(x) end return "{" .. table.concat(o, ",") .. "}" end
      return type(t) == "number" and string.format("%.6f", t) or tostring(t) end
    local d = M.serialize(mesh)
    return s(d.verts) .. s(d.faces) .. s(d.objects) .. s(d.uids)
  end
  return C
end
