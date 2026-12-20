import SwiftUI

struct LogSummary: Decodable {
    let count: Int
    let bytes, allocated: Int64
    let latest: Double?
    let days: [Int64]
}

struct LogSnapshot: Decodable {
    let api, pi: LogSummary?
    let paused: Bool?
    let available: Int64
    let timestamp: Double
}

private func diskSize(_ bytes: Int64) -> String {
    if bytes < 1024 { return "\(bytes) B" }
    var n = Double(bytes)
    for unit in ["KiB", "MiB", "GiB", "TiB"] {
        n /= 1024
        if n < 1024 || unit == "TiB" { return String(format: "%.1f %@", n, unit) }
    }
    return "—"
}

struct LogStorage: View {
    @State private var snapshot: LogSnapshot?
    @State private var failed = false
    @State private var reload = UUID()
    @Environment(\.scenePhase) private var phase

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Label("Log storage", systemImage: "externaldrive").font(.title2.bold())
                Spacer()
                if let snapshot {
                    Text(Date(timeIntervalSince1970: snapshot.timestamp), style: .time)
                        .foregroundStyle(.secondary)
                }
                Button { reload = UUID() } label: { Image(systemName: "arrow.clockwise") }
                    .help("Refresh log sizes").keyboardShortcut("r")
            }
            if failed {
                Label("Couldn’t read storage. Check SSH access and folder permissions.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            if let snapshot {
                LogBreakdown(data: snapshot)
            } else if !failed {
                ProgressView("Checking server storage…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Spacer(minLength: 0)
            Label("Only sizes, counts, dates and recording status leave the server.", systemImage: "lock")
                .font(.callout).foregroundStyle(.secondary)
        }
        .padding(24).monospacedDigit()
        .frame(minWidth: 640, idealWidth: 710, minHeight: 490, idealHeight: 510)
        .task(id: reload) {
            while !Task.isCancelled {
                if phase == .active {
                    do {
                        let result = try await Server.load().probe("storage", arguments: [], as: LogSnapshot.self)
                        try Task.checkCancellation()
                        snapshot = result
                        failed = false
                    } catch {
                        if Task.isCancelled { return }
                        snapshot = nil
                        failed = true
                    }
                }
                try? await Task.sleep(for: .seconds(30))
            }
        }
        .onChange(of: phase) { _, state in if state == .active { reload = UUID() } }
    }
}

struct LogBreakdown: View {
    let data: LogSnapshot

    var body: some View {
        let api = data.api?.allocated ?? 0
        let pi = data.pi?.allocated ?? 0
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .lastTextBaseline) {
                Text(diskSize(api + pi)).font(.system(size: 34, weight: .semibold, design: .rounded))
                Text("on disk").foregroundStyle(.secondary)
                Spacer()
                Text("\(diskSize(data.available)) free").foregroundStyle(.secondary)
            }
            GeometryReader { g in
                HStack(spacing: 0) {
                    Color.teal.frame(width: g.size.width * Double(api) / Double(max(1, api + pi)))
                    (pi > 0 ? Color.indigo : Color.secondary.opacity(0.15))
                }.clipShape(Capsule())
            }.frame(height: 9)
            HStack(spacing: 14) {
                card("API traces", data.api, .teal, "requests")
                card("Pi sessions", data.pi, .indigo, "sessions")
            }
            if let paused = data.paused {
                let low = data.available < 2147483648
                Label(paused ? "API recording paused" : low ? "Recording skips writes below 2 GiB free" : "API recording enabled",
                      systemImage: paused || low ? "pause.circle" : "record.circle")
                    .foregroundStyle(paused || low ? Color.orange : .teal)
                if let days = data.api?.days, days.count == 7 {
                    HStack {
                        Text("API traces today").bold()
                        Spacer()
                        Text(diskSize(days[6]))
                        Divider().frame(height: 14)
                        Text("Last 7 days").foregroundStyle(.secondary)
                        Text(diskSize(days.reduce(0,+)))
                    }
                }
            }
            Text("Disk usage includes folder overhead. File sizes count saved logs only. Trace totals use UTC days. Pi saves its own history separately.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func card(_ title: String, _ log: LogSummary?, _ color: Color, _ kind: String) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Circle().fill(color).frame(width: 9, height: 9)
                Text(title).bold()
                Spacer()
                if let log { Text(diskSize(log.allocated)).bold() }
            }
            if let log {
                LabeledContent("Saved " + kind, value: log.count.formatted())
                LabeledContent("File sizes", value: diskSize(log.bytes))
                LabeledContent("Last write") {
                    if let latest = log.latest {
                        Text(Date(timeIntervalSince1970: latest), format: .dateTime.month().day().hour().minute())
                    } else { Text("—") }
                }
            } else { Text("Folder not found").foregroundStyle(.secondary) }
        }
        .padding(16).frame(maxWidth: .infinity, minHeight: 130, alignment: .topLeading)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 13))
    }
}
