import AppKit
import SwiftUI
import FiioControl
import FiioProtocol

@main
struct FiioControllerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    var body: some Scene {
        MenuBarExtra { MenuView(model: delegate.model) } label: {
            Image(systemName: "hifireceiver")
        }.menuBarExtraStyle(.window)
    }
}

@MainActor
final class Model: ObservableObject {
    @Published private(set) var state: DeviceState?
    @Published private(set) var status = "Estado desconhecido"
    @Published private(set) var automaticRead = UserDefaults.standard.object(forKey: "automaticRead") as? Bool ?? false
    private let controller = Controller()
    private let hud = DirectionHUD()
    private let betterDisplay = BetterDisplayOSD()
    private var timer: Timer?
    private var active = false
    private var blocked = false
    private var busy = false
    private var queue: [(Controller.Action, Bool)] = []
    private var showNextRead = false
    private var awaitingCommandRead = false
    private var primed = false

    func start() {
        betterDisplay.start()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func setActive(_ active: Bool) {
        self.active = active
        if active && !blocked { refresh() }
        if !active { state = nil; primed = false; status = "FiiO não é a saída padrão" }
    }

    func refresh(force: Bool = false, afterAction: Bool = false) {
        if force { blocked = false }
        guard (force || automaticRead), (active || force || afterAction),
              !blocked, !busy, queue.isEmpty else { return }
        execute(.read, show: false)
    }

    func setAutomaticRead(_ enabled: Bool) {
        automaticRead = enabled
        UserDefaults.standard.set(enabled, forKey: "automaticRead")
        if enabled { refresh(force: true) }
        else { status = state == nil ? "Leitura automática desativada" : "Última leitura" }
    }

    func command(_ command: Command, show: Bool = false) {
        blocked = false
        if queue.count >= 30 { status = "Muitos comandos pendentes"; return }
        queue.append((.command(command), show))
        drain()
    }

    func volume(_ value: Int) {
        guard state != nil, (0...99).contains(value) else { return }
        blocked = false
        // Keep the latest slider position, without queuing every drag event.
        if let last = queue.last, case .volume = last.0 { queue.removeLast() }
        queue.append((.volume(value), false))
        drain()
    }

    private func drain() {
        guard !busy, !queue.isEmpty else { return }
        let (action, show) = queue.removeFirst()
        execute(action, show: show)
    }

    private func execute(_ action: Controller.Action, show: Bool) {
        busy = true
        let accepted = controller.perform(action) { [weak self] result in
            guard let self else { return }
            self.busy = false
            switch result {
            case .failure:
                self.state = nil
                self.primed = false
                self.blocked = true
                self.queue.removeAll()
                self.showNextRead = false
                self.status = "Falha ou timeout; clique em Atualizar"
            case .success(let newState):
                if let newState {
                    let previous = self.state
                    self.state = newState
                    self.status = self.automaticRead ? "Conectado" : "Última leitura"
                    if self.showNextRead || (!self.awaitingCommandRead && self.primed && previous != newState) {
                        let routeChanged = previous?.output != newState.output
                        self.showHUD(newState, routeOnly: routeChanged)
                    }
                    self.showNextRead = false
                    self.awaitingCommandRead = false
                    self.primed = true
                } else {
                    if self.automaticRead {
                        self.awaitingCommandRead = true
                        self.showNextRead = self.showNextRead || show
                    } else {
                        self.state = nil
                        self.primed = false
                        self.awaitingCommandRead = false
                        self.showNextRead = false
                        self.status = "Estado desconhecido; clique em Atualizar"
                    }
                }
                if !self.queue.isEmpty {
                    self.drain()
                } else if newState == nil && self.automaticRead {
                    // Give the firmware's interface queue time to apply the action.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                        self?.refresh(afterAction: true)
                    }
                }
            }
        }
        if !accepted { busy = false; status = "Operação ocupada" }
    }

