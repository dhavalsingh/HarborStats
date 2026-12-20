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
