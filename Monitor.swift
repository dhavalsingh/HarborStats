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
                    "-oControlPath=none", "-p", port]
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
        let task = Process(), output = Pipe()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        task.arguments = ["-T", "-oBatchMode=yes", "-oConnectTimeout=5", "-oServerAliveInterval=5",
                          "-oServerAliveCountMax=1"] + arguments + ["python3 -"]
        guard let url = Bundle.main.url(forResource: "probe", withExtension: "py")
        else { throw CocoaError(.fileNoSuchFile) }
        task.standardInput = try FileHandle(forReadingFrom: url)
        task.standardOutput = output
        task.standardError = FileHandle.nullDevice
        try task.run()
        DispatchQueue.global().asyncAfter(deadline: .now() + 15) {
            if task.isRunning { task.terminate() }
        }
        var data = Data()
        while data.count < 262144 {
            let part = output.fileHandleForReading.readData(ofLength: 16384)
            if part.isEmpty { break }
            data.append(part)
        }
        output.fileHandleForReading.closeFile()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { throw CocoaError(.fileReadUnknown) }
        return try JSONDecoder().decode(Sample.self, from: data)
    }
}
