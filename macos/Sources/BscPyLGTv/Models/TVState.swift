import Foundation

/// Typed accessors over the raw state snapshot pushed by the bridge.
struct TVState: Equatable {
    var raw: JSONValue = .object([:])

    var host: String? { raw["host"]?.stringValue }
    var isSimulated: Bool { raw["simulated"]?.boolValue ?? false }
    var isRegistered: Bool { raw["registered"]?.boolValue ?? false }
    var isConnected: Bool { raw["connected"]?.boolValue ?? false }

    var powerState: String? { raw["power"]?["state"]?.stringValue }
    var isOn: Bool { raw["isOn"]?.boolValue ?? false }
    var isScreenOn: Bool { raw["isScreenOn"]?.boolValue ?? false }

    var currentAppId: String? { raw["currentApp"]?.stringValue }
    /// Name of the running app or input, falling back to its id.
    var currentAppTitle: String? {
        guard let id = currentAppId, !id.isEmpty else { return nil }
        return inputs.first { $0.id == id }?.title
            ?? apps.first { $0.id == id }?.title
            ?? id.replacingOccurrences(of: "com.webos.app.", with: "")
    }
    var volume: Int? { raw["volume"]?.intValue }
    var muted: Bool? { raw["muted"]?.boolValue }
    var soundOutput: String? { raw["soundOutput"]?.stringValue }

    var systemInfo: JSONValue? { raw["systemInfo"] }
    var softwareInfo: JSONValue? { raw["softwareInfo"] }
    var helloInfo: JSONValue? { raw["helloInfo"] }
    var calibrationInfo: JSONValue? { raw["calibrationInfo"] }

    var pictureSettings: [String: JSONValue] {
        raw["pictureSettings"]?.objectValue ?? [:]
    }

    var pictureMode: String? { raw["pictureMode"]?.stringValue }

    var pictureModeDescription: String? {
        guard let mode = pictureMode, !mode.isEmpty else { return nil }
        let format: String
        let lower = mode.lowercased()
        if lower.hasPrefix("hdr") {
            format = "HDR10"
        } else if lower.hasPrefix("dolby") || lower.contains("dv") {
            format = "DV"
        } else if lower.hasPrefix("hlg") {
            format = "HLG"
        } else {
            format = "SDR"
        }
        return "\(mode) · \(format)"
    }

    var model: String? {
        if let model = softwareInfo?["model_name"]?.stringValue { return model }
        if let product = systemInfo?["product_name"]?.stringValue { return product }
        return nil
    }

    var chipset: String? {
        softwareInfo?["model_name"]?.stringValue
    }

    var currentInput: String? {
        if let app = currentAppId, app.hasPrefix("com.webos.app.hdmi") || app.contains("input") {
            return app
        }
        return currentAppId
    }

    struct NamedItem: Identifiable, Equatable {
        let id: String
        let title: String
        let subtitle: String?
        let icon: String?
    }

    var inputs: [NamedItem] {
        guard let object = raw["inputs"]?.objectValue else { return [] }
        return object.sorted { $0.key < $1.key }.compactMap { key, value in
            let id = value["appId"]?.stringValue ?? key
            let label = value["label"]?.stringValue ?? value["title"]?.stringValue ?? key
            let icon = value["icon"]?.stringValue
            let inputId = value["inputId"]?.stringValue
            return NamedItem(id: id, title: label, subtitle: inputId, icon: icon)
        }
    }

    var apps: [NamedItem] {
        guard let object = raw["apps"]?.objectValue else { return [] }
        return object.sorted {
            ($0.value["title"]?.stringValue ?? $0.key).localizedCaseInsensitiveCompare(
                $1.value["title"]?.stringValue ?? $1.key) == .orderedAscending
        }.compactMap { key, value in
            let id = value["id"]?.stringValue ?? key
            let title = value["title"]?.stringValue ?? value["name"]?.stringValue ?? key
            guard !title.isEmpty else { return nil }
            return NamedItem(id: id, title: title, subtitle: id, icon: value["icon"]?.stringValue)
        }
    }

    var channels: [NamedItem] {
        guard let array = raw["channels"]?.arrayValue else { return [] }
        return array.compactMap { value in
            guard let number = value["channelNumber"]?.stringValue ??
                    value["channelNumber"]?.intValue.map({ String($0) }) else { return nil }
            let name = value["channelName"]?.stringValue ?? value["serviceName"]?.stringValue
            return NamedItem(id: value["channelId"]?.stringValue ?? number,
                             title: number, subtitle: name, icon: nil)
        }
    }

    var currentChannelLabel: String? {
        if let number = raw["currentChannel"]?["channelNumber"]?.stringValue { return number }
        if let number = raw["currentChannel"]?["channelNumber"]?.intValue { return String(number) }
        return nil
    }

    func pictureValue(_ key: String) -> JSONValue? {
        pictureSettings[key]
    }

    func pictureInt(_ key: String) -> Int? {
        pictureSettings[key]?.intValue
    }

    func pictureString(_ key: String) -> String? {
        pictureSettings[key]?.stringValue
    }

    var statusLine: String {
        guard isConnected else { return "Disconnected" }
        var parts: [String] = []
        parts.append(isOn ? (powerState ?? "On") : "Off")
        if let app = currentAppTitle {
            parts.append(app)
        }
        if let volume, let muted {
            parts.append(muted ? "Mute (\(volume))" : "Vol \(volume)")
        }
        if let output = soundOutput, !output.isEmpty {
            parts.append(FriendlyName.of(output))
        }
        return parts.joined(separator: " · ")
    }
}
