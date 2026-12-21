import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation
import IOKit.hid
import os.log

enum KeyAction {
    case volumeUp
    case volumeDown
    case mute
    /// Toggles the physical output route.
    case toggleOutput
}

/// CGEventTap for the volume/mute keys, modeled on UniDesk's KeyInterceptor.
///
/// Volume keys can arrive through TWO paths:
///   1. **keyDown/keyUp events** (types 10/11) — keycodes 128/129 (and mute 130),
///      the path used on macOS Tahoe 26+; legacy kVK codes 72/73/74 may appear too.
///   2. **NX_SYSDEFINED events** (type 14) — subtype 8 with NX_KEYTYPE_SOUND_UP (0),
///      SOUND_DOWN (1) and MUTE (7) packed in data1; the pre-Tahoe path.
///
/// The tap consumes volume events only while `shouldConsume()` is true (K11 is the
/// system output); otherwise everything passes through untouched. Volume key
/// *key-ups* are swallowed as well — otherwise macOS applies its own volume
/// change on key-up even when the key-down was consumed.
final class VolumeKeyTap {
    /// Dispatched on the main run loop after a key-down is consumed.
    var onAction: ((KeyAction) -> Void)?
    /// Synchronous swallow decision, consulted from the tap callback.
    var shouldConsume: (() -> Bool)?

    private static let nxSystemDefined = 14
    private static let nxKeyTypeSoundUp = 0
    private static let nxKeyTypeSoundDown = 1
    private static let nxKeyTypeMute = 7

    /// Shortcut that toggles the output route: Control-Option-Command-O.
    private static let shortcutKeyCode: Int64 = 31
    private static let shortcutFlags: CGEventFlags = [.maskControl, .maskAlternate, .maskCommand]

    private static let keycodeVolumeUp: Int64 = 128
    private static let keycodeVolumeDown: Int64 = 129
    private static let keycodeMute: Int64 = 130
    private static let keycodeVolumeUpLegacy: Int64 = 72
    private static let keycodeVolumeDownLegacy: Int64 = 73
    private static let keycodeMuteLegacy: Int64 = 74

    private let logger = Logger(subsystem: "fiio.controller", category: "KeyTap")
    private var port: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var permissionTimer: Timer?
    /// Both delivery paths can fire for one press; identical actions within
    /// a few milliseconds on *different* paths are treated as the same press.
    private var lastAction: (action: KeyAction, path: Path, at: TimeInterval)?
    private var started = false

    private enum Path: Equatable {
        case keyEvent
        case systemDefined
        /// Carbon hotkey (survives Secure Input, unlike the event tap).
        case hotKey
    }

    private var hotKeyRef: EventHotKeyRef?
    private var hotKeyHandlerRef: EventHandlerRef?

