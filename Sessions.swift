import SwiftUI
import SwiftTerm

struct Console: NSViewRepresentable {
    let arguments: [String]
    let selected: Bool
    let disconnected: () -> Void

    @MainActor final class Input: TerminalViewDelegate {
        // Forward keyboard and resize events, but deny remote clipboard requests.
        func send(source: TerminalView, data: ArraySlice<UInt8>) {
            (source as? LocalProcessTerminalView)?.send(source: source, data: data)
        }
        func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
            (source as? LocalProcessTerminalView)?.sizeChanged(source: source, newCols: newCols, newRows: newRows)
        }
        func clipboardRead(source: TerminalView) -> Data? { nil }
        func clipboardCopy(source: TerminalView, content: Data) {}
        func scrolled(source: TerminalView, position: Double) {}
        func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
        func setTerminalTitle(source: TerminalView, title: String) {}
        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    }

    @MainActor final class Coordinator: LocalProcessTerminalViewDelegate {
        let input = Input()
        var selected = false
        var ended: (() -> Void)?
        func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
        func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}
        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
        func processTerminated(source: TerminalView, exitCode: Int32?) { ended?() }
        func processFailedToStart(source: TerminalView, error: LocalProcessError) { ended?() }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> LocalProcessTerminalView {
        let view = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: 720, height: 500))
        view.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        view.nativeBackgroundColor = .black
        view.nativeForegroundColor = .white
        view.terminalDelegate = context.coordinator.input
        view.processDelegate = context.coordinator
        context.coordinator.ended = disconnected
        var environment = SwiftTerm.Terminal.getEnvironmentVariables()
        if let socket = ProcessInfo.processInfo.environment["SSH_AUTH_SOCK"] {
            environment.append("SSH_AUTH_SOCK=" + socket)
        }
        view.startProcess(executable: "/usr/bin/ssh", args: arguments, environment: environment)
        return view
    }

    func updateNSView(_ view: LocalProcessTerminalView, context: Context) {
        let delegate = context.coordinator
        guard delegate.selected != selected else { return }
        delegate.selected = selected
        view.isHidden = !selected
        if selected {
            DispatchQueue.main.async {
                if delegate.selected { view.window?.makeFirstResponder(view) }
            }
        }
    }

    static func dismantleNSView(_ view: LocalProcessTerminalView, coordinator: Coordinator) {
        coordinator.ended = nil
        coordinator.selected = false
        view.processDelegate = nil
        view.terminate()
    }
}

struct SessionPane: View {
    let arguments: [String]
    let selected: Bool
    let resume: UUID?
    @State private var ended = false
    @State private var attempt = UUID()

    var body: some View {
        Console(arguments: arguments, selected: selected) { ended = true }
            .id(attempt).padding(10).background(.black).clipShape(RoundedRectangle(cornerRadius: 12))
            .onChange(of: resume) { _, _ in
                if ended { ended = false; attempt = UUID() }
            }
            .overlay(alignment: .bottom) {
                if ended {
                    Button("Reconnect") { ended = false; attempt = UUID() }
                        .buttonStyle(.borderedProminent).padding()
                }
            }
    }
}

struct PowerControl: View {
    let server: Server
    @State private var pending: PowerAction?
    @State private var confirmed: PowerAction?

    var body: some View {
        Menu {
            ForEach(PowerAction.allCases) { action in
                Button(action.rawValue + "…") { pending = action }
            }
        } label: { Image(systemName: "power") }
        .menuIndicator(.hidden).fixedSize().help("Server power")
        .alert(item: $pending) { action in
            Alert(title: Text("\(action.rawValue) \(server.host)?"),
                  message: Text(action.warning),
                  primaryButton: .cancel(),
                  secondaryButton: .destructive(Text(action.rawValue)) { confirmed = action })
        }
        .sheet(item: $confirmed) { action in
            PowerRequest(action: action, server: server)
        }
    }
}

private struct PowerRequest: View {
    let action: PowerAction
    let server: Server
    @Environment(\.dismiss) var dismiss
    @State private var finished = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("\(action.rawValue) · \(server.host)").font(.headline)
            Text(finished ? "SSH ended. Check Stats for server availability." :
                    "The server may request authentication or disconnect. Closing this window cannot undo a request already sent.")
                .fixedSize(horizontal: false, vertical: true)
            Console(arguments: action.arguments(for: server), selected: true) { finished = true }
                .frame(height: 180)
            HStack {
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(20).frame(width: 580)
    }
}
