import SwiftUI
import AppKit

private struct NumberField: View {
    let title: String
    @Binding var text: String
    var width: CGFloat = 78

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            TextField(title, text: $text)
                .textFieldStyle(.roundedBorder)
                .frame(width: width)
                .multilineTextAlignment(.trailing)
        }
    }
}

struct CalibrationView: View {
    private enum Tab: String, CaseIterable {
        case levels = "Levels & info"
        case luts = "LUTs"
        case toneMapping = "Tone mapping"
        case patterns = "Patterns"
        case service = "Service"
    }

    @EnvironmentObject private var app: AppState
    @AppStorage("bscpylgtv.calibrationTab") private var tab = Tab.levels

    private static let sdrModes = ["cinema", "expert1", "expert2", "game",
                                   "technicolorExpert", "filmMaker"]
    private static let hdrModes = ["hdr_cinema", "hdr_game", "hdr_technicolorExpert", "hdr_filmMaker"]
    private static let dvModes = ["dolby_cinema_bright", "dolby_cinema_dark", "dolby_game"]

    private static let wbLabels = ["RG", "GG", "BG", "RC", "GC", "BC"]

    @State private var calMode = "expert1"
    @State private var pendingConfirm: String?
    @State private var pendingAction: (() -> Void)?
    @State private var resultText = ""

    // basic levels
    @State private var oledLight = "39"
    @State private var contrast = "85"
    @State private var brightness = "50"
    @State private var color = "50"

    // tonemap
    @State private var tmLuminance = "760"
    @State private var tmPeak1 = "1000"
    @State private var tmRolloff1 = "75"
    @State private var tmPeak2 = "4000"
    @State private var tmRolloff2 = "60"
    @State private var tmPeak3 = "10000"
    @State private var tmRolloff3 = "50"

    // white balance
    @State private var colorTemp = "warm"
    @State private var wb = ["192", "169", "111", "64", "64", "64"]

    // iTPG
    @State private var patchR = "0"
    @State private var patchG = "0"
    @State private var patchB = "0"
    @State private var patchWinId = "1"
    @State private var patchWidth = "858"
    @State private var patchHeight = "482"
    @State private var patchX = "1491"
    @State private var patchY = "839"
    @State private var gradBarId = "0"
    @State private var gradStride = "240"
    @State private var gradStart = "0"
    @State private var gradStep = "58"

    // misc
    @State private var gamutType = "bt709"
    @State private var doviJson =
        "[{\"picture_mode\": \"dolby_cinema_dark\", \"white_level\": 750, \"primaries\": [0.6796, 0.3187, 0.2595, 0.6849, 0.1448, 0.0494]}]"
    @State private var doviApplyAll = false
    @State private var doviTargetDir = ""

    private var calibrationActive: Bool { app.calibrationMode != nil }

    var body: some View {
        VStack(spacing: 0) {
            sections
            if app.connectionStatus.isConnected && !resultText.isEmpty {
                Divider()
                resultPane
            }
        }
    }

