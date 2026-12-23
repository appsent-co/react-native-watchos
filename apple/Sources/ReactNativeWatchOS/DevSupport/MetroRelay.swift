#if DEBUG
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if os(watchOS)
import WatchConnectivity
#endif

/// The paired phone chooses its own Metro origin. Only the first reply to a
/// bundle request includes a URL. Later requests carry a cursor or chunk token.
@MainActor
struct MetroRelay {
    typealias Message = [String: Any]
    static let key = "__rnw_metro_v1"
    let send: (Message) async throws -> Message

    struct Response {
        let status: Int
        let body: Data
        let url: URL?
    }

    private func exchange(_ message: Message) async throws -> Message {
        try Task.checkCancellation()
        let reply = try await send(message)
        try Task.checkCancellation()
        if let error = reply["error"] as? String {
            throw NSError(domain: "ReactNativeWatchOS.MetroRelay", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: error])
        }
        return reply
    }

    func request(_ operation: String, _ parameters: Message) async throws -> Response {
        var message = parameters
        message[Self.key] = operation
        let first = try await exchange(message)
        guard let status = first["status"] as? Int,
              let size = first["length"] as? Int, size <= 16 * 1024 * 1024,
              var body = first["data"] as? Data, body.count <= size else {
            throw URLError(.badServerResponse)
        }
        while body.count < size {
            guard let token = first["token"] as? String else { throw URLError(.badServerResponse) }
            let next = try await exchange([Self.key: "chunk", "token": token, "offset": body.count])
            guard next["offset"] as? Int == body.count, let data = next["data"] as? Data,
                  !data.isEmpty, data.count <= size - body.count else {
                throw URLError(.badServerResponse)
            }
            body.append(data)
        }
        if first["compressed"] as? Bool == true {
#if canImport(Darwin)
            body = try (body as NSData).decompressed(using: .lzfse) as Data
#else
            throw URLError(.cannotDecodeContentData)
#endif
        }
        return Response(status: status, body: body, url: (first["url"] as? String).flatMap(URL.init(string:)))
    }

    func postLog(_ body: Data) {
        guard body.count <= 40 * 1024 else {
            NSLog("[watchOS] Log too large for WatchConnectivity: %@", String(decoding: body, as: UTF8.self))
            return
        }
        Task { _ = try? await send([Self.key: "log", "body": body]) }
    }

    /// One outstanding poll. If delivery is interrupted, ask for the same
    /// cursor again so a save made during the interruption is replayed.
    func poll(entry: String, update: (Message) -> Void, reload: () -> Void) async {
        var query: Message = ["entry": entry]
        var delay: UInt64 = 500_000_000
        while !Task.isCancelled {
            do {
                let response = try await request("refresh", query)
                if response.status == 410 {
                    reload()
                    return
                }
                guard response.status == 200,
                      let batch = try JSONSerialization.jsonObject(with: response.body) as? Message,
                      let id = batch["id"] as? String, let cursor = batch["cursor"] as? Int,
                      let messages = batch["messages"] as? [Message] else {
                    NSLog("[watchOS] Fast Refresh unavailable. Check withWatchosMetro and reload.")
                    return
                }
                delay = 500_000_000
                query = ["id": id, "after": cursor]
                if !messages.isEmpty { update(batch) }
            } catch {
                try? await Task.sleep(nanoseconds: delay)
                delay = min(delay * 2, 10_000_000_000)
            }
        }
    }
}

#if os(watchOS)
@MainActor
private final class RelayDelegate: NSObject, WCSessionDelegate {
    static let shared = RelayDelegate()
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState,
                             error: Error?) {}
}

extension MetroRelay {
    static func load(entry: String) async -> (MetroRelay, Response)? {
        do {
            let relay = try await connect()
            return (relay, try await relay.request("bundle", ["entry": entry]))
        } catch {
            if !Task.isCancelled {
                NSLog("[watchOS] Metro via iPhone unavailable: %@", error.localizedDescription)
            }
            return nil
        }
    }

    private static func connect() async throws -> MetroRelay {
        guard WCSession.isSupported() else { throw URLError(.notConnectedToInternet) }
        let session = WCSession.default
        // The JS module can take over as delegate at any time. Replies to
        // outbound messages are delivered to their individual reply handlers.
        if session.delegate == nil { session.delegate = RelayDelegate.shared }
        if session.activationState != .activated { session.activate() }
        for _ in 0..<20 {
            if session.activationState == .activated && session.isReachable &&
                session.isCompanionAppInstalled { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        guard session.activationState == .activated, session.isCompanionAppInstalled,
              session.isReachable else { throw URLError(.notConnectedToInternet) }
        return MetroRelay { message in
            guard session.isReachable else { throw URLError(.networkConnectionLost) }
            // An older companion might ignore this protocol. Bound each wait
            // and let cancellation or late replies safely finish the stream.
            let replies = AsyncThrowingStream<Message, Error> { continuation in
                let timeout = Task {
                    try await Task.sleep(nanoseconds: 18_000_000_000)
                    continuation.finish(throwing: URLError(.timedOut))
                }
                continuation.onTermination = { _ in timeout.cancel() }
                session.sendMessage(message, replyHandler: { reply in
                    continuation.yield(reply)
                    continuation.finish()
                }, errorHandler: { error in
                    continuation.finish(throwing: error)
                })
            }
            for try await reply in replies { return reply }
            throw CancellationError()
        }
    }
}
#endif
#endif
