import Amplify
import Foundation

// FIX: Added '@unchecked Sendable'
// This tells Xcode: "Trust me, I will handle the threading, stop checking this struct."
public struct PTTMessage: Model, Codable, @unchecked Sendable {
    public let id: String
    public var senderId: String
    public var audioKey: String
    public var channelId: String
    public var duration: Double?
    public var createdAt: Temporal.DateTime?
    public var updatedAt: Temporal.DateTime?
    
    public enum CodingKeys: String, CodingKey {
        case id
        case senderId
        case audioKey
        case channelId
        case duration
        case createdAt
        case updatedAt
    }

    // Provide an explicit nonisolated Decodable conformance to avoid main-actor isolation
    public nonisolated init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.senderId = try container.decode(String.self, forKey: .senderId)
        self.audioKey = try container.decode(String.self, forKey: .audioKey)
        self.channelId = try container.decode(String.self, forKey: .channelId)
        self.duration = try container.decodeIfPresent(Double.self, forKey: .duration)
        self.createdAt = try container.decodeIfPresent(Temporal.DateTime.self, forKey: .createdAt)
        self.updatedAt = try container.decodeIfPresent(Temporal.DateTime.self, forKey: .updatedAt)
    }

    // Provide an explicit nonisolated Encodable conformance as well
    public nonisolated func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(senderId, forKey: .senderId)
        try container.encode(audioKey, forKey: .audioKey)
        try container.encode(channelId, forKey: .channelId)
        try container.encodeIfPresent(duration, forKey: .duration)
        try container.encodeIfPresent(createdAt, forKey: .createdAt)
        try container.encodeIfPresent(updatedAt, forKey: .updatedAt)
    }
    
    public init(id: String = UUID().uuidString,
                senderId: String,
                audioKey: String,
                channelId: String,
                duration: Double? = nil) {
        self.id = id
        self.senderId = senderId
        self.audioKey = audioKey
        self.channelId = channelId
        self.duration = duration
    }
}

public struct PTTUser: Model, Codable, @unchecked Sendable {
    public let id: String
    public var deviceId: String
    public var pushToken: String
    public var createdAt: Temporal.DateTime?
    public var updatedAt: Temporal.DateTime?
    
    public enum CodingKeys: String, CodingKey {
        case id
        case deviceId
        case pushToken
        case createdAt
        case updatedAt
    }

    public nonisolated init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.deviceId = try container.decode(String.self, forKey: .deviceId)
        self.pushToken = try container.decode(String.self, forKey: .pushToken)
        self.createdAt = try container.decodeIfPresent(Temporal.DateTime.self, forKey: .createdAt)
        self.updatedAt = try container.decodeIfPresent(Temporal.DateTime.self, forKey: .updatedAt)
    }

    public nonisolated func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(deviceId, forKey: .deviceId)
        try container.encode(pushToken, forKey: .pushToken)
        try container.encodeIfPresent(createdAt, forKey: .createdAt)
        try container.encodeIfPresent(updatedAt, forKey: .updatedAt)
    }
    
    public init(id: String = UUID().uuidString,
                deviceId: String,
                pushToken: String) {
        self.id = id
        self.deviceId = deviceId
        self.pushToken = pushToken
    }
}
