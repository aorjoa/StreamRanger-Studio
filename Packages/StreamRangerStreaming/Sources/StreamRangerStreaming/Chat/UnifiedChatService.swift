import Foundation
import StreamRangerCore

public protocol ChatPlatformAdapter: Sendable {
    var platform: ChatPlatform { get }
    func start(onMessage: @escaping @Sendable (UnifiedChatMessage) -> Void) async
    func stop() async
}

/// Kick public chatroom WebSocket adapter (Pusher protocol) — gathers live Kick chat directly.
public actor KickChatAdapter: ChatPlatformAdapter {
    public nonisolated let platform: ChatPlatform = .kick
    private let chatroomID: String
    private var webSocketTask: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?

    public init(chatroomID: String) {
        self.chatroomID = chatroomID
    }

    public func start(onMessage: @escaping @Sendable (UnifiedChatMessage) -> Void) async {
        await stop()
        guard let url = URL(string: "wss://ws-us2.pusher.com/app/32cbd69e4b950bf97679?protocol=7&client=js&version=8.4.0&flash=false") else {
            return
        }
        let task = URLSession.shared.webSocketTask(with: url)
        self.webSocketTask = task
        task.resume()

        let subscribeJSON = "{\"event\":\"pusher:subscribe\",\"data\":{\"auth\":\"\",\"channel\":\"chatrooms.\(chatroomID).v2\"}}"
        try? await task.send(.string(subscribeJSON))

        receiveTask = Task {
            while !Task.isCancelled {
                do {
                    let message = try await task.receive()
                    if case .string(let rawText) = message,
                       let parsed = Self.parsePusherMessage(rawText) {
                        onMessage(parsed)
                    }
                } catch {
                    break
                }
            }
        }
    }

    public func stop() async {
        receiveTask?.cancel()
        receiveTask = nil
        webSocketTask?.cancel(with: .normalClosure, reason: nil)
        webSocketTask = nil
    }

    public static func parsePusherMessage(_ rawJSON: String) -> UnifiedChatMessage? {
        guard let data = rawJSON.data(using: .utf8),
              let envelope = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let event = envelope["event"] as? String,
              event.contains("ChatMessageEvent"),
              let innerString = envelope["data"] as? String,
              let innerData = innerString.data(using: .utf8),
              let payload = try? JSONSerialization.jsonObject(with: innerData) as? [String: Any],
              let content = payload["content"] as? String else {
            return nil
        }

        let sender = payload["sender"] as? [String: Any]
        let author = sender?["username"] as? String ?? "Kick Viewer"
        let extID = payload["id"] as? String ?? UUID().uuidString

        return UnifiedChatMessage(
            externalID: extID,
            platform: .kick,
            authorName: author,
            text: content
        )
    }
}

/// YouTube Live Chat API poller (requires Live Chat ID + API key or OAuth bearer token).
public actor YouTubeChatAdapter: ChatPlatformAdapter {
    public nonisolated let platform: ChatPlatform = .youtube
    private let liveChatID: String
    private let apiKey: String
    private var pollTask: Task<Void, Never>?
    private var nextPageToken: String?

    public init(liveChatID: String, apiKey: String) {
        self.liveChatID = liveChatID
        self.apiKey = apiKey
    }

    public func start(onMessage: @escaping @Sendable (UnifiedChatMessage) -> Void) async {
        await stop()
        guard !liveChatID.isEmpty, !apiKey.isEmpty else { return }

        pollTask = Task {
            while !Task.isCancelled {
                var components = URLComponents(string: "https://www.googleapis.com/youtube/v3/liveChat/messages")
                var items = [
                    URLQueryItem(name: "liveChatId", value: liveChatID),
                    URLQueryItem(name: "part", value: "snippet,authorDetails"),
                    URLQueryItem(name: "key", value: apiKey)
                ]
                if let token = self.nextPageToken {
                    items.append(URLQueryItem(name: "pageToken", value: token))
                }
                components?.queryItems = items

                var sleepMs: UInt64 = 4_000
                if let url = components?.url,
                   let (data, _) = try? await URLSession.shared.data(from: url),
                   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    self.nextPageToken = json["nextPageToken"] as? String
                    if let interval = json["pollingIntervalMillis"] as? UInt64 {
                        sleepMs = max(2_000, interval)
                    }
                    if let list = json["items"] as? [[String: Any]] {
                        for item in list {
                            let id = item["id"] as? String ?? UUID().uuidString
                            let snippet = item["snippet"] as? [String: Any]
                            let author = item["authorDetails"] as? [String: Any]
                            let text = snippet?["displayMessage"] as? String ?? ""
                            let name = author?["displayName"] as? String ?? "YouTube Viewer"
                            if !text.isEmpty {
                                onMessage(UnifiedChatMessage(externalID: id, platform: .youtube, authorName: name, text: text))
                            }
                        }
                    }
                }
                try? await Task.sleep(nanoseconds: sleepMs * 1_000_000)
            }
        }
    }

    public func stop() async {
        pollTask?.cancel()
        pollTask = nil
    }
}

