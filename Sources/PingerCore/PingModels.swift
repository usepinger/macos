import Foundation

/// Constants shared by the Pinger macOS client. These mirror the backend contract in
/// POST https://usepinger.com/api/v1/ping and the Hubitat client.
public enum PingerDefaults {
    /// Heartbeat endpoint (Firebase Hosting rewrite to the ping function).
    public static let pingURL = URL(string: "https://usepinger.com/api/v1/ping")!
    /// Value of the JSON "source" field sent by this client.
    public static let source = "macos"
    /// Interval used until the server returns pingIntervalSeconds.
    public static let defaultPingIntervalSeconds = 300
    /// Server clamps pingIntervalSeconds to 60...86400; the client applies the same bounds.
    public static let minPingIntervalSeconds = 60
    public static let maxPingIntervalSeconds = 86_400
    /// Request timeout in seconds.
    public static let requestTimeout: TimeInterval = 15
}

/// JSON body of POST /api/v1/ping.
public struct PingRequestBody: Codable, Equatable, Sendable {
    public var deviceId: String
    public var source: String
    /// Hostname of this Mac (device info only; the friendly name lives on the website).
    public var device: String?
    public var appVersion: String?
    public var osVersion: String?
    /// Client send time, ISO-8601 UTC.
    public var timestamp: String

    public init(
        deviceId: String,
        source: String = PingerDefaults.source,
        device: String? = nil,
        appVersion: String? = nil,
        osVersion: String? = nil,
        timestamp: String
    ) {
        self.deviceId = deviceId
        self.source = source
        self.device = device
        self.appVersion = appVersion
        self.osVersion = osVersion
        self.timestamp = timestamp
    }
}

/// 200 response for an accepted heartbeat.
public struct PingSuccessResponse: Codable, Equatable, Sendable {
    public var ok: Bool
    public var receivedAt: String?
    public var status: String?
    public var source: String?
    public var device: String?
    /// How often (seconds) the client should send its next ping.
    public var pingIntervalSeconds: Int?

    public init(ok: Bool, receivedAt: String? = nil, status: String? = nil, pingIntervalSeconds: Int? = nil) {
        self.ok = ok
        self.receivedAt = receivedAt
        self.status = status
        self.pingIntervalSeconds = pingIntervalSeconds
    }
}

/// Error response for a rejected request: { "ok": false, "error": "...", "details": [...] }.
public struct PingErrorResponse: Codable, Equatable, Sendable {
    public var ok: Bool?
    public var error: String?
    public var details: [String]?
}

/// Outcome of a single ping attempt.
public enum PingOutcome: Equatable, Sendable {
    /// 2xx response. Carries the server interval when one was returned.
    case accepted(pingIntervalSeconds: Int?)
    /// HTTP 401 or 403: the Device ID was rejected. The client must halt.
    case unauthorized(status: Int, error: String?)
    /// Any other HTTP status (400, 404, 5xx, ...). Not a halt.
    case httpError(status: Int, error: String?)
    /// Transport failure (offline, timeout, DNS). Not a halt.
    case networkError(message: String)
}

/// Clamps a server interval to the same range the backend uses; nil when missing or invalid.
public func clampPingInterval(_ value: Int?) -> Int? {
    guard let value, value > 0 else { return nil }
    return min(PingerDefaults.maxPingIntervalSeconds, max(PingerDefaults.minPingIntervalSeconds, value))
}

/// ISO-8601 UTC timestamp with second precision, e.g. 2026-12-20T23:28:00Z.
public func iso8601UTC(_ date: Date) -> String {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    formatter.timeZone = TimeZone(identifier: "UTC")
    return formatter.string(from: date)
}

/// Human-readable duration, e.g. "5 minutes".
public func formatDuration(seconds: Int) -> String {
    if seconds % 3600 == 0 {
        let h = seconds / 3600
        return h == 1 ? "1 hour" : "\(h) hours"
    }
    if seconds % 60 == 0 {
        let m = seconds / 60
        return m == 1 ? "1 minute" : "\(m) minutes"
    }
    return seconds == 1 ? "1 second" : "\(seconds) seconds"
}
