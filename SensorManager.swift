import Foundation
import Combine

struct PollingPolicy: Equatable {
    static func validatedInterval(_ value: TimeInterval) -> TimeInterval {
        guard value.isFinite, value > 0 else { return 3 }
        return min(10, max(1, value))
    }

    var userInterval: TimeInterval = 3
    var energySaver = false
    var dashboardVisible = false
    var onBattery = false
    var lowPowerMode = false
    var thermalPressure = false

    var interval: TimeInterval {
        let base = Self.validatedInterval(userInterval)
        return energySaver && (!dashboardVisible || onBattery || lowPowerMode || thermalPressure)
            ? max(10, base) : base
    }
}

@MainActor
final class SensorManager: ObservableObject {
    // Only full, visible-dashboard polls publish SwiftUI state. Menu-bar samples
    // have their own publisher, so a retained hidden dashboard does no work.
    @Published private(set) var snapshot: SensorSnapshot = .empty
    @Published private(set) var isAvailable = true
    let menuBarUpdates = CurrentValueSubject<MenuBarReading, Never>(.empty)

    var sensorCount: Int { snapshot.sensorCount }
    var maxDieTemp: Double { snapshot.maxDieTemp }
    var avgDieTemp: Double { snapshot.avgDieTemp }
    var minDieTemp: Double { snapshot.minDieTemp }
    var overviewReadings: [OverviewReading] { snapshot.overviewReadings }
    var lastUpdate: Date { snapshot.lastUpdate }

    enum SuspensionReason: Hashable { case display, system, session }
    private(set) var suspensionReasons: Set<SuspensionReason> = []
    private(set) var policy: PollingPolicy
    private(set) var isReading = false
    private(set) var scheduledInterval: TimeInterval?
    private var emptyPolls = 0
    private var timer: Timer?
    private let readQueue = DispatchQueue(label: "org.batools.thermo.sensors", qos: .utility)
    private let reader: SensorReader
    private var generation: UInt = 0
    private var cancellation: PollCancellation?
    private var pending: Request?
    private var stopped = false

    private struct Request {
        var rediscover = false
        var forceRetry = false
        mutating func merge(_ other: Request) {
            rediscover = rediscover || other.rediscover
            forceRetry = forceRetry || other.forceRetry
        }
    }

    init(reader: SensorReader = SensorReader(), defaults: UserDefaults = .standard,
         startImmediately: Bool = true) {
        self.reader = reader
        let stored = defaults.object(forKey: "pollingInterval") as? Double ?? 3
        policy = PollingPolicy(userInterval: PollingPolicy.validatedInterval(stored),
                               energySaver: defaults.bool(forKey: "energySaver"))
        if startImmediately { start() }
    }

    deinit { timer?.invalidate(); cancellation?.cancel() }

    func start() {
        stopped = false
        request(Request())
        applyPolling()
    }

    func stop() {
        stopped = true
        invalidateCurrentRead()
        applyPolling()
    }

    func updateSettings(interval: TimeInterval, energySaver: Bool) {
        let interval = PollingPolicy.validatedInterval(interval)
        guard policy.userInterval != interval || policy.energySaver != energySaver else { return }
        policy.userInterval = interval
        policy.energySaver = energySaver
        invalidateCurrentRead()
        request(Request())
        applyPolling()
    }

    func updatePowerState(onBattery: Bool, lowPowerMode: Bool, thermalPressure: Bool) {
        policy.onBattery = onBattery
        policy.lowPowerMode = lowPowerMode
        policy.thermalPressure = thermalPressure
        applyPolling()
    }

    func setDashboardVisible(_ visible: Bool) {
        guard policy.dashboardVisible != visible else { return }
        policy.dashboardVisible = visible
        emptyPolls = 0
        invalidateCurrentRead()
        // A fresh full sample on open; never publish a compact one as dashboard data.
        if visible { request(Request(forceRetry: true)) }
        applyPolling()
    }

    func suspend(_ reason: SuspensionReason) {
        guard suspensionReasons.insert(reason).inserted else { return }
        invalidateCurrentRead()
        applyPolling()
    }

    func resume(_ reason: SuspensionReason) {
        guard suspensionReasons.remove(reason) != nil else { return }
        guard suspensionReasons.isEmpty else { return }
        emptyPolls = 0
        request(Request(rediscover: true, forceRetry: true))
        applyPolling()
    }

    func refresh() { request(Request(rediscover: true, forceRetry: true)) }

    private func invalidateCurrentRead() {
        generation &+= 1
        cancellation?.cancel()
        pending = nil
    }

    private func applyPolling() {
        let interval: TimeInterval? = stopped || !suspensionReasons.isEmpty || !isAvailable
            ? nil : max(policy.interval, emptyPolls >= 3 ? 30 : 0)
        guard interval != scheduledInterval else { return }
        timer?.invalidate()
        timer = nil
        scheduledInterval = interval
        guard let interval else { return }
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.request(Request()) }
        }
        timer.tolerance = interval * 0.25
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        thermoLog.debug("Polling every \(interval)s; full dashboard: \(self.policy.dashboardVisible)")
    }

    private func request(_ request: Request) {
        guard !stopped, suspensionReasons.isEmpty, isAvailable else { return }
        if isReading {
            if pending == nil { pending = request } else { pending?.merge(request) }
            return
        }
        isReading = true
        let token = PollCancellation()
        cancellation = token
        let generation = self.generation
        let full = policy.dashboardVisible
        let reader = self.reader
        readQueue.async { [weak self] in
            let result = autoreleasepool {
                reader.poll(full: full, rediscover: request.rediscover,
                            forceRetry: request.forceRetry, cancellation: token)
            }
            DispatchQueue.main.async {
                self?.complete(result, generation: generation)
            }
        }
    }

    private func complete(_ result: SensorPollResult?, generation: UInt) {
        isReading = false
        cancellation = nil
        if generation == self.generation, suspensionReasons.isEmpty, !stopped, let result {
            if isAvailable != result.isAvailable { isAvailable = result.isAvailable }
            if result.menuBar != menuBarUpdates.value { menuBarUpdates.send(result.menuBar) }
            if policy.dashboardVisible, let snapshot = result.snapshot { self.snapshot = snapshot }
            emptyPolls = result.hasReadings ? 0 : min(emptyPolls + 1, 3)
            applyPolling()
        }
        if let next = pending {
            pending = nil
            request(next)
        }
    }
}
