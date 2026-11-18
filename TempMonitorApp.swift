import SwiftUI
import AppKit
import ServiceManagement

// MARK: - App Entry Point

@main
struct TempMonitorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        Settings { EmptyView() }
    }
}

// MARK: - App Delegate

class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    let sensorManager = SensorManager()
    private var observation: Any?
    private var defaultsObserver: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Polling cadence is managed by SensorManager (idle while closed; the
        // stored interval is applied on init and while the popover is open).

        // Sync launch-at-login toggle with actual OS state
        let isEnabled = SMAppService.mainApp.status == .enabled
        UserDefaults.standard.set(isEnabled, forKey: "launchAtLogin")

        // Status bar item
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        if let button = statusItem.button {
            let img = NSImage(
                systemSymbolName: "thermometer.low",
                accessibilityDescription: "Thermo"
            )
            img?.isTemplate = true
            button.image = img
            button.imagePosition = .imageLeading
            button.attributedTitle = styledTitle(" --")
            button.action = #selector(togglePopover)
            button.target = self
        }

        // Popover
        popover = NSPopover()
        popover.contentSize = NSSize(width: 380, height: 400)
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        popover.contentViewController = NSHostingController(
            rootView: DashboardView(sensorManager: sensorManager)
                .frame(width: 380, height: 400)
        )

        // Update status bar on sensor changes (single batched snapshot publish)
        observation = sensorManager.$snapshot.sink { [weak self] _ in
            DispatchQueue.main.async { self?.updateStatusButton() }
        }

        // Update status bar when user changes settings (e.g. temp unit)
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            self?.updateStatusButton()
        }

        // Pause polling while the display or system is asleep; resume on wake.
        let ws = NSWorkspace.shared.notificationCenter
        for name: NSNotification.Name in [
            NSWorkspace.screensDidSleepNotification,
            NSWorkspace.willSleepNotification,
        ] {
            ws.addObserver(self, selector: #selector(onSleep), name: name, object: nil)
        }
        for name: NSNotification.Name in [
            NSWorkspace.screensDidWakeNotification,
            NSWorkspace.didWakeNotification,
        ] {
            ws.addObserver(self, selector: #selector(onWake), name: name, object: nil)
        }

        // Crash reporting: start it for returning opted-in users, then ask
        // first-run users for consent (both no-ops until a DSN is configured).
        Observability.startIfEnabled()
        Observability.requestConsentIfNeeded()

        // Start the Sparkle updater (background checks per SUEnableAutomaticChecks).
        _ = UpdaterController.shared
    }

    @objc private func onSleep() { sensorManager.suspend() }
    @objc private func onWake()  { sensorManager.resume() }

    // MARK: - NSPopoverDelegate

    // Refresh instantly when the window opens; the ongoing cadence is unchanged
    // (the menu bar already updates continuously at the user's chosen interval).
    func popoverDidShow(_ notification: Notification) { sensorManager.refreshNow() }

    private func updateStatusButton() {
        guard let button = statusItem.button else { return }

        let temp = sensorManager.maxDieTemp
        let unit = UserDefaults.standard.string(forKey: "tempUnit") ?? "C"

        // Dynamic icon
        let icon: String
        if temp >= 90 { icon = "thermometer.sun.fill" }
        else if temp >= 70 { icon = "thermometer.high" }
        else if temp >= 50 { icon = "thermometer.medium" }
        else { icon = "thermometer.low" }

        let img = NSImage(
            systemSymbolName: icon,
            accessibilityDescription: "Temperature"
        )
        img?.isTemplate = true
        button.image = img

        // Temperature text
        let text: String
        if sensorManager.sensorCount > 0 {
            let displayValue = unit == "F" ? temp * 9/5 + 32 : temp
            text = " \(Int(round(displayValue)))°"
        } else {
            text = " --"
        }
        button.attributedTitle = styledTitle(text)
    }

    private func styledTitle(_ text: String) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium),
            .baselineOffset: -0.5,
        ])
    }

    @objc private func togglePopover() {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }
}
