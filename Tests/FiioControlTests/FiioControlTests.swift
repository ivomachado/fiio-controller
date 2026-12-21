import XCTest
import FiioProtocol
import FiioControl

final class FiioControlTests: XCTestCase {
    func testCommandFrames() throws {
        for command in Command.allCases {
            let report = try FiioProtocol.report(command, sequence: 0x72)
            XCTAssertEqual(report, [1, 0x72, 0x11, 0x98, 0xd6, 0x7f, 0, 1, command.rawValue, 0, 0, 0, 0, 0, 0, 0])
        }
        XCTAssertThrowsError(try FiioProtocol.report(.up, sequence: 0))
        XCTAssertEqual(try FiioProtocol.preflight(sequence: 0x71),
                       [1, 0x71, 0x12, 0xe4, 0xa0, 0, 0, 8, 0, 0, 0, 0, 0, 0, 0, 0])
    }

    func testResponses() throws {
        var response = [UInt8](repeating: 0, count: 32)
        response[0] = 1
        response[7] = 0x71
        response[8] = 8
        response.replaceSubrange(9..<12, with: [0x57, 0x54, 0x43])
        XCTAssertTrue(try FiioProtocol.accepts(response, id: 1, sequence: 0x71, preflight: true))
        XCTAssertFalse(try FiioProtocol.accepts(response, id: 1, sequence: 0x72, preflight: true))
        XCTAssertFalse(try FiioProtocol.accepts(Array(response.dropLast()), id: 1, sequence: 0x71, preflight: true))
        response[9] = 0
        XCTAssertThrowsError(try FiioProtocol.accepts(response, id: 1, sequence: 0x71, preflight: true))
        response[7] = 0x72
        response[8] = 0
        XCTAssertTrue(try FiioProtocol.accepts(response, id: 1, sequence: 0x72, preflight: false))
        response[8] = 1
        XCTAssertThrowsError(try FiioProtocol.accepts(response, id: 1, sequence: 0x72, preflight: false))
    }

    func testNoRetryOrConcurrentCommands() {
        enum Failure: Error { case timeout }
        final class Stub: CommandTransport {
            let started = DispatchSemaphore(value: 0)
            let release = DispatchSemaphore(value: 0)
            var calls = 0
            func send(_ command: Command) throws {
                calls += 1
                started.signal()
                release.wait()
                throw Failure.timeout
            }
        }
        let stub = Stub()
        let controller = Controller(makeTransport: { stub })
        let completed = expectation(description: "timeout reported")
        XCTAssertTrue(controller.send(.toggle) { result in
            if case .success = result { XCTFail("timeout must be reported") }
            completed.fulfill()
        })
        XCTAssertEqual(stub.started.wait(timeout: .now() + 2), .success)
        XCTAssertFalse(controller.send(.up) { _ in XCTFail("busy command must not run") })
        stub.release.signal()
        wait(for: [completed], timeout: 2)
        XCTAssertEqual(stub.calls, 1)
    }
}
