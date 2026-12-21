import Foundation

/// A raw HTTP response.
public struct HTTPResult: Sendable {
    public var statusCode: Int
    public var body: Data

    public init(statusCode: Int, body: Data) {
        self.statusCode = statusCode
        self.body = body
    }
}

/// Abstraction over the network so PingClient can be unit tested without real requests.
public protocol PingTransport: Sendable {
    func send(_ request: URLRequest) async throws -> HTTPResult
}

/// URLSession-backed transport.
public struct URLSessionPingTransport: PingTransport {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func send(_ request: URLRequest) async throws -> HTTPResult {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        return HTTPResult(statusCode: http.statusCode, body: data)
    }
}
