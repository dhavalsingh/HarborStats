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
        print("SSH arguments and collector checks passed.")
    }
}
