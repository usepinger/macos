import Foundation
import XCTest
@testable import PingerCore

final class PingSchedulerTests: XCTestCase {
    // MARK: Defaults and configuration

    func testUnconfiguredSchedulerDoesNothing() async {
        let transport = MockTransport()
        let scheduler = makeScheduler(transport: transport)
        await scheduler.start()
        await scheduler.scheduledTick()
        let test = await scheduler.sendTestPing()
        let snap = await scheduler.snapshot()
        XCTAssertEqual(test, .notConfigured)
        XCTAssertEqual(transport.requestCount, 0)
        XCTAssertFalse(snap.isTimerRunning)
        XCTAssertEqual(snap.connectionState, .notConfigured)
        XCTAssertEqual(snap.pingIntervalSeconds, 300)
    }

    func testUpdateDeviceIdSavesTrimsAndPingsImmediately() async {
        let transport = MockTransport()
        let store = InMemoryPingerStore()
        let scheduler = makeScheduler(transport: transport, store: store)
        let ok = await scheduler.updateDeviceId("  abc234def567 \n")
        let snap = await scheduler.snapshot()
        XCTAssertTrue(ok)
        XCTAssertEqual(snap.deviceId, "abc234def567")
        XCTAssertEqual(store.load().deviceId, "abc234def567")
        XCTAssertEqual(transport.requestCount, 1)
        XCTAssertTrue(snap.isTimerRunning)
        XCTAssertEqual(snap.connectionState, .connected)

        let empty = await scheduler.updateDeviceId("   ")
        XCTAssertFalse(empty)
        XCTAssertEqual(transport.requestCount, 1)
    }

    func testDeviceIdIsStoredInPlainTextInUserDefaults() {
        let suite = "pinger.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = UserDefaultsPingerStore(defaults: defaults)
        store.save(PingerSettings(deviceId: "abc234def567", serverPingIntervalSeconds: 600, isHalted: true, haltStatus: 401))
        XCTAssertEqual(defaults.string(forKey: UserDefaultsPingerStore.Keys.deviceId), "abc234def567")
        let loaded = store.load()
        XCTAssertEqual(loaded, PingerSettings(deviceId: "abc234def567", serverPingIntervalSeconds: 600, isHalted: true, haltStatus: 401))
    }

    // MARK: Server-driven interval