    private func showHUD(_ state: DeviceState, routeOnly: Bool) {
        let message = routeOnly ? state.output.rawValue : "\(state.output.rawValue) · \(state.volume)"
        betterDisplay.show(volume: Double(state.volume), muted: nil, route: state.output.rawValue,
                           routeOnly: routeOnly, headphones: state.output == .po) { [weak self] in
            self?.hud.show(message)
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
        model.start()
        route.onActiveChanged = { [weak self] active in
            Task { @MainActor [weak self] in self?.model.setActive(active) }
        }
        route.start()
        keyTap.shouldConsume = { [route] in route.isFiioActiveSync }
        keyTap.onAction = { [weak self] action in
            Task { @MainActor [weak self] in
                switch action {
                case .volumeUp: self?.model.command(.up, show: true)
                case .volumeDown: self?.model.command(.down, show: true)
                case .toggleOutput: self?.model.command(.toggle, show: true)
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
    @State private var editing = false
    @State private var sliderValue = 0.0
    @State private var initialSliderValue = 0
    @State private var sliderOutput: Output?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("FiiO K11 R2R", systemImage: "hifireceiver").font(.headline)
                Spacer()
                Button { NSApp.terminate(nil) } label: { Image(systemName: "power") }
                    .buttonStyle(.borderless).help("Sair")
            }
            HStack {
                Text(model.status).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Atualizar") { model.refresh(force: true) }.controlSize(.small)
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Volume").fontWeight(.medium)
                    Spacer()
                    Text(editing ? "\(Int(sliderValue.rounded()))" : (model.state.map { "\($0.volume)" } ?? "—"))
                        .monospacedDigit()
                }
                HStack(spacing: 10) {
                    Image(systemName: "speaker.wave.2")
                        .foregroundStyle(.secondary)
                        .frame(width: 20)
                    Slider(value: Binding(
                        get: { editing ? sliderValue : Double(model.state?.volume ?? 0) },
                        set: { sliderValue = $0 }
                    ), in: 0...99, onEditingChanged: { isEditing in
                        if isEditing {
                            sliderValue = Double(model.state?.volume ?? 0)
                            initialSliderValue = Int(sliderValue)
                            sliderOutput = model.state?.output
                            editing = true
                        } else {
                            let value = Int(sliderValue.rounded())
                            editing = false
                            if value != initialSliderValue, sliderOutput == model.state?.output {
                                model.volume(value)
                            }
                        }
                    })
                    .controlSize(.large)
                    .accessibilityLabel("Volume")
                    .disabled(model.state == nil)
                }
            }
            .padding(12)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
            HStack {
                Text("Saída atual")
                Spacer()
                Text(model.state?.output.rawValue ?? "—")
                    .fontWeight(.semibold)
            }
            Picker("Saída", selection: Binding(
                get: { model.state?.output },
                set: { output in
                    guard let output else { return }
                    model.command(output == .po ? .po : .line)
                }
            )) {
                Text("PO").tag(Optional(Output.po))
                Text("LO SE").tag(Optional(Output.line))
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(model.state == nil)
            Toggle("Leitura automática", isOn: Binding(
                get: { model.automaticRead },
                set: { model.setAutomaticRead($0) }
            ))
            .toggleStyle(.switch)
            Text("⌃⌥⌘O alterna a saída").font(.caption).foregroundStyle(.secondary)
        }
        .padding(16).frame(width: 320)
        .onAppear { model.refresh(afterAction: true) }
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
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.textColor = .white
        label.lineBreakMode = .byTruncatingTail
        let symbol: String
        if message == "Volume ↑" { symbol = "speaker.wave.3.fill" }
        else if message == "Volume ↓" { symbol = "speaker.wave.1.fill" }
        else if message == "Alternar saída" { symbol = "arrow.left.arrow.right" }
        else { symbol = "speaker.wave.2.fill" }
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        icon.contentTintColor = .white
        icon.frame = NSRect(x: 15, y: 12, width: 20, height: 20)
        label.frame = NSRect(x: 43, y: 12, width: 119, height: 20)
        let view = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 178, height: 44))
        view.material = .hudWindow
        view.state = .active
        view.wantsLayer = true
        view.layer?.cornerRadius = 22
        view.addSubview(icon)
        view.addSubview(label)
        let panel = NSPanel(contentRect: view.frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = view
        if let screen = NSScreen.main {
            panel.setFrameOrigin(NSPoint(x: screen.frame.midX - 89, y: screen.visibleFrame.maxY - 60))
        }
        panel.orderFrontRegardless()
        self.panel = panel
        let work = DispatchWorkItem { [weak panel] in panel?.orderOut(nil) }
        dismiss = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }
}