/// Built-in Studio Chat Simulator so hosts can test multi-platform comments, on-screen pinning,
/// and live engagement offline before going live.
public actor SimulatedChatAdapter: ChatPlatformAdapter {
    public nonisolated let platform: ChatPlatform = .simulated
    private var timerTask: Task<Void, Never>?
    private let sampleMessages: [(ChatPlatform, String, String)] = [
        (.youtube, "demo_chai", "ภาพคมชัดมากครับ ไลฟ์ลื่นสุดๆ"),
        (.youtube, "demo_pleng", "หูแมวกับซากุระน่ารักมากเลย <3"),
        (.youtube, "demo_tonkhao", "กดเสียงตึ่งโป๊ะให้หน่อยครับ 5555"),
        (.youtube, "demo_breeze", "เสียงไมค์ใสกิ๊ง ไม่กระตุกเลย XD"),
        (.kick, "demo_momo", "ลองสลับเป็นแนวตั้ง 9:16 ให้ดูหน่อย"),
        (.youtube, "demo_natt", "ชอบแชทลอยแบบโปร่งใส อ่านง่ายมาก!"),
        (.youtube, "demo_kwan", "5555555 สตูดิโอนี้ครบเครื่องจริงๆ"),
        (.youtube, "demo_alex", "Audio quality sounds crystal clear! Love the studio vibe"),
        (.kick, "demo_pixel", "Metal 60fps transitions look super clean!"),
        (.linkedin, "demo_maya", "Recording 4K multi-track locally at the same time is awesome")
    ]
    private var index = 0

    public init() {}

    public func start(onMessage: @escaping @Sendable (UnifiedChatMessage) -> Void) async {
        await stop()
        timerTask = Task {
            while !Task.isCancelled {
                let sample = self.nextSample()
                onMessage(UnifiedChatMessage(platform: sample.0, authorName: sample.1, authorHandle: sample.1, text: sample.2))
                try? await Task.sleep(nanoseconds: 2_600_000_000)
            }
        }
    }

    public func stop() async {
        timerTask?.cancel()
        timerTask = nil
    }

    private func nextSample() -> (ChatPlatform, String, String) {
        let item = sampleMessages[index % sampleMessages.count]
        index += 1
        return item
    }
}

/// Aggregates chat feeds from YouTube, LinkedIn, Kick, and Simulated Studio Chat into one
/// deduplicated chronological stream.
public actor UnifiedChatService {
    private var adapters: [UUID: any ChatPlatformAdapter] = [:]
    private var seenExternalIDs: Set<String> = []
    private var messages: [UnifiedChatMessage] = []
    private var onMessagesChanged: (@Sendable ([UnifiedChatMessage]) -> Void)?

    public init() {}

    public func setObserver(_ observer: (@Sendable ([UnifiedChatMessage]) -> Void)?) {
        onMessagesChanged = observer
    }

    @discardableResult
    public func attachAdapter(_ adapter: any ChatPlatformAdapter) async -> UUID {
        let id = UUID()
        adapters[id] = adapter
        await adapter.start { [weak self] message in
            Task {
                await self?.ingest(message)
            }
        }
        return id
    }

    public func detachAdapter(id: UUID) async {
        if let adapter = adapters.removeValue(forKey: id) {
            await adapter.stop()
        }
    }

    public func stopAll() async {
        let current = Array(adapters.values)
        adapters.removeAll()
        for adapter in current {
            await adapter.stop()
        }
    }

    public func ingest(_ message: UnifiedChatMessage) {
        let key = "\(message.platform.rawValue):\(message.externalID)"
        guard !seenExternalIDs.contains(key) else { return }
        seenExternalIDs.insert(key)
        messages.append(message)
        if messages.count > 400 {
            messages.removeFirst(messages.count - 400)
        }
        onMessagesChanged?(messages)
    }

    public func allMessages() -> [UnifiedChatMessage] {
        messages
    }

    public func clear() {
        seenExternalIDs.removeAll()
        messages.removeAll()
        onMessagesChanged?([])
    }
}
