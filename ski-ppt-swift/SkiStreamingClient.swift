//  SkiStreamingClient.swift
//  ski-ppt-swift

import Foundation

/// Thin WebSocket client for streaming audio frames.
/// Phase 2: We send raw PCM frames.
/// Later we can drop Opus encode/decode in front of this and keep this API the same.
final class SkiStreamingClient: NSObject, URLSessionWebSocketDelegate {

    static let shared = SkiStreamingClient()

    /// Called whenever we receive an audio frame from the backend.
    var onFrameReceived: ((Data) -> Void)?

    private var webSocketTask: URLSessionWebSocketTask?
    private var isConnected = false
    private var currentChannelId: String?
    private var currentSenderId: String?

    private lazy var urlSession: URLSession = {
        let config = URLSessionConfiguration.default
        return URLSession(configuration: config, delegate: self, delegateQueue: .main)
    }()

    private override init() {
        super.init()
    }

    /// Update this to your real AWS WebSocket URL.
    /// e.g. wss://xyz.execute-api.ap-northeast-1.amazonaws.com/prod
    private func makeURL(channelId: String, senderId: String) -> URL {
    var comps = URLComponents()
    comps.scheme = "wss"
    // 👇 ONLY the domain here, no "wss://" and no "/production/"
    comps.host   = "7e3gi85oj6.execute-api.ap-southeast-2.amazonaws.com"
    // 👇 Stage name becomes the path. Either "/production" or "/production/" is fine.
    comps.path   = "/production"

    comps.queryItems = [
        URLQueryItem(name: "channelId", value: channelId),
        URLQueryItem(name: "senderId",  value: senderId)
    ]

    guard let url = comps.url else {
        fatalError("Invalid WebSocket URL components: \(comps)")
    }
    return url
}

    func connect(channelId: String, senderId: String) {
        guard !isConnected else {
            print("ℹ️ WebSocket already connected")
            return
        }

        currentChannelId = channelId
        currentSenderId = senderId

        

        let url = makeURL(channelId: channelId, senderId: senderId)
        print("🌐 Connecting WebSocket to \(url)")
        webSocketTask = urlSession.webSocketTask(with: url)
        webSocketTask?.resume()
        isConnected = true

        listen()
    }

    func disconnect() {
        isConnected = false
        currentChannelId = nil
        currentSenderId = nil

        webSocketTask?.cancel(with: .normalClosure, reason: nil)
        webSocketTask = nil

        print("🛑 WebSocket disconnected")
    }

    /// Send one audio frame as base64-encoded JSON so API Gateway can route it.
func sendAudioFrame(_ data: Data) {
    guard isConnected, let task = webSocketTask else { return }

    // 1. Base64-encode the PCM/Opus bytes
    let base64 = data.base64EncodedString()

    // 2. Build the JSON payload that matches API Gateway’s expectations
    let payload: [String: Any] = [
        "action": "audio",                          // 👈 must match your route key
        "channelId": currentChannelId ?? "HakubaSkiCrew",
        "senderId": currentSenderId ?? UUID().uuidString,
        "data": base64
    ]

    // 3. Serialize to JSON string
    guard let jsonData = try? JSONSerialization.data(withJSONObject: payload),
          let jsonString = String(data: jsonData, encoding: .utf8) else {
        print("❌ Failed to encode audio JSON payload")
        return
    }

    // 4. Send as a TEXT WebSocket message
    let message = URLSessionWebSocketTask.Message.string(jsonString)

    task.send(message) { error in
        if let error = error {
            print("❌ WebSocket send error: \(error)")
        } else {
            print("📤 Sent audio frame (\(data.count) bytes)")
        }
    }
}

    // MARK: - Private

    private func listen() {
        guard let task = webSocketTask else { return }

        task.receive { [weak self] result in
            guard let self else { return }

            switch result {
            case .failure(let error):
                print("❌ WebSocket receive error: \(error)")
                self.isConnected = false

            case .success(let message):
                switch message {
                case .data(let data):
                    // Binary audio frame from server
                    self.onFrameReceived?(data)

                case .string(let text):
                    print("ℹ️ WebSocket text message: \(text)")
                }

                // Keep listening
                self.listen()
            }
        }
    }

    // MARK: - URLSessionWebSocketDelegate

    func urlSession(_ session: URLSession,
                    webSocketTask: URLSessionWebSocketTask,
                    didOpenWithProtocol protocol: String?) {
        print("✅ WebSocket connected")
    }

    func urlSession(_ session: URLSession,
                    webSocketTask: URLSessionWebSocketTask,
                    didCloseWith closeCode: URLSessionWebSocketTask.CloseCode,
                    reason: Data?) {
        print("🛑 WebSocket closed: \(closeCode)")
        isConnected = false
    }
}
