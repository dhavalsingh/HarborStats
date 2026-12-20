import SwiftUI

struct ModelInfo: Decodable {
    let id: String?
    let model, backend, state: String
    let enabled, `default`, installed: Bool?
    let context, generatedTokens, promptTokens: Int?
    let rssBytes, vramBytes, promptTps, generationTps, sampleEpoch: Double?

    static func validID(_ id: String) -> Bool {
        id.wholeMatch(of: #/[a-z0-9][a-z0-9.-]{0,39}/#) != nil
    }
}

enum ModelAction: String {
    case start, stop, restart, enable, disable, setDefault = "default"

    var title: String { self == .setDefault ? "Make default" : rawValue.capitalized }
    var warning: String {
        switch self {
        case .setDefault: return "Only future Pi launches will use this default."
        case .disable: return "This also stops the model and interrupts running requests."
        case .restart, .stop: return "Running requests may be interrupted."
        case .enable, .start: return "This changes the model on the remote server."
        }
    }

    func command(path: String, id: String) -> String? {
        guard Server.validPath(path), ModelInfo.validID(id) else { return nil }
        return "\(path) \(rawValue) \(id)"
    }
}

private struct Change: Identifiable {
    let action: ModelAction
    let id: String
}

private struct ModelError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

private struct ModelService {
    let server: Server
    let controlPath, statsPath: String

    func request(_ change: Change?) async throws -> [ModelInfo] {
        let command: String
        if let change {
            guard let valid = change.action.command(path: controlPath, id: change.id)
            else { throw ModelError(message: "Invalid model command.") }
            command = valid
        } else if controlPath.isEmpty && Server.validPath(statsPath) {
            command = statsPath
        } else if Server.validPath(controlPath) {
            command = controlPath + " list"
        } else {
            throw ModelError(message: "Check the model launcher paths in Server settings.")
        }
        guard server.valid else { throw ModelError(message: "Check the server settings.") }
        let ssh = Process(), output = Pipe(), errors = Pipe()
        ssh.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        ssh.arguments = ["-T", "-oBatchMode=yes", "-oConnectTimeout=5", "-oServerAliveInterval=5",
                         "-oServerAliveCountMax=1"] + server.arguments + [command]
        ssh.standardInput = FileHandle.nullDevice
        ssh.standardOutput = output
        ssh.standardError = errors
        try ssh.run()
        DispatchQueue.global().asyncAfter(deadline: .now() + (change == nil ? 12 : 60)) {
            if ssh.isRunning { ssh.terminate() }
        }
        // Drain both pipes independently. SSH warnings must stay out of the JSON.
        async let diagnostics = read(errors, limit: 16384)
        async let response = read(output, limit: 262144)
        let (data, stderr) = try await (response, diagnostics)
        ssh.waitUntilExit()
        guard ssh.terminationStatus == 0 else {
            let detail = String(decoding: stderr.prefix(300), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw ModelError(message: detail.isEmpty ? "SSH failed or timed out." : detail)
        }
        let decoder = JSONDecoder()
        if controlPath.isEmpty { return [try decoder.decode(ModelInfo.self, from: data)] }
        let rows = try decoder.decode([ModelInfo].self, from: data)
        let ids = rows.compactMap(\.id)
        guard Set(ids).count == rows.count, ids.allSatisfy(ModelInfo.validID)
        else { throw ModelError(message: "Missing, duplicate or invalid model ID.") }
        return rows
    }

    private func read(_ pipe: Pipe, limit: Int) async throws -> Data {
        let handle = pipe.fileHandleForReading
        defer { try? handle.close() }
        var result = Data()
        while let chunk = try handle.read(upToCount: 16384), !chunk.isEmpty {
            guard result.count + chunk.count <= limit else {
                throw ModelError(message: "Model response too large.")
            }
            result.append(chunk)
        }
        return result
    }
}

struct ModelsPanel: View {
    private let service: ModelService?
    @State private var rows: [ModelInfo] = []
    @State private var pending: Change?
    @State private var busy = false
    @State private var problem: String?

    init(server: Server, controlPath: String, statsPath: String) {
        service = ModelService(server: server, controlPath: controlPath, statsPath: statsPath)
    }

