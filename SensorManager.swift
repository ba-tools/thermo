import Foundation
import Combine
import os

// MARK: - Logging

/// Unified logging for the app. View with:
///   log show --predicate 'subsystem == "org.batools.thermo"' --last 5m
let thermoLog = Logger(subsystem: "org.batools.thermo", category: "sensors")

// MARK: - Sensor Reading Model

struct SensorReading: Identifiable, Comparable {
    let id: String
    let rawName: String
    let name: String
    let temperature: Double
    let category: String

    var sortKey: (String, String, Int) {
        let parts = name.split(separator: " ")
        if let last = parts.last, let num = Int(last) {
            let prefix = parts.dropLast().joined(separator: " ")
            return (category, prefix, num)
        }
        return (category, name, 0)
    }

    static func < (lhs: SensorReading, rhs: SensorReading) -> Bool {
        let l = lhs.sortKey, r = rhs.sortKey
        if l.0 != r.0 { return l.0 < r.0 }
        if l.1 != r.1 { return l.1 < r.1 }
        return l.2 < r.2
    }
}

// MARK: - Overview Reading Model

struct OverviewReading: Identifiable {
    let id: String
    let name: String
    let icon: String
    let maxTemp: Double
    let avgTemp: Double
    let sensorCount: Int
}

// MARK: - Sensor Snapshot
//
// Immutable value type holding one complete poll's worth of derived state.
// Computed off the main thread, then published once — so a single poll fires
// exactly one SwiftUI invalidation instead of one per property.

struct SensorSnapshot {
    var readings: [SensorReading]
    var overviewReadings: [OverviewReading]
    var sensorCount: Int
    var maxDieTemp: Double
    var avgDieTemp: Double
    var minDieTemp: Double
    var lastUpdate: Date

    static let empty = SensorSnapshot(
        readings: [], overviewReadings: [], sensorCount: 0,
        maxDieTemp: 0, avgDieTemp: 0, minDieTemp: 0, lastUpdate: .distantPast
    )
}

// MARK: - IOKit Dynamic Loading

private typealias CreateFunc       = @convention(c) (CFAllocator?) -> UnsafeMutableRawPointer?
private typealias SetMatchingFunc  = @convention(c) (UnsafeMutableRawPointer, CFDictionary) -> Void
private typealias CopyServicesFunc = @convention(c) (UnsafeMutableRawPointer) -> Unmanaged<CFArray>?
private typealias CopyPropertyFunc = @convention(c) (UnsafeMutableRawPointer, CFString) -> Unmanaged<CFTypeRef>?
private typealias CopyEventFunc    = @convention(c) (UnsafeMutableRawPointer, Int64, Int32, Int64) -> UnsafeMutableRawPointer?
private typealias GetFloatFunc     = @convention(c) (UnsafeMutableRawPointer, UInt32) -> Double

private struct IOKitBridge {
    let client: UnsafeMutableRawPointer
    let copyServices: CopyServicesFunc
    let copyProperty: CopyPropertyFunc
    let copyEvent: CopyEventFunc
    let getFloat: GetFloatFunc

    static let shared: IOKitBridge? = {
        guard let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW) else {
            thermoLog.error("Failed to dlopen IOKit framework")
            return nil
        }
        func load<T>(_ name: String) -> T? {
            guard let sym = dlsym(handle, name) else { return nil }
            return unsafeBitCast(sym, to: T.self)
        }
        guard let c: CreateFunc = load("IOHIDEventSystemClientCreate"),
              let sm: SetMatchingFunc = load("IOHIDEventSystemClientSetMatching"),
              let cs: CopyServicesFunc = load("IOHIDEventSystemClientCopyServices"),
              let cp: CopyPropertyFunc = load("IOHIDServiceClientCopyProperty"),
              let ce: CopyEventFunc = load("IOHIDServiceClientCopyEvent"),
              let gf: GetFloatFunc = load("IOHIDEventGetFloatValue")
        else {
            thermoLog.error("Failed to resolve one or more IOKit HID symbols (macOS API may have changed)")
            return nil
        }

        // Create client once and reuse — avoids leaking a new client every poll
        guard let client = c(kCFAllocatorDefault) else {
            thermoLog.error("IOHIDEventSystemClientCreate returned nil")
            return nil
        }
        let matching: [String: Any] = ["PrimaryUsagePage": 0xFF00, "PrimaryUsage": 5]
        sm(client, matching as CFDictionary)

        thermoLog.debug("IOKit HID sensor bridge initialized")
        return IOKitBridge(client: client, copyServices: cs,
                           copyProperty: cp, copyEvent: ce, getFloat: gf)
    }()
}

// MARK: - Sensor Manager

final class SensorManager: ObservableObject {
    /// Single batched publish point — one poll → one SwiftUI invalidation.
    @Published private(set) var snapshot: SensorSnapshot = .empty
    @Published private(set) var isAvailable: Bool = true

