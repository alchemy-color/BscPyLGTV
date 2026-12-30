import SwiftUI

struct PictureView: View {
    @EnvironmentObject private var app: AppState

    private static let fetchKeys = [
        "backlight", "contrast", "brightness", "color", "sharpness",
        "hdrDynamicToneMapping", "truMotionMode", "colorGamut", "mpegNoiseReduction",
        "dynamicContrast", "dynamicColor", "superResolution", "perfectClarity",
        "localDimming", "isfMode", "aspectRatio", "eyeComfortMode", "aiPicture",
    ]
    private static let coreKeys = ["backlight", "contrast", "brightness", "color", "sharpness"]

    private static let sdrModes = ["cinema", "eco", "expert1", "expert2", "filmMaker", "game",
                                   "normal", "personalized", "photo", "sports",
                                   "technicolorExpert", "vivid"]
    private static let hdrModes = ["hdr_cinema", "hdr_game", "hdr_technicolorExpert",
                                   "hdr_filmMaker", "hdr_standard", "hdr_vivid"]
    private static let dvModes = ["dolby_cinema_bright", "dolby_cinema_dark", "dolby_game"]

    @State private var detail: [String: JSONValue] = [:]
    @State private var isLoading = false
    @State private var didLoad = false

    @State private var sliders: [String: Double] = [:]
    @State private var selectedMode = "expert1"
    @State private var useSystemMode = false

    /// Option values by settings key; missing until the TV reports or accepts one.
    @State private var options: [String: String] = [:]
    @State private var dumpText: String?

    @State private var rawCategory = "picture"
    @State private var rawJson = "{\"backlight\": 50}"
    @State private var writeOnlyMode = false

    var body: some View {
        Scrollable {
            VStack(alignment: .leading, spacing: 16) {
                if !app.connectionStatus.isConnected {
                    NotConnectedHint(
                        message: "Connect to a TV to adjust picture settings.",
                        systemImage: "photo"
                    )
                } else {
                    modeSection
                    sliderSection
                    optionsSection
                    rawSection
                }
            }
        }
        .task(id: app.connectionStatus.isConnected) {
            await reload()
        }
        .sheet(isPresented: Binding(get: { dumpText != nil }, set: { if !$0 { dumpText = nil } })) {
            dumpSheet
        }
    }

