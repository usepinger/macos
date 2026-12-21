import Foundation

/// Abstraction over waiting, so tests can drive the timer deterministically.
public protocol PingSleeping: Sendable {
    func sleep(seconds: Int) async throws
}

public struct RealPingSleeper: PingSleeping {
    public init() {}
    public func sleep(seconds: Int) async throws {
        try await Task.sleep(nanoseconds: UInt64(max(0, seconds)) * 1_000_000_000)
    }
}

/// Why a ping was sent.
public enum PingTrigger: String, Sendable {
    case scheduled
    case manual
    case startup
    case update
}

/// Result of a manual "Send Test Ping Now".
public enum ManualPingResult: Equatable, Sendable {
    case sent(PingOutcome)
    case blockedHalted(status: Int?)
    case notConfigured
}

/// High-level state shown in the menu bar.
public enum PingerConnectionState: String, Equatable, Sendable {
    case notConfigured
    case connected
    case paused
    case error
    /// Configured, not halted, but no ping has completed yet.
    case waiting
}

/// Immutable snapshot of scheduler state for the UI.
public struct PingerSnapshot: Equatable, Sendable {
    public var deviceId: String?
    public var isHalted: Bool
    public var haltStatus: Int?
    public var pingIntervalSeconds: Int
    public var intervalFromServer: Bool
    public var isTimerRunning: Bool
    public var lastPingAt: Date?
    public var lastOutcome: PingOutcome?
    public var lastTrigger: PingTrigger?
    public var lastStatusText: String
    public var connectionState: PingerConnectionState

    public var isConfigured: Bool { deviceId != nil }
}

