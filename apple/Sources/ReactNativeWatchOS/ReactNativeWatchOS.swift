import Foundation
import ReactNativeWatchOSCxx

public struct LogEntry: Identifiable, Sendable, Equatable {
    public let id = UUID()
    public let level: String
    public let message: String
    public let timestamp: Date
}

/// Public Swift facade for the watchOS Hermes runtime.
@MainActor
public final class ReactNativeWatchOSHost: ObservableObject {
    /// Timestamp of the most recent `error`-level log. Drives the error
    /// toast. Resets on the next successful bundle reload; otherwise
    /// persists so a dismissed toast re-triggers on the next error.
    @Published public internal(set) var lastErrorAt: Date?

    /// Latest committed shadow tree. Empty until the first `completeRoot()`.
    @Published public private(set) var root: [RNWShadowNodeSnapshot] = []

    /// Swift → JS event dispatcher. Forwards to `RNWHermesHost.fireEvent`.
    public let eventBus: RNWEventBus

    /// Fires when JS invokes `globalThis.__RNW_RELOAD()`.
    /// The view wires this to its `load()` task.
    public var onReloadRequest: (() -> Void)?

    // Swapped out on every reload so the previous bundle's JS heap (modules,
    // fibers, timers) and the native UIManager registry get
    // fully torn down. See `recreateHost`.
    private var host: RNWHermesHost
    // Indirection box so the public `eventBus` closure can be built once
    // and still reach the *current* host after a reload swap. The closure
    // fires from SwiftUI action closures (any thread), so it can't read
    // the @MainActor `host` property directly.
    private let hostRef = HostRef()
    private var notificationObservers: [NSObjectProtocol] = []
    private var hasLoadedOnce = false
    // Set before the download so even a failed request reports to the right Metro.
    private var devServer: MetroServer?
    private(set) var currentBundleURL: URL?
#if DEBUG
    private var relay: MetroRelay?
    private var refreshTask: Task<Void, Never>?
#endif

    public init() {
        let host = RNWHermesHost()
        self.host = host
        self.hostRef.current = host

        let hostRef = self.hostRef
        self.eventBus = RNWEventBus { handlerId, payload in
            // `fireEvent` hops to the JS queue internally — safe from main.
            hostRef.current?.fireEvent(withHandlerId: handlerId, payload: payload)
        }
        wireHost()
    }

