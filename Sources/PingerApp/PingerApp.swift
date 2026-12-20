import SwiftUI

@main
struct PingerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = PingerViewModel()

    var body: some Scene {
        MenuBarExtra {
            MenuContentView(model: model)
                .onAppear { model.start() }
        } label: {
            Image(systemName: model.statusSymbolName)
                .accessibilityLabel("Pinger: \(model.statusTitle)")
                .task { model.start() }
        }
        .menuBarExtraStyle(.window)
    }
}