    func testServerIntervalUpdatesAndReschedulesTimer() async {
        let transport = MockTransport()
        let sleeper = ManualSleeper()
        let store = InMemoryPingerStore()
        transport.enqueue(.response(status: 200, json: #"{"ok":true,"pingIntervalSeconds":600}"#))
        let scheduler = makeScheduler(transport: transport, store: store, sleeper: sleeper)

        await scheduler.updateDeviceId("abc234def567")
        var snap = await scheduler.snapshot()
        XCTAssertEqual(snap.pingIntervalSeconds, 600)
        XCTAssertTrue(snap.intervalFromServer)
        XCTAssertEqual(store.load().serverPingIntervalSeconds, 600)

        // Timer re-armed with the new 600 s interval.
        let armed600 = await waitUntil { sleeper.delays().last == 600 && sleeper.pendingCount == 1 }
        XCTAssertTrue(armed600, "delays: \(sleeper.delays())")

        // Server changes to 120 s: next scheduled ping reschedules to 120 s.
        transport.enqueue(.response(status: 200, json: #"{"ok":true,"pingIntervalSeconds":120}"#))
        sleeper.fire()
        let ticked = await waitUntil { transport.requestCount == 2 }
        XCTAssertTrue(ticked)
        let armed120 = await waitUntil { sleeper.delays().last == 120 && sleeper.pendingCount == 1 }
        XCTAssertTrue(armed120, "delays: \(sleeper.delays())")
        snap = await scheduler.snapshot()
        XCTAssertEqual(snap.pingIntervalSeconds, 120)
        XCTAssertEqual(snap.lastTrigger, .scheduled)
    }

    func testDefaultIntervalIsUsedUntilServerResponds() async {
        let transport = MockTransport()
        let sleeper = ManualSleeper()
        transport.enqueue(.failure(URLError(.timedOut)))
        let scheduler = makeScheduler(transport: transport, sleeper: sleeper)
        await scheduler.updateDeviceId("abc234def567")
        let snap = await scheduler.snapshot()
        XCTAssertEqual(snap.pingIntervalSeconds, 300)
        XCTAssertFalse(snap.intervalFromServer)
        let armed = await waitUntil { sleeper.delays().contains(300) }
        XCTAssertTrue(armed)
    }

    // MARK: 401 / 403 halt

    private func assertHaltBehavior(status: Int) async {
        let transport = MockTransport()
        let sleeper = ManualSleeper()
        let store = InMemoryPingerStore()
        let scheduler = makeScheduler(transport: transport, store: store, sleeper: sleeper)
        await scheduler.updateDeviceId("abc234def567")
        let armed = await waitUntil { sleeper.pendingCount == 1 }
        XCTAssertTrue(armed)
        XCTAssertEqual(transport.requestCount, 1)

        transport.enqueue(.response(status: status, json: #"{"ok":false,"error":"Invalid Device ID"}"#))
        sleeper.fire()
        let halted = await waitUntil { await scheduler.isHalted }
        XCTAssertTrue(halted, "scheduled ping with HTTP \(status) should halt")

        var snap = await scheduler.snapshot()
        XCTAssertTrue(snap.isHalted)
        XCTAssertEqual(snap.haltStatus, status)
        XCTAssertFalse(snap.isTimerRunning, "timer must stop immediately")
        XCTAssertEqual(snap.connectionState, .paused)
        let stopped = await waitUntil { sleeper.pendingCount == 0 }
        XCTAssertTrue(stopped, "pending timer sleep must be cancelled")
        XCTAssertTrue(store.load().isHalted)
        XCTAssertEqual(store.load().haltStatus, status)
        XCTAssertEqual(transport.requestCount, 2)

        // Subsequent scheduled ticks and manual test pings are refused and send nothing.
        await scheduler.scheduledTick()
        await scheduler.scheduledTick()
        let test = await scheduler.sendTestPing()
        XCTAssertEqual(test, .blockedHalted(status: status))
        await scheduler.start()
        XCTAssertEqual(transport.requestCount, 2)
        snap = await scheduler.snapshot()
        XCTAssertFalse(snap.isTimerRunning)

        // Halt survives a relaunch.
        let relaunched = makeScheduler(transport: transport, store: store)
        await relaunched.start()
        let relaunchedHalted = await relaunched.isHalted
        XCTAssertTrue(relaunchedHalted)
        XCTAssertEqual(transport.requestCount, 2)

        // Only an explicit Update resumes pinging.
        transport.enqueue(.response(status: 200, json: #"{"ok":true,"pingIntervalSeconds":300}"#))
        await scheduler.updateDeviceId("abc234def567")
        snap = await scheduler.snapshot()
        XCTAssertFalse(snap.isHalted)
        XCTAssertNil(snap.haltStatus)
        XCTAssertTrue(snap.isTimerRunning)
        XCTAssertEqual(transport.requestCount, 3)
        XCTAssertFalse(store.load().isHalted)
    }

    func testHTTP401HaltsAndResumesOnlyOnUpdate() async {
        await assertHaltBehavior(status: 401)
    }

    func testHTTP403HaltsAndResumesOnlyOnUpdate() async {
        await assertHaltBehavior(status: 403)
    }

    func testManualTestPing401HaltsScheduledPings() async {
        let transport = MockTransport()
        let scheduler = makeScheduler(transport: transport)
        await scheduler.updateDeviceId("abc234def567")
        transport.enqueue(.response(status: 401, json: #"{"ok":false,"error":"Invalid Device ID"}"#))
        let result = await scheduler.sendTestPing()
        XCTAssertEqual(result, .sent(.unauthorized(status: 401, error: "Invalid Device ID")))
        let snap = await scheduler.snapshot()
        XCTAssertTrue(snap.isHalted)
        XCTAssertFalse(snap.isTimerRunning)
    }

    // MARK: Unlink

    func testUnlinkClearsDeviceIdStopsTimerAndReturnsToUnconfigured() async {
        let transport = MockTransport()
        let sleeper = ManualSleeper()
        let store = InMemoryPingerStore()
        let scheduler = makeScheduler(transport: transport, store: store, sleeper: sleeper)
        await scheduler.updateDeviceId("abc234def567")
        let armed = await waitUntil { sleeper.pendingCount == 1 }
        XCTAssertTrue(armed)

        await scheduler.unlinkDeviceId()
        var snap = await scheduler.snapshot()
        XCTAssertNil(snap.deviceId)
        XCTAssertFalse(snap.isConfigured)
        XCTAssertFalse(snap.isTimerRunning)
        XCTAssertFalse(snap.isHalted)
        XCTAssertEqual(snap.connectionState, .notConfigured)
        XCTAssertNil(store.load().deviceId)
        let stopped = await waitUntil { sleeper.pendingCount == 0 }
        XCTAssertTrue(stopped)

        await scheduler.scheduledTick()
        let test = await scheduler.sendTestPing()
        await scheduler.start()
        XCTAssertEqual(test, .notConfigured)
        XCTAssertEqual(transport.requestCount, 1)
        snap = await scheduler.snapshot()
        XCTAssertFalse(snap.isTimerRunning)
        XCTAssertEqual(snap.pingIntervalSeconds, 300)
    }

    func testUnlinkClearsHaltState() async {
        let transport = MockTransport()
        let store = InMemoryPingerStore()
        transport.enqueue(.response(status: 403, json: #"{"ok":false,"error":"Forbidden"}"#))
        let scheduler = makeScheduler(transport: transport, store: store)
        await scheduler.updateDeviceId("abc234def567")
        var halted = await scheduler.isHalted
        XCTAssertTrue(halted)
        await scheduler.unlinkDeviceId()
        halted = await scheduler.isHalted
        XCTAssertFalse(halted)
        XCTAssertFalse(store.load().isHalted)
        XCTAssertNil(store.load().deviceId)
    }

    // MARK: Network and other errors do not halt

    func testNetworkErrorDoesNotHaltAndRetriesOnNextTick() async {
        let transport = MockTransport()
        let sleeper = ManualSleeper()
        let scheduler = makeScheduler(transport: transport, sleeper: sleeper)
        await scheduler.updateDeviceId("abc234def567")

        transport.enqueue(.failure(URLError(.notConnectedToInternet)))
        await scheduler.scheduledTick()
        var snap = await scheduler.snapshot()
        XCTAssertFalse(snap.isHalted)
        XCTAssertEqual(snap.connectionState, .error)
        XCTAssertTrue(snap.isTimerRunning)
        XCTAssertEqual(transport.requestCount, 2)

        // Next scheduled tick retries and succeeds.
        transport.enqueue(.response(status: 200, json: #"{"ok":true,"pingIntervalSeconds":300}"#))
        let armed = await waitUntil { sleeper.pendingCount == 1 }
        XCTAssertTrue(armed)
        sleeper.fire()
        let retried = await waitUntil { transport.requestCount == 3 }
        XCTAssertTrue(retried)
        let recovered = await waitUntil { await scheduler.snapshot().connectionState == .connected }
        XCTAssertTrue(recovered)
        snap = await scheduler.snapshot()
        XCTAssertFalse(snap.isHalted)
    }

    func testServerErrorDoesNotHalt() async {
        let transport = MockTransport()
        let scheduler = makeScheduler(transport: transport)
        await scheduler.updateDeviceId("abc234def567")
        transport.enqueue(.response(status: 503, json: #"{"ok":false,"error":"Unavailable"}"#))
        await scheduler.scheduledTick()
        var snap = await scheduler.snapshot()
        XCTAssertFalse(snap.isHalted)
        XCTAssertEqual(snap.lastStatusText, "Failed (HTTP 503): Unavailable")
        XCTAssertTrue(snap.isTimerRunning)
        await scheduler.scheduledTick()
        snap = await scheduler.snapshot()
        XCTAssertEqual(transport.requestCount, 3)
        XCTAssertEqual(snap.connectionState, .connected)
    }
}
