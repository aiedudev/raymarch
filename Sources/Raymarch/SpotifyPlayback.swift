import AppKit
import RaymarchCore

/// Send Spotify's play-track event to a running process. Addressing the PID
/// prevents macOS from reopening the app if it quits between lookup and send.
enum SpotifyPlayback {
    private static let bundleID = "com.spotify.client"

    @MainActor static func launchConfiguration() -> NSWorkspace.OpenConfiguration {
        let options = NSWorkspace.OpenConfiguration()
        options.activates = false
        options.hides = true
        return options
    }

    @MainActor static func play(_ uri: String) async throws {
        let app: NSRunningApplication
        let keepHidden: Bool
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
            app = running
            keepHidden = running.isHidden
        } else {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
                throw ConfigError("Install Spotify to play music.")
            }
            app = try await NSWorkspace.shared.openApplication(at: url, configuration: launchConfiguration())
            keepHidden = true
        }
        try Task.checkCancellation()
        let pid = app.processIdentifier
        let wasActive = app.isActive
        defer {
            // Some versions reveal the player when the playback context changes.
            if (keepHidden && !app.isHidden) || (!wasActive && app.isActive) { app.hide() }
        }
        try await Task.detached(priority: .userInitiated) {
            let reply = try event(uri, pid: pid).sendEvent(options: [.waitForReply, .neverInteract], timeout: 10)
            if let error = reply.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber)), error.int32Value != 0 {
                throw NSError(domain: NSOSStatusErrorDomain, code: Int(error.int32Value))
            }
        }.value
    }

    static func event(_ uri: String, pid: pid_t) -> NSAppleEventDescriptor {
        // Spotify.sdef defines play track as spfy/PCtx, with the URI as direct parameter.
        let event = NSAppleEventDescriptor(eventClass: 0x73706679, eventID: 0x50437478,
                                            targetDescriptor: NSAppleEventDescriptor(processIdentifier: pid),
                                            returnID: AEReturnID(kAutoGenerateReturnID),
                                            transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(NSAppleEventDescriptor(string: uri), forKeyword: AEKeyword(keyDirectObject))
        return event
    }
}
