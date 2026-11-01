import Foundation
import Combine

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
        else { return nil }

        // Create client once and reuse — avoids leaking a new client every poll
        guard let client = c(kCFAllocatorDefault) else { return nil }
        let matching: [String: Any] = ["PrimaryUsagePage": 0xFF00, "PrimaryUsage": 5]
        sm(client, matching as CFDictionary)

        return IOKitBridge(client: client, copyServices: cs,
                           copyProperty: cp, copyEvent: ce, getFloat: gf)
    }()
}

// MARK: - Sensor Manager

class SensorManager: ObservableObject {
    @Published var readings: [SensorReading] = []
    @Published var maxDieTemp: Double = 0
    @Published var avgDieTemp: Double = 0
    @Published var minDieTemp: Double = 0
    @Published var sensorCount: Int = 0
    @Published var lastUpdate: Date = Date()
    @Published var isAvailable: Bool = true

    private var timer: Timer?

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

    var overviewReadings: [OverviewReading] {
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

    init() {
        isAvailable = IOKitBridge.shared != nil
        refresh()
        startPolling()
    }

    deinit {
        timer?.invalidate()
    }

    func startPolling(interval: TimeInterval = 3.0) {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.refresh()
        }
    }

    func refresh() {
        let newReadings = Self.readTemperatures()
        readings = newReadings
        sensorCount = newReadings.count
        lastUpdate = Date()

        let dieTemps = newReadings.filter { $0.category == "Die" }.map { $0.temperature }
        maxDieTemp = dieTemps.max() ?? 0
        minDieTemp = dieTemps.min() ?? 0
        avgDieTemp = dieTemps.isEmpty ? 0 : dieTemps.reduce(0, +) / Double(dieTemps.count)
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
            let svc = UnsafeMutableRawPointer(mutating: CFArrayGetValueAtIndex(services, i)!)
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

            var displayName = friendlyName(key.rawName)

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
                category: categorize(key.rawName)
            ))
        }

        return readings.sorted()
    }

    // MARK: - Naming & Categorization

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
