import SwiftUI

struct AboutView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var showingLicense = false

    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    private let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String

    var body: some View {
        VStack(spacing: 10) {
            if showingLicense {
                Text("MIT License").font(.headline)
                ScrollView {
                    Text(verbatim: licenseText)
                        .font(.callout)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 205)
                Button("Back") { showingLicense = false }
                    .keyboardShortcut(.cancelAction)
            } else {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable()
                    .frame(width: 56, height: 56)
                    .accessibilityHidden(true)
                Text("Thermo").font(.title2.bold())
                if let version, let build {
                    Text("Version \(version) (\(build))").font(.caption)
                }
                Text("Mac Temperature Monitor")
                HStack(spacing: 14) {
                    Link("Website", destination: URL(string: "https://batools.org/apps/thermo")!)
                    Link("GitHub", destination: URL(string: "https://github.com/ba-tools/thermo")!)
                    Link("Privacy", destination: URL(string: "https://batools.org/apps/thermo/privacy")!)
                }
                Divider()
                HStack {
                    Text("© 2026 BA Tools")
                    Button("MIT License") { showingLicense = true }.buttonStyle(.link)
                }
                .font(.caption)
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 300)
    }

    private var licenseText: String {
        guard let url = Bundle.main.url(forResource: "LICENSE", withExtension: nil),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return "The bundled license could not be opened."
        }
        return text
    }
}
