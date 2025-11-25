//  SkiStreamingClient.swift
//  ski-ppt-swift

import Foundation
import AVFoundation

/// Thin WebSocket client for streaming audio frames using Opus.
/// - Outgoing: base64-encoded Opus packets in JSON.
/// - Incoming: JSON with base64-encoded Opus packets, decoded to AVAudioPCMBuffer.
final class SkiStreamingClient: NSObject, URLSessionWebSocketDelegate {

    static let shared = SkiStreamingClient()

    /// Raw binary frame callback (legacy / debugging).
    var onFrameReceived: ((Data) -> Void)?
    /// Decoded PCM buffer callback (preferred).
    var onBufferReceived: ((AVAudioPCMBuffer) -> Void)?

    private var webSocketTask: URLSessionWebSocketTask?
    private(set) var isConnected = false

    private var currentChannelId: String?
    private var currentSenderId: String?
    private var currentDisplayName: String?

    private lazy var urlSession: URLSession = {
        let config = URLSessionConfiguration.default
        return URLSession(configuration: config, delegate: self, delegateQueue: .main)
    }()

    private override init() {
        super.init()
    }

    // MARK: - URL construction

    /// Update this to your real AWS WebSocket URL.
    /// e.g. wss://xyz.execute-api.ap-southeast-1.amazonaws.com/production
    private func makeURL(channelId: String, senderId: String) -> URL {
        var comps = URLComponents()
        comps.scheme = "wss"
        // 👇 ONLY the domain here, no "wss://" and no "/production/"
        comps.host   = "7e3gi85oj6.execute-api.ap-southeast-2.amazonaws.com"
        // 👇 Stage name becomes the path. Either "/production" or "/production/" is fine.
        comps.path   = "/production"
        comps.queryItems = [
            URLQueryItem(name: "channelId", value: channelId),
            URLQueryItem(name: "senderId", value: senderId)
        ]

        guard let url = comps.url else {
            fatalError("Invalid WebSocket URL components: \(comps)")
        }
        return url
    }

    // MARK: - Public API

    func connect(channelId: String, senderId: String, displayName: String) {
        guard !isConnected else {
            print("ℹ️ WebSocket already connected")
            return
        }

        currentChannelId = channelId
        currentSenderId = senderId
        currentDisplayName = displayName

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
        currentDisplayName = nil

        webSocketTask?.cancel(with: .goingAway, reason: nil)
        webSocketTask = nil
    }

    /// Send a single Opus packet (as Data) to the backend.
    func sendAudioFrame(_ opusPacket: Data) {
        guard isConnected,
              let channelId = currentChannelId,
              let senderId = currentSenderId else {
            return
        }

        let base64 = opusPacket.base64EncodedString()

        struct OutgoingPayload: Encodable {
            let action: String
            let channelId: String
            let senderId: String
            let displayName: String?
            let codec: String
            let data: String
        }

        let payload = OutgoingPayload(
            action: "audio",
            channelId: channelId,
            senderId: senderId,
            displayName: currentDisplayName,
            codec: "opus",
            data: base64
        )

        do {
            let jsonData = try JSONEncoder().encode(payload)
            if let jsonString = String(data: jsonData, encoding: .utf8) {
                webSocketTask?.send(.string(jsonString)) { error in
                    if let error {
                        print("❌ Failed to send WebSocket message: \(error)")
                    }
                }
            }
        } catch {
            print("❌ Failed to encode WebSocket payload: \(error)")
        }
    }

    // MARK: - Receive loop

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
                    // Some servers send JSON as a binary frame; try to decode as UTF-8 first.
                    if let text = String(data: data, encoding: .utf8) {
                        self.decodeIncomingJSON(Data(text.utf8))
                    } else {
                        // Fallback for raw binary frames (old PCM path, if ever used).
                        self.onFrameReceived?(data)
                    }

                case .string(let text):
                    self.decodeIncomingJSON(Data(text.utf8))
                }

                // Keep listening for next messages
                self.listen()
            }
        }
    }

    // MARK: - JSON decoding

    private struct IncomingAudioMessage: Decodable {
        let action: String
        let channelId: String?
        let senderId: String?
        let displayName: String?
        let codec: String?
        let data: String
    }

    private func decodeIncomingJSON(_ data: Data) {
        do {
            let msg = try JSONDecoder().decode(IncomingAudioMessage.self, from: data)

            guard msg.action == "audio" else {
                return
            }

            let codec = msg.codec?.lowercased() ?? "opus"
            guard codec == "opus" else {
                print("⚠️ Ignoring audio frame with unsupported codec: \(codec)")
                return
            }

            guard let audioData = Data(base64Encoded: msg.data) else {
                print("⚠️ Invalid base64 audio data")
                return
            }

            if let name = msg.displayName ?? msg.senderId {
                print("🔁 Remote Opus frame from: \(name), bytes=\(audioData.count)")
            } else {
                print("🔁 Remote Opus frame, bytes=\(audioData.count)")
            }

            guard let pcmBuffer = OpusCodec.shared.decode(audioData) else {
                print("⚠️ Failed to decode Opus frame")
                return
            }

            onBufferReceived?(pcmBuffer)

        } catch {
            print("⚠️ Failed to decode incoming JSON: \(error)")
        }
    }

    // MARK: - URLSessionWebSocketDelegate

    func urlSession(_ session: URLSession,
                    webSocketTask: URLSessionWebSocketTask,
                    didOpenWithProtocol `protocol`: String?) {
        print("✅ WebSocket connected")
        isConnected = true
    }

    func urlSession(_ session: URLSession,
                    webSocketTask: URLSessionWebSocketTask,
                    didCloseWith closeCode: URLSessionWebSocketTask.CloseCode,
                    reason: Data?) {
        print("🛑 WebSocket closed: \(closeCode)")
        isConnected = false
    }
}
