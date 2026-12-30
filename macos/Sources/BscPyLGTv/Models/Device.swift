import Foundation

struct Device: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String = "Living Room TV"
    var host: String = ""
    var withoutSSL: Bool = false
    var pairingType: String = "PROMPT"
    var keyFilePath: String = ""
    var clientKey: String = ""
    var timeoutConnect: Int = 2
    var retryAttempts: Int = 9
    var logLevel: String = "INFO"

    static let pairingTypes = ["PROMPT", "PIN", "COMBINED", "LGSWITCH-PIN"]

    /// Reserved host: the bridge connects to its built-in simulated TV.
    static let simulatorHost = "simulator"

    var isSimulated: Bool {
        host.trimmingCharacters(in: .whitespaces).lowercased() == Self.simulatorHost
    }

    var isValid: Bool { !host.trimmingCharacters(in: .whitespaces).isEmpty }

    func connectParams(defaultKeyFilePath: String) -> JSONValue {
        var params: [String: JSONValue] = [
            "host": .string(host.trimmingCharacters(in: .whitespaces)),
            "withoutSSL": .bool(withoutSSL),
            "pairingType": .string(pairingType),
            "timeoutConnect": .int(timeoutConnect),
            "retryAttempts": .int(retryAttempts),
            "logLevel": .string(logLevel),
        ]
        let keyPath = keyFilePath.trimmingCharacters(in: .whitespaces)
        params["keyFilePath"] = .string(keyPath.isEmpty ? defaultKeyFilePath : keyPath)
        let key = clientKey.trimmingCharacters(in: .whitespaces)
        if !key.isEmpty {
            params["clientKey"] = .string(key)
        }
        return .object(params)
    }
}

struct AppSettings: Codable, Equatable {
    var pythonPath: String = "python3"
    var keyFilePath: String = ""
    var defaultLogLevel: String = "INFO"

    var resolvedKeyFilePath: String {
        let trimmed = keyFilePath.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            return NSString(string: "~/.aiopylgtv.sqlite").expandingTildeInPath
        }
        return NSString(string: trimmed).expandingTildeInPath
    }

    var resolvedPythonPath: String {
        if let override = ProcessInfo.processInfo.environment["BSCPYLGTV_PYTHON"],
           !override.trimmingCharacters(in: .whitespaces).isEmpty {
            return Self.resolvePythonExecutable(override)
        }
        return Self.resolvePythonExecutable(pythonPath)
    }

    /// Turn a user-supplied python value into an absolute executable path.
    /// Accepts absolute paths, `~` paths, and bare names like `python3`
    /// (searched on PATH, Homebrew, and the python.org framework installs).
    /// Bare names prefer a candidate that can import bscpylgtv.
    static func resolvePythonExecutable(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return "/usr/bin/python3" }

        if let cached = resolutionCache[trimmed] {
            return cached
        }

        let expanded = NSString(string: trimmed).expandingTildeInPath
        if expanded.hasPrefix("/") {
            resolutionCache[trimmed] = expanded
            return expanded
        }

        var directories: [String] = []
        if let path = ProcessInfo.processInfo.environment["PATH"] {
            directories.append(contentsOf: path.split(separator: ":").map(String.init))
        }
        directories.append(contentsOf: [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
        ])

        let fileManager = FileManager.default
        var candidates: [String] = []
        func addCandidate(_ path: String) {
            if fileManager.isExecutableFile(atPath: path), !candidates.contains(path) {
                candidates.append(path)
            }
        }
        for directory in directories where !directory.isEmpty {
            addCandidate((directory as NSString).appendingPathComponent(expanded))
        }
        // python.org installers put versions here; GUI apps don't inherit /etc/paths.d
        let framework = "/Library/Frameworks/Python.framework/Versions"
        if let versions = try? fileManager.contentsOfDirectory(atPath: framework) {
            for version in versions.sorted(by: >) {
                addCandidate("\(framework)/\(version)/bin/\(expanded)")
            }
        }

        guard !candidates.isEmpty else {
            resolutionCache[trimmed] = expanded
            return expanded
        }
        // Prefer a python that already has bscpylgtv installed.
        let resolved = candidates.first(where: { canImportBscpylgtv($0) }) ?? candidates[0]
        resolutionCache[trimmed] = resolved
        return resolved
    }

    private static var resolutionCache: [String: String] = [:]
    private static var probeCache: [String: Bool] = [:]

    private static func canImportBscpylgtv(_ python: String) -> Bool {
        if let cached = probeCache[python] {
            return cached
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: python)
        process.arguments = ["-c", "import bscpylgtv"]
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        var ok = false
        do {
            try process.run()
            let deadline = Date().addingTimeInterval(8)
            while process.isRunning && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.05)
            }
            if process.isRunning {
                process.terminate()
                process.waitUntilExit()
            } else {
                ok = process.terminationStatus == 0
            }
        } catch {
            ok = false
        }
        probeCache[python] = ok
        return ok
    }
}

struct LogEntry: Identifiable, Equatable {
    let id = UUID()
    let date: Date
    let level: String
    let message: String

    var isWarningLike: Bool {
        ["WARNING", "ERROR", "CRITICAL"].contains(level.uppercased())
    }
}
