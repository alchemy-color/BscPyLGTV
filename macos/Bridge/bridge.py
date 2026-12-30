#!/usr/bin/env python3
"""JSON-lines bridge between the BscPyLGTV SwiftUI app and the bscpylgtv library.

Protocol (one JSON object per line, UTF-8, on stdin/stdout):

  request : {"id": 1, "method": "connect", "params": {...}}
  response: {"id": 1, "result": ...}  /  {"id": 1, "error": {"type": "...", "message": "..."}}
  event   : {"event": "state" | "log" | "boot" | "connected" | "disconnected" | "pin_required",
             "data": {...}}

Methods:
  hello         -> environment/version info (no TV required)
  connect       -> create a WebOsClient and connect (handles pairing/pin);
                   host "simulator" connects to a built-in simulated TV
  disconnect    -> close the current connection
  state         -> current state snapshot
  submit_pin    -> answer a pending PIN prompt (handled on the reader thread)
  invoke        -> call any WebOsClient method: {"func": "...", "args": [], "kwargs": {}}
  list_keys     -> saved client keys per host from the key store
  discover      -> scan the network for LG TVs (SSDP + subnet sweep), params: {timeout, subnetSweep}
  shutdown      -> graceful exit
"""

import asyncio
import builtins
import errno
import html
import json
import logging
import os
import queue
import re
import signal
import socket
import ssl
import subprocess
import sys
import threading
import time
import traceback
from concurrent.futures import ThreadPoolExecutor
from urllib.request import Request, urlopen

BRIDGE_VERSION = "1.0.4"
PIN_TIMEOUT_SECONDS = 600

logger = logging.getLogger("bscpylgtv.bridge")

try:
    import numpy as _np
except ImportError:
    _np = None


class BridgeError(Exception):
    def __init__(self, message, type_="BridgeError"):
        super().__init__(message)
        self.type = type_


class Context:
    def __init__(self):
        self.loop = None
        self.client = None
        self.client_lock = threading.Lock()
        self.pin_queue = queue.Queue()
        self.pin_pending = False
        self.stdout_lock = threading.Lock()
        self.connected = False
        self.shutting_down = False
        self.log_level = "INFO"
        self.watcher_task = None
        self.pending_cond = threading.Condition()
        self.pending_requests = 0
        self.blocked_funcs = set()
        self.picture_mode = None
        self.simulator = None
        self.power_off_task = None


CTX = Context()


# --------------------------------------------------------------------------
# output helpers
# --------------------------------------------------------------------------

def to_jsonable(value):
    if value is None or isinstance(value, (bool, int, float, str)):
        return value
    if isinstance(value, dict):
        return {str(k): to_jsonable(v) for k, v in value.items()}
    if isinstance(value, (list, tuple, set, frozenset)):
        return [to_jsonable(v) for v in value]
    if _np is not None:
        if isinstance(value, _np.ndarray):
            return value.tolist()
        if isinstance(value, _np.generic):
            return value.item()
    if isinstance(value, bytes):
        try:
            return value.decode("utf-8")
        except UnicodeDecodeError:
            return repr(value)
    return str(value)


def write_line(obj):
    try:
        line = json.dumps(obj, default=str, ensure_ascii=False)
    except (TypeError, ValueError):
        line = json.dumps({"event": "log", "data": {"level": "ERROR",
                            "message": "unserializable payload"}})
    with CTX.stdout_lock:
        try:
            sys.stdout.write(line + "\n")
            sys.stdout.flush()
        except (BrokenPipeError, ValueError, OSError):
            CTX.shutting_down = True


def emit(event, data=None):
    write_line({"event": event, "data": to_jsonable(data)})


def respond(req_id, result=None):
    write_line({"id": req_id, "result": to_jsonable(result)})


def respond_error(req_id, type_, message):
    write_line({"id": req_id, "error": {"type": str(type_), "message": str(message)}})


class BridgeLogHandler(logging.Handler):
    def emit(self, record):
        try:
            message = self.format(record)
        except Exception:
            message = record.getMessage()
        emit("log", {"level": record.levelname, "message": message, "logger": record.name})


def setup_logging(level="INFO"):
    CTX.log_level = level
    handler = BridgeLogHandler()
    handler.setFormatter(logging.Formatter("%(message)s"))
    bridge_logger = logging.getLogger("bscpylgtv")
    bridge_logger.handlers = [handler]
    bridge_logger.setLevel(getattr(logging, str(level).upper(), logging.INFO))
    bridge_logger.propagate = False


# --------------------------------------------------------------------------
# PIN prompting (the library uses the builtin input() for PIN pairing)
# --------------------------------------------------------------------------

_original_input = builtins.input


def _bridge_input(prompt=""):
    prompt_text = str(prompt)
    if "PIN" in prompt_text.upper():
        CTX.pin_pending = True
        emit("pin_required", {"prompt": prompt_text.strip()})
        try:
            pin = CTX.pin_queue.get(timeout=PIN_TIMEOUT_SECONDS)
        except queue.Empty:
            CTX.pin_pending = False
            raise BridgeError("Timed out waiting for the PIN", "PinTimeout")
        CTX.pin_pending = False
        if pin is None:
            raise BridgeError("Pairing cancelled", "PinCancelled")
        return str(pin)
    return _original_input(prompt)


builtins.input = _bridge_input


# --------------------------------------------------------------------------
# state snapshot
# --------------------------------------------------------------------------

SIMULATOR_HOST = "simulator"


def client_host(client):
    return SIMULATOR_HOST if CTX.simulator is not None else client.ip


