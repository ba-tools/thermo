import Foundation
import Combine

// Hardware-free regression checks. Mutable fake state is also locked because
// SensorManager reads it on its utility queue while assertions run on main.
final class FakeSource: SensorSource {
    private let lock = NSLock()
    var isAvailable = true
    var descriptors: [SensorDescriptor]
    var values: [UInt: Double]
    var delay: TimeInterval = 0
    private var calls: [UInt] = []
    private var discoveries = 0
    var onFirstRead: (() -> Void)?

    init(_ descriptors: [SensorDescriptor], _ values: [UInt: Double]) {
        self.descriptors = descriptors; self.values = values
    }
    func discover() -> [SensorDescriptor] {
        lock.lock(); defer { lock.unlock() }
        discoveries += 1
        return descriptors
    }
    func temperature(for sensor: SensorDescriptor) -> Double? {
        lock.lock()
        let first = calls.isEmpty
        calls.append(sensor.token)
        let value = values[sensor.token]
        lock.unlock()
        if first { onFirstRead?() }
        if delay > 0 { Thread.sleep(forTimeInterval: delay) }
        return value
    }
    var callCount: Int { lock.lock(); defer { lock.unlock() }; return calls.count }
    var discoveryCount: Int { lock.lock(); defer { lock.unlock() }; return discoveries }
    var calledTokens: [UInt] { lock.lock(); defer { lock.unlock() }; return calls }
    func setValue(_ value: Double?, token: UInt) { lock.lock(); values[token] = value; lock.unlock() }
    func setDescriptors(_ value: [SensorDescriptor]) { lock.lock(); descriptors = value; lock.unlock() }
}

@main
struct SensorTests {
    static let die1 = SensorDescriptor(token: 1, rawName: "tdie1", locationID: 1)
    static let dieDuplicate = SensorDescriptor(token: 2, rawName: "tdie1", locationID: 1)
    static let battery = SensorDescriptor(token: 3, rawName: "Gas Gauge", locationID: 2)
    static let invalid = SensorDescriptor(token: 4, rawName: "tdev1", locationID: 3)

    static func expect(_ value: @autoclosure () -> Bool, _ message: String) {
        guard value() else { fatalError("FAIL: \(message)") }
    }
    static func fixture() -> FakeSource {
        FakeSource([die1, dieDuplicate, battery, invalid], [1: 40, 2: 60, 3: 30, 4: -273.15])
    }
    static func poll(_ reader: SensorReader, full: Bool = true, now: Double = 0,
                     rediscover: Bool = false, force: Bool = false) -> SensorPollResult {
        reader.poll(full: full, rediscover: rediscover, forceRetry: force,
                    cancellation: PollCancellation(), now: now)!
    }
    static func readerChecks() {
        let source = fixture(), reader = SensorReader(source: fixture())
        let full = poll(reader)
        expect(full.snapshot?.sensorCount == 2, "deduplicates by name and location; excludes invalid")
        expect(full.menuBar.maxDieTemp == 50, "preserves duplicate sensor average")
        expect(full.snapshot?.sections.map(\.id) == ["Die", "Battery"], "precomputes category sections")
        expect(full.snapshot?.overviewReadings.first?.avgTemp == 50, "overview aggregation")
        let compact = SensorReader(source: source)
        let result = poll(compact, full: false)
        expect(source.calledTokens == [1, 2], "closed dashboard reads Die services only")
        expect(result.snapshot == nil && result.menuBar.maxDieTemp == 50, "compact data is not a dashboard snapshot")
        _ = poll(compact, full: false, now: 3)
        expect(source.discoveryCount == 1, "caches discovery metadata")
        _ = poll(compact, full: false, now: 61)
        expect(source.discoveryCount == 2, "periodically checks topology")

        let failed = FakeSource([invalid], [4: .nan])
        let retries = SensorReader(source: failed)
        for time in [0.0, 3, 6] { _ = poll(retries, now: time) }
        expect(failed.callCount == 3, "three failures before backoff")
        _ = poll(retries, now: 9)
        expect(failed.callCount == 3, "does not query a backed-off service")
        failed.setValue(35, token: 4)
        expect(poll(retries, now: 37).snapshot?.sensorCount == 1, "sensor recovers at retry deadline")
        expect(poll(retries, now: 40).snapshot?.sensorCount == 1, "successful recovery resets backoff")
        failed.setValue(-273.15, token: 4)
        for time in [43.0, 46, 49] { _ = poll(retries, now: time) }
        failed.setValue(36, token: 4)
        expect(poll(retries, now: 50, rediscover: true).snapshot?.sensorCount == 1, "wake resets failure backoff")

        let token = PollCancellation()
        let cancelled = fixture()
        cancelled.onFirstRead = { token.cancel() }
        expect(SensorReader(source: cancelled).poll(full: true, cancellation: token) == nil, "cancelled scan is discarded")
        expect(cancelled.callCount == 1, "cancellation stops between HID calls")

        let topology = fixture()
        let live = SensorReader(source: topology)
        _ = poll(live)
        topology.setDescriptors([battery])
        let changed = poll(live, now: 61)
        expect(changed.menuBar.maxDieTemp == nil, "no die temperatures never displays a fake zero")
        expect(changed.snapshot?.readings.map(\.id) == ["Gas Gauge_2"], "removed services disappear")
        let unavailable = fixture(); unavailable.isAvailable = false
        expect(!poll(SensorReader(source: unavailable)).isAvailable, "permanent bridge failure is explicit")
        print("PASS sensor aggregation, compact polling, caching, retries, recovery, topology, cancellation")
    }

