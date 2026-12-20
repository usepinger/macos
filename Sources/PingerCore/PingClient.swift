import Foundation

/// Static description of this Mac and app, sent with every ping.
public struct ClientInfo: Equatable, Sendable {
    public var hostname: String?
    public var appVersion: String?
    public var osVersion: String?

    public init(hostname: String? = nil, appVersion: String? = nil, osVersion: String? = nil) {
        self.hostname = hostname
        self.appVersion = appVersion
        self.osVersion = osVersion
    }

    public static func current(appVersion: String?) -> ClientInfo {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return ClientInfo(
            hostname: Host.current().localizedName ?? ProcessInfo.processInfo.hostName,
            appVersion: appVersion,
            osVersion: "macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
        )
    }
}

/// Builds and sends POST /api/v1/ping requests and classifies the responses.
public struct PingClient: Sendable {
    public let endpoint: URL
    public let clientInfo: ClientInfo
    private let transport: PingTransport
    private let now: @Sendable () -> Date

    public init(
        endpoint: URL = PingerDefaults.pingURL,
        clientInfo: ClientInfo,
        transport: PingTransport = URLSessionPingTransport(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.endpoint = endpoint
        self.clientInfo = clientInfo
        self.transport = transport
        self.now = now
    }

    /// Builds the request exactly as the backend and the Hubitat client expect:
    /// Device ID in X-Device-Id and Authorization: Bearer, plus in the JSON body.
    public func makeRequest(deviceId: String) throws -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = PingerDefaults.requestTimeout
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(deviceId, forHTTPHeaderField: "X-Device-Id")
        request.setValue("Bearer \(deviceId)", forHTTPHeaderField: "Authorization")
        let body = PingRequestBody(
            deviceId: deviceId,
            source: PingerDefaults.source,
            device: clientInfo.hostname,
            appVersion: clientInfo.appVersion,
            osVersion: clientInfo.osVersion,
            timestamp: iso8601UTC(now())
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        request.httpBody = try encoder.encode(body)
        return request
    }

    /// Sends one ping and classifies the result. Never throws.
    public func ping(deviceId: String) async -> PingOutcome {
        let request: URLRequest
        do {
            request = try makeRequest(deviceId: deviceId)
        } catch {
            return .networkError(message: "Could not build request: \(error.localizedDescription)")
        }
        let result: HTTPResult
        do {
            result = try await transport.send(request)
        } catch {
            return .networkError(message: error.localizedDescription)
        }
        return Self.classify(result)
    }

    public static func classify(_ result: HTTPResult) -> PingOutcome {
        let decoder = JSONDecoder()
        switch result.statusCode {
        case 200..<300:
            let decoded = try? decoder.decode(PingSuccessResponse.self, from: result.body)
            return .accepted(pingIntervalSeconds: clampPingInterval(decoded?.pingIntervalSeconds))
        case 401, 403:
            let decoded = try? decoder.decode(PingErrorResponse.self, from: result.body)
            return .unauthorized(status: result.statusCode, error: decoded?.error)
        default:
            let decoded = try? decoder.decode(PingErrorResponse.self, from: result.body)
            return .httpError(status: result.statusCode, error: decoded?.error)
        }
    }
}