    func startWithPermission() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        let accessibility = AXIsProcessTrustedWithOptions(options as CFDictionary)
        // The output shortcut needs no input permission (Carbon). The volume
        // keys usually arrive as system-defined media events, but macOS 26+
        // can deliver them as ordinary keyDown (128/129/130), which needs
        // Input Monitoring; request it so the analogue control keeps working.
        let inputMonitoring = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)
        logger.notice("permissions accessibility=\(accessibility) inputMonitoring=\(inputMonitoring.rawValue)")

        if inputMonitoring != kIOHIDAccessTypeGranted {
            IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        }
        if accessibility {
            startTap()
        } else {
            logger.notice("Accessibility permission missing — waiting for the user to grant it")
        }
        if !accessibility || inputMonitoring != kIOHIDAccessTypeGranted {
            startPermissionTimer()
        }
        registerOutputHotKey()
        logger.notice("consume initial=\(self.shouldConsume?() == true)")
    }

    /// Registers ⌃⌥⌘O with Carbon. Secure Input starves every CGEventTap while
    /// it is active (it can stay on after unlocking, held by loginwindow), but
    /// `RegisterEventHotKey` is handled by the WindowServer and keeps working.
    private func registerOutputHotKey() {
        guard hotKeyRef == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, _, userData -> OSStatus in
            guard let userData else { return noErr }
            let tap = Unmanaged<VolumeKeyTap>.fromOpaque(userData).takeUnretainedValue()
            _ = tap.dispatch(.toggleOutput, from: .hotKey)
            return noErr
        }, 1, &spec, refcon, &hotKeyHandlerRef)

        let hotKeyID = EventHotKeyID(signature: OSType(0x544F5050), id: 1) // 'TOPP'
        let status = RegisterEventHotKey(UInt32(kVK_ANSI_O),
                                         UInt32(controlKey | optionKey | cmdKey),
                                         hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef)
        logger.notice("output hotkey registration status=\(status)")
    }

    func stop() {
        permissionTimer?.invalidate()
        permissionTimer = nil
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
        }
        hotKeyRef = nil
        if let hotKeyHandlerRef {
            RemoveEventHandler(hotKeyHandlerRef)
        }
        hotKeyHandlerRef = nil
        if let runLoopSource, let port {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
            CFMachPortInvalidate(port)
        }
        runLoopSource = nil
        port = nil
        started = false
    }

    // MARK: - Permission

    private func startPermissionTimer() {
        guard permissionTimer == nil else { return }
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self, AXIsProcessTrusted() else { return }
            let granted = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
            guard granted else { return }
            self.permissionTimer?.invalidate()
            self.permissionTimer = nil
            // Recreate the tap so keyDown events start flowing without a
            // relaunch once Input Monitoring is granted.
            self.stop()
            self.startTap()
            self.registerOutputHotKey()
        }
    }

    // MARK: - Tap

    private func startTap() {
        guard !started else { return }

        // keyDown (10) + keyUp (11) + NX_SYSDEFINED (14). Never UInt64.max:
        // it overflows the CGEventMask range and silently drops everything.
        let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.keyUp.rawValue)
            | (1 << Self.nxSystemDefined)

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, refcon -> Unmanaged<CGEvent>? in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let tap = Unmanaged<VolumeKeyTap>.fromOpaque(refcon).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if let port = tap.port {
                        CGEvent.tapEnable(tap: port, enable: true)
                    }
                    return Unmanaged.passUnretained(event)
                }
                return tap.handle(type: type, event: event)
            },
            userInfo: refcon
        ) else {
            logger.error("CGEvent.tapCreate failed — Accessibility permission missing")
            return
        }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else {
            logger.error("RunLoopSource creation failed")
            return
        }
        self.port = port
        self.runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        started = true
        logger.info("volume key tap active")
    }

    // MARK: - Event handling

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .keyDown:
            guard let action = keyDownAction(event) else {
                return Unmanaged.passUnretained(event)
            }
            return consume ? dispatch(action, from: .keyEvent) : Unmanaged.passUnretained(event)
        case .keyUp:
            // Swallow key-ups while consuming: macOS would otherwise apply its
            // own volume change on key-up even if key-down was consumed.
            if isVolumeKeycode(event.getIntegerValueField(.keyboardEventKeycode)) {
                return consume ? nil : Unmanaged.passUnretained(event)
            }
            return Unmanaged.passUnretained(event)
        default:
            guard type.rawValue == UInt32(Self.nxSystemDefined),
                  let nsEvent = NSEvent(cgEvent: event), nsEvent.subtype.rawValue == 8 else {
                return Unmanaged.passUnretained(event)
            }
            let data1 = nsEvent.data1
            let keycode = (data1 & 0xFFFF0000) >> 16
            let keyDown = (data1 & 0x0000FFFF) & 0xFF00 == 0x0A00
            guard let action = nxAction(keycode) else { return Unmanaged.passUnretained(event) }
            guard consume else { return Unmanaged.passUnretained(event) }
            return keyDown ? dispatch(action, from: .systemDefined) : nil
        }
    }

    private var consume: Bool { shouldConsume?() == true }

    private func keyDownAction(_ event: CGEvent) -> KeyAction? {
        switch event.getIntegerValueField(.keyboardEventKeycode) {
        case Self.keycodeVolumeUp, Self.keycodeVolumeUpLegacy: return .volumeUp
        case Self.keycodeVolumeDown, Self.keycodeVolumeDownLegacy: return .volumeDown
        default: return nil
        }
    }

    private func isVolumeKeycode(_ code: Int64) -> Bool {
        code == Self.keycodeVolumeUp || code == Self.keycodeVolumeUpLegacy
            || code == Self.keycodeVolumeDown || code == Self.keycodeVolumeDownLegacy
    }

    private func nxAction(_ keycode: Int) -> KeyAction? {
        switch keycode {
        case Self.nxKeyTypeSoundUp: return .volumeUp
        case Self.nxKeyTypeSoundDown: return .volumeDown
        default: return nil
        }
    }

    private func dispatch(_ action: KeyAction, from path: Path) -> Unmanaged<CGEvent>? {
        let now = ProcessInfo.processInfo.systemUptime
        // A single press can be delivered through both paths within a few
        // milliseconds; only that cross-path duplicate is dropped. Same-path
        // repeats (holding the key) always pass.
        if let last = lastAction, last.action == action, last.path != path,
           now - last.at < 0.02 {
            return nil
        }
        lastAction = (action, path, now)
        if Thread.isMainThread {
            onAction?(action)
        } else {
            DispatchQueue.main.async { [weak self] in self?.onAction?(action) }
        }
        return nil
    }
}
