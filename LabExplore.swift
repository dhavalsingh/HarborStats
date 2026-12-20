import SwiftUI

func amount(_ bytes: Double?) -> String {
    guard let bytes else { return "—" }
    if bytes < 1048576 { return String(format: "%.1f KiB", bytes / 1024) }
    return size(bytes)
}

struct MemoryView: View {
    let point: LabPoint?
    let file: GGUF?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Label("Last measurement", systemImage: "memorychip").font(.headline)
                HStack {
                    entry("Host RAM", point?.ramUsed, "of " + amount(point?.ramTotal))
                    entry("Process RAM", point?.rssBytes, "Resident pages")
                    entry("Process VRAM", point?.vramBytes, "DRM clients")
                    entry("GPU host memory", point?.gttBytes, "DRM · GTT")
                }
                Text("RAM includes shared pages. VRAM is memory on the GPU. GTT is host memory mapped for GPU use. These counters can overlap, so avoid adding them together.")
                Divider()
                Label("Estimated from the model file", systemImage: "square.stack.3d.up").font(.headline)
                HStack {
                    entry("Weights", file?.weightBytes, "Tensor payload")
                    entry("KV per token", file?.perToken, "FP16 keys + values")
                    entry("KV at capacity", file?.perToken.flatMap { rate in point?.context.map { Double($0)*rate } },
                          point?.context.map { "\($0) tokens" } ?? "Context unavailable")
                    entry("Last slot estimate", file?.perToken.flatMap { rate in point?.kvTokens.map { Double($0)*rate } },
                          point?.kvTokens.map { "\($0) tokens" } ?? "No completion count")
                }
                Text("Weights store learned parameters. The key/value cache saves earlier attention features so each new token can use them. Capacity estimates a full reservation. Live occupancy is unavailable.")
                if let epoch = point?.kvEpoch {
                    Text("Last slot · " + Date(timeIntervalSince1970: epoch).formatted() + " · Based on the service’s completion count. Eviction, reuse and extra slots can change actual usage.")
                        .foregroundStyle(.secondary)
                }
                Divider()
                Label("Historical startup report", systemImage: "clock.arrow.circlepath").font(.headline)
                if let p = point, p.historicalKVBytes != nil || p.historicalComputeBytes != nil {
                    HStack {
                        entry("Weight buffers", p.historicalWeightsBytes, "GPU " + amount(p.historicalGPUWeightsBytes))
                        entry("KV reserved", p.historicalKVBytes, "All devices")
                        entry("Compute buffers", p.historicalComputeBytes, "GPU " + amount(p.historicalGPUComputeBytes))
                    }
                    Text("These allocations came from a previous run with the same context size. Compute buffers hold temporary results. Mapped and copied weights may appear in more than one buffer.")
                } else {
                    Text("No matching report. Live compute and KV allocations are unavailable. A verbose startup report can show scratch space for intermediate calculations.")
                        .foregroundStyle(.secondary)
                }
                Text("A dash means unavailable. Sources include Linux memory counters, AMD driver statistics, the model helper and optional service records.").font(.callout).foregroundStyle(.secondary)
            }.padding(.trailing, 8).textSelection(.enabled)
        }
    }

    func entry(_ name: String, _ bytes: Double?, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).font(.callout)
            Text(amount(bytes)).font(.title2.bold())
            Text(note).font(.callout).foregroundStyle(.secondary)
        }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct TensorExplorer: View {
    let file: GGUF
    @State private var block = 0
    @State private var query = ""
    @State private var selected: String?

    var body: some View {
        let rows = file.tensors.filter { t in
            query.isEmpty ? (t.layer ?? -1) == block : t.name.localizedCaseInsensitiveContains(query)
        }
        let current = rows.first(where: { $0.name == selected }) ?? rows.first
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(file.architecture.uppercased()).fontWeight(.semibold)
                Text("\(file.layers) layers · \(file.tensors.count) tensors · \(amount(file.weightBytes))")
                Spacer()
                TextField("Search all tensors", text: $query).textFieldStyle(.roundedBorder).frame(width: 195)
                if !query.isEmpty { Button("Clear") { query = "" } }
            }
            ScrollView(.horizontal) {
                HStack(spacing: 5) {
                    ForEach(-1..<file.layers, id: \.self) { index in
                        Button(index == -1 ? "Shared" : String(index)) {
                            block = index
                            selected = nil
                            query = ""
                        }.buttonStyle(.bordered)
                            .background(index == block && query.isEmpty ? Color.teal.opacity(0.28) : .clear, in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            }
            HStack(spacing: 18) {
                List(rows, selection: $selected) { tensor in
                    HStack {
                        Text(tensor.name).font(.system(.callout, design: .monospaced))
                        Spacer()
                        Text(tensor.quant).foregroundStyle(.secondary)
                        Text(amount(tensor.bytes)).frame(width: 82, alignment: .trailing)
                    }.padding(.vertical, 3).tag(tensor.name)
                }.listStyle(.bordered)
                if let t = current {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(t.name).font(.headline).textSelection(.enabled)
                            Text(t.role)
                            Divider()
                            Text(t.shape.map(String.init).joined(separator: " × ")).font(.title2.bold())
                            Text("Shape in GGML order. Multiply the dimensions to count values.")
                            Text(t.quant + " · " + amount(t.bytes)).font(.headline)
                            Text("Quantization packs weights into fewer bits. Estimated bytes use the encoding’s block size, including scales and excluding file padding.")
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(width: 280)
                }
            }
            Text("A layer is one repeated processing block. Each tensor is a grid of learned numbers. This view reads the GGUF directory only. It cannot show which neurons fired.").foregroundStyle(.secondary)
        }
    }
}

struct Simulator: View {
    let file: GGUF
    let context: Int?
    let capacity: Double?
    @State private var length = 4096.0
    @State private var offload = 0.0

    var body: some View {
        let limit = max(256, min(1048576, file.context ?? 65536))
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Label("Simulation only", systemImage: "slider.horizontal.3").font(.headline).foregroundStyle(.orange)
                    Text("No settings change on the server.")
                    Spacer()
                    Button("Reset") { reset(limit) }
                }
                Text("Longer context stores more token history. Moving transformer blocks to the GPU shifts their weights and cache into VRAM.")
                HStack {
                    Text("Context length").frame(width: 135, alignment: .leading)
                    Slider(value: $length, in: 128...Double(limit), step: 128)
                    Text("\(Int(length)) tokens").frame(width: 115, alignment: .trailing)
                }
                HStack {
                    Text("GPU blocks").frame(width: 135, alignment: .leading)
                    Slider(value: $offload, in: 0...Double(file.layers), step: 1)
                    Text("\(Int(offload)) of \(file.layers)").frame(width: 115, alignment: .trailing)
                }
                if let budget = file.budget(context: Int(length), offload: Int(offload)) {
                    let total = budget.host + budget.gpu
                    HStack {
                        Label("Host  " + amount(budget.host), systemImage: "cpu").foregroundStyle(.blue)
                        Spacer()
                        Label("GPU  " + amount(budget.gpu), systemImage: "display").foregroundStyle(.teal)
                    }.font(.title3.bold())
                    GeometryReader { geo in
                        Capsule().fill(.teal).overlay(alignment: .leading) {
                            Rectangle().fill(.blue).frame(width: geo.size.width * budget.host / max(1, total))
                        }.clipShape(Capsule())
                    }.frame(height: 20)
                    Text("Weights  \(amount(file.weightBytes))   +   FP16 KV  \(amount(file.perToken.map { $0 * length }))   =   \(amount(total))")
                        .font(.headline)
                    if let capacity {
                        Text(budget.gpu > capacity ? "Exceeds the device’s total VRAM of \(amount(capacity))." :
                                "Device capacity is \(amount(capacity)). Leave room for other processes and temporary buffers.")
                            .foregroundStyle(budget.gpu > capacity ? Color.orange : .secondary)
                    }
                    Divider()
                    Text("How the estimate works").font(.headline)
                    Text("Each token uses \(file.layers) layers × \(file.kvHeads ?? 0) KV heads × (\(file.keyLength ?? 0) key + \(file.valueLength ?? 0) value elements) × 2 bytes. Each offloaded layer takes its share of that cache.")
                    Text("This assumes one sequence and moves the last blocks first. Shared tensors stay on the host. Padding, compute buffers, copies and driver overhead are excluded. This cannot predict speed or guarantee a fit.").foregroundStyle(.secondary)
                } else { Text("Missing tensor sizes or unsupported attention layout. No estimate available.") }
            }.padding(.horizontal, 6)
        }.onAppear { reset(limit) }
    }

    func reset(_ limit: Int) {
        length = Double(max(128, min(limit, context ?? 4096)))
        offload = 0
    }
}
