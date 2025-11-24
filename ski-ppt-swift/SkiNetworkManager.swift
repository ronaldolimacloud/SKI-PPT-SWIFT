import Foundation
import AWSPluginsCore
import Amplify
import AWSCognitoAuthPlugin
import AWSS3StoragePlugin
import AWSAPIPlugin
import UIKit // Needed for Device ID

class SkiNetworkManager {
    static let shared = SkiNetworkManager()
    
    // Create a unique ID for this specific phone so we don't block our own messages
    private let myDeviceId = UIDevice.current.identifierForVendor?.uuidString ?? UUID().uuidString
    
    // MARK: - Configuration
    func configure() {
        do {
            // 1. Load the Plugins
            try Amplify.add(plugin: AWSCognitoAuthPlugin())
            try Amplify.add(plugin: AWSS3StoragePlugin())
            try Amplify.add(plugin: AWSAPIPlugin())
            
            // 2. Configure Amplify
            try Amplify.configure(with: .amplifyOutputs)
            print("✅ Amplify Configured Successfully")
        } catch {
            print("❌ Amplify Config Failed: \(error)")
        }
    }
    
    // MARK: - 1. UPLOAD: Send Audio to S3
    func uploadAudio(fileURL: URL, duration: Double) async throws -> String {
        let key = "audio/msg_\(UUID().uuidString).m4a"
        
        do {
            let uploadTask = Amplify.Storage.uploadFile(
                path: .fromString(key),
                local: fileURL
            )
            let _ = try await uploadTask.value
            print("✅ S3 Upload Success: \(key)")
            
            // Create Database Record
            let message = PTTMessage(
                senderId: myDeviceId, // Uses real unique ID
                audioKey: key,
                channelId: "SkiCrew",
                duration: duration
            )
            
            let _ = try await Amplify.API.mutate(request: .create(message))
            print("✅ Signal Sent to AppSync")
            
            return key
            
        } catch {
            print("❌ Upload failed: \(error)")
            throw error
        }
    }
    
    // MARK: - 2. LISTEN: Subscribe to new Messages
    func subscribeToChannel(onMessageReceived: @escaping (String) -> Void) {
        
        print("🎧 Subscribing to SkiCrew channel...")
        let subscription = Amplify.API.subscribe(request: .subscription(of: PTTMessage.self, type: .onCreate))
        
        Task {
            do {
                for try await subscriptionEvent in subscription {
                    switch subscriptionEvent {
                    case .data(let subscriptionResult):
                        switch subscriptionResult {
                        case .success(let newMessage):
                            print("📡 New Message Signal: \(newMessage.audioKey)")
                            
                            // If the ID matches ours, we ignore it (don't hear yourself)
                            if newMessage.senderId != self.myDeviceId {
                                await downloadAndNotify(key: newMessage.audioKey, callback: onMessageReceived)
                            } else {
                                print("Ignoring our own message")
                            }
                            
                        case .failure(let error):
                            print("❌ Subscription Data Error: \(error)")
                        }
                        
                    case .connection(let state):
                        print("ℹ️ Subscription Connection State: \(state)")
                    }
                }
            } catch {
                print("❌ Subscription failed: \(error)")
            }
        }
    }
    
    // MARK: - 3. DOWNLOAD: Get Audio from S3
    private func downloadAndNotify(key: String, callback: @escaping (String) -> Void) async {
        let safeFileName = key.replacingOccurrences(of: "/", with: "_")
        let localURL = FileManager.default.temporaryDirectory.appendingPathComponent(safeFileName)
        
        do {
            let downloadTask = Amplify.Storage.downloadFile(
                path: .fromString(key),
                local: localURL
            )
            let _ = try await downloadTask.value
            
            print("✅ Audio Downloaded to: \(localURL.path)")
            callback(localURL.path)
        } catch {
            print("❌ Audio download failed: \(error)")
        }
    }
    
    // MARK: - 4. PUSH TOKEN: Upload Device Token
    func uploadPushToken(token: Data) async {
        let tokenString = token.map { String(format: "%02.2hhx", $0) }.joined()
        print("🚀 Uploading Push Token: \(tokenString)")
        
        let user = PTTUser(
            deviceId: myDeviceId,
            pushToken: tokenString
        )
        
        do {
            let _ = try await Amplify.API.mutate(request: .create(user))
            print("✅ Push Token Sent to AppSync")
        } catch {
            print("❌ Failed to upload push token: \(error)")
        }
    }
}
