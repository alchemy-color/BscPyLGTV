#!/usr/bin/env python3
"""Integration tests for macos/Bridge/bridge.py (no TV required).

Run with:  python3 Tests/test_bridge.py    (requires `pip install bscpylgtv`)
"""

import json
import os
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
BRIDGE = os.path.join(HERE, "..", "Bridge", "bridge.py")
PYTHON = os.environ.get("BSCPYLGTV_TEST_PYTHON", sys.executable)

FAILURES = []


def check(name, condition, detail=""):
    status = "ok" if condition else "FAIL"
    print(f"  [{status}] {name}" + (f" - {detail}" if detail and not condition else ""))
    if not condition:
        FAILURES.append(name)


class BridgeProc:
    def __init__(self):
        self.proc = subprocess.Popen(
            [PYTHON, BRIDGE],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            bufsize=1,
        )
        self.events = []
        self.boot = self.wait_event("boot", timeout=15)

    def send(self, obj):
        self.proc.stdin.write(json.dumps(obj) + "\n")
        self.proc.stdin.flush()

    def read_line(self, timeout=10):
        # stdout is a blocking pipe; rely on the bridge answering promptly.
        line = self.proc.stdout.readline()
        return line if line else None

    def wait_event(self, name, timeout=10):
        deadline = time.time() + timeout
        pending = []
        while time.time() < deadline:
            line = self.read_line()
            if line is None:
                break
            msg = json.loads(line)
            if "event" in msg and msg["event"] == name:
                return msg
            pending.append(msg)
        self.events.extend(pending)
        return None

    def request(self, method, params=None, req_id=1, timeout=10):
        self.send({"id": req_id, "method": method, "params": params})
        deadline = time.time() + timeout
        collected = []
        while time.time() < deadline:
            line = self.read_line()
            if line is None:
                break
            msg = json.loads(line)
            if msg.get("id") == req_id and ("result" in msg or "error" in msg):
                self.events.extend(collected)
                return msg
            collected.append(msg)
        self.events.extend(collected)
        return None

    def close(self):
        try:
            self.proc.stdin.close()
        except Exception:
            pass
        try:
            self.proc.wait(timeout=5)
        except Exception:
            self.proc.kill()


