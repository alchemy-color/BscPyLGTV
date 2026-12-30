import SwiftUI

struct SoundView: View {
    @EnvironmentObject private var app: AppState

    @State private var soundSettings: [String: JSONValue] = [:]
    @State private var volumeSlider: Double = 0
    @State private var customOutput = ""

    private static let knownOutputs = [
        "tv_speaker", "external_optical", "external_arc", "lineout", "headphone",
        "tv_external_speaker", "alsa", "wisa_speaker", "lgSoundSync", "bt_soundbar",
        "tv_speaker_optical_arc", "tv_speaker_bluetooth",
    ]
    private static let knownModes = [
        "standard", "cinema", "sports", "game", "music", "aiSound", "aiSoundPlus",
        "clearVoice", "night", "upscale",
    ]

    var body: some View {
        Scrollable {
            VStack(alignment: .leading, spacing: 16) {
                if !app.connectionStatus.isConnected {
                    NotConnectedHint(
                        message: "Connect to a TV to adjust sound settings.",
                        systemImage: "speaker.wave.2"
                    )
                } else {
                    volumeSection
                    outputSection
                    modeSection
                }
            }
        }
        .task(id: app.connectionStatus.isConnected) {
            volumeSlider = Double(app.tv.volume ?? 0)
            await reload()
        }
        .onChange(of: app.tv.volume) { volume in
            if let volume { volumeSlider = Double(volume) }
        }
    }

    private var volumeSection: some View {
        SectionCard("Volume", helpTopic: "sound") {
            VStack(spacing: 12) {
                SliderRow(
                    title: "Volume",
                    value: $volumeSlider,
                    range: 0...100,
                    displayValue: "\(Int(volumeSlider))" + ((app.tv.muted ?? false) ? " (muted)" : "")
                ) { newValue in
                    Task { await app.run("set_volume", [.int(Int(newValue))]) }
                }
                HStack(spacing: 10) {
                    Button(app.tv.muted ?? false ? "Unmute" : "Mute") {
                        Task {
                            await app.run("set_mute", [.bool(!(app.tv.muted ?? false))])
                        }
                    }
                    .help("Toggle mute on the TV")
                    Button("Vol +") { app.press("VOLUMEUP") }.help("Increase volume")
                    Button("Vol −") { app.press("VOLUMEDOWN") }.help("Decrease volume")
                    Spacer()
                }
            }
        }
    }

    private var outputSection: some View {
        SectionCard("Sound output", subtitle: "Applies as soon as you choose", helpTopic: "sound") {
            VStack(alignment: .leading, spacing: 10) {
                Picker("Output", selection: Binding(
                    get: { currentOutput },
                    set: { setOutput($0) }
                )) {
                    ForEach(choices(Self.knownOutputs, current: currentOutput), id: \.self) {
                        Text(label($0)).tag($0)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 320)

                HStack {
                    TextField("Other output id", text: $customOutput)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 240)
                    Button("Switch") {
                        setOutput(customOutput.trimmingCharacters(in: .whitespaces))
                    }
                    .disabled(customOutput.trimmingCharacters(in: .whitespaces).isEmpty)
                    .help("Switch to an output that is not in the list")
                }
            }
        }
    }

    private var modeSection: some View {
        SectionCard("Sound mode", subtitle: "Applies as soon as you choose", helpTopic: "sound") {
            Picker("Mode", selection: Binding(
                get: { currentMode },
                set: { setMode($0) }
            )) {
                ForEach(choices(Self.knownModes, current: currentMode), id: \.self) {
                    Text(label($0)).tag($0)
                }
            }
            .labelsHidden()
            .frame(maxWidth: 320)
        }
    }

    private func setOutput(_ output: String) {
        guard !output.isEmpty else { return }
        Task {
            await app.run("change_sound_output", [.string(output)])
            await reload()
        }
    }

    private func setMode(_ mode: String) {
        guard !mode.isEmpty else { return }
        Task {
            await app.run("set_settings", ["sound", ["soundMode": .string(mode)]])
            await reload()
        }
    }

    private var currentOutput: String {
        app.tv.soundOutput ?? soundSettings["soundOutput"]?.stringValue ?? ""
    }

    private var currentMode: String {
        soundSettings["soundMode"]?.stringValue ?? ""
    }

    private func reload() async {
        guard app.connectionStatus.isConnected else { return }
        do {
            let keys = JSONValue.array(["soundOutput", "soundMode", "volumeLevel"].map { .string($0) })
            let result = try await app.invokeList(
                "get_system_settings", ["sound", keys], timeout: 30)
            soundSettings = (result["settings"] ?? result).objectValue ?? [:]
        } catch {
            app.showError((error as? BridgeFailure)?.shortMessage ?? error.localizedDescription)
        }
    }

    /// The known values, plus the current one if the TV reports something else.
    private func choices(_ known: [String], current: String) -> [String] {
        known.contains(current) ? known : [current] + known
    }

    private func label(_ id: String) -> String {
        id.isEmpty ? "Unknown" : FriendlyName.of(id)
    }
}
