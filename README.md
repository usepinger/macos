# Pinger for macOS

Native Swift menu bar Pinger client for [Pinger](https://usepinger.com). It sends a heartbeat
(POST https://ping.usepinger.com/v1/ping) on the interval configured for the device on the
Pinger website, so Pinger can send you notifications when this Mac stops checking in.

Requires macOS 14 or later.

## Features

- Menu bar only app (LSUIElement), built with SwiftUI MenuBarExtra.
- Plain-text **Device ID** field (the Device ID is an identifier, not a password, so it is
  never masked) plus an **Update** button. The Device ID is stored in UserDefaults.
- **Send Test Ping Now** shows its result immediately in the popover.
- **Unlink Device ID** clears the saved Device ID, stops the timer and returns to the
  unconfigured state.
- Server-driven ping interval: starts at 300 seconds (5 minutes) until Pinger responds with
  pingIntervalSeconds, then reschedules whenever the server interval changes. The interval
  is shown as read-only status; it can only be changed on the website.
- HTTP 401/403 halt: if Pinger rejects the Device ID, all scheduled pings stop immediately, a
  paused banner is shown, and nothing is sent (including Test Ping) until you click **Update**.
  The paused state survives relaunching the app.
- Network errors and other HTTP errors do not halt; the next scheduled ping retries.
- Launch at login (SMAppService).
- Self-updates with [Sparkle 2](https://sparkle-project.org) from
  https://github.com/usepinger/macos/releases/latest/download/appcast.xml
- The device's friendly name is set on the Pinger website only.

## Backend contract

Request:

    POST https://ping.usepinger.com/v1/ping
    Content-Type: application/json
    X-Device-Id: <deviceId>
    Authorization: Bearer <deviceId>

    {
      "deviceId": "<deviceId>",
      "source": "macos",
      "device": "<Mac hostname>",
      "appVersion": "0.1.0",
      "osVersion": "macOS 14.x.x",
      "timestamp": "2026-12-20T23:28:00Z"
    }

Success (200): ok: true, receivedAt, status: "accepted", pingIntervalSeconds.

Error: ok: false, error, optional details. 401/403 mean the Device ID is missing or invalid
and halt the client.

## Project layout

    Package.swift
    Sources/PingerCore/     Pure Swift logic (no AppKit/SwiftUI): PingClient, PingScheduler,
                            PingerStore, models, PingTransport protocol
    Sources/PingerApp/      SwiftUI menu bar app, Sparkle wrapper, launch at login
    Tests/PingerCoreTests/  XCTest unit tests with a mock transport and manual timer
    Resources/Info.plist    Bundle template (LSUIElement, com.usepinger.macos, SUFeedURL)
    scripts/build-app.sh    Release build -> build-output/Pinger.app with Sparkle embedded

## Develop

    swift build            # debug build
    swift test             # unit tests
    swift run PingerApp    # run from the command line; Sparkle stays inactive outside a bundle

## Build the app bundle

    scripts/build-app.sh 0.1.0 1
    open build-output/Pinger.app

By default the bundle is ad-hoc signed for local testing. Set
SIGN_IDENTITY="Developer ID Application: ..." for a Developer ID signature with hardened runtime.

## Release and Sparkle flow (not yet set up)

Before the first public release:

1. Generate a Sparkle EdDSA key pair with Sparkle's generate_keys tool and add the public key
   as SUPublicEDKey in Resources/Info.plist. Keep the private key secret.
2. Sign with a Developer ID Application certificate and notarize the app with Apple.
3. Zip Pinger.app (e.g. ditto -c -k --keepParent Pinger.app Pinger-VERSION.zip).
4. Sign the zip with Sparkle's sign_update and generate appcast.xml (generate_appcast).
5. Publish a GitHub Release on usepinger/macos with the zip and appcast.xml attached.
   Because the feed URL uses releases/latest/download/appcast.xml, installed apps find the
   newest release automatically without changing the website.
