import CryptoKit
import Foundation

struct UpdateConfiguration: Sendable {
    private static let githubReleaseRoot = "https://github.com/sylpht/WindowLayout/releases"
    private static let stableFeed = githubReleaseRoot + "/latest/download/update.json"

    let feedURL: URL
    let channel: String
    let publicKey: Data

    init(bundle: Bundle = .main) throws {
        guard let text = bundle.object(forInfoDictionaryKey: "WLUpdatePublicKey") as? String,
              let publicKey = Data(base64Encoded: text), publicKey.count == 32 else {
            throw UpdateFeedError.unconfigured
        }
        let feed = bundle.object(forInfoDictionaryKey: "WLUpdateFeedURL") as? String ?? Self.stableFeed
        let channel = bundle.object(forInfoDictionaryKey: "WLUpdateChannel") as? String ?? "stable"
        guard let url = URL(string: feed) else { throw UpdateFeedError.unconfigured }
        #if WL_UPDATE_TEST
        let isTestFeed = url.scheme == "http" && url.host == "127.0.0.1"
            && url.port.map { (1...65_535).contains($0) } == true
            && url.user == nil && url.password == nil && url.query == nil && url.fragment == nil
            && channel == "test"
        #else
        let isTestFeed = false
        #endif
        guard isTestFeed || (feed == Self.stableFeed && channel == "stable") else {
            throw UpdateFeedError.unconfigured
        }
        self.feedURL = url
        self.channel = channel
        self.publicKey = publicKey
    }

    func archiveURL(_ value: String, version: String) throws -> URL {
        guard let url = URL(string: value), permitsTransport(to: url) else {
            throw UpdateFeedError.unexpectedURL
        }
        if channel == "stable" {
            let expected = Self.githubReleaseRoot + "/download/v\(version)/WindowLayout.dmg"
            guard value == expected else { throw UpdateFeedError.unexpectedURL }
        } else {
            guard url.query == nil, url.pathExtension == "dmg" else {
                throw UpdateFeedError.unexpectedURL
            }
        }
        return url
    }

    func permitsTransport(to url: URL) -> Bool {
        guard url.user == nil, url.password == nil, url.fragment == nil else { return false }
        #if WL_UPDATE_TEST
        if channel == "test" {
            return url.scheme == "http" && url.host == "127.0.0.1" && url.port == feedURL.port
        }
        #endif
        guard url.scheme == "https", url.port == nil else { return false }
        switch url.host {
        case "github.com":
            if url.absoluteString == Self.stableFeed { return true }
            guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  parts.percentEncodedPath == parts.path, parts.query == nil else { return false }
            // GitHub resolves the latest link to the versioned asset before
            // redirecting to its asset server. Reject other paths on github.com.
            let path = parts.path.split(separator: "/", omittingEmptySubsequences: false)
            guard path.count == 7, path.prefix(5) == ["", "sylpht", "WindowLayout", "releases", "download"],
                  path[5].first == "v", path[6] == "update.json" || path[6] == "WindowLayout.dmg" else {
                return false
            }
            return UpdateFeed.versionParts(String(path[5].dropFirst()), allowTwoComponents: false) != nil
        case "release-assets.githubusercontent.com": return true
        default: return false
        }
    }
}

struct UpdateManifest: Codable, Sendable {
    let schema: Int
    let bundleID: String
    let channel: String
    let build: Int
    let version: String
    let minimumSystemVersion: String
    let archiveURL: String
    let archiveBytes: Int
    let sha256: String
    let expires: String
}

enum UpdateFeedError: LocalizedError, Equatable {
    case unconfigured, invalidSignature, invalidManifest, wrongAppOrChannel, expired
    case incompatibleSystem, downgrade, unexpectedURL, feedUnavailable, downloadFailed, oversized, invalidArchive

    var errorDescription: String? {
        switch self {
        case .unconfigured: "This copy has no trusted update feed."
        case .invalidSignature: "The update signature is invalid."
        case .invalidManifest: "The update information is invalid."
        case .wrongAppOrChannel: "This update belongs to a different app or channel."
        case .expired: "The signed update information has expired."
        case .incompatibleSystem: "This update requires a newer version of macOS."
        case .downgrade: "The update feed offered an older build."
        case .unexpectedURL: "The update redirected to an unexpected address."
        case .feedUnavailable: "The signed update feed is unavailable."
        case .downloadFailed: "The update could not be downloaded."
        case .oversized: "The update exceeded its allowed download size."
        case .invalidArchive: "The downloaded update did not match its signed checksum and size."
        }
    }
}

enum UpdateFeed {
    static let maximumEnvelopeBytes = 16 * 1024
    static let maximumArchiveBytes = 32 * 1024 * 1024

    private struct Envelope: Decodable {
        let payload: Data
        let signature: Data
    }

