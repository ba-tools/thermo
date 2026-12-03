import SwiftUI
import AppKit

// No telemetry or updater is started in the visual test process.
enum Observability {
    static var isConfigured: Bool { false }
    static func setEnabled(_ value: Bool) {}
}
final class UpdaterController {
    static let shared = UpdaterController()
    func checkForUpdates() {}
}
final class PreviewSensors: SensorSource {
    var isAvailable: Bool { true }
    func discover() -> [SensorDescriptor] {
        (0..<14).map { SensorDescriptor(token: UInt($0 + 1), rawName: "tdie\($0)", locationID: $0) }
        + (0..<6).map { SensorDescriptor(token: UInt($0 + 20), rawName: "Gas Gauge", locationID: $0) }
        + [SensorDescriptor(token: 30, rawName: "NVMe", locationID: 0)]
    }
    func temperature(for sensor: SensorDescriptor) -> Double? { sensor.token < 20 ? 48.5 + Double(sensor.token) / 2 : 34.2 }
}

@MainActor
final class ValidationDelegate: NSObject, NSApplicationDelegate {
    let manager = SensorManager(reader: SensorReader(source: PreviewSensors()), startImmediately: false)
    var window: NSWindow!
    var host: NSHostingView<AnyView>!
    let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    var stage = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        manager.setDashboardVisible(true)
        window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 380, height: 400),
                          styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "Thermo UI validation"
        host = NSHostingView(rootView: AnyView(DashboardView(sensorManager: manager).background(Color(nsColor: .windowBackgroundColor))))
        window.contentView = host
        window.appearance = NSAppearance(named: .aqua)
        window.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.advance() }
    }

    func segmentedControl(in view: NSView) -> NSSegmentedControl? {
        if let control = view as? NSSegmentedControl { return control }
        for child in view.subviews { if let control = segmentedControl(in: child) { return control } }
        return nil
    }

    func save(_ name: String) {
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        // Render this app's own view, including its window background. This works
        // with the display asleep and needs no screen-capture permission.
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { fatalError("No bitmap") }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try! bitmap.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name + ".png"))
        print("Saved \(name)")
    }

    func advance() {
        guard manager.sensorCount == 21 else { fatalError("Dashboard did not receive readings") }
        guard let control = segmentedControl(in: host) else { fatalError("No native tab control") }
        precondition(control.segmentCount == 2)
        precondition(control.label(forSegment: 0) == "Overview" && control.label(forSegment: 1) == "Advanced")
        precondition(control.isEnabled(forSegment: 0) && control.isEnabled(forSegment: 1))
        switch stage {
        case 0:
            precondition(control.selectedSegment == 0)
            save("light-overview")
            control.selectedSegment = 1
            control.sendAction(control.action, to: control.target)
        case 1:
            precondition(control.selectedSegment == 1)
            save("light-advanced")
            window.appearance = NSAppearance(named: .darkAqua)
        case 2:
            save("dark-advanced")
            control.selectedSegment = 0
            control.sendAction(control.action, to: control.target)
        case 3:
            precondition(control.selectedSegment == 0)
            save("dark-overview")
            manager.stop()
            print("PASS native tab labels, selection, enabled state, and light/dark renders")
            NSApp.terminate(nil)
            return
        default: fatalError("Unexpected stage")
        }
        stage += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.advance() }
    }
}

@main
struct UIValidation {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = ValidationDelegate()
        app.delegate = delegate
        app.run()
        withExtendedLifetime(delegate) {}
    }
}