    private var dumpSheet: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Current TV settings")
                .font(.headline)
            TextEditor(text: .constant(dumpText ?? ""))
                .font(.system(.caption, design: .monospaced))
            HStack {
                Spacer()
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(dumpText ?? "", forType: .string)
                }
                Button("Done") { dumpText = nil }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 640, height: 480)
    }

    // MARK: - picture mode

    private var modeSection: some View {
        SectionCard("Picture mode", subtitle: "Applies to the current input and signal type",
                    helpTopic: "picture") {
            VStack(alignment: .leading, spacing: 10) {
                Picker("Mode", selection: $selectedMode) {
                    if !(Self.sdrModes + Self.hdrModes + Self.dvModes).contains(selectedMode) {
                        Text(selectedMode).tag(selectedMode)
                    }
                    Section("SDR") {
                        ForEach(Self.sdrModes, id: \.self) { Text(FriendlyName.of($0)).tag($0) }
                    }
                    Section("HDR10") {
                        ForEach(Self.hdrModes, id: \.self) { Text(FriendlyName.of($0)).tag($0) }
                    }
                    Section("Dolby Vision") {
                        ForEach(Self.dvModes, id: \.self) { Text(FriendlyName.of($0)).tag($0) }
                    }
                }
                .labelsHidden()

                HStack {
                    if isLoading {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Toggle("Use system picture mode API (webOS 9+)", isOn: $useSystemMode)
                        .toggleStyle(.checkbox)
                    Spacer()
                    Button("Reload settings") {
                        Task { await reload() }
                    }
                    .help("Re-read the current preset from the TV")
                    Button("Show all settings…") {
                        Task { await dumpLiveSettings() }
                    }
                    .help("Fetch the full currentSystemSettings tree from the TV and show it as JSON")
                    Button("Apply mode") {
                        Task {
                            await app.run(
                                useSystemMode ? "set_system_picture_mode" : "set_current_picture_mode",
                                [.string(selectedMode)])
                            await reload()
                        }
                    }
                    .keyboardShortcut(.return, modifiers: .command)
                    .help("Send the selected picture mode to the TV (⌘↩)")
                }
            }
        }
    }

    // MARK: - sliders

    private var sliderSection: some View {
        SectionCard("Levels", subtitle: "Changes are sent when you release the slider",
                    helpTopic: "picture") {
            VStack(spacing: 12) {
                if writeOnlyMode {
                    Text("Live read is not supported on this firmware (webOS 4.x). "
                         + "Values are write-only — the sliders show the last value you sent.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                sliderRow(key: "backlight", title: "Backlight / OLED Light")
                sliderRow(key: "contrast", title: "Contrast")
                sliderRow(key: "brightness", title: "Brightness")
                sliderRow(key: "color", title: "Color")
                sliderRow(key: "sharpness", title: "Sharpness")
            }
        }
    }

    private func sliderRow(key: String, title: String) -> some View {
        SliderRow(
            title: title,
            value: Binding(
                get: { sliders[key] ?? Double(value(for: key)) },
                set: { sliders[key] = $0 }
            ),
            range: 0...100,
            displayValue: "\(sliders[key].map { Int($0) } ?? value(for: key))"
        ) { newValue in
            Task {
                await applySetting(key: key, value: .int(Int(newValue)))
                await reload()
            }
        }
    }

    // MARK: - enumerated options

    private var optionsSection: some View {
        SectionCard("Common options", subtitle: "Applies as soon as you choose",
                    helpTopic: "picture") {
            VStack(spacing: 12) {
                optionPicker("TruMotion", key: "truMotionMode", currentApp: true)
                optionPicker("HDR dynamic tone mapping", key: "hdrDynamicToneMapping")
                optionPicker("Color gamut", key: "colorGamut")
                optionPicker("MPEG noise reduction", key: "mpegNoiseReduction")
            }
        }
    }

    private func optionPicker(_ title: String, key: String, currentApp: Bool? = nil) -> some View {
        let known = Self.optionValues[key] ?? []
        let current = options[key] ?? ""
        return HStack {
            Text(title)
                .frame(width: 220, alignment: .leading)
            // Writes only when the user picks a value, never when a reload changes it.
            Picker(title, selection: Binding(
                get: { current },
                set: { newValue in
                    guard !newValue.isEmpty else { return }
                    options[key] = newValue
                    Task {
                        await applySetting(key: key, value: .string(newValue),
                                           currentApp: currentApp)
                        await reload()
                    }
                }
            )) {
                if !known.contains(current) {
                    Text(current.isEmpty ? "Unknown" : current).tag(current)
                }
                ForEach(known, id: \.self) { Text(FriendlyName.of($0)).tag($0) }
            }
            .labelsHidden()
            .frame(maxWidth: 320)
            Spacer()
        }
    }

    // MARK: - raw settings

    private var rawSection: some View {
        SectionCard("Custom settings",
                    subtitle: "Send a raw set_settings payload – see the available_settings docs",
                    helpTopic: "picture") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    TextField("category", text: $rawCategory)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 160)
                    Text("e.g. picture, aiPicture, other, sound, option")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                TextEditor(text: $rawJson)
                    .font(.system(.body, design: .monospaced))
                    .frame(height: 90)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Color.secondary.opacity(0.3))
                    )
                HStack {
                    Button("Send") {
                        Task { await sendRaw() }
                    }
                    .help("Validate the JSON and send it via set_settings")
                    Spacer()
                    Text("JSON object of settings")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - helpers

    private func value(for key: String) -> Int {
        if let value = detail[key]?.intValue { return value }
        if let value = app.tv.pictureSettings[key]?.intValue { return value }
        if let value = sliders[key] { return Int(value) }
        return 0
    }

    private func applySetting(key: String, value: JSONValue, currentApp: Bool? = nil) async {
        var settings: [String: JSONValue] = [:]
        settings[key] = value
        var args: [JSONValue] = [.string(rawCategoryCategory(for: key)),
                                 .object(settings)]
        if let currentApp {
            args.append(.bool(currentApp))
        }
        await app.run("set_settings", args)
    }

    private func rawCategoryCategory(for key: String) -> String {
        key == "ai_Picture" ? "aiPicture" : "picture"
    }

    private func sendRaw() async {
        let category = rawCategory.trimmingCharacters(in: .whitespaces)
        guard !category.isEmpty else { return }
        guard let data = rawJson.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              JSONSerialization.isValidJSONObject(object),
              let dict = object as? [String: Any] else {
            app.showError("The payload must be a JSON object.")
            return
        }
        var settings: [String: JSONValue] = [:]
        for (key, value) in dict {
            settings[key] = Self.jsonValue(from: value)
        }
        await app.run("set_settings", [.string(category), .object(settings)])
        await reload()
    }

    static func jsonValue(from value: Any) -> JSONValue {
        switch value {
        case is NSNull:
            return .null
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return .bool(number.boolValue)
            }
            if number.doubleValue.rounded() == number.doubleValue {
                return .int(number.intValue)
            }
            return .double(number.doubleValue)
        case let text as String:
            return .string(text)
        case let array as [Any]:
            return .array(array.map { jsonValue(from: $0) })
        case let dict as [String: Any]:
            return .object(dict.mapValues { jsonValue(from: $0) })
        default:
            return .string(String(describing: value))
        }
    }

    private func reload() async {
        guard app.connectionStatus.isConnected else { return }
        isLoading = true
        defer { isLoading = false }

        // pictureMode is set-only via the settings API on most models
        // (errorCode -1000 "Some keys are not allowed"), so fetch it separately.
        var object: [String: JSONValue] = [:]
        do {
            let result = try await app.invokeList(
                "get_picture_settings", [.array(Self.fetchKeys.map { .string($0) })], timeout: 30)
            object = result.objectValue ?? [:]
        } catch {
            // Some models reject individual advanced keys; retry with core keys only.
            do {
                let result = try await app.invokeList(
                    "get_picture_settings", [.array(Self.coreKeys.map { .string($0) })], timeout: 30)
                object = result.objectValue ?? [:]
                app.appendLog("WARNING", "This TV rejected some picture keys; "
                              + "loaded core settings only.")
            } catch {
                // Keep previous values rather than zeroing the sliders.
                if didLoad {
                    app.appendLog("WARNING",
                                  "Reload failed; keeping previous values. "
                                  + ((error as? BridgeFailure)?.shortMessage ?? error.localizedDescription))
                } else {
                    app.showError((error as? BridgeFailure)?.shortMessage ?? error.localizedDescription)
                }
                return
            }
        }
        // Only overwrite detail when we actually got data back.
        if !object.isEmpty {
            detail = object
        }
        // Detect write-only firmware: all keys rejected, no usable values.
        let rejected = object["_rejectedKeys"]?.arrayValue?.compactMap { $0.stringValue } ?? []
        let hasUsableValues = Self.coreKeys.contains { object[$0]?.intValue != nil }
        writeOnlyMode = !hasUsableValues && !rejected.isEmpty
        if writeOnlyMode && !didLoad {
            app.appendLog("INFO",
                          "This firmware does not allow reading picture settings "
                          + "(webOS 4.x GET whitelist). Sliders are write-only.")
        }
        if let mode = await fetchCurrentPictureMode() {
            selectedMode = mode
            detail["pictureMode"] = .string(mode)
        }
        for key in Self.coreKeys {
            if let value = object[key]?.intValue ?? app.tv.pictureSettings[key]?.intValue {
                sliders[key] = Double(value)
            }
        }
        // webOS 4.x fallback: the bridge may return the full category
        // section with different key names; map any integer 0-100 values
        // onto the sliders so the UI still shows live values.
        if object["_fullSection"]?.boolValue == true || object["_fullTree"]?.boolValue == true {
            for (key, value) in object {
                if key.hasPrefix("_") { continue }
                if let intValue = value.intValue, (0...100).contains(intValue),
                   sliders[key] == nil, Self.coreKeys.contains(key) {
                    sliders[key] = Double(intValue)
                }
            }
        }
        for key in Self.optionValues.keys {
            if let value = object[key]?.stringValue { options[key] = value }
        }
        didLoad = true
    }

    private func fetchCurrentPictureMode() async -> String? {
        guard let result = try? await app.invokeList("get_current_system_settings", [], timeout: 30)
        else { return nil }
        let candidates: [JSONValue?] = [
            result["settings"]?["picture"]?["pictureMode"],
            result["settings"]?["pictureMode"],
            result["picture"]?["pictureMode"],
            result["pictureMode"],
        ]
        for case let value? in candidates {
            if let mode = value.stringValue, !mode.isEmpty {
                return mode
            }
        }
        // Some firmwares nest settings per category; search one level deep.
        if let settings = result["settings"]?.objectValue {
            for (_, section) in settings {
                if let mode = section["pictureMode"]?.stringValue, !mode.isEmpty {
                    return mode
                }
            }
        }
        return nil
    }

    private func dumpLiveSettings() async {
        guard app.connectionStatus.isConnected else { return }
        do {
            let result = try await app.invokeList("dump_settings", [], timeout: 60)
            let text = result.prettyJson()
            dumpText = text
            app.appendLog("INFO", "Dumped settings tree (\(text.count) chars)")
        } catch {
            app.showError((error as? BridgeFailure)?.shortMessage ?? error.localizedDescription)
        }
    }

    private static let optionValues = [
        "truMotionMode": ["off", "cinemaClear", "natural", "smooth", "clear", "user"],
        "hdrDynamicToneMapping": ["on", "off", "HGIG"],
        "colorGamut": ["auto", "wide", "native", "off"],
        "mpegNoiseReduction": ["off", "auto", "low", "medium", "high"],
    ]
}