def simulator_tests():
    """Drive the built-in simulated TV through the real client library."""
    import tempfile

    bp = BridgeProc()
    ids = iter(range(100, 1000))

    def call(method, params=None):
        return bp.request(method, params, req_id=next(ids)) or {}

    def invoke(func, *args):
        return call("invoke", {"func": func, "args": list(args)})

    def state(key, expected):
        # State arrives through subscriptions, so allow it a moment.
        for _ in range(40):
            value = call("state").get("result", {}).get(key)
            if value == expected:
                return True
            time.sleep(0.05)
        print(f"    {key}: expected {expected!r}, got {value!r}")
        return False

    def picture(key):
        return invoke("get_picture_settings", [key]).get("result", {}).get(key)

    res = call("connect", {"host": "simulator"})
    check("simulator: connects", res.get("result", {}).get("host") == "simulator", str(res))
    snap = call("state").get("result", {})
    check("simulator: reports state",
          snap.get("simulated") is True and snap.get("isOn") is True
          and len(snap.get("apps") or {}) > 3 and len(snap.get("inputs") or {}) == 4
          and len(snap.get("channels") or []) > 1 and snap.get("pictureMode") == "expert1",
          str(snap))
    check("simulator: key is not stored",
          "127.0.0.1" not in (call("list_keys").get("result") or {}))

    invoke("set_volume", 30)
    check("simulator: volume", state("volume", 30))
    invoke("button", "VOLUMEUP")
    check("simulator: remote button", state("volume", 31))
    invoke("button", "MUTE")
    check("simulator: mute button", state("muted", True))
    call("disconnect")
    for host, text in (("127.0.0.1", "refused the connection"),
                       ("no-such-tv.invalid", "No device named"),
                       ("192.0.2.1", "No answer from")):  # reserved, never answers
        res = call("connect", {"host": host, "timeoutConnect": 1, "retryAttempts": 1})
        check(f"readable connect error: {text}",
              text in res.get("error", {}).get("message", ""), str(res))
    res = call("connect", {"host": "simulator"})
    check("simulator: connects after failures", "error" not in res, str(res))
    res = invoke("launch_app", "no.such.app")
    check("simulator: readable TV error",
          res.get("error", {}).get("message") == "The TV refused the command: No such app: no.such.app",
          str(res))
    res = invoke("launch_app_with_params", "com.palm.app.settings", {"target": "PictureMode"})
    check("simulator: opens picture settings", "error" not in res, str(res))
    for delta in ((100, -50), (-30, 10), (5000, 0)):
        invoke("move", *delta)
    res = [invoke("scroll", 0, -5), invoke("click"), invoke("click")]
    time.sleep(0.2)
    call("state")
    clicks = [event["data"]["message"] for event in bp.events
              if event.get("event") == "log" and "clicked" in event["data"]["message"]]
    check("simulator: trackpad", all("error" not in r for r in res)
          and clicks == ["Simulated TV: pointer clicked at 1919, 500"] * 2, str((res, clicks)))
    invoke("set_input", "HDMI_2")
    check("simulator: input", state("currentApp", "com.webos.app.hdmi2"))
    invoke("launch_app", "netflix")
    check("simulator: app", state("currentApp", "netflix"))
    invoke("set_channel", "sim_3")
    check("simulator: channel", state("currentApp", "com.webos.app.livetv")
          and state("currentChannel", {"returnValue": True, "channelId": "sim_3",
                                       "channelNumber": "3", "channelName": "Demo Sports"}))
    invoke("turn_screen_off")
    check("simulator: screen off", state("isScreenOn", False))
    invoke("turn_screen_on")
    check("simulator: screen on", state("isScreenOn", True))
    invoke("change_sound_output", "external_arc")
    check("simulator: sound output", state("soundOutput", "external_arc"))

    invoke("set_settings", "picture", {"contrast": 42})
    check("simulator: picture setting", picture("contrast") == 42)
    invoke("set_current_picture_mode", "vivid")
    check("simulator: picture mode",
          state("pictureMode", "vivid") and picture("contrast") == 100)
    res = invoke("get_picture_settings", ["contrast", "bogus"]).get("result", {})
    check("simulator: rejects unknown key",
          res.get("_rejectedKeys") == ["bogus"] and res.get("contrast") == 100, str(res))

    if bp.boot["data"].get("calibration"):
        check("simulator: upload needs a session", "error" in invoke("upload_1d_lut"))
        res = invoke("start_calibration", "expert1")
        check("simulator: start calibration", "error" not in res, str(res))
        invoke("set_contrast", 77)
        check("simulator: calibration level", picture("contrast") == 77)
        with tempfile.TemporaryDirectory() as folder:
            source = os.path.join(folder, "in.3dlut")
            backup = os.path.join(folder, "out.3dlut")
            check("simulator: 3D LUT backup", "error" not in invoke("get_3d_lut", source))
            with open(source) as f:
                lines = f.read().splitlines()
            first = next(i for i, line in enumerate(lines) if not line.startswith("#"))
            lines[first] = "7 8 9"
            with open(source, "w") as f:
                f.write("\n".join(lines) + "\n")
            res = invoke("upload_3d_lut_bt709_from_file", source)
            check("simulator: 3D LUT upload", "error" not in res, str(res))
            invoke("get_3d_lut", backup)
            with open(backup) as f:
                data = [line.split() for line in f if not line.startswith("#")]
            check("simulator: 3D LUT reads back", data[0] == ["7", "8", "9"], str(data[0]))
        for func, args in (
                ("set_bypass_modes_sdr", [True]), ("set_bypass_modes_hdr10", [True]),
                ("set_bypass_modes_dovi", []), ("reset_factory_data_sdr", []),
                ("reset_factory_data_hdr10", []), ("reset_factory_data_dovi", []),
                ("set_tonemap_params", ["hdr_cinema", 760]), ("get_1d_lut", []),
                ("get_3by3_gamut_data", []), ("set_itpg_patch_window", []),
                ("toggle_itpg", [True, 1]), ("get_calibration_info", []),
                ("set_sm_white_balance", ["warm", 192, 169, 111]),
                ("enable_tpc_or_gsr", ["tpc", False]), ("end_calibration", [])):
            res = invoke(func, *args)
            check(f"simulator: {func}", res and "error" not in res, str(res))

    invoke("power_off")
    check("simulator: power off disconnects", state("connected", False))
    res = call("connect", {"host": "simulator"})
    check("simulator: reconnects with fresh state",
          "error" not in res and state("volume", 12), str(res))
    check("simulator: disconnects", call("disconnect").get("result", {}).get("ok") is True)
    call("shutdown")
    check("simulator: bridge exits cleanly", bp.proc.wait(timeout=10) == 0)
    stderr = bp.proc.stderr.read().strip()
    check("simulator: no stderr output", not stderr, stderr)
    bp.close()


