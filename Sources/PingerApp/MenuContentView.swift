import SwiftUI
import PingerCore

/// Popover content shown from the menu bar icon.
struct MenuContentView: View {
    @Bindable var model: PingerViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: model.statusSymbolName)
                Text("Pinger").font(.headline)
                Spacer()
                Text(model.statusTitle).foregroundStyle(.secondary)
            }

            if let banner = model.pausedBannerText {
                Text(banner)
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Device ID").font(.subheadline)
                // Plain-text field on purpose: the Device ID is an identifier, not a password.
                TextField("Device ID", text: $model.deviceIdInput)
                    .textFieldStyle(.roundedBorder)
                    .disableAutocorrection(true)
                    .onSubmit { model.update() }
                HStack {
                    Button("Update") { model.update() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(model.isUpdating || model.deviceIdInput.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button("Unlink Device ID") { model.unlink() }
                        .disabled(!model.isConfigured)
                }
                Text("Copy your Device ID from the Pinger website dashboard.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Divider()

            VStack(alignment: .leading, spacing: 2) {
                Text(model.lastPingText)
                Text(model.intervalText)
                    .foregroundStyle(.secondary)
            }
            .font(.callout)

            Button(model.isSendingTestPing ? "Sending…" : "Send Test Ping Now") { model.sendTestPing() }
                .disabled(model.isSendingTestPing || !model.isConfigured || model.isHalted)
            if let message = model.testPingMessage {
                Text(message)
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            if model.launchAtLoginSupported {
                Toggle("Launch at login", isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { model.setLaunchAtLogin($0) }
                ))
                .toggleStyle(.checkbox)
                if let err = model.launchAtLoginError {
                    Text(err).font(.caption).foregroundStyle(.red)
                }
            }

            HStack {
                Button("Check for Updates…") { model.checkForUpdates() }
                    .disabled(!model.updaterAvailable)
                    .help(model.updaterAvailable ? "Check for a newer version of Pinger" : "Available when running the installed Pinger app")
                Spacer()
                Button("Quit Pinger") { model.quit() }
                    .keyboardShortcut("q")
            }

            Text("Version \(PingerViewModel.appVersion)")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(14)
        .frame(width: 320)
    }
}
