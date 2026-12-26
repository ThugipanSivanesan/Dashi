import Foundation
import os

@testable import DashiCore

/// A thread-safe mutable value for stubs.
final class Box<Value: Sendable>: Sendable {
    private let lock: OSAllocatedUnfairLock<Value>

    init(_ value: Value) {
        lock = OSAllocatedUnfairLock(initialState: value)
    }

    var value: Value { lock.withLock { $0 } }

    @discardableResult
    func update<Result: Sendable>(_ change: @Sendable (inout Value) -> Result) -> Result {
        lock.withLock { change(&$0) }
    }
}

final class InMemoryConsentStore: ConsentStore {
    private let consented: Box<Bool>

    init(_ initial: Bool = false) {
        consented = Box(initial)
    }

    func hasConsented() -> Bool { consented.value }
    func setConsented(_ value: Bool) { consented.update { $0 = value } }
}

/// Returns its scripted steps in order, repeating the last one, and counts the calls.
final class Script<Step: Sendable>: Sendable {
    private let steps: [Step]
    private let count = Box(0)

    init(_ steps: Step...) {
        self.steps = steps
    }

    var calls: Int { count.value }

    func next() -> Step {
        let index = count.update { count in
            count += 1
            return count - 1
        }
        return steps[min(index, steps.count - 1)]
    }
}

/// Builds a transport that answers with the scripted status codes and one body, recording requests.
func stubTransport(
    _ statuses: Script<Int>, body: String = "{}", headers: [String: String] = [:],
    requests: Box<[URLRequest]> = Box([])
) -> HTTPTransport {
    { request in
        requests.update { $0.append(request) }
        let response = HTTPURLResponse(
            url: request.url!, statusCode: statuses.next(), httpVersion: nil,
            headerFields: headers)!
        return (Data(body.utf8), response)
    }
}

/// Runs `body` with a temporary directory that is deleted afterwards.
func withTemporaryDirectory<Result>(_ body: (URL) throws -> Result) throws -> Result {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("dashi-tests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    return try body(directory)
}
