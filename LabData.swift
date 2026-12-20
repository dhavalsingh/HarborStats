import Foundation

struct LabSource: Codable, Equatable {
    var file = ""
    var unit = ""
    var archive = ""

    var valid: Bool {
        (file.isEmpty || Server.validPath(file)) && (unit.isEmpty || ModelInfo.validID(unit))
            && (archive.isEmpty || (!unit.isEmpty && Server.validPath(archive)))
    }

    func arguments(id: String, control: String) throws -> [String] {
        guard valid, ModelInfo.validID(id), Server.validPath(control) else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        return [id, control] + [unit, archive].filter { !$0.isEmpty }
    }

    static func key(_ server: Server, _ id: String) -> String {
        "lab.\(server.user)@\(server.host):\(server.port)/\(id)"
    }

    static func load(_ server: Server, _ id: String) -> Self {
        let data = UserDefaults.standard.data(forKey: key(server, id)) ?? Data()
        return (try? JSONDecoder().decode(Self.self, from: data)) ?? Self()
    }

    func save(_ server: Server, _ id: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key(server, id))
    }
}

struct LabPoint: Decodable, Identifiable {
    var id: Double { timestamp }
    var date: Date { Date(timeIntervalSince1970: timestamp) }
    let timestamp: Double
    let state, backend: String
    let gpuState: String?
    let gpu, vramUsed, vramTotal, ramUsed, ramTotal, rssBytes, vramBytes, gttBytes: Double?
    let promptTps, generationTps, sampleEpoch, kvEpoch: Double?
    let kvTokens, context, promptTokens, generatedTokens: Int?
    let historicalWeightsBytes, historicalGPUWeightsBytes, historicalKVBytes: Double?
    let historicalComputeBytes, historicalGPUComputeBytes, historicalOffloadedLayers: Double?
}

struct Tensor: Decodable, Identifiable {
    let name, quant: String
    let shape: [Int]
    let bytes: Double?
    let layer: Int?
    var id: String { name }
    var role: String {
        if name.contains("norm") { return "Normalization rescales features to keep their magnitudes stable." }
        if name.contains("attn_q") { return "Query projects the current token into what it will look for." }
        if name.contains("attn_k") { return "Key builds the features that later queries can match against." }
        if name.contains("attn_v") { return "Value carries information that attention retrieves from earlier tokens." }
        if name.contains("attn") { return "Attention mixes information from tokens in context." }
        if name.contains("ffn") { return "The feed-forward network transforms features within each token." }
        if name.contains("embd") { return "Embeddings map each token ID to a vector of features." }
        if name.contains("output") { return "The output projection produces scores for candidate next tokens." }
        return "A learned parameter stored in the model file."
    }
}

struct GGUF: Decodable {
    let architecture: String
    let layers: Int
    let kvHeads, keyLength, valueLength, context: Int?
    let tensors: [Tensor]

    var perToken: Double? {
        guard ["qwen2", "qwen3", "llama"].contains(architecture),
              let kvHeads, let keyLength, let valueLength, layers > 0, kvHeads > 0,
              keyLength > 0, valueLength > 0 else { return nil }
        return 2 * Double(layers) * Double(kvHeads) * (Double(keyLength) + Double(valueLength))
    }

    var weightBytes: Double? {
        guard !tensors.isEmpty, tensors.allSatisfy({ $0.bytes != nil }) else { return nil }
        return tensors.compactMap(\.bytes).reduce(0, +)
    }

    // Model the last N transformer blocks. Embeddings and output stay on the host.
    func budget(context: Int, offload: Int) -> (gpu: Double, host: Double)? {
        guard let total = weightBytes, let perToken, context > 0, (0...layers).contains(offload) else { return nil }
        let moved = tensors.filter { ($0.layer ?? -1) >= layers - offload }.compactMap(\.bytes).reduce(0, +)
        let kv = Double(context) * perToken
        let gpu = moved + kv * Double(offload) / Double(layers)
        return (gpu, total + kv - gpu)
    }
}

enum LabMetric: String, CaseIterable, Identifiable {
    case gpu = "GPU busy", vram = "Device VRAM", process = "Model VRAM", ram = "Model RAM"
    case host = "Host RAM", prompt = "Prompt", decode = "Decode"
    var id: Self { self }
    func value(_ p: LabPoint) -> Double? {
        switch self {
        case .gpu: return p.gpu
        case .vram: return p.vramUsed
        case .process: return p.vramBytes
        case .ram: return p.rssBytes
        case .host: return p.ramUsed
        case .prompt: return p.promptTps
        case .decode: return p.generationTps
        }
    }
    var unit: String {
        switch self {
        case .gpu: return "%"
        case .prompt, .decode: return "tok/s"
        default: return "MiB"
        }
    }
    func format(_ n: Double?) -> String {
        guard let n else { return "—" }
        if unit == "MiB" { return size(n) }
        return String(format: "%.1f", n) + " " + unit
    }
    func delta(_ a: LabPoint, _ b: LabPoint) -> String {
        guard let x = value(a), let y = value(b) else { return "—" }
        return String(format: "%+.1f ", (y-x) / (unit == "MiB" ? 1048576 : 1)) + (self == .gpu ? "pp" : unit)
    }
}

struct LabDot {
    let date: Date
    let value: Double
    let series: Int

    static func plot(_ points: [LabPoint], metric: LabMetric) -> [Self] {
        guard let first = points.first else { return [] }
        var seen = Set<Double>()
        var series = 0
        var previous = first.timestamp
        return points.compactMap { point in
            guard let value = metric.value(point) else { series += 1; return nil }
            if metric == .prompt || metric == .decode {
                guard let epoch = point.sampleEpoch, epoch >= first.timestamp - 4,
                      seen.insert(epoch).inserted else { return nil }
                return Self(date: Date(timeIntervalSince1970: epoch), value: value, series: series)
            }
            if point.timestamp - previous > 8 { series += 1 }
            previous = point.timestamp
            return Self(date: point.date, value: value / (metric.unit == "MiB" ? 1048576 : 1), series: series)
        }
    }
}
