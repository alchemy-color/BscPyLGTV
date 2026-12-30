"""Simulated LG webOS TV for trying the app without hardware.

A small websocket server, bound to 127.0.0.1 on a random port, that speaks enough
of the TV protocol for the unmodified WebOsClient to connect to it. State is kept
in memory only: nothing is written to disk and no real TV is contacted.
"""

import base64
import json
import logging

import websockets
from bscpylgtv import cal_commands as cal
from bscpylgtv import endpoints as ep

HOST = "simulator"
CLIENT_KEY = "simulated"
MODEL_NAME = "HE_DTV_W22O_SIMULATED"  # 2022 OLED: 33-point 3D LUT, 2019-style DoVi config
LUNA_PREFIX = "luna://"
HOME = "com.webos.app.home"
LIVE_TV = "com.webos.app.livetv"

APPS = {
    "netflix": "Netflix",
    "amazon": "Prime Video",
    "youtube.leanback.v4": "YouTube",
    "com.disney.disneyplus-prod": "Disney+",
    "spotify-beehive": "Spotify",
    "com.webos.app.browser": "Web Browser",
    "com.webos.app.screensaver": "Screen Saver",
    LIVE_TV: "Live TV",
}
CHANNELS = [
    {"channelId": f"sim_{number}", "channelNumber": str(number), "channelName": name}
    for number, name in ((1, "Demo One"), (2, "Demo News"), (3, "Demo Sports"), (4, "Demo Movies"))
]
BUTTON_APPS = {"HOME": HOME, "NETFLIX": "netflix", "AMAZON": "amazon", "TV": LIVE_TV}

PICTURE_DEFAULTS = {
    "backlight": 50, "contrast": 85, "brightness": 50, "color": 50, "sharpness": 10,
    "hdrDynamicToneMapping": "on", "truMotionMode": "off", "colorGamut": "auto",
    "mpegNoiseReduction": "off", "dynamicContrast": "off", "dynamicColor": "off",
    "superResolution": "off", "perfectClarity": "off", "localDimming": "medium",
    "isfMode": "off", "aspectRatio": "16x9", "eyeComfortMode": "off", "aiPicture": "off",
}
# Differences from the defaults, so that switching modes is visible in the app.
PICTURE_MODES = {
    "vivid": {"backlight": 100, "contrast": 100, "color": 70, "sharpness": 25,
              "truMotionMode": "smooth", "colorGamut": "wide"},
    "game": {"backlight": 80, "contrast": 90},
    "eco": {"backlight": 30},
}

UI_DATA_KEYS = {
    cal.BACKLIGHT_UI_DATA: "backlight",
    cal.CONTRAST_UI_DATA: "contrast",
    cal.BRIGHTNESS_UI_DATA: "brightness",
    cal.COLOR_UI_DATA: "color",
}
# Upload command -> command that reads the same data back.
CALIBRATION_GETTERS = {
    cal.UPLOAD_1D_LUT: cal.GET_1D_LUT,
    cal.UPLOAD_3D_LUT_BT709: cal.GET_3D_LUT,
    cal.UPLOAD_3D_LUT_BT2020: cal.GET_3D_LUT,
    cal.BT709_3BY3_GAMUT_DATA: cal.GET_3BY3_GAMUT_DATA,
    cal.BT2020_3BY3_GAMUT_DATA: cal.GET_3BY3_GAMUT_DATA,
    cal.HDR_3BY3_GAMUT_DATA: cal.GET_HDR_3BY3_GAMUT_DATA,
    cal.ENABLE_GAMMA_2_2_TRANSFORM: cal.GET_GAMMA_2_2_TRANSFORM,
    cal.ENABLE_GAMMA_0_45_TRANSFORM: cal.GET_GAMMA_0_45_TRANSFORM,
}
# The internal test patterns work outside a calibration session.
PATTERN_COMMANDS = {cal.PATTERN_WINDOW, cal.PATTERN_GRADATION, cal.PATTERN_CONTROL}

logger = logging.getLogger("bscpylgtv.simulator")


class TVError(Exception):
    """Reported to the client as a TV error response."""


