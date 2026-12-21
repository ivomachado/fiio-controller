import Foundation
import FiioProtocol
import FiioHID

public protocol CommandTransport {
    func send(_ command: Command) throws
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

    @discardableResult
    public func send(_ command: Command, completion: @escaping (Result<Void, Error>) -> Void) -> Bool {
        lock.lock()
        guard !busy else { lock.unlock(); return false }
        busy = true
        lock.unlock()
        queue.async {
            let result = Result {
                let transport = try self.makeTransport()
                try transport.send(command)
            }
            self.lock.lock()
            self.busy = false
            self.lock.unlock()
            DispatchQueue.main.async { completion(result) }
        }
        return true
    }
}