    static func verify(envelope: Data, configuration: UpdateConfiguration, bundle: Bundle = .main) throws -> UpdateManifest? {
        guard envelope.count <= maximumEnvelopeBytes else { throw UpdateFeedError.oversized }
        guard let signed = try? JSONDecoder().decode(Envelope.self, from: envelope),
              signed.signature.count == 64,
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: configuration.publicKey),
              key.isValidSignature(signed.signature, for: signed.payload) else {
            throw UpdateFeedError.invalidSignature
        }
        guard let manifest = try? JSONDecoder().decode(UpdateManifest.self, from: signed.payload),
              let installedVersion = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              let installedVersionParts = versionParts(installedVersion, allowTwoComponents: false),
              let installedBuildText = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
              let installedBuild = canonicalNumber(installedBuildText), installedBuild > 0,
              let version = versionParts(manifest.version, allowTwoComponents: false),
              let minimum = versionParts(manifest.minimumSystemVersion, allowTwoComponents: true),
              manifest.schema == 1, (1...999_999_999).contains(manifest.build),
              (1...maximumArchiveBytes).contains(manifest.archiveBytes),
              manifest.sha256.utf8.count == 64,
              manifest.sha256.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            throw UpdateFeedError.invalidManifest
        }
        guard manifest.bundleID == bundle.bundleIdentifier, manifest.channel == configuration.channel else {
            throw UpdateFeedError.wrongAppOrChannel
        }
        let dates = ISO8601DateFormatter()
        dates.formatOptions = [.withInternetDateTime]
        guard let expiry = dates.date(from: manifest.expires), dates.string(from: expiry) == manifest.expires else {
            throw UpdateFeedError.invalidManifest
        }
        guard expiry > Date() else { throw UpdateFeedError.expired }
        _ = try configuration.archiveURL(manifest.archiveURL, version: manifest.version)
        guard manifest.build >= installedBuild, !version.lexicographicallyPrecedes(installedVersionParts) else {
            throw UpdateFeedError.downgrade
        }
        if manifest.build == installedBuild {
            guard version == installedVersionParts else { throw UpdateFeedError.invalidManifest }
            return nil
        }
        guard ProcessInfo.processInfo.isOperatingSystemAtLeast(
            OperatingSystemVersion(majorVersion: minimum[0], minorVersion: minimum[1], patchVersion: minimum[2])
        ) else { throw UpdateFeedError.incompatibleSystem }
        return manifest
    }

    static func verifyArchive(_ archive: Data, manifest: UpdateManifest) throws {
        guard (1...maximumArchiveBytes).contains(archive.count), archive.count == manifest.archiveBytes,
              SHA256.hash(data: archive).map({ String(format: "%02x", $0) }).joined() == manifest.sha256 else {
            throw UpdateFeedError.invalidArchive
        }
    }

    static func fetchEnvelope(configuration: UpdateConfiguration) async throws -> Data {
        try await fetch(configuration.feedURL, limit: maximumEnvelopeBytes, configuration: configuration)
    }

    static func download(manifest: UpdateManifest, configuration: UpdateConfiguration) async throws -> Data {
        guard (1...maximumArchiveBytes).contains(manifest.archiveBytes) else { throw UpdateFeedError.invalidManifest }
        let url = try configuration.archiveURL(manifest.archiveURL, version: manifest.version)
        let bytes = try await fetch(url, limit: manifest.archiveBytes, configuration: configuration)
        try verifyArchive(bytes, manifest: manifest)
        return bytes
    }

    private static func fetch(_ url: URL, limit: Int, configuration: UpdateConfiguration) async throws -> Data {
        guard configuration.permitsTransport(to: url) else { throw UpdateFeedError.unexpectedURL }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 120
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: config, delegate: RedirectPolicy(configuration), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(from: url)
        try validateResponse(response, requestedURL: url, configuration: configuration)
        guard response.expectedContentLength <= limit else { throw UpdateFeedError.oversized }
        var result = Data()
        if response.expectedContentLength > 0 {
            result.reserveCapacity(Int(response.expectedContentLength))
        }
        for try await byte in bytes {
            guard result.count < limit else { throw UpdateFeedError.oversized }
            result.append(byte)
        }
        return result
    }

    static func validateResponse(_ response: URLResponse, requestedURL: URL,
                                 configuration: UpdateConfiguration) throws {
        guard let response = response as? HTTPURLResponse else { throw UpdateFeedError.downloadFailed }
        guard let finalURL = response.url, configuration.permitsTransport(to: finalURL) else {
            throw UpdateFeedError.unexpectedURL
        }
        // Older stable releases predate the signed feed. Missing metadata cannot
        // tell us whether this build is current. A missing archive is an error.
        if response.statusCode == 404 && requestedURL == configuration.feedURL {
            throw UpdateFeedError.feedUnavailable
        }
        guard response.statusCode == 200 else { throw UpdateFeedError.downloadFailed }
    }

    private static func canonicalNumber(_ text: String) -> Int? {
        guard (1...9).contains(text.utf8.count), text.utf8.allSatisfy({ (48...57).contains($0) }),
              let number = Int(text), String(number) == text else { return nil }
        return number
    }

    static func versionParts(_ text: String, allowTwoComponents: Bool) -> [Int]? {
        let components = text.split(separator: ".", omittingEmptySubsequences: false)
        guard components.count == 3 || (allowTwoComponents && components.count == 2) else { return nil }
        var parts = components.compactMap { canonicalNumber(String($0)) }
        guard parts.count == components.count else { return nil }
        if parts.count == 2 { parts.append(0) }
        return parts
    }
}

private final class RedirectPolicy: NSObject, URLSessionTaskDelegate {
    private let configuration: UpdateConfiguration

    init(_ configuration: UpdateConfiguration) { self.configuration = configuration }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        if let url = request.url, configuration.permitsTransport(to: url) {
            completionHandler(request)
        } else {
            completionHandler(nil)
        }
    }
}
