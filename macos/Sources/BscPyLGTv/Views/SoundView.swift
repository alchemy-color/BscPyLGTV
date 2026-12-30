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
                    EmptyHint(
                        title: "Not connected",
                        message: "Connect to a TV to adjust sound settings.",
                        systemImage: "speaker.wave.2"
                    )
                    .frame(height: 240)
                } else {
                    volumeSection
                    outputSection
                    modeSection
                }
            }
        }
        .task {
            volumeSlider = Double(app.tv.volume ?? 0)
            await reload()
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
                    if let output = app.tv.soundOutput {
                        Text("Output: \(output)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var outputSection: some View {
        SectionCard("Sound output", subtitle: "current: \(currentOutput)", helpTopic: "sound") {
            VStack(alignment: .leading, spacing: 10) {
                Picker("Output", selection: Binding(
                    get: { currentOutput },
                    set: { _ in }
                )) {
                    ForEach(Self.knownOutputs, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
                .disabled(true)

                HStack {
                    ForEach(Self.knownOutputs.prefix(6), id: \.self) { output in
                        Button(output) {
                            Task {
                                await app.run("change_sound_output", [.string(output)])
                                await reload()
                            }
                        }
                        .controlSize(.small)
                        .help("Switch the TV audio output to \(output)")
                        .tint(output == currentOutput ? .accentColor : nil)
                    }
                }
                HStack {
                    TextField("custom output id", text: $customOutput)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 240)
                    Button("Switch") {
                        let value = customOutput.trimmingCharacters(in: .whitespaces)
                        guard !value.isEmpty else { return }
                        Task {
                            await app.run("change_sound_output", [.string(value)])
                            await reload()
                        }
                    }
                    .disabled(customOutput.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Text("Common ids: tv_speaker, external_arc, external_optical, lineout, headphone.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var modeSection: some View {
        SectionCard("Sound mode", subtitle: "current: \(currentMode)", helpTopic: "sound") {
            HStack {
                Picker("Mode", selection: Binding(
                    get: { currentMode },
                    set: { _ in }
                )) {
                    ForEach(Self.knownModes, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
                .disabled(true)
                Spacer()
                Menu("Set mode") {
                    ForEach(Self.knownModes, id: \.self) { mode in
                        Button(mode) {
                            Task {
                                await app.run("set_settings", [
                                    "sound",
                                    ["soundMode": .string(mode)],
                                ])
                                await reload()
                            }
                        }
                        .help("Write soundMode = \(mode) to the TV")
                    }
                }
            }
        }
    }

    private var currentOutput: String {
        soundSettings["soundOutput"]?.stringValue ?? app.tv.soundOutput ?? "unknown"
    }

    private var currentMode: String {
        soundSettings["soundMode"]?.stringValue ?? "unknown"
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
}