def snapshot(client):
    if client is None:
        return {"connected": False, "registered": False, "host": None}
    try:
        return to_jsonable({
            "host": client_host(client),
            "simulated": CTX.simulator is not None,
            "registered": client.is_registered(),
            "connected": client.is_connected(),
            "power": client.power_state,
            "isOn": client.is_on,
            "isScreenOn": client.is_screen_on,
            "currentApp": client.current_appId,
            "muted": client.muted,
            "volume": client.volume,
            "soundOutput": client.sound_output,
            "currentChannel": client.current_channel,
            "channelInfo": client.channel_info,
            "channels": client.channels,
            "apps": client.apps,
            "inputs": client.inputs,
            "pictureSettings": client.picture_settings,
            "pictureMode": CTX.picture_mode,
            "systemInfo": client.system_info,
            "softwareInfo": client.software_info,
            "helloInfo": client.hello_info,
            "calibrationInfo": client.calibration_info,
        })
    except Exception as ex:  # pragma: no cover - defensive
        logger.warning("snapshot failed: %s", ex)
        return {"connected": bool(CTX.connected)}


async def on_state_change(client):
    emit("state", snapshot(client))


async def watch_connection(client):
    task = client.connect_task
    if task is None:
        return
    try:
        await task
    except asyncio.CancelledError:
        pass
    except Exception as ex:
        emit("log", {"level": "WARNING", "message": f"connection ended: {ex}"})
    finally:
        was_connected = CTX.connected
        CTX.connected = False
        if was_connected:
            emit("disconnected", {"reason": "closed"})
        emit("state", snapshot(None) if CTX.client is None else snapshot(CTX.client))


# --------------------------------------------------------------------------
# request handling
# --------------------------------------------------------------------------

def environment_info():
    import bscpylgtv
    from bscpylgtv._version import __version__ as lib_version

    return {
        "bridgeVersion": BRIDGE_VERSION,
        "libraryVersion": lib_version,
        "calibration": bool(getattr(bscpylgtv, "lut_tools", False)),
        "python": sys.version.split()[0],
        "pythonExecutable": sys.executable,
        "platform": sys.platform,
        "keyFilePath": default_key_file_path(),
    }


def default_key_file_path():
    override = os.environ.get("BSCPYLGTV_KEY_FILE")
    if override:
        return override
    return os.path.join(os.path.expanduser("~"), ".aiopylgtv.sqlite")


async def do_connect(params):
    from bscpylgtv import WebOsClient

    params = params or {}
    if CTX.connected or CTX.client is not None:
        await do_disconnect()

    states = params.get("states")
    if states is None:
        states = ["system_info", "software_info", "power", "current_app", "muted",
                  "volume", "apps", "inputs", "sound_output", "picture_settings"]

    kwargs = {
        "ip": params.get("host"),
        "ping_interval": params.get("pingInterval", None),
        "states": states,
        "without_ssl": bool(params.get("withoutSSL", False)),
        "get_hello_info": bool(params.get("getHelloInfo", False)),
        "pairing_type": params.get("pairingType") or None,
        "key_file_path": params.get("keyFilePath") or default_key_file_path(),
        "timeout_connect": int(params.get("timeoutConnect", 2)),
        "connect_retry_attempts": int(params.get("retryAttempts", 9)),
        "connect_retry_interval_ms": int(params.get("retryIntervalMs", 200)),
    }
    if params.get("manifestFilePath"):
        kwargs["manifest_file_path"] = params["manifestFilePath"]
    if params.get("clientKey"):
        kwargs["client_key"] = params["clientKey"]
    if params.get("calibrationInfo"):
        kwargs["calibration_info"] = params["calibrationInfo"]
    if params.get("volumeStepDelayMs") is not None:
        kwargs["volume_step_delay_ms"] = int(params["volumeStepDelayMs"])
    if params.get("logLevel"):
        setup_logging(params["logLevel"])

    if not kwargs["ip"]:
        raise BridgeError("Missing host", "InvalidParams")

    if kwargs["ip"].strip().lower() == SIMULATOR_HOST:
        client = await _create_simulated_client(kwargs)
    else:
        client = await WebOsClient.create(**kwargs)
    _avoid_power_off_deadlock(client)
    await client.register_state_update_callback(on_state_change)
    CTX.client = client

    try:
        await client.connect()
    except Exception as ex:
        CTX.client = None
        await _stop_simulator()
        message = _connect_error_message(ex, kwargs["ip"])
        if message:
            logger.warning("Connecting to %s failed: %r", kwargs["ip"], ex)
            raise BridgeError(message, "ConnectFailed") from ex
        raise

    CTX.connected = True
    CTX.picture_mode = None
    CTX.watcher_task = asyncio.create_task(watch_connection(client))
    emit("connected", {"host": client_host(client), "registered": client.is_registered()})
    await _refresh_picture_mode(client)
    emit("state", snapshot(client))
    return {"host": client_host(client), "registered": client.is_registered()}


def _connect_error_message(ex, host):
    """Explain a network failure (None if it is some other kind of error)."""
    if isinstance(ex, socket.gaierror):
        return f"No device named \"{host}\" was found. Check Host / IP in Devices."
    if isinstance(ex, ConnectionRefusedError):
        return (f"{host} refused the connection. Check that this is the TV's address and "
                "that LG Connect Apps is on in the TV's network settings.")
    if isinstance(ex, (asyncio.TimeoutError, TimeoutError)) or (
            isinstance(ex, OSError) and ex.errno in (
                errno.EHOSTUNREACH, errno.ENETUNREACH, errno.EHOSTDOWN, errno.ETIMEDOUT)):
        return (f"No answer from {host}. Check that the TV is on, that it is on the same "
                "network, and that BscPyLGTV is allowed in System Settings > Privacy & "
                "Security > Local Network.")
    return None


