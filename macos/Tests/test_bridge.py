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


def main():
    print(f"python: {PYTHON}")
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
