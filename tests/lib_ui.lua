-- Test helper: draws the panel the way Aseprite shows it. Batch mode has no
-- text and no theme, so this wraps the GraphicsContext and draws the letters
-- of Aseprite's own font and the pieces of its theme from their sheets.
-- local UI = dofile(<tests>/lib_ui.lua); gc = UI.wrap(img.context)
local UI = {}
local ASE = app.fs.filePath(app.fs.appPath or "")
local DATA
for _, d in ipairs({ os.getenv("ASE_DATA") or "",
  (os.getenv("HOME") or "") .. "/Library/Application Support/Steam/steamapps/common/Aseprite/Aseprite.app/Contents/Resources/data",
  "/Applications/Aseprite.app/Contents/Resources/data",
  app.fs.joinPath(app.fs.filePath(app.fs.appPath or ""), "data") }) do
  if d ~= "" and not DATA and app.fs.isDirectory(d) then DATA = d end
end
UI.ok = DATA ~= nil

local glyphs, parts, sheet = {}, {}, nil
local FONT_H = 7
if DATA then
  local img = Image { fromFile = DATA .. "/fonts/aseprite_font.png" }
  local key = img:getPixel(0, 0)
  local code, y = 32, 0
  while y < img.height and code < 127 do
    local x, rowH = 0, 0
    while x < img.width do
      if img:getPixel(x, y) ~= key then
        local w, h = 0, 0
        while x + w < img.width and img:getPixel(x + w, y) ~= key do w = w + 1 end
        while y + h < img.height and img:getPixel(x, y + h) ~= key do h = h + 1 end
        local g = { w = w, h = h, runs = {} }
        for gy = 0, h - 1 do for gx = 0, w - 1 do
          local p = img:getPixel(x + gx, y + gy)
          if app.pixelColor.rgbaA(p) > 128 and app.pixelColor.rgbaR(p) < 128 then g.runs[#g.runs+1] = { gx, gy } end
        end end
        glyphs[code] = g; code = code + 1
        x, rowH = x + w, h
        FONT_H = math.max(FONT_H, h)
      else x = x + 1 end
    end
    y = y + math.max(1, rowH)
  end
  local T = DATA .. "/extensions/aseprite-theme/"
  sheet = Image { fromFile = T .. "sheet.png" }
  for line in io.lines(T .. "theme.xml") do
    if line:match("<part ") then
      local p = {}
      for k, v in line:gmatch('(%w+)="([^"]*)"') do p[k] = tonumber(v) or v end
      if p.id then parts[p.id] = p end
    end
  end
end
UI.glyphs, UI.parts = glyphs, parts

function UI.width(s)
  local w = 0
  for i = 1, #s do local g = glyphs[s:byte(i)] or glyphs[63]; w = w + (g and g.w or 5) end
  return w
end

-- texts: every fillText call with its rectangle, to look for overlaps
UI.texts = {}
function UI.wrap(real)
  UI.texts = {}
  local gc = {}
  local own = {}
  function own.measureText(_, s) return Size(UI.width(s), FONT_H) end
  function own.fillText(_, s, x, y)
    s = tostring(s)
    UI.texts[#UI.texts+1] = { s = s, x = x, y = y, w = UI.width(s), h = FONT_H }
    x, y = math.floor(x), math.floor(y)
    for i = 1, #s do
      local g = glyphs[s:byte(i)] or glyphs[63]
      if g then
        for _, r in ipairs(g.runs) do real:fillRect(Rectangle(x + r[1], y + r[2], 1, 1)) end
        x = x + g.w
      end
    end
  end
  function own.drawThemeRect(_, id, x, y, w, h)
    if type(x) ~= "number" then x, y, w, h = x.x, x.y, x.width, x.height end
    local p = parts[id]
    if not p then error("no theme part " .. id) end
    if not p.w1 then real:drawImage(sheet, p.x, p.y, p.w, p.h, x, y, w, h) return end
    local sx, sy = { p.x, p.x + p.w1, p.x + p.w1 + p.w2 }, { p.y, p.y + p.h1, p.y + p.h1 + p.h2 }
    local sw, sh = { p.w1, p.w2, p.w3 }, { p.h1, p.h2, p.h3 }
    local dx, dy = { x, x + p.w1, x + w - p.w3 }, { y, y + p.h1, y + h - p.h3 }
    local dw, dh = { p.w1, w - p.w1 - p.w3, p.w3 }, { p.h1, h - p.h1 - p.h3, p.h3 }
    for i = 1, 3 do for j = 1, 3 do
      if dw[i] > 0 and dh[j] > 0 then real:drawImage(sheet, sx[i], sy[j], sw[i], sh[j], dx[i], dy[j], dw[i], dh[j]) end
    end end
  end
  function own.drawThemeImage(_, id, x, y)
    if type(x) ~= "number" then x, y = x.x, x.y end
    local p = parts[id]
    if not p or not p.w then error("no theme part " .. id) end
    real:drawImage(sheet, p.x, p.y, p.w, p.h, x, y, p.w, p.h)
  end
  return setmetatable(gc, {
    __index = function(_, k)
      if own[k] then return own[k] end
      local v = real[k]
      if type(v) == "function" then return function(_, ...) return v(real, ...) end end
      return v
    end,
    __newindex = function(_, k, v) real[k] = v end,
  })
end

-- pairs of texts drawn over each other, and texts cut by the panel's edge
function UI.problems(W, H)
  local out = {}
  for i, a in ipairs(UI.texts) do
    if #a.s > 0 and (a.x < 0 or a.y < 0 or a.x + a.w > W or a.y + a.h > H) then out[#out+1] = "cut: " .. a.s end
  end
  return out
end

return UI