def _avoid_power_off_deadlock(client):
    """Let the connection close when the TV reports that it is off.

    The library disconnects from inside its own power-state callback. The
    disconnect then waits for that same callback to finish, so it never
    completes. Running it in a separate task breaks the cycle.
    """
    original = client.set_power_state

    async def set_power_state(payload):
        client._power_state = {"state": payload.get("state", "Unknown")}
        if client.is_on:
            await original(payload)
        else:
            CTX.power_off_task = asyncio.create_task(original(payload))

    client.set_power_state = set_power_state


async def _create_simulated_client(kwargs):
    """Start the simulated TV and return a regular client that points at it."""
    from bscpylgtv import WebOsClient

    # A __pycache__ inside the app bundle would break its code signature.
    sys.dont_write_bytecode = True
    import simulator

    CTX.simulator = simulator.SimulatedTV()
    await CTX.simulator.start()
    # An explicit client key keeps the simulator out of the user's key store.
    client = await WebOsClient.create(**{
        **kwargs, "ip": "127.0.0.1", "without_ssl": True, "client_key": simulator.CLIENT_KEY})
    client.port = CTX.simulator.port
    return client


async def _stop_simulator():
    tv, CTX.simulator = CTX.simulator, None
    if tv is not None:
        await tv.stop()


async def do_disconnect():
    client = CTX.client
    CTX.connected = False
    if client is not None:
        try:
            await client.disconnect()
        except Exception as ex:
            logger.debug("disconnect error: %s", ex)
        CTX.client = None
    await _stop_simulator()
    emit("disconnected", {"reason": "requested"})
    emit("state", snapshot(None))
    return {"ok": True}


async def require_client():
    client = CTX.client
    if client is None or not CTX.connected:
        raise BridgeError("Not connected to a TV", "NotConnected")
    return client


_POINTER_FUNCS = frozenset({"move", "click", "scroll"})


async def do_invoke(params):
    params = params or {}
    func_name = params.get("func")
    if not func_name or not isinstance(func_name, str) or func_name.startswith("_"):
        raise BridgeError(f"Invalid method: {func_name!r}", "InvalidParams")
    client = await require_client()
    args = params.get("args") or []
    kwargs = params.get("kwargs") or {}
    if not isinstance(args, list) or not isinstance(kwargs, dict):
        raise BridgeError("args must be a list and kwargs must be an object", "InvalidParams")
    if func_name in _POINTER_FUNCS:
        # Sent many times a second, so skip the log line and the state snapshot.
        await getattr(client, func_name)(*args, **kwargs)
        return None

    logger.debug("invoke %s(%s)", func_name, ", ".join(map(repr, args)))

    # Resilient wrappers: the TV rejects some keys ("Some keys are not
    # allowed for the request. ( key )") depending on firmware; the library
    # defaults (e.g. screenshot with no payload) can also fail.
    # Bridge-only functions (not on WebOsClient) are handled here too.
    if func_name == "dump_settings":
        result = await _dump_settings(client)
        if CTX.connected:
            emit("state", snapshot(client))
        return result
    if func_name == "get_system_settings":
        category = args[0] if args else kwargs.get("category", "option")
        keys = args[1] if len(args) > 1 else kwargs.get("keys", [])
        result = await _get_settings_tolerant(client, category, keys)
        if CTX.connected:
            emit("state", snapshot(client))
        return result
    if func_name == "get_picture_settings":
        keys = args[0] if args else kwargs.get(
            "keys", ["contrast", "backlight", "brightness", "color"])
        result = await _get_settings_tolerant(client, "picture", keys)
        if CTX.connected:
            emit("state", snapshot(client))
        return result
    if func_name == "set_settings":
        category = args[0] if args else kwargs.get("category")
        settings = args[1] if len(args) > 1 else kwargs.get("settings")
        current_app = args[2] if len(args) > 2 else kwargs.get("current_app")
        result = await _set_settings_safe(client, category, settings, current_app)
        if CTX.connected:
            await _refresh_picture_mode(client)
            emit("state", snapshot(client))
        return result
    if func_name == "take_screenshot":
        return await _take_screenshot_safe(client)

    func = getattr(client, func_name, None)
    if func is None or not callable(func):
        raise BridgeError(f"Unknown WebOsClient method: {func_name}", "UnknownMethod")

    if func_name in CTX.blocked_funcs:
        raise BridgeError(
            _TPC_GSR_MSG if func_name == "enable_tpc_or_gsr"
            else f"{func_name} is blocked by this TV's firmware",
            "TvBlocked")

    try:
        result = await func(*args, **kwargs)
    except Exception as ex:  # noqa: BLE001
        friendly = _friendly_tv_error(ex)
        if friendly:
            CTX.blocked_funcs.add(func_name)
            logger.warning("%s blocked by TV firmware: %s", func_name, friendly)
            raise BridgeError(friendly, "TvBlocked") from ex
        raise
    if CTX.connected:
        if func_name in _PICTURE_MODE_REFRESH_FUNCS:
            await _refresh_picture_mode(client)
        emit("state", snapshot(client))
    return result


# ----------------------------------------------------------------------
# resilient settings/screenshot wrappers
# ----------------------------------------------------------------------

_NOT_ALLOWED_RE = re.compile(
    r"keys are not allowed[^\(]*\(\s*([A-Za-z0-9_]+)\s*\)", re.IGNORECASE)

# webOS 4.x: "category, picture doesn't support the key(s): a,b,c"
_UNSUPPORTED_KEYS_RE = re.compile(
    r"doesn't support the key\(s\):\s*([A-Za-z0-9_,\s]+)", re.IGNORECASE)

