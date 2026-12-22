import Foundation
import XCTest
@testable import PingerCore

final class PingClientTests: XCTestCase {
    private func makeClient(_ transport: MockTransport = MockTransport()) -> PingClient {
        PingClient(
            clientInfo: ClientInfo(hostname: "Marks-Mac", appVersion: "0.1.0", osVersion: "macOS 14.0.0"),
            transport: transport,
            now: { Date(timeIntervalSince1970: 1_798_000_000) }
        )
    }

    func testRequestURLMethodHeadersAndBody() throws {
        let request = try makeClient().makeRequest(deviceId: "abc234def567")

        XCTAssertEqual(request.url?.absoluteString, "https://ping.usepinger.com/v1/ping")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Device-Id"), "abc234def567")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer abc234def567")

        let body = try XCTUnwrap(request.httpBody)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(json["deviceId"] as? String, "abc234def567")
        XCTAssertEqual(json["source"] as? String, "macos")
        XCTAssertEqual(json["device"] as? String, "Marks-Mac")
        XCTAssertEqual(json["appVersion"] as? String, "0.1.0")
        XCTAssertEqual(json["osVersion"] as? String, "macOS 14.0.0")
        let timestamp = try XCTUnwrap(json["timestamp"] as? String)
        XCTAssertEqual(timestamp, "2026-12-23T04:26:40Z")
        XCTAssertNotNil(timestamp.range(of: #"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$"#, options: .regularExpression))
    }

    func testSuccessResponseParsesInterval() async {
        let transport = MockTransport()
        transport.enqueue(.response(status: 200, json: #"{"ok":true,"receivedAt":"2026-12-21T09:46:40.000Z","status":"accepted","source":"macos","pingIntervalSeconds":600}"#))
        let outcome = await makeClient(transport).ping(deviceId: "abc234def567")
        XCTAssertEqual(outcome, .accepted(pingIntervalSeconds: 600))
        XCTAssertEqual(transport.requestCount, 1)
    }

    func testSuccessResponseClampsIntervalLikeServer() async {
        let transport = MockTransport()
        transport.enqueue(.response(status: 200, json: #"{"ok":true,"pingIntervalSeconds":5}"#))
        transport.enqueue(.response(status: 200, json: #"{"ok":true}"#))
        let client = makeClient(transport)
        let low = await client.ping(deviceId: "abc234def567")
        let missing = await client.ping(deviceId: "abc234def567")
        XCTAssertEqual(low, .accepted(pingIntervalSeconds: 60))
        XCTAssertEqual(missing, .accepted(pingIntervalSeconds: nil))
    }

    func testUnauthorizedResponsesAreClassified() async {
        let transport = MockTransport()
        transport.enqueue(.response(status: 401, json: #"{"ok":false,"error":"Invalid Device ID"}"#))
        transport.enqueue(.response(status: 403, json: #"{"ok":false,"error":"Forbidden"}"#))
        transport.enqueue(.response(status: 500, json: #"{"ok":false,"error":"Internal error"}"#))
        let client = makeClient(transport)
        let r401 = await client.ping(deviceId: "x")
        let r403 = await client.ping(deviceId: "x")
        let r500 = await client.ping(deviceId: "x")
        XCTAssertEqual(r401, .unauthorized(status: 401, error: "Invalid Device ID"))
        XCTAssertEqual(r403, .unauthorized(status: 403, error: "Forbidden"))
        XCTAssertEqual(r500, .httpError(status: 500, error: "Internal error"))
    }

    func testTransportFailureIsNetworkError() async {
        let transport = MockTransport()
        transport.enqueue(.failure(URLError(.notConnectedToInternet)))
        let outcome = await makeClient(transport).ping(deviceId: "x")
        guard case .networkError = outcome else {
            return XCTFail("expected networkError, got \(outcome)")
        }
    }
}
