-- Paint layers: an object can have more layers than its own. They lie over (or
-- under) it in Aseprite's timeline and the model shows them put together, the
-- way Aseprite does it (order, eyes, opacity, blend mode, cel z-index).
--
-- Which layers belong to an object:
--   * its own layer            properties("pixel3d").obj = uid   (the "base")
--   * its paint layers         properties("pixel3d").over = uid  (0 = nobody's)
--   * plain layers without a tag that the user made directly above one of
--     those, or in a group with only this object in it. They get their tag
--     with the first stroke or UV change that writes to them.
--   * copies of its own layer (Duplicate Layer in the timeline)
-- The eye of the base hides the whole object, eyes of paint layers only them.
--
-- For other modules (oi = object index, S.mesh.objects[oi]):
--   X.addPaintLayer(oi, name, opts) -> layer       one undo step
--       opts (all optional): opacity = 0..255, blend = BlendMode.X,
--       top = true (over all others; else over the active one), after = layer,
--       image = Image (canvas size) put on every frame, or { [frame] = Image },
--       select = false (do not make it the active layer), label = undo text,
--       tag = "key" (kept in the layer's properties, see X.taggedLayer).
--       Inside a running transaction (S.busy) it joins that one.
--   X.paintLayersOf(oi)     -> { layer, ... }      bottom to top, without the base
--   X.layerStack(oi)        -> { layer, ... }      the same with the base
--   X.activePaintLayer(oi)  -> layer               where strokes on oi go
--   X.setPaintLayer(layer)                         makes it the active one
--   X.taggedLayer(oi, tag)  -> layer or nil
--   X.firmStack(oi)         -> layerStack, all tagged; use it before writing
--   X.objTexture(oi, frame, belowLayer) -> Image   what the model shows
--       (belowLayer: only what lies under that layer)
--   X.seenTexel(x, y, fi)   -> color in a stroke: the active layer and all under it
--   X.exportTexture(mesh, frame) -> Image          the texture for a file
--   X.layerEdit(label, fn)                         a transaction, view updated after
-- Strokes: X.putTexel / X.getTexel work on the active layer; the shown color
-- is put together again for changed texels only (X.flushTexels, called by
-- E.recolorTexels).

return function(X)
  local E, M = X.E, X.M
  local T, TIPS = E.T, E.TIPS
  local LKEY = E.LKEY
  local say, hit = E.say, E.hit
  local floor, max, min = math.floor, math.max, math.min
  local function st8() return E.S() end

  local function prop(l, name)
    local ok, v = pcall(function() return l.properties(LKEY)[name] end)
    return ok and v or nil
  end
  local function plain(l)
    if not l.isImage or l.isTilemap then return false end
    local ok, other = pcall(function() return l.isReference or l.isBackground end)
    return not (ok and other)
  end

  -----------------------------------------------------------------------------
  -- which layers belong to which object
  -----------------------------------------------------------------------------
  -- uid -> layers, bottom to top; uid -> base layer
  function X.layerStacks()
    local S = st8()
    local stacks, base = {}, {}
    if not S or not S.sprite or not S.mesh then return stacks, base end
    local known = {}
    for _, o in ipairs(S.mesh.objects) do known[o.uid] = true end
    local function add(uid, l)
      local s = stacks[uid]
      if not s then s = {}; stacks[uid] = s end
      s[#s+1] = l
    end
    -- the objects inside a group: a uid when it is only one, else how many
    local function inside(g, set)
      for _, l in ipairs(g.layers) do
        if l.isGroup then inside(l, set)
        elseif l.isImage then
          local uid = X.layerUid(l)
          if uid and known[uid] then set[uid] = true end
        end
      end
      return set
    end
    local function scan(container, inherit)
      local cur = inherit
      for _, l in ipairs(container.layers) do
        if l.isGroup then
          local set = inside(l, {})
          local one = next(set)
          if one and next(set, one) then scan(l, nil); cur = inherit   -- several objects
          elseif one then scan(l, one); cur = inherit
          else scan(l, cur) end
        elseif l.isImage then
          local uid, over = X.layerUid(l), prop(l, "over")
          if uid then
            if known[uid] then
              if not base[uid] then base[uid] = l end
              add(uid, l)
              cur = uid
            else cur = inherit end
          elseif type(over) == "number" then
            if known[over] then add(over, l); cur = over end
          elseif cur and plain(l) then add(cur, l) end
        end
      end
    end
    scan(S.sprite, nil)
    return stacks, base
  end

  function X.layerStack(oi, stacks)
    local S = st8()
    local o = S.mesh and S.mesh.objects[oi]
    return o and (stacks or X.layerStacks())[o.uid] or {}
  end

  function X.paintLayersOf(oi)
    local S = st8()
    local o = S.mesh and S.mesh.objects[oi]
    if not o then return {} end
    local stacks, base = X.layerStacks()
    local out = {}
    for _, l in ipairs(stacks[o.uid] or {}) do if l ~= base[o.uid] then out[#out+1] = l end end
    return out
  end

  function X.objectOfLayer(layer)
    local S = st8()
    if not layer or not S.mesh then return nil end
    local stacks = X.layerStacks()
    for oi, o in ipairs(S.mesh.objects) do
      for _, l in ipairs(stacks[o.uid] or {}) do if l == layer then return oi end end
    end
    return nil
  end

  function X.taggedLayer(oi, tag)
    for _, l in ipairs(X.paintLayersOf(oi)) do if prop(l, "tag") == tag then return l end end
    return nil
  end

  -- (inside a transaction) layers the user made by hand get their tag
  function X.firm(l, uid)
    if not X.layerUid(l) and prop(l, "over") ~= uid then l.properties(LKEY).over = uid end
  end
  function X.firmStack(oi)
    local S = st8()
    local stack = X.layerStack(oi)
    for _, l in ipairs(stack) do X.firm(l, S.mesh.objects[oi].uid) end
    return stack
  end

  -- where strokes on object oi go: the timeline's active layer if it is one of
  -- the object's, else the one used last on this object, else its own layer
  function X.activePaintLayer(oi)
    local S = st8()
    local o = S.mesh and S.mesh.objects[oi]
    if not o then return nil end
    local stacks, base = X.layerStacks()
    local stack = stacks[o.uid]
    if not stack then return nil end
    local now, last = app.sprite == S.sprite and app.layer or nil, S.paintAt and S.paintAt[o.uid]
    local found
    for _, l in ipairs(stack) do
      if l == now then return l end
      if l == last then found = l end
    end
    return found or base[o.uid] or stack[1]
  end

  function X.rememberLayer(oi, layer)
    local S = st8()
    S.paintAt = S.paintAt or {}
    S.paintAt[S.mesh.objects[oi].uid] = layer
  end

  function X.setPaintLayer(layer)
    local S = st8()
    local oi = X.objectOfLayer(layer)
    if not oi then return end
    X.rememberLayer(oi, layer)
    if S.active ~= oi then
      S.active = oi
      S.objSel = { [oi] = true }
      S.uvSel = nil
    end
    S.syncedActive, S.lastLayer = oi, layer
    if app.sprite == S.sprite and app.layer ~= layer then pcall(function() app.layer = layer end) end
    E.sceneChanged()
  end

  -- a stroke starts on this face: its object becomes the active one, so the
  -- timeline and the object list show the layer that takes the paint.
  -- false = that layer is locked or hidden
  function X.paintOn(fi)
    local S = st8()
    local f = S.mesh.faces[fi]
    if not f or not X.inMask(fi) then return end
    local l = X.activePaintLayer(f.o)
    if l and f.o ~= S.active then X.setPaintLayer(l) end
    return X.canPaint(fi, true)
  end

  -- is the layer shown, with the groups around it?
  function X.layerShown(l)
    if not l.isVisible then return false end
    local S = st8()
    local p = l.parent
    while p and p ~= S.sprite do
      if not p.isVisible then return false end
      p = p.parent
    end
    return true
  end
  function X.showLayer(l)
    local S = st8()
    l.isVisible = true
    local p = l.parent
    while p and p ~= S.sprite do p.isVisible = true; p = p.parent end
  end

  -- "locked" or "hidden" when Aseprite would not paint on it either
  function X.layerClosed(l)
    if not l then return nil end   -- (its layer was deleted: the next stroke makes a new one)
    local S = st8()
    local p = l
    while p and p ~= S.sprite do
      if not p.isEditable then return "locked" end
      p = p.parent
    end
    return not X.layerShown(l) and "hidden" or nil
  end

  function X.faceLayer_(f)
    local S = st8()
    local l = f and X.activePaintLayer(f.o)
    if not l then
      l = app.layer
      if not l or l.sprite ~= S.sprite then error("select a layer of the model", 0) end
    end
    if not l.isImage then error("select an image layer to paint on", 0) end
    return l
  end

  -- a locked or hidden layer takes no paint (and says so); looked up once per
  -- stroke and object
  function X.canPaint(fi, tell)
    if not X.inMask(fi) then return false end
    local S = st8()
    local oi, st = S.mesh.faces[fi].o, S.stroke
    local open = st and st.open and st.open[oi]
    if open == nil then
      local l = X.activePaintLayer(oi)
      local closed = l and X.layerClosed(l)
      -- (Mirror: the other arm, hidden to see this one better, is painted too)
      if closed == "hidden" and S.mirror and oi ~= S.active then
        local _, base = X.layerStacks()
        local b = base[S.mesh.objects[oi].uid]
        if b and X.layerClosed(b) == "hidden" then closed = nil end
      end
      if closed and ((st and not st.ghost) or tell) then
        say("Layer \"" .. l.name .. "\" is " .. closed .. (closed == "hidden" and ": click its eye to paint on it" or ": unlock it to paint on it"), true)
      end
      open = not closed
      if st then st.open = st.open or {}; st.open[oi] = open end
    end
    return open
  end

  -- is a layer these texels { {x, y, face}, ... } live on closed? (says which)
  function X.anyClosed(list)
    local S, seen = st8(), {}
    for _, p in ipairs(list or {}) do
      local o = S.mesh.faces[p[3]].o
      if seen[o] == nil then
        seen[o] = true
        if X.layerClosed(X.activePaintLayer(o)) then X.canPaint(p[3], true); return true end
      end
    end
    return false
  end

  -- the reason a click was refused: a closed layer comes first
  local note = X.maskNote
  function X.maskNote(hit)
    local l = hit and hit.face and X.activePaintLayer(st8().mesh.faces[hit.face].o)
    if l and X.layerClosed(l) then
      say("Layer \"" .. l.name .. "\" is " .. X.layerClosed(l) .. ": open it in the object list or the timeline to paint on it", true)
    else note(hit) end
  end

  -----------------------------------------------------------------------------
  -- putting the layers together
  -----------------------------------------------------------------------------
  local function mul8(a, b) local t = a * b + 128; return ((t >> 8) + t) >> 8 end

  -- what makes object oi's texture on a frame, bottom to top:
  -- { layer, img, pos, op, blend }. want = a layer that is listed even without
  -- a cel (it is about to get one)
  function X.texItems(oi, frame, stacks, want)
    local S = st8()
    local o = S.mesh.objects[oi]
    local base
    if not stacks then stacks, base = X.layerStacks() end
    local stack = stacks[o.uid]
    if not stack then return {} end
    local own = base and base[o.uid]
    if not own then for _, l in ipairs(stack) do if X.layerUid(l) == o.uid then own = l; break end end end
    -- groups around the base hide the object, not single layers of it
    local around = {}
    local p = own and own.parent
    while p and p ~= S.sprite do around[#around+1] = p; p = p.parent end
    local function shown(l)
      if l == own then return true end
      if not l.isVisible then return false end
      local q = l.parent
      while q and q ~= S.sprite do
        local same = false
        for _, a in ipairs(around) do if a == q then same = true end end
        if same then break end
        if not q.isVisible then return false end
        q = q.parent
      end
      return true
    end
    local pv = S.texPreview and S.texPreview[o.uid]
    local items, zs = {}, false
    for i, l in ipairs(stack) do
      if pv and pv.layer == l then
        items[#items+1] = { layer = l, img = pv.img, pos = Point(0, 0), op = l.opacity, blend = pv.blend, at = i, z = 0 }
      elseif shown(l) then
        local cel = l:cel(frame)
        if cel then
          local z = cel.zIndex or 0
          if z ~= 0 then zs = true end
          items[#items+1] = { layer = l, img = cel.image, pos = cel.position, op = mul8(l.opacity or 255, cel.opacity or 255),
            blend = l.blendMode or BlendMode.NORMAL, at = i, z = z }
        elseif want and l == want then
          items[#items+1] = { layer = l, op = l.opacity or 255, blend = l.blendMode or BlendMode.NORMAL, at = i, z = 0 }
        end
      end
    end
    if pv and not pv.layer then
      items[#items+1] = { img = pv.img, pos = Point(0, 0), op = 255, blend = pv.blend, at = #stack + 1, z = 0 }
    end
    if zs then
      -- cel z-index: moved by that many layers of the whole timeline
      local n, order = 0, {}
      local function number(c)
        for _, l in ipairs(c.layers) do
          if l.isVisible then
            n = n + 1
            for _, it in ipairs(items) do if it.layer == l then order[it] = n end end
            if l.isGroup then number(l) end
          end
        end
      end
      number(S.sprite)
      for _, it in ipairs(items) do it.key = (order[it] or it.at) + it.z end
      table.sort(items, function(a, b)
        if a.key ~= b.key then return a.key < b.key end
        if a.z ~= b.z then return a.z < b.z end
        return a.at < b.at
      end)
    end
    return items
  end

  local function alone(items)
    return #items == 1 and items[1].op == 255 and items[1].blend == BlendMode.NORMAL
  end

  function X.objTexture(oi, frame, below, stacks)
    local S = st8()
    local items = X.texItems(oi, frame, stacks)
    local out = Image(S.sprite.width, S.sprite.height, ColorMode.RGB)
    if alone(items) and not below then out:drawImage(items[1].img, items[1].pos); return out end
    for _, it in ipairs(items) do
      if below and it.layer == below then break end
      out:drawImage(it.img, it.pos, it.op, it.blend)
    end
    return out
  end

  -- strokes: a texel of the active layer got a new value; the color the model
  -- shows follows (with other layers around: in flushTexels)
  function X.showTexel(oi, tex, ti, value, layer)
    local S = st8()
    local st = S.stroke
    st.comp = st.comp or {}
    local c = st.comp[oi]
    if not c then
      local items = X.texItems(oi, st.frame, nil, layer)
      c = { layer = layer, items = items, tex = tex, dirty = {} }
      c.simple = #items == 0 or (alone(items) and items[1].layer == layer)
      st.comp[oi] = c
    end
    -- (the row is read again even if the layer is back to what it was: undo)
    local touched = S.texTouched
    if not touched then touched = {}; S.texTouched = touched end
    touched[ti // S.tex.w] = true
    if c.simple then tex.pix[ti + 1] = value; st.shown = true else c.dirty[ti] = true end
  end

  local TILE = 32
  function X.flushTexels()
    local S = st8()
    local st = S.stroke
    if not st or not st.comp then return end
    local tw = S.tex.w
    for _, c in pairs(st.comp) do
      if next(c.dirty) then
        local live, pix, tiles = X.strokeImage(c.layer), c.tex.pix, {}
        for ti in pairs(c.dirty) do
          local k = (ti // tw // TILE) * 65536 + ti % tw // TILE
          local t = tiles[k]
          if t then t[#t+1] = ti else tiles[k] = { ti } end
        end
        c.dirty = {}
        for k, list in pairs(tiles) do
          local ox, oy = k % 65536 * TILE, k // 65536 * TILE
          local patch = Image(TILE, TILE, ColorMode.RGB)
          for _, it in ipairs(c.items) do
            if it.layer == c.layer then patch:drawImage(live, Point(-ox, -oy), it.op, it.blend)
            else patch:drawImage(it.img, Point(it.pos.x - ox, it.pos.y - oy), it.op, it.blend) end
          end
          for _, ti in ipairs(list) do
            local v = patch:getPixel(ti % tw - ox, ti // tw - oy)
            if pix[ti + 1] ~= v then pix[ti + 1] = v; st.shown = true end
          end
        end
      end
    end
  end

  -- the color a tool changes: the active layer's own pixel, or where it is
  -- empty the one that shows from the layers below
  function X.paintedTexel(x, y, fi)
    local v = X.getTexel(x, y, fi)
    if v >> 24 > 0 then return v end
    return X.seenTexel(x, y, fi)
  end

  -- the bucket compares what you see up to the active layer: on an empty
  -- layer it finds the areas painted below, and shading above does not cut them
  function X.seenTexel(x, y, fi)
    local S = st8()
    local st, oi = S.stroke, S.mesh.faces[fi].o
    st.under = st.under or {}
    local img = st.under[oi]
    if img == nil then
      local layer = X.faceLayer(fi)
      local items = X.texItems(oi, st.frame, nil, layer)
      img = false
      if items[1] and items[1].layer ~= layer then
        img = Image(S.sprite.width, S.sprite.height, ColorMode.RGB)
        for _, it in ipairs(items) do
          if it.img then img:drawImage(it.img, it.pos, it.op, it.blend) end
          if it.layer == layer then break end
        end
      end
      st.under[oi] = img
    end
    if not img then return X.getTexel(x, y, fi) end
    if x < 0 or y < 0 or x >= img.width or y >= img.height then return 0 end
    return img:getPixel(x, y)
  end

  -- after a stroke nobody can see: say which layer covers it
  function X.strokeDone(st)
    if st.shown or not st.comp then return end
    for _, o in pairs(st.orig) do
      local c = o.oi and st.comp[o.oi]
      local above
      for _, it in ipairs(c and c.items or {}) do
        if above and it.img and it.layer and it.op == 255 and it.blend == BlendMode.NORMAL then
          local x, y = o.x - it.pos.x, o.y - it.pos.y
          if x >= 0 and y >= 0 and x < it.img.width and y < it.img.height and it.img:getPixel(x, y) >> 24 == 255 then
            say("Painted under \"" .. it.layer.name .. "\", which covers it there")
            return
          end
        end
        if it.layer == c.layer then above = true end
      end
    end
  end

  -- the texture for a file: every face of `mesh` with the pixels the model
  -- shows (also of hidden objects), the rest as on the canvas
  function X.exportTexture(mesh, frame)
    local S = st8()
    local out = Image(S.sprite.width, S.sprite.height, ColorMode.RGB)
    out:drawSprite(S.sprite, frame.frameNumber)
    local stacks, tex = X.layerStacks(), {}
    for _, f in ipairs(mesh.faces) do
      if f.uv and S.mesh.objects[f.o] then
        if tex[f.o] == nil then
          tex[f.o] = #X.layerStack(f.o, stacks) > 0 and X.objTexture(f.o, frame, nil, stacks) or false
        end
        if tex[f.o] then
          for _, r in ipairs(M.faceCover(f)) do
            local row = Image(r.w, 1, ColorMode.RGB)
            row:drawImage(tex[f.o], Point(-r.x, -r.y))
            out:drawImage(row, Point(r.x, r.y), 255, BlendMode.SRC)
          end
        end
      end
    end
    return out
  end

  -----------------------------------------------------------------------------
  -- making and changing layers
  -----------------------------------------------------------------------------
  function X.layerEdit(label, fn)
    local S = st8()
    if S.busy then return fn() end       -- part of a bigger step
    if app.sprite ~= S.sprite then error("switch to the model's tab first", 0) end
    if S.sprite.colorMode ~= ColorMode.RGB then error("the texture must be RGB: Sprite > Color Mode > RGB Color", 0) end
    S.busy = true
    local ok, err = pcall(app.transaction, label, fn)
    S.busy = false
    S.texDirty = true
    if not ok then error(err, 0) end
    app.refresh()
    E.sceneChanged()
  end

  function X.placeAbove(l, ref)
    if l.parent ~= ref.parent then l.parent = ref.parent end
    local r = ref.stackIndex
    l.stackIndex = l.stackIndex < r and r or r + 1
  end
  function X.placeBelow(l, ref)
    if l.parent ~= ref.parent then l.parent = ref.parent end
    local r = ref.stackIndex
    l.stackIndex = l.stackIndex < r and r - 1 or r
  end

  function X.freeLayerName(oi, name)
    local used = {}
    for _, l in ipairs(X.layerStack(oi)) do used[l.name] = true end
    if name and not used[name] then return name end
    local n = name and 2 or 1
    while used[(name or "Paint") .. " " .. n] do n = n + 1 end
    return (name or "Paint") .. " " .. n
  end

  -- (inside a transaction) one picture for all frames: a stroke on any of them
  -- shows on all
  function X.shareCels(l)
    local S = st8()
    local n, layer, frame, frames = #S.sprite.frames, app.layer, app.frame, {}
    for i = 1, n do
      frames[i] = i
      if not l:cel(i) then S.sprite:newCel(l, i, Image(S.sprite.width, S.sprite.height, ColorMode.RGB), Point(0, 0)) end
    end
    l.isContinuous = true
    app.layer = l
    app.range.layers, app.range.frames = { l }, frames
    app.command.LinkCels()
    app.range:clear()
    if layer then app.layer = layer end
    if frame then app.frame = frame end
  end
  function X.addPaintLayer(oi, name, opts)
    local S = st8()
    opts = opts or {}
    local o = S.mesh.objects[oi]
    local made
    X.layerEdit(opts.label or "Add Paint Layer", function()
      local base = X.ensureObjLayer(oi)
      local stack = X.firmStack(oi)
      local ref = opts.after or (not opts.top and X.activePaintLayer(oi)) or stack[#stack] or base
      local keep = app.layer
      made = S.sprite:newLayer()
      made.name = X.freeLayerName(oi, name)
      local p = made.properties(LKEY)
      p.over = o.uid
      if opts.tag then p.tag = opts.tag end
      if opts.opacity then made.opacity = opts.opacity end
      if opts.blend then made.blendMode = opts.blend end
      X.placeAbove(made, ref)
      if opts.image then
        for i, fr in ipairs(S.sprite.frames) do
          local img = type(opts.image) == "table" and opts.image[i] or type(opts.image) ~= "table" and opts.image
          if img then X.setCelImage(made, fr, Image(img)) end
        end
      elseif base.isContinuous and not opts.tag and #S.sprite.frames > 1 then
        -- the object's paint is the same on every frame (a ready walk): so is this
        X.shareCels(made)
      end
      if opts.select == false and keep then pcall(function() app.layer = keep end) end
    end)
    if opts.select ~= false then X.setPaintLayer(made) end
    return made
  end

  -- every texel in the rects empty, on all frames?
  local function emptyIn(l, rects)
    local seen = {}
    for _, cel in ipairs(l.cels) do
      if not seen[cel.image.id] then
        seen[cel.image.id] = true
        for _, pr in ipairs(rects) do
          local r = pr.from or pr
          local t = Image(max(1, r.w), max(1, r.h), ColorMode.RGB)
          t:drawImage(cel.image, Point(cel.position.x - r.x, cel.position.y - r.y))
          if not t:isEmpty() then return false end
        end
      end
    end
    return true
  end

  local function celLooks(src, dst)
    local S = st8()
    for _, fr in ipairs(S.sprite.frames) do
      local a, b = src:cel(fr), dst:cel(fr)
      if a and b then
        if a.opacity ~= b.opacity then b.opacity = a.opacity end
        pcall(function() if a.zIndex ~= b.zIndex then b.zIndex = a.zIndex end end)
      end
    end
  end

  -- (inside a transaction) the pixels of `stack` (an object's layers) in the
  -- rects go to object oi: its own layer, and a copy of every paint layer that
  -- has something there. Arguments after oi: see X.copyRects.
  function X.copyStack(stack, base, oi, rects, clear, keepClear)
    local S = st8()
    local dst, copy = X.ensureObjLayer(oi), rects.copy or X.copyRects
    if base then copy(base, dst, rects, clear, keepClear) end
    local top, over = dst, base == nil
    for _, l in ipairs(stack or {}) do
      if l == base then over = true
      elseif not emptyIn(l, rects) then
        local n = S.sprite:newLayer()
        n.name, n.opacity, n.blendMode, n.isVisible = l.name, l.opacity, l.blendMode, l.isVisible
        local p, tag = n.properties(LKEY), prop(l, "tag")
        p.over = S.mesh.objects[oi].uid
        if tag then p.tag = tag end
        if over then X.placeAbove(n, top); top = n else X.placeBelow(n, dst) end
        copy(l, n, rects, clear, keepClear)
        celLooks(l, n)
        if l.isContinuous and X.freshLayer then X.freshLayer(n) end
      end
    end
    if clear then for _, l in ipairs(stack or {}) do
      local uid = base and X.layerUid(base)
      if uid then X.firm(l, uid) end
    end end
  end

  -- (inside a transaction) Join: the paint layers of a joined object go to
  -- object oi. Same name and look = into the same layer.
  function X.joinStack(stack, base, oi, rects)
    local S = st8()
    local uid = S.mesh.objects[oi].uid
    local over = base == nil
    local own = X.objLayer(oi)
    for _, l in ipairs(stack) do
      if l == base then over = true
      else
        local mine, same = X.firmStack(oi), nil
        for _, q in ipairs(mine) do
          if q ~= own and q.name == l.name and q.opacity == l.opacity and q.blendMode == l.blendMode and q.isVisible == l.isVisible then same = q end
        end
        if same then
          X.copyRects(l, same, rects, false)
          S.sprite:deleteLayer(l)
        else
          local p = l.properties(LKEY)
          p.obj, p.over = nil, uid
          if over then X.placeAbove(l, mine[#mine] or own) else X.placeBelow(l, own) end
        end
      end
    end
  end

  -- (inside a transaction) an object is gone: so are its layers. A layer that
  -- never got a tag may be something else the user drew: it stays, for nobody.
  function X.dropStack(stack, uid)
    local S = st8()
    for _, l in ipairs(stack or {}) do
      pcall(function()
        if X.layerUid(l) or prop(l, "over") == uid or #l.cels == 0 then S.sprite:deleteLayer(l)
        else l.properties(LKEY).over = 0 end
      end)
    end
  end

  -- clipboard: all layers of an object with their pixels on a frame
  function X.clipStack(oi, frame)
    local stacks, base = X.layerStacks()
    local uid = st8().mesh.objects[oi].uid
    local out = {}
    for _, l in ipairs(stacks[uid] or {}) do
      local cel = l:cel(frame)
      out[#out+1] = { base = l == base[uid] or nil, name = l.name, opacity = l.opacity, blend = l.blendMode, tag = prop(l, "tag"),
        visible = l.isVisible, celOpacity = cel and cel.opacity, img = Image(X.celImage(l, frame)) }
    end
    return out
  end

  -- (inside a transaction) puts them on object oi. list = { { f = new face,
  -- fn = its texel -> the texel in the copied pictures }, ... }
  function X.pasteStack(oi, layers, list)
    local S = st8()
    local own = X.ensureObjLayer(oi)
    local top, over = own, true
    for _, c in ipairs(layers) do if c.base then over = false end end
    for _, c in ipairs(layers) do
      local dst = own
      if c.base then over = true
      elseif c.img:isEmpty() then dst = nil
      else
        dst = S.sprite:newLayer()
        dst.name, dst.opacity, dst.blendMode, dst.isVisible = c.name, c.opacity, c.blend, c.visible
        local p = dst.properties(LKEY)
        p.over = S.mesh.objects[oi].uid
        if c.tag then p.tag = c.tag end
        if over then X.placeAbove(dst, top); top = dst else X.placeBelow(dst, own) end
      end
      for _, fr in ipairs(dst and S.sprite.frames or {}) do
        local out = X.celImage(dst, fr)
        local W, H = out.width, out.height
        local iw, ih = c.img.width, c.img.height
        for _, e in ipairs(list) do
          for _, r in ipairs(M.faceCover(e.f)) do
            for x = r.x, r.x + r.w - 1 do
              local u, v = e.fn(x + 0.5, r.y + 0.5)
              local sx, sy = floor(u), floor(v)
              if sx >= 0 and sy >= 0 and sx < iw and sy < ih and x >= 0 and r.y >= 0 and x < W and r.y < H then
                out:drawPixel(x, r.y, c.img:getPixel(sx, sy))
              end
            end
          end
        end
        X.setCelImage(dst, fr, out)
        if not c.base and c.celOpacity and c.celOpacity < 255 then dst:cel(fr).opacity = c.celOpacity end
      end
    end
  end

  -----------------------------------------------------------------------------
  -- commands
  -----------------------------------------------------------------------------
  -- the active paint layer of the active object: oi, layer (nil = its own), all layers
  local function current(what)
    if not E.needModel() then return end
    local S = st8()
    if not S.active then say("Select an object first"); return end
    local l = X.activePaintLayer(S.active)
    if what and (not l or l == X.objLayer(S.active)) then
      say(what .. " works on a paint layer: pick or add one first")
      return S.active
    end
    return S.active, l
  end
  X.currentPaintLayer = current

  function X.newPaintLayer()
    local oi = current()
    if not oi then return end
    local l = X.addPaintLayer(oi)
    say("Painting on \"" .. l.name .. "\" over " .. st8().mesh.objects[oi].name .. " - the paint below stays")
  end

  -- eyes are not part of undo in Aseprite either
  function X.toggleLayerEye(l)
    l.isVisible = not X.layerShown(l)
    if l.isVisible then X.showLayer(l) end
    local S = st8()
    S.layerSig = nil
    X.pullLayers()
    S.texDirty = true
    pcall(app.refresh)
    E.sceneChanged()
  end

  function X.renamePaintLayer(l)
    if not l then local _; _, l = current("Rename") end
    if not l then return end
    local d = Dialog { title = "Rename paint layer" }
    d:entry { id = "name", label = "Name", text = l.name, focus = true }
    d:button { id = "ok", text = "OK", focus = true }
    d:button { id = "cancel", text = "Cancel" }
    d:show(); X.keysLost()
    local name = d.data.ok and d.data.name
    if name and name ~= "" and name ~= l.name and st8() then
      X.layerEdit("Rename Paint Layer", function() l.name = name end)
    end
  end

  function X.deletePaintLayer()
    local S = st8()
    local oi, l = current("Delete")
    if not l then return end
    local stack, below = X.layerStack(oi), nil
    for i, q in ipairs(stack) do if q == l then below = stack[i - 1] or stack[i + 1] end end
    local name = l.name
    X.layerEdit("Delete Paint Layer", function() S.sprite:deleteLayer(l) end)
    if below then X.setPaintLayer(below) end
    say("Deleted \"" .. name .. "\"")
  end

  function X.setLayerOpacity(v)
    local _, l = current("Opacity")
    if l then X.layerEdit("Paint Layer Opacity", function() l.opacity = v end) end
  end

  -- into the next shown layer below; the model looks the same afterwards
  function X.mergePaintLayer()
    local S = st8()
    local oi, l = current("Merge Down")
    if not l then return end
    local stack, low = X.layerStack(oi), nil
    for _, q in ipairs(stack) do
      if q == l then break end
      if X.layerShown(q) or q == X.objLayer(oi) then low = q end
    end
    if not low then say("There is no layer below to merge into"); return end
    for _, q in ipairs({ l, low }) do
      local closed = X.layerClosed(q)
      if closed then say("Layer \"" .. q.name .. "\" is " .. closed); return end
    end
    local name = l.name
    local frames = S.sprite.frames
    X.layerEdit("Merge Down", function()
      X.firmStack(oi)
      local W, H = S.sprite.width, S.sprite.height
      -- a lower layer that is see-through itself becomes a solid one
      local solid = low.opacity == 255
      for _, c in ipairs(low.cels) do if c.opacity < 255 then solid = false end end
      -- read all frames first: linked cels share one picture
      local out, ids, uses = {}, {}, {}
      for i, fr in ipairs(frames) do
        local a, b = low:cel(fr), l:cel(fr)
        if b or (a and not solid) then
          local img = Image(W, H, ColorMode.RGB)
          if a then img:drawImage(a.image, a.position, solid and 255 or mul8(low.opacity, a.opacity), BlendMode.NORMAL) end
          if b then img:drawImage(b.image, b.position, mul8(l.opacity, b.opacity), l.blendMode) end
          out[i] = img
        end
        ids[i] = a and a.image.id
        if ids[i] then
          local key = b and b.image.id or 0
          if uses[ids[i]] == nil then uses[ids[i]] = key elseif uses[ids[i]] ~= key then uses[ids[i]] = false end
        end
      end
      if not solid then low.opacity = 255 end
      for i, fr in ipairs(frames) do
        if out[i] then
          local a = low:cel(fr)
          if a and uses[ids[i]] == false then S.sprite:deleteCel(a) end   -- unlink
          X.setCelImage(low, fr, out[i])
          a = low:cel(fr)
          if a.opacity < 255 then a.opacity = 255 end
        end
      end
      S.sprite:deleteLayer(l)
    end)
    X.setPaintLayer(low)
    say("Merged \"" .. name .. "\" into \"" .. low.name .. "\"")
  end

  function X.layerItems()
    local S = st8()
    local items = {}
    if S.active and S.mesh and S.mesh.objects[S.active] then
      local own, cur = X.objLayer(S.active), X.activePaintLayer(S.active)
      local stack = X.layerStack(S.active)
      for i = #stack, 1, -1 do
        local l = stack[i]
        local extra = l ~= own and not X.layerShown(l) and " (hidden)" or l.opacity < 255 and " (" .. floor(l.opacity / 2.55 + 0.5) .. "%)" or ""
        items[#items+1] = { text = "Paint on: " .. (l == own and "Base" or l.name) .. extra, check = function() return l == cur end,
          tip = l == own and "The object's own layer, under the paint layers" or "Strokes go to this layer, as when you pick it in the timeline",
          action = function() X.setPaintLayer(l) end }
      end
      items[#items+1] = "-"
    end
    local _, l = nil, S.active and X.activePaintLayer(S.active)
    local paint = l and l ~= X.objLayer(S.active) and l or nil
    for _, it in ipairs({
      { text = "Add Paint Layer", key = "N", action = X.newPaintLayer },
      { text = (paint and not X.layerShown(paint)) and "Show Paint Layer" or "Hide Paint Layer",
        action = function() local _, q = current("Hide"); if q then X.toggleLayerEye(q) end end },
      { text = "Layer Opacity: " .. (paint and floor(paint.opacity / 2.55 + 0.5) or 100) .. "%", sub = "layeropacity" },
      { text = "Merge Down", action = X.mergePaintLayer },
      { text = "Rename Paint Layer", action = function() X.renamePaintLayer() end },
      { text = "Delete Paint Layer", action = X.deletePaintLayer } }) do items[#items+1] = it end
    return items
  end

  table.insert(X.MENUS.paint, 3, "Layer")
  X.menuAdd("layer", X.layerItems)
  X.menuAdd("layeropacity", function()
    local items = {}
    for _, p in ipairs({ 100, 75, 50, 25 }) do
      items[#items+1] = { text = "Opacity " .. p .. "%", tip = "How strongly this paint layer covers what lies below it.", action = function() X.setLayerOpacity(floor(p * 2.55 + 0.5)) end,
        check = function()
          local S = st8()
          local l = S.active and X.activePaintLayer(S.active)
          return l and floor(l.opacity / 2.55 + 0.5) == p
        end }
    end
    return items
  end)
  X.menuAdd("context", function()
    return st8().mode == "paint" and { { text = "Paint Layer", sub = "layer" } } or {}
  end, { after = "Tool" })
  for k, v in pairs({
    ["Add Paint Layer"] = "A clear sheet over the object: paint on it, hide it or throw it away, the paint below stays",
    ["Hide Paint Layer"] = "The same as the layer's eye in Aseprite's timeline",
    ["Show Paint Layer"] = "The same as the layer's eye in Aseprite's timeline",
    ["Layer Opacity"] = "How strongly this layer covers the ones below",
    ["Merge Down"] = "This layer and the next shown one below become one; the model looks the same",
    ["Delete Paint Layer"] = "Throws the active paint layer away; the paint below it stays",
    ["Paint Layer"] = "Choose, add, hide or merge the layers of this object",
  }) do X.MENU_TIPS[k] = v end
  for k, v in pairs({
    ["Add Paint Layer"] = "new layer overlay sheet", ["Merge Down"] = "flatten combine layers",
    ["Hide Paint Layer"] = "eye visibility toggle", ["Show Paint Layer"] = "eye visibility toggle",
    ["Paint on"] = "switch choose layer", ["Opacity"] = "transparent dim fade layer",
  }) do X.FIND_WORDS[k] = v end
  if X.HELP.paint then
    table.insert(X.HELP.paint, { "Layers in the timeline", "a new layer above an object's layer is a paint layer of it" })
  end

  X.onKey(function(k, shift, ctrl, alt)
    if k == "n" and not (shift or ctrl or alt) and st8().mode == "paint" then X.newPaintLayer(); return true end
    return false
  end)

  -----------------------------------------------------------------------------
  -- object list: in Paint mode the active object shows its layers
  -----------------------------------------------------------------------------
  -- rows of the list: { oi, level } or { oi, level, layer = l, base = bool }
  function X.outRows()
    local S = st8()
    local rows = {}
    for _, r in ipairs(M.objectTree(S.mesh)) do
      rows[#rows+1] = r
      if S.mode == "paint" and r[1] == S.active then
        local own, stack = X.objLayer(r[1]), X.layerStack(r[1])
        if #stack > 1 or (stack[1] and stack[1] ~= own) then
          for i = #stack, 1, -1 do rows[#rows+1] = { r[1], r[2], layer = stack[i], base = stack[i] == own } end
        end
      end
    end
    return rows
  end

  local addTip = { "Add Paint Layer", "N", "A clear sheet over the object: the paint below stays." }
  local eyeTip = { "Show or hide this layer", nil, "Same as its eye in Aseprite's timeline." }
  local rowTip = { "Paint on this layer", nil, "Strokes go to the highlighted layer. Double click renames, right click for more." }

  -- the "+" on the active object's row
  function X.outPlus(oi) local S = st8(); return S.mode == "paint" and oi == S.active end
  function X.drawOutPlus(gc, x, y, w, h, col)
    gc.color = col
    gc:fillRect(Rectangle(x + w - 11, y + h // 2 - 1, 7, 1))
    gc:fillRect(Rectangle(x + w - 8, y + h // 2 - 4, 1, 7))
    hit(x + w - 13, y, 13, h, X.newPaintLayer, { tip = addTip })
  end

  function X.drawLayerRow(gc, r, x, y, w, h)
    local S = st8()
    local l = r.layer
    local cur = X.activePaintLayer(r[1])
    local on = l == cur
    local m = S.mouse
    local hov = m and not S.menu and not S.find and not S.help and m.x >= x and m.x < x + w and m.y >= y and m.y < y + h
    E.part(gc, (on or hov) and "timeline_hover" or "timeline_normal", x, y, w, h, (on or hov) and T.tlHover or T.tlFace)
    local shown = r.base or X.layerShown(l)
    local col = shown and T.tlText or T.disabled
    if not r.base then
      if not E.themeImage(gc, shown and "timeline_open_eye_normal" or "timeline_closed_eye_normal", x + 2, y + (h - 12) // 2) then
        E.drawIcon(gc, shown and "eye" or "eyeoff", x + 3, y + 5, col)
      end
      hit(x, y, 16, h, function() X.toggleLayerEye(l) end, { tip = eyeTip })
    end
    local tx = x + 19 + min(r[2], 6) * 7
    if on then
      gc.color = T.tlActive
      gc:fillRect(Rectangle(tx, y + 2, 3, h - 4))
    end
    tx = tx + 7
    local right = ""
    if l.opacity < 255 then right = floor(l.opacity / 2.55 + 0.5) .. "%" end
    local rw = right ~= "" and E.textW(gc, right) + 5 or 0
    gc.color = T.disabled
    if rw > 0 then gc:fillText(right, x + w - rw, y + (h - E.textH(gc)) // 2) end
    gc.color = col
    gc:fillText(X.fit(gc, r.base and "Base" or l.name, x + w - rw - tx - 3), tx, y + (h - E.textH(gc)) // 2)
    hit(x + 16, y, w - 16, h, function() X.setPaintLayer(l) end, { tip = rowTip,
      dbl = function() if not r.base then X.renamePaintLayer(l) end end,
      ctx = function(mx, my)
        X.setPaintLayer(l)
        E.openMenu("layer", mx, my)
        S.menu.float = true
        return true
      end })
  end

  -- status bar: "Cube: Shading" while a paint layer takes the strokes
  function X.activeName(o)
    local S = st8()
    if S.mode ~= "paint" then return o.name end
    local l = X.activePaintLayer(S.active)
    if not l or l == X.objLayer(S.active) then return o.name end
    return o.name .. ": " .. l.name
  end
end
