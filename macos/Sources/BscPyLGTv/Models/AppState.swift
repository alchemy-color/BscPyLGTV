import Foundation
import SwiftUI

struct DiscoveredTV: Identifiable, Equatable {
    let host: String
    let name: String?
    let source: String
    let mac: String?

    var id: String { host }
    var displayName: String { (name?.isEmpty ?? true) ? host : "\(name!) · \(host)" }
}

@MainActor
final class AppState: ObservableObject {
    enum BridgeStatus: Equatable {
        case idle
        case starting
        case ready
        case failed(String)

        var isReady: Bool {
            if case .ready = self { return true }
            return false
        }
    }

    enum ConnectionStatus: Equatable {
        case disconnected
        case connecting
        case connected
        case failed(String)

        var isConnected: Bool {
            if case .connected = self { return true }
            return false
        }

        var label: String {
            switch self {
            case .disconnected: return "Disconnected"
            case .connecting: return "Connecting…"
            case .connected: return "Connected"
            case .failed(let message): return "Error: \(message)"
            }
        }
    }

    // MARK: - persisted state

    @Published var settings: AppSettings {
        didSet { persistSettings() }
    }
    @Published var devices: [Device] {
        didSet { persistDevices() }
    }
    @Published var selectedDeviceID: UUID? {
        didSet { UserDefaults.standard.set(selectedDeviceID?.uuidString, forKey: Keys.selection) }
    }

    // MARK: - live state

    @Published var bridgeStatus: BridgeStatus = .idle
    @Published var connectionStatus: ConnectionStatus = .disconnected {
        didSet {
            if !connectionStatus.isConnected { calibrationMode = nil }
        }
    }
    /// Picture mode of the open calibration session, nil when none is known.
    /// Kept here because views are recreated when the sidebar selection changes.
    @Published private(set) var calibrationMode: String?
    @Published var environment: JSONValue?
    @Published var tv = TVState()
    @Published var logs: [LogEntry] = []
    @Published var lastError: String?
    @Published var notice: String?
    @Published var pinPrompt: String?
    @Published var savedKeys: [String] = []
    @Published var isBusy = false
    @Published var discoveredTVs: [DiscoveredTV] = []
    @Published var isScanning = false
    @Published var requestedHelp: String?

    private var connectedDeviceID: UUID?
    private var pinSessionActive = false
    private var bridge: BridgeProcess?
    private var isStoppingBridge = false
    private var isProvisioning = false
    private var didAutoProvision = false
    private var autoPythonPath: String?

    /// Python used for the bridge: auto-provisioned venv > env override > settings.
    var effectivePythonPath: String {
        autoPythonPath ?? settings.resolvedPythonPath
    }

    private enum Keys {
        static let settings = "bscpylgtv.settings"
        static let devices = "bscpylgtv.devices"
        static let selection = "bscpylgtv.selectedDevice"
    }