_LUNA_BLOCKED_RE = re.compile(
    r"Not allowed to call method specified in the uri:\s*(?:luna://)?(\S+)")

_TPC_GSR_MSG = ("This TV's firmware blocks software control of TPC/GSR "
                "(luna URI not allowed). Toggle them in the TV's In-Start "
                "service menu instead.")


def _rejected_keys(ex):
    """Extract offending key name(s) from a TV -1000 settings error.

    Handles both formats:
      - webOS 5+:  "Some keys are not allowed for the request. ( key )"
      - webOS 4:   "category, picture doesn't support the key(s): a, b, c"
    Returns a list of key names (possibly empty).
    """
    text = str(ex)
    match = _UNSUPPORTED_KEYS_RE.search(text)
    if match:
        return [k.strip() for k in match.group(1).split(",") if k.strip()]
    match = _NOT_ALLOWED_RE.search(text)
    if match:
        return [match.group(1)]
    return []


def _error_message(ex):
    """Readable text for an exception raised while handling a request."""
    response = ex.args[0] if ex.args else None
    if isinstance(response, dict):
        # The library raises TV errors with the whole response as the argument.
        payload = response.get("payload")
        text = payload.get("errorText") if isinstance(payload, dict) else None
        text = text or response.get("error")
        if text:
            return f"The TV refused the command: {text}"
    if isinstance(ex, (LookupError, TypeError, AttributeError)):
        return f"{ex.__class__.__name__}: {ex}"
    return str(ex) or ex.__class__.__name__


def _friendly_tv_error(ex):
    """Map firmware-hardening TV errors to actionable messages (None if unmapped)."""
    match = _LUNA_BLOCKED_RE.search(str(ex))
    if not match:
        return None
    uri = match.group(1)
    if "oledepl" in uri:
        return _TPC_GSR_MSG
    if "pqcontroller" in uri:
        return ("Ez-Adjust white-balance writes are blocked by this TV's "
                "firmware; use the In-Start service menu instead.")
    if "eim" in uri:
        return ("HDMI device-info writes are blocked by this TV's firmware.")
    return f"The TV blocked this luna call (firmware allowlist): {uri}"


# --------------------------------------------------------------------------
# current picture mode (color mode) tracking
# --------------------------------------------------------------------------

_PICTURE_MODE_REFRESH_FUNCS = frozenset({
    "set_settings", "set_current_picture_mode", "set_system_picture_mode",
    "start_calibration", "end_calibration",
})


def _extract_picture_mode(res):
    """Pull pictureMode out of a currentSystemSettings response."""
    if not isinstance(res, dict):
        return None
    settings = res.get("settings", res)
    if isinstance(settings, dict):
        picture = settings.get("picture")
        if isinstance(picture, dict):
            mode = picture.get("pictureMode")
            if isinstance(mode, str) and mode:
                return mode
        mode = settings.get("pictureMode")
        if isinstance(mode, str) and mode:
            return mode
        # Some firmwares nest settings per category; search one level deep.
        for section in settings.values():
            if isinstance(section, dict):
                mode = section.get("pictureMode")
                if isinstance(mode, str) and mode:
                    return mode
    return None


async def _refresh_picture_mode(client):
    """Re-read the current picture mode; failures are non-fatal."""
    try:
        res = await client.get_current_system_settings()
        mode = _extract_picture_mode(res)
        if mode and mode != CTX.picture_mode:
            CTX.picture_mode = mode
            logger.debug("picture mode: %s", mode)
            if CTX.connected:
                emit("state", snapshot(client))
    except Exception as ex:  # noqa: BLE001
        logger.debug("picture mode refresh failed: %s", ex)


async def _get_settings_tolerant(client, category, keys):
    """get_system_settings with per-key removal on -1000 rejections.

    The GET whitelist on the TV is narrower than the settable one; if the
    TV refuses one or more keys (either "not allowed ( key )" or
    "doesn't support the key(s): a,b,c"), drop them, remember them, and
    retry with the rest.  If everything is rejected (older firmware such
    as webOS 4.x uses a different schema), fall back to
    get_current_system_settings, which returns the full live tree.
    """
    keys = [k for k in (keys or []) if isinstance(k, str)]
    rejected = []
    while keys:
        try:
            res = await client.get_system_settings(category, list(keys))
            settings = res.get("settings", res) if isinstance(res, dict) else res
            if rejected:
                logger.warning(
                    "TV rejected %s key(s) for category %r (not readable on this firmware): %s",
                    category, category, ", ".join(rejected))
            if isinstance(settings, dict):
                settings = dict(settings)
                settings["_rejectedKeys"] = rejected
            return settings
        except Exception as ex:  # noqa: BLE001 - TV errors are heterogeneous
            bad = [k for k in _rejected_keys(ex) if k in keys]
            if not bad:
                raise
            logger.info("TV does not allow reading %s in category %r; retrying without them",
                        ", ".join(repr(k) for k in bad), category)
            keys = [k for k in keys if k not in bad]
            rejected.extend(bad)
            if not keys:
                # All keys rejected — older firmware (e.g. webOS 4.x) may
                # use a different schema.  currentSystemSettings returns the
                # full live settings tree; extract whatever we can find.
                logger.warning(
                    "TV rejected every requested key for category %r; "
                    "falling back to get_current_system_settings", category)
                fallback = await _get_settings_via_current(client, category, rejected)
                if fallback is not None:
                    return fallback
                return {"_rejectedKeys": rejected}
    return {"_rejectedKeys": rejected}


