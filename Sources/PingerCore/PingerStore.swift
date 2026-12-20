import Foundation

/// Persisted client settings. The Device ID is stored in plain text in UserDefaults
/// (it is an identifier, not a password) and is never kept in the Keychain.
public struct PingerSettings: Equatable, Sendable {
    public var deviceId: String?
    /// Last interval returned by the server, or nil if the server has not responded yet.
    public var serverPingIntervalSeconds: Int?
    /// True after HTTP 401/403 until the user explicitly clicks Update.
    public var isHalted: Bool
    public var haltStatus: Int?

    public init(
        deviceId: String? = nil,
        serverPingIntervalSeconds: Int? = nil,
        isHalted: Bool = false,
        haltStatus: Int? = nil
    ) {
        self.deviceId = deviceId
        self.serverPingIntervalSeconds = serverPingIntervalSeconds
        self.isHalted = isHalted
        self.haltStatus = haltStatus
    }
}

public protocol PingerStore: AnyObject, Sendable {
    func load() -> PingerSettings
    func save(_ settings: PingerSettings)
}

/// UserDefaults-backed store.
public final class UserDefaultsPingerStore: PingerStore, @unchecked Sendable {
    public enum Keys {
        public static let deviceId = "pinger.deviceId"
        public static let serverPingIntervalSeconds = "pinger.serverPingIntervalSeconds"
        public static let isHalted = "pinger.isHalted"
        public static let haltStatus = "pinger.haltStatus"
    }

    private let defaults: UserDefaults
    private let lock = NSLock()

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load() -> PingerSettings {
        lock.lock(); defer { lock.unlock() }
        let id = defaults.string(forKey: Keys.deviceId)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let interval = defaults.object(forKey: Keys.serverPingIntervalSeconds) as? Int
        let halted = defaults.bool(forKey: Keys.isHalted)
        let haltStatus = defaults.object(forKey: Keys.haltStatus) as? Int
        return PingerSettings(
            deviceId: (id?.isEmpty ?? true) ? nil : id,
            serverPingIntervalSeconds: clampPingInterval(interval),
            isHalted: halted,
            haltStatus: halted ? haltStatus : nil
        )
    }

    public func save(_ settings: PingerSettings) {
        lock.lock(); defer { lock.unlock() }
        if let id = settings.deviceId, !id.isEmpty {
            defaults.set(id, forKey: Keys.deviceId)
        } else {
            defaults.removeObject(forKey: Keys.deviceId)
        }
        if let interval = settings.serverPingIntervalSeconds {
            defaults.set(interval, forKey: Keys.serverPingIntervalSeconds)
        } else {
            defaults.removeObject(forKey: Keys.serverPingIntervalSeconds)
        }
        defaults.set(settings.isHalted, forKey: Keys.isHalted)
        if let status = settings.haltStatus {
            defaults.set(status, forKey: Keys.haltStatus)
        } else {
            defaults.removeObject(forKey: Keys.haltStatus)
        }
    }
}

/// In-memory store for tests.
public final class InMemoryPingerStore: PingerStore, @unchecked Sendable {
    private var settings: PingerSettings
    private let lock = NSLock()

    public init(_ settings: PingerSettings = PingerSettings()) {
        self.settings = settings
    }

    public func load() -> PingerSettings {
        lock.lock(); defer { lock.unlock() }
        return settings
    }

    public func save(_ settings: PingerSettings) {
        lock.lock(); defer { lock.unlock() }
        self.settings = settings
    }
}
