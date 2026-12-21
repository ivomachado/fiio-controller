import CoreAudio
import Foundation

/// Tracks the system's default audio output. The event tap reads
/// `isFiioActiveSync` synchronously to decide whether to consume volume
/// keys, so the flag is lock-protected instead of actor-hopped.
final class AudioRouteMonitor {
    /// Only the physical K11's exact CoreAudio name is eligible.
    private static let marker = "FiiO K11 R2R"

    private let lock = NSLock()
    private var fiioActive = false
    private var started = false

    var isFiioActiveSync: Bool {
        lock.lock()
        defer { lock.unlock() }
        return fiioActive
    }

    func start() {
        guard !started else { return }
        started = true
        refresh()
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject), &address, .main
        ) { [weak self] _, _ in
            self?.refresh()
        }
    }

    private func refresh() {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),
                                        &address, 0, nil, &size, &deviceID) == noErr,
              let name = Self.name(of: deviceID) else {
            setActive(false)
            return
        }
        setActive(name.caseInsensitiveCompare(Self.marker) == .orderedSame)
    }

    private static func name(of deviceID: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var cfName: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &cfName) == noErr,
              let cfName else { return nil }
        return cfName.takeUnretainedValue() as String
    }

    /// Fires when the system output becomes (or stops being) the K11.
    /// Reconnecting on `true` is what the owner does with it.
    var onActiveChanged: ((Bool) -> Void)?

    private func setActive(_ active: Bool) {
        lock.lock()
        let changed = fiioActive != active
        fiioActive = active
        lock.unlock()
        if changed { onActiveChanged?(active) }
    }
}