async def _get_settings_via_current(client, category, rejected):
    """Fallback read path for firmware without currentSystemSettings (webOS 4.x).

    Tries, in order:
      1. currentSystemSettings (webOS 5+)
      2. getSystemSettings with empty keys (some firmwares return everything)
      3. getSystemSettings probing each rejected key individually
    Returns a dict of found values (plus _rejectedKeys) or None.
    """
    # 1. currentSystemSettings (webOS 5+)
    try:
        res = await client.get_current_system_settings()
        if isinstance(res, dict):
            settings = res.get("settings", res)
            if isinstance(settings, dict):
                out = _extract_category_keys(settings, category, rejected)
                if out:
                    out["_source"] = "currentSystemSettings"
                    out.setdefault("_rejectedKeys", list(rejected))
                    return out
    except Exception as ex:  # noqa: BLE001
        logger.debug("currentSystemSettings unavailable (webOS 4.x?): %s", ex)

    # 2. getSystemSettings with no keys — some firmwares return the whole category
    try:
        res = await client.get_system_settings(category, [])
        settings = res.get("settings", res) if isinstance(res, dict) else res
        if isinstance(settings, dict) and settings:
            out = _extract_category_keys(settings, category, rejected)
            if out:
                out["_source"] = "getSystemSettings(empty)"
                logger.info("getSystemSettings with empty keys returned %d keys",
                            len(settings))
                return out
    except Exception as ex:  # noqa: BLE001
        logger.debug("getSystemSettings with empty keys failed: %s", ex)

    # 3. Probe each rejected key individually — find which ones this
    #    firmware's GET whitelist actually allows.
    found = {}
    still_rejected = list(rejected)
    for key in list(rejected):
        try:
            res = await client.get_system_settings(category, [key])
            settings = res.get("settings", res) if isinstance(res, dict) else res
            if isinstance(settings, dict) and key in settings:
                found[key] = settings[key]
                still_rejected.remove(key)
        except Exception:  # noqa: BLE001
            pass
    if found:
        logger.info("individual key probe recovered: %s", ", ".join(found))
        found["_rejectedKeys"] = still_rejected
        found["_source"] = "getSystemSettings(probe)"
        return found

    logger.debug("all fallback read paths exhausted for category %r", category)
    return None


def _extract_category_keys(settings, category, wanted):
    """Pull matching keys from a settings tree (nested or flat)."""
    out = {}
    section = settings.get(category)
    if isinstance(section, dict):
        for k in wanted:
            if k in section:
                out[k] = section[k]
    for k in wanted:
        if k not in out and k in settings:
            out[k] = settings[k]
    if out:
        return out
    # None of the requested key names matched — return the whole section
    # so the UI can work with whatever keys exist.
    if isinstance(section, dict) and section:
        out = dict(section)
        out["_fullSection"] = True
        return out
    return {}


async def _dump_settings(client):
    """Diagnostic: try every known read path and return whatever works."""
    out = {}
    # 1. currentSystemSettings (webOS 5+)
    try:
        res = await client.get_current_system_settings()
        if isinstance(res, dict) and res:
            out["currentSystemSettings"] = to_jsonable(res)
    except Exception as ex:  # noqa: BLE001
        out["currentSystemSettings"] = {"error": str(ex)}
    # 2. getSystemSettings per category, empty keys then classic keys
    classic = ["backlight", "contrast", "brightness", "color", "sharpness",
               "pictureMode", "truMotionMode", "colorGamut", "hdrDynamicToneMapping",
               "mpegNoiseReduction", "dynamicContrast", "dynamicColor",
               "superResolution", "perfectClarity", "localDimming", "isfMode",
               "aspectRatio", "eyeComfortMode", "aiPicture"]
    for cat in ("picture", "sound", "option"):
        try:
            res = await client.get_system_settings(cat, [])
            settings = res.get("settings", res) if isinstance(res, dict) else res
            out[f"getSystemSettings({cat},empty)"] = to_jsonable(settings)
        except Exception as ex:  # noqa: BLE001
            out[f"getSystemSettings({cat},empty)"] = {"error": str(ex)}
        try:
            res = await client.get_system_settings(cat, list(classic))
            settings = res.get("settings", res) if isinstance(res, dict) else res
            out[f"getSystemSettings({cat},keys)"] = to_jsonable(settings)
        except Exception as ex:  # noqa: BLE001
            out[f"getSystemSettings({cat},keys)"] = {"error": str(ex)}
    # 3. Probe individual classic keys on picture category
    probe = {}
    for key in classic:
        try:
            res = await client.get_system_settings("picture", [key])
            settings = res.get("settings", res) if isinstance(res, dict) else res
            if isinstance(settings, dict) and key in settings:
                probe[key] = settings[key]
        except Exception:  # noqa: BLE001
            pass
    out["pictureKeyProbe"] = probe
    return out


async def _set_settings_safe(client, category, settings, current_app=None):
    """set_settings via luna, falling back to SSAP setSystemSettings (webOS 9+)."""
    try:
        return await client.set_settings(category, settings,
                                         current_app=current_app)
    except Exception as ex:  # noqa: BLE001
        if _LUNA_BLOCKED_RE.search(str(ex)):
            logger.warning(
                "luna setSystemSettings blocked by firmware; retrying via SSAP setSystemSettings")
            return await client.set_system_settings(category, settings,
                                                    current_app=current_app)
        bad = _rejected_keys(ex)
        if bad:
            logger.warning(
                "luna setSystemSettings rejected %s; retrying via SSAP setSystemSettings",
                ", ".join(repr(k) for k in bad))
            return await client.set_system_settings(category, settings,
                                                    current_app=current_app)
        raise


