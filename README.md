# BscPyLGTV

A native macOS app for controlling and calibrating LG webOS TVs, built on the
[bscpylgtv](https://github.com/chros73/bscpylgtv) Python library.

The app covers remote control, a trackpad that works like the Magic Remote pointer,
inputs, apps, picture and sound settings, network discovery, and LG's calibration API
(1D/3D LUTs, tone mapping, Dolby Vision config, internal test patterns).

<img src="docs/remote.png" width="640" alt="The Remote section with the D-pad, trackpad and playback buttons, connected to the simulated TV">

> **Warning:** wrong calibration data can damage a TV's configuration. Back up
> the current LUTs before uploading anything.

## Layout

| Path | Contents |
| --- | --- |
| `macos/Sources/` | SwiftUI app |
| `macos/Bridge/` | Python bridge between the app and the library |
| `macos/Tests/` | Bridge tests |
| `macos/Scripts/` | App build and icon scripts |

## Download

Get the latest zip from [Releases](https://github.com/alchemy-color/BscPyLGTV/releases),
unzip it and move `BscPyLGTV.app` to Applications. You also need Python 3, from
[python.org](https://www.python.org/downloads/) or Homebrew.

The app is not notarized by Apple, so macOS blocks it the first time. Try to open it once,
then go to **System Settings > Privacy & Security** and click **Open Anyway**.

## Requirements

- macOS 13 or later
- Swift 5.9 or later to build from source (Xcode or its command line tools)
- Python 3 with `venv` and `pip`

## Build and run

```bash
macos/Scripts/build_app.sh
```

```bash
open macos/dist/BscPyLGTV.app
```

If the configured Python lacks `bscpylgtv` or `numpy`, the app creates its own
environment in `~/Library/Application Support/BscPyLGTV/venv` and installs both
from PyPI. The first launch therefore needs a network connection.

## Try it without a TV

In **Devices**, click **Try simulated TV**. The app connects to a built-in demo of a 2022
OLED that responds to every section, including calibration. Nothing is sent to a real TV,
and its state resets each time you connect.

## Connect to a TV

1. Put the Mac and the TV on the same network.
2. In **Devices**, scan for the TV or enter its IP address.
3. Press **Connect** (⌘K) and accept the prompt on the TV, or enter its PIN.

The pairing key is stored in `~/.aiopylgtv.sqlite`. Treat that file as a secret.

## Tests

The bridge tests need no TV. Use a Python that has `bscpylgtv` installed:

```bash
python3 macos/Tests/test_bridge.py
```

## Documentation

- [bscpylgtv README](https://github.com/chros73/bscpylgtv#readme): library usage and examples
- [bscpylgtv docs](https://github.com/chros73/bscpylgtv/tree/master/docs): settings per TV
  generation, calibration guides
- [CLAUDE.md](CLAUDE.md): architecture and development notes

## Credits

This project is based on [bscpylgtv](https://github.com/chros73/bscpylgtv) by chros73, an
enhanced version of [aiopylgtv](https://github.com/bendavid/aiopylgtv) by Josh Bendavid.
The library does the TV communication and calibration work; this repository adds the macOS
app and the bridge.

## License

MIT; see [LICENSE](LICENSE). Licenses of the projects it builds on are in
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

This is an unofficial project, not affiliated with or endorsed by LG Electronics, Dolby
Laboratories or Blackmagic Design. Product names are trademarks of their owners.

## Support

If this is useful to you, you can support the work:

<a href="https://www.buymeacoffee.com/alchemycolor"><img src="https://img.buymeacoffee.com/button-api/?text=Buy%20me%20a%20coffee&emoji=&slug=alchemycolor&button_colour=FFDD00&font_colour=000000&font_family=Cookie&outline_colour=000000&coffee_colour=ffffff" alt="Buy me a coffee" height="40"></a>
