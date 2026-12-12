import Foundation
import Darwin

enum ErrorReportCode: String, CaseIterable, Sendable {
    case accessibilityDenied = "accessibility_denied"
    case saveNoWindows = "save_no_windows"
    case saveAXFailed = "save_ax_failed"
    case restoreIncomplete = "restore_incomplete"
    case restoreAXFailed = "restore_ax_failed"
    case profileReadFailed = "profile_read_failed"
    case profileWriteFailed = "profile_write_failed"
    case syncFailed = "sync_failed"
    case hotkeyFailed = "hotkey_failed"
    case updateFailed = "update_failed"
    case unexpectedExit = "unexpected_exit"
}

final class ErrorReporter: @unchecked Sendable {
    static let shared = ErrorReporter(
        endpoint: endpoint(from: Bundle.main.object(forInfoDictionaryKey: "WLErrorReportURL") as? String),
        preferences: .standard,
        appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0",
        build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1",
        osVersion: ProcessInfo.processInfo.operatingSystemVersion
    )

    private static let consentKey = "ErrorReporter.consentEndpoint"
    private static let queueKey = "ErrorReporter.pendingBatches"
    private static let sessionKey = "ErrorReporter.session"
    private static let maxBatches = 3

    struct Batch: Codable {
        let schema: Int
        let id: UUID
        let appVersion: String
        let build: String
        let osVersion: String
        var errors: [String: Int]
    }

    private struct Pending: Codable {
        var sending: Batch?
        var waiting: [Batch] = []
    }

    private struct SessionMarker: Codable {
        let id: UUID
        let pid: Int32
    }

