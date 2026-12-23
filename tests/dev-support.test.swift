import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private final class MetroStatus: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        assert(url.path == "/status" && url.query == nil && url.port == 8181)
        assert(request.timeoutInterval == 3)
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let body = url.host == "192.168.1.2" ? "packager-status:running" : "other server"
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@main
enum DevSupportTests {
    static func main() async {
        checkServer("127.0.0.1", origin: "http://127.0.0.1:8081", port: 8081)
        checkServer("mac.local", override: 8082, origin: "http://mac.local:8082", port: 8082)
        checkServer("https://watch.example/", origin: "https://watch.example", port: 443)
        checkServer("https://watch.example:443", origin: "https://watch.example", port: 443)
        checkServer("http://watch.example", origin: "http://watch.example", port: 80)
        checkServer("http://watch.example:80", origin: "http://watch.example", port: 80)
        checkServer("https://mac:8443", origin: "https://mac:8443", port: 8443)
        checkServer("https://mac:8443", override: 443, origin: "https://mac", port: 443)
        checkServer("::1", origin: "http://[::1]:8081", port: 8081)
        assert(MetroServer(bundleURL: URL(fileURLWithPath: "/main.jsbundle")) == nil)
        await checkDeviceDiscovery()
        try! await checkRelay()

        var gesture = ShakeGesture(startedAt: 10)
        // Ignore the first second, even if the launch motion looks like a shake.
        for t in [10.5, 10.7, 10.9] {
            assert(!gesture.record(magnitude: 4, at: t))
            assert(!gesture.record(magnitude: 1, at: t + 0.05))
        }
        // A sustained spike and a second, isolated wrist flick cannot trigger.
        for t in [11.0, 11.05, 11.1, 11.15] {
            assert(!gesture.record(magnitude: 4, at: t))
        }
        assert(!gesture.record(magnitude: 1, at: 11.2))
        assert(!gesture.record(magnitude: 3.5, at: 11.3))
        assert(!gesture.record(magnitude: 1, at: 11.4))

        // A deliberate shake fires once. The same motion during debounce is ignored.
        for start in [12.0, 12.4, 13.0] {
            for peak in 0...2 {
                let t = start + Double(peak) * 0.15
                let detected = gesture.record(magnitude: 3.5, at: t)
                assert(detected == (peak == 2 && start != 12.4))
                assert(!gesture.record(magnitude: 1, at: t + 0.05))
            }
        }
    }

    @MainActor
    static func checkRelay() async throws {
        let original = Data(repeating: 42, count: 150_000)
#if canImport(Darwin)
        let wire = try (original as NSData).compressed(using: .lzfse) as Data
#else
        let wire = original
#endif
        let url = "http://phone-metro:8081/app/index.watchos.bundle?platform=watchos&dev=true&minify=false"
        let relay = MetroRelay { message in
            switch message[MetroRelay.key] as? String {
            case "bundle":
                assert(message["entry"] as? String == "app/index.watchos")
                return ["data": wire.prefix(5), "length": wire.count, "url": url,
                        "compressed": wire != original, "token": "transfer", "status": 200]
            case "chunk":
                assert(message["token"] as? String == "transfer")
                let offset = message["offset"] as! Int
                return ["offset": offset, "data": wire.dropFirst(offset).prefix(40 * 1024)]
            default:
                fatalError("Unexpected operation")
            }
        }
        let bundle = try await relay.request("bundle", ["entry": "app/index.watchos"])
        assert(bundle.status == 200 && bundle.body == original && bundle.url?.absoluteString == url)

        // A reachable Metro with a broken bundle must reach the error screen.
        // An unavailable phone must let the host use the embedded bundle.
        let failure = MetroRelay { message in
            if message["entry"] as? String == "offline" { return ["error": "Metro unavailable"] }
            let body = Data(#"{"message":"Syntax error"}"#.utf8)
            return ["status": 500, "url": url, "length": body.count, "data": body]
        }
        let broken = try await failure.request("bundle", ["entry": "broken"])
        assert(broken.status == 500 && broken.url?.absoluteString == url)
        let offline = try? await failure.request("bundle", ["entry": "offline"])
        assert(offline == nil)

        let interrupted = MetroRelay { message in
            if message["token"] != nil { return ["offset": 99, "data": Data([1])] }
            return ["data": Data([0]), "length": 2, "token": "lost", "status": 200]
        }
        do {
            _ = try await interrupted.request("bundle", [:])
            fatalError("Out-of-order data must never reach Hermes")
        } catch let error as URLError {
            assert(error.code == .badServerResponse)
        }

        var calls = 0
        var updates = 0
        var reloads = 0
        let polling = MetroRelay { message in
            calls += 1
            assert(message[MetroRelay.key] as? String == "refresh")
            if calls == 1 {
                assert(message["entry"] as? String == "index.watchos")
                let batch = Data(#"{"id":"client","cursor":4,"messages":[{"type":"update"}]}"#.utf8)
                return ["status": 200, "data": batch, "length": batch.count]
            }
            assert(message["id"] as? String == "client" && message["after"] as? Int == 4)
            if calls == 2 { throw URLError(.networkConnectionLost) }
            return ["status": 410, "data": Data(), "length": 0]
        }
        await polling.poll(entry: "index.watchos", update: { _ in updates += 1 }, reload: { reloads += 1 })
        assert(calls == 3 && updates == 1 && reloads == 1)
    }

    static func checkDeviceDiscovery() async {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MetroStatus.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let device = DeviceDebugBundle(hosts: ["mac.local", "192.168.1.2"], port: 8181, bundleName: "main")
        let url = MetroServer(host: device.primaryHost, port: device.port)!
            .bundleURL(entry: "app/index.watchos", dev: true)
        assert(device.matches(url))
        assert(!device.matches(URL(string: "https://other.example/index.watchos.bundle")!))
        let live = await device.liveURL(for: url, session: session)
        assert(live?.absoluteString == url.absoluteString.replacingOccurrences(of: "mac.local", with: "192.168.1.2"))
        for hosts in [[], ["mac.local"]] {
            let offline = DeviceDebugBundle(hosts: hosts, port: 8181, bundleName: "main")
            let result = await offline.liveURL(for: url, session: session)
            assert(result == nil)
        }
    }

    static func checkServer(_ host: String, override: Int? = nil, origin: String, port: Int) {
        let server = MetroServer(host: host, port: override)!
        let url = server.bundleURL(entry: "app/index.watchos", dev: true)
        assert(url.absoluteString == origin + "/app/index.watchos.bundle?platform=watchos&dev=true&minify=false")
        let fromBundle = MetroServer(bundleURL: url)!
        assert(fromBundle.port == port)
        assert(fromBundle.logURL.absoluteString == origin + "/__watchos_log")
    }
}
