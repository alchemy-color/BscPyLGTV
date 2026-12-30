import SwiftUI

enum HelpStep: Identifiable {
    case text(String)
    case titled(String, String)

    var id: UUID { UUID() }

    var title: String {
        switch self {
        case .text(let value): return value
        case .titled(let value, _): return value
        }
    }

    var detail: String? {
        switch self {
        case .text: return nil
        case .titled(_, let value): return value
        }
    }
}

struct HelpTopic: Identifiable {
    let id: String
    let title: String
    let icon: String
    let summary: String
    let steps: [HelpStep]
    let paragraphs: [String]
    let tips: [String]
}

enum HelpContent {
    static let topics: [HelpTopic] = [
        gettingStarted,
        addDevice,
        networkScan,
        pairing,
        remote,
        inputs,
        apps,
        picture,
        sound,
        calibration,
        troubleshooting,
    ]

    static func topic(_ id: String) -> HelpTopic? {
        topics.first { $0.id == id }
    }

    // MARK: - topics

    static let gettingStarted = HelpTopic(
        id: "getting-started",
        title: "Getting started",
        icon: "flag.checkered",
        summary: "Let the app set itself up, then connect your TV.",
        steps: [
            .titled("Install Python 3",
                    "From python.org or Homebrew, if you don’t have it yet."),
            .titled("Wait for the first setup",
                    "On first launch the app downloads the bscpylgtv library into its own "
                    + "private environment. This needs a network connection. The badge at the "
                    + "top turns green “Bridge OK” when it is done."),
            .titled("Add and connect a TV",
                    "See “Adding a device” for the step-by-step guide."),
        ],
        paragraphs: [
            "The app talks to the bscpylgtv Python library through a small helper process "
            + "(the “bridge”). Everything you do in the UI is sent to that process, which "
            + "keeps one persistent connection to the TV.",
        ],
        tips: [
            "The Log tab shows everything the bridge and the library are doing – start there "
            + "when something is unclear.",
        ]
    )

    static let addDevice = HelpTopic(
        id: "devices",
        title: "Adding a device (step by step)",
        icon: "tv",
        summary: "Create a TV entry, find its IP, pair once, connect.",
        steps: [
            .titled("1. Open the Devices tab",
                    "In the sidebar choose “Devices”. The TV list is on the left, the editor "
                    + "on the right."),
            .titled("2. Click “Add TV”",
                    "A new entry (e.g. “New TV 1”) appears in the list and is selected "
                    + "automatically."),
            .titled("3. Find your TV’s IP address",
                    "On the TV: Settings → Network → Connection Status shows the IP "
                    + "(e.g. 192.168.1.42). Your router’s client list works too. "
                    + "Easier? Use the “Scan for TVs” button – see “Scanning the network”."),
            .titled("4. Fill in Name and Host / IP",
                    "Name is only a label for you. Host must be the IP or hostname of the TV. "
                    + "Leave the other fields alone unless you know you need them."),
            .titled("5. Pick a pairing type",
                    "PROMPT (default): a dialog appears on the TV screen → press Accept. "
                    + "PIN / LGSWITCH-PIN: a code is shown on the TV, enter it in the app. "
                    + "COMBINED: both."),
            .titled("6. Press Save, then Connect",
                    "Or use the Connect button in the toolbar (⌘K)."),
            .titled("7. Accept the prompt on the TV",
                    "Within a few seconds the TV asks to accept the device. Once accepted the "
                    + "status badge turns green “Connected”."),
            .titled("8. Done – you never pair again",
                    "The client key is stored in ~/.aiopylgtv.sqlite and reused automatically "
                    + "for later connections to the same IP."),
        ],
        paragraphs: [
            "Key file path and Client key fields are optional: only fill them if you keep keys "
            + "somewhere non-standard or want to reuse a key from another tool "
            + "(ColorControl, aiopylgtv, bscpylgtvcommand all share the same file).",
            "No TV at hand? Click “Try simulated TV” under the TV list. It connects to a demo "
            + "2022 OLED that reacts to the remote, inputs, apps, picture, sound and calibration "
            + "commands. Nothing reaches a real TV, and its state resets each time you connect.",
            "Enable “Connect without SSL” only if your model/firmware refuses TLS on port 3001.",
        ],
        tips: [
            "Timeout and retry fields: raise them on slow or congested networks if connecting "
            + "times out.",
            "TV must be in use (not fully off in standby that blocks the network) for pairing "
            + "to work.",
            "Saved pairing keys can be reviewed under Application settings → Refresh saved keys.",
        ]
    )

