import SwiftUI
import ServiceManagement

// MARK: - Temperature Formatting

func formatTemp(_ celsius: Double, unit: String) -> String {
    let v = unit == "F" ? celsius * 9/5 + 32 : celsius
    return "\(Int(round(v)))°"
}

func formatTempDecimal(_ celsius: Double, unit: String) -> String {
    let v = unit == "F" ? celsius * 9/5 + 32 : celsius
    return String(format: "%.1f°", v)
}

// MARK: - Dashboard Tab

enum DashboardTab: String, CaseIterable {
    case overview = "Overview"
    case advanced = "Advanced"
}

// MARK: - Dashboard View

struct DashboardView: View {
    @ObservedObject var sensorManager: SensorManager
    @State private var selectedTab: DashboardTab = .overview
    @State private var showingAbout = false
    @State private var livenessPulse = false

    @AppStorage("tempUnit") private var tempUnit: String = "C"
    @AppStorage("pollingInterval") private var pollingInterval: Double = 3.0
    @AppStorage("launchAtLogin") private var launchAtLogin: Bool = false
    @AppStorage("crashReportingEnabled") private var crashReportingEnabled: Bool = false

    private let categoryOrder = ["Die", "Device", "Storage", "Battery", "Calibration", "Other"]
    private let categoryLabels: [String: String] = [
        "Die": "CPU / GPU CORES",
        "Device": "DEVICE",
        "Storage": "STORAGE",
        "Battery": "BATTERY",
        "Calibration": "CALIBRATION",
        "Other": "OTHER",
    ]

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 6)

            if sensorManager.sensorCount == 0 {
                emptyState
            } else {
                HStack(spacing: 2) {
                    ForEach(DashboardTab.allCases, id: \.self) { tab in
                        Button {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                selectedTab = tab
                            }
                        } label: {
                            Text(tab.rawValue)
                                .font(.system(size: 11, weight: .medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(selectedTab == tab
                                              ? Color.white.opacity(0.08)
                                              : Color.clear)
                                )
                                .foregroundStyle(selectedTab == tab
                                                 ? .secondary
                                                 : Color.white.opacity(0.3))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.white.opacity(0.04))
                )
                .padding(.horizontal, 16)
                .padding(.bottom, 10)

                switch selectedTab {
                case .overview: overviewContent
                case .advanced: advancedContent
                }
            }

            Spacer(minLength: 0)

            Color(.separatorColor)
                .frame(height: 0.5)

            footer
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
        }
        .background(.clear)
        .sheet(isPresented: $showingAbout) {
            AboutView()
        }
        .onChange(of: pollingInterval) { newValue in
            sensorManager.setUserInterval(newValue)
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "thermometer.medium")
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.secondary)
            Text("Thermo")
                .font(.system(.subheadline, weight: .semibold))
            Spacer()
            Button(action: { sensorManager.refresh() }) {
                Image(systemName: "arrow.clockwise")
                    .symbolRenderingMode(.hierarchical)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .background(.regularMaterial, in: Circle())
            }
            .buttonStyle(.plain)
            .help("Refresh readings")
        }
    }

    // MARK: - Overview

    private var overviewContent: some View {
        ScrollView {
            VStack(spacing: 10) {
                summaryBar
                ForEach(sensorManager.overviewReadings) { reading in
                    OverviewRow(reading: reading)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 14)
        }
    }

    private var summaryBar: some View {
        HStack(spacing: 8) {
            SummaryCard(label: "MAX", value: sensorManager.maxDieTemp,
                        color: tempColor(sensorManager.maxDieTemp))
            SummaryCard(label: "AVG", value: sensorManager.avgDieTemp,
                        color: .secondary)
            SummaryCard(label: "MIN", value: sensorManager.minDieTemp,
                        color: .green)
        }
    }

    // MARK: - Advanced

    private var advancedContent: some View {
        ScrollView {
            VStack(spacing: 14) {
                ForEach(categoryOrder, id: \.self) { category in
                    let items = sensorManager.readings.filter { $0.category == category }
                    if !items.isEmpty {
                        CategorySection(
                            title: categoryLabels[category] ?? category,
                            readings: items
                        )
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 14)
        }
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: sensorManager.isAvailable
                  ? "thermometer.slash" : "exclamationmark.triangle")
                .symbolRenderingMode(.hierarchical)
                .font(.system(size: 32))
                .foregroundStyle(.tertiary)
            Text(sensorManager.isAvailable ? "No sensors found" : "Sensor access unavailable")
                .font(.subheadline)
                .foregroundStyle(.tertiary)
            Text(sensorManager.isAvailable
                 ? "This Mac didn't report any temperature sensors."
                 : "Thermo couldn't read the system sensors on this version of macOS.")
                .font(.caption2)
                .foregroundStyle(.quaternary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            Spacer()
        }
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 4) {
            Text("\(sensorManager.sensorCount) sensors")
            Text("·").foregroundStyle(.quaternary)
            Text(timeAgo(sensorManager.lastUpdate))

            // Liveness indicator
            Circle()
                .fill(tempColor(sensorManager.maxDieTemp))
                .frame(width: 5, height: 5)
                .opacity(livenessPulse ? 1.0 : 0.3)
                .animation(
                    .easeInOut(duration: 1.2).repeatForever(autoreverses: true),
                    value: livenessPulse
                )
                .onAppear { livenessPulse = true }

            Spacer()

            // Gear menu
            Menu {
                Picker("Temperature", selection: $tempUnit) {
                    Text("Celsius (°C)").tag("C")
                    Text("Fahrenheit (°F)").tag("F")
                }

                Picker("Refresh Rate", selection: $pollingInterval) {
                    Text("1 second").tag(1.0)
                    Text("3 seconds").tag(3.0)
                    Text("5 seconds").tag(5.0)
                    Text("10 seconds").tag(10.0)
                }

                Toggle("Launch at Login", isOn: launchAtLoginBinding)

                if Observability.isConfigured {
                    Toggle("Send Crash Reports", isOn: crashReportingBinding)
                }

                Divider()

                Button("Check for Updates…") { UpdaterController.shared.checkForUpdates() }
                Button("About Thermo") { showingAbout = true }

                Divider()

                Button("Quit") { NSApplication.shared.terminate(nil) }
            } label: {
                Image(systemName: "gearshape")
                    .symbolRenderingMode(.hierarchical)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .font(.system(size: 10))
        .foregroundStyle(.tertiary)
    }

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { launchAtLogin },
            set: { newValue in
                launchAtLogin = newValue
                if newValue {
                    try? SMAppService.mainApp.register()
                } else {
                    try? SMAppService.mainApp.unregister()
                }
            }
        )
    }

    private var crashReportingBinding: Binding<Bool> {
        Binding(
            get: { crashReportingEnabled },
            set: { Observability.setEnabled($0) }
        )
    }
}