    private final class RejectRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private let endpoint: URL?
    private let preferences: UserDefaults
    private let appVersion: String
    private let build: String
    private let osVersion: String
    private let batchDelay: TimeInterval
    private let baseRetryDelay: TimeInterval
    private let queue = DispatchQueue(label: "com.windowlayout.errorReports", qos: .utility)
    private let sessionID = UUID()
    private var enabled: Bool
    private var pending = Pending()
    private var started = false
    private var scheduled: DispatchWorkItem?
    private var inFlight: URLSessionDataTask?
    private var generation = 0
    private var retryDelay: TimeInterval
    private lazy var transport: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 12
        configuration.timeoutIntervalForResource = 18
        return URLSession(configuration: configuration, delegate: RejectRedirects(), delegateQueue: nil)
    }()

    static func endpoint(from value: String?) -> URL? {
        guard let value, let components = URLComponents(string: value), components.scheme?.lowercased() == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil, components.query == nil,
              components.fragment == nil, !components.path.isEmpty else { return nil }
        return components.url
    }

    // The caller supplies the endpoint so tests can use an isolated loopback receiver.
    // Production always resolves it through endpoint(from:) above.
    init(endpoint: URL?, preferences: UserDefaults, appVersion: String, build: String,
         osVersion: OperatingSystemVersion, batchDelay: TimeInterval = 12, retryDelay: TimeInterval = 30) {
        self.endpoint = endpoint
        self.preferences = preferences
        self.appVersion = appVersion
        self.build = build
        self.osVersion = "\(osVersion.majorVersion).\(osVersion.minorVersion).\(osVersion.patchVersion)"
        self.batchDelay = batchDelay
        self.baseRetryDelay = retryDelay
        self.retryDelay = retryDelay
        let consent = preferences.string(forKey: Self.consentKey)
        enabled = endpoint != nil && consent == endpoint?.absoluteString
            && Self.validMetadata(version: appVersion, build: build, os: self.osVersion)
        if enabled, let data = preferences.data(forKey: Self.queueKey), data.count <= 12_288,
           let saved = try? JSONDecoder().decode(Pending.self, from: data) {
            pending.sending = saved.sending.flatMap { Self.validBatch($0) ? $0 : nil }
            pending.waiting = Array(saved.waiting.filter(Self.validBatch).suffix(Self.maxBatches))
        } else if !enabled {
            preferences.removeObject(forKey: Self.queueKey)
            preferences.removeObject(forKey: Self.sessionKey)
            preferences.removeObject(forKey: Self.consentKey)
        }
    }

    private static func validMetadata(version: String, build: String, os: String) -> Bool {
        let versionCore = #"(?:0|[1-9][0-9]{0,3})(?:\.(?:0|[1-9][0-9]{0,3})){2}"#
        let suffix = #"(?:-[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?"#
        return version.utf8.count <= 40
            && version.range(of: "^" + versionCore + suffix + #"\z"#, options: .regularExpression) != nil
            && build.range(of: #"^[0-9]{1,9}\z"#, options: .regularExpression) != nil
            && (Int(build) ?? 0) > 0
            && os.range(of: "^" + versionCore + #"\z"#, options: .regularExpression) != nil
    }

    private static func validBatch(_ batch: Batch) -> Bool {
        batch.schema == 1 && validMetadata(version: batch.appVersion, build: batch.build, os: batch.osVersion)
            && !batch.errors.isEmpty && batch.errors.allSatisfy { code, count in
                ErrorReportCode(rawValue: code) != nil && (1...65_535).contains(count)
            }
    }

    var destinationHost: String? {
        Self.validMetadata(version: appVersion, build: build, os: osVersion) ? endpoint?.host : nil
    }
    var isEnabled: Bool { queue.sync { enabled } }

    func setEnabled(_ newValue: Bool) {
        queue.sync {
            guard let endpoint, destinationHost != nil, newValue != enabled else { return }
            enabled = newValue
            if enabled {
                preferences.set(endpoint.absoluteString, forKey: Self.consentKey)
                if started { writeSessionMarker() }
            } else {
                generation &+= 1
                scheduled?.cancel()
                scheduled = nil
                inFlight?.cancel()
                inFlight = nil
                pending = Pending()
                retryDelay = baseRetryDelay
                preferences.removeObject(forKey: Self.consentKey)
                preferences.removeObject(forKey: Self.queueKey)
                preferences.removeObject(forKey: Self.sessionKey)
            }
        }
    }

    func startSession() {
        queue.sync {
            guard !started else { return }
            started = true
            guard enabled else { return }
            if let previous = savedSessionMarker(), previous.pid != getpid(),
               kill(previous.pid, 0) == -1 && errno == ESRCH {
                append(.unexpectedExit)
            }
            writeSessionMarker()
            schedule(after: batchDelay)
        }
    }

    func endSession() {
        queue.sync {
            guard started else { return }
            started = false
            if savedSessionMarker()?.id == sessionID {
                preferences.removeObject(forKey: Self.sessionKey)
            }
        }
    }

    func record(_ code: ErrorReportCode) {
        queue.async {
            guard self.enabled else { return }
            self.append(code)
            self.schedule(after: self.batchDelay)
        }
    }

    private func append(_ code: ErrorReportCode) {
        if let last = pending.waiting.last,
           last.appVersion == appVersion && last.build == build && last.osVersion == osVersion {
            let index = pending.waiting.count - 1
            let count = pending.waiting[index].errors[code.rawValue, default: 0]
            if count >= 65_535 { return }
            pending.waiting[index].errors[code.rawValue] = count + 1
        } else {
            if pending.waiting.count == Self.maxBatches { pending.waiting.removeFirst() }
            pending.waiting.append(Batch(schema: 1, id: UUID(), appVersion: appVersion,
                                         build: build, osVersion: osVersion, errors: [code.rawValue: 1]))
        }
        persist()
    }

    private func persist() {
        if pending.sending == nil && pending.waiting.isEmpty {
            preferences.removeObject(forKey: Self.queueKey)
        } else if let data = try? JSONEncoder().encode(pending) {
            preferences.set(data, forKey: Self.queueKey)
        }
    }

    private func schedule(after delay: TimeInterval) {
        guard enabled, scheduled == nil, inFlight == nil,
              pending.sending != nil || !pending.waiting.isEmpty else { return }
        let epoch = generation
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.generation == epoch else { return }
            self.scheduled = nil
            self.send()
        }
        scheduled = work
        queue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func send() {
        guard let endpoint, enabled, inFlight == nil else { return }
        if pending.sending == nil && !pending.waiting.isEmpty {
            pending.sending = pending.waiting.removeFirst()
            persist()
        }
        guard let batch = pending.sending, let body = try? JSONEncoder().encode(batch) else { return }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("WindowLayout", forHTTPHeaderField: "User-Agent")
        request.httpBody = body
        let epoch = generation
        let task = transport.dataTask(with: request) { [weak self] _, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode
            let retry = error != nil || status == nil || status == 408 || status == 429 || (status ?? 0) >= 500
            guard let self else { return }
            self.queue.async {
                guard self.generation == epoch else { return }
                self.inFlight = nil
                if retry {
                    self.schedule(after: self.retryDelay)
                    self.retryDelay = min(self.retryDelay * 2, 1_800)
                } else {
                    self.pending.sending = nil
                    self.persist()
                    self.retryDelay = self.baseRetryDelay
                    self.schedule(after: self.batchDelay)
                }
            }
        }
        inFlight = task
        task.resume()
    }

    private func savedSessionMarker() -> SessionMarker? {
        guard let data = preferences.data(forKey: Self.sessionKey), data.count < 512,
              let marker = try? JSONDecoder().decode(SessionMarker.self, from: data),
              marker.pid > 0 else { return nil }
        return marker
    }

    private func writeSessionMarker() {
        let marker = SessionMarker(id: sessionID, pid: getpid())
        if let data = try? JSONEncoder().encode(marker) { preferences.set(data, forKey: Self.sessionKey) }
    }
}