    // Convenience accessors so existing views/AppDelegate read state unchanged.
    var readings: [SensorReading]          { snapshot.readings }
    var overviewReadings: [OverviewReading] { snapshot.overviewReadings }
    var sensorCount: Int                    { snapshot.sensorCount }
    var maxDieTemp: Double                  { snapshot.maxDieTemp }
    var avgDieTemp: Double                  { snapshot.avgDieTemp }
    var minDieTemp: Double                  { snapshot.minDieTemp }
    var lastUpdate: Date                    { snapshot.lastUpdate }

    private var timer: Timer?

    /// Sensor I/O runs here so the main thread is never blocked by IOKit.
    private let readQueue = DispatchQueue(label: "org.batools.thermo.sensors", qos: .utility)

    // The menu bar shows temperature continuously at the user-chosen interval.
    // Two battery optimizations that do NOT change the visible update rate:
    // timer coalescing (tolerance) and pausing only while the display/system is
    // asleep — when nothing is visible anyway.
    private var userInterval: TimeInterval = 3.0   // update cadence (user setting)
    private var isSuspended = false                // display/system asleep?

    var menuBarIcon: String {
        if maxDieTemp >= 90 { return "thermometer.sun.fill" }
        if maxDieTemp >= 70 { return "thermometer.high" }
        if maxDieTemp >= 50 { return "thermometer.medium" }
        return "thermometer.low"
    }

    var menuBarText: String {
        guard sensorCount > 0 else { return "--" }
        return "\(Int(round(maxDieTemp)))°"
    }

    init() {
        isAvailable = IOKitBridge.shared != nil
        if !isAvailable {
            thermoLog.error("Sensor bridge unavailable — no temperatures will be shown")
        }
        let stored = UserDefaults.standard.double(forKey: "pollingInterval")
        if stored > 0 { userInterval = stored }
        refresh()      // immediate first reading so the menu bar populates at launch
        applyPolling() // popover starts closed → idle cadence
    }

    deinit {
        timer?.invalidate()
    }

    /// Update cadence chosen by the user in Settings — governs the continuous
    /// menu-bar updates.
    func setUserInterval(_ interval: TimeInterval) {
        userInterval = interval
        applyPolling()
    }

    /// Refresh immediately (e.g. the instant the popover opens) for
    /// responsiveness; the ongoing cadence is unchanged.
    func refreshNow() {
        refresh()
    }

    /// Pause polling while the display/system is asleep (nothing is visible);
    /// resume with an immediate reading on wake.
    func suspend() {
        guard !isSuspended else { return }
        isSuspended = true
        applyPolling()
    }

    func resume() {
        guard isSuspended else { return }
        isSuspended = false
        refresh()
        applyPolling()
    }