// MARK: - Summary Card

struct SummaryCard: View {
    let label: String
    let value: Double
    let color: Color
    @AppStorage("tempUnit") private var tempUnit: String = "C"

    var body: some View {
        VStack(spacing: 2) {
            Text(label)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.tertiary)
            Text(formatTemp(value, unit: tempUnit))
                .font(.system(size: 18, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(color)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

// MARK: - Overview Row

struct OverviewRow: View {
    let reading: OverviewReading
    @AppStorage("tempUnit") private var tempUnit: String = "C"

    private var statusText: String {
        if reading.maxTemp >= 95 { return "Hot" }
        if reading.maxTemp >= 80 { return "Warm" }
        if reading.maxTemp >= 60 { return "Normal" }
        return "Cool"
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: reading.icon)
                .symbolRenderingMode(.hierarchical)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(tempColor(reading.maxTemp))
                .frame(width: 32, height: 32)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(tempColor(reading.maxTemp).opacity(0.12))
                )

            VStack(alignment: .leading, spacing: 2) {
                Text(reading.name)
                    .font(.system(.callout, weight: .medium))
                HStack(spacing: 3) {
                    if reading.sensorCount > 1 {
                        Text("avg \(formatTemp(reading.avgTemp, unit: tempUnit))")
                        Text("·")
                    }
                    Text(statusText)
                        .foregroundStyle(tempColor(reading.maxTemp))
                    Text("·")
                    Text("\(reading.sensorCount) sensor\(reading.sensorCount == 1 ? "" : "s")")
                }
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .fixedSize()
            }

            Spacer(minLength: 0)

            Text(formatTemp(reading.maxTemp, unit: tempUnit))
                .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(tempColor(reading.maxTemp))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

// MARK: - Category Section

struct CategorySection: View {
    let title: String
    let readings: [SensorReading]

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .textCase(.uppercase)
                .foregroundStyle(.tertiary)
                .padding(.leading, 4)

            VStack(spacing: 0) {
                ForEach(Array(readings.enumerated()), id: \.element.id) { idx, reading in
                    SensorRow(reading: reading)
                    if idx < readings.count - 1 {
                        Color(.separatorColor).opacity(0.5)
                            .frame(height: 0.5)
                            .padding(.leading, 10)
                    }
                }
            }
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }
}

// MARK: - Sensor Row

struct SensorRow: View {
    let reading: SensorReading
    @AppStorage("tempUnit") private var tempUnit: String = "C"

    var body: some View {
        HStack(spacing: 8) {
            Text(reading.name)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 120, alignment: .leading)
                .lineLimit(1)

            TemperatureBar(temperature: reading.temperature)

            Text(formatTempDecimal(reading.temperature, unit: tempUnit))
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(tempColor(reading.temperature))
                .frame(width: 52, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
    }
}

// MARK: - Temperature Bar

struct TemperatureBar: View {
    let temperature: Double
    private let maxTemp: Double = 110

    var body: some View {
        GeometryReader { geo in
            let fraction = min(temperature / maxTemp, 1.0)
            let barColor = tempColor(temperature)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color(.separatorColor).opacity(0.2))
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [barColor.opacity(0.8), barColor.opacity(0.3)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(3, geo.size.width * fraction))
            }
        }
        .frame(height: 5)
    }
}

// MARK: - Helpers

func tempColor(_ t: Double) -> Color {
    if t >= 95 { return .red }
    if t >= 85 { return .orange }
    if t >= 75 { return .yellow }
    if t >= 60 { return .green }
    return .teal
}

func timeAgo(_ date: Date) -> String {
    let seconds = max(0, Int(-date.timeIntervalSinceNow))
    if seconds < 5 { return "just now" }
    if seconds < 60 { return "\(seconds)s ago" }
    let minutes = seconds / 60
    if minutes < 60 { return "\(minutes)m ago" }
    return "\(minutes / 60)h ago"
}
