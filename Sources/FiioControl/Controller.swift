import Foundation
import FiioProtocol
import FiioHID

public protocol CommandTransport {
    func send(_ command: Command) throws
    func setVolume(_ volume: Int) throws
    func readState() throws -> DeviceState
}

extension FiioHID: CommandTransport {}

/// Serializes actions; a timeout is ambiguous and never causes a retry.
public final class Controller {
    private let queue = DispatchQueue(label: "fiio.control")
    private let lock = NSLock()
    private var busy = false
    private let makeTransport: () throws -> CommandTransport

    public init(makeTransport: @escaping () throws -> CommandTransport = { try FiioHID() }) {
        self.makeTransport = makeTransport
    }

    public enum Action {
        case command(Command), volume(Int), read
    }

    @discardableResult
    public func perform(_ action: Action, completion: @escaping (Result<DeviceState?, Error>) -> Void) -> Bool {
        lock.lock()
        guard !busy else { lock.unlock(); return false }
        busy = true
        lock.unlock()
        queue.async {
            let result: Result<DeviceState?, Error> = Result {
                let transport = try self.makeTransport()
                switch action {
                case .command(let command): try transport.send(command); return nil
                case .volume(let volume): try transport.setVolume(volume); return nil
                case .read: return try transport.readState()
                }
            }
            self.lock.lock()
            self.busy = false
            self.lock.unlock()
            DispatchQueue.main.async { completion(result) }
        }
        return true
    }
}
