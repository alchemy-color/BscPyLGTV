import SwiftUI

enum SidebarItem: String, CaseIterable, Identifiable {
    case remote = "Remote"
    case inputs = "Inputs"
    case apps = "Apps"
    case picture = "Picture"
    case sound = "Sound"
    case calibration = "Calibration"
    case devices = "Devices"
    case log = "Log"
    case help = "Help"

    var id: String { rawValue }

    var help: String {
        switch self {
        case .remote: return "Virtual remote control: D-pad, volume, channel and playback keys"
        case .inputs: return "Switch HDMI inputs, HDMI device type and live TV channels"
        case .apps: return "Browse installed apps, launch or close them"
        case .picture: return "Picture modes, levels (backlight, contrast…) and common picture options"
        case .sound: return "Volume, mute, sound output and sound mode"
        case .calibration: return "Calibration API: LUT uploads, bypass modes, iTPG and service menu"
        case .devices: return "Manage TVs, Python settings, pairing keys and diagnostics"
        case .log: return "Live log of the Python bridge and the bscpylgtv library"
        case .help: return "Step-by-step guides for every section of this app"
        }
    }

    var systemImage: String {
        switch self {
        case .remote: return "rectangle.and.remote"
        case .inputs: return "input"
        case .apps: return "square.grid.2x2"
        case .picture: return "photo"
        case .sound: return "speaker.wave.2"
        case .calibration: return "gauge.with.needle"
        case .devices: return "tv.and.mediabox"
        case .log: return "doc.text"
        case .help: return "questionmark.circle"
        }
    }
}

struct ContentView: View {
    @EnvironmentObject private var app: AppState
    @State private var selection: SidebarItem? = .remote
    @State private var pinText = ""

    var body: some View {
        NavigationSplitView {
            List(SidebarItem.allCases, selection: $selection) { item in
                Label(item.rawValue, systemImage: item.systemImage)
                    .tag(item)
                    .help(item.help)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190)
            .safeAreaInset(edge: .bottom) {
                connectionFooter
                    .padding(10)
            }
        } detail: {
            detailView
                .toolbar {
                    ToolbarItemGroup(placement: .automatic) {
                        statusView
                        Button {
                            selection = .help
                        } label: {
                            Label("Help", systemImage: "questionmark.circle")
                        }
                        .help("Open the step-by-step help")
                        connectionButton
                    }
                }
        }
        .onChange(of: app.requestedHelp) { requested in
            guard requested != nil else { return }
            selection = .help
        }
        .alert("Error", isPresented: Binding(
            get: { app.lastError != nil },
            set: { if !$0 { app.lastError = nil } }
        )) {
            Button("OK", role: .cancel) { app.lastError = nil }
        } message: {
            Text(app.lastError ?? "")
        }
        .alert("Pairing", isPresented: Binding(
            get: { app.pinPrompt != nil },
            set: { if !$0 { app.cancelPin() } }
        )) {
            TextField("PIN", text: $pinText)
            Button("Submit") {
                app.submitPin(pinText)
                pinText = ""
            }
            Button("Cancel", role: .cancel) {
                app.cancelPin()
            }
        } message: {
            Text(app.pinPrompt ?? "")
        }
        .overlay(alignment: .bottom) { noticeOverlay }
    }

    @ViewBuilder
    private var detailView: some View {
        switch selection ?? .remote {
        case .remote: RemoteView()
        case .inputs: InputsView()
        case .apps: AppsView()
        case .picture: PictureView()
        case .sound: SoundView()
        case .calibration: CalibrationView()
        case .devices: DevicesView()
        case .log: LogView()
        case .help: HelpView()
        }
    }

    private var statusView: some View {
        HStack(spacing: 8) {
            StatusBadge(
                text: app.bridgeStatus.isReady ? "Bridge OK" : "Bridge",
                color: app.bridgeStatus.isReady ? .green : .orange
            )
            StatusBadge(
                text: app.connectionStatus.label
                    + (app.connectionStatus.isConnected && app.tv.isSimulated ? " (simulated)" : ""),
                color: connectionColor
            )
        }
    }

    private var connectionColor: Color {
        switch app.connectionStatus {
        case .connected: return .green
        case .connecting: return .orange
        case .disconnected: return .gray
        case .failed: return .red
        }
    }

    private var connectionButton: some View {
        Group {
            switch app.connectionStatus {
            case .connected:
                Button {
                    app.disconnect()
                } label: {
                    Label("Disconnect", systemImage: "power")
                }
                .help("Close the connection to the selected TV")
            case .connecting:
                Button {
                    app.disconnect()
                } label: {
                    Label("Connecting…", systemImage: "hourglass")
                }
                .disabled(true)
                .help("A connection attempt is in progress…")
            case .disconnected, .failed:
                Button {
                    app.connect()
                } label: {
                    Label("Connect", systemImage: "power")
                }
                .keyboardShortcut("k", modifiers: [.command])
                .help("Connect to the selected TV (⌘K), pairing if needed")
            }
        }
    }

    private var connectionFooter: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            if let device = app.selectedDevice {
                Text(device.name)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                Text(device.host.isEmpty ? "No host set" : device.host)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Text(app.tv.statusLine)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var noticeOverlay: some View {
        if let notice = app.notice {
            Text(notice)
                .font(.callout)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(.regularMaterial, in: Capsule())
                .shadow(radius: 4, y: 2)
                .task(id: notice) {
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    if app.notice == notice {
                        app.notice = nil
                    }
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .padding(.bottom, 18)
        }
    }
}
