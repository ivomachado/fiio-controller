import Foundation

public enum Command: UInt8, CaseIterable {
    case po = 0xa1, line = 0xa2, toggle = 0xa3, up = 0xa4, down = 0xa5
}

public enum ProtocolError: Error, Equatable {
    case invalidSequence, invalidResponse, invalidVolume
}

public enum Output: String, Equatable {
    case po = "PO", line = "LO SE"
}

public struct DeviceState: Equatable {
    public let output: Output
    public let poVolume: Int
    public let lineVolume: Int
    public let input: UInt8
    public var volume: Int { output == .po ? poVolume : lineVolume }

    public init(payload: [UInt8]) throws {
        guard payload.count == 8, Array(payload.prefix(3)) == [0x4b, 0x31, 1],
              payload.reduce(0, ^) == 0, payload[4] <= 99, payload[5] <= 99,
              payload[3] & 3 == 0 || payload[3] & 3 == 2 else {
            throw ProtocolError.invalidResponse
        }
        output = payload[3] & 3 == 0 ? .po : .line
        poVolume = Int(payload[4])
        lineVolume = Int(payload[5])
        input = payload[6]
    }
}

public enum FiioProtocol {
    public static let vendorID = 0x2972
    public static let productID = 0x0099
    public static let descriptor = "050c0901a1018501150026ff000900750195018102090075019501810209007501950181020900750195018102090075019501810209007501950181020900750195018102090075019501810209007508951e810226ff0009007508950f9102c00600ff0901a1018502150026ff00750895400901b101c0"

    public static func preflight(sequence: UInt8) throws -> [UInt8] {
        guard sequence != 0 else { throw ProtocolError.invalidSequence }
        return [1, sequence, 0x12, 0xe4, 0xa0, 0, 0, 8, 0, 0, 0, 0, 0, 0, 0, 0]
    }

    public static func report(_ command: Command, sequence: UInt8) throws -> [UInt8] {
        guard sequence != 0 else { throw ProtocolError.invalidSequence }
        return [1, sequence, 0x11, 0x98, 0xd6, 0x7f, 0, 1, command.rawValue, 0, 0, 0, 0, 0, 0, 0]
    }

    public static func setVolume(_ volume: Int, sequence: UInt8) throws -> [UInt8] {
        guard (0...99).contains(volume) else { throw ProtocolError.invalidVolume }
        guard sequence != 0 else { throw ProtocolError.invalidSequence }
        return [1, sequence, 0x11, 0x98, 0xd6, 0x7f, 0, 1, UInt8(volume), 0, 0, 0, 0, 0, 0, 0]
    }

    public static func readState(sequence: UInt8) throws -> [UInt8] {
        guard sequence != 0 else { throw ProtocolError.invalidSequence }
        return [1, sequence, 0x12, 0xe4, 0xd6, 0xc3, 0x3c, 8, 0, 0, 0, 0, 0, 0, 0, 0]
    }

    /// Ignore unrelated sequences, but reject malformed matching responses.
    public static func accepts(_ report: [UInt8], id: UInt32, sequence: UInt8, preflight: Bool) throws -> Bool {
        guard id == 1, report.count == 32, report[0] == 1 else { return false }
        guard report[7] == sequence else { return false }
        guard report[8] == (preflight ? 8 : 0) else { throw ProtocolError.invalidResponse }
        if preflight && Array(report[9..<12]) != [0x57, 0x54, 0x43] {
            throw ProtocolError.invalidResponse
        }
        return true
    }
}