    /// Stays in view below the controls, so a result is visible wherever its button is.
    private var resultPane: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Last result")
                    .font(.headline)
                Spacer()
                Button("Close") { resultText = "" }
                    .controlSize(.small)
            }
            ScrollView {
                Text(resultText)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 96)
        }
        .padding(12)
        .background(Color(NSColor.controlBackgroundColor))
    }

    private var sections: some View {
        Scrollable {
            VStack(alignment: .leading, spacing: 16) {
                warningCard

                if !app.connectionStatus.isConnected {
                    NotConnectedHint(
                        message: "Connect to a TV before running calibration commands.",
                        systemImage: "gauge.with.needle"
                    )
                } else if !app.calibrationAvailable {
                    SectionCard("Calibration support missing") {
                        Text("This Python environment has no numpy, so bscpylgtv runs without "
                             + "calibration functionality. Install it with: pip install "
                             + "bscpylgtv[with_calibration], then restart the bridge "
                             + "in Devices.")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    modeSection
                    Picker("Calibration tools", selection: $tab) {
                        ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    switch tab {
                    case .levels:
                        levelsSection
                        infoSection
                    case .luts:
                        lutSection
                    case .toneMapping:
                        tonemapSection
                        doviSection
                    case .patterns:
                        itpgSection
                    case .service:
                        serviceSection
                    }
                }
            }
        }
        .onAppear {
            if let mode = app.calibrationMode { calMode = mode }
        }
        .confirmationDialog(
            pendingConfirm ?? "Confirm",
            isPresented: Binding(
                get: { pendingConfirm != nil },
                set: { if !$0 { pendingConfirm = nil; pendingAction = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Continue", role: .destructive) {
                let action = pendingAction
                pendingConfirm = nil
                pendingAction = nil
                action?()
            }
            Button("Cancel", role: .cancel) {
                pendingConfirm = nil
                pendingAction = nil
            }
        } message: {
            Text("This changes \(app.activeDevice?.name ?? "the connected TV").")
        }
    }

    // MARK: - cards

    private var warningCard: some View {
        SectionCard(helpTopic: "calibration") {
            Label {
                Text("Calibration data can brick your TV if applied incorrectly. "
                     + "Double-check every value. Commands that rewrite LUTs, factory data "
                     + "or Dolby Vision config require explicit confirmation.")
                    .font(.callout)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
            }
        }
    }

    private var modeSection: some View {
        SectionCard("Calibration mode",
                    subtitle: "All LUT-related commands require an active calibration session",
                    helpTopic: "calibration") {
            VStack(alignment: .leading, spacing: 10) {
                Picker("Picture mode", selection: $calMode) {
                    Section("SDR") {
                        ForEach(Self.sdrModes, id: \.self) { Text($0).tag($0) }
                    }
                    Section("HDR10") {
                        ForEach(Self.hdrModes, id: \.self) { Text($0).tag($0) }
                    }
                    Section("Dolby Vision") {
                        ForEach(Self.dvModes, id: \.self) { Text($0).tag($0) }
                    }
                }
                .labelsHidden()
                .disabled(calibrationActive)

                HStack {
                    StatusBadge(
                        text: calibrationActive ? "Calibration ACTIVE" : "Calibration inactive",
                        color: calibrationActive ? .orange : .gray
                    )
                    Spacer()
                    Button("Start calibration") {
                        let mode = calMode
                        Task {
                            await report("start_calibration") {
                                try await app.startCalibration(mode: mode)
                            }
                        }
                    }
                    .disabled(calibrationActive)
                    .help("Open a calibration session for the selected picture mode")
                    // Always available, so a session left open earlier can be closed.
                    Button("End calibration") {
                        Task {
                            await report("end_calibration") { try await app.endCalibration() }
                        }
                    }
                    .help("Close the calibration session – do this when you are done!")
                }
                Text("Send an HDR10/Dolby Vision signal to the TV first when working on those modes.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var levelsSection: some View {
        SectionCard("Levels (calibration API)", helpTopic: "calibration") {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    NumberField(title: "OLED light", text: $oledLight)
                    NumberField(title: "Contrast", text: $contrast)
                    NumberField(title: "Brightness", text: $brightness)
                    NumberField(title: "Color", text: $color)
                    Spacer()
                }
                HStack {
                    Button("Apply OLED light") { runIntCommand("set_oled_light", "OLED light", oledLight) }
                    Button("Apply contrast") { runIntCommand("set_contrast", "Contrast", contrast) }
                    Button("Apply brightness") { runIntCommand("set_brightness", "Brightness", brightness) }
                    Button("Apply color") { runIntCommand("set_color", "Color", color) }
                    Spacer()
                }
                .controlSize(.small)
            }
        }
    }

    private var lutSection: some View {
        SectionCard("LUTs, bypass & factory data",
                    subtitle: "3D LUT commands need software_info state (enabled by default)",
                    helpTopic: "calibration") {
            VStack(alignment: .leading, spacing: 12) {
                GroupBox("Bypass (DDC reset) / factory reset") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Button("Bypass SDR") {
                                confirm("Upload unity 1D LUT and reset SDR bypass modes?") {
                                    Task { await runResult("set_bypass_modes_sdr", [.bool(true)]) }
                                }
                            }
                            Button("Bypass HDR10") {
                                confirm("Upload unity 3D LUT and reset HDR10 bypass modes?") {
                                    Task { await runResult("set_bypass_modes_hdr10", [.bool(true)]) }
                                }
                            }
                            Button("Bypass DoVi") {
                                confirm("Reset Dolby Vision bypass modes?") {
                                    Task { await runResult("set_bypass_modes_dovi") }
                                }
                            }
                        }
                        HStack {
                            Button("Reset factory SDR") {
                                confirm("Reset factory SDR calibration data?") {
                                    Task { await runResult("reset_factory_data_sdr") }
                                }
                            }
                            Button("Reset factory HDR10") {
                                confirm("Reset factory HDR10 calibration data?") {
                                    Task { await runResult("reset_factory_data_hdr10") }
                                }
                            }
                            Button("Reset factory DoVi") {
                                confirm("Reset factory Dolby Vision calibration data?") {
                                    Task { await runResult("reset_factory_data_dovi") }
                                }
                            }
                        }
                        HStack {
                            Button("Upload unity 1D LUT") {
                                confirm("Replace the TV's current 1D LUT with a unity LUT?") {
                                    Task { await runResult("upload_1d_lut") }
                                }
                            }
                        }
                    }
                    .padding(4)
                    .controlSize(.small)
                }

                GroupBox("File uploads") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Button("Upload 1D LUT (.cal / .1dlut)…") { pickOpenFile { path in
                                confirmUpload("1D LUT", path) {
                                    Task { await runResult("upload_1d_lut_from_file", [.string(path)]) }
                                }
                            } }
                            Button("Upload 3D LUT BT.709…") { pickOpenFile { path in
                                confirmUpload("BT.709 3D LUT", path) {
                                    Task { await runResult("upload_3d_lut_bt709_from_file", [.string(path)], timeout: 300) }
                                }
                            } }
                            Button("Upload 3D LUT BT.2020…") { pickOpenFile { path in
                                confirmUpload("BT.2020 3D LUT", path) {
                                    Task { await runResult("upload_3d_lut_bt2020_from_file", [.string(path)], timeout: 300) }
                                }
                            } }
                        }
                        HStack {
                            Picker("3x3 type", selection: $gamutType) {
                                ForEach(["bt709", "bt2020", "hdr"], id: \.self) { Text($0).tag($0) }
                            }
                            .frame(width: 130)
                            Button("Upload 3x3 gamut from file…") { pickOpenFile { path in
                                let type = gamutType
                                confirmUpload("\(type) 3x3 gamut matrix", path) {
                                    Task {
                                        await runResult("set_3by3_gamut_data_from_file",
                                                        [.string(type), .string(path)])
                                    }
                                }
                            } }
                            Spacer()
                        }
                        HStack {
                            Button("2.2 gamma on") {
                                Task { await runResult("set_1d_en_2_2", [.bool(true)]) }
                            }
                            Button("0.45 gamma on") {
                                Task { await runResult("set_1d_en_0_45", [.bool(true)]) }
                            }
                            Button("1D LUT enable") {
                                Task { await runResult("set_1d_lut_en", [.bool(true)]) }
                            }
                            Button("1D LUT disable") {
                                Task { await runResult("set_1d_lut_en", [.bool(false)]) }
                            }
                            Button("3x3 enable") {
                                Task { await runResult("set_3by3_gamut_en", [.bool(true)]) }
                            }
                        }
                    }
                    .padding(4)
                    .controlSize(.small)
                }

                GroupBox("LUT converter (offline)") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Convert between the TV backup .3dlut format and .cube — no TV connection needed.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack {
                            Button("3DLUT → CUBE…") { pickOpenFile { path in
                                let fallback = (path as NSString).deletingPathExtension + ".cube"
                                pickSaveFile(fallback: (fallback as NSString).lastPathComponent) { out in
                                    Task { await convertLut(path, out, direction: "3dlut_to_cube") }
                                }
                            } }
                            Button("CUBE → 3DLUT…") { pickOpenFile { path in
                                let fallback = (path as NSString).deletingPathExtension + ".3dlut"
                                pickSaveFile(fallback: (fallback as NSString).lastPathComponent) { out in
                                    Task { await convertLut(path, out, direction: "cube_to_3dlut") }
                                }
                            } }
                            Spacer()
                        }
                    }
                    .padding(4)
                    .controlSize(.small)
                }

                GroupBox("Backup (getter interface)") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Button("Backup 1D LUT…") { pickSaveFile(fallback: "backup.1dlut") { path in
                                Task { await runResult("get_1d_lut", [.string(path)], timeout: 120) }
                            } }
                            Button("Backup 3D LUT…") { pickSaveFile(fallback: "backup.3dlut") { path in
                                Task { await runResult("get_3d_lut", [.string(path)], timeout: 120) }
                            } }
                            Button("Backup 3x3 matrix…") { pickSaveFile(fallback: "backup.matrix") { path in
                                Task { await runResult("get_3by3_gamut_data", [.string(path)],
                                                       timeout: 120) }
                            } }
                            Button("Read 3x3 matrix (display)") {
                                Task { await runResult("get_3by3_gamut_data", timeout: 60) }
                            }
                        }
                    }
                    .padding(4)
                    .controlSize(.small)
                }

                GroupBox("Convert files") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("A .cal file keeps only 23 points per color, so it is not a backup. Keep the .1dlut file.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack {
                            Button("1DLUT → .cal…") {
                                pickOpenFile { inPath in
                                    pickSaveFile(fallback: "converted.cal") { outPath in
                                        Task {
                                            await runResult("convert_1dlut_to_cal",
                                                            [.string(inPath), .string(outPath)])
                                        }
                                    }
                                }
                            }
                            Button(".cal → 1DLUT…") {
                                pickOpenFile { inPath in
                                    pickSaveFile(fallback: "converted.1dlut") { outPath in
                                        Task {
                                            await runResult("convert_cal_to_1dlut",
                                                            [.string(inPath), .string(outPath)])
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(4)
                    .controlSize(.small)
                }
            }
        }
    }

    private var tonemapSection: some View {
        SectionCard("HDR10 tone mapping (>= 2019 models)", helpTopic: "calibration") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    NumberField(title: "Luminance", text: $tmLuminance)
                    NumberField(title: "Peak 1", text: $tmPeak1)
                    NumberField(title: "Rolloff 1", text: $tmRolloff1)
                    NumberField(title: "Peak 2", text: $tmPeak2)
                    NumberField(title: "Rolloff 2", text: $tmRolloff2)
                    NumberField(title: "Peak 3", text: $tmPeak3)
                    NumberField(title: "Rolloff 3", text: $tmRolloff3)
                }
                HStack {
                    Button("Upload for \(calMode)") {
                        guard let values = intArgs([
                            ("Luminance", tmLuminance),
                            ("Peak 1", tmPeak1), ("Rolloff 1", tmRolloff1),
                            ("Peak 2", tmPeak2), ("Rolloff 2", tmRolloff2),
                            ("Peak 3", tmPeak3), ("Rolloff 3", tmRolloff3),
                        ]) else { return }
                        let args = [.string(calMode)] + values
                        confirm("Upload custom tonemapping parameters for '\(calMode)'?") {
                            Task { await runResult("set_tonemap_params", args, timeout: 60) }
                        }
                    }
                    Button("Restore factory") {
                        confirm("Restore factory tonemapping parameters for '\(calMode)'?") {
                            Task {
                                await runResult("set_tonemap_params",
                                                [.string(calMode), .array([])], timeout: 60)
                            }
                        }
                    }
                    if !Self.hdrModes.contains(calMode) {
                        Text("Choose an HDR10 picture mode at the top first.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .controlSize(.small)
                .disabled(!Self.hdrModes.contains(calMode))
            }
        }
    }

    private var doviSection: some View {
        SectionCard("Dolby Vision config (USB upload file)", helpTopic: "calibration") {
            VStack(alignment: .leading, spacing: 8) {
                TextEditor(text: $doviJson)
                    .font(.system(.body, design: .monospaced))
                    .frame(height: 84)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
                HStack {
                    Toggle("Apply to all DoVi modes", isOn: $doviApplyAll)
                        .toggleStyle(.checkbox)
                    Button("Choose target folder…") {
                        let panel = NSOpenPanel()
                        panel.canChooseFiles = false
                        panel.canChooseDirectories = true
                        panel.allowsMultipleSelection = false
                        if panel.runModal() == .OK, let url = panel.url {
                            doviTargetDir = url.path
                        }
                    }
                    Text(doviTargetDir.isEmpty ? "No folder chosen" : doviTargetDir)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                HStack {
                    Button("Write config file") {
                        Task { await writeDoviConfig() }
                    }
                    .disabled(doviTargetDir.isEmpty)
                    .help("Save the config file in the chosen folder – nothing is sent to the TV")
                    Button("Upload DoVi config to TV") {
                        confirm("Upload Dolby Vision config via calibration API? (not recommended on >= 2020 models)") {
                            Task {
                                await runResult("set_dolby_vision_config_data",
                                                [.string(calMode)], timeout: 60)
                            }
                        }
                    }
                    Button("Apply from USB") {
                        confirm("Apply the Dolby Vision config file from USB to the TV?") {
                            Task { await runResult("set_usb_dolby_vision_config", [.string("Update")]) }
                        }
                    }
                    Spacer()
                }
                .controlSize(.small)
            }
        }
    }

    private var itpgSection: some View {
        SectionCard("Internal test pattern generator (>= 2019 models)", helpTopic: "calibration") {
            VStack(alignment: .leading, spacing: 12) {
                GroupBox("Patch window (10-bit full range 0-1023)") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            NumberField(title: "R", text: $patchR, width: 60)
                            NumberField(title: "G", text: $patchG, width: 60)
                            NumberField(title: "B", text: $patchB, width: 60)
                            NumberField(title: "Window ID", text: $patchWinId, width: 70)
                            NumberField(title: "Width", text: $patchWidth)
                            NumberField(title: "Height", text: $patchHeight)
                            NumberField(title: "X", text: $patchX)
                            NumberField(title: "Y", text: $patchY)
                        }
                        HStack {
                            Button("Set patch window") {
                                guard let args = intArgs([
                                    ("R", patchR), ("G", patchG), ("B", patchB),
                                    ("Window ID", patchWinId),
                                    ("Width", patchWidth), ("Height", patchHeight),
                                    ("X", patchX), ("Y", patchY),
                                ]) else { return }
                                Task { await runResult("set_itpg_patch_window", args) }
                            }
                            Button("Show 1 patch") {
                                Task { await runResult("toggle_itpg", [.bool(true), .int(1)]) }
                            }
                            Button("Show 2 patches") {
                                Task { await runResult("toggle_itpg", [.bool(true), .int(2)]) }
                            }
                            Button("Disable") {
                                Task { await runResult("toggle_itpg", [.bool(false), .int(0)]) }
                            }
                        }
                        .controlSize(.small)
                    }
                    .padding(4)
                }

                GroupBox("Gradation window") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            NumberField(title: "Bar ID (0-3)", text: $gradBarId, width: 76)
                            NumberField(title: "Stride", text: $gradStride)
                            NumberField(title: "Start value", text: $gradStart)
                            NumberField(title: "Step", text: $gradStep)
                        }
                        HStack {
                            Button("Set vertical gradation") {
                                guard let v = intArgs([
                                    ("Bar ID", gradBarId), ("Stride", gradStride),
                                    ("Start value", gradStart), ("Step", gradStep),
                                ]) else { return }
                                let args = [v[0], v[1], v[2], v[2], v[2], v[3], v[3], v[3]]
                                Task { await runResult("set_itpg_gradation_window", args) }
                            }
                            Button("Show gradation") {
                                Task { await runResult("toggle_itpg", [.bool(true), .int(1), .int(1)]) }
                            }
                            Button("Disable") {
                                Task { await runResult("toggle_itpg", [.bool(false), .int(0)]) }
                            }
                        }
                        .controlSize(.small)
                    }
                    .padding(4)
                }
            }
        }
    }

    private var serviceSection: some View {
        SectionCard("Service menu & advanced", helpTopic: "calibration") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Button("In-Start menu") {
                        confirm("Launch the In-Start service menu?") {
                            Task {
                                await app.runQuietly("launch_app_with_params", [
                                    "com.webos.app.factorywin",
                                    ["id": "executeFactory", "irKey": "inStart"],
                                ])
                            }
                        }
                    }
                    Button("Ez-Adjust menu") {
                        confirm("Launch the Ez-Adjust service menu?") {
                            Task {
                                await app.runQuietly("launch_app_with_params", [
                                    "com.webos.app.factorywin",
                                    ["id": "executeFactory", "irKey": "ezAdjust"],
                                ])
                            }
                        }
                    }
                    Button("Enable full service menu") {
                        confirm("Enable the full service menu?") {
                            Task { await runResult("set_settings", ["other", ["svcMenuFlag": false]]) }
                        }
                    }
                }
                .controlSize(.small)

                HStack(spacing: 10) {
                    protectionButtons("TPC", "Temporal Peak Control", algo: "tpc")
                    protectionButtons("GSR", "Global Stress Reduction", algo: "gsr")
                    Spacer()
                }
                .controlSize(.small)

                GroupBox("Ez-Adjust white balance (0-255)") {
                    HStack(spacing: 8) {
                        Picker("Color temp", selection: $colorTemp) {
                            ForEach(["cool", "medium", "warm"], id: \.self) { Text($0).tag($0) }
                        }
                        .frame(width: 180)
                        ForEach(0..<6, id: \.self) { index in
                            NumberField(title: Self.wbLabels[index],
                                        text: $wb[index], width: 62)
                        }
                        Button("Apply") {
                            guard let values = intArgs(Array(zip(Self.wbLabels, wb))) else { return }
                            let args = [.string(colorTemp)] + values
                            confirm("Write white balance gains/offsets to the service menu?") {
                                Task { await runResult("set_sm_white_balance", args) }
                            }
                        }
                        .controlSize(.small)
                    }
                    .padding(4)
                }

                HStack {
                    Button("Turn screen off") {
                        Task { await app.runQuietly("turn_screen_off") }
                    }
                    Button("Turn screen on") {
                        Task { await app.runQuietly("turn_screen_on") }
                    }
                    Button("Show screen saver") {
                        Task { await app.runQuietly("launch_app", ["com.webos.app.screensaver"]) }
                    }
                    Spacer()
                }
                .controlSize(.small)
            }
        }
    }

    @ViewBuilder
    private func protectionButtons(_ short: String, _ name: String, algo: String) -> some View {
        Button("\(short) on") {
            Task { await runResult("enable_tpc_or_gsr", [.string(algo), true]) }
        }
        .help("Turn \(name) on")
        Button("\(short) off") {
            confirm("Turn off \(name)? It helps protect the panel from burn-in.") {
                Task { await runResult("enable_tpc_or_gsr", [.string(algo), false]) }
            }
        }
        .help("Turn \(name) off – asks for confirmation")
    }

    private var infoSection: some View {
        SectionCard("Calibration info", helpTopic: "calibration") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Button("Read calibration info") {
                        Task { await runResult("get_calibration_info", timeout: 60) }
                    }
                    .help("Query chip/model/calibration capabilities of the connected TV")
                    Button("Read software info") {
                        Task { await runResult("get_software_info") }
                    }
                    Spacer()
                }
                .controlSize(.small)
            }
        }
    }

    // MARK: - helpers

    /// Parse whole-number fields. Reports the first invalid one and returns nil,
    /// so a typo is never sent to the TV as 0.
    private func intArgs(_ fields: [(String, String)]) -> [JSONValue]? {
        var values: [JSONValue] = []
        for (name, text) in fields {
            guard let value = Int(text.trimmingCharacters(in: .whitespaces)) else {
                app.showError("\(name) must be a whole number (got \"\(text)\"). Nothing was sent.")
                return nil
            }
            values.append(.int(value))
        }
        return values
    }

    private func confirmUpload(_ kind: String, _ path: String, action: @escaping () -> Void) {
        confirm("Upload \((path as NSString).lastPathComponent) as the TV's \(kind)?", action: action)
    }

    private func confirm(_ message: String, action: @escaping () -> Void) {
        pendingConfirm = message
        pendingAction = action
    }

    private func runIntCommand(_ command: String, _ name: String, _ text: String) {
        guard let args = intArgs([(name, text)]) else { return }
        Task { await runResult(command, args) }
    }

    private func runResult(_ command: String, _ args: [JSONValue] = [],
                           timeout: TimeInterval = 60) async {
        await report(command) {
            try await app.invokeList(command, args, timeout: timeout)
        }
    }

    /// Run a request and show its result or error in the result pane.
    private func report(_ command: String,
                        _ request: () async throws -> JSONValue) async {
        do {
            let result = try await request()
            if result.isNull {
                resultText = "\(command): OK"
            } else {
                let json = result.prettyJson()
                resultText = "\(command):\n\(json.isEmpty ? String(describing: result) : json)"
            }
        } catch {
            let message = (error as? BridgeFailure)?.shortMessage ?? error.localizedDescription
            resultText = "\(command) FAILED: \(message)"
            app.showError(message)
        }
    }

    private func convertLut(_ input: String, _ output: String, direction: String) async {
        let command = "convert_lut (\(direction))"
        do {
            let result = try await app.convertLut(input: input, output: output,
                                                  direction: direction)
            let size = result["size"]?.intValue ?? 0
            resultText = "\(command): \(size)x\(size)x\(size) → \(output)"
        } catch {
            let message = (error as? BridgeFailure)?.shortMessage ?? error.localizedDescription
            resultText = "\(command) FAILED: \(message)"
            app.showError(message)
        }
    }

    private func writeDoviConfig() async {
        guard let data = doviJson.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data),
              let array = parsed as? [Any] else {
            app.showError("The Dolby Vision payload must be a JSON array.")
            return
        }
        var values: [JSONValue] = []
        for element in array {
            values.append(PictureView.jsonValue(from: element))
        }
        let args: [JSONValue] = [.array(values), .bool(doviApplyAll), .string(doviTargetDir)]
        await runResult("write_dolby_vision_config_file", args, timeout: 60)
    }

    private func pickOpenFile(completion: @escaping (String) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            completion(url.path)
        }
    }

    private func pickSaveFile(fallback: String, completion: @escaping (String) -> Void) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = fallback
        if panel.runModal() == .OK, let url = panel.url {
            completion(url.path)
        }
    }
}