async def _take_screenshot_safe(client):
    """take_screenshot with an explicit size (library default sends no payload,
    which makes some firmwares request a too-large capture -> CAPTURE_ERROR_03)."""
    from bscpylgtv import endpoints as ep

    last_error = None
    for width, height in ((960, 540), (640, 360), (320, 180)):
        payload = {
            "method": "DISPLAY",
            "format": "JPG",
            "width": width,
            "height": height,
            "path": "/tmp/capture.jpg",
        }
        try:
            res = await client.request(ep.TAKE_SCREENSHOT, payload)
            logger.info("screenshot captured at %dx%d", width, height)
            return {
                "path": "/tmp/capture.jpg",
                "width": width,
                "height": height,
                "response": to_jsonable(res) if isinstance(res, dict) else res,
            }
        except Exception as ex:  # noqa: BLE001
            last_error = ex
            logger.info("screenshot %dx%d failed: %s", width, height, ex)
    raise last_error


async def do_list_keys():
    from bscpylgtv import WebOsClient

    key_file = os.environ.get("BSCPYLGTV_KEY_FILE") or default_key_file_path()
    client = await WebOsClient.create(None, key_file_path=key_file)
    storage = await client.get_storage()
    return to_jsonable(await storage.list_keys())


# --------------------------------------------------------------------------
# network discovery (SSDP + subnet sweep)
# --------------------------------------------------------------------------

SSDP_ADDR = "239.255.255.250"
SSDP_PORT = 1900
LG_SEARCH_TARGET = "urn:lge-com:service:webos-second-screen:1"
TV_PORTS = (3001, 3000)


def _ssdp_messages():
    common = (
        "M-SEARCH * HTTP/1.1\r\n"
        f"HOST: {SSDP_ADDR}:{SSDP_PORT}\r\n"
        'MAN: "ssdp:discover"\r\n'
        "MX: 2\r\n"
        "ST: {st}\r\n"
        "\r\n"
    )
    return [
        common.format(st=LG_SEARCH_TARGET),
        common.format(st="upnp:rootdevice"),
        common.format(st="urn:schemas-upnp-org:device:MediaRenderer:1"),
    ]


def _parse_ssdp_headers(data):
    text = data.decode("utf-8", "replace")
    headers = {}
    for line in re.split(r"\r?\n", text)[1:]:
        if ":" in line:
            key, value = line.split(":", 1)
            headers[key.strip().upper()] = value.strip()
    return headers


def _looks_like_lg(headers):
    blob = " ".join(headers.values()).lower()
    return any(marker in blob for marker in ("lge", "webos", "lg electronics", "ssap"))


def _friendly_name_from_location(location):
    if not location or not location.startswith("http://"):
        return None
    try:
        req = Request(location, headers={"User-Agent": "BscPyLGTV/1.0"})
        with urlopen(req, timeout=1.5) as resp:
            payload = resp.read(16384).decode("utf-8", "replace")
        match = re.search(r"<friendlyName>([^<]+)</friendlyName>", payload, re.IGNORECASE)
        if match:
            return html.unescape(match.group(1)).strip() or None
    except Exception:
        return None
    return None


def _ssdp_scan(found, seconds):
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        sock.bind(("", 0))
        sock.settimeout(0.4)
        messages = _ssdp_messages()
        deadline = time.time() + seconds
        next_send = 0.0
        while time.time() < deadline:
            now = time.time()
            if now >= next_send:
                for message in messages:
                    try:
                        sock.sendto(message.encode("utf-8"), (SSDP_ADDR, SSDP_PORT))
                    except OSError:
                        pass
                next_send = now + 1.0
            try:
                data, addr = sock.recvfrom(65535)
            except socket.timeout:
                continue
            except OSError:
                break
            headers = _parse_ssdp_headers(data)
            host = addr[0]
            if host in found:
                continue
            is_lg = headers.get("ST", "") == LG_SEARCH_TARGET or _looks_like_lg(headers)
            if not is_lg:
                continue
            found[host] = {
                "host": host,
                "name": None,
                "sources": {"ssdp"},
                "location": headers.get("LOCATION"),
            }
    except OSError as ex:
        logger.debug("ssdp scan failed: %s", ex)
    finally:
        sock.close()


def _local_ipv4():
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        sock.connect(("8.8.8.8", 80))
        return sock.getsockname()[0]
    except OSError:
        return None
    finally:
        sock.close()


def _verify_tv(host):
    """Return the open SSAP port for a host, or None if it does not look like a TV."""
    for port in TV_PORTS:
        sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        sock.settimeout(0.4)
        try:
            if sock.connect_ex((host, port)) != 0:
                continue
            if port == 3001:
                # webOS TVs serve a TLS SSAP endpoint on 3001
                try:
                    context = ssl.create_default_context()
                    context.check_hostname = False
                    context.verify_mode = ssl.CERT_NONE
                    with context.wrap_socket(sock, server_hostname=host):
                        pass
                except OSError:
                    return None
            return port
        finally:
            sock.close()
    return None


def _tcp_sweep(found, workers=128):
    base = _local_ipv4()
    if not base:
        return
    prefix = ".".join(base.split(".")[:3])
    hosts = [f"{prefix}.{i}" for i in range(1, 255) if f"{prefix}.{i}" != base]

    def probe(host):
        if host in found:
            return
        port = _verify_tv(host)
        if port:
            found[host] = {
                "host": host,
                "name": None,
                "sources": {"tcp"},
                "location": None,
                "openPort": port,
            }

    with ThreadPoolExecutor(max_workers=workers) as pool:
        list(pool.map(probe, hosts))