    static let networkScan = HelpTopic(
        id: "scan",
        title: "Scanning the network for LG TVs",
        icon: "dot.radiowaves.left.and.right",
        summary: "How discovery works and what to do when nothing is found.",
        steps: [
            .titled("1. Devices tab → “Scan for TVs”",
                    "The bridge sends SSDP search packets (webOS second-screen service) and "
                    + "sweeps your /24 subnet on ports 3000/3001 (TLS-verified for 3001). "
                    + "Takes about 3–6 seconds."),
            .titled("2. Review the results",
                    "Found TVs are listed with IP, friendly name (read from the TV’s SSDP "
                    + "description) and how they were found (ssdp, tcp or both)."),
            .titled("3. Click “Add”",
                    "The host is added as a new device and selected – finish with "
                    + "“Save” / “Connect” as described in “Adding a device”."),
        ],
        paragraphs: [
            "SSDP uses multicast (239.255.255.250:1900); many mesh/access-point networks block "
            + "multicast between clients. The subnet sweep still works in that case because it "
            + "is a plain TCP probe.",
        ],
        tips: [
            "Nothing found? Make sure the Mac and TV are on the same subnet/VLAN, "
            + "and that “AP isolation / client isolation” is off.",
            "You can always add a TV manually by IP – discovery is only a convenience.",
        ]
    )

    static let pairing = HelpTopic(
        id: "pairing",
        title: "Pairing keys",
        icon: "key",
        summary: "Where keys live, how to move or re-pair them.",
        steps: [
            .titled("Default key file", "~/.aiopylgtv.sqlite – shared with bscpylgtvcommand "
                    + "and aiopylgtv."),
            .titled("Per-device override",
                    "Devices → editor → “Key file path (optional)” for a single TV."),
            .titled("Re-pair from scratch",
                    "Delete the device entry, remove the IP line from the key file "
                    + "(Devices → Refresh saved keys shows what is stored), then connect again."),
        ],
        paragraphs: [
            "If you change the Python interpreter, the key file path stays the same "
            + "(it is resolved from your home directory), so keys survive interpreter changes.",
        ],
        tips: [
            "Backing up ~/.aiopylgtv.sqlite backs up all pairings at once.",
        ]
    )

    static let remote = HelpTopic(
        id: "remote",
        title: "Remote control",
        icon: "av.remote",
        summary: "D-pad, trackpad, volume, playback, system actions.",
        steps: [],
        paragraphs: [
            "All remote buttons send the corresponding SSAP button command immediately. "
            + "Hover any button to see exactly what it does.",
            "The trackpad works like the Magic Remote pointer: move over it to move the TV "
            + "pointer, click to select, scroll with two fingers. Set the speed with the slider.",
            "“Capture pointer” hands your whole mouse or trackpad to the TV, so you never run "
            + "out of room. Press Esc to get your pointer back; switching apps also releases it.",
            "System actions (Power Off, Reboot) ask for confirmation first. Screenshot saves "
            + "a 960x540 JPG on the TV itself.",
        ],
        tips: [
            "“Screen Remote” opens the TV’s more-actions panel; “Keypad” reveals digits "
            + "for PIN/number entry on the TV.",
            "The status card shows live power, current app, volume and mute state.",
        ]
    )

    static let inputs = HelpTopic(
        id: "inputs",
        title: "Inputs & channels",
        icon: "cable.connector",
        summary: "Switch sources, set HDMI to PC mode, change channels.",
        steps: [
            .titled("Switch input",
                    "Inputs tab → click an input tile. If nothing matches, use "
                    + "“Direct input switch” with an inputId such as HDMI_1, HDMI_2, atv, "
                    + "av1, comp1."),
            .titled("HDMI device info (PC mode)",
                    "Pick the port and the type (PC / Home Theatre …) and press Apply. "
                    + "PC mode disables most post processing – ideal for games."),
        ],
        paragraphs: [
            "The input list comes from the TV itself, so model-specific inputs show up "
            + "automatically.",
        ],
        tips: [
            "Channels appear automatically while Live TV is running.",
        ]
    )

    static let apps = HelpTopic(
        id: "apps",
        title: "Apps",
        icon: "square.grid.2x2",
        summary: "Launch, close and search installed apps.",
        steps: [],
        paragraphs: [
            "Click a tile to launch, right-click for Launch/Close. The running app is "
            + "highlighted and shown in the top bar together with a Close button.",
        ],
        tips: [
            "The list refreshes with the TV’s live subscription – new/removed apps "
            + "appear without reconnecting.",
        ]
    )

    static let picture = HelpTopic(
        id: "picture",
        title: "Picture settings",
        icon: "photo",
        summary: "Modes, levels, common options and raw payloads.",
        steps: [
            .titled("Pick a mode",
                    "The picker groups SDR / HDR10 / Dolby Vision modes. Send the matching "
                    + "signal first (an HDR movie, a DoVi stream) or the TV will ignore "
                    + "or clamp the mode."),
            .titled("Move a slider",
                    "The value is sent when you release the slider (backlight, contrast, "
                    + "brightness, color, sharpness)."),
            .titled("Use an option",
                    "TruMotion / tone mapping / gamut / MPEG-NR: the value is sent as soon as "
                    + "you choose it."),
            .titled("Raw payloads",
                    "The Custom settings box sends arbitrary set_settings JSON, e.g. "
                    + "category “picture” with {\"hdrDynamicToneMapping\": \"HGIG\"}. "
                    + "See docs/available_settings_<model>.md in the bscpylgtv repository "
                    + "for the keys your model supports."),
        ],
        paragraphs: [
            "“Reload settings” re-reads the current preset from the TV – useful after "
            + "changing modes on the TV itself.",
        ],
        tips: [
            "webOS 9+ (2024) models: enable “Use system picture mode API” if "
            + "set_current_picture_mode does nothing.",
        ]
    )