def _default_calibration_data(command):
    import numpy as np
    from bscpylgtv.constants import CALIBRATION_TYPE_MAP
    from bscpylgtv.lut_tools import unity_lut_1d, unity_lut_3d

    if command == cal.GET_1D_LUT:
        data = unity_lut_1d()
    elif command == cal.GET_3D_LUT:
        data = unity_lut_3d(33)
    elif command in (cal.GET_3BY3_GAMUT_DATA, cal.GET_HDR_3BY3_GAMUT_DATA):
        data = np.eye(3, dtype=np.float32)
    else:
        data = np.zeros(1, dtype=np.uint16)
    return {
        "data": base64.b64encode(data.tobytes()).decode(),
        "dataCount": data.size,
        "dataType": CALIBRATION_TYPE_MAP[data.dtype.name],
    }


class SimulatedTV:
    def __init__(self):
        self.server = None
        self.port = None
        self.power = "Active"
        self.app = "com.webos.app.hdmi1"
        self.volume = 12
        self.muted = False
        self.channel = 0
        self.picture_mode = "expert1"
        self.pictures = {}
        self.settings = {
            "sound": {"soundMode": "standard", "soundOutput": "tv_speaker"},
            "option": {"audioGuidance": "off"},
            "other": {},
        }
        self.inputs = [
            {"id": f"HDMI_{n}", "appId": f"com.webos.app.hdmi{n}", "label": f"HDMI {n}",
             "icon": f"HDMI_{n}.png", "connected": n < 3}
            for n in range(1, 5)
        ]
        self.pointer = (960, 540)  # center of a 1920x1080 screen
        self.calibration_mode = None
        self.calibration = {}
        self.alerts = {}
        self.alert_count = 0

    # ------------------------------------------------------------------
    # server
    # ------------------------------------------------------------------

    async def start(self):
        self.server = await websockets.serve(self._serve, "127.0.0.1", 0, max_size=None)
        self.port = self.server.sockets[0].getsockname()[1]

    async def stop(self):
        if self.server is not None:
            self.server.close()
            await self.server.wait_closed()
            self.server = None

    async def _serve(self, ws, path=None):
        # websockets passes the path separately before version 11 and on the
        # request object from version 14.
        path = path or getattr(ws, "path", None) or ws.request.path
        try:
            if path == "/input":
                async for message in ws:
                    self._input(message)
                    await self._flush()
            else:
                await self._serve_api(ws)
        except websockets.exceptions.ConnectionClosed:
            pass

    async def _serve_api(self, ws):
        self.ws = ws
        self.subscriptions = {}
        async for raw in ws:
            message = json.loads(raw)
            uid = message.get("id")
            if message["type"] == "register":
                await ws.send(json.dumps({"id": uid, "type": "registered",
                                          "payload": {"client-key": CLIENT_KEY}}))
                continue
            uri = message["uri"].replace("ssap://", "", 1)
            payload = message.get("payload") or {}
            reply = self._reply(uid, uri, payload)
            await ws.send(json.dumps(reply))
            if message["type"] == "subscribe" and reply["type"] == "response":
                self.subscriptions[uid] = [uri, payload, reply]
            await self._flush()

    def _reply(self, uid, uri, payload):
        try:
            result = {"returnValue": True, **(self.handle(uri, payload) or {})}
            return {"id": uid, "type": "response", "payload": result}
        except TVError as ex:
            return {"id": uid, "type": "error", "error": "500 Application error",
                    "payload": {"returnValue": False, "errorCode": -1000, "errorText": str(ex)}}

    async def _flush(self):
        """Send subscribers the values that changed since their last update."""
        for uid, entry in list(self.subscriptions.items()):
            reply = self._reply(uid, entry[0], entry[1])
            if reply["type"] == "response" and reply != entry[2]:
                entry[2] = reply
                await self.ws.send(json.dumps(reply))

    # ------------------------------------------------------------------
    # requests
    # ------------------------------------------------------------------

    @property
    def picture(self):
        if self.picture_mode not in self.pictures:
            self.pictures[self.picture_mode] = {
                **PICTURE_DEFAULTS, **PICTURE_MODES.get(self.picture_mode, {})}
        return self.pictures[self.picture_mode]

    def handle(self, uri, payload):  # noqa: C901
        """Return the response payload for a request, or raise TVError."""
        # power and system
        if uri == ep.GET_POWER_STATE:
            return {"state": self.power}
        if uri == ep.GET_SYSTEM_INFO:
            return {"modelName": "Simulated OLED", "receiverType": "dvb"}
        if uri == ep.GET_SOFTWARE_INFO:
            return {"product_name": "webOSTV 22 (simulated)", "model_name": MODEL_NAME,
                    "major_ver": "00", "minor_ver": "00.00"}
        if uri in (ep.POWER_OFF, ep.REQUEST_REBOOT):
            self.power = "Suspend"
            return None
        if uri in (ep.TURN_OFF_SCREEN, ep.TURN_ON_SCREEN):
            self.power = "Screen Off" if uri == ep.TURN_OFF_SCREEN else "Active"
            return None

        # sound
        if uri == ep.GET_AUDIO_STATUS:
            return {"mute": self.muted, "volume": self.volume}
        if uri == ep.GET_VOLUME:
            return {"volumeStatus": {"volume": self.volume, "muteStatus": self.muted}}
        if uri == ep.SET_VOLUME:
            self._set_volume(payload["volume"])
            return None
        if uri in (ep.VOLUME_UP, ep.VOLUME_DOWN):
            self._set_volume(self.volume + (1 if uri == ep.VOLUME_UP else -1))
            return None
        if uri == ep.SET_MUTE:
            self.muted = bool(payload["mute"])
            return None
        if uri == ep.GET_SOUND_OUTPUT:
            return {"soundOutput": self.settings["sound"]["soundOutput"]}
        if uri == ep.CHANGE_SOUND_OUTPUT:
            self.settings["sound"]["soundOutput"] = payload["output"]
            return None

        # apps, inputs and channels
        if uri == ep.GET_CURRENT_APP_INFO:
            return {"appId": self.app}
        if uri in (ep.GET_APPS, ep.GET_APPS_ALL):
            key = "launchPoints" if uri == ep.GET_APPS else "apps"
            return {key: [{"id": app, "title": title} for app, title in APPS.items()]}
        if uri == ep.LAUNCH:
            app = payload["id"]
            if app not in APPS and not app.startswith(("com.webos.app.", "com.palm.app.")):
                raise TVError(f"No such app: {app}")
            self.app = app
            return None
        if uri == ep.LAUNCHER_CLOSE:
            if payload["id"] == self.app:
                self.app = HOME
            return None
        if uri == ep.GET_INPUTS:
            return {"devices": self.inputs}
        if uri == ep.SET_INPUT:
            self.app = self._find_input(payload["inputId"])["appId"]
            return None
        if uri == ep.GET_TV_CHANNELS:
            return {"channelList": CHANNELS}
        if uri == ep.GET_CURRENT_CHANNEL:
            if self.app != LIVE_TV:
                raise TVError("Live TV is not running")
            return dict(CHANNELS[self.channel])
        if uri == ep.GET_CHANNEL_INFO:
            return {"channel": CHANNELS[self.channel], "programList": []}
        if uri == ep.SET_CHANNEL:
            ids = [channel["channelId"] for channel in CHANNELS]
            if payload["channelId"] not in ids:
                raise TVError(f"No such channel: {payload['channelId']}")
            self.app, self.channel = LIVE_TV, ids.index(payload["channelId"])
            return None
        if uri in (ep.TV_CHANNEL_UP, ep.TV_CHANNEL_DOWN):
            self._step_channel(1 if uri == ep.TV_CHANNEL_UP else -1)
            return None
        if uri == ep.INPUT_SOCKET:
            return {"socketPath": f"ws://127.0.0.1:{self.port}/input"}

        # settings
        if uri == ep.CURRENT_SYSTEM_SETTINGS:
            return {"settings": self._all_settings()}
        if uri == ep.GET_SYSTEM_SETTINGS:
            return self._get_settings(payload["category"], payload.get("keys"))
        if uri == ep.SET_SYSTEM_SETTINGS:
            self._set_settings(payload["category"], payload["settings"])
            return None
        if uri == ep.SET_DEVICE_INFO:
            self._set_device_info(payload)
            return None

        # internal API calls, which the library sends as the close action of an alert
        if uri == ep.CREATE_ALERT:
            self.alert_count += 1
            alert_id = f"alert-{self.alert_count}"
            self.alerts[alert_id] = payload.get("onclose") or {}
            return {"alertId": alert_id}
        if uri == ep.CLOSE_ALERT:
            action = self.alerts.pop(payload["alertId"], {})
            self._luna(action.get("uri", "").replace(LUNA_PREFIX, "", 1),
                       action.get("params") or {})
            return None

        if uri == ep.CALIBRATION:
            return self._calibrate(payload)
        if uri == ep.GET_CALIBRATION:
            command = payload["command"]
            mode = self.calibration_mode or self.picture_mode
            return self.calibration.get((mode, command)) or _default_calibration_data(command)

        logger.info("Simulated TV accepted %s without simulating its effect", uri)
        return None

    def _input(self, message):
        fields = dict(line.split(":", 1) for line in message.splitlines() if ":" in line)
        if fields.get("type") != "button":
            self._pointer_input(fields)
            return
        name = fields.get("name")
        if name in ("VOLUMEUP", "VOLUMEDOWN"):
            self._set_volume(self.volume + (1 if name == "VOLUMEUP" else -1))
        elif name == "MUTE":
            self.muted = not self.muted
        elif name in ("CHANNELUP", "CHANNELDOWN"):
            self._step_channel(1 if name == "CHANNELUP" else -1)
        elif name == "POWER":
            self.power = "Suspend"
        elif name in BUTTON_APPS:
            self.app = BUTTON_APPS[name]
        elif name:
            logger.info("Simulated TV received button %s", name)

    def _pointer_input(self, fields):
        x, y = self.pointer
        if fields["type"] == "move":
            self.pointer = (min(1919, max(0, x + int(fields["dx"]))),
                            min(1079, max(0, y + int(fields["dy"]))))
        elif fields["type"] == "click":
            logger.info("Simulated TV: pointer clicked at %d, %d", x, y)
        elif fields["type"] == "scroll":
            logger.debug("Simulated TV: scrolled by %s, %s", fields["dx"], fields["dy"])

    def _luna(self, uri, params):
        if uri == ep.LUNA_SET_SYSTEM_SETTINGS:
            self._set_settings(params["category"], params["settings"])
        elif uri == ep.LUNA_SET_DEVICE_INFO:
            self._set_device_info(params)
        else:
            logger.info("Simulated TV accepted %s without simulating its effect", uri)

    # ------------------------------------------------------------------
    # state changes
    # ------------------------------------------------------------------

    def _set_volume(self, volume):
        self.volume = min(100, max(0, int(volume)))

    def _step_channel(self, step):
        self.app = LIVE_TV
        self.channel = (self.channel + step) % len(CHANNELS)

    def _find_input(self, input_id):
        wanted = str(input_id).lower().replace("_", "")
        for item in self.inputs:
            if item["id"].lower().replace("_", "") == wanted:
                return item
        raise TVError(f"No such input: {input_id}")

    def _set_device_info(self, params):
        self._find_input(params["id"]).update(icon=params["icon"], label=params["label"])

    def _all_settings(self):
        return {**self.settings, "picture": {**self.picture, "pictureMode": self.picture_mode}}

    def _get_settings(self, category, keys):
        values = self._all_settings().get(category, {})
        for key in keys or []:
            if key not in values:
                raise TVError(f"Some keys are not allowed for the request. ( {key} )")
        return {"category": category,
                "settings": {key: values[key] for key in keys or values}}

    def _set_settings(self, category, settings):
        # Categories may carry a scope, e.g. "picture$hdmi1.x.2d.sdr".
        category = category.split("$", 1)[0]
        settings = dict(settings)
        if category == "picture":
            self.picture_mode = settings.pop("pictureMode", self.picture_mode)
            self.picture.update(settings)
        else:
            self.settings.setdefault(category, {}).update(settings)

    def _calibrate(self, payload):
        command = payload["command"]
        if command == cal.CAL_START:
            self.calibration_mode = payload["picMode"]
            return None
        if command == cal.CAL_END:
            self.calibration_mode = None
            return None
        if command in PATTERN_COMMANDS:
            return None
        if self.calibration_mode is None:
            raise TVError("No calibration session is active. Press Start calibration first.")
        if command in UI_DATA_KEYS:
            value = int.from_bytes(base64.b64decode(payload["data"]), "little")
            self.picture[UI_DATA_KEYS[command]] = value
        elif command in CALIBRATION_GETTERS:
            key = (self.calibration_mode, CALIBRATION_GETTERS[command])
            if payload.get("dataOpt") == 2:  # reset to factory data
                self.calibration.pop(key, None)
            else:
                self.calibration[key] = {
                    name: payload[name] for name in ("data", "dataCount", "dataType")}
        return None
