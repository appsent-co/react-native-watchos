import Foundation

/// The HTTP(S) origin shared by the bundle, console, and JS dev support.
struct MetroServer {
    private let origin: URLComponents
    let scheme: String
    let host: String
    let port: Int

    /// Bare hosts use Metro's port. A URL without a port uses the scheme default.
    init?(host: String, port: Int? = nil) {
        var address = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let isURL = address.contains("://")
        if !isURL {
            // URLComponents expects brackets around IPv6 literals.
            if !address.hasPrefix("["), address.filter({ $0 == ":" }).count > 1 {
                address = "[\(address)]"
            }
            address = "http://\(address)"
        }
        guard let parts = URLComponents(string: address) else { return nil }
        self.init(parts, port: port ?? parts.port ?? (isURL ? nil : 8081))
    }

    init?(bundleURL: URL) {
        guard let parts = URLComponents(url: bundleURL, resolvingAgainstBaseURL: false) else {
            return nil
        }
        self.init(parts, port: parts.port)
    }

    private init?(_ parts: URLComponents, port: Int?) {
        guard let scheme = parts.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = parts.host, !host.isEmpty else { return nil }
        let defaultPort = scheme == "https" ? 443 : 80
        let port = port ?? defaultPort
        guard (1...65535).contains(port) else { return nil }

        var origin = URLComponents()
        origin.scheme = scheme
        origin.host = host
        origin.port = port == defaultPort ? nil : port
        guard origin.url != nil else { return nil }
        self.origin = origin
        self.scheme = scheme
        self.host = host
        self.port = port
    }

    func bundleURL(entry: String, dev: Bool) -> URL {
        var parts = origin
        parts.path = "/\(entry).bundle"
        parts.queryItems = [
            URLQueryItem(name: "platform", value: "watchos"),
            URLQueryItem(name: "dev", value: dev ? "true" : "false"),
            URLQueryItem(name: "minify", value: dev ? "false" : "true"),
        ]
        return parts.url!
    }

    var logURL: URL {
        var parts = origin
        parts.path = "/__watchos_log"
        return parts.url!
    }
}