    deinit {
#if DEBUG
        refreshTask?.cancel()
#endif
        for observer in notificationObservers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    /// Install the per-host callbacks (console / commit / reload) and the
    /// `RNWEventEmitterFireEvent` observer. Called from `init` and again
    /// from `recreateHost` after a reload swaps the runtime.
    private func wireHost() {
        // Drop the previous observer first — its block routes through
        // `hostRef` so it would still target the right host, but every
        // reload would otherwise add another fan-out subscriber.
        for observer in notificationObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        notificationObservers.removeAll()

        // RCTEventEmitter posts here from `sendEventWithName:body:`.
        // Forward into `globalThis.__RNW_EVENTS.dispatchEvent`.
        let hostRef = self.hostRef
        let observer = NotificationCenter.default.addObserver(
            forName: NSNotification.Name("RNWEventEmitterFireEvent"),
            object: nil,
            queue: nil
        ) { notification in
            guard let info = notification.userInfo,
                  let eventName = info["eventName"] as? String else { return }
            let payload = info["payload"]
            let body: Any? = (payload is NSNull) ? nil : payload
            hostRef.current?.fireEvent(byName: eventName, payload: body)
        }
        notificationObservers.append(observer)

        host.onConsoleLog = { [weak self] level, message in
            if level == .error {
                self?.lastErrorAt = Date()
            }
#if DEBUG
            self?.reportToMetro(level: Self.levelName(level), message: message)
#endif
        }
        host.onCommit = { [weak self] snapshot in
            let next = snapshot ?? []
            Task { @MainActor [weak self] in
                self?.root = next
            }
        }
        host.onReloadRequest = { [weak self] in
            Task { @MainActor [weak self] in
                self?.onReloadRequest?()
            }
        }
    }

    /// Create a fresh runtime so old fibers, timers and shadow nodes
    /// cannot survive a bundle reload.
    private func recreateHost() {
        // Hand the old host off so its dealloc — which `dispatch_sync`s
        // onto its JS queue to drop the runtime — doesn't stall main
        // mid-reload. The new host runs on its own private queue, so
        // there's no ordering dependency.
        let old = host
        let next = RNWHermesHost()
        host = next
        hostRef.current = next
        // Drop the prior bundle's tree so it doesn't linger on screen
        // until the new bundle's first `completeRoot` lands.
        root = []
        wireHost()
        DispatchQueue.global(qos: .utility).async {
            _ = old
        }
    }

    /// `host` accepts a bare hostname or an HTTP(S) origin, including a tunnel URL.
    public static func metroBundleURL(
        host: String = "127.0.0.1",
        port: Int? = nil,
        entry: String = "index",
        dev: Bool = true
    ) -> URL {
        let server = MetroServer(host: host, port: port) ?? MetroServer(host: "127.0.0.1")!
        return server.bundleURL(entry: entry, dev: dev)
    }

    public static func releaseBundleURL(name: String = "main") -> URL? {
        Bundle.main.url(forResource: name, withExtension: "jsbundle")
    }

    /// Info.plist keys that override the DEBUG dev-server endpoint used by
    /// `defaultBundleURL` when the caller passes no explicit `host:`/`port:`.
    /// `npx react-native-watchos init` and the config plugin
    /// (`plugin/src/withWatchInfoPlist.js`) write them into the watch
    /// target's Info.plist as `$(RNW_DEV_SERVER_HOST)` /
    /// `$(RNW_DEV_SERVER_PORT)`, so the endpoint becomes an xcodebuild
    /// argument (`xcodebuild ... RNW_DEV_SERVER_PORT=8082`) or an xcconfig
    /// line — no Swift edit needed when 8081 is taken by another Metro or
    /// when a physical watch needs an HTTPS tunnel. Without a host override,
    /// device builds use the build Mac and the simulator uses loopback.
    public static let devServerHostInfoKey = "RNWDevServerHost"
    public static let devServerPortInfoKey = "RNWDevServerPort"

    /// Dev-server (bare host or full origin, optional port) declared via
    /// `RNWDevServerHost` / `RNWDevServerPort`, or nil for each value that is
    /// absent or empty (an unset `$(RNW_DEV_SERVER_*)` build setting expands
    /// to the empty string).
    public static func infoPlistDevServer(
        bundle: Bundle = .main
    ) -> (host: String?, port: Int?) {
        let info = bundle.infoDictionary ?? [:]
        let host = (info[devServerHostInfoKey] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let rawPort = info[devServerPortInfoKey]
        let port: Int?
        if let n = rawPort as? Int {
            port = n
        } else if let s = rawPort as? String {
            port = Int(s.trimmingCharacters(in: .whitespacesAndNewlines))
        } else {
            port = nil
        }
        return (host?.isEmpty == false ? host : nil, port)
    }

    /// - Parameter entry: Metro entry path (no extension). Defaults to
    ///   `"index.watchos"` so the request becomes `/index.watchos.bundle`,
    ///   which Metro resolves to the literal `index.watchos.{tsx,ts,jsx,js}`
    ///   on disk. A bare `"index"` would resolve to `index.ts` (the
    ///   iOS/Android entry from package.json `main`) — Metro applies the
    ///   `.watchos.*` extension to in-graph `require`s, not to the entry
    ///   path itself. Monorepo callers can override with e.g.
    ///   `entry: "my-app/index.watchos"`.
    /// - Parameters host, port: DEBUG dev-server endpoint. `nil` (the
    ///   default) reads `RNWDevServerHost` / `RNWDevServerPort` from
    ///   Info.plist (see `infoPlistDevServer`) and uses the build Mac's
    ///   address on a device. A full URL supplies its own port unless an
    ///   explicit Swift `port:` overrides it.
    public static func defaultBundleURL(
        entry: String = "index.watchos",
        host: String? = nil,
        port: Int? = nil,
        name: String = "main"
    ) -> URL {
#if DEBUG
        let plist = infoPlistDevServer()
        let device = DeviceDebugBundle.installed
        let address = host ?? plist.host ?? device?.primaryHost ?? "127.0.0.1"
        return metroBundleURL(
            host: address,
            port: port ?? (address.contains("://") ? nil : plist.port ?? device?.port),
            entry: entry,
            dev: true
        )
#else
        guard let url = releaseBundleURL(name: name) else {
            fatalError(
                "[@appsent-co/react-native-watchos] \(name).jsbundle missing from app " +
                "bundle. Did the Expo plugin's Run Script fire?"
            )
        }
        return url
#endif
    }

    /// Fetch a JS bundle (HTTP(S) or file://) and evaluate it in Hermes.
    /// On every call past the first, the Hermes runtime is recreated so
    /// the previous bundle's state (modules, fibers, timers,
    /// shadow nodes) is dropped before the new bundle evaluates.
    ///
    /// The bundle bytes are passed to Hermes verbatim — UTF-8 source from
    /// the dev server and pre-compiled `.hbc` bytecode from the Release
    /// build phase both work, because Hermes auto-detects bytecode via
    /// its magic header.
    public func loadBundle(from url: URL) async throws {
#if DEBUG
        refreshTask?.cancel()
        refreshTask = nil
        relay = nil
#endif
        if hasLoadedOnce {
            recreateHost()
        }
        hasLoadedOnce = true
#if DEBUG
        if let device = DeviceDebugBundle.installed, Self.infoPlistDevServer().host == nil,
           device.matches(url), let embedded = Self.releaseBundleURL(name: device.bundleName) {
            if let live = await device.liveURL(for: url) {
                try Task.checkCancellation()
                do {
                    return try await evaluateBundle(from: live)
                } catch let error as URLError where error.code != .cancelled {
                    // The route disappeared after /status. HTTP and JS errors
                    // still propagate so a broken bundle is visible.
                }
            }
            try Task.checkCancellation()
            let entry = Self.metroEntry(for: url)
            if let (phone, response) = await MetroRelay.load(entry: entry),
               let live = response.url, let server = MetroServer(bundleURL: live) {
                // Only transport failures fall through to the embedded copy.
                // Show Metro build errors and JS exceptions on the watch.
                NSLog("[watchOS] Connected to Metro via iPhone")
                relay = phone
                currentBundleURL = live
                devServer = server
                try await evaluateBundle(response.body, from: live, status: response.status)
                try Task.checkCancellation()
                refreshTask = Task { [weak self] in
                    await phone.poll(entry: entry, update: { batch in
                        self?.host.fireEvent(byName: "__RNW_METRO_UPDATE", payload: batch)
                    }, reload: {
                        self?.onReloadRequest?()
                    })
                }
                return
            }
            try Task.checkCancellation()
            return try await evaluateBundle(from: embedded)
        }
#endif
        try await evaluateBundle(from: url)
    }

    private func evaluateBundle(from url: URL) async throws {
        currentBundleURL = url
        devServer = MetroServer(bundleURL: url)
        if url.isFileURL {
            try await evaluateBundle(Data(contentsOf: url, options: .mappedIfSafe), from: url)
        } else {
            let (data, response) = try await URLSession.shared.data(from: url)
            try await evaluateBundle(data, from: url, status: (response as? HTTPURLResponse)?.statusCode)
        }
    }

    private func evaluateBundle(_ data: Data, from url: URL, status: Int? = nil) async throws {
        // Don't evaluate a Metro error object or a tunnel's HTML error page as JS.
        if let status, !(200..<300).contains(status) {
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            let message = json?["message"] as? String
                ?? HTTPURLResponse.localizedString(forStatusCode: status)
            throw NSError(
                domain: "ReactNativeWatchOS", code: status,
                userInfo: [NSLocalizedDescriptionKey: "HTTP \(status) — \(message)"]
            )
        }
        try Task.checkCancellation()
        // resolveAssetSource needs Metro's address before the bundle runs.
        if let injection = devServerInjection(for: url) {
            try await evaluate(data: Data(injection.utf8), url: "<rnw-dev-server>")
            try Task.checkCancellation()
        }
        try await evaluate(data: data, url: url.absoluteString)
    }

    private static func metroEntry(for url: URL) -> String {
        var entry = url.path
        if entry.hasPrefix("/") { entry.removeFirst() }
        if entry.hasSuffix(".bundle") { entry.removeLast(".bundle".count) }
        return entry
    }

    /// Only expose Metro's address for HTTP(S) development bundles.
    private func devServerInjection(for url: URL) -> String? {
        guard let devServer,
              let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }
        let isDev = comps.queryItems?.contains(where: {
            $0.name == "dev" && $0.value == "true"
        }) ?? false
        guard isDev else { return nil }

        var payload: [String: Any] = [
            "host": devServer.host,
            "port": devServer.port,
            "entry": Self.metroEntry(for: url),
            "scheme": devServer.scheme,
        ]
#if DEBUG
        if relay != nil { payload["relay"] = true }
#endif
        guard let json = try? JSONSerialization.data(withJSONObject: payload),
              let jsonStr = String(data: json, encoding: .utf8) else {
            return nil
        }
        return "globalThis.__RNW_DEV_SERVER = \(jsonStr);"
    }

    /// Keep Debug output visible in Xcode when running the embedded bundle.
    func reportToMetro(level: String, message: String, stack: String? = nil) {
        guard let devServer else {
#if DEBUG
            NSLog("[watchOS %@] %@%@", level, message, stack.map { "\n" + $0 } ?? "")
#endif
            return
        }
#if DEBUG
        if let relay {
            if let body = Self.logBody(level: level, message: message, stack: stack) {
                relay.postLog(body)
            }
            return
        }
#endif
        Self.postLog(to: devServer.logURL, level: level, message: message, stack: stack)
    }

    /// POST to Metro's `/__watchos_log`. Like `metroBundleURL`, accepts a
    /// bare host or an HTTP(S) origin as `serverHost`.
    public static func reportToMetro(
        level: String,
        message: String,
        stack: String? = nil,
        serverHost: String = "127.0.0.1",
        port: Int? = nil
    ) {
        guard let server = MetroServer(host: serverHost, port: port) else { return }
        postLog(to: server.logURL, level: level, message: message, stack: stack)
    }

    private static func logBody(level: String, message: String, stack: String?) -> Data? {
        var payload: [String: String] = ["level": level, "message": message]
        if let stack, !stack.isEmpty { payload["stack"] = stack }
        return try? JSONSerialization.data(withJSONObject: payload)
    }

    private static func postLog(to url: URL, level: String, message: String, stack: String?) {
        guard let body = logBody(level: level, message: message, stack: stack) else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = body
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        URLSession.shared.dataTask(with: req).resume()
    }

    /// Evaluate JS on the host's JS queue. `data` may hold UTF-8 source or
    /// pre-compiled Hermes bytecode — Hermes detects which via the buffer's
    /// magic header. Suspends the caller but doesn't block main.
    public func evaluate(data: Data, url: String) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            host.evaluate(data, url: url) { error in
                if let error {
                    cont.resume(throwing: error)
                } else {
                    cont.resume()
                }
            }
        }
    }

    /// Convenience for ad-hoc JS source — UTF-8 encodes and forwards to
    /// `evaluate(data:url:)`. Use the Data variant for pre-compiled bytecode.
    public func evaluate(source: String, url: String) async throws {
        try await evaluate(data: Data(source.utf8), url: url)
    }

    private static func levelName(_ level: RNWLogLevel) -> String {
        switch level {
        case .log:   return "log"
        case .warn:  return "warn"
        case .error: return "error"
        case .info:  return "info"
        @unknown default: return "log"
        }
    }
}

/// Mutable holder for the current `RNWHermesHost`. Captured by event-
/// dispatch closures whose lifetime exceeds any single runtime — they need
/// to fan out to whichever host is live now, not the one that was current
/// when they were created. `RNWHermesHost.fireEvent` is thread-safe.
private final class HostRef: @unchecked Sendable {
    var current: RNWHermesHost?
}
