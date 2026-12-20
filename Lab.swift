import SwiftUI
import Charts

enum LabTab: String, CaseIterable {
    case watch = "Live", memory = "Memory", layers = "Tensors", plan = "What if", compare = "Compare"
}

struct InferenceLab: View {
    @Environment(\.openWindow) var openWindow
    @State var models: [ModelInfo] = []
    @State var selection = ""
    @State var error: String?
    @State var reload = UUID()
    @State var server = Server.load()
    @State var control = Launchers.load().control

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Image(systemName: "flask.fill").font(.title2).foregroundStyle(.teal)
                Text("Inference Lab").font(.title2.bold())
                Spacer()
                if !models.isEmpty {
                    Picker("Model", selection: $selection) {
                        ForEach(models, id: \.id) { model in
                            Text(model.model).tag(model.id ?? "")
                        }
                    }.frame(width: 300)
                }
                Button("Log storage", systemImage: "externaldrive") { openWindow(id: "logs") }
                    .keyboardShortcut("7")
                Button { reload = UUID() } label: { Image(systemName: "arrow.clockwise") }
                    .help("Reload models and reset this experiment")
            }
            if let error {
                ContentUnavailableView("Can’t load models", systemImage: "antenna.radiowaves.left.and.right.slash",
                                       description: Text(error))
            } else if selection.isEmpty {
                Spacer()
                ProgressView("Reading model list…")
                Spacer()
            } else {
                Experiment(server: server, control: control, modelID: selection,
                           source: LabSource.load(server, selection))
                    .id(selection)
            }
        }
        .padding(22).frame(minWidth: 825, idealWidth: 940, minHeight: 600, idealHeight: 690)
        .monospacedDigit()
        .task(id: reload) {
            selection = ""
            models = []
            error = nil
            server = .load()
            control = Launchers.load().control
            guard server.valid, Server.validPath(control) else {
                error = "Set a server and Model control path in HarborStats settings, then reload."
                return
            }
            do {
                let list = try await ModelService(server: server, controlPath: control, statsPath: "").request(nil)
                try Task.checkCancellation()
                guard !list.isEmpty else { error = "No models found."; return }
                models = list
                selection = list.first(where: { $0.default == true })?.id ?? list.first?.id ?? ""
            } catch {
                if !Task.isCancelled { self.error = "Check SSH access and the Model control helper, then reload." }
            }
        }
    }
}

