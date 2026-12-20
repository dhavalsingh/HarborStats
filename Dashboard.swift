import SwiftUI

@main
struct HarborStats: App {
    var body: some Scene {
        Window("HarborStats", id: "main") {
            Dashboard()
        }.windowResizability(.contentSize)
    }
}

func percent(_ n: Double) -> String { String(format: "%.1f%%", n) }
func size(_ n: Double) -> String {
    n >= 1073741824 ? String(format: "%.1f GiB", n / 1073741824)
                    : String(format: "%.0f MiB", n / 1048576)
}

struct Meter: View {
    let title, icon: String
    let value: Double?
    let detail: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label { Text(title) } icon: { Image(systemName: icon).foregroundStyle(tint) }.fontWeight(.medium)
            Text(value.map(percent) ?? "—").font(.system(size: 26, weight: .semibold, design: .rounded))
            GeometryReader { rect in
                Capsule().fill(tint.opacity(0.24)).overlay(alignment: .leading) {
                    Capsule().fill(tint).frame(width: rect.size.width * min(1, max(0, (value ?? 0)/100)))
                }
            }.frame(height: 5)
            Text(detail).font(.callout).foregroundStyle(.primary.opacity(0.72)).lineLimit(1).minimumScaleFactor(0.75)
        }.padding(15).frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 14))
    }
}

struct Dashboard: View {
    @State var server = Server.load()
    @State var draft = Server()
    @State var sample: Sample?
    @State var updated: Date?
    @State var editing = false
    @State var failed = false
    @State var terminalError = false
    @State var byMemory = false
    @State var refresh = UUID()
    @Environment(\.scenePhase) var phase

    var body: some View {
        VStack(spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "waveform.path.ecg").font(.title).foregroundStyle(.white)
                    .frame(width: 46, height: 46).background(.teal.gradient, in: RoundedRectangle(cornerRadius: 13))
                VStack(alignment: .leading, spacing: 4) {
                    Text(server.valid ? server.host : "HarborStats").font(.title2.bold()).lineLimit(1)
                    HStack(spacing: 5) {
                        Circle().fill(failed ? Color.orange : updated == nil ? .gray : .green).frame(width: 8, height: 8)
                        Text(failed ? (updated == nil ? "Offline" : "Offline · Last updated") : updated != nil ? "Updated" : server.valid ? "Connecting…" : "No server")
                        if let updated { Text(updated, style: .time) }
                    }.foregroundStyle(.primary.opacity(0.72))
                }
                Spacer()
                Button {
                    Task { do { try await server.terminal() } catch { terminalError = true } }
                } label: { Label("Terminal", systemImage: "terminal") }.disabled(!server.valid)
                Button { refresh = UUID() } label: { Image(systemName: "arrow.clockwise") }
                    .help("Refresh").keyboardShortcut("r").disabled(!server.valid)
                Button { draft = server; editing = true } label: { Image(systemName: "gearshape") }
                    .help("Server settings").keyboardShortcut(",")
            }
            if failed {
                Text("Couldn’t refresh. Check the host, SSH key and Python 3. Retrying automatically.")
                    .foregroundStyle(.orange)
            }
            if let s = sample {
                metrics(s)
                processes(s)
            } else if !server.valid {
                Spacer()
                Text("Monitor a Linux server over SSH").font(.title2.bold())
                Button("Add server") { draft = server; editing = true }.buttonStyle(.borderedProminent)
                Spacer()
            } else {
                Spacer()
                if !failed { ProgressView() }
                Spacer()
            }
        }.monospacedDigit().padding(24).frame(width: 760, height: 606)
        .sheet(isPresented: $editing) { settings }
        .alert("Couldn’t open Terminal", isPresented: $terminalError) { Button("OK") {} }
        .task(id: refresh) {
            while !Task.isCancelled && server.valid {
                do {
                    let next = try await server.sample()
                    guard !Task.isCancelled else { return }
                    sample = next
                    updated = Date()
                    failed = false
                } catch {
                    if !Task.isCancelled { failed = true }
                }
                try? await Task.sleep(for: .seconds(phase == .active ? 10 : 60))
            }
        }
    }

    func metrics(_ s: Sample) -> some View {
        HStack(spacing: 10) {
            Meter(title: "CPU", icon: "cpu", value: s.cpu, detail: "All cores", tint: .teal)
            Meter(title: "Memory", icon: "memorychip", value: 100*s.ramUsed/s.ramTotal,
                  detail: "\(size(s.ramUsed)) / \(size(s.ramTotal))", tint: .blue)
            Meter(title: "Disk", icon: "internaldrive", value: 100*s.diskUsed/s.diskTotal,
                  detail: "\(size(s.diskUsed)) / \(size(s.diskTotal))", tint: .purple)
            Meter(title: "GPU", icon: "display", value: s.gpu, detail: s.gpuName, tint: .orange)
                .help(s.gpu == nil ? "GPU utilization unavailable" : "GPU utilization")
        }
    }

    func processes(_ s: Sample) -> some View {
        let minutes = Int(s.uptime / 60)
        let rows = byMemory ? s.processes.sorted { $0.ram > $1.ram } : s.processes
        return VStack(spacing: 10) {
            HStack {
                Text("Top processes").font(.headline)
                Spacer()
                Label("Up \(minutes/1440)d \(minutes/60%24)h \(minutes%60)m", systemImage: "clock")
                    .foregroundStyle(.primary.opacity(0.72))
            }
            HStack {
                Text("Process")
                Spacer()
                Text("PID").frame(width: 80, alignment: .trailing)
                Button(byMemory ? "CPU" : "CPU ↓") { byMemory = false }
                    .frame(width: 110, alignment: .trailing).help("100% equals one core")
                Button(byMemory ? "Memory ↓" : "Memory") { byMemory = true }
                    .frame(width: 115, alignment: .trailing)
            }.buttonStyle(.plain).foregroundStyle(.primary.opacity(0.72)).padding(.horizontal, 12)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(rows.prefix(50).enumerated()), id: \.element.id) { i, row in
                        HStack {
                            Text(row.name).lineLimit(1)
                            Spacer()
                            Text(String(row.pid)).foregroundStyle(.primary.opacity(0.72)).frame(width: 80, alignment: .trailing)
                            Text(percent(row.cpu)).frame(width: 110, alignment: .trailing)
                            Text(size(row.ram)).frame(width: 115, alignment: .trailing)
                        }.padding(.horizontal, 12).frame(height: 33)
                            .background(.primary.opacity(i%2 == 0 ? 0.045 : 0), in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            }
        }
    }

    var settings: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Server settings").font(.title2.bold())
            Text("Connect once in Terminal to verify the host key. Monitoring requires SSH key access and Python 3.")
                .foregroundStyle(.primary.opacity(0.72)).fixedSize(horizontal: false, vertical: true)
            Form {
                TextField("Host", text: $draft.host)
                TextField("User", text: $draft.user)
                TextField("Port", text: $draft.port)
                TextField("Address override", text: $draft.address, prompt: Text("Optional IPv4 address"))
            }
            HStack {
                Spacer()
                Button("Cancel") { editing = false }.keyboardShortcut(.cancelAction)
                Button("Connect") {
                    server = draft
                    server.save()
                    sample = nil
                    updated = nil
                    failed = false
                    refresh = UUID()
                    editing = false
                }.disabled(!draft.valid).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 410)
    }
}
