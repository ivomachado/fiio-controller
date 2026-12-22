import Foundation
import IOKit.hid
import FiioProtocol

public enum HIDError: Error {
    case deviceNotFound, unexpectedDescriptor, openFailed, sendFailed(Int), timeout
}

/// All calls must be made on the same serial thread, with its run loop active.
public final class FiioHID {
    private let manager: IOHIDManager
    private let device: IOHIDDevice
    private let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 256)
    private let inbox = Inbox()
    private var sequence: UInt8 = 0
    private var checked = false

    private final class Inbox {
        var reports: [(UInt32, [UInt8])] = []
        var removed = false
    }

    public init() throws {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, 0)
        IOHIDManagerSetDeviceMatching(manager, [
            kIOHIDVendorIDKey: FiioProtocol.vendorID, kIOHIDProductIDKey: FiioProtocol.productID
        ] as CFDictionary)
        guard IOHIDManagerOpen(manager, 0) == kIOReturnSuccess else { throw HIDError.openFailed }
        guard let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>,
              devices.count == 1, let device = devices.first else {
            IOHIDManagerClose(manager, 0)
            throw HIDError.deviceNotFound
        }
        guard let descriptor = IOHIDDeviceGetProperty(device, kIOHIDReportDescriptorKey as CFString) as? Data,
              descriptor.map({ String(format: "%02x", $0) }).joined() == FiioProtocol.descriptor,
              (IOHIDDeviceGetProperty(device, kIOHIDMaxOutputReportSizeKey as CFString) as? NSNumber)?.intValue == 16 else {
            IOHIDManagerClose(manager, 0)
            throw HIDError.unexpectedDescriptor
        }
        guard IOHIDDeviceOpen(device, 0) == kIOReturnSuccess else {
            IOHIDManagerClose(manager, 0)
            throw HIDError.openFailed
        }
        self.manager = manager
        self.device = device
        let context = Unmanaged.passUnretained(inbox).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(device, buffer, 256, { ctx, result, _, _, id, bytes, length in
            guard result == kIOReturnSuccess, let ctx else { return }
            Unmanaged<Inbox>.fromOpaque(ctx).takeUnretainedValue().reports.append(
                (id, Array(UnsafeBufferPointer(start: bytes, count: length))))
        }, context)
        IOHIDDeviceRegisterRemovalCallback(device, { ctx, _, _ in
            guard let ctx else { return }
            Unmanaged<Inbox>.fromOpaque(ctx).takeUnretainedValue().removed = true
        }, context)
        IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
    }

    deinit {
        IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDDeviceClose(device, 0)
        IOHIDManagerClose(manager, 0)
        buffer.deallocate()
    }

    private func nextSequence() -> UInt8 {
        sequence = sequence == 255 ? 1 : sequence + 1
        return sequence
    }

    public func send(_ command: Command) throws {
        try prepare()
        let seq = nextSequence()
        _ = try exchange(FiioProtocol.report(command, sequence: seq), sequence: seq, preflight: false)
    }

    public func setVolume(_ volume: Int) throws {
        try prepare()
        let seq = nextSequence()
        _ = try exchange(FiioProtocol.setVolume(volume, sequence: seq), sequence: seq, preflight: false)
    }

    public func readState() throws -> DeviceState {
        try prepare()
        let seq = nextSequence()
        let payload = try exchange(FiioProtocol.readState(sequence: seq), sequence: seq, preflight: true, checkHeader: false)
        return try DeviceState(payload: payload)
    }

    private func prepare() throws {
        guard !inbox.removed else { throw HIDError.deviceNotFound }
        if !checked {
            let seq = nextSequence()
            _ = try exchange(FiioProtocol.preflight(sequence: seq), sequence: seq, preflight: true)
            checked = true
        }
    }

    private func exchange(_ report: [UInt8], sequence: UInt8, preflight: Bool, checkHeader: Bool = true) throws -> [UInt8] {
        inbox.reports.removeAll()
        let status = report.withUnsafeBufferPointer {
            IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 1, $0.baseAddress!, report.count)
        }
        guard status == kIOReturnSuccess else { throw HIDError.sendFailed(Int(status)) }
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            guard !inbox.removed else { throw HIDError.deviceNotFound }
            while !inbox.reports.isEmpty {
                let (id, bytes) = inbox.reports.removeFirst()
                if !checkHeader {
                    guard id == 1, bytes.count == 32, bytes[0] == 1, bytes[7] == sequence else { continue }
                    guard bytes[8] == 8 else { throw ProtocolError.invalidResponse }
                    return Array(bytes[9..<17])
                }
                if try FiioProtocol.accepts(bytes, id: id, sequence: sequence, preflight: preflight) {
                    return preflight ? Array(bytes[9..<17]) : []
                }
            }
            CFRunLoopRunInMode(.defaultMode, 0.05, true)
        }
        throw HIDError.timeout
    }
}
