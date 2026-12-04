// Run with: swift tests/verify-update.swift <directory containing the app, DMG and appcast>
import CryptoKit
import Foundation

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("Update verification failed: \(message)\n".utf8))
    exit(1)
}

func require(_ condition: Bool, _ message: String) {
    if !condition { fail(message) }
}

require(CommandLine.arguments.count == 2, "expected the release build directory")
let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let app = Bundle(url: directory.appendingPathComponent("Thermo.app"))
guard let info = app?.infoDictionary,
      let version = info["CFBundleShortVersionString"] as? String,
      let build = info["CFBundleVersion"] as? String,
      let minimum = info["LSMinimumSystemVersion"] as? String,
      let key = info["SUPublicEDKey"] as? String, let keyBytes = Data(base64Encoded: key),
      let feed = info["SUFeedURL"] as? String, let url = URL(string: feed) else {
    fail("incomplete bundle metadata")
}
require(url.scheme == "https" && url.lastPathComponent == "appcast.xml", "expected an HTTPS appcast URL")
require(info["SUEnableAutomaticChecks"] as? Bool == true, "automatic checks disabled")
let xml = try XMLDocument(contentsOf: directory.appendingPathComponent("appcast.xml"))
let namespace = "http://www.andymatuschak.org/xml-namespaces/sparkle"
let items = try xml.nodes(forXPath: "/rss/channel/item").compactMap { $0 as? XMLElement }
let item = items.first { $0.elements(forLocalName: "version", uri: namespace).first?.stringValue == build }
guard let item, let enclosure = item.elements(forName: "enclosure").first,
      let signature = enclosure.attribute(forLocalName: "edSignature", uri: namespace)?.stringValue,
      let signatureBytes = Data(base64Encoded: signature) else {
    fail("no signed enclosure for build \(build)")
}
require(item.elements(forLocalName: "shortVersionString", uri: namespace).first?.stringValue == version, "marketing version mismatch")
require(item.elements(forLocalName: "minimumSystemVersion", uri: namespace).first?.stringValue == minimum, "macOS requirement mismatch")
let filename = "Thermo-\(version).dmg"
let download = url.deletingLastPathComponent().appendingPathComponent(filename)
require(enclosure.attribute(forName: "url")?.stringValue == download.absoluteString, "DMG URL mismatch")
let dmg = try Data(contentsOf: directory.appendingPathComponent(filename), options: .mappedIfSafe)
require(enclosure.attribute(forName: "length")?.stringValue == String(dmg.count), "DMG size mismatch")
let publicKey = try Curve25519.Signing.PublicKey(rawRepresentation: keyBytes)
require(publicKey.isValidSignature(signatureBytes, for: dmg), "DMG signature does not match the app's public key")
print("Verified Sparkle update for Thermo \(version) (\(build))")