    init() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: Keys.settings),
           let value = try? JSONDecoder().decode(AppSettings.self, from: data) {
            settings = value
        } else {
            settings = AppSettings()
        }
        if let data = defaults.data(forKey: Keys.devices),
           let value = try? JSONDecoder().decode([Device].self, from: data) {
            devices = value
        } else {
            devices = [Device(name: "Living Room TV", host: "")]
        }
        selectedDeviceID = defaults.string(forKey: Keys.selection).flatMap(UUID.init)
        if selectedDeviceID == nil {
            selectedDeviceID = devices.first?.id
        }
    }

    // MARK: - derived

    var selectedDevice: Device? {
        devices.first { $0.id == selectedDeviceID }
    }

    /// The TV that commands go to: the connected one, which can differ from the selection.
    var activeDevice: Device? {
        connectionStatus.isConnected
            ? devices.first { $0.id == connectedDeviceID } ?? selectedDevice
            : selectedDevice
    }

    var calibrationAvailable: Bool {
        environment?["calibration"]?.boolValue ?? false
    }

    var libraryVersion: String {
        environment?["libraryVersion"]?.stringValue ?? "unknown"
    }

    var pythonExecutable: String {
        environment?["pythonExecutable"]?.stringValue ?? effectivePythonPath
    }

    // MARK: - persistence

    private func persistSettings() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: Keys.settings)
        }
    }

    private func persistDevices() {
        if let data = try? JSONEncoder().encode(devices) {
            UserDefaults.standard.set(data, forKey: Keys.devices)
        }
        if let id = selectedDeviceID, !devices.contains(where: { $0.id == id }) {
            selectedDeviceID = devices.first?.id
        }
    }

    // MARK: - logging

    func appendLog(_ level: String, _ message: String) {
        let entry = LogEntry(date: Date(), level: level, message: message)
        logs.append(entry)
        if logs.count > 1000 {
            logs.removeFirst(logs.count - 1000)
        }
        if ProcessInfo.processInfo.environment["BSCPYLGTV_DEBUG"] != nil {
            FileHandle.standardError.write(Data("[\(level)] \(message)\n".utf8))
        }
    }

    func clearLogs() {
        logs.removeAll()
    }

    func showError(_ message: String) {
        lastError = message
        appendLog("ERROR", message)
    }

    func showNotice(_ message: String) {
        notice = message
    }

    // MARK: - bridge lifecycle

    func locateBridgeScript() -> String? {
        let fm = FileManager.default
        if let override = ProcessInfo.processInfo.environment["BSCPYLGTV_BRIDGE"],
           fm.fileExists(atPath: override) {
            return override
        }
        if let bundled = Bundle.main.url(forResource: "bridge", withExtension: "py") {
            return bundled.path
        }
        var directory = Bundle.main.executableURL?.deletingLastPathComponent()
        for _ in 0..<6 {
            guard let dir = directory else { break }
            let candidate = dir.appendingPathComponent("Bridge/bridge.py").path
            if fm.fileExists(atPath: candidate) {
                return candidate
            }
            directory = dir.deletingLastPathComponent()
        }
        let cwd = fm.currentDirectoryPath
        for candidate in ["Bridge/bridge.py", "macos/Bridge/bridge.py"] {
            let path = (cwd as NSString).appendingPathComponent(candidate)
            if fm.fileExists(atPath: path) {
                return path
            }
        }
        return nil
    }

    func startBridge() {
        guard bridgeStatus == .idle || bridgeStatus == .starting || isFailedState else { return }
        guard !isProvisioning else { return }
        guard let script = locateBridgeScript() else {
            bridgeStatus = .failed("bridge.py not found (set BSCPYLGTV_BRIDGE)")
            return
        }

        let python = effectivePythonPath
        if !PythonProvisioner.hasDependencies(python) {
            if didAutoProvision {
                bridgeStatus = .failed("bscpylgtv is not importable for \(python)")
                appendLog("ERROR", "bscpylgtv/numpy still not importable for \(python)")
                appendLog("HINT", "Point Devices → Python executable at a Python that has them, "
                            + "or install manually: \(python) -m pip install bscpylgtv numpy")
                return
            }
            provisionAndRestart(reason: "bscpylgtv is not installed for \(python)")
            return
        }

        isStoppingBridge = false
        bridgeStatus = .starting
        appendLog("INFO", "Starting bridge with \(python)")

        let process = BridgeProcess(
            onEvent: { [weak self] event, data in
                Task { @MainActor in
                    self?.handleBridgeEvent(event, data)
                }
            },
            onLog: { [weak self] level, message in
                Task { @MainActor in
                    self?.appendLog(level, message)
                }
            },
            onStderr: { [weak self] line in
                Task { @MainActor in
                    self?.appendLog("WARNING", line)
                }
            },
            onExit: { [weak self] code in
                Task { @MainActor in
                    self?.handleBridgeExit(code)
                }
            }
        )

        var env: [String: String] = [
            "BSCPYLGTV_LOG_LEVEL": settings.defaultLogLevel,
        ]
        let keyPath = settings.resolvedKeyFilePath
        if !keyPath.isEmpty {
            env["BSCPYLGTV_KEY_FILE"] = keyPath
        }

        do {
            try process.start(
                python: python,
                bridgeScript: script,
                environment: env,
                currentDirectory: (script as NSString).deletingLastPathComponent
            )
            bridge = process
        } catch {
            bridgeStatus = .failed(error.localizedDescription)
            appendLog("ERROR", error.localizedDescription)
            appendLog("HINT", "Set an absolute path in Devices → Application settings → "
                        + "Python executable, e.g. /Library/Frameworks/Python.framework/"
                        + "Versions/3.14/bin/python3, then click Restart bridge.")
            return
        }

        Task {
            var lastError: Error?
            for attempt in 1...2 {
                do {
                    let info = try await process.request("hello", timeout: 45)
                    environment = info
                    bridgeStatus = .ready
                    if ProcessInfo.processInfo.environment["BSCPYLGTV_PYTHON"] == nil,
                       settings.pythonPath != self.effectivePythonPath {
                        settings.pythonPath = self.effectivePythonPath
                    }
                    appendLog("INFO", "Bridge ready (bscpylgtv \(info["libraryVersion"]?.stringValue ?? "?"))")
                    return
                } catch {
                    lastError = error
                    if case .timeout = (error as? BridgeFailure) ?? .notRunning, attempt == 1 {
                        appendLog("WARNING", "Bridge did not answer 'hello' – retrying once…")
                        continue
                    }
                    break
                }
            }
            if case .starting = bridgeStatus {
                let message = (lastError as? BridgeFailure)?.shortMessage
                    ?? lastError?.localizedDescription ?? "Bridge startup failed"
                bridgeStatus = .failed(message)
                appendLog("ERROR", message)
            }
        }
    }

    private func provisionAndRestart(reason: String) {
        guard !isProvisioning else { return }
        isProvisioning = true
        didAutoProvision = true
        bridgeStatus = .starting
        appendLog("INFO", "Setting up required components – \(reason)")
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let python = try PythonProvisioner.provision { level, line in
                    Task { @MainActor [weak self] in
                        self?.appendLog(level, line)
                    }
                }
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.autoPythonPath = python
                    self.settings.pythonPath = python
                    self.isProvisioning = false
                    self.appendLog("INFO", "Using Python at \(python)")
                    self.bridgeStatus = .idle
                    self.startBridge()
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.isProvisioning = false
                    let message = error.localizedDescription
                    self.bridgeStatus = .failed(message)
                    self.appendLog("ERROR", "Automatic setup failed: \(message)")
                    self.appendLog("HINT", "Install manually with any Python that has pip: "
                                + "python3 -m pip install bscpylgtv numpy, then set "
                                + "Devices → Python executable and click Restart bridge.")
                }
            }
        }
    }

    private var isFailedState: Bool {
        if case .failed = bridgeStatus { return true }
        return false
    }

    func restartBridge() {
        stopBridge()
        didAutoProvision = false
        bridgeStatus = .idle
        startBridge()
    }

    func stopBridge() {
        isStoppingBridge = true
        bridge?.stop()
        bridge = nil
        bridgeStatus = .idle
        connectionStatus = .disconnected
        tv = TVState()
    }

    private func handleBridgeExit(_ code: Int32) {
        bridge = nil
        guard !isStoppingBridge else { return }
        if case .ready = bridgeStatus {
            bridgeStatus = .failed("Bridge exited (code \(code))")
            connectionStatus = .disconnected
            showError("The Python bridge exited unexpectedly (code \(code)).")
        } else if case .starting = bridgeStatus {
            if code == 3 {
                if !didAutoProvision {
                    provisionAndRestart(reason: "bscpylgtv is not installed for \(effectivePythonPath)")
                } else {
                    bridgeStatus = .failed("bscpylgtv is still not importable after setup")
                }
            } else {
                bridgeStatus = .failed("Bridge exited before startup (code \(code))")
            }
        }
    }

    private func handleBridgeEvent(_ event: String, _ data: JSONValue) {
        switch event {
        case "boot":
            if data["ok"]?.boolValue == false {
                let message = data["error"]?.stringValue ?? "Bridge failed to start"
                bridgeStatus = .failed(message)
                showError(message)
            } else if case .starting = bridgeStatus {
                environment = data
            }
        case "state":
            tv.raw = data
        case "connected":
            connectionStatus = .connected
            if let host = data["host"]?.stringValue {
                appendLog("INFO", "Connected to \(host)")
            }
        case "disconnected":
            if case .connecting = connectionStatus {
                break
            }
            connectionStatus = .disconnected
            appendLog("INFO", "Disconnected")
        case "pin_required":
            pinSessionActive = true
            pinPrompt = data["prompt"]?.stringValue ?? "Enter the PIN shown on the TV"
        case "log":
            let level = data["level"]?.stringValue ?? "INFO"
            let message = data["message"]?.stringValue ?? ""
            appendLog(level, message)
        default:
            appendLog("DEBUG", "Event '\(event)': \(data.prettyJson())")
        }
    }

    // MARK: - requests

    private func ensureBridge() throws -> BridgeProcess {
        guard bridgeStatus.isReady, let bridge else {
            throw BridgeFailure.startFailed("The bridge is not ready.")
        }
        return bridge
    }

    func request(_ method: String, params: JSONValue? = nil,
                 timeout: TimeInterval = 30) async throws -> JSONValue {
        let bridge = try ensureBridge()
        return try await bridge.request(method, params: params, timeout: timeout)
    }

    @discardableResult
    func invokeList(_ method: String, _ args: [JSONValue],
                    timeout: TimeInterval = 60) async throws -> JSONValue {
        let bridge = try ensureBridge()
        let params = JSONValue.object([
            "func": .string(method),
            "args": .array(args),
        ])
        return try await bridge.request("invoke", params: params, timeout: timeout)
    }

    @discardableResult
    func invoke(_ method: String, _ args: JSONValue...) async throws -> JSONValue {
        try await invokeList(method, args)
    }

    /// Convert a 3D LUT file between the TV backup (.3dlut) and .cube formats.
    /// Works offline — no TV connection required.
    func convertLut(input: String, output: String, direction: String,
                    timeout: TimeInterval = 120) async throws -> JSONValue {
        let bridge = try ensureBridge()
        let params = JSONValue.object([
            "inputPath": .string(input),
            "outputPath": .string(output),
            "direction": .string(direction),
        ])
        return try await bridge.request("convert_lut", params: params, timeout: timeout)
    }

    /// Fire-and-forget invocation that surfaces errors in the UI.
    func run(_ method: String, _ args: [JSONValue] = [], timeout: TimeInterval = 60,
             successMessage: String? = nil) async {
        do {
            let result = try await invokeList(method, args, timeout: timeout)
            if let successMessage {
                showNotice(successMessage)
            } else if let text = result.stringValue, !text.isEmpty {
                showNotice(text)
            }
        } catch {
            showError((error as? BridgeFailure)?.shortMessage ?? error.localizedDescription)
        }
    }

    func runQuietly(_ method: String, _ args: [JSONValue] = [], timeout: TimeInterval = 60) async {
        do {
            _ = try await invokeList(method, args, timeout: timeout)
        } catch {
            showError((error as? BridgeFailure)?.shortMessage ?? error.localizedDescription)
        }
    }

    // MARK: - calibration session

    func startCalibration(mode: String) async throws -> JSONValue {
        let result = try await invokeList("start_calibration", [.string(mode)])
        if connectionStatus.isConnected { calibrationMode = mode }
        return result
    }

    /// The session stays marked active if the TV does not confirm the end.
    func endCalibration() async throws -> JSONValue {
        let result = try await invokeList("end_calibration", [])
        calibrationMode = nil
        return result
    }

    // MARK: - connection

    func connect(_ device: Device? = nil) {
        if let device {
            selectedDeviceID = device.id
        }
        guard let target = selectedDevice, target.isValid else {
            showError("Choose a TV with a valid host first.")
            return
        }
        if !bridgeStatus.isReady {
            startBridge()
        }
        connectedDeviceID = target.id
        connectionStatus = .connecting
        Task {
            do {
                var waited = 0
                while bridgeStatus == .starting && waited < 100 {
                    try await Task.sleep(nanoseconds: 100_000_000)
                    waited += 1
                }
                guard bridgeStatus.isReady else {
                    if case .failed(let message) = bridgeStatus {
                        throw BridgeFailure.startFailed(message)
                    }
                    throw BridgeFailure.startFailed("The bridge is not ready.")
                }
                let params = target.connectParams(defaultKeyFilePath: settings.resolvedKeyFilePath)
                _ = try await request("connect", params: params, timeout: 120)
                pinPrompt = nil
            } catch {
                let message = (error as? BridgeFailure)?.shortMessage ?? error.localizedDescription
                connectionStatus = .failed(message)
                showError(message)
            }
        }
    }

    func disconnect() {
        Task {
            do {
                _ = try await request("disconnect", timeout: 15)
            } catch {
                appendLog("WARNING", "Disconnect failed: \(error.localizedDescription)")
            }
            if case .connecting = connectionStatus {
                connectionStatus = .disconnected
            }
        }
    }

    func submitPin(_ pin: String) {
        guard pinSessionActive else { return }
        pinSessionActive = false
        pinPrompt = nil
        Task {
            do {
                _ = try await request("submit_pin", params: ["pin": .string(pin)], timeout: 10)
            } catch {
                showError((error as? BridgeFailure)?.shortMessage ?? error.localizedDescription)
            }
        }
    }

    func cancelPin() {
        guard pinSessionActive else {
            pinPrompt = nil
            return
        }
        submitPin("")
    }

    func refreshKeys() {
        Task {
            do {
                let keys = try await request("list_keys", params: nil, timeout: 15)
                if let object = keys.objectValue {
                    savedKeys = object.map { "\($0.key) → \($0.value.stringValue ?? "?")" }
                        .sorted()
                } else {
                    savedKeys = []
                }
            } catch {
                savedKeys = []
            }
        }
    }

    // MARK: - convenience actions

    func press(_ button: String) {
        Task { await run("button", [.string(button)]) }
    }

    func setInput(_ input: String) {
        Task { await run("set_input", [.string(input)]) }
    }

    func launchApp(_ appId: String) {
        Task { await run("launch_app", [.string(appId)]) }
    }

    func closeApp(_ appId: String) {
        Task { await run("close_app", [.string(appId)]) }
    }

    // MARK: - network discovery

    func scanForTVs() {
        guard !isScanning else { return }
        if !bridgeStatus.isReady {
            startBridge()
        }
        isScanning = true
        discoveredTVs = []
        appendLog("INFO", "Scanning the network for LG TVs…")
        Task {
            var waited = 0
            while bridgeStatus == .starting && waited < 100 {
                try? await Task.sleep(nanoseconds: 100_000_000)
                waited += 1
            }
            defer { isScanning = false }
            do {
                let params: JSONValue = ["timeout": 3, "subnetSweep": true]
                let result = try await request("discover", params: params, timeout: 45)
                let entries = result.arrayValue ?? []
                var found: [DiscoveredTV] = []
                for entry in entries {
                    guard let host = entry["host"]?.stringValue, !host.isEmpty else { continue }
                    found.append(DiscoveredTV(
                        host: host,
                        name: entry["name"]?.stringValue,
                        source: entry["source"]?.stringValue ?? "unknown",
                        mac: entry["mac"]?.stringValue
                    ))
                }
                discoveredTVs = found
                appendLog("INFO", "Discovery finished: \(found.count) TV(s) found")
                if found.isEmpty {
                    showNotice("No LG TVs found on the network")
                }
            } catch {
                showError((error as? BridgeFailure)?.shortMessage ?? error.localizedDescription)
            }
        }
    }

    func addDiscovered(_ tv: DiscoveredTV) {
        if let existing = devices.first(where: { $0.host == tv.host }) {
            selectedDeviceID = existing.id
            showNotice("Host \(tv.host) is already saved")
            return
        }
        let label = (tv.name?.isEmpty == false) ? tv.name! : "LG TV \(tv.host)"
        upsert(Device(name: label, host: tv.host))
        showNotice("Added \(tv.host) – press Connect to pair")
    }

    // MARK: - help

    func openHelp(_ topic: String) {
        requestedHelp = topic
    }

    // MARK: - device management

    func upsert(_ device: Device) {
        if let index = devices.firstIndex(where: { $0.id == device.id }) {
            devices[index] = device
        } else {
            devices.append(device)
        }
        selectedDeviceID = device.id
    }

    /// Select the simulated TV, adding it if needed, and connect to it.
    func trySimulatedTV() {
        let device = devices.first(where: \.isSimulated)
            ?? Device(name: "Simulated TV", host: Device.simulatorHost)
        upsert(device)
        connect(device)
    }

    func removeDevice(_ device: Device) {
        devices.removeAll { $0.id == device.id }
        if connectionStatus.isConnected, connectedDeviceID == device.id {
            disconnect()
        }
    }
}
