# CLAUDE.md

SwiftUI macOS app (`macos/`) that controls and calibrates LG webOS TVs through a
Python bridge to the [bscpylgtv](https://github.com/chros73/bscpylgtv) library (v0.5.5).

Some local files are git-ignored and may be absent from a clone: `bscpylgtv-master/` (reference
copy of the library), `luts/` and `backup*` (personal calibration data).

## Commands

Run from the repository root.

```bash
# Build the app into macos/dist/BscPyLGTV.app (replaces the existing one)
macos/Scripts/build_app.sh            # or: build_app.sh debug

# Compile check only
swift build --package-path macos

# Bridge tests: no TV needed, but Python must have bscpylgtv and numpy
"$HOME/Library/Application Support/BscPyLGTV/venv/bin/python" macos/Tests/test_bridge.py

# Library tests, if bscpylgtv-master/ is present: need pytest, pytest-asyncio, pytest-mock, numpy, websockets, sqlitedict
cd bscpylgtv-master && PYTHONPATH="$PWD" python -m pytest tests
```

There are no Swift tests.

## Architecture

```
SwiftUI views -> AppState -> BridgeProcess -> bridge.py -> WebOsClient -> TV
                             (JSON lines over stdin/stdout)  (websocket)
```

- `macos/Sources/BscPyLGTv/Models/AppState.swift`: main-actor hub. Owns the bridge
  lifecycle, connection state, devices, settings (UserDefaults), logs and discovery.
- `macos/Sources/BscPyLGTv/Bridge/BridgeProcess.swift`: child process, request IDs,
  timeouts, line parsing.
- `macos/Sources/BscPyLGTv/Models/PythonProvisioner.swift`: creates the private venv.
- `macos/Sources/BscPyLGTv/Models/TVState.swift`: typed accessors over the raw state snapshot.
- `macos/Sources/BscPyLGTv/Views/`: one view per sidebar item. In-app help text is in
  `HelpContent.swift`; update it when a feature changes.
- `macos/Sources/BscPyLGTv/Views/TrackpadView.swift`: pointer input. `PointerSender` merges
  movement and keeps one request in flight; the bridge skips state snapshots for it.
- `macos/Bridge/bridge.py`: protocol is documented in its docstring. `invoke` calls any
  public `WebOsClient` method by name, so most new features need only Swift changes.
- `macos/Bridge/simulator.py`: simulated TV, used when the host is `simulator`. A loopback
  websocket server that the unmodified `WebOsClient` connects to. Extend `handle` when the
  app starts using a new endpoint.
- `bscpylgtv-master/bscpylgtv/webos_client.py`: the client. LUT parsing is in `lut_tools.py`.

## Gotchas

- **The app does not use `bscpylgtv-master/`.** It installs `bscpylgtv` from PyPI into
  its venv. Local library edits have no effect until installed there. Prefer working
  around library behavior in `bridge.py`.
- **`bridge.py` and `simulator.py` are copied into the app at build time.** Rebuild after editing them, or set
  `BSCPYLGTV_BRIDGE` to the source file.
- **stdout belongs to the protocol.** In `bridge.py`, use `logger` or `emit`, never `print`.
- **PIN pairing blocks the event loop** inside the library's `input()`. `submit_pin` is
  therefore handled on the stdin reader thread; keep it there.
- **The library deadlocks on power-off** when it disconnects from its own power callback.
  `_avoid_power_off_deadlock` in `bridge.py` works around it.
- **Firmware differs in what it allows.** `bridge.py` wraps settings reads, settings
  writes and screenshots with fallbacks. Use those paths and extend the tests with fakes.
- **3D LUT size depends on the TV chip**: 33 points on `O`/`G` models, 17 on `H`. The
  65-point files in `luts/` are rejected by the uploader and need resampling first.
- **LUT scaling differs**: the library reads `.cube` as value x 4096 (clipped to 4095);
  the bridge converter uses 4095.
- `bscpylgtv-master/build/` is a stale-prone copy of the package. Do not edit it.

## Safety

- Calibration uploads, factory resets, tone mapping, Dolby Vision config and service menu
  commands change a real TV. Never run them without the user's explicit request.
- Back up existing LUTs before an upload. Do not overwrite `backup*` files.
- Keep `LICENSE` and `THIRD_PARTY_NOTICES.md` current when dependencies change.
- `.aiopylgtv.sqlite` holds TV pairing keys. Never commit or print its contents.

## Environment variables

| Variable | Purpose |
| --- | --- |
| `BSCPYLGTV_PYTHON` | Python executable for the bridge |
| `BSCPYLGTV_BRIDGE` | Path to an alternative `bridge.py` |
| `BSCPYLGTV_KEY_FILE` | Pairing key database (the app sets this for the bridge) |
| `BSCPYLGTV_LOG_LEVEL` | Bridge log level (the app sets this from its settings) |
| `BSCPYLGTV_DEBUG` | Log raw bridge traffic and mirror logs to stderr |
| `BSCPYLGTV_TEST_PYTHON` | Python that `test_bridge.py` launches the bridge with |
