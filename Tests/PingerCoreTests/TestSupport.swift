import Foundation
@testable import PingerCore

/// Records requests and returns scripted responses (or throws).
final class MockTransport: PingTransport, @unchecked Sendable {
    enum Step {
        case response(status: Int, json: String)
        case failure(Error)
    }

    private let lock = NSLock()
    private var steps: [Step] = []
    private var fallback: Step = .response(status: 200, json: #"{"ok":true,"status":"accepted","pingIntervalSeconds":300}"#)
    private(set) var requests: [URLRequest] = []

    func enqueue(_ step: Step) {
        lock.lock(); defer { lock.unlock() }
        steps.append(step)
    }

    func setFallback(_ step: Step) {
        lock.lock(); defer { lock.unlock() }
        fallback = step
    }

    var requestCount: Int {
        lock.lock(); defer { lock.unlock() }
        return requests.count
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        let step: Step = {
            lock.lock(); defer { lock.unlock() }
            requests.append(request)
            return steps.isEmpty ? fallback : steps.removeFirst()
        }()
        switch step {
        case .response(let status, let json):
            return HTTPResult(statusCode: status, body: Data(json.utf8))
        case .failure(let error):
            throw error
        }
    }
}

/// Sleeper whose pending sleeps are released explicitly by the test.
final class ManualSleeper: PingSleeping, @unchecked Sendable {
    private let lock = NSLock()
    private var waiters: [UUID: CheckedContinuation<Void, Error>] = [:]
    private(set) var requestedDelays: [Int] = []

    var pendingCount: Int {
        lock.lock(); defer { lock.unlock() }
        return waiters.count
    }

    func sleep(seconds: Int) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                lock.lock()
                requestedDelays.append(seconds)
                if Task.isCancelled {
                    lock.unlock()
                    cont.resume(throwing: CancellationError())
                    return
                }
                waiters[id] = cont
                lock.unlock()
            }
        } onCancel: {
            lock.lock()
            let cont = waiters.removeValue(forKey: id)
            lock.unlock()
            cont?.resume(throwing: CancellationError())
        }
    }

    /// Releases all currently sleeping waiters (one timer tick).
    func fire() {
        lock.lock()
        let pending = waiters
        waiters.removeAll()
        lock.unlock()
        for cont in pending.values { cont.resume() }
    }

    func delays() -> [Int] {
        lock.lock(); defer { lock.unlock() }
        return requestedDelays
    }
}

/// Polls until the condition holds or a timeout passes.
func waitUntil(timeout: TimeInterval = 3, _ condition: @escaping () async -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if await condition() { return true }
        try? await Task.sleep(nanoseconds: 10_000_000)
    }
    return await condition()
}

func makeScheduler(
    transport: MockTransport,
    store: PingerStore = InMemoryPingerStore(),
    sleeper: ManualSleeper = ManualSleeper()
) -> PingScheduler {
    let client = PingClient(
        clientInfo: ClientInfo(hostname: "Marks-Mac", appVersion: "0.1.0", osVersion: "macOS 14.0.0"),
        transport: transport,
        now: { Date(timeIntervalSince1970: 1_798_000_000) }
    )
    return PingScheduler(client: client, store: store, sleeper: sleeper)
}
