import AppKit
import Foundation
import os.log

/// Presents the volume OSD through BetterDisplay when it is running, falling
/// back to the internal `VolumeHUD` otherwise. Uses BetterDisplay's documented
/// Swift integration transport (DistributedNotificationCenter), never the CLI.
///
/// The request's `title`/`text` values are wrapped in double quotes because the
/// specifier parser needs them for values containing spaces; the quotes are
/// syntax and are not rendered by BetterDisplay.
final class BetterDisplayOSD {
    private enum State {
        case unknown
        case available
        case unavailable
    }

    private struct Response: Decodable {
        let uuid: String?
        let result: Bool?
    }

    private static let bundleIdentifier = "pro.betterdisplay.BetterDisplay"
    private static let requestName = Notification.Name("pro.betterdisplay.BetterDisplay.request")
    private static let responseName = Notification.Name("pro.betterdisplay.BetterDisplay.response")
    private static let launchedName = Notification.Name("pro.betterdisplay.BetterDisplay.launched")
    private static let terminatedName = Notification.Name("pro.betterdisplay.BetterDisplay.terminated")

    private let logger = Logger(subsystem: "fiio.controller", category: "BetterDisplayOSD")
    private let center = DistributedNotificationCenter.default()
    private var state: State = .unknown
    private var distributedObservers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private var started = false

    private var probeUUID: String?
    private var probeWork: DispatchWorkItem?

    private var osdUUID: String?
    private var osdFallback: (() -> Void)?
    private var osdWork: DispatchWorkItem?

    func start() {
        guard !started else { return }
        started = true

        distributedObservers.append(center.addObserver(
            forName: Self.responseName, object: nil, queue: .main
        ) { [weak self] in
            self?.handleResponse($0)
        })
        distributedObservers.append(center.addObserver(
            forName: Self.launchedName, object: nil, queue: .main
        ) { [weak self] _ in
            self?.state = .unknown
            self?.probe()
        })
        distributedObservers.append(center.addObserver(
            forName: Self.terminatedName, object: nil, queue: .main
        ) { [weak self] _ in
            self?.state = .unavailable
        })

        let workspace = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(workspace.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier == Self.bundleIdentifier else { return }
            self?.state = .unknown
            self?.probe()
        })
        workspaceObservers.append(workspace.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier == Self.bundleIdentifier else { return }
            self?.state = .unavailable
        })

        if isRunning {
            probe()
        } else {
            state = .unavailable
        }
    }

    /// Shows the OSD, or calls `fallback` when BetterDisplay is not available or
    /// does not acknowledge the request in time.
    func show(volume: Double?, muted: Bool?, route: String?, routeOnly: Bool = false,
              headphones: Bool = false, fallback: @escaping () -> Void) {
        guard state != .unavailable, isRunning else {
            state = .unavailable
            fallback()
            return
        }

        cancelPendingOSD()
        let uuid = UUID().uuidString
        let (osd, specifier) = payload(volume: volume, muted: muted, route: route,
                                       routeOnly: routeOnly, headphones: headphones)
        osdUUID = uuid
        osdFallback = fallback

        let work = DispatchWorkItem { [weak self] in
            guard let self, self.osdUUID == uuid else { return }
            self.osdUUID = nil
            self.osdFallback = nil
            self.state = .unavailable
            self.logger.debug("BetterDisplay OSD timed out")
            fallback()
        }
        osdWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
        send(["perform"], ["osd": osd ?? NSNull(), "specifier": specifier], uuid: uuid)
    }

    // MARK: - Payload

    private func payload(volume: Double?, muted: Bool?, route: String?, routeOnly: Bool,
                         headphones: Bool) -> (String?, String) {
        let deviceTitle = route.map { "K11 R2R · \($0)" } ?? "K11 R2R"
        if routeOnly {
            let icon = headphones ? "headphones" : "hifispeaker.2"
            return (nil, "custom,icon=\(icon),text=\(quoted(route ?? "K11 R2R")),style=classic,segmented=off,showValue=off")
        }
        let title = quoted(deviceTitle)
        let style = "style=classic,segmented=on"
        if muted ?? false {
            return ("on", "mute,title=\(title),text=\"mudo\",\(style)")
        }
        let fraction = max(0, min(1, (volume ?? 0) / 99))
        return (String(format: "%.3f", fraction),
                "volume,style=underMenuBar,title=\(title),rounded=off,segmented=off,showValue=off,showDeviceName=on")
    }

    /// Quotes a specifier value; the parser strips the quotes, so they never
    /// appear in the OSD.
    private func quoted(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    // MARK: - Transport

    private func send(_ commands: [String], _ parameters: [String: Any], uuid: String) {
        let request: [String: Any] = ["uuid": uuid, "commands": commands, "parameters": parameters]
        guard let data = try? JSONSerialization.data(withJSONObject: request),
              let json = String(data: data, encoding: .utf8) else { return }
        center.postNotificationName(Self.requestName, object: json,
                                    userInfo: nil, deliverImmediately: true)
    }

    private func probe() {
        guard isRunning, probeUUID == nil else { return }
        let uuid = UUID().uuidString
        probeUUID = uuid
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.probeUUID == uuid else { return }
            self.probeUUID = nil
            self.state = .unavailable
            self.logger.debug("BetterDisplay integration probe timed out")
        }
        probeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
        send(["get"], ["proAvailable": NSNull()], uuid: uuid)
    }

    private func handleResponse(_ notification: Notification) {
        guard let json = notification.object as? String,
              let data = json.data(using: .utf8),
              let response = try? JSONDecoder().decode(Response.self, from: data),
              let uuid = response.uuid else { return }

        if uuid == probeUUID {
            probeWork?.cancel()
            probeWork = nil
            probeUUID = nil
            let ok = response.result == true
            state = ok ? .available : .unavailable
            logger.debug("BetterDisplay integration probe result=\(ok)")
            return
        }

        guard uuid == osdUUID else { return }
        osdWork?.cancel()
        osdWork = nil
        osdUUID = nil
        let fallback = osdFallback
        osdFallback = nil
        if response.result == true {
            state = .available
        } else {
            state = .unavailable
            logger.debug("BetterDisplay OSD rejected; using the internal HUD")
            fallback?()
        }
    }

    private func cancelPendingOSD() {
        osdWork?.cancel()
        osdWork = nil
        osdUUID = nil
        osdFallback = nil
    }

    private var isRunning: Bool {
        NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier == Self.bundleIdentifier
        }
    }
}