def main():
    print(f"python: {PYTHON}")
    simulator_tests()
    bp = BridgeProc()

    check("boot event received", bp.boot is not None)
    boot = (bp.boot or {}).get("data", {})
    check("boot ok", boot.get("ok") is True, str(boot))

    hello = bp.request("hello", req_id=2)
    check("hello responds", hello is not None)
    check("hello has library version", bool((hello or {}).get("result", {}).get("libraryVersion")),
          str(hello))

    unknown = bp.request("does_not_exist", req_id=3)
    check("unknown method -> error",
          unknown is not None and "error" in unknown and
          unknown["error"]["type"] == "UnknownMethod", str(unknown))

    state = bp.request("state", req_id=4)
    check("state works without connection",
          state is not None and state.get("result", {}).get("connected") is False, str(state))

    invoke = bp.request("invoke", {"func": "button", "args": ["INFO"]}, req_id=5)
    check("invoke without connection -> NotConnected",
          invoke is not None and invoke.get("error", {}).get("type") == "NotConnected",
          str(invoke))

    priv = bp.request("invoke", {"func": "_private"}, req_id=6)
    check("private method rejected",
          priv is not None and priv.get("error", {}).get("type") == "InvalidParams", str(priv))

    pin = bp.request("submit_pin", {"pin": "1234"}, req_id=7)
    check("submit_pin without prompt -> NoPinPending",
          pin is not None and pin.get("error", {}).get("type") == "NoPinPending", str(pin))

    # Fast-failing connect (connection refused on a closed local port).
    conn = bp.request("connect", {"host": "127.0.0.1", "withoutSSL": True,
                                  "timeoutConnect": 1, "retryAttempts": 1,
                                  "retryIntervalMs": 50}, req_id=8, timeout=30)
    check("connect failure returns error",
          conn is not None and "error" in conn, str(conn))
    check("connect failure leaves bridge alive",
          bp.request("hello", req_id=9) is not None)

    disconnect = bp.request("disconnect", req_id=10)
    check("disconnect without connection ok",
          disconnect is not None and disconnect.get("result", {}).get("ok") is True,
          str(disconnect))

    disc = bp.request("discover", {"timeout": 0.5, "subnetSweep": False},
                      req_id=12, timeout=20)
    check("discover returns a list",
          disc is not None and isinstance(disc.get("result"), list), str(disc))

    # Malformed input must not kill the bridge.
    bp.proc.stdin.write("this is not json\n")
    bp.proc.stdin.flush()
    parse_err = None
    deadline = time.time() + 5
    while time.time() < deadline:
        line = bp.read_line()
        if line is None:
            break
        msg = json.loads(line)
        if "error" in msg and msg.get("error", {}).get("type") == "ParseError":
            parse_err = msg
            break
    check("invalid JSON -> ParseError", parse_err is not None)

    shutdown = bp.request("shutdown", req_id=11)
    check("shutdown responds", shutdown is not None and shutdown.get("result", {}).get("ok") is True)
    try:
        code = bp.proc.wait(timeout=10)
        check("bridge exits cleanly", code == 0, f"exit={code}")
    except subprocess.TimeoutExpired:
        bp.proc.kill()
        check("bridge exits cleanly", False, "timeout")

    stderr = bp.proc.stderr.read()
    if stderr.strip():
        print("  stderr:\n" + stderr.strip())
    bp.close()

    # --- in-process tests for resilient wrappers -----------------------
    import asyncio
    import importlib.util

    spec = importlib.util.spec_from_file_location("bsc_bridge_under_test", BRIDGE)
    bridge = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(bridge)

    class NotAllowed(Exception):
        pass

    def not_allowed(key):
        return NotAllowed(
            "{'type': 'error', 'error': '500 Application error', 'payload': "
            "{'returnValue': False, 'errorCode': -1000, 'errorText': "
            f"'Some keys are not allowed for the request. ( {key} )'}}")

    class FakeGetClient:
        def __init__(self, bad_keys):
            self.bad_keys = bad_keys

        async def get_system_settings(self, category, keys):
            for key in keys:
                if key in self.bad_keys:
                    raise not_allowed(key)
            return {"settings": {k: 10 for k in keys}}

    result = asyncio.run(bridge._get_settings_tolerant(
        FakeGetClient({"sharpness", "pictureMode"}), "picture",
        ["backlight", "sharpness", "contrast", "pictureMode"]))
    check("tolerant get drops rejected keys",
          result.get("backlight") == 10 and result.get("contrast") == 10
          and "sharpness" not in result and "pictureMode" not in result
          and sorted(result.get("_rejectedKeys", [])) == ["pictureMode", "sharpness"],
          str(result))

    result = asyncio.run(bridge._get_settings_tolerant(
        FakeGetClient({"soundMode"}), "sound", ["soundMode"]))
    check("tolerant get all-keys-rejected -> empty + rejected list",
          result == {"_rejectedKeys": ["soundMode"]}, str(result))

    class FakeWebOS4Client:
        """Mimics webOS 4.0: get_system_settings rejects all
        classic picture keys, but get_current_system_settings works."""
        async def get_system_settings(self, category, keys):
            raise Exception(
                "500 Application error: category, picture doesn't support "
                "the key(s): " + ",".join(keys))
        async def get_current_system_settings(self):
            return {"settings": {"picture": {
                "backlight": 70, "contrast": 80, "brightness": 50}}}

    result = asyncio.run(bridge._get_settings_tolerant(
        FakeWebOS4Client(), "picture",
        ["backlight", "contrast", "brightness", "color", "sharpness"]))
    check("webOS4 fallback via currentSystemSettings",
          result.get("backlight") == 70 and result.get("contrast") == 80
          and result.get("brightness") == 50
          and result.get("_source") == "currentSystemSettings"
          and sorted(result.get("_rejectedKeys", []))
              == ["backlight", "brightness", "color", "contrast", "sharpness"],
          str(result))

    class FakeSetClient:
        def __init__(self):
            self.luna_calls = 0
            self.ssap_calls = 0

        async def set_settings(self, category, settings, current_app=None):
            self.luna_calls += 1
            for key in settings:
                if key in ("soundMode",):
                    raise not_allowed(key)
            return {"returnValue": True}

        async def set_system_settings(self, category, settings, current_app=None):
            self.ssap_calls += 1
            return {"returnValue": True}

    client = FakeSetClient()
    res = asyncio.run(bridge._set_settings_safe(client, "sound", {"soundMode": "movie"}))
    check("set falls back to SSAP when luna rejects key",
          client.luna_calls == 1 and client.ssap_calls == 1
          and res.get("returnValue") is True, str(vars(client)))

    class FakeCaptureClient:
        async def request(self, uri, payload=None):
            if payload and payload.get("width", 0) >= 960:
                raise NotAllowed(
                    "{'type': 'error', 'error': '500 Application error', 'payload': "
                    "{'errorCode': 'CAPTURE_ERROR_03', 'errorText': "
                    "'Specified size is out of range'}}")
            return {"returnValue": True, "path": "/tmp/capture.jpg"}

    res = asyncio.run(bridge._take_screenshot_safe(FakeCaptureClient()))
    check("screenshot retries with smaller size",
          res.get("width") == 640 and res.get("path") == "/tmp/capture.jpg", str(res))

    check("rejected-keys regex (webOS 5+ single)",
          bridge._rejected_keys(not_allowed("sharpness")) == ["sharpness"]
          and bridge._rejected_keys(Exception("unrelated")) == [])

    check("rejected-keys regex (webOS 4 multi)",
          bridge._rejected_keys(Exception(
              "500 Application error: category, picture doesn't support "
              "the key(s): backlight,contrast,brightness,color,sharpness"))
          == ["backlight", "contrast", "brightness", "color", "sharpness"])

    print()
    if FAILURES:
        print(f"{len(FAILURES)} test(s) failed: {', '.join(FAILURES)}")
        return 1
    print("all bridge tests passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