def _arp_table():
    """Read the OS ARP table once -> {ip: mac}."""
    try:
        out = subprocess.run(["arp", "-an"], capture_output=True,
                             text=True, timeout=2).stdout
    except (OSError, subprocess.SubprocessError):
        return {}
    table = {}
    for line in out.splitlines():
        ip_match = re.search(r"\((\d+\.\d+\.\d+\.\d+)\)", line)
        mac_match = re.search(
            r"\bat\s+([0-9a-fA-F]{1,2}(?::[0-9a-fA-F]{1,2}){5})\b", line)
        if ip_match and mac_match:
            table[ip_match.group(1)] = mac_match.group(1).lower()
    return table


def _discover_sync(seconds, sweep):
    found = {}
    _ssdp_scan(found, seconds)
    if sweep:
        _tcp_sweep(found)

    arp = _arp_table()
    results = []
    for item in sorted(found.values(), key=lambda entry: entry["host"]):
        name = _friendly_name_from_location(item.get("location"))
        sources = sorted(item["sources"])
        results.append({
            "host": item["host"],
            "name": name,
            "source": "+".join(sources),
            "location": item.get("location"),
            "openPort": item.get("openPort"),
            "mac": arp.get(item["host"]),
        })
    logger.debug("discovery found %d host(s)", len(results))
    return results


async def do_discover(params):
    params = params or {}
    seconds = float(params.get("timeout", 3.0))
    seconds = min(max(seconds, 0.5), 15.0)
    sweep = bool(params.get("subnetSweep", True))
    loop = asyncio.get_running_loop()
    return await loop.run_in_executor(None, _discover_sync, seconds, sweep)


# ----------------------------------------------------------------------
# LUT file conversion (offline, no TV required)
# ----------------------------------------------------------------------

def _count_3dlut_size(path):
    """Infer the LUT size (n for n^3 lines) from a TV backup .3dlut file."""
    lines = 0
    with open(path) as f:
        for line in f:
            if line.split("#", 1)[0].strip():
                lines += 1
    size = round(lines ** (1 / 3))
    if size < 2 or size ** 3 != lines:
        raise BridgeError(
            f"Not a valid 3D LUT file ({lines} data lines is not n^3)",
            "ConvertError")
    return size


def _read_cube_floats(path):
    """Minimal .cube reader -> (size, float array (n,n,n,3) in 0..1, R fastest)."""
    import numpy as np

    size = None
    domain_min = None
    domain_max = None
    data_lines = []
    with open(path) as f:
        for line in f:
            ic = line.find("#")
            if ic >= 0:
                line = line[:ic]
            parts = line.split()
            if not parts:
                continue
            key = parts[0]
            if key == "LUT_3D_SIZE":
                size = int(parts[1])
            elif key == "DOMAIN_MIN":
                domain_min = np.array([float(v) for v in parts[1:4]])
            elif key == "DOMAIN_MAX":
                domain_max = np.array([float(v) for v in parts[1:4]])
            elif key == "TITLE":
                continue
            elif key == "LUT_1D_SIZE":
                raise BridgeError("1D .cube files are not supported", "ConvertError")
            else:
                data_lines.append(parts)
    if not size or size < 2:
        raise BridgeError("Missing or invalid LUT_3D_SIZE header", "ConvertError")
    arr = np.array(data_lines, dtype=np.float64)
    if arr.shape != (size ** 3, 3):
        raise BridgeError(
            f"Expected {size**3} data rows of 3 values, got shape {arr.shape}",
            "ConvertError")
    if domain_min is None:
        domain_min = np.zeros(3)
    if domain_max is None:
        domain_max = np.ones(3)
    arr = (arr - domain_min) / (domain_max - domain_min)
    return size, np.clip(arr, 0.0, 1.0).reshape(size, size, size, 3)


def _convert_sync(src, dst, direction):
    import numpy as np
    from pathlib import Path

    from bscpylgtv.lut_tools import backup_lut_into_file, read_3dlut_file

    if direction == "3dlut_to_cube":
        size = _count_3dlut_size(src)
        lut = read_3dlut_file(src, size)
        with open(dst, "w") as f:
            f.write("# Converted from 3dlut by BscPyLGTV\n")
            f.write(f'TITLE "{Path(dst).stem}"\n')
            f.write(f"LUT_3D_SIZE {size}\n")
            f.write("DOMAIN_MIN 0.0 0.0 0.0\n")
            f.write("DOMAIN_MAX 1.0 1.0 1.0\n")
            np.savetxt(f, lut.reshape(-1, 3) / 4095.0, fmt="%.6f")
        return {"outputPath": dst, "size": size, "direction": direction}
    if direction == "cube_to_3dlut":
        size, lut = _read_cube_floats(src)
        quantized = np.clip(np.rint(lut * 4095.0), 0, 4095).astype(np.uint16)
        backup_lut_into_file(dst, quantized)
        return {"outputPath": dst, "size": size, "direction": direction}
    raise BridgeError(f"Unknown conversion direction: {direction}", "InvalidParams")


async def handle_convert_lut(params):
    src = params.get("inputPath")
    dst = params.get("outputPath")
    direction = params.get("direction")
    if not src or not dst or not direction:
        raise BridgeError("inputPath, outputPath and direction are required",
                          "InvalidParams")
    if not os.path.isfile(src):
        raise BridgeError(f"Input file not found: {src}", "FileNotFound")
    loop = asyncio.get_running_loop()
    result = await loop.run_in_executor(None, _convert_sync, src, dst, direction)
    logger.info("LUT converted: %s -> %s (%s, %sx%sx%s)", src, dst,
                direction, result["size"], result["size"], result["size"])
    return result


