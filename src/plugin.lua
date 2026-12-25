-- Brushmesh for Aseprite: entry point.
-- Only registers a few menu commands. Nothing runs until you open the panel,
-- and closing the panel removes every event listener it added.
--
-- Copyright (C) 2026 Ginger. Free software under the GNU GPL, version 3 or
-- later, without any warranty: see LICENSE. What you make with it is yours.
--
-- Updates: when the files in the extension folder change (their sizes;
-- build.txt is padded so every build differs), the code is reloaded the next time a Brushmesh command runs, or
-- within a few seconds while the panel is open. No reinstall or restart.

local Panel
local plugin_
local loadedBuild
local reopenTimer

-- build signature from file sizes: app.fs needs no file-access prompt
-- (io.open would make Aseprite ask for permission)
local function readBuild()
  local parts = {}
  for _, name in ipairs({ "plugin.lua", "mesh.lua", "render.lua", "panel.lua", "build.txt" }) do
    parts[#parts+1] = tostring(app.fs.fileSize(app.fs.joinPath(plugin_.path, name)) or 0)
  end
  return table.concat(parts, ",")
end

local checkUpdate

local function loadModules()
  local function load(name)
    return dofile(app.fs.joinPath(plugin_.path, name))
  end
  local ok, err = pcall(function()
    local M = load("mesh.lua")
    local R = load("render.lua")
    local P = load("panel.lua")
    P.init(M, R, plugin_, { checkUpdate = function() return checkUpdate() end })
    Panel = P
  end)
  loadedBuild = readBuild()
  if not ok then
    print("Brushmesh failed to load: " .. tostring(err))
  end
  return ok
end

-- reloads the code when the extension folder has a newer build;
-- an open panel is closed and opened again with the new code
checkUpdate = function()
  local b = readBuild()
  if not b or b == loadedBuild then return false end
  -- the old panel stays as it is when the new files do not load
  local old = Panel
  if not loadModules() then return false end
  if old and old.isOpen and old.isOpen() then
    pcall(old.close)
    pcall(Panel.open)
  end
  return true
end

local function run(fnName)
  return function()
    pcall(checkUpdate)
    if not Panel then return end
    local ok, e = pcall(Panel[fnName])
    if not ok then app.alert("Brushmesh: " .. tostring(e)) end
  end
end

-- The oldest Aseprite it runs on: 1.3.16 (API 38). Since then showing and
-- hiding a layer in a transaction is undone with it, and notes written into
-- the sprite outside of one add no undo steps. Before 1.3.15 (API 35) there is
-- no Sprite.undoHistory either: resizing a new shape could undo something else.
local MIN_API, MIN_VERSION = 38, "1.3.16"

-- nil, or the text for an Aseprite that is too old
local function tooOld()
  if (app.apiVersion or 0) >= MIN_API then return nil end
  return { "Brushmesh needs Aseprite " .. MIN_VERSION .. " or newer.", "This is Aseprite " .. tostring(app.version or "?") .. ".",
    "Update Aseprite and start it again. Nothing else is needed." }
end

function init(plugin)
  plugin_ = plugin
  local old = tooOld()
  if old then
    -- nothing is loaded; the menu says why, and once it says so by itself
    local function tell() app.alert { title = "Brushmesh", text = old } end
    plugin:newCommand { id = "BrushmeshOpenPanel", title = "Brushmesh: needs Aseprite " .. MIN_VERSION .. "...",
      group = "file_new", onclick = tell }
    if plugin.preferences.toldOld ~= tostring(app.version) then
      plugin.preferences.toldOld = tostring(app.version)
      if Timer then
        local t
        t = Timer { interval = 1.0, ontick = function() t:stop(); tell() end }
        reopenTimer = t
        t:start()
      else print(table.concat(old, "\n")) end
    end
    return
  end
  loadModules()

  -- the panel was open when Aseprite closed (or a developer "autoopen" file
  -- sits in the extension folder): open it again once a sprite is shown
  local devOpen = app.fs.isFile(app.fs.joinPath(plugin.path, "autoopen"))
  if (plugin.preferences.reopen or devOpen) and Timer then
    local tries = 0
    local t
    t = Timer { interval = 1.0, ontick = function()
      tries = tries + 1
      if (app.sprite and Panel and not Panel.isOpen()) or tries > 20 then
        t:stop()
        if app.sprite and Panel and not Panel.isOpen() then pcall(Panel.open) end
      end
    end }
    reopenTimer = t
    t:start()
  end

  plugin:newMenuGroup {
    id = "brushmesh_group",
    title = "Brushmesh",
    group = "file_new",
  }
  plugin:newCommand {
    id = "BrushmeshOpenPanel",
    title = "Show / Hide 3D Panel",
    group = "brushmesh_group",
    onclick = run("toggle"),
  }
  plugin:newCommand {
    id = "BrushmeshImportOBJ",
    title = "Import OBJ...",
    group = "brushmesh_group",
    onclick = run("importOBJ"),
  }
  plugin:newCommand {
    id = "BrushmeshNewModel",
    title = "New 3D Model...",
    group = "brushmesh_group",
    onclick = run("newModelDialog"),
  }
  plugin:newCommand {
    id = "BrushmeshFromSprite",
    title = "Make 3D from This Sprite...",
    group = "brushmesh_group",
    onclick = run("spriteDialog"),
    onenabled = function() return app.sprite ~= nil end,
  }
end

function exit(plugin)
  if reopenTimer then pcall(function() reopenTimer:stop() end) end
  -- remember whether the panel was open, to bring it back next time
  pcall(function() plugin.preferences.reopen = (Panel and Panel.isOpen and Panel.isOpen()) and true or false end)
  if Panel then pcall(Panel.close) end
end