    static let sound = HelpTopic(
        id: "sound",
        title: "Sound",
        icon: "speaker.wave.2",
        summary: "Volume, mute, output and sound mode.",
        steps: [
            .titled("Change the output",
                    "Choose one from the list, or type another output id and press Switch."),
            .titled("Change the sound mode",
                    "Choose one from the list. It applies right away."),
        ],
        paragraphs: [],
        tips: [
            "Not every model has every output. The list shows the current one.",
        ]
    )

    static let calibration = HelpTopic(
        id: "calibration",
        title: "Calibration",
        icon: "gauge.with.needle",
        summary: "Safe workflow for LUTs, tonemapping, iTPG and service menus.",
        steps: [
            .titled("0. Requirements",
                    "numpy installed (Environment card must say “calibration enabled”), "
                    + "and the correct signal type fed to the TV for the mode you calibrate."),
            .titled("1. Start a session",
                    "Pick the picture mode (SDR / HDR10 / DoVi group) → Start calibration. "
                    + "The badge turns orange “Calibration ACTIVE”."),
            .titled("2. Set the basics",
                    "Levels & info tab: OLED light / contrast / brightness / color via the calibration API "
                    + "(these bypass the normal UI paths)."),
            .titled("3. Bypass or upload",
                    "LUTs tab: “Bypass SDR/HDR10/DoVi” resets DDC and uploads unity LUTs; "
                    + "then upload your .cal/.1dlut and .cube files. 3D LUTs need the "
                    + "software_info state (enabled by default in this app)."),
            .titled("4. End the session",
                    "Always press End calibration when finished – tone mapping stays "
                    + "bypassed while the session is open."),
            .titled("Backups first",
                    "Use the Backup buttons in the LUTs tab (1D LUT / 3D LUT / 3x3 matrix) before you "
                    + "overwrite anything."),
        ],
        paragraphs: [
            "The picture mode and session controls stay above the tabs and apply to all of them. "
            + "Tone mapping also holds the Dolby Vision config.",
            "Calibration data is per picture mode and per signal type (SDR, HDR10, DoVi are "
            + "independent). Model notes: Alpha 9 chips use 33-point 3D LUTs, Alpha 7 "
            + "17-point. The iTPG pattern generator is available on 2019+ models.",
        ],
        tips: [
            "Every destructive command asks for confirmation – read the dialog text, "
            + "it describes exactly what will be written.",
            "If a command fails with “3D LUT Upload not supported”, your chip type is "
            + "unknown to the library: pass calibration_info (advanced) or stick to "
            + "bypass/level commands.",
            "“Last result” at the bottom of the window shows the raw reply of the last command.",
        ]
    )

    static let troubleshooting = HelpTopic(
        id: "troubleshooting",
        title: "Troubleshooting",
        icon: "stethoscope",
        summary: "Bridge problems, discovery, pairing and stale state.",
        steps: [
            .titled("Bridge status is red",
                    "Usually the selected Python cannot import bscpylgtv. Run "
                    + "pip install \"bscpylgtv[with_calibration]\" with exactly that "
                    + "interpreter, then Restart bridge. The Environment card shows which "
                    + "executable and version the bridge is using."),
            .titled("No TVs found when scanning",
                    "Check same subnet/VLAN, disable AP isolation, allow multicast/UDP 1900. "
                    + "Manual entry by IP always works."),
            .titled("Pairing prompt never appears",
                    "Wake the TV, accept any pending pairing dialog on the screen, increase "
                    + "timeout/retry values, and watch the Log tab for the SSAP handshake."),
            .titled("TV found by scan but won't connect",
                    "Enable \"LG Connect Apps\" on the TV: Settings → General → Network → "
                    + "Network Connection → Advanced Settings → LG Connect Apps → ON. Without "
                    + "it the TV answers discovery/ping but ports 3000/3001 stay closed."),
            .titled("Connection flaky / \"no route to host\" on one TV",
                    "If the TV is on both WiFi and Ethernet it gets two IPs and SSAP may bind "
                    + "to the wrong one. Disable one interface (WiFi or cable) so only one "
                    + "is active."),
            .titled("Commands fail or state looks stale",
                    "Press Disconnect → Connect. If it persists, Restart bridge "
                    + "(Devices tab)."),
            .titled("Still stuck",
                    "Log tab → Copy all, and check the bscpylgtv README/docs for the "
                    + "equivalent bscpylgtvcommand invocation – it uses the same code paths."),
        ],
        paragraphs: [],
        tips: []
    )
}
