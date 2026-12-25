# Brushmesh guide

Paint right on a low-poly model inside Aseprite, press one key, and get sprites in 4 or 8 directions. You can also export the model itself.

Version 0.9.0. Needs **Aseprite 1.3.16 or newer** (Help > About shows yours).

## Install

1. Download `brushmesh-0.9.0.aseprite-extension`.
2. In Aseprite open **Edit > Preferences > Extensions > Add Extension** and pick the file. On a Mac a double-click on the file does the same; on Windows it may not, the Steam version does not register the file type.
3. Click **Install**. No restart is needed.
4. You now have **File > Brushmesh**.

To update, install the new file the same way. To remove it, select Brushmesh in the same Extensions list and click **Uninstall**. Your models stay in your `.aseprite` files.

## Your first sprite in 5 steps

1. **Pick a model.** File > Brushmesh > New 3D Model, then click the chest. The 3D view opens over Aseprite's canvas, already in Paint.
2. **Look around.** Drag with the right mouse button. The wheel zooms.
3. **Paint on it.** Pick a color in Aseprite's palette and draw on the model. It uses Aseprite's brush, color, layers and undo.
4. **Render.** Open **Render > Render Sprites**. 8 directions are already chosen; click the preview to look at each one. Then click **Render**.
5. **Use it.** Click **Show Them**. Each direction is a frame with its own tag: S, SW, W, NW, N, NE, E, SE. Save it, or use **File > Export > Export Sprite Sheet** for your game engine.

Not happy with a pixel? Go back to the model's tab, fix it there once, and render again. All directions change together.

### Useful in the Render window

- **Preset**: Isometric, Top-down RPG, Side view, Item. Sets the camera for you.
- **Pixels per unit**: how big the sprite gets. **Size** can also fit it into 16x16, 32x32 and so on.
- **Look tab**: light, number of colors, dithering, outline.
- **Output tab**: frames with tags, or one sheet with a row per direction. An animated model gives an animation for every direction.
- A slice called `origin` marks the point on the ground under the model.

## How it works

- One Aseprite sprite is one model. Its canvas is the texture, so you can paint on the model or on the flat picture. The **Split** button shows both.
- The model is saved inside the `.aseprite` file. Save as usual.
- Every object is a layer with the same name.
- **Object** moves whole parts, **Edit** changes the shape, **Paint** draws, **UV** moves the pieces on the texture.
- Animation uses Aseprite's frames: go to a frame, pose the parts, press **I**.

## Export the model

Open the menu button (three lines, top right) and choose **Export Model**.

| Format | Good for |
| --- | --- |
| **GLB** | Godot, Blender and most 3D tools. One file with the texture, parts and animation inside |
| glTF | The same as text |
| OBJ + MTL + PNG | Older tools |
| PLY + PNG | Older tools |
| STL | 3D printing. Shape only |

Aseprite asks for permission when a script writes a file. **Allow Write Access** is enough. You do not need to give full trust.

In Unity, GLB needs a glTF importer such as Unity's glTFast package. OBJ works without one.

## Keys

Click the 3D view first, so that it has the keyboard. In the panel, the key next to each command in the menus is the right one for your system.

### Different on Mac and on Windows / Linux

On a Mac, some keys belong to Aseprite's menu bar, so Brushmesh uses other ones there.

| | Mac | Windows / Linux |
| --- | --- | --- |
| Find any command | / | F3 or Ctrl+F |
| Help and all keys | ? | F1 |
| Render sprites | Ctrl+Shift+R | F12 (Ctrl+Shift+R works too) |
| Undo / redo | Cmd+Z / Cmd+Shift+Z | Ctrl+Z / Ctrl+Shift+Z |
| Copy / paste | Cmd+C / Cmd+V | Ctrl+C / Ctrl+V |
| Mirror | Shift+M | Shift+X |
| New frame | Ctrl+N | Alt+N |
| Delete keyframe | Shift+I | Alt+I |
| Reset move / rotation / size | Alt+Shift+G / R / S | Alt+G / R / S |
| Rename object | Ctrl+Shift+N | F2 |

### The same everywhere

"Ctrl" here is the Ctrl key on a Mac too, not Cmd.

| | |
| --- | --- |
| Right drag, or middle drag | turn the view |
| Shift + right drag | move the view |
| Wheel | zoom |
| Home | show the whole model |
| Num 1 / 3 / 7 | front / right / top. With Ctrl: back / left / bottom |
| ` (under Esc) | list of views, no numpad needed |
| Tab | Object / Edit |
| Ctrl+Tab | Object / Paint |
| **Object and Edit** | |
| Shift+A | add a shape |
| G, R, S | move, rotate, scale. Then X, Y or Z for one axis, or type a number |
| Shift+D | duplicate |
| X | delete |
| **Edit** | |
| 1, 2, 3 | corners, edges, faces |
| E, I | extrude, inset |
| Ctrl+R, Ctrl+B | loop cut, bevel |
| Alt+click | select a loop |
| **Paint** | |
| B, E, G, I | draw, erase, fill, pick a color |
| L, U, Shift+U | line, rectangle, ellipse |
| [ and ] | brush size |
| Alt+click | pick the color under the mouse |
| Shift+click | straight line from the last point |

## Known limitations

- **Tested on macOS** (Apple silicon) **and on Windows 11 in a virtual machine (ARM, where Windows translates the x64 Aseprite)**, with Aseprite 1.3.18.7. An ordinary Intel/AMD PC and Linux use the same code but have not been tried yet. Please tell me how it goes.
- Made for low-poly models. Above about 6000 faces it gets slow, and import warns you.
- It draws with the processor, not the graphics card. A very large window is slower.
- Imports OBJ only.
- No bones. Animation moves, turns and scales whole parts, like a paper doll.
- A rendered frame can be up to 1024 px. Imported textures bigger than 1024 px are scaled down.
- RGB color mode only. Indexed sprites are converted when you turn them into a model.
- The panel covers Aseprite's canvas. If it does not line up with your layout, drag its edges or use **Panel Position** in the menu.

## Something broke?

Please send your system, your Aseprite version, what you did and what you saw. A screenshot or the `.aseprite` file helps a lot.

## License

GPL-3.0-or-later. **What you make with Brushmesh is yours**, including anything made from the built-in ready models. Sell it, no credit needed.
