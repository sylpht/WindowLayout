import CryptoKit
import Foundation

struct CheckFailed: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

func runChecks() throws {
    let fm = FileManager.default
    let directory = fm.temporaryDirectory.appendingPathComponent("WindowLayoutFeedTests-\(UUID())", isDirectory: true)
    try fm.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? fm.removeItem(at: directory) }

    let key = Curve25519.Signing.PrivateKey()
    let bundleID = "com.windowlayout.update-feed-tests"
    func fixture(_ name: String, overrides: [String: String] = [:]) throws -> Bundle {
        let url = directory.appendingPathComponent("\(name).app", isDirectory: true)
        let contents = url.appendingPathComponent("Contents", isDirectory: true)
        try fm.createDirectory(at: contents, withIntermediateDirectories: true)
        let defaultValues = [
            "CFBundleIdentifier": bundleID,
            "CFBundlePackageType": "APPL",
            "CFBundleVersion": "501",
            "CFBundleShortVersionString": "1.1.3",
            "WLUpdatePublicKey": key.publicKey.rawRepresentation.base64EncodedString()
        ]
        let plist = defaultValues.merging(overrides) { _, new in new }
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        guard let bundle = Bundle(url: url) else { throw CheckFailed("could not create bundle fixture") }
        return bundle
    }

    let bundle = try fixture("stable")
    let config = try UpdateConfiguration(bundle: bundle)
    let archive = Data("fixture archive bytes".utf8)
    let hash = SHA256.hash(data: archive).map { String(format: "%02x", $0) }.joined()
    let release = "https://github.com/sylpht/WindowLayout/releases/download/v1.1.4/WindowLayout.dmg"
    func manifest(build: Int = 502, version: String = "1.1.4", application: String? = nil,
                  channel: String = "stable", minimum: String = "13.0", url: String? = nil,
                  size: Int? = nil, digest: String? = nil, expiry: String = "2099-01-01T00:00:00Z") -> UpdateManifest {
        UpdateManifest(schema: 1, bundleID: application ?? bundleID, channel: channel, build: build,
                       version: version, minimumSystemVersion: minimum, archiveURL: url ?? release,
                       archiveBytes: size ?? archive.count, sha256: digest ?? hash, expires: expiry)
    }
    func envelope(_ value: UpdateManifest, signer: Curve25519.Signing.PrivateKey? = nil, tamper: Bool = false) throws -> Data {
        let payload = try JSONEncoder().encode(value)
        let signature = try (signer ?? key).signature(for: payload)
        let bytes = tamper ? payload + Data([0x20]) : payload
        return try JSONEncoder().encode(["payload": bytes.base64EncodedString(),
                                         "signature": signature.base64EncodedString()])
    }

    func expect(_ error: UpdateFeedError, _ name: String, _ test: () throws -> Void) throws {
        do { try test() } catch let actual as UpdateFeedError where actual == error {
            print("PASS \(name)")
            return
        }
        throw CheckFailed("expected \(error) for \(name)")
    }

    let valid = try UpdateFeed.verify(envelope: envelope(manifest()), configuration: config, bundle: bundle)
    guard let valid, valid.build == 502 else { throw CheckFailed("signed newer update was rejected") }
    try UpdateFeed.verifyArchive(archive, manifest: valid)
    print("PASS authentic current-channel update and archive")

    let sameURL = release.replacingOccurrences(of: "/v1.1.4/", with: "/v1.1.3/")
    let same = try UpdateFeed.verify(envelope: envelope(manifest(build: 501, version: "1.1.3", url: sameURL)),
                                     configuration: config, bundle: bundle)
    guard same == nil else { throw CheckFailed("same build must report up-to-date") }
    print("PASS same build treated as up to date")
    let sameVersion = try UpdateFeed.verify(envelope: envelope(manifest(version: "1.1.3", url: sameURL)),
                                            configuration: config, bundle: bundle)
    guard sameVersion?.build == 502 else { throw CheckFailed("newer build of same version rejected") }
    print("PASS higher build with the same version can update")
    let numericallyNewer = try UpdateFeed.verify(envelope: envelope(manifest(version: "1.1.10",
        url: release.replacingOccurrences(of: "/v1.1.4/", with: "/v1.1.10/"))), configuration: config, bundle: bundle)
    guard numericallyNewer?.version == "1.1.10" else { throw CheckFailed("version components must be compared numerically") }
    print("PASS version comparison uses numeric components")

    try expect(.invalidSignature, "changed payload rejected before JSON interpretation") {
        _ = try UpdateFeed.verify(envelope: envelope(manifest(), tamper: true), configuration: config, bundle: bundle)
    }
    try expect(.invalidSignature, "unknown publication key rejected") {
        _ = try UpdateFeed.verify(envelope: envelope(manifest(), signer: .init()), configuration: config, bundle: bundle)
    }
    try expect(.wrongAppOrChannel, "signed feed for another app rejected") {
        _ = try UpdateFeed.verify(envelope: envelope(manifest(application: "com.other.app")), configuration: config, bundle: bundle)
    }
    try expect(.wrongAppOrChannel, "signed feed for another channel rejected") {
        _ = try UpdateFeed.verify(envelope: envelope(manifest(channel: "beta")), configuration: config, bundle: bundle)
    }
    try expect(.expired, "expired signed release rejected") {
        _ = try UpdateFeed.verify(envelope: envelope(manifest(expiry: "2000-01-01T00:00:00Z")), configuration: config, bundle: bundle)
    }
    try expect(.downgrade, "signed older build rejected") {
        _ = try UpdateFeed.verify(envelope: envelope(manifest(build: 500)), configuration: config, bundle: bundle)
    }
    try expect(.invalidManifest, "reusing installed build number for a different version rejected") {
        _ = try UpdateFeed.verify(envelope: envelope(manifest(build: 501)), configuration: config, bundle: bundle)
    }
    try expect(.downgrade, "signed older marketing version rejected with newer build") {
        _ = try UpdateFeed.verify(envelope: envelope(manifest(version: "1.1.2", url: release.replacingOccurrences(of: "/v1.1.4/", with: "/v1.1.2/"))),
                                  configuration: config, bundle: bundle)
    }
    try expect(.incompatibleSystem, "newer macOS requirement rejected") {
        _ = try UpdateFeed.verify(envelope: envelope(manifest(minimum: "999.0")), configuration: config, bundle: bundle)
    }
    try expect(.unexpectedURL, "archive for another repository rejected even with correct signature") {
        _ = try UpdateFeed.verify(envelope: envelope(manifest(url: release.replacingOccurrences(of: "/sylpht/", with: "/someone-else/"))),
                                  configuration: config, bundle: bundle)
    }
    try expect(.unexpectedURL, "archive URL for different release version rejected") {
        _ = try UpdateFeed.verify(envelope: envelope(manifest(url: sameURL)), configuration: config, bundle: bundle)
    }
    try expect(.invalidManifest, "oversized archive declaration rejected") {
        _ = try UpdateFeed.verify(envelope: envelope(manifest(size: UpdateFeed.maximumArchiveBytes + 1)), configuration: config, bundle: bundle)
    }
    try expect(.oversized, "oversized envelope rejected") {
        _ = try UpdateFeed.verify(envelope: Data(repeating: 0, count: UpdateFeed.maximumEnvelopeBytes + 1), configuration: config, bundle: bundle)
    }
    try expect(.invalidArchive, "archive altered without changing size rejected") {
        var corrupted = archive
        corrupted[corrupted.startIndex] ^= 1
        try UpdateFeed.verifyArchive(corrupted, manifest: valid)
    }
    try expect(.invalidArchive, "truncated archive rejected") {
        try UpdateFeed.verifyArchive(archive.dropLast(), manifest: valid)
    }
    let cdn = URL(string: "https://release-assets.githubusercontent.com/github-production-release-asset?id=fixture")!
    let insecure = URL(string: "http://release-assets.githubusercontent.com/github-production-release-asset")!
    let unfamiliar = URL(string: "https://release-assets.githubusercontent.com.example.com/test")!
    let validManifest = URL(string: release.replacingOccurrences(of: "WindowLayout.dmg", with: "update.json"))!
    let repositoryTraversal = URL(string: "https://github.com/sylpht/WindowLayout/releases/download/../somewhere/update.json")!
    let encodedTraversal = URL(string: "https://github.com/sylpht/WindowLayout/releases/download/v1.1.4%2F..%2F..%2Fv1.1.0/update.json")!
    let wrongAsset = URL(string: release.replacingOccurrences(of: "WindowLayout.dmg", with: "anything.dmg"))!
    let untrustedQuery = URL(string: release + "?target=elsewhere")!
    guard config.permitsTransport(to: cdn), !config.permitsTransport(to: insecure),
          !config.permitsTransport(to: unfamiliar), config.permitsTransport(to: validManifest),
          !config.permitsTransport(to: repositoryTraversal), !config.permitsTransport(to: encodedTraversal),
          !config.permitsTransport(to: wrongAsset), !config.permitsTransport(to: untrustedQuery) else {
        throw CheckFailed("redirect origin/path policy")
    }
    print("PASS redirects limited to HTTPS GitHub release origins")

    func checkHTTP(_ status: Int, requested: URL, final: URL) throws {
        let response = HTTPURLResponse(url: final, statusCode: status, httpVersion: nil, headerFields: nil)!
        try UpdateFeed.validateResponse(response, requestedURL: requested, configuration: config)
    }
    try checkHTTP(200, requested: config.feedURL, final: cdn)
    try expect(.feedUnavailable, "legacy stable release without signed metadata is reported separately") {
        try checkHTTP(404, requested: config.feedURL, final: validManifest)
    }
    try expect(.downloadFailed, "missing signed archive is still a download failure") {
        let url = URL(string: release)!
        try checkHTTP(404, requested: url, final: url)
    }
    try expect(.downloadFailed, "server errors cannot masquerade as an absent feed") {
        try checkHTTP(500, requested: config.feedURL, final: validManifest)
    }
    try expect(.unexpectedURL, "untrusted response URL rejected even when metadata is missing") {
        try checkHTTP(404, requested: config.feedURL, final: unfamiliar)
    }

    let testBundle = try fixture("test", overrides: ["WLUpdateFeedURL": "http://127.0.0.1:8113/update.json",
                                                   "WLUpdateChannel": "test"])
    #if WL_UPDATE_TEST
    let loopback = try UpdateConfiguration(bundle: testBundle)
    guard loopback.permitsTransport(to: URL(string: "http://127.0.0.1:8113/WindowLayout.dmg")!),
          !loopback.permitsTransport(to: URL(string: "http://127.0.0.1:8114/WindowLayout.dmg")!),
          !loopback.permitsTransport(to: cdn) else { throw CheckFailed("loopback origin policy") }
    print("PASS test build pins loopback host and port")
    #else
    try expect(.unconfigured, "production build rejects local test feed") {
        _ = try UpdateConfiguration(bundle: testBundle)
    }
    #endif
}

do {
    try runChecks()
} catch {
    fputs("FAIL \(error)\n", stderr)
    exit(1)
}