struct Experiment: View {
    let server: Server
    let control, modelID: String
    @State var source: LabSource
    @State var tab: LabTab = .watch
    @State var history: [LabPoint] = []
    @State var file: GGUF?
    @State var fileFailed = false
    @State var offline = false
    @State var paused = false
    @State var editing = false
    @State var before: LabPoint?
    @State var after: LabPoint?
    @State var metric: LabMetric = .gpu
    @State var draft = LabSource()
    @Environment(\.scenePhase) var phase

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                Circle().fill(offline ? .orange : paused ? Color.secondary : .teal).frame(width: 8, height: 8)
                Text(offline ? "Offline" : paused ? "Paused" : history.last?.state.capitalized ?? "Connecting").lineLimit(1)
                if let point = history.last {
                    Text(point.backend).foregroundStyle(.secondary)
                    Text(point.date, format: .dateTime.hour().minute().second()).foregroundStyle(.secondary)
                }
                Spacer()
                Button { paused.toggle() } label: { Image(systemName: paused ? "play.fill" : "pause.fill") }
                    .help(paused ? "Resume sampling" : "Pause sampling")
                Button(before == nil ? "Before" : "Retake before", systemImage: "camera") {
                    before = history.last
                    after = nil
                }.disabled(history.isEmpty || offline)
                Button("After", systemImage: "camera.fill") {
                    after = history.last
                    tab = .compare
                }.disabled(before == nil || history.last?.timestamp == before?.timestamp || offline)
                Button("Sources", systemImage: "slider.horizontal.3") { draft = source; editing = true }
            }
            Picker("View", selection: $tab) {
                ForEach(LabTab.allCases, id: \.self) { Text($0.rawValue) }
            }.pickerStyle(.segmented).labelsHidden()
            if offline { Text("Sample unavailable. Check SSH and Sources. Earlier readings stay visible.").foregroundStyle(.orange) }
            Group {
                switch tab {
                case .watch: live
                case .memory: MemoryView(point: history.last, file: file)
                case .compare: comparison
                case .layers, .plan:
                    if let file {
                        if tab == .layers { TensorExplorer(file: file) }
                        else { Simulator(file: file, context: history.last?.context, capacity: history.last?.vramTotal) }
                    } else if source.file.isEmpty || fileFailed {
                        ContentUnavailableView(fileFailed ? "Can’t read this GGUF" : "Add a GGUF file",
                                               systemImage: "square.stack.3d.up",
                                               description: Text("Open Sources and set the path to a complete model on the server."))
                    } else { ProgressView("Reading tensor metadata…") }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }.sheet(isPresented: $editing) { settings }
        .task(id: source.file) {
            file = nil
            fileFailed = false
            guard Server.validPath(source.file) else { return }
            do {
                let result = try await server.probe("gguf", arguments: [source.file], as: GGUF.self)
                if !Task.isCancelled { file = result }
            } catch { if !Task.isCancelled { fileFailed = true } }
        }
        .task(id: SamplingKey(source: source, paused: paused, background: phase == .background)) {
            while !Task.isCancelled && !paused && phase != .background {
                do {
                    let args = try source.arguments(id: modelID, control: control)
                    let result = try await server.probe("lab_probe", arguments: args, as: LabPoint.self)
                    try Task.checkCancellation()
                    history.append(result)
                    if history.count > 180 { history.removeFirst() }
                    offline = false
                } catch {
                    if Task.isCancelled { return }
                    offline = true
                }
                try? await Task.sleep(for: .seconds(offline ? 12 : 3))
            }
        }
    }

    private struct SamplingKey: Equatable {
        let source: LabSource
        let paused, background: Bool
    }

    var settings: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Sources for " + modelID).font(.title2.bold())
            Text("These optional paths are on the server. Settings stay on this Mac. Changing sources clears the current experiment.")
            Form {
                TextField("GGUF file", text: $draft.file, prompt: Text("~/models/example.gguf"))
                TextField("User service", text: $draft.unit, prompt: Text("Name without .service"))
                TextField("Startup report", text: $draft.archive, prompt: Text("Optional verbose llama.cpp log"))
            }
            Text("Use an absolute or ~/ path without spaces. For a service use lowercase letters, numbers, dots and hyphens. Choose a report for this model and context size.")
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { editing = false }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    if source != draft {
                        history = []; before = nil; after = nil
                        source = draft
                        source.save(server, modelID)
                        paused = false
                    }
                    editing = false
                }.disabled(!draft.valid).keyboardShortcut(.defaultAction)
            }
        }.fixedSize(horizontal: false, vertical: true).padding(24).frame(width: 500)
    }

    @ViewBuilder var live: some View {
        if let p = history.last {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        forMetric(.gpu, p, p.gpuState == "suspended" ? "Asleep" : "Whole device")
                        forMetric(.vram, p, "of " + amount(p.vramTotal))
                        forMetric(.ram, p, "Resident pages")
                        forMetric(.prompt, p, tokenCount(p.promptTokens))
                        forMetric(.decode, p, tokenCount(p.generatedTokens))
                    }
                    HStack {
                        Picker("History", selection: $metric) {
                            ForEach(LabMetric.allCases) { Text($0.rawValue + " · " + $0.unit).tag($0) }
                        }.frame(width: 260)
                        Spacer()
                        if let epoch = p.sampleEpoch {
                            Text("Last timing  " + Date(timeIntervalSince1970: epoch).formatted(date: .abbreviated, time: .standard))
                                .foregroundStyle(.secondary).font(.callout)
                        }
                    }
                    HistoryPlot(points: history, metric: metric, mark: before?.date)
                        .frame(height: 165)
                    Text("Prompt speed measures how fast the model reads input. Decode speed measures how fast it writes new tokens. Rates come from reported timings and can outlast a request.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Divider()
                    Label("Try a short and a long answer", systemImage: "lightbulb").font(.headline)
                    Text("Select the model Pi is using. Capture Before, ask Pi for one sentence, then for a longer explanation. Capture After when the timing changes. Compare GPU activity during each reply and the last slot count in Memory.")
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Changing models resets this window’s samples. The lab never sends a prompt.").font(.callout).foregroundStyle(.secondary)
                }
            }
        } else if !offline { ProgressView("Reading counters…") }
    }

    func tokenCount(_ count: Int?) -> String { count.map { "\($0) tokens" } ?? "No count" }

    func forMetric(_ m: LabMetric, _ p: LabPoint, _ detail: String) -> some View {
        Button { metric = m } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(m.rawValue).fontWeight(.medium)
                Text(m.format(m.value(p))).font(.system(size: 21, weight: .semibold, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.72)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(metric == m ? Color.teal.opacity(0.16) : Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
        }.buttonStyle(.plain)
    }

    @ViewBuilder var comparison: some View {
        if let a = before, let b = after {
            ScrollView {
                Grid(alignment: .trailing, horizontalSpacing: 32, verticalSpacing: 14) {
                    GridRow {
                        Text("Reading")
                        Text("Before · " + a.date.formatted(date: .omitted, time: .standard))
                        Text("After · " + b.date.formatted(date: .omitted, time: .standard))
                        Text("Change")
                    }.font(.headline)
                    GridRow {
                        Text("Last slot")
                        Text(a.kvTokens.map(String.init) ?? "—")
                        Text(b.kvTokens.map(String.init) ?? "—")
                        if let x = a.kvTokens, let y = b.kvTokens {
                            Text(String(format: "%+.0f tokens", Double(y)-Double(x)))
                        } else { Text("—") }
                    }
                    ForEach(LabMetric.allCases) { m in
                        GridRow {
                            Text(m.rawValue).gridColumnAlignment(.leading)
                            Text(m.format(m.value(a)))
                            Text(m.format(m.value(b)))
                            Text(m.delta(a, b))
                        }
                    }
                }.padding()
                Text("Last slot is the last completed request’s token count. GPU change is in percentage points. Device counters include other work. A dash means the reading was unavailable.")
                    .foregroundStyle(.secondary)
            }
        } else {
            ContentUnavailableView(before == nil ? "Capture a baseline" : "Waiting for After", systemImage: "camera",
                                   description: Text("Use Before and After on two different samples to freeze the comparison."))
        }
    }
}

