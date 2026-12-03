import Foundation
import AppKit
import Sentry

/// The app's marketing version, e.g. "0.5.0".
var appVersion: String {
    Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
}

/// Opt-in crash reporting via Sentry.
///
/// Nothing is sent unless BOTH a DSN is configured at build time AND the user
/// has explicitly opted in. Crash reports contain no personal data and no
/// temperature readings.
enum Observability {
    private static let enabledKey = "crashReportingEnabled"
    private static let askedKey   = "crashReportingAsked"

    /// DSN baked into the bundle at build time (empty/absent until configured).
    static var dsn: String? {
        let d = Bundle.main.object(forInfoDictionaryKey: "SentryDSN") as? String
        return (d?.isEmpty == false) ? d : nil
    }

    /// Crash reporting is only meaningful once a DSN has been configured.
    static var isConfigured: Bool { dsn != nil }

    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }
    static var hasAskedConsent: Bool { UserDefaults.standard.bool(forKey: askedKey) }

    /// Start Sentry if the user has opted in and a DSN exists.
    static func startIfEnabled() {
        guard let dsn, isEnabled else { return }
        SentrySDK.start { options in
            options.dsn = dsn
            options.releaseName = "thermo@\(appVersion)"
            options.environment = "production"
            options.sendDefaultPii = false
            // Crash capture does not need a periodic main-thread hang heartbeat.
            options.enableAppHangTracking = false
            options.enableAutoPerformanceTracing = false
        }
        thermoLog.info("Crash reporting started")
    }

    /// Toggle crash reporting on/off (from the settings menu).
    static func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(true, forKey: askedKey)
        UserDefaults.standard.set(enabled, forKey: enabledKey)
        if enabled {
            startIfEnabled()
        } else {
            SentrySDK.close()
            thermoLog.info("Crash reporting disabled")
        }
    }

    /// First-run opt-in prompt. Shown once, and only when a DSN is configured.
    static func requestConsentIfNeeded() {
        guard isConfigured, !hasAskedConsent else { return }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Help improve Thermo?"
        alert.informativeText = """
        Thermo can send anonymous crash reports so bugs can be found and fixed. \
        No personal data or temperature readings are collected. \
        You can change this anytime in the gear menu.
        """
        alert.addButton(withTitle: "Send Crash Reports")
        alert.addButton(withTitle: "Not Now")
        let enable = alert.runModal() == .alertFirstButtonReturn
        setEnabled(enable)
    }
}