async def dispatch(method, params):
    if method == "hello":
        try:
            return environment_info()
        except ImportError as ex:
            raise BridgeError(f"bscpylgtv is not installed: {ex}", "ImportError")
    if method == "connect":
        return await do_connect(params)
    if method == "disconnect":
        return await do_disconnect()
    if method == "state":
        return snapshot(CTX.client)
    if method == "invoke":
        return await do_invoke(params)
    if method == "list_keys":
        return await do_list_keys()
    if method == "discover":
        return await do_discover(params)
    if method == "convert_lut":
        return await handle_convert_lut(params)
    if method == "shutdown":
        asyncio.get_running_loop().call_later(0.05, shutdown)
        return {"ok": True}
    raise BridgeError(f"Unknown method: {method}", "UnknownMethod")


async def handle_request(req):
    req_id = req.get("id")
    method = req.get("method")
    params = req.get("params")
    try:
        if req_id is None:
            raise BridgeError("Request is missing id", "InvalidRequest")
        if not isinstance(method, str):
            raise BridgeError("Request is missing method", "InvalidRequest")
        result = await dispatch(method, params)
        respond(req_id, result)
    except BridgeError as ex:
        respond_error(req_id, ex.type, str(ex))
    except ImportError as ex:
        respond_error(req_id, "ImportError", str(ex))
    except Exception as ex:
        logger.debug("%s", traceback.format_exc())
        respond_error(req_id, ex.__class__.__name__, _error_message(ex))
    finally:
        with CTX.pending_cond:
            CTX.pending_requests = max(0, CTX.pending_requests - 1)
            CTX.pending_cond.notify_all()


# --------------------------------------------------------------------------
# stdin reader thread / main loop
# --------------------------------------------------------------------------

def process_line(line):
    line = line.strip()
    if not line:
        return
    try:
        req = json.loads(line)
    except ValueError:
        respond_error(None, "ParseError", "Invalid JSON request")
        return
    if not isinstance(req, dict):
        respond_error(None, "ParseError", "Request must be a JSON object")
        return

    method = req.get("method")
    if method == "submit_pin":
        # The event loop may be blocked inside the library's input() call,
        # so PIN answers are handled directly on the reader thread.
        params = req.get("params") or {}
        pin = params.get("pin")
        if not CTX.pin_pending:
            respond_error(req.get("id"), "NoPinPending", "No PIN prompt is pending")
        else:
            if pin is None or str(pin) == "":
                CTX.pin_queue.put(None)  # cancel the pending prompt
            else:
                CTX.pin_queue.put(str(pin))
            respond(req.get("id"), {"ok": True})
        return

    if CTX.loop is not None and CTX.loop.is_running():
        with CTX.pending_cond:
            CTX.pending_requests += 1
        try:
            asyncio.run_coroutine_threadsafe(handle_request(req), CTX.loop)
            return
        except RuntimeError:
            with CTX.pending_cond:
                CTX.pending_requests = max(0, CTX.pending_requests - 1)
    respond_error(req.get("id"), "ShuttingDown", "Bridge is shutting down")


def reader_thread_main():
    try:
        for line in sys.stdin:
            if CTX.shutting_down:
                break
            process_line(line)
    except (KeyboardInterrupt, ValueError, OSError):
        pass
    finally:
        if not CTX.shutting_down:
            # stdin closed: let in-flight requests finish before exiting
            deadline = time.time() + 15
            with CTX.pending_cond:
                while CTX.pending_requests > 0 and time.time() < deadline:
                    CTX.pending_cond.wait(timeout=0.5)
            shutdown()


def shutdown(*_args):
    if CTX.shutting_down:
        return
    CTX.shutting_down = True
    CTX.pin_queue.put(None)

    def _close():
        client = CTX.client
        if client is not None:
            asyncio.ensure_future(do_disconnect())
        CTX.loop.call_later(0.3, CTX.loop.stop)

    if CTX.loop is not None and CTX.loop.is_running():
        try:
            CTX.loop.call_soon_threadsafe(_close)
        except RuntimeError:
            pass


def main(argv=None):
    argv = list(sys.argv[1:] if argv is None else argv)
    level = os.environ.get("BSCPYLGTV_LOG_LEVEL", "INFO")
    setup_logging(level)

    for arg in argv:
        if arg in ("-h", "--help"):
            print(__doc__)
            return 0
        if arg in ("-V", "--version"):
            print(BRIDGE_VERSION)
            return 0

    try:
        import bscpylgtv  # noqa: F401
    except ImportError as ex:
        write_line({"event": "boot", "data": {
            "ok": False, "error": f"bscpylgtv import failed: {ex}",
            "pythonExecutable": sys.executable,
        }})
        write_line({"event": "log", "data": {
            "level": "ERROR",
            "message": "Install the library with: pip install bscpylgtv[with_calibration]",
        }})
        return 3

    loop = asyncio.new_event_loop()
    CTX.loop = loop
    threading.Thread(target=loop.run_forever, name="bridge-loop", daemon=True).start()

    signal.signal(signal.SIGTERM, shutdown)
    signal.signal(signal.SIGINT, shutdown)

    try:
        info = environment_info()
    except Exception as ex:
        info = {"ok": False, "error": str(ex)}
    info["ok"] = True
    emit("boot", info)

    reader = threading.Thread(target=reader_thread_main, name="bridge-stdin", daemon=True)
    reader.start()

    try:
        while not CTX.shutting_down and reader.is_alive():
            reader.join(timeout=0.2)
    except KeyboardInterrupt:
        pass
    finally:
        shutdown()
        if CTX.loop is not None:
            for _ in range(20):
                if not CTX.loop.is_running():
                    break
                time.sleep(0.1)
            try:
                CTX.loop.close()
            except Exception:
                pass
    return 0


if __name__ == "__main__":
    sys.exit(main())