    init(fixture: [ModelInfo]) {
        service = nil
        _rows = State(initialValue: fixture)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Models").font(.title2.bold())
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Text(service?.controlPath.isEmpty == true ? "Read only" : "Default applies to future Pi launches")
                    .foregroundStyle(.secondary)
                Button { Task { await update() } } label: { Image(systemName: "arrow.clockwise") }
                    .help("Refresh models").disabled(busy || service == nil)
            }
            if let problem {
                Text(problem).foregroundStyle(.orange).textSelection(.enabled)
            }
            if rows.isEmpty && !busy && problem == nil { Text("No models found.").foregroundStyle(.secondary) }
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(rows, id: \.id) { row in
                        ModelCard(row: row, canManage: service?.controlPath.isEmpty != true,
                                  locked: busy || problem != nil || service == nil) { pending = $0 }
                    }
                }
            }
        }
        .alert(item: $pending) { change in
            let confirm: Alert.Button = .default(Text(change.action.title)) {
                Task { await update(change) }
            }
            return Alert(title: Text("\(change.action.title) \(change.id)?"),
                         message: Text(change.action.warning),
                         primaryButton: .cancel(), secondaryButton: confirm)
        }
        .task {
            while !Task.isCancelled && service != nil {
                if pending == nil { await update() }
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    @MainActor private func update(_ change: Change? = nil) async {
        guard !busy, let service else { return }
        busy = true
        defer { busy = false }
        do {
            rows = try await service.request(change)
            problem = nil
        } catch {
            problem = (rows.isEmpty ? "" : "Showing last results. ") + error.localizedDescription
        }
    }
}

private struct ModelCard: View {
    let row: ModelInfo
    let canManage, locked: Bool
    let propose: (Change) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(row.model).font(.headline).lineLimit(1).help(row.model)
                if row.default == true { Label("Default", systemImage: "star.fill").foregroundStyle(.orange) }
                Text(row.backend).foregroundStyle(.secondary)
                Spacer()
                if row.installed == false { Text("Not installed") }
                if row.enabled == false { Text("Disabled") }
                Text(row.state.capitalized).fontWeight(.medium)
                    .foregroundStyle(["active", "idle"].contains(row.state) ? Color.teal : .secondary)
                if canManage, let id = row.id {
                    Menu("Manage") {
                        ForEach(actions, id: \.self) { action in
                            Button(action.title + "…") { propose(Change(action: action, id: id)) }
                        }
                    }.fixedSize().disabled(locked || actions.isEmpty)
                }
            }
            HStack(spacing: 14) {
                speed("Prompt", row.promptTps, row.promptTokens)
                speed("Generation", row.generationTps, row.generatedTokens)
                metric("RAM", row.rssBytes.map(size))
                if let bytes = row.vramBytes { metric("VRAM", size(bytes)) }
                metric("Context", row.context?.formatted())
            }
            if let epoch = row.sampleEpoch {
                Text("Last sample · " + Date(timeIntervalSince1970: epoch).formatted(date: .abbreviated, time: .standard))
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                Text("No sample yet").font(.callout).foregroundStyle(.secondary)
            }
        }.padding(16).background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 14))
    }

    private var actions: [ModelAction] {
        var items: [ModelAction] = []
        if row.installed == true && row.enabled == true {
            if ["stopped", "asleep"].contains(row.state) { items.append(.start) }
            if ["active", "idle", "asleep", "loading"].contains(row.state) { items += [.stop, .restart] }
            if row.default == false { items.append(.setDefault) }
        }
        if let enabled = row.enabled { items.append(enabled ? .disable : .enable) }
        return items
    }

    private func speed(_ label: String, _ rate: Double?, _ tokens: Int?) -> some View {
        metric(label + (tokens.map { " · \($0.formatted()) tokens" } ?? ""),
               rate.map { String(format: "%.1f tok/s", $0) })
    }

    private func metric(_ label: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.callout).foregroundStyle(.secondary)
            Text(value ?? "—").font(.system(size: 19, weight: .semibold, design: .rounded))
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

enum Workspace {
    static func modelToStart(_ rows: [ModelInfo]) throws -> String? {
        let defaults = rows.filter { $0.default == true }
        guard defaults.count == 1, let row = defaults.first, let id = row.id, ModelInfo.validID(id)
        else { throw ModelError(message: "Choose one default in Models first.") }
        guard row.enabled == true, row.installed == true else {
            throw ModelError(message: "The default model must be installed and enabled. Check Models.")
        }
        switch row.state {
        case "active", "idle", "loading", "asleep": return nil
        case "stopped": return id
        default: throw ModelError(message: "The default model is unavailable. Check Models.")
        }
    }

    static func start(server: Server, launchers: Launchers) async throws {
        guard Server.validPath(launchers.paths[.pi] ?? ""), Server.validPath(launchers.control) else {
            throw ModelError(message: "Set Pi and Model control paths in Server settings first.")
        }
        let service = ModelService(server: server, controlPath: launchers.control, statsPath: "")
        let rows = try await service.request(nil)
        if let id = try modelToStart(rows) {
            _ = try await service.request(Change(action: .start, id: id))
        }
    }
}
