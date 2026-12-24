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

struct OverviewReading: Identifiable, Equatable {
    let id: String
    let name: String
    let icon: String
    let maxTemp: Double
    let avgTemp: Double
    let sensorCount: Int
}

// MARK: - Published Models

struct SensorSection: Identifiable, Equatable {
    let id: String
    let title: String
    let readings: [SensorReading]
}

struct SensorSnapshot {
    var readings: [SensorReading] = []
    var overviewReadings: [OverviewReading] = []
    var sections: [SensorSection] = []
    var sensorCount: Int { readings.count }
    var maxDieTemp: Double = 0
    var avgDieTemp: Double = 0
    var minDieTemp: Double = 0
    var hasDieReadings = false
    var lastUpdate: Date = .distantPast
    static let empty = SensorSnapshot()
}

struct MenuBarReading: Equatable {
    var maxDieTemp: Double?
    static let empty = MenuBarReading()
}

struct SensorPollResult {
    let menuBar: MenuBarReading
    let snapshot: SensorSnapshot?
    let isAvailable: Bool
    let hasReadings: Bool
}

// Cancellation is checked between blocking HID calls. Scheduling stays on main;
// the reader and all of its mutable caches belong exclusively to readQueue.
final class PollCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
}

struct SensorDescriptor: Equatable {
    let token: UInt
    let rawName: String
    let locationID: Int
}

protocol SensorSource: AnyObject {
    var isAvailable: Bool { get }
    func discover() -> [SensorDescriptor]
    func temperature(for sensor: SensorDescriptor) -> Double?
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

// The retained CFArray owns every service pointer used until the next discovery.
// Discovery and event retrieval are only called on the reader's serial queue.
final class HIDSensorSource: SensorSource {
    private var services: CFArray?
    var isAvailable: Bool { IOKitBridge.shared != nil }

    func discover() -> [SensorDescriptor] {
        guard let bridge = IOKitBridge.shared else { return [] }
        services = bridge.copyServices(bridge.client)?.takeRetainedValue()
        guard let services else { return [] }
        return (0..<CFArrayGetCount(services)).compactMap { index in
            guard let pointer = CFArrayGetValueAtIndex(services, index) else { return nil }
            let service = UnsafeMutableRawPointer(mutating: pointer)
            let name = bridge.copyProperty(service, "Product" as CFString)?.takeRetainedValue() as? String ?? "Sensor \(index)"
            let location = bridge.copyProperty(service, "LocationID" as CFString)?.takeRetainedValue() as? Int ?? 0
            return SensorDescriptor(token: UInt(bitPattern: pointer), rawName: name, locationID: location)
        }
    }

    func temperature(for sensor: SensorDescriptor) -> Double? {
        guard let bridge = IOKitBridge.shared,
              let pointer = UnsafeMutableRawPointer(bitPattern: sensor.token),
              let event = bridge.copyEvent(pointer, 15, 0, 0) else { return nil }
        defer { Unmanaged<AnyObject>.fromOpaque(event).release() }
        return bridge.getFloat(event, UInt32(15) << 16)
    }
}

struct SensorRetryState {
    private(set) var failures = 0
    private(set) var nextAttempt: TimeInterval = 0

    mutating func recordFailure(at now: TimeInterval) {
        failures = min(failures + 1, 7)
        // Three consecutive failures before backing off, then 30s to 5 minutes.
        nextAttempt = failures < 3 ? now : now + min(300, 30 * pow(2, Double(failures - 3)))
    }
    mutating func recordSuccess() { self = SensorRetryState() }
}

// The lock also protects against accidental calls from multiple queues. The app
// normally uses one utility queue; no sensor I/O runs on the main actor.
final class SensorReader: @unchecked Sendable {
    private let lock = NSLock()
    private struct GroupKey: Hashable {
        let name: String
        let location: Int
    }
    private struct Group {
        let prototype: SensorReading
        let members: [SensorDescriptor]
    }
    private struct Aggregate {
        var sum = 0.0
        var count = 0
        var min = Double.infinity
        var max = -Double.infinity
        mutating func add(_ value: Double) {
            sum += value; count += 1
            min = Swift.min(min, value); max = Swift.max(max, value)
        }
        var average: Double { count == 0 ? 0 : sum / Double(count) }
    }

    private let source: SensorSource
    private var descriptors: [SensorDescriptor] = []
    private var groups: [Group] = []
    private var retries: [UInt: SensorRetryState] = [:]
    private var nextDiscovery: TimeInterval = 0

    init(source: SensorSource = HIDSensorSource()) { self.source = source }

