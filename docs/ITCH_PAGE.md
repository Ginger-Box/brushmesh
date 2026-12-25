# itch.io page: what to paste where

Everything in quotes or under a heading is ready to paste. Lines starting with **(you)** are for you, not for the page.

**Title:** Brushmesh: 3D to pixel sprites in Aseprite

**Short description:** Paint right on a 3D model in Aseprite and get sprites in 4 or 8 directions. Free.

**Kind of project:** Tool. **Pricing:** $0 or donate, or No payments. **Release status:** In development.

**Platforms:** tick **macOS** and **Windows**. Not Linux.

**Tags:** aseprite, pixel-art, 3d, low-poly, sprites, isometric, top-down, game-development, textures, psx

**AI generation disclosure:** Yes. Tick **Code**, and **Graphics** too: the eight ready models and their textures were made in code by the AI. Tick **Text** if you publish this text as it is.

**Uploads:** `brushmesh-0.9.0.aseprite-extension` (macOS, Windows) and `GUIDE.md`

---

## Page text

### Draw on the model. Get every direction.

Brushmesh is a free Aseprite extension. You paint right on a low-poly 3D model with your own Aseprite brush, colors and layers. Then one button turns it into sprites in 4 or 8 directions, ready for your game.

**[GIF 1: painting on the chest, then Render, then the 8 frames]**

> **Please read first: the code was written with AI (Claude).** I came up with the plugin, decided how it should work, and tested it. The built-in ready models were made in code by the AI too. If you avoid tools made this way, this one is not for you, and that's fine.

**How it goes**

1. Start from a ready model (character, animal, tree, house, sword, chest, car, potion), a plain shape, your own sprite, or an OBJ file.
2. Paint on it. The strokes land on the texture as real pixels.
3. Click Render Sprites. Pick 4 or 8 directions, the camera height and the size.
4. Every direction is a frame with its own tag. Export the sheet from Aseprite as you always do.

Need to change something? Fix it once on the model and render again. You don't redraw it eight times.

**[GIF 2: the walking character in 8 directions]**

**What's inside**

- Painting on the model: draw, fill, erase, lines, shapes, gradients, spray, mirror, layers
- Sprites: 4 or 8 directions, side view, turntable, isometric and top-down presets, dithering, outlines, limited colors
- Modeling with Blender-like keys: extrude, inset, loop cut, bevel, bridge, lathe, mirror
- Texture layout made for you, one texture pixel per unit, with a UV editor when you want control
- Animation of parts on Aseprite's own frames, rendered in every direction
- Export to GLB, glTF, OBJ, PLY and STL
- The model is saved inside your `.aseprite` file

**What you need**

- Aseprite 1.3.16 or newer (sold separately)
- **macOS:** tested, on Apple silicon with Aseprite 1.3.18.7
- **Windows:** tested on Windows 11 in a virtual machine on a Mac (ARM, where Windows translates the x64 Aseprite), not yet on an ordinary Intel/AMD PC. If something is off on yours, please tell me.
- **Linux: not tested.** The extension is the same file, so you can try it, but I can't promise it works.

**Known limits**

- Made for low-poly. It gets slow above about 6000 faces.
- No bones. You animate whole parts.
- Imports OBJ only.

**Install**

Download the file. In Aseprite open Edit > Preferences > Extensions, click Add Extension and pick it. Then open File > Brushmesh > New 3D Model. The guide has five steps to your first sprite and all the keys.

**License**

Free and open source, GPL-3.0-or-later. Everything you make with it is yours, also in paid games.

**Credits**

Inspired by [Aseprite Model Maker 3D](https://puszke.itch.io/asepritemodelmaker) by Puck. No code or assets from it were used. Brushmesh is not affiliated with Aseprite or Igara Studio.

**Tell me in the comments**

What did you make, and where did you get stuck? For a bug, add your system, your Aseprite version and what you clicked.

Made by Ginger. I also make 3D worlds and videos: **[link to your profile]**

---

**(you) Pictures to record, in this order.** The first one decides whether people stay.

1. Cover, 630x500: the painted model on the left, its 8 sprites on the right. Little text.
2. GIF 1, 6 to 10 seconds, no intro: brush touches the model in the first second, then Render, then all directions turning.
3. GIF 2: a character walking in 8 directions, best inside a small game scene.
4. Screenshot of the whole window with the chest.
5. Screenshot of the Render window.
6. One of your own models from the 3D scenes, so the page shows your style and not only my chest.
