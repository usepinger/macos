import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu bar only: no Dock icon even when launched via swift run (the bundled
        // app also sets LSUIElement in Info.plist).
        NSApp.setActivationPolicy(.accessory)
    }
}