    func poll(full: Bool, rediscover: Bool = false, forceRetry: Bool = false,
              cancellation: PollCancellation, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> SensorPollResult? {
        lock.lock()
        defer { lock.unlock() }
        guard !cancellation.isCancelled else { return nil }
        guard source.isAvailable else {
            return SensorPollResult(menuBar: .empty, snapshot: full ? .empty : nil, isAvailable: false, hasReadings: false)
        }
        if rediscover || now >= nextDiscovery {
            discover(resetFailures: rediscover)
            nextDiscovery = now + (descriptors.isEmpty ? 30 : 60)
        }
        var readings: [SensorReading] = []
        if full { readings.reserveCapacity(groups.count) }
        var die = Aggregate()
        var validCount = 0
        for group in groups where full || group.prototype.category == "Die" {
            var aggregate = Aggregate()
            for sensor in group.members {
                guard !cancellation.isCancelled else { return nil }
                var retry = retries[sensor.token] ?? SensorRetryState()
                guard forceRetry || now >= retry.nextAttempt else { continue }
                if let value = source.temperature(for: sensor), value.isFinite, value > -40, value < 200 {
                    aggregate.add(value)
                    retry.recordSuccess()
                } else {
                    retry.recordFailure(at: now)
                }
                retries[sensor.token] = retry
            }
            guard aggregate.count > 0 else { continue }
            validCount += 1
            let temperature = aggregate.average
            if group.prototype.category == "Die" { die.add(temperature) }
            if full {
                let p = group.prototype
                readings.append(SensorReading(id: p.id, rawName: p.rawName, name: p.name,
                                              temperature: temperature, category: p.category))
            }
        }
        guard !cancellation.isCancelled else { return nil }
        let snapshot = full ? Self.buildSnapshot(readings: readings, die: die) : nil
        return SensorPollResult(menuBar: MenuBarReading(maxDieTemp: die.count > 0 ? die.max : nil),
                                snapshot: snapshot, isAvailable: true, hasReadings: validCount > 0)
    }

    private func discover(resetFailures: Bool) {
        let discovered = source.discover()
        if resetFailures { retries.removeAll(keepingCapacity: true) }
        guard discovered != descriptors else { return }
        let previous = Dictionary(uniqueKeysWithValues: descriptors.map { ($0.token, $0) })
        retries = Dictionary(uniqueKeysWithValues: discovered.compactMap { sensor in
            guard previous[sensor.token] == sensor, let retry = retries[sensor.token] else { return nil }
            return (sensor.token, retry)
        })
        descriptors = discovered
        var members: [GroupKey: [SensorDescriptor]] = [:]
        var order: [GroupKey] = []
        for sensor in descriptors {
            let key = GroupKey(name: sensor.rawName, location: sensor.locationID)
            if members[key] == nil { order.append(key) }
            members[key, default: []].append(sensor)
        }
        let nameCounts = Dictionary(grouping: order, by: \.name).mapValues(\.count)
        var occurrences: [String: Int] = [:]
        groups = order.map { key in
            occurrences[key.name, default: 0] += 1
            let base = Self.friendlyName(key.name)
            let name = nameCounts[key.name, default: 0] > 1 ? "\(base) \(occurrences[key.name]!)" : base
            return Group(prototype: SensorReading(id: "\(key.name)_\(key.location)", rawName: key.name,
                                                  name: name, temperature: 0, category: Self.categorize(key.name)),
                         members: members[key]!)
        }.sorted { $0.prototype < $1.prototype }
    }

    private static func buildSnapshot(readings: [SensorReading], die: Aggregate) -> SensorSnapshot {
        let byCategory = Dictionary(grouping: readings, by: \.category)
        let categories = [
            ("Die", "CPU / GPU CORES", "CPU / GPU", "cpu"),
            ("Device", "DEVICE", "Device", "laptopcomputer"),
            ("Storage", "STORAGE", "Storage", "internaldrive"),
            ("Battery", "BATTERY", "Battery", "battery.100percent"),
            ("Calibration", "CALIBRATION", "", ""),
            ("Other", "OTHER", "", ""),
        ]
        var sections: [SensorSection] = []
        var overview: [OverviewReading] = []
        for (category, title, name, icon) in categories {
            guard let items = byCategory[category] else { continue }
            sections.append(SensorSection(id: category, title: title, readings: items))
            if !name.isEmpty {
                var stats = Aggregate()
                for item in items { stats.add(item.temperature) }
                overview.append(OverviewReading(id: category, name: name, icon: icon,
                                                maxTemp: stats.max, avgTemp: stats.average, sensorCount: stats.count))
            }
        }
        return SensorSnapshot(readings: readings, overviewReadings: overview, sections: sections,
                              maxDieTemp: die.count > 0 ? die.max : 0, avgDieTemp: die.average,
                              minDieTemp: die.count > 0 ? die.min : 0, hasDieReadings: die.count > 0,
                              lastUpdate: readings.isEmpty ? .distantPast : Date())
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

// A presentation value, independent of the sensor's sub-degree precision.
struct StatusPresentation: Equatable {
    let tooltip: String
    let title: String
    let icon: String

    init(reading: MenuBarReading, unit: String) {
        let temp = reading.maxDieTemp
        if let temp {
            let display = unit == "F" ? temp * 9 / 5 + 32 : temp
            let value = "\(Int(display.rounded()))°"
            title = " \(value)"
            tooltip = "\(value)\(unit == "F" ? "F" : "C") is the hottest available CPU or GPU die temperature."
        } else {
            title = " --"
            tooltip = "No CPU or GPU die temperature is available."
        }
        switch temp ?? 0 {
        case 90...: icon = "thermometer.sun.fill"
        case 70...: icon = "thermometer.high"
        case 50...: icon = "thermometer.medium"
        default: icon = "thermometer.low"
        }
    }
}
