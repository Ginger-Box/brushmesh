-- Animation keys keep to their frames when the timeline changes while nobody
-- is looking: the 3D panel is closed, or the file is edited in another session.
--
-- Every cel gets a number of its own (cel.properties("pixel3d").t), written
-- together with the keys, and the keys carry the list of numbers each frame
-- had (anim.frames). Aseprite moves, copies, saves and undoes both on its own.
-- When a model is opened the list is compared with the frames as they are now.
-- Files without numbers get them with the next edit; until then the ids of the
-- images are remembered for as long as Aseprite runs.
return function(X)
  local E = X.E
  local closed = {}   -- sprite id -> frames when the panel left it
  X.closedFrames = closed

  local function imageCels(fn)
    for _, l in ipairs(X.allLayers(E.S().sprite)) do
      if l.isImage then for _, cel in ipairs(l.cels) do fn(cel) end end
    end
  end

  local function token(cel)
    local ok, t = pcall(function() return cel.properties(E.LKEY).t end)
    return ok and type(t) == "number" and t or nil
  end

  -- { { tokens of frame 1 }, ... } as they are in the sprite now
  local function readTokens(get)
    local out = {}
    for i = 1, #E.S().sprite.frames do out[i] = {} end
    imageCels(function(cel)
      local t, list = get(cel), out[cel.frameNumber]
      if t and list then list[#list+1] = t end
    end)
    return out
  end

  local function durations()
    local d = {}
    for i, fr in ipairs(E.S().sprite.frames) do d[i] = math.floor(fr.duration * 1000 + 0.5) end
    return d
  end

  -- (inside a transaction) gives every cel a number of its own; returns what
  -- the keys remember about the frames. Linked cels share theirs.
  function X.stampFrames(nextId)
    local owner, byImage, todo = {}, {}, {}
    nextId = nextId or 1
    imageCels(function(cel)
      local id, t = cel.image.id, token(cel)
      if byImage[id] == nil then
        if t and not owner[t] then owner[t] = id; byImage[id] = t
        else byImage[id] = false; todo[#todo+1] = cel end
        if t and t >= nextId then nextId = t + 1 end
      end
    end)
    for _, cel in ipairs(todo) do
      byImage[cel.image.id] = nextId
      cel.properties(E.LKEY).t = nextId
      nextId = nextId + 1
    end
    local frames = readTokens(function(cel) return byImage[cel.image.id] end)
    for i, l in ipairs(frames) do frames[i] = table.concat(l, " ") end
    return { ids = frames, ms = durations(), next = nextId }
  end

  -- old, new: per frame a list of tokens; keyed: set of old frames that matter.
  -- Returns map (old -> new, false = deleted), or nil when nothing moved;
  -- second result: true when some frames look alike and it is a guess
  -- ("lost": the keys are better left alone)
  function X.matchFrames(old, new, keyed, msOld, msNew)
    local no, nn = #old, #new
    local cntO, cntN = {}, {}
    for _, l in ipairs(old) do for _, t in ipairs(l) do cntO[t] = (cntO[t] or 0) + 1 end end
    for _, l in ipairs(new) do for _, t in ipairs(l) do cntN[t] = (cntN[t] or 0) + 1 end end
    -- what a frame is known by, without layers that came or went
    local function sig(l, other)
      local s = {}
      for _, t in ipairs(l) do if other[t] then s[#s+1] = t end end
      table.sort(s)
      return table.concat(s, " ")
    end
    local so, sn = {}, {}
    for i, l in ipairs(old) do so[i] = sig(l, cntN) end
    for i, l in ipairs(new) do sn[i] = sig(l, cntO) end
    if no == nn then
      local same, rev = true, true
      for i = 1, no do
        same = same and so[i] == sn[i]
        rev = rev and so[i] == sn[no + 1 - i]
      end
      if same then return nil end
      if rev then
        local map = {}
        for i = 1, no do map[i] = no + 1 - i end
        return map
      end
    end
    -- frames whose own picture is gone are not found by one they share
    local orphan = {}
    for i, l in ipairs(old) do
      local rarest, alive = math.huge, math.huge
      for _, t in ipairs(l) do
        rarest = math.min(rarest, cntO[t])
        if cntN[t] then alive = math.min(alive, cntO[t]) end
      end
      orphan[i] = #l == 0 or alive > rarest
    end
    local sets = {}
    for j, l in ipairs(new) do sets[j] = {}; for _, t in ipairs(l) do sets[j][t] = true end end
    local function score(i, j)
      if orphan[i] then return nil end
      local s = 0
      for _, t in ipairs(old[i]) do if sets[j][t] then s = s + 1 / cntO[t] end end
      if s == 0 then return nil end
      if msOld and msNew and msOld[i] == msNew[j] then s = s + 0.001 end
      return s + (keyed[i] and 0.0005 or 0)
    end
    -- the longest run of frames still in the same order
    local best, take = {}, {}
    for i = no + 1, 1, -1 do
      best[i], take[i] = {}, {}
      for j = nn + 1, 1, -1 do
        if i > no or j > nn then best[i][j] = 0
        else
          local b, c = best[i+1][j], 1
          if best[i][j+1] > b + 1e-9 then b, c = best[i][j+1], 2 end
          local s = score(i, j)
          if s and s + best[i+1][j+1] >= b - 1e-9 then b, c = s + best[i+1][j+1], 3 end
          best[i][j], take[i][j] = b, c
        end
      end
    end
    local map, used = {}, {}
    local i, j = 1, 1
    while i <= no and j <= nn do
      local c = take[i][j]
      if c == 3 then map[i] = j; used[j] = i; i, j = i + 1, j + 1
      elseif c == 1 then i = i + 1 else j = j + 1 end
    end
    -- frames that went somewhere else
    for a = 1, no do
      if not map[a] and not orphan[a] then
        local bs, bj
        for b = 1, nn do
          local s = not used[b] and score(a, b)
          if s and (not bs or s > bs) then bs, bj = s, b end
        end
        if bj then map[a] = bj; used[bj] = a end
      end
    end
    -- frames nothing is known about any more (empty, or redrawn from scratch):
    -- they are where the frames around them are
    local guess = false
    local a = 1
    while a <= no do
      if map[a] then a = a + 1
      else
        local z = a
        while z < no and not map[z+1] do z = z + 1 end
        local from, to = a > 1 and map[a-1] + 1 or 1, z < no and map[z+1] - 1 or nn
        local free = {}
        for b = from, to do
          local own = false
          for _, t in ipairs(new[b]) do if cntO[t] == 1 then own = true end end
          if not used[b] and not own then free[#free+1] = b end
        end
        local want = {}
        for f = a, z do if orphan[f] then want[#want+1] = f end end
        if #want > 0 and #free > 0 then
          for k, f in ipairs(want) do if free[k] then map[f] = free[k]; used[free[k]] = f end end
          if #free ~= #want then for _, f in ipairs(want) do guess = guess or keyed[f] end end
        end
        for f = a, z do map[f] = map[f] or false end
        a = z + 1
      end
    end
    -- frames that look the same (linked cels) and are more or fewer now
    local nOld, nNew, kOld, kinds = {}, {}, {}, 0
    for f, s in ipairs(so) do
      if orphan[f] then s = "?" .. f end
      if not nOld[s] then kinds = kinds + 1 end
      nOld[s] = (nOld[s] or 0) + 1
      if keyed[f] then kOld[s] = true end
    end
    for _, s in ipairs(sn) do nNew[s] = (nNew[s] or 0) + 1 end
    for f, s in ipairs(so) do
      if keyed[f] and not orphan[f] and nOld[s] > 1 and nNew[s] and nNew[s] ~= nOld[s] then
        guess = true
        if map[f] == false or kinds == 1 then return nil, "lost" end
      end
    end
    local moved = false
    for f = 1, no do if map[f] ~= f then moved = true end end
    if not moved then return nil, guess end
    return map, guess
  end

  local function keyedFrames(data)
    local set = {}
    for _, keys in pairs(data.objs) do for _, k in ipairs(keys) do set[k.f] = true end end
    return set
  end

  -- after a model was opened: puts the keys back on their frames
  function X.checkFrames()
    local S = E.S()
    if not S.sprite or app.sprite ~= S.sprite or not X.hasAnim() then return end
    -- (the timeline changed in the same moment: that one is followed live)
    if S.pendingFrames then return end
    local kept = S.sprite.properties(E.KEY).anim.frames
    local old, new, msOld = {}, nil, nil
    if type(kept) == "table" and type(kept.ids) == "table" then
      for i, s in ipairs(kept.ids) do
        old[i] = {}
        for t in tostring(s):gmatch("%d+") do old[i][#old[i]+1] = math.tointeger(tonumber(t)) end
      end
      msOld = type(kept.ms) == "table" and kept.ms or nil
      new = readTokens(token)
    else
      local c = closed[S.sprite.id]
      if not c then return end
      old, new = c, readTokens(function(cel) return cel.image.id end)
    end
    if #old == 0 then return end
    local data = X.animData()
    local map, guess = X.matchFrames(old, new, keyedFrames(data), msOld, durations())
    if map then
      X.moveKeysAlong(data, map)
      X.animWrite(data, "Keys Follow Frames")
      S.lastStamp = data.stamp
      E.say(guess and "The timeline changed while this panel was closed. The keys moved along, but some frames look the same: check them"
        or "The timeline changed while this panel was closed: the keys moved along with their frames", guess and true or false)
    elseif guess then
      E.say("The timeline changed while this panel was closed and its frames look the same: the keys stayed, check them", true)
    end
  end

  -- keys on their new frames; true when any moved
  function X.moveKeysAlong(data, map)
    local moved = false
    for uid, keys in pairs(data.objs) do
      local list, at = {}, {}
      for _, k in ipairs(keys) do
        local f = map[k.f]
        local known = f ~= nil
        if f == nil then f = k.f end   -- (a key past the last frame)
        if f ~= k.f then moved = true end
        -- never two keys on one frame: the one whose frame is known wins
        if f and not at[f] then
          k.f = f; list[#list+1] = k; at[f] = { #list, known }
        elseif f then
          moved = true
          if known and not at[f][2] then k.f = f; list[at[f][1]] = k; at[f][2] = true end
        end
      end
      table.sort(list, function(a, b) return a.f < b.f end)
      data.objs[uid] = #list > 0 and list or nil
    end
    return moved
  end

  -- live changes the one-block search can't explain (several blocks at once)
  local frameMap = X.frameMap
  function X.frameMap(old, new, cur)
    local map, lost = frameMap(old, new, cur)
    if not lost then return map, lost end
    local function ids(sigs)
      local out = {}
      for i, s in ipairs(sigs) do out[i] = {}; for t in s:gmatch(":(%d+)") do out[i][#out[i]+1] = tonumber(t) end end
      return out
    end
    local guess
    map, guess = X.matchFrames(ids(old), ids(new), E.S() and E.S().sprite and keyedFrames(X.animData(true)) or {})
    if guess then return nil, true end
    return map, false
  end

  function X.rememberFrames(S)
    if not (S.sprite and S.frameSigs) then return end
    pcall(function()
      local out = {}
      for i, s in ipairs(S.frameSigs) do out[i] = {}; for t in s:gmatch(":(%d+)") do out[i][#out[i]+1] = tonumber(t) end end
      closed[S.sprite.id] = out
    end)
  end

  X.on("attach", function() X.defer(X.checkFrames) end)
end
