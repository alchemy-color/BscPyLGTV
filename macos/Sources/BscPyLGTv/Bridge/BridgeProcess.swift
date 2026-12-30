import Foundation

struct BridgeResponse: Decodable {
    let id: Int?
    let result: JSONValue?
    let error: BridgeErrorBody?
    let event: String?
    let data: JSONValue?
}

struct BridgeErrorBody: Decodable {
    let type: String?
    let message: String?
}

enum BridgeFailure: LocalizedError {
    case notRunning
    case timeout(method: String)
    case remote(type: String, message: String)
    case startFailed(String)

    var errorDescription: String? {
        switch self {
        case .notRunning:
            return "The Python bridge is not running."
        case .timeout(let method):
            return "The bridge did not answer '\(method)' in time."
        case .remote(let type, let message):
            return message.isEmpty ? type : "\(type): \(message)"
        case .startFailed(let message):
            return message
        }
    }

    var shortMessage: String { errorDescription ?? "Unknown bridge error" }
}

/// Owns the Python bridge child process and speaks the JSON-lines protocol with it.
final class BridgeProcess {
    private let lock = NSLock()
    private var pending: [Int: (Result<JSONValue, Error>) -> Void] = [:]
    private var nextID = 0
    private var process: Process?
    private var stdinHandle: FileHandle?

    private let onEvent: (String, JSONValue) -> Void
    private let onLog: (String, String) -> Void
    private let onStderr: (String) -> Void
    private let onExit: (Int32) -> Void

    private(set) var isRunning = false

    init(onEvent: @escaping (String, JSONValue) -> Void,
         onLog: @escaping (String, String) -> Void,
         onStderr: @escaping (String) -> Void,
         onExit: @escaping (Int32) -> Void) {
        self.onEvent = onEvent
        self.onLog = onLog
        self.onStderr = onStderr
        self.onExit = onExit
    }

    // MARK: - lifecycle

    func start(python: String, bridgeScript: String, environment: [String: String] = [:],
               currentDirectory: String? = nil) throws {
        guard !isRunning else { return }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: python)
        process.arguments = [bridgeScript]

        var env = ProcessInfo.processInfo.environment
        env["PYTHONUNBUFFERED"] = "1"
        env["PYTHONIOENCODING"] = "utf-8"
        for (key, value) in environment {
            env[key] = value
        }
        process.environment = env
        if let currentDirectory {
            process.currentDirectoryURL = URL(fileURLWithPath: currentDirectory)
        }

        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        // Attach readers before run(): on modern macOS, blocking reads on
        // Process pipes never receive data — only dispatch-source based
        // readabilityHandler attached pre-run works reliably.
        startReader(handle: stdoutPipe.fileHandleForReading)
        startErrorReader(handle: stderrPipe.fileHandleForReading)

        do {
            try process.run()
        } catch {
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            throw BridgeFailure.startFailed("Could not launch \(python): \(error.localizedDescription)")
        }

        self.process = process
        stdinHandle = stdinPipe.fileHandleForWriting
        isRunning = true

        process.terminationHandler = { [weak self] proc in
            guard let self else { return }
            self.failAllPending(BridgeFailure.notRunning)
            self.isRunning = false
            self.onExit(proc.terminationStatus)
        }
    }

    func stop() {
        guard isRunning, let process else { return }
        sendRaw(["id": .int(-1), "method": .string("shutdown")])
        Thread.sleep(forTimeInterval: 0.15)
        if process.isRunning {
            process.terminate()
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, let proc = self.process, proc.isRunning else { return }
            kill(proc.processIdentifier, SIGKILL)
        }
    }

    // MARK: - requests

    func request(_ method: String, params: JSONValue? = nil,
                 timeout: TimeInterval = 30) async throws -> JSONValue {
        guard isRunning else { throw BridgeFailure.notRunning }

        let id: Int = {
            lock.lock()
            defer { lock.unlock() }
            nextID += 1
            return nextID
        }()

        return try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            pending[id] = { result in continuation.resume(with: result) }
            lock.unlock()

            var line: [String: JSONValue] = ["id": .int(id), "method": .string(method)]
            if let params {
                line["params"] = params
            }
            if !sendRaw(line) {
                complete(id: id, with: .failure(BridgeFailure.notRunning))
            } else if timeout > 0 {
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self] in
                    self?.complete(id: id, with: .failure(BridgeFailure.timeout(method: method)))
                }
            }
        }
    }

    @discardableResult
    func sendRaw(_ line: [String: JSONValue]) -> Bool {
        guard let data = JSON.encodeLine(.object(line)), let stdinHandle else { return false }
        if ProcessInfo.processInfo.environment["BSCPYLGTV_DEBUG"] != nil {
            onLog("DEBUG", "raw -> \(String(decoding: data, as: UTF8.self))")
        }
        do {
            try stdinHandle.write(contentsOf: data)
            return true
        } catch {
            return false
        }
    }

    private func complete(id: Int, with result: Result<JSONValue, Error>) {
        lock.lock()
        let handler = pending.removeValue(forKey: id)
        lock.unlock()
        handler?(result)
    }

    private func failAllPending(_ error: Error) {
        lock.lock()
        let handlers = pending.values
        pending.removeAll()
        lock.unlock()
        for handler in handlers {
            handler(.failure(error))
        }
    }

    // MARK: - readers

    private func startReader(handle: FileHandle) {
        let debug = ProcessInfo.processInfo.environment["BSCPYLGTV_DEBUG"] != nil
        var buffer = Data()
        handle.readabilityHandler = { [weak self] h in
            let chunk = h.availableData
            if chunk.isEmpty {
                h.readabilityHandler = nil
                return
            }
            buffer.append(chunk)
            while let newline = buffer.firstIndex(of: 0x0A) {
                let lineData = buffer[buffer.startIndex..<newline]
                buffer.removeSubrange(buffer.startIndex...newline)
                if debug, !lineData.isEmpty {
                    self?.onLog("DEBUG", "raw <- \(String(decoding: lineData, as: UTF8.self))")
                }
                self?.handleLine(Data(lineData))
            }
        }
    }

    private func startErrorReader(handle: FileHandle) {
        var buffer = Data()
        handle.readabilityHandler = { [weak self] h in
            let chunk = h.availableData
            if chunk.isEmpty {
                h.readabilityHandler = nil
                return
            }
            buffer.append(chunk)
            while let newline = buffer.firstIndex(of: 0x0A) {
                let lineData = buffer[buffer.startIndex..<newline]
                buffer.removeSubrange(buffer.startIndex...newline)
                if let text = String(data: Data(lineData), encoding: .utf8), !text.isEmpty {
                    self?.onStderr(text)
                }
            }
        }
    }

    private func handleLine(_ data: Data) {
        guard !data.isEmpty else { return }
        guard let response = try? JSON.decoder.decode(BridgeResponse.self, from: data) else {
            if let text = String(data: data, encoding: .utf8) {
                onLog("WARNING", "Unparsable bridge line: \(text)")
            }
            return
        }

        if let event = response.event {
            onEvent(event, response.data ?? .null)
            return
        }

        guard let id = response.id, id >= 0 else {
            if let text = String(data: data, encoding: .utf8) {
                onLog("DEBUG", text)
            }
            return
        }

        if let error = response.error {
            complete(id: id, with: .failure(BridgeFailure.remote(
                type: error.type ?? "Error",
                message: error.message ?? "Unknown error")))
        } else {
            complete(id: id, with: .success(response.result ?? .null))
        }
    }
}
