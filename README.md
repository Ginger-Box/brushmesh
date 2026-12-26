# Brushmesh

Paint right on a low-poly 3D model inside [Aseprite](https://www.aseprite.org) and get sprites in 4 or 8 directions. Free and open source.

- **[Guide](docs/GUIDE.md)**: install, five steps to the first sprite, keys, known limitations
- Needs Aseprite 1.3.16 or newer
- Tested on macOS, and on Windows 11 in a virtual machine (ARM, where Windows translates the x64 Aseprite). **An ordinary Intel/AMD PC and Linux are not tested yet**

**The code was written with AI (Claude).** The plugin was designed, directed and tested by Ginger.

Inspired by [Aseprite Model Maker 3D](https://puszke.itch.io/asepritemodelmaker) by Puck. No code or assets from it were used. Not affiliated with Aseprite.

## Download and support

The ready extension is under **Releases** here and on itch.io: https://gingeribox.itch.io/brushmesh

It is free. If you want to say thanks, you can pay any amount on the itch.io page.

## Build and test

```
tools/build.sh            # dist/brushmesh.aseprite-extension
tests/all.sh              # the whole suite, with Mac and with Windows/Linux keys
tests/run.sh gltf commands   # some tests
```

The tests run Aseprite without a window. Set `ASEPRITE` to its binary if it is not where `tests/run.sh` looks.

## License

[GPL-3.0-or-later](LICENSE). What you make with Brushmesh is yours, see [NOTICE.txt](NOTICE.txt).
