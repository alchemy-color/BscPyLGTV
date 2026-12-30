import SwiftUI

struct RemoteView: View {
    @EnvironmentObject private var app: AppState

    @State private var confirmDestructive: String?
    @State private var showKeypad = false

    var body: some View {
        Scrollable {
            VStack(alignment: .leading, spacing: 16) {
                statusCard

                if !app.connectionStatus.isConnected {
                    NotConnectedHint(
                        message: "Pick a TV in Devices and connect to use the remote.",
                        systemImage: "av.remote"
                    )
                } else {
                    remoteControls
                }
            }
        }
        .confirmationDialog(
            confirmDestructive ?? "Are you sure?",
            isPresented: Binding(
                get: { confirmDestructive != nil },
                set: { if !$0 { confirmDestructive = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(confirmDestructive?.contains("Reboot") == true ? "Reboot" : "Power Off",
                   role: .destructive) {
                performDestructive()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This affects \(app.activeDevice?.name ?? "the connected TV").")
        }
    }

    // MARK: - status

    private var statusCard: some View {
        SectionCard(helpTopic: "remote") {
            HStack(spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(app.activeDevice?.name ?? "No device")
                        .font(.title3.weight(.semibold))
                    Text(app.tv.statusLine)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    if let model = app.tv.model {
                        Text(model)
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    HStack(spacing: 14) {
                        VStack(spacing: 2) {
                            Text(app.tv.volume.map(String.init) ?? "—")
                                .font(.title2.weight(.bold))
                                .monospacedDigit()
                            Text("VOL")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        VStack(spacing: 2) {
                            Image(systemName: (app.tv.muted ?? false) ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                .font(.title3)
                            Text((app.tv.muted ?? false) ? "MUTED" : "SOUND")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    HStack(spacing: 8) {
                        Button("Power Off") { confirmDestructive = "Power off the TV?" }
                            .disabled(!app.tv.isOn)
                            .help("Turn the TV off (standby) – asks for confirmation")
                        Button(app.tv.isScreenOn ? "Screen Off" : "Screen On") {
                            Task {
                                await app.runQuietly(
                                    app.tv.isScreenOn ? "turn_screen_off" : "turn_screen_on")
                            }
                        }
                        .disabled(!app.tv.isOn)
                            .help("Turn the TV panel off or back on without losing the connection")
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    // MARK: - remote

    private var remoteControls: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 16) {
                VStack(spacing: 8) {
                    RemoteButton(title: "Vol +", systemImage: "plus", help: "Increase volume") { app.press("VOLUMEUP") }
                    RemoteButton(title: "Vol −", systemImage: "minus", help: "Decrease volume") { app.press("VOLUMEDOWN") }
                    RemoteButton(title: "Mute", tint: (app.tv.muted ?? false) ? .orange : nil,
                              help: "Toggle mute") {
                        app.press("MUTE")
                    }
                }
                .frame(width: 110)

                dpad
                    .frame(maxWidth: 260)
                    .frame(maxWidth: .infinity)

                VStack(spacing: 8) {
                    RemoteButton(title: "Ch +", systemImage: "chevron.up", help: "Next channel") { app.press("CHANNELUP") }
                    RemoteButton(title: "Ch −", systemImage: "chevron.down", help: "Previous channel") { app.press("CHANNELDOWN") }
                    RemoteButton(title: "List", help: "Open the channel list") { app.press("LIST") }
                }
                .frame(width: 110)
            }

            Divider()

            TrackpadView()

            Divider()

            buttonRow([
                ("Home", "house", nil, "HOME"),
                ("Back", "arrow.uturn.left", nil, "BACK"),
                ("Exit", "xmark", nil, "EXIT"),
                ("Input", "rectangle.split.3x1", nil, "INPUT_HUB"),
                ("Menu", "line.3.horizontal", nil, "MENU"),
                ("Info", "info.circle", nil, "INFO"),
            ], helps: [
                "Home dashboard", "Go back", "Exit the current menu",
                "Open the input picker", "Quick settings menu",
                "Show info about the current content",
            ])

            buttonRow([
                ("Red", "circle.fill", Color.red, "RED"),
                ("Green", "circle.fill", Color.green, "GREEN"),
                ("Yellow", "circle.fill", Color.yellow, "YELLOW"),
                ("Blue", "circle.fill", Color.blue, "BLUE"),
                ("Guide", "list.bullet.rectangle", nil, "GUIDE"),
                ("Search", "magnifyingglass", nil, "SEARCH"),
            ], helps: [
                "Red teletext/app key", "Green teletext/app key",
                "Yellow teletext/app key", "Blue teletext/app key",
                "TV guide", "Search on the TV",
            ])

            buttonRow([
                ("Play", "play.fill", nil, "PLAY"),
                ("Pause", "pause.fill", nil, "PAUSE"),
                ("Stop", "stop.fill", nil, "STOP"),
                ("Rew", "backward.fill", nil, "REWIND"),
                ("FF", "forward.fill", nil, "FASTFORWARD"),
                ("3D Mode", "cube", nil, "3D_MODE"),
            ], helps: [
                "Play", "Pause", "Stop", "Rewind", "Fast forward",
                "Toggle 3D mode (3D capable models)",
            ])

            HStack(spacing: 10) {
                DisclosureGroup("Keypad", isExpanded: $showKeypad) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6),
                              spacing: 8) {
                        ForEach(["1", "2", "3", "4", "5", "6", "7", "8", "9", "ASTERISK", "0", "DASH"],
                                id: \.self) { key in
                            RemoteButton(
                                title: key == "ASTERISK" ? "*" : (key == "DASH" ? "–" : key),
                                help: key == "ASTERISK" ? "Asterisk / * key"
                                    : (key == "DASH" ? "Dash / – key (Live TV)" : "Digit \(key)")
                            ) {
                                app.press(key)
                            }
                        }
                    }
                    .padding(.top, 8)
                }
                .tint(.secondary)

                RemoteButton(title: "Screen Remote", systemImage: "rectangle.on.rectangle",
                             help: "Open the on-screen more-actions panel") {
                    app.press("SCREEN_REMOTE")
                }
                .frame(width: 160)
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("System actions")
                    .font(.headline)
                HStack(spacing: 10) {
                    RemoteButton(title: "Screenshot", systemImage: "camera.on.rectangle",
                                 help: "Capture a 960x540 JPG screenshot from the TV") {
                        Task { await screenshot() }
                    }
                    RemoteButton(title: "Picture settings", systemImage: "slider.horizontal.3",
                                 help: "Open the picture mode settings page on the TV") {
                        Task {
                            await app.runQuietly("launch_app_with_params", [
                                "com.palm.app.settings",
                                ["target": "PictureMode"],
                            ])
                        }
                    }
                    RemoteButton(title: "Screensaver", systemImage: "sparkles",
                                 help: "Launch the built-in screensaver") {
                        Task {
                            await app.runQuietly("launch_app", ["com.webos.app.screensaver"])
                        }
                    }
                    RemoteButton(title: "Install menu", systemImage: "wrench.and.screwdriver",
                                 help: "Open the hidden installation menu (Hotel Mode, Set ID, IP Control)") {
                        Task {
                            await app.runQuietly("launch_app", ["com.webos.app.installation"])
                        }
                    }
                    RemoteButton(title: "Power Off", tint: .red,
                                 help: "Turn the TV off (standby) – asks for confirmation") {
                        confirmDestructive = "Power off the TV?"
                    }
                    RemoteButton(title: "Reboot", tint: .red,
                                 help: "Fully reboot the TV if it misbehaves – asks for confirmation") {
                        confirmDestructive = "Reboot the TV?"
                    }
                }
            }
        }
    }

    private var dpad: some View {
        Grid(horizontalSpacing: 10, verticalSpacing: 10) {
            GridRow {
                Color.clear.frame(height: 48)
                RemoteButton(title: "", systemImage: "chevron.up", help: "Navigate up") { app.press("UP") }
                Color.clear.frame(height: 48)
            }
            GridRow {
                RemoteButton(title: "", systemImage: "chevron.left", help: "Navigate left") { app.press("LEFT") }
                RemoteButton(title: "OK", prominent: true, help: "Select the focused item (Enter)") { app.press("ENTER") }
                    .frame(width: 74, height: 74)
                RemoteButton(title: "", systemImage: "chevron.right", help: "Navigate right") { app.press("RIGHT") }
            }
            GridRow {
                Color.clear.frame(height: 48)
                RemoteButton(title: "", systemImage: "chevron.down", help: "Navigate down") { app.press("DOWN") }
                Color.clear.frame(height: 48)
            }
        }
    }

    private func buttonRow(_ items: [(String, String?, Color?, String)],
                           helps: [String] = []) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: items.count),
                  spacing: 8) {
            ForEach(Array(items.enumerated()), id: \.element.0) { index, item in
                RemoteButton(title: item.0, systemImage: item.1, tint: item.2,
                             help: helps.indices.contains(index) ? helps[index] : item.0) {
                    app.press(item.3)
                }
            }
        }
    }

    private func screenshot() async {
        do {
            let result = try await app.invokeList("take_screenshot", [], timeout: 30)
            let path = result["path"]?.stringValue ?? result.stringValue
            if let path, !path.isEmpty {
                app.showNotice("Screenshot saved: \(path)")
            } else {
                app.showNotice("Screenshot captured")
            }
        } catch {
            app.showError((error as? BridgeFailure)?.shortMessage ?? error.localizedDescription)
        }
    }

    private func performDestructive() {
        guard let action = confirmDestructive else { return }
        confirmDestructive = nil
        Task {
            if action.lowercased().contains("reboot") {
                await app.runQuietly("reboot")
            } else {
                await app.runQuietly("power_off")
            }
        }
    }
}
