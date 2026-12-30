import Foundation

/// Creates and maintains a private virtualenv with `bscpylgtv` + `numpy`
/// under Application Support, used automatically by the bridge when the
/// configured Python can't import the library.
enum PythonProvisioner {
    static var venvDirectory: String {
        (NSHomeDirectory() as NSString)
            .appendingPathComponent("Library/Application Support/BscPyLGTV/venv")
    }

    static var venvPythonPath: String {
        (venvDirectory as NSString).appendingPathComponent("bin/python")
    }

    private static var hasDependenciesCache: [String: (Bool, Date)] = [:]
    private static let cacheTTL: TimeInterval = 300

    static func hasDependencies(_ python: String) -> Bool {
        let now = Date()
        if let (value, stamp) = hasDependenciesCache[python], now.timeIntervalSince(stamp) < cacheTTL {
            return value
        }
        let value = canImport(python, modules: ["bscpylgtv", "numpy"])
        hasDependenciesCache[python] = (value, now)
        return value
    }

    static func canImport(_ python: String, modules: [String]) -> Bool {
        guard FileManager.default.isExecutableFile(atPath: python) else { return false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: python)
        process.arguments = ["-c", "import \(modules.joined(separator: ", "))"]
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        do {
            try process.run()
        } catch {
            return false
        }
        let deadline = Date().addingTimeInterval(15)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning {
            process.terminate()
            process.waitUntilExit()
            return false
        }
        return process.terminationStatus == 0
    }

    /// Find any system Python that can create virtualenvs.
    static func bootstrapPython() -> String? {
        var candidates: [String] = []
        let framework = "/Library/Frameworks/Python.framework/Versions"
        if let versions = try? FileManager.default.contentsOfDirectory(atPath: framework) {
            for version in versions.sorted(by: >) {
                candidates.append("\(framework)/\(version)/bin/python3")
            }
        }
        candidates.append(contentsOf: [
            "/opt/homebrew/bin/python3",
            "/usr/local/bin/python3",
            "/usr/bin/python3",
        ])
        return candidates.first {
            FileManager.default.isExecutableFile(atPath: $0) && canImport($0, modules: ["venv", "pip"])
        }
    }

    /// Create/refresh the private venv and install bscpylgtv + numpy.
    /// Streams command output into `log(level, line)`. Returns the venv python path.
    static func provision(log: @escaping (String, String) -> Void) throws -> String {
        guard let bootstrap = bootstrapPython() else {
            throw ProvisionError.noBootstrapPython
        }
        log("INFO", "Provisioning Python environment (bootstrap: \(bootstrap))…")

        let fileManager = FileManager.default
        let venv = venvDirectory
        if fileManager.fileExists(atPath: venv) {
            log("INFO", "Removing existing incomplete environment at \(venv)")
            try? fileManager.removeItem(atPath: venv)
        }
        try fileManager.createDirectory(
            atPath: (venv as NSString).deletingLastPathComponent,
            withIntermediateDirectories: true
        )

        log("INFO", "Creating virtualenv…")
        try run(bootstrap, arguments: ["-m", "venv", venv], log: log, timeout: 180)

        let python = venvPythonPath
        guard fileManager.isExecutableFile(atPath: python) else {
            throw ProvisionError.venvCreationFailed
        }

        log("INFO", "Installing bscpylgtv and numpy (needs network, ~30–60 s)…")
        try run(
            python,
            arguments: [
                "-m", "pip", "install",
                "--disable-pip-version-check",
                "--progress-bar", "off",
                "--upgrade", "bscpylgtv", "numpy",
            ],
            log: log,
            timeout: 600
        )

        guard hasDependencies(python) else {
            throw ProvisionError.installVerificationFailed
        }
        log("INFO", "Python environment ready at \(venv)")
        return python
    }

    // MARK: - process runner

    private static func run(_ executable: String,
                            arguments: [String],
                            log: @escaping (String, String) -> Void,
                            timeout: TimeInterval) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        var outputBuffer = Data()
        let lock = NSLock()
        func consume(_ data: Data) {
            lock.lock()
            outputBuffer.append(data)
            while let newline = outputBuffer.firstIndex(of: UInt8(ascii: "\n")) {
                let lineData = outputBuffer[outputBuffer.startIndex...newline]
                outputBuffer.removeSubrange(outputBuffer.startIndex...newline)
                let line = String(decoding: lineData, as: UTF8.self)
                    .trimmingCharacters(in: .newlines)
                if !line.isEmpty {
                    log("DEBUG", "  \(line)")
                }
            }
            lock.unlock()
        }

        let outputPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = outputPipe
        outputPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
            } else {
                consume(data)
            }
        }

        do {
            try process.run()
        } catch {
            outputPipe.fileHandleForReading.readabilityHandler = nil
            throw ProvisionError.commandFailed("\(executable): \(error.localizedDescription)")
        }
        // Close our copy of the write end so EOF is reachable once the child exits.
        outputPipe.fileHandleForWriting.closeFile()

        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.1)
        }
        if process.isRunning {
            process.terminate()
            process.waitUntilExit()
            outputPipe.fileHandleForReading.readabilityHandler = nil
            throw ProvisionError.commandTimedOut(
                "\(executable) \(arguments.joined(separator: " ")) timed out after \(Int(timeout))s"
            )
        }
        process.waitUntilExit()
        outputPipe.fileHandleForReading.readabilityHandler = nil
        // Drain whatever the handler didn't deliver yet; EOF is now reachable.
        let remaining = outputPipe.fileHandleForReading.readDataToEndOfFile()
        if !remaining.isEmpty {
            consume(remaining)
        }

        guard process.terminationStatus == 0 else {
            throw ProvisionError.commandFailed(
                "\(executable) \(arguments.joined(separator: " ")) exited with code \(process.terminationStatus)"
            )
        }
    }

    enum ProvisionError: LocalizedError {
        case noBootstrapPython
        case venvCreationFailed
        case installVerificationFailed
        case commandFailed(String)
        case commandTimedOut(String)

        var errorDescription: String? {
            switch self {
            case .noBootstrapPython:
                return "No system Python found that can create virtualenvs "
                    + "(install Python 3 from python.org or Homebrew)."
            case .venvCreationFailed:
                return "Virtualenv creation failed – \(venvPythonPath) is missing."
            case .installVerificationFailed:
                return "Packages were installed but still fail to import "
                    + "(bscpylgtv/numpy)."
            case .commandFailed(let message):
                return message
            case .commandTimedOut(let message):
                return message
            }
        }
    }
}
