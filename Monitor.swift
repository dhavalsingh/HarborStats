import AppKit

struct Proc: Codable, Identifiable {
    let pid: Int
    let name: String
    let cpu, ram: Double
    var id: Int { pid }
}

struct Sample: Codable {
    let cpu, ramUsed, ramTotal, diskUsed, diskTotal, uptime: Double
    let gpu: Double?
    let gpuName: String
    let processes: [Proc]
}

struct Server: Equatable {
    var host = "", user = "", port = "22", address = ""

    static func load() -> Server {
        let d = UserDefaults.standard
        return Server(host: d.string(forKey: "host") ?? "", user: d.string(forKey: "userName") ?? "",
                      port: d.string(forKey: "portNumber") ?? "22", address: d.string(forKey: "address") ?? "")
    }

    func save() {
        for (key, value) in ["host": host, "userName": user, "portNumber": port, "address": address] {
            UserDefaults.standard.set(value, forKey: key)
        }
    }

    var valid: Bool {
        func safe(_ s: String) -> Bool {
            !s.isEmpty && !s.hasPrefix("-") && s.utf8.allSatisfy {
                (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
                    || [45, 46, 95].contains($0)
            }
        }
        return safe(host) && safe(user) && (address.isEmpty || safe(address))
            && UInt16(port).map { $0 > 0 && String($0) == port } == true
    }

    var arguments: [String] {
        precondition(valid)
        var args = ["-4", "-oStrictHostKeyChecking=yes", "-oClearAllForwardings=yes",
                    "-oForwardAgent=no", "-oControlPath=none", "-p", port]
        if !address.isEmpty {
            args += ["-oHostKeyAlias=" + (port == "22" ? host : "[\(host)]:\(port)"), "-oHostName=" + address]
        }
        return args + ["\(user)@\(host)"]
    }

    func terminal() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".command")
        let command = arguments.map { "'\($0)'" }.joined(separator: " ")
        let script = "#!/bin/sh\n/bin/rm -f \"$0\"\nexec /usr/bin/ssh " + command + "\n"
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal"),
              FileManager.default.createFile(atPath: file.path, contents: Data(script.utf8),
                                              attributes: [.posixPermissions: 0o700])
        else { throw CocoaError(.fileWriteUnknown) }
        do {
            _ = try await NSWorkspace.shared.open([file], withApplicationAt: app, configuration: .init())
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }

    func sample() async throws -> Sample {
        try await probe("probe", arguments: [], as: Sample.self)
    }

    func probe<T: Decodable>(_ script: String, arguments params: [String], as type: T.Type) async throws -> T {
        guard valid, params.allSatisfy({ Server.validPath($0) || ModelInfo.validID($0) }) else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        let task = Process(), output = Pipe()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        task.arguments = ["-T", "-oBatchMode=yes", "-oConnectTimeout=5", "-oServerAliveInterval=5",
                          "-oServerAliveCountMax=1"] + arguments + ["python3 -"] + params
        guard let url = Bundle.main.url(forResource: script, withExtension: "py")
        else { throw CocoaError(.fileNoSuchFile) }
        task.standardInput = try FileHandle(forReadingFrom: url)
        task.standardOutput = output
        task.standardError = FileHandle.nullDevice
        try task.run()
        DispatchQueue.global().asyncAfter(deadline: .now() + 15) {
            if task.isRunning { task.terminate() }
        }
        var data = Data()
        while data.count < 2097152 {
            let part = output.fileHandleForReading.readData(ofLength: 16384)
            if part.isEmpty { break }
            data.append(part)
        }
        output.fileHandleForReading.closeFile()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { throw CocoaError(.fileReadUnknown) }
        return try JSONDecoder().decode(T.self, from: data)
    }
}

enum Destination: String, CaseIterable, Identifiable {
    case pi = "Pi", terminal = "Terminal", codex = "Codex", stats = "Stats", models = "Models"
    var id: Self { self }
    var key: String { rawValue.lowercased() + "Path" }
    var icon: String {
        switch self {
        case .pi: return "bubble.left"
        case .terminal: return "terminal"
        case .codex: return "chevron.left.forwardslash.chevron.right"
        case .models: return "cube"
        case .stats: return "chart.bar"
        }
    }
}

extension Server {
    // SSH sends the command through the remote shell. Accept one explicit
    // executable path with no arguments, substitutions or shell syntax.
    static func validPath(_ path: String) -> Bool {
        guard path.hasPrefix("/") || path.hasPrefix("~/") else { return false }
        let parts = path.dropFirst(path.hasPrefix("~/") ? 2 : 1).components(separatedBy: "/")
        return parts.allSatisfy { part in
            !part.isEmpty && part != "." && part != ".." &&
            part.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) ||
                (97...122).contains($0) || [45, 46, 95].contains($0) }
        }
    }

    func interactive(_ path: String) -> [String] {
        precondition(path.isEmpty || Self.validPath(path))
        return ["-tt", "-oBatchMode=yes", "-oConnectTimeout=8", "-oServerAliveInterval=20",
                "-oServerAliveCountMax=3", "-oEscapeChar=none"] + arguments + (path.isEmpty ? [] : [path])
    }
}

struct Launchers: Equatable {
    var control = ""
    var stats = ""
    var paths: [Destination: String] = [:]
    static func load() -> Self {
        var result = Self()
        result.control = UserDefaults.standard.string(forKey: "modelControl") ?? ""
        result.stats = UserDefaults.standard.string(forKey: "modelStats") ?? ""
        for target in [Destination.pi, .terminal, .codex] {
            result.paths[target] = UserDefaults.standard.string(forKey: target.key) ?? ""
        }
        return result
    }
    func save() {
        UserDefaults.standard.set(control, forKey: "modelControl")
        UserDefaults.standard.set(stats, forKey: "modelStats")
        for (target, path) in paths {
            UserDefaults.standard.set(path, forKey: target.key)
        }
    }
    var valid: Bool { (Array(paths.values) + [control, stats]).allSatisfy { $0.isEmpty || Server.validPath($0) } }
    var initial: Destination { Server.validPath(paths[.pi] ?? "") ? .pi : .stats }
}

enum PowerAction: String, Identifiable, CaseIterable {
    case sleep = "Sleep", shutdown = "Shut Down"
    var id: Self { self }

    var warning: String {
        switch self {
        case .sleep: return "Connections will pause. You may need physical access to wake this server."
        case .shutdown: return "This ends all sessions for everyone on the server. Unsaved work may be lost. You may need physical access to turn it back on."
        }
    }

    func arguments(for server: Server) -> [String] {
        let verb = self == .sleep ? "suspend" : "poweroff"
        // Let systemd request authorization in the foreground SSH terminal.
        return server.interactive("") + ["/usr/bin/systemctl " + verb]
    }
}

func percent(_ n: Double) -> String { String(format: "%.1f%%", n) }
func size(_ n: Double) -> String {
    n >= 1073741824 ? String(format: "%.1f GiB", n / 1073741824)
                    : String(format: "%.0f MiB", n / 1048576)
}