    private func applyPolling() {
        timer?.invalidate()
        timer = nil
        guard !isSuspended else {
            thermoLog.debug("Polling suspended (display/system asleep)")
            return
        }
        let interval = userInterval
        let t = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.refresh()
        }
        // Let the OS coalesce our wakeups with other timers — a battery win that
        // does not change the visible update rate.
        t.tolerance = interval * 0.25
        timer = t
        thermoLog.debug("Polling every \(interval, format: .fixed(precision: 1))s")
    }

    func refresh() {
        readQueue.async { [weak self] in
            let snap = Self.buildSnapshot()
            DispatchQueue.main.async {
                self?.snapshot = snap
            }
        }
    }

    // MARK: - Snapshot Building (runs off the main thread)

    private static func buildSnapshot() -> SensorSnapshot {
        let readings = readTemperatures()
        let dieTemps = readings.filter { $0.category == "Die" }.map { $0.temperature }
        thermoLog.debug("Read \(readings.count, privacy: .public) sensors on \(Thread.isMainThread ? "MAIN" : "background", privacy: .public) thread")
        return SensorSnapshot(
            readings: readings,
            overviewReadings: buildOverview(readings),
            sensorCount: readings.count,
            maxDieTemp: dieTemps.max() ?? 0,
            avgDieTemp: dieTemps.isEmpty ? 0 : dieTemps.reduce(0, +) / Double(dieTemps.count),
            minDieTemp: dieTemps.min() ?? 0,
            lastUpdate: Date()
        )
    }

    private static func buildOverview(_ readings: [SensorReading]) -> [OverviewReading] {
        let groups: [(key: String, name: String, icon: String)] = [
            ("Die", "CPU / GPU", "cpu"),
            ("Device", "Device", "laptopcomputer"),
            ("Storage", "Storage", "internaldrive"),
            ("Battery", "Battery", "battery.100percent"),
        ]
        return groups.compactMap { group in
            let sensors = readings.filter { $0.category == group.key }
            guard !sensors.isEmpty else { return nil }
            let temps = sensors.map { $0.temperature }
            return OverviewReading(
                id: group.key,
                name: group.name,
                icon: group.icon,
                maxTemp: temps.max() ?? 0,
                avgTemp: temps.reduce(0, +) / Double(temps.count),
                sensorCount: sensors.count
            )
        }
    }

    // MARK: - Sensor Reading

    private struct RawSensor {
        let rawName: String
        let locationID: Int
        let temperature: Double
    }

    private struct GroupKey: Hashable {
        let rawName: String
        let locationID: Int
    }

    private static func readTemperatures() -> [SensorReading] {
        guard let bridge = IOKitBridge.shared else { return [] }

        guard let services = bridge.copyServices(bridge.client)?.takeRetainedValue() else { return [] }

        let count = CFArrayGetCount(services)
        var rawSensors: [RawSensor] = []

        for i in 0..<count {
            // Guard against a nil service pointer rather than force-unwrapping.
            guard let rawPtr = CFArrayGetValueAtIndex(services, i) else { continue }
            let svc = UnsafeMutableRawPointer(mutating: rawPtr)

            let rawName = bridge.copyProperty(svc, "Product" as CFString)?
                .takeRetainedValue() as? String ?? "Sensor \(i)"

            var locationID = 0
            if let locRef = bridge.copyProperty(svc, "LocationID" as CFString) {
                if let num = locRef.takeRetainedValue() as? Int {
                    locationID = num
                }
            }

            guard let event = bridge.copyEvent(svc, 15, 0, 0) else { continue }
            let temp = bridge.getFloat(event, UInt32(15) << 16)
            // Balance the +1 retain from copyEvent.
            _ = Unmanaged<AnyObject>.fromOpaque(event).takeRetainedValue()

            if temp > -40 && temp < 200 {
                rawSensors.append(RawSensor(rawName: rawName, locationID: locationID, temperature: temp))
            }
        }

        // Deduplicate by (rawName, locationID), averaging temperatures
        var groups: [GroupKey: [Double]] = [:]
        var groupOrder: [GroupKey] = []

        for sensor in rawSensors {
            let key = GroupKey(rawName: sensor.rawName, locationID: sensor.locationID)
            if groups[key] == nil {
                groupOrder.append(key)
            }
            groups[key, default: []].append(sensor.temperature)
        }

        // Count how many unique groups share the same rawName (for numbering)
        var nameCounts: [String: Int] = [:]
        for key in groupOrder {
            nameCounts[key.rawName, default: 0] += 1
        }

        // Build deduplicated readings
        var readings: [SensorReading] = []
        var nameOccurrence: [String: Int] = [:]

        for key in groupOrder {
            let temps = groups[key]!
            let avgTemp = temps.reduce(0, +) / Double(temps.count)

            let base = classify(key.rawName)
            var displayName = base.name

            // Append number to distinguish sensors that share the same rawName
            // but have different locationIDs (e.g., 6 battery sensors)
            if nameCounts[key.rawName, default: 0] > 1 {
                let n = (nameOccurrence[key.rawName] ?? 0) + 1
                nameOccurrence[key.rawName] = n
                displayName = "\(displayName) \(n)"
            }

            readings.append(SensorReading(
                id: "\(key.rawName)_\(key.locationID)",
                rawName: key.rawName,
                name: displayName,
                temperature: avgTemp,
                category: base.category
            ))
        }

        return readings.sorted()
    }

    // MARK: - Naming & Categorization

    /// Cache of rawName → (displayName, category). Sensor raw names are stable,
    /// so each is classified once instead of on every poll. Only ever read/written
    /// from the serial `readQueue`, so no locking is required.
    private static var classifyCache: [String: (name: String, category: String)] = [:]

    private static func classify(_ rawName: String) -> (name: String, category: String) {
        if let hit = classifyCache[rawName] { return hit }
        let result = (name: friendlyName(rawName), category: categorize(rawName))
        classifyCache[rawName] = result
        return result
    }

    private static func categorize(_ raw: String) -> String {
        let l = raw.lowercased()
        if l.contains("tdie")  { return "Die" }
        if l.contains("tdev")  { return "Device" }
        if l.contains("tcal")  { return "Calibration" }
        if l.contains("nvme") || l.contains("nand") || l.contains("ssd") { return "Storage" }
        if l.contains("gas gauge") || l.contains("battery") { return "Battery" }
        return "Other"
    }

    private static func friendlyName(_ raw: String) -> String {
        let p = raw.trimmingCharacters(in: .whitespaces)

        if let range = p.range(of: #"tdie(\d+)"#, options: .regularExpression) {
            let num = String(p[range]).replacingOccurrences(of: "tdie", with: "")
            return "Die \(num)"
        }
        if let range = p.range(of: #"tdev(\d+)"#, options: .regularExpression) {
            let num = String(p[range]).replacingOccurrences(of: "tdev", with: "")
            return "Dev \(num)"
        }
        if p.lowercased().contains("tcal") {
            return "Calibration"
        }
        if p.lowercased().contains("gas gauge") {
            return "Battery"
        }
        return p
    }
}