/// Owns the Device ID, the halt flag, the server-driven interval and the ping timer.
///
/// Rules implemented here:
/// - Default interval is 300 s until the server returns pingIntervalSeconds; the timer is
///   rescheduled whenever the server interval changes.
/// - HTTP 401/403 immediately stops all scheduled pings (isHalted = true) and refuses
///   further pings until updateDeviceId(_:) is called explicitly.
/// - Network errors and other HTTP errors do not halt; the next scheduled tick retries.
public actor PingScheduler {
    public private(set) var deviceId: String?
    public private(set) var isHalted = false
    public private(set) var haltStatus: Int?
    public private(set) var serverPingIntervalSeconds: Int?
    public private(set) var lastPingAt: Date?
    public private(set) var lastOutcome: PingOutcome?
    public private(set) var lastTrigger: PingTrigger?
    public private(set) var lastStatusText = "Not configured"

    private let client: PingClient
    private let store: PingerStore
    private let sleeper: PingSleeping
    private let now: @Sendable () -> Date
    private var timerTask: Task<Void, Never>?
    /// Incremented whenever the timer is (re)started or stopped; stale loops exit.
    private var timerGeneration = 0
    /// Incremented whenever the Device ID, halt state or configuration changes; in-flight
    /// responses from an older configuration are ignored.
    private var configGeneration = 0
    private var observers: [UUID: AsyncStream<PingerSnapshot>.Continuation] = [:]
    /// Number of times the timer has been armed (for diagnostics and tests).
    public private(set) var timerArmCount = 0

    public init(
        client: PingClient,
        store: PingerStore,
        sleeper: PingSleeping = RealPingSleeper(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.client = client
        self.store = store
        self.sleeper = sleeper
        self.now = now
        let saved = store.load()
        self.deviceId = saved.deviceId
        self.serverPingIntervalSeconds = saved.serverPingIntervalSeconds
        self.isHalted = saved.isHalted && saved.deviceId != nil
        self.haltStatus = self.isHalted ? saved.haltStatus : nil
        self.lastStatusText = Self.initialStatusText(deviceId: saved.deviceId, halted: self.isHalted, haltStatus: self.haltStatus)
    }

    private static func initialStatusText(deviceId: String?, halted: Bool, haltStatus: Int?) -> String {
        if deviceId == nil { return "Not configured: enter your Device ID" }
        if halted { return "Pinging paused after HTTP \(haltStatus.map(String.init) ?? "401/403")" }
        return "Waiting for first ping"
    }

    // MARK: - Public state

    public var pingIntervalSeconds: Int {
        serverPingIntervalSeconds ?? PingerDefaults.defaultPingIntervalSeconds
    }

    public var isTimerRunning: Bool { timerTask != nil }

    public func snapshot() -> PingerSnapshot {
        let state: PingerConnectionState
        if deviceId == nil {
            state = .notConfigured
        } else if isHalted {
            state = .paused
        } else if let outcome = lastOutcome {
            if case .accepted = outcome { state = .connected } else { state = .error }
        } else {
            state = .waiting
        }
        return PingerSnapshot(
            deviceId: deviceId,
            isHalted: isHalted,
            haltStatus: haltStatus,
            pingIntervalSeconds: pingIntervalSeconds,
            intervalFromServer: serverPingIntervalSeconds != nil,
            isTimerRunning: isTimerRunning,
            lastPingAt: lastPingAt,
            lastOutcome: lastOutcome,
            lastTrigger: lastTrigger,
            lastStatusText: lastStatusText,
            connectionState: state
        )
    }

    /// Stream of snapshots, emitting the current one immediately and then every change.
    public func updates() -> AsyncStream<PingerSnapshot> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<PingerSnapshot>.makeStream()
        observers[id] = continuation
        continuation.yield(snapshot())
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeObserver(id) }
        }
        return stream
    }

    private func removeObserver(_ id: UUID) {
        observers[id] = nil
    }

    private func notify() {
        let snap = snapshot()
        for continuation in observers.values { continuation.yield(snap) }
    }

    // MARK: - Lifecycle

    /// Called at app launch. If a Device ID is saved and pinging is not halted, pings
    /// right away (to pick up the server interval) and starts the timer.
    public func start() async {
        guard deviceId != nil, !isHalted else {
            notify()
            return
        }
        startTimer()
        await performPing(trigger: .startup)
    }

    /// Stops the timer without changing saved settings (e.g. on quit).
    public func stopTimer() {
        cancelTimer()
        notify()
    }

    /// Explicit user action: save a Device ID (Update / Save button). Clears any halt and
    /// resumes pinging with an immediate ping.
    @discardableResult
    public func updateDeviceId(_ newValue: String) async -> Bool {
        let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        configGeneration += 1
        deviceId = trimmed
        isHalted = false
        haltStatus = nil
        lastOutcome = nil
        lastStatusText = "Device ID saved; checking in with Pinger"
        persist()
        startTimer()
        notify()
        await performPing(trigger: .update)
        return true
    }

    /// Unlink: clears the saved Device ID, stops the timer and returns to the unconfigured state.
    public func unlinkDeviceId() {
        configGeneration += 1
        cancelTimer()
        deviceId = nil
        isHalted = false
        haltStatus = nil
        serverPingIntervalSeconds = nil
        lastPingAt = nil
        lastOutcome = nil
        lastTrigger = nil
        lastStatusText = "Not configured: enter your Device ID"
        persist()
        notify()
    }

    /// Manual "Send Test Ping Now". Refused while halted or when not configured.
    @discardableResult
    public func sendTestPing() async -> ManualPingResult {
        guard let id = deviceId else { return .notConfigured }
        if isHalted { return .blockedHalted(status: haltStatus) }
        let outcome = await performPing(trigger: .manual, deviceId: id)
        return .sent(outcome)
    }

    /// One scheduled tick. Does nothing when halted or not configured.
    public func scheduledTick() async {
        guard deviceId != nil, !isHalted else { return }
        await performPing(trigger: .scheduled)
    }

    // MARK: - Internals

    @discardableResult
    private func performPing(trigger: PingTrigger, deviceId explicitId: String? = nil) async -> PingOutcome {
        guard let id = explicitId ?? deviceId else { return .networkError(message: "Device ID is missing") }
        guard !isHalted else { return .unauthorized(status: haltStatus ?? 401, error: "Pinging is paused") }
        let generation = configGeneration
        let intervalBefore = pingIntervalSeconds
        let outcome = await client.ping(deviceId: id)
        // Ignore responses that arrive after the Device ID was changed, unlinked or halted.
        guard generation == configGeneration, deviceId != nil else { return outcome }

        lastPingAt = now()
        lastOutcome = outcome
        lastTrigger = trigger

        switch outcome {
        case .accepted(let serverInterval):
            lastStatusText = "OK"
            if let serverInterval {
                serverPingIntervalSeconds = serverInterval
                persist()
            }
            if serverInterval != nil, pingIntervalSeconds != intervalBefore, !isHalted {
                // Server interval changed: reschedule from now with the new interval.
                startTimer()
            } else if !isTimerRunning, !isHalted {
                startTimer()
            }
        case .unauthorized(let status, _):
            halt(status: status)
        case .httpError(let status, let error):
            lastStatusText = "Failed (HTTP \(status))" + (error.map { ": \($0)" } ?? "")
            ensureTimerRunning()
        case .networkError(let message):
            lastStatusText = "Request error: \(message)"
            ensureTimerRunning()
        }
        notify()
        return outcome
    }

    private func halt(status: Int) {
        configGeneration += 1
        cancelTimer()
        isHalted = true
        haltStatus = status
        lastStatusText = "Halted (HTTP \(status)): Invalid or unauthorized Device ID"
        persist()
    }

    private func ensureTimerRunning() {
        if deviceId != nil, !isHalted, !isTimerRunning { startTimer() }
    }

    private func cancelTimer() {
        timerGeneration += 1
        timerTask?.cancel()
        timerTask = nil
    }

    /// (Re)arms the timer to fire after the current interval.
    private func startTimer() {
        cancelTimer()
        guard deviceId != nil, !isHalted else { return }
        let generation = timerGeneration
        timerArmCount += 1
        timerTask = Task { [weak self] in
            await self?.runTimerLoop(generation: generation)
        }
    }

    private func runTimerLoop(generation: Int) async {
        while !Task.isCancelled {
            let delay = pingIntervalSeconds
            do {
                try await sleeper.sleep(seconds: delay)
            } catch {
                return
            }
            guard generation == timerGeneration, !Task.isCancelled else { return }
            await scheduledTick()
        }
    }

    private func persist() {
        store.save(PingerSettings(
            deviceId: deviceId,
            serverPingIntervalSeconds: serverPingIntervalSeconds,
            isHalted: isHalted,
            haltStatus: haltStatus
        ))
    }
}
