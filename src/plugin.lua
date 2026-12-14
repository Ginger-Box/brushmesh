-- Pixel 3D for Aseprite: entry point.
-- Only registers a few menu commands. Nothing runs until you open the panel,
-- and closing the panel removes every event listener it added.

local Panel

function init(plugin)
  local function load(name)
    return dofile(app.fs.joinPath(plugin.path, name))
  end
  local ok, err = pcall(function()
    local M = load("mesh.lua")
    local R = load("render.lua")
    Panel = load("panel.lua")
    Panel.init(M, R, plugin)
  end)
  if not ok then
    Panel = nil
    print("Pixel 3D failed to load: " .. tostring(err))
  end

  plugin:newMenuGroup {
    id = "pixel3d_group",
    title = "Pixel 3D",
    group = "file_new",
  }
  plugin:newCommand {
    id = "Pixel3DOpenPanel",
    title = "Show / Hide 3D Panel",
    group = "pixel3d_group",
    onclick = function()
      if not Panel then return end
      local ok2, e = pcall(Panel.toggle)
      if not ok2 then app.alert("Pixel 3D: " .. tostring(e)) end
    end,
  }
  plugin:newCommand {
    id = "Pixel3DImportOBJ",
    title = "Import OBJ...",
    group = "pixel3d_group",
    onclick = function()
      if not Panel then return end
      local ok2, e = pcall(Panel.importOBJ)
      if not ok2 then app.alert("Pixel 3D: " .. tostring(e)) end
    end,
  }
  plugin:newCommand {
    id = "Pixel3DNewModel",
    title = "New 3D Model...",
    group = "pixel3d_group",
    onclick = function()
      if not Panel then return end
      local ok2, e = pcall(Panel.newModelDialog)
      if not ok2 then app.alert("Pixel 3D: " .. tostring(e)) end
    end,
  }
end

function exit(plugin)
  if Panel then pcall(Panel.close) end
end
