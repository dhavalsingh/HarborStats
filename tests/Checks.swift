import Foundation

@main
struct Checks {
    static func main() throws {
        let server = Server(host: "node.example", user: "viewer")
        assert(server.valid)
        assert(server.arguments.last == "viewer@node.example")
        assert(server.arguments.contains("-oStrictHostKeyChecking=yes"))
        var routed = server
        routed.address = "192.0.2.5"
        assert(routed.arguments.contains("-oHostKeyAlias=node.example"))
        routed.port = "2022"
        assert(routed.arguments.contains("-oHostKeyAlias=[node.example]:2022"))
        assert(routed.arguments.contains("-oHostName=192.0.2.5"))
        for input in ["-F", "a;b", "a'b", "a b", "a\nb", "$(id)", "a@b"] {
            assert(!Server(host: input, user: server.user).valid)
            assert(!Server(host: server.host, user: input).valid)
            assert(!Server(host: server.host, user: server.user, address: input).valid)
        }
        for port in ["", "0", "65536", "22 -v"] {
            assert(!Server(host: server.host, user: server.user, port: port).valid)
        }

        for bad in ["pi", "~/", "/bin/sh -c", "~/bin/../pi", "/a;b", "~/$(id)", "/x\ny", "/x|y"] {
            assert(!Server.validPath(bad))
        }
        assert(Server.validPath("~/.local/bin/chat-tool"))
        assert(Server.validPath("/usr/bin/agent"))
        assert(server.interactive("").last == "viewer@node.example")
        assert(server.interactive("~/bin/chat").suffix(2) == ["viewer@node.example", "~/bin/chat"])
        assert(server.interactive("").contains("-tt"))
        assert(Launchers().initial == .stats)
        assert(Launchers(paths: [.pi: "~/bin/chat"]).initial == .pi)

        assert(PowerAction.sleep.arguments(for: server).last == "/usr/bin/systemctl suspend")
        assert(PowerAction.shutdown.arguments(for: server).last == "/usr/bin/systemctl poweroff")
        for bad in ["", "Name", ".bad", "-a", "a/b", "a b", "id;exit", "id\n", String(repeating: "a", count: 41)] {
            assert(!ModelInfo.validID(bad))
            assert(ModelAction.start.command(path: "/bin/manager", id: bad) == nil)
        }
        assert(ModelAction.stop.command(path: "bad path", id: "demo") == nil)
        assert(ModelAction.setDefault.command(path: "~/bin/models", id: "demo-1.0") == "~/bin/models default demo-1.0")
        let fixture = #"""
        {"id":"demo","model":"Demo","backend":"CPU","state":"idle","enabled":true,"default":true,"installed":true,
         "context":4096,"rssBytes":100,"promptTps":10,"generationTps":2,"sampleEpoch":1700000000,"generatedTokens":10,"promptTokens":30}
        """#
        func decision(_ state: String) throws -> String? {
            let json = fixture.replacingOccurrences(of: "idle", with: state)
            return try Workspace.modelToStart([JSONDecoder().decode(ModelInfo.self, from: Data(json.utf8))])
        }
        let stopped = try decision("stopped")
        assert(stopped == "demo")
        for state in ["active", "loading", "asleep", "idle"] {
            let action = try decision(state)
            assert(action == nil)
        }
        do {
            _ = try decision("unavailable")
            assertionFailure("Unexpected startup")
        } catch {}
        let sample = try JSONDecoder().decode(Sample.self, from: FileHandle.standardInput.readDataToEndOfFile())
        assert(sample.cpu == 25 && sample.uptime == 800 && sample.gpu == nil)
        assert(sample.ramUsed == 5000 * 1024 && sample.ramTotal == 8000 * 1024)
        assert(sample.diskUsed == 20000 && sample.diskTotal == 100000)
        assert(sample.processes.count == 1)
        let process = sample.processes[0]
        assert(process.pid == 45 && process.name == "test ) worker")
        assert(process.cpu == 40 && process.ram == 8 * 4096)
        let source = LabSource(file: "~/models/example.gguf", unit: "demo", archive: "~/demo.log")
        let args = try source.arguments(id: "demo", control: "~/bin/models")
        assert(args == ["demo", "~/bin/models", "demo", "~/demo.log"])
        assert(!LabSource(unit: "a;id").valid)
        assert(!LabSource(file: "/tmp/../secrets").valid)
        assert(!LabSource(archive: "/tmp/log").valid)
        let tensors = [Tensor(name: "shared", quant: "F32", shape: [4], bytes: 16, layer: nil),
                       Tensor(name: "blk.1.ffn", quant: "F32", shape: [10], bytes: 40, layer: 1)]
        let model = GGUF(architecture: "qwen3", layers: 2, kvHeads: 2, keyLength: 8, valueLength: 8,
                         context: 256, tensors: tensors)
        assert(model.perToken == 128)
        assert(model.budget(context: 256, offload: 0)?.gpu == 0)
        assert(model.budget(context: 256, offload: 1)?.gpu == 16424)
        assert(model.budget(context: 256, offload: 2)?.host == 16)
        assert(model.budget(context: 256, offload: 3) == nil)
        func point(_ time: Int, _ gpu: String) throws -> LabPoint {
            let json = """
            {"timestamp":\(time),"state":"idle","backend":"CPU","gpu":\(gpu),"promptTps":7,"sampleEpoch":1}
            """
            return try JSONDecoder().decode(LabPoint.self, from: Data(json.utf8))
        }
        let history = try [point(1, "7"), point(4, "null"), point(7, "8"), point(30, "10")]
        assert(LabDot.plot(history, metric: .gpu).map(\.series) == [0, 1, 2])
        assert(LabDot.plot(history, metric: .prompt).count == 1)
        print("SSH, collector and inference lab checks passed.")
    }
}
