import SwiftUI

struct InputsView: View {
    @EnvironmentObject private var app: AppState

    @State private var customInputId = ""
    @State private var hdmiPort = "HDMI_1"
    @State private var hdmiIcon = "pc"
    @State private var searchText = ""

    private let hdmiPorts = ["HDMI_1", "HDMI_2", "HDMI_3", "HDMI_4"]
    private let hdmiIcons = ["HDMI_1", "satellite", "settopbox", "dvd", "bluray", "hometheater",
                             "gameconsole", "streamingbox", "camera", "mobile", "pc"]
    private let hdmiLabels = ["HDMI 1", "Satellite", "Set-Top Box", "DVD Player", "Blu-Ray Player",
                              "Home Theatre", "Game Console", "Streaming Box", "Camera",
                              "Mobile Device", "PC"]

    var body: some View {
        Scrollable {
            VStack(alignment: .leading, spacing: 16) {
                if !app.connectionStatus.isConnected {
                    EmptyHint(
                        title: "Not connected",
                        message: "Connect to a TV to browse and switch inputs.",
                        systemImage: "input"
                    )
                    .frame(height: 240)
                } else {
                    inputsSection
                    customInputSection
                    hdmiInfoSection
                    channelsSection
                }
            }
        }
    }

    private var inputsSection: some View {
        SectionCard("Inputs", subtitle: "Switch the active source", helpTopic: "inputs") {
            if app.tv.inputs.isEmpty {
                Text("The TV reported no inputs.")
                    .foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 10)], spacing: 10) {
                    ForEach(app.tv.inputs) { input in
                        let active = app.tv.currentAppId == input.id
                        Button {
                            Task { await switchTo(input) }
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Label(input.title, systemImage: iconName(for: input))
                                    .labelStyle(.titleAndIcon)
                                    .lineLimit(1)
                                if let subtitle = input.subtitle {
                                    Text(subtitle)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                        }
                        .buttonStyle(.bordered)
                        .tint(active ? .accentColor : nil)
                        .help("Switch the TV to \(input.title)")
                    }
                }
            }

            HStack {
                Button {
                    Task { await app.runQuietly("input_button") }
                } label: {
                    Label("Show input picker on TV", systemImage: "tv")
                }
                .help("Open the TV’s own on-screen input picker")
                Spacer()
                if let current = app.tv.currentAppId {
                    Text("Current: \(current)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
        }
    }

    private var customInputSection: some View {
        SectionCard("Direct input switch",
                    subtitle: "inputId values e.g. HDMI_1, HDMI_2, atv, av1, comp1, hdmi2…",
                    helpTopic: "inputs") {
            HStack {
                TextField("inputId", text: $customInputId)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 240)
                Button("Switch") {
                    let value = customInputId.trimmingCharacters(in: .whitespaces)
                    guard !value.isEmpty else { return }
                    Task { await app.run("set_input", [.string(value)]) }
                }
                .disabled(customInputId.trimmingCharacters(in: .whitespaces).isEmpty)
                .help("Send system.switchInput with exactly this inputId")
            }
        }
    }

    private var hdmiInfoSection: some View {
        SectionCard("HDMI device info",
                    subtitle: "Switch an HDMI port between PC and Home Theatre mode",
                    helpTopic: "inputs") {
            HStack(spacing: 10) {
                Picker("Port", selection: $hdmiPort) {
                    ForEach(hdmiPorts, id: \.self) { Text($0) }
                }
                .frame(width: 130)
                Picker("Type", selection: $hdmiIcon) {
                    ForEach(Array(zip(hdmiIcons, hdmiLabels)), id: \.0) { icon, label in
                        Text(label).tag(icon)
                    }
                }
                .frame(maxWidth: 220)
                Button("Apply") {
                    let index = hdmiIcons.firstIndex(of: hdmiIcon) ?? 0
                    let label = hdmiLabels.indices.contains(index) ? hdmiLabels[index] : hdmiIcon
                    Task {
                        await app.run("set_device_info",
                                      [.string(hdmiPort), .string(hdmiIcon), .string(label)])
                    }
                }
            }
            Text("PC mode icon: pick \"PC\"; Home Theatre mode: pick \"Home Theatre\".")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var channelsSection: some View {
        let channels = app.tv.channels
        if !channels.isEmpty {
            SectionCard("Live TV channels",
                        subtitle: "Current: \(app.tv.currentChannelLabel ?? "—")",
                        helpTopic: "inputs") {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(channels) { channel in
                            Button {
                                Task {
                                    await app.run("set_channel", [.string(channel.id)])
                                }
                            } label: {
                                VStack(spacing: 2) {
                                    Text(channel.title)
                                        .font(.callout.weight(.semibold))
                                    if let subtitle = channel.subtitle {
                                        Text(subtitle)
                                            .font(.caption2)
                                            .lineLimit(1)
                                    }
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
                HStack(spacing: 10) {
                    Button("Channel +") { app.press("CHANNELUP") }
                        .help("Next channel")
                    Button("Channel −") { app.press("CHANNELDOWN") }
                        .help("Previous channel")
                }
            }
        }
    }

    private func switchTo(_ input: TVState.NamedItem) async {
        let inputId = Self.inputId(for: input)
        await app.run("set_input", [.string(inputId)])
    }

    static func inputId(for input: TVState.NamedItem) -> String {
        if let explicit = input.subtitle, !explicit.isEmpty {
            return explicit
        }
        let appId = input.id
        let suffix = appId.replacingOccurrences(of: "com.webos.app.", with: "")
        if let match = suffix.range(of: "^hdmi[1-4]$", options: .regularExpression) {
            let digits = suffix[match].dropFirst(4)
            return "HDMI_\(digits)"
        }
        return suffix.uppercased()
    }

    private func iconName(for input: TVState.NamedItem) -> String {
        let id = input.id.lowercased()
        if id.contains("hdmi") { return "hdmi.port" }
        if id.contains("tv") || id.contains("livetv") { return "antenna.radiowaves.left.and.right" }
        if id.contains("av") || id.contains("comp") { return "video" }
        if id.contains("pc") || id.contains("rgb") { return "desktopcomputer" }
        return "input"
    }
}
