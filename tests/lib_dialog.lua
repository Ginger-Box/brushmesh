-- Test helper: a Dialog that keeps its widgets the way Aseprite does, runs
-- the callbacks and can be drawn to a picture.
-- local DLG = dofile(<tests>/lib_dialog.lua); DLG.install(UI)
-- DLG.next = function(d) ... d:press("ok") end   -- what the user does in the next one
local DLG = { shown = 0, log = {} }
local UI

local D = {}
local TYPES = { "label", "entry", "number", "slider", "check", "radio", "combobox", "color", "file", "canvas", "button", "separator", "tab", "endtabs", "shades" }
for _, t in ipairs(TYPES) do
  D[t] = function(self, o)
    local w = { type = t, o = o or {} }
    if o.id and self.byId[o.id] then error("two widgets with id " .. o.id) end
    if t == "combobox" then
      local has = false
      for _, x in ipairs(o.options) do if x == o.option then has = true end end
      if o.option and not has then error("option not in the list: " .. tostring(o.option)) end
    end
    if t == "slider" and (o.value ~= math.floor(o.value) or o.value < o.min or o.value > o.max) then error("slider value " .. tostring(o.value)) end
    self.list[#self.list+1] = w
    if o.id then self.byId[o.id] = w end
    w.newrow = self._newrow; self._newrow = nil
    return self
  end
end
function D.newrow(self) self._newrow = true; return self end
function D.modify(self, o)
  if not self.byId[o.id] and not o.title then error("no widget " .. tostring(o.id)) end
  local w = self.byId[o.id]
  for k, v in pairs(o) do w.o[k] = v end
  return self
end
function D.repaint(self) self.paints = (self.paints or 0) + 1 end
function D.close(self) if self.open then self.open = false; if self.opts.onclose then self.opts.onclose() end end end
local function value(w)
  local o = w.o
  if w.type == "number" then return tonumber(o.text) or 0 end
  if w.type == "entry" then return o.text end
  if w.type == "slider" then return o.value end
  if w.type == "check" or w.type == "radio" then return o.selected == true end
  if w.type == "combobox" then return o.option or o.options[1] end
  if w.type == "color" then return o.color end
  if w.type == "file" then return o.filename or "" end
  if w.type == "button" then return w.pressed == true end
end
function D.values(self) local t = {}; for id, w in pairs(self.byId) do t[id] = value(w) end return t end
-- what a person does
function D.set(self, id, v)
  local w = assert(self.byId[id], "no widget " .. id)
  local key = ({ number = "text", entry = "text", slider = "value", check = "selected", combobox = "option", color = "color", file = "filename" })[w.type]
  if w.type == "number" then v = tostring(v) end
  w.o[key] = v
  local cb = w.type == "check" and w.o.onclick or w.o.onchange
  if cb then cb({}) end
end
function D.press(self, id)
  local w = assert(self.byId[id], "no button " .. id)
  w.pressed = true
  if w.o.onclick then w.o.onclick({}) else self:close() end
end
function D.canvasEvent(self, id, name, ev)
  local f = self.byId[id].o[name]; if f then f(ev) end
end
function D.show(self, o)
  self.open = true
  DLG.shown = DLG.shown + 1; DLG.last = self
  DLG.log[#DLG.log+1] = self.opts.title
  if o and o.wait == false then return self end
  local f = DLG.next; DLG.next = nil
  if f then f(self) end
  if self.open then self:close() end
  return self
end
-- rows like Aseprite: a widget without a label joins the row of a neighbour
-- of the same type, unless newrow() came before it
function D.rows(self)
  local rows, last = {}, nil
  local tab
  for _, w in ipairs(self.list) do
    if w.type == "tab" then tab = w.o.id; rows[#rows+1] = { w, tabs = true }; last = nil
    elseif w.type == "endtabs" then tab = nil; last = nil
    else
      if not (last == w.type and not w.o.label and not w.newrow) or w.type == "separator" then rows[#rows+1] = { tab = tab } end
      table.insert(rows[#rows], w); last = w.type
    end
  end
  return rows
end
local H = { separator = 12, label = 11, check = 13, canvas = 0 }
local function need(w)
  local o = w.o
  if w.type == "label" or w.type == "separator" then return UI.width(o.text or "") + 4 end
  if w.type == "check" or w.type == "radio" then return UI.width(o.text or "") + 16 end
  if w.type == "button" then return UI.width(o.text or "") + 16 end
  if w.type == "canvas" then return o.width end
  if w.type == "combobox" then local m = 0; for _, x in ipairs(o.options) do m = math.max(m, UI.width(x)) end return m + 24 end
  if w.type == "slider" then return 80 end
  return 60
end
function D.size(self)
  local lw, bw, h = 0, 0, 12
  for _, r in ipairs(self:rows()) do
    local l, w, hh = 0, 0, 0
    for _, x in ipairs(r) do
      if x.o.label then l = UI.width(x.o.label) + 6 end
      if x.type ~= "tab" then w = w + need(x) + 2; hh = math.max(hh, x.type == "canvas" and x.o.height or H[x.type] or 18) end
    end
    lw, bw, h = math.max(lw, l), math.max(bw, w), h + hh + 2
  end
  return lw + bw + 12, h + 8, lw
end
-- a sketch of the whole dialog (canvases are painted for real)
function D.draw(self, file)
  local W, Ht, lw = self:size()
  local img = Image(W, Ht, ColorMode.RGB)
  local gc = UI.wrap(img.context)
  local function box(x, y, w, h, r, g, b) gc.color = Color { r = r, g = g, b = b }; gc:fillRect(Rectangle(x, y, w, h)) end
  local function text(s, x, y) gc.color = Color { r = 0, g = 0, b = 0 }; gc:fillText(s, x, y) end
  box(0, 0, W, Ht, 211, 203, 190); box(0, 0, W, 11, 125, 146, 158); text(self.opts.title or "", 4, 2)
  local y = 14
  for _, r in ipairs(self:rows()) do
    if r.tabs then text("[" .. r[1].o.text .. "]", 4, y); y = y + 12 else
      local x, hh = 4 + lw, 0
      local n, used = #r, 0
      for _, w in ipairs(r) do used = used + need(w) + 2; if w.o.label then text(w.o.label, 4, y + 3) end end
      local extra = math.max(0, (W - 8 - lw - used) // n)
      for _, w in ipairs(r) do
        local ww = need(w) + extra
        local h = w.type == "canvas" and w.o.height or H[w.type] or 18
        if w.type == "canvas" then
          local c = Image(ww, h, ColorMode.RGB); w.o.onpaint({ context = UI.wrap(c.context) })
          img:drawImage(c, Point(x, y))
        elseif w.type == "separator" then box(4, y + 5, W - 8, 1, 120, 110, 100); text(w.o.text or "", 10, y + 2)
        elseif w.type == "label" then text(w.o.text or "", x, y + 2)
        elseif w.type == "check" then box(x, y + 2, 9, 9, 255, 255, 255); if w.o.selected then box(x + 2, y + 4, 5, 5, 40, 40, 40) end text(w.o.text or "", x + 13, y + 3)
        else
          box(x, y, ww, h - 2, 255, 255, 255)
          if w.type == "color" then box(x + 1, y + 1, ww - 2, h - 4, w.o.color.red, w.o.color.green, w.o.color.blue)
          elseif w.type == "slider" then box(x, y, ww * (w.o.value - w.o.min) // (w.o.max - w.o.min), h - 2, 160, 190, 220); text(tostring(w.o.value), x + 4, y + 4)
          else text(tostring(w.type == "button" and w.o.text or value(w)), x + 4, y + 4) end
        end
        x = x + ww + 2; hh = math.max(hh, h)
      end
      y = y + hh + 2
    end
  end
  img:resize(W * 2, Ht * 2); img:saveAs(file)
  return W, Ht
end

function DLG.install(ui)
  UI = ui
  Dialog = function(o)
    if type(o) == "string" then o = { title = o } end
    local d = { opts = o or {}, list = {}, byId = {} }
    return setmetatable(d, { __index = function(t, k)
      if k == "data" then return D.values(t) end
      if k == "bounds" then return Rectangle(0, 0, 10, 10) end
      return D[k]
    end })
  end
  DLG.timers = {}
  Timer = function(o)
    local t = { interval = o.interval, ontick = o.ontick, isRunning = false }
    t.start = function(s) s.isRunning = true end; t.stop = function(s) s.isRunning = false end
    DLG.timers[#DLG.timers+1] = t
    return t
  end
end
-- lets every running timer tick n times
function DLG.tick(n) for _ = 1, n or 1 do for _, t in ipairs(DLG.timers) do if t.isRunning then t.ontick() end end end end
function DLG.running() local n = 0; for _, t in ipairs(DLG.timers) do if t.isRunning then n = n + 1 end end return n end
return DLG
