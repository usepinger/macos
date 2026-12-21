import AppKit
import Foundation
import Observation
import PingerCore

/// Main-actor view model that mirrors PingScheduler state for SwiftUI.
@MainActor
@Observable
final class PingerViewModel {
    static let appVersion: String =
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.1.0-dev"

    private(set) var snapshot: PingerSnapshot?
    /// Text in the plain-text Device ID field.
    var deviceIdInput: String = ""
    private(set) var testPingMessage: String?
    private(set) var isSendingTestPing = false
    private(set) var isUpdating = false
    var launchAtLogin: Bool = LaunchAtLogin.isEnabled
    private(set) var launchAtLoginError: String?

    let updaterAvailable = UpdaterController.isBundledWithFeed
    let launchAtLoginSupported = LaunchAtLogin.isSupported

    @ObservationIgnored private let scheduler: PingScheduler
    @ObservationIgnored private var observeTask: Task<Void, Never>?

    init() {
        let client = PingClient(clientInfo: .current(appVersion: Self.appVersion))
        scheduler = PingScheduler(client: client, store: UserDefaultsPingerStore())
    }

    func start() {
        guard observeTask == nil else { return }
        let scheduler = self.scheduler
        observeTask = Task { [weak self] in
            let stream = await scheduler.updates()
            await scheduler.start()
            for await snap in stream {
                guard let self else { return }
                self.apply(snap)
            }
        }
    }

    private func apply(_ snap: PingerSnapshot) {
        let previousId = snapshot?.deviceId
        let isFirst = snapshot == nil
        snapshot = snap
        // Keep the field in sync when the saved Device ID changes from outside the field
        // (initial load, unlink), but don't clobber what the user is typing.
        if isFirst || snap.deviceId != previousId {
            deviceIdInput = snap.deviceId ?? ""
        }
        if snap.deviceId == nil { testPingMessage = nil }
    }

    var connectionState: PingerConnectionState { snapshot?.connectionState ?? .notConfigured }
    var isHalted: Bool { snapshot?.isHalted ?? false }
    var isConfigured: Bool { snapshot?.isConfigured ?? false }

    var statusSymbolName: String {
        switch connectionState {
        case .connected: return "checkmark.circle"
        case .paused: return "pause.circle"
        case .error: return "exclamationmark.triangle"
        case .notConfigured: return "circle.dashed"
        case .waiting: return "clock"
        }
    }

    var statusTitle: String {
        switch connectionState {
        case .connected: return "Connected"
        case .paused: return "Paused"
        case .error: return "Error"
        case .notConfigured: return "Not configured"
        case .waiting: return "Connecting…"
        }
    }

    var pausedBannerText: String? {
        guard let snap = snapshot, snap.isHalted else { return nil }
        let code = snap.haltStatus.map(String.init) ?? "401/403"
        return "Pinging paused after HTTP \(code). Verify your Device ID and click Update to resume."
    }

    var intervalText: String {
        guard let snap = snapshot else { return "" }
        let source = snap.intervalFromServer ? "set on the Pinger website" : "default until Pinger responds"
        return "Ping interval: every \(formatDuration(seconds: snap.pingIntervalSeconds)) (\(source))"
    }

    var lastPingText: String {
        guard let snap = snapshot, let at = snap.lastPingAt else { return "Last ping: never" }
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .medium
        return "Last ping: \(formatter.string(from: at)) — \(snap.lastStatusText)"
    }

    /// Update / Save: the only action that resumes pinging after a 401/403 halt.
    func update() {
        let value = deviceIdInput
        isUpdating = true
        testPingMessage = nil
        Task {
            let ok = await scheduler.updateDeviceId(value)
            isUpdating = false
            if !ok { testPingMessage = "Enter your Device ID first." }
        }
    }

    func sendTestPing() {
        isSendingTestPing = true
        testPingMessage = "Sending test ping…"
        Task {
            let result = await scheduler.sendTestPing()
            isSendingTestPing = false
            switch result {
            case .notConfigured:
                testPingMessage = "Test ping not sent: enter your Device ID first."
            case .blockedHalted(let status):
                testPingMessage = "Test ping not sent: pinging is paused after HTTP \(status.map(String.init) ?? "401/403"). Verify your Device ID and click Update to resume."
            case .sent(let outcome):
                switch outcome {
                case .accepted:
                    testPingMessage = "Test ping succeeded."
                case .unauthorized(let status, _):
                    testPingMessage = "Test ping failed (HTTP \(status)): invalid or unauthorized Device ID. Scheduled pings are paused."
                case .httpError(let status, let error):
                    testPingMessage = "Test ping failed (HTTP \(status))" + (error.map { ": \($0)" } ?? "") + "."
                case .networkError(let message):
                    testPingMessage = "Test ping failed: \(message)."
                }
            }
        }
    }

    func unlink() {
        testPingMessage = nil
        deviceIdInput = ""
        Task { await scheduler.unlinkDeviceId() }
    }

    func checkForUpdates() {
        UpdaterController.shared.checkForUpdates()
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LaunchAtLogin.setEnabled(enabled)
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = "Could not change launch at login: \(error.localizedDescription)"
        }
        launchAtLogin = LaunchAtLogin.isEnabled
    }

    func quit() {
        NSApp.terminate(nil)
    }
}
