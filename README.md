# Brushmesh

Paint right on a low-poly 3D model inside [Aseprite](https://www.aseprite.org) and get sprites in 4 or 8 directions. Free and open source.

- **[Guide](docs/GUIDE.md)**: install, five steps to the first sprite, keys, known limitations
- Needs Aseprite 1.3.16 or newer
- Tested on macOS, and on Windows 11 in a virtual machine (ARM, where Windows translates the x64 Aseprite). **An ordinary Intel/AMD PC and Linux are not tested yet**

**The code was written with AI (Claude).** The plugin was designed, directed and tested by Ginger.

Inspired by [Aseprite Model Maker 3D](https://puszke.itch.io/asepritemodelmaker) by Puck. No code or assets from it were used. Not affiliated with Aseprite.

## Download and support

The ready extension is under **Releases** here and on itch.io: https://gingeribox.itch.io/brushmesh

It is free, and there is no payment on GitHub. If you want to support it, pay any amount on the [itch.io page](https://gingeribox.itch.io/brushmesh).

## Take the model further

Export Model (the three-line menu, top right) saves GLB for Blender and game engines, with the texture, parts and animation inside, and OBJ for Blockbench, without the animation. Also glTF, PLY and STL.

## Feedback

Found a bug or miss something? Open an [issue](https://github.com/Ginger-Box/brushmesh/issues) or write a comment on the [itch.io page](https://gingeribox.itch.io/brushmesh). For a bug, add your system, your Aseprite version and what you clicked.

## Build and test

```
tools/build.sh            # dist/brushmesh.aseprite-extension
tests/all.sh              # the whole suite, with Mac and with Windows/Linux keys
tests/run.sh gltf commands   # some tests
```

The tests run Aseprite without a window. Set `ASEPRITE` to its binary if it is not where `tests/run.sh` looks.

## License

[GPL-3.0-or-later](LICENSE). What you make with Brushmesh is yours, see [NOTICE.txt](NOTICE.txt).
