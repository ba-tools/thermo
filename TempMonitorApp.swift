import SwiftUI
import AppKit
import Combine
import ServiceManagement
import IOKit.ps
import CoreGraphics

@main
struct TempMonitorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    var body: some Scene { Settings { EmptyView() } }
}

@MainActor
class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    let sensorManager: SensorManager
    private var observation: AnyCancellable?
    private var defaultsObserver: NSObjectProtocol?
    private var powerObservers: [NSObjectProtocol] = []
    private var powerSource: CFRunLoopSource?
    private var previousPresentation: StatusPresentation?
    private var symbolImages: [String: NSImage] = [:]
    private var cachedUnit = "C"
    private let restoreLegacyLogin: Bool

    override init() {
        restoreLegacyLogin = Self.migrateLegacyPreferences()
        sensorManager = SensorManager(startImmediately: false)
        super.init()
    }

    private static func migrateLegacyPreferences() -> Bool {
        let defaults = UserDefaults.standard
        guard Bundle.main.bundleIdentifier == "org.batools.thermo",
              !defaults.bool(forKey: "legacyPreferencesMigrated") else { return false }
        let legacy = defaults.persistentDomain(forName: "com.mohsin.thermo") ?? [:]
        for key in ["pollingInterval", "tempUnit", "launchAtLogin"] {
            if let value = legacy[key] { defaults.set(value, forKey: key) }
        }
        defaults.set(true, forKey: "legacyPreferencesMigrated")
        return legacy["launchAtLogin"] as? Bool ?? false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if restoreLegacyLogin, SMAppService.mainApp.status != .enabled {
            do { try SMAppService.mainApp.register() }
            catch { thermoLog.error("Could not restore launch at login: \(error.localizedDescription)") }
        }
        UserDefaults.standard.set(SMAppService.mainApp.status == .enabled, forKey: "launchAtLogin")
        cachedUnit = UserDefaults.standard.string(forKey: "tempUnit") ?? "C"

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.imagePosition = .imageLeading
            button.action = #selector(togglePopover)
            button.target = self
        }
        popover = NSPopover()
        popover.contentSize = NSSize(width: 380, height: 400)
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        // The dashboard is created on first open. Thereafter it retains tab/scroll
        // state but receives no sensor publications while hidden.

        observation = sensorManager.menuBarUpdates.sink { [weak self] reading in
            self?.updateStatusButton(reading)
        }
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.settingsChanged() }
        }

        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(displayDidSleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(displayDidWake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(systemWillSleep), name: NSWorkspace.willSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(systemDidWake), name: NSWorkspace.didWakeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(sessionInactive), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        workspace.addObserver(self, selector: #selector(sessionActive), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)

        updatePowerState()
        for name in [Notification.Name.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification] {
            powerObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updatePowerState() }
            })
        }
        powerSource = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let delegate = Unmanaged<AppDelegate>.fromOpaque(context).takeUnretainedValue()
            // This source is registered only on the main run loop.
            MainActor.assumeIsolated { delegate.updatePowerState() }
        }, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue()
        if let powerSource { CFRunLoopAddSource(CFRunLoopGetMain(), powerSource, .commonModes) }
        var displayCount: UInt32 = 0
        if CGGetOnlineDisplayList(0, nil, &displayCount) == .success {
            var displays = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
            if CGGetOnlineDisplayList(displayCount, &displays, &displayCount) == .success,
               displays.prefix(Int(displayCount)).allSatisfy({ CGDisplayIsAsleep($0) != 0 }) {
                sensorManager.suspend(.display)
            }
        }
        sensorManager.start()

        Observability.startIfEnabled()
        Observability.requestConsentIfNeeded()
        _ = UpdaterController.shared
    }

    private func settingsChanged() {
        let defaults = UserDefaults.standard
        let unit = defaults.string(forKey: "tempUnit") ?? "C"
        if cachedUnit != unit {
            cachedUnit = unit
            updateStatusButton(sensorManager.menuBarUpdates.value)
        }
        sensorManager.updateSettings(interval: defaults.object(forKey: "pollingInterval") as? Double ?? 3,
                                     energySaver: defaults.bool(forKey: "energySaver"))
    }

    private func updatePowerState() {
        let process = ProcessInfo.processInfo
        var battery = false
        if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let source = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() {
            battery = source as String == kIOPSBatteryPowerValue
        }
        sensorManager.updatePowerState(onBattery: battery, lowPowerMode: process.isLowPowerModeEnabled,
                                       thermalPressure: process.thermalState == .serious || process.thermalState == .critical)
    }

    @objc private func displayDidSleep() { sensorManager.suspend(.display) }
    @objc private func displayDidWake() { sensorManager.resume(.display) }
    @objc private func systemWillSleep() { sensorManager.suspend(.system) }
    @objc private func systemDidWake() { sensorManager.resume(.system) }
    @objc private func sessionInactive() { sensorManager.suspend(.session) }
    @objc private func sessionActive() { sensorManager.resume(.session) }

    func popoverWillShow(_ notification: Notification) { sensorManager.setDashboardVisible(true) }
    func popoverDidClose(_ notification: Notification) { sensorManager.setDashboardVisible(false) }

    private func updateStatusButton(_ reading: MenuBarReading) {
        guard let button = statusItem.button else { return }
        let presentation = StatusPresentation(reading: reading, unit: cachedUnit)
        guard presentation != previousPresentation else { return }
        if presentation.icon != previousPresentation?.icon {
            if symbolImages[presentation.icon] == nil {
                let image = NSImage(systemSymbolName: presentation.icon, accessibilityDescription: "Temperature")
                image?.isTemplate = true
                symbolImages[presentation.icon] = image
            }
            button.image = symbolImages[presentation.icon]
        }
        if presentation.title != previousPresentation?.title {
            button.attributedTitle = NSAttributedString(string: presentation.title, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium),
                .baselineOffset: -0.5,
            ])
        }
        previousPresentation = presentation
    }

    @objc private func togglePopover() {
        guard let button = statusItem.button else { return }
        if popover.isShown { popover.performClose(nil) }
        else {
            if popover.contentViewController == nil {
                popover.contentViewController = NSHostingController(
                    rootView: DashboardView(sensorManager: sensorManager).frame(width: 380, height: 400)
                )
            }
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        sensorManager.stop()
        observation?.cancel()
        if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
        for observer in powerObservers { NotificationCenter.default.removeObserver(observer) }
        if let powerSource { CFRunLoopSourceInvalidate(powerSource) }
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }
}