    static func policyChecks() {
        for value in [Double.nan, .infinity, -.infinity, 0, -1] {
            expect(PollingPolicy.validatedInterval(value) == 3, "invalid interval falls back safely")
        }
        expect(PollingPolicy.validatedInterval(0.001) == 1, "prevents arbitrarily fast polling")
        expect(PollingPolicy.validatedInterval(1000) == 10, "bounds stored interval")
        var policy = PollingPolicy(userInterval: 3, energySaver: false, dashboardVisible: false, onBattery: true)
        expect(policy.interval == 3, "fixed mode honors user cadence")
        policy.energySaver = true
        expect(policy.interval == 10, "energy saver slows background/battery polling")
        policy.dashboardVisible = true; policy.onBattery = false
        expect(policy.interval == 3, "energy saver retains foreground AC cadence")
        policy.lowPowerMode = true
        expect(policy.interval == 10, "Low Power Mode")
        policy.lowPowerMode = false; policy.thermalPressure = true
        expect(policy.interval == 10, "thermal pressure")
        var retry = SensorRetryState()
        for _ in 0..<100 { retry.recordFailure(at: 1) }
        expect(retry.nextAttempt == 301, "failure backoff is bounded")
        expect(StatusPresentation(reading: MenuBarReading(maxDieTemp: 49.1), unit: "C") ==
               StatusPresentation(reading: MenuBarReading(maxDieTemp: 49.4), unit: "C"), "unchanged rounded values deduplicate")
        expect(StatusPresentation(reading: MenuBarReading(maxDieTemp: 49.6), unit: "C") !=
               StatusPresentation(reading: MenuBarReading(maxDieTemp: 50.1), unit: "C"), "icon band changes remain visible")
        expect(StatusPresentation(reading: MenuBarReading(maxDieTemp: 50), unit: "F").title == " 122°", "Fahrenheit conversion")
        expect(StatusPresentation(reading: .empty, unit: "F").title == " --", "missing die temperature stays unavailable")
        let sample = MenuBarReading(maxDieTemp: 50.1)
        expect(StatusPresentation(reading: sample, unit: "C").tooltip == "50°C is the hottest available CPU or GPU die temperature.", "Celsius tooltip")
        expect(StatusPresentation(reading: sample, unit: "F").tooltip == "122°F is the hottest available CPU or GPU die temperature.", "Fahrenheit tooltip")
        expect(StatusPresentation(reading: .empty, unit: "C").tooltip == "No CPU or GPU die temperature is available.", "missing reading tooltip")
        print("PASS interval validation, energy policy, and status presentation")
    }

    @MainActor
    static func settle(_ manager: SensorManager) async throws {
        let deadline = Date().addingTimeInterval(5)
        while manager.isReading {
            expect(Date() < deadline, "read queue finishes within five seconds")
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    @MainActor
    static func managerChecks() async throws {
        let suite = "org.batools.thermo.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.set(10.0, forKey: "pollingInterval")
        defer { defaults.removePersistentDomain(forName: suite) }
        let source = fixture(); source.delay = 0.02
        let manager = SensorManager(reader: SensorReader(source: source), defaults: defaults, startImmediately: false)
        manager.setDashboardVisible(true)
        for _ in 0..<100 { manager.refresh() }
        try await settle(manager)
        expect(source.callCount <= 8, "100 refresh requests coalesce into at most two full scans")
        expect(manager.snapshot.sensorCount == 2, "full results reach dashboard")
        expect(!manager.isReading, "queue drains")
        let snapshotTime = manager.lastUpdate
        manager.setDashboardVisible(false)
        manager.refresh()
        try await settle(manager)
        expect(manager.lastUpdate == snapshotTime, "hidden dashboard does not receive compact publications")

        manager.setDashboardVisible(true)
        manager.suspend(.display)
        manager.suspend(.system)
        try await settle(manager)
        let count = source.callCount
        manager.resume(.system)
        manager.refresh()
        try await settle(manager)
        expect(source.callCount == count && manager.scheduledInterval == nil, "system wake alone cannot clear display sleep")
        expect(manager.lastUpdate == snapshotTime, "discard completion from before suspension")
        manager.resume(.display)
        try await settle(manager)
        expect(source.callCount > count && manager.lastUpdate > snapshotTime, "final wake triggers fresh full data")
        manager.stop()
        expect(manager.scheduledInterval == nil, "stop invalidates timer")

        let asleepSource = fixture()
        let asleep = SensorManager(reader: SensorReader(source: asleepSource), defaults: defaults, startImmediately: false)
        asleep.suspend(.display)
        asleep.start()
        expect(asleep.scheduledInterval == nil && asleepSource.callCount == 0, "launch while asleep performs no scans")
        asleep.resume(.display)
        try await settle(asleep)
        expect(asleep.menuBarUpdates.value.maxDieTemp == 50, "first display wake produces live data")
        asleep.stop()

        let missing = fixture(); missing.isAvailable = false
        let unavailable = SensorManager(reader: SensorReader(source: missing), defaults: defaults)
        try await settle(unavailable)
        expect(!unavailable.isAvailable && unavailable.scheduledInterval == nil, "no periodic work after permanent bridge failure")
        unavailable.stop()
        let empty = SensorManager(reader: SensorReader(source: FakeSource([die1], [:])), defaults: defaults, startImmediately: false)
        for _ in 0..<3 {
            empty.refresh()
            try await settle(empty)
        }
        expect(empty.scheduledInterval == 30, "repeated empty results slow polling")
        empty.stop()
        print("PASS refresh coalescing, hidden publications, mixed sleep/wake, stale completions, unavailable/empty backoff")
    }

    @MainActor static func main() async throws {
        setbuf(stdout, nil)
        readerChecks()
        policyChecks()
        try await managerChecks()
        print("All sensor regression checks passed.")
    }
}
