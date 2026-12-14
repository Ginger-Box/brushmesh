-- Pixel 3D for Aseprite: entry point.
-- Only registers a few menu commands. Nothing runs until you open the panel,
-- and closing the panel removes every event listener it added.
--
-- Updates: when the files in the extension folder change (build.txt gets a
-- new stamp), the code is reloaded the next time a Pixel 3D command runs, or
-- within a few seconds while the panel is open. No reinstall or restart.

local Panel
local plugin_
local loadedBuild

local function readBuild()
  local f = io.open(app.fs.joinPath(plugin_.path, "build.txt"), "rb")
  if not f then return nil end
  local s = f:read("a")
  f:close()
  return s and (s:gsub("%s+$", "")) or nil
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
    print("Pixel 3D failed to load: " .. tostring(err))
  end
  return ok
end

-- reloads the code when the extension folder has a newer build;
-- an open panel is closed and opened again with the new code
checkUpdate = function()
  local b = readBuild()
  if not b or b == loadedBuild then return false end
  local wasOpen = Panel and Panel.isOpen and Panel.isOpen()
  if wasOpen then pcall(Panel.close) end
  if loadModules() and wasOpen then pcall(Panel.open) end
  return true
end

local function run(fnName)
  return function()
    pcall(checkUpdate)
    if not Panel then return end
    local ok, e = pcall(Panel[fnName])
    if not ok then app.alert("Pixel 3D: " .. tostring(e)) end
  end
end

function init(plugin)
  plugin_ = plugin
  loadModules()

  plugin:newMenuGroup {
    id = "pixel3d_group",
    title = "Pixel 3D",
    group = "file_new",
  }
  plugin:newCommand {
    id = "Pixel3DOpenPanel",
    title = "Show / Hide 3D Panel",
    group = "pixel3d_group",
    onclick = run("toggle"),
  }
  plugin:newCommand {
    id = "Pixel3DImportOBJ",
    title = "Import OBJ...",
    group = "pixel3d_group",
    onclick = run("importOBJ"),
  }
  plugin:newCommand {
    id = "Pixel3DNewModel",
    title = "New 3D Model...",
    group = "pixel3d_group",
    onclick = run("newModelDialog"),
  }
end

function exit(plugin)
  if Panel then pcall(Panel.close) end
end
