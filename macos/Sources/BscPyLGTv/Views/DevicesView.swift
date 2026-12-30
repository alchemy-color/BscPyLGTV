import SwiftUI

struct DevicesView: View {
    @EnvironmentObject private var app: AppState

    @State private var draft = Device()
    @State private var draftLoadedID: UUID?
    @State private var confirmDelete = false

    var body: some View {
        Scrollable {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 16) {
                    deviceList
                        .frame(width: 240)
                    deviceEditor
                        .frame(maxWidth: .infinity)
                }

                scanSection
                settingsSection
                environmentSection
            }
        }
        .onChange(of: app.selectedDeviceID) { _ in
            loadDraft()
        }
        .onAppear {
            loadDraft()
        }
        .confirmationDialog("Delete “\(draft.name)”?", isPresented: $confirmDelete,
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                app.removeDevice(draft)
                loadDraft()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes the TV from the list. Its pairing key is kept.")
        }
    }

    // MARK: - device list

    private var deviceList: some View {
        SectionCard("TVs", subtitle: "Select, add or remove TVs",
                    helpTopic: "devices") {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(app.devices) { device in
                    Button {
                        app.selectedDeviceID = device.id
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(device.name)
                                .font(.callout.weight(.medium))
                                .lineLimit(1)
                            Text(device.isSimulated ? "Built-in demo" : (device.host.isEmpty ? "—" : device.host))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(6)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(device.id == app.selectedDeviceID
                                      ? Color.accentColor.opacity(0.15)
                                      : Color.clear)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(device.id == app.selectedDeviceID ? .isSelected : [])
                }
                Button {
                    let device = Device(name: "New TV \(app.devices.count + 1)", host: "")
                    app.upsert(device)
                    loadDraft()
                } label: {
                    Label("Add TV", systemImage: "plus")
                }
                .controlSize(.small)
                .help("Create an empty TV entry, then fill in its Name and Host / IP on the right "
                      + "(step-by-step guide: Help → Adding a device)")
                Button {
                    app.trySimulatedTV()
                } label: {
                    Label("Try simulated TV", systemImage: "play.tv")
                }
                .controlSize(.small)
                .disabled(app.connectionStatus == .connecting)
                .help("Connect to a built-in demo TV to explore the app – no hardware needed, "
                      + "and nothing is sent to a real TV")
            }
        }
    }

    // MARK: - editor

    private var deviceEditor: some View {
        SectionCard("Device settings",
                    subtitle: "Host, pairing type and connection options",
                    helpTopic: "devices") {
            VStack(alignment: .leading, spacing: 10) {
                gridRow {
                    labeledField("Name", text: $draft.name)
                    labeledField("Host / IP", text: $draft.host)
                }
                gridRow {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Pairing type")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Picker("Pairing type", selection: $draft.pairingType) {
                            ForEach(Device.pairingTypes, id: \.self) { Text($0).tag($0) }
                        }
                        .labelsHidden()
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Connection timeout (s)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField("Connection timeout", value: $draft.timeoutConnect, format: .number)
                            .textFieldStyle(.roundedBorder)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Retry attempts")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField("Retry attempts", value: $draft.retryAttempts, format: .number)
                            .textFieldStyle(.roundedBorder)
                    }
                }
                gridRow {
                    labeledField("Key file path (optional)", text: $draft.keyFilePath)
                    labeledField("Client key (optional)", text: $draft.clientKey)
                }
                HStack {
                    Toggle("Connect without SSL", isOn: $draft.withoutSSL)
                        .toggleStyle(.checkbox)
                    Spacer()
                    Button("Delete…", role: .destructive) { confirmDelete = true }
                    .disabled(!app.devices.contains(where: { $0.id == draft.id }))
                    .help("Remove this TV entry (its pairing key stays in the key file)")
                    Button("Save") {
                        app.upsert(draft)
                        app.showNotice("Device saved")
                    }
                    .keyboardShortcut(.defaultAction)
                    .help("Store these values in the device list")
                    Button("Connect") {
                        app.upsert(draft)
                        app.connect(draft)
                    }
                    .disabled(!draft.isValid)
                    .help("Save and connect now – accept the pairing prompt on the TV if asked")
                }
            }
        }
    }

    // MARK: - network scan

    private var scanSection: some View {
        SectionCard("Scan for TVs",
                    subtitle: "SSDP search + subnet sweep for webOS TVs (3000/3001)",
                    helpTopic: "scan") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Button {
                        app.scanForTVs()
                    } label: {
                        if app.isScanning {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("Scanning…")
                            }
                        } else {
                            Label("Scan for TVs", systemImage: "wifi")
                        }
                    }
                    .disabled(app.isScanning)
                    .help("Search the local network for LG webOS TVs – takes a few seconds")
                    Spacer()
                    if !app.discoveredTVs.isEmpty {
                        Text("\(app.discoveredTVs.count) found")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if !app.discoveredTVs.isEmpty {
                    Divider()
                    ForEach(app.discoveredTVs) { tv in
                        HStack(spacing: 10) {
                            Image(systemName: "tv")
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(tv.name ?? "LG TV")
                                    .font(.callout.weight(.medium))
                                Text(tv.host + (tv.mac.map { " · \($0)" } ?? ""))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                            }
                            Spacer()
                            Text(tv.source)
                                .font(.caption2)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.secondary.opacity(0.15)))
                                .help("How this TV was discovered (ssdp = multicast, tcp = port probe)")
                            Button("Add") {
                                app.addDiscovered(tv)
                            }
                            .controlSize(.small)
                            .help("Create a device entry for \(tv.host) and select it")
                        }
                    }
                }
            }
        }
    }

    // MARK: - settings

    private var settingsSection: some View {
        SectionCard("Application settings", helpTopic: "getting-started") {
            VStack(alignment: .leading, spacing: 10) {
                gridRow {
                    labeledField("Python executable", text: $app.settings.pythonPath)
                    labeledField("Key file path (default)", text: $app.settings.keyFilePath)
                }
                gridRow {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Bridge log level")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Picker("Bridge log level", selection: $app.settings.defaultLogLevel) {
                            ForEach(["DEBUG", "INFO", "WARNING", "ERROR"], id: \.self) {
                                Text($0).tag($0)
                            }
                        }
                        .labelsHidden()
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Bridge status")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        StatusBadge(text: bridgeStatusText, color: bridgeStatusColor)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                HStack {
                    Button("Restart bridge") {
                        app.restartBridge()
                    }
                    .help("Stop and start the Python helper process – required after changing "
                          + "the Python executable")
                    Button("Refresh saved keys") {
                        app.refreshKeys()
                    }
                    .help("List all pairing keys stored in the key file (IP → key)")
                    Spacer()
                    Text("Changes to Python require a bridge restart.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if !app.savedKeys.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Saved pairing keys")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        ForEach(app.savedKeys, id: \.self) { key in
                            Text(key)
                                .font(.system(.caption, design: .monospaced))
                                .textSelection(.enabled)
                        }
                    }
                }
            }
        }
    }

    private var environmentSection: some View {
        SectionCard("Environment", helpTopic: "troubleshooting") {
            VStack(alignment: .leading, spacing: 6) {
                InfoRow(label: "Python", value: app.pythonExecutable)
                InfoRow(label: "bscpylgtv",
                        value: "\(app.libraryVersion)"
                            + (app.calibrationAvailable
                               ? " (calibration enabled)"
                               : " (no calibration – install numpy)"))
                InfoRow(label: "Bridge script", value: app.locateBridgeScript() ?? "not found")
                InfoRow(label: "Key store", value: app.settings.resolvedKeyFilePath)
                if let error = bridgeErrorText {
                    InfoRow(label: "Problem", value: error)
                }
                Text("The app installs the library by itself. To use your own Python, install it with:\n"
                     + "pip install \"bscpylgtv[with_calibration]\"")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
    }

    private var bridgeErrorText: String? {
        if case .failed(let message) = app.bridgeStatus { return message }
        return nil
    }

    private var bridgeStatusText: String {
        switch app.bridgeStatus {
        case .idle: return "Idle"
        case .starting: return "Starting…"
        case .ready: return "Ready"
        case .failed: return "Failed"
        }
    }

    private var bridgeStatusColor: Color {
        switch app.bridgeStatus {
        case .idle: return .gray
        case .starting: return .orange
        case .ready: return .green
        case .failed: return .red
        }
    }

    // MARK: - helpers

    private func gridRow(@ViewBuilder content: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 12) { content() }
    }

    private func labeledField(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField(title, text: text)
                .textFieldStyle(.roundedBorder)
        }
    }

    private func loadDraft() {
        if let id = app.selectedDeviceID, let device = app.devices.first(where: { $0.id == id }),
           draftLoadedID != id {
            draft = device
            draftLoadedID = id
        }
    }
}