private struct HistoryPlot: View {
    let points: [LabPoint]
    let metric: LabMetric
    let mark: Date?

    var body: some View {
        let speed = metric == .prompt || metric == .decode
        let dots = LabDot.plot(points, metric: metric)
        if dots.isEmpty {
            ContentUnavailableView(speed ? "Waiting for a new timing" : "No readings yet", systemImage: "chart.xyaxis.line")
        } else {
            Chart {
                ForEach(Array(dots.enumerated()), id: \.offset) { _, dot in
                    PointMark(x: .value("Time", dot.date), y: .value(metric.unit, dot.value))
                        .foregroundStyle(.teal).symbolSize(speed ? 42 : 18)
                    if !speed {
                        LineMark(x: .value("Time", dot.date), y: .value(metric.unit, dot.value), series: .value("Run", dot.series))
                            .foregroundStyle(.teal)
                    }
                }
                if let mark, mark >= points[0].date {
                    RuleMark(x: .value("Before", mark)).foregroundStyle(.orange).lineStyle(.init(dash: [4,4]))
                }
            }
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                AxisValueLabel(format: .dateTime.minute().second(), centered: false, collisionResolution: .greedy)
            } }
            .chartYScale(domain: 0...(metric == .gpu ? 100 : max(1, (dots.map(\.value).max() ?? 0)*1.1)))
        }
    }

}
