import AppKit
import SwiftUI
import FiioControl
import FiioProtocol

@main
struct FiioControllerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuView(model: delegate.model)
        } label: {
            Image(systemName: "hifireceiver")
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class Model: ObservableObject {
    @Published var status = "Estado do aparelho desconhecido"
    @Published var busy = false
    private let controller = Controller()
    private let hud = DirectionHUD()

    func send(_ command: Command, showHUD: Bool = false) {
        guard !busy else {
            status = "Aguarde o comando anterior"
            return
        }
        busy = true
        status = "Enviando…"
        let accepted = controller.send(command) { [weak self] result in
            guard let self else { return }
            self.busy = false
            switch result {
            case .success:
                self.status = "Ponte respondeu; ação não confirmada"
                if showHUD {
                    switch command {
                    case .up: self.hud.show("Volume ↑")
                    case .down: self.hud.show("Volume ↓")
                    case .toggle: self.hud.show("Alternar saída")
                    default: break
                    }
                }
            case .failure:
                self.status = "Falha ou tempo esgotado; confira o aparelho"
            }
        }
        if !accepted {
            busy = false
            status = "Aguarde o comando anterior"
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = Model()
    private let route = AudioRouteMonitor()
    private let keyTap = VolumeKeyTap()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        route.start()
        keyTap.shouldConsume = { [route] in route.isFiioActiveSync }
        keyTap.onAction = { [weak self] action in
            Task { @MainActor [weak self] in
                switch action {
                case .volumeUp: self?.model.send(.up, showHUD: true)
                case .volumeDown: self?.model.send(.down, showHUD: true)
                case .toggleOutput: self?.model.send(.toggle, showHUD: true)
                case .mute: break
                }
            }
        }
        keyTap.startWithPermission()
    }

    func applicationWillTerminate(_ notification: Notification) { keyTap.stop() }
}

struct MenuView: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("FiiO K11 R2R", systemImage: "hifireceiver").font(.headline)
                Spacer()
                Button { NSApp.terminate(nil) } label: { Image(systemName: "power") }
                    .buttonStyle(.borderless)
                    .help("Sair")
            }
            Text(model.status).font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Volume −") { model.send(.down) }
                Button("Volume +") { model.send(.up) }
            }.disabled(model.busy)
            HStack {
                Button("PO") { model.send(.po) }
                Button("LO SE") { model.send(.line) }
                Button("Alternar") { model.send(.toggle) }
            }.disabled(model.busy)
            Text("⌃⌥⌘O alterna a saída. Volume e saída atuais não podem ser lidos.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(width: 320)
    }
}

@MainActor
final class DirectionHUD {
    private var panel: NSPanel?
    private var dismiss: DispatchWorkItem?

    func show(_ message: String) {
        dismiss?.cancel()
        panel?.orderOut(nil)
        let label = NSTextField(labelWithString: message)
        label.font = .systemFont(ofSize: 16, weight: .medium)
        label.textColor = .white
        label.alignment = .center
        label.frame = NSRect(x: 12, y: 15, width: 176, height: 22)
        let view = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 200, height: 52))
        view.material = .hudWindow
        view.state = .active
        view.wantsLayer = true
        view.layer?.cornerRadius = 14
        view.addSubview(label)
        let panel = NSPanel(contentRect: view.frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = view
        if let screen = NSScreen.main {
            panel.setFrameOrigin(NSPoint(x: screen.frame.midX - 100, y: screen.visibleFrame.maxY - 68))
        }
        panel.orderFrontRegardless()
        self.panel = panel
        let work = DispatchWorkItem { [weak panel] in panel?.orderOut(nil) }
        dismiss = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }
}
