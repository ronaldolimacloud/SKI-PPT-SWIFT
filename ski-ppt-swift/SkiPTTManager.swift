import Foundation
import PushToTalk
import AVFoundation
import UIKit
import Combine

// 1. Local model for the UI
struct LocalMessage: Identifiable {
    let id = UUID()
    let fileURL: URL
    let timestamp: Date
    var duration: TimeInterval = 0.0
    
    var timeString: String {
        let formatter = DateFormatter()
        formatter.timeStyle = .medium
        return formatter.string(from: timestamp)
    }
}

class SkiPTTManager: NSObject, ObservableObject {
    
    static let shared = SkiPTTManager()
    
    private var channelManager: PTChannelManager?
    // You should eventually replace this UUID with one generated from your backend or constant
    private let channelUUID = UUID(uuidString: "E621E1F8-C36C-495A-93FC-0C247A3E6E5F")!
    
    // Audio Tools
    private var audioRecorder: AVAudioRecorder?
    private var audioPlayer: AVAudioPlayer?
    
    // UI State
    @Published var isTransmitting = false
    @Published var isJoined = false
    @Published var statusMessage = "Ready to Ski"
    
    // Local list of messages for the UI
    @Published var messages: [LocalMessage] = []
    
    override init() {
        super.init()
        setupChannelManager()
        subscribeToNetworkMessages()
    }
    
    private func setupChannelManager() {
        Task {
            do {
                self.channelManager = try await PTChannelManager.channelManager(
                    delegate: self,
                    restorationDelegate: self
                )
                print("PTChannelManager ready")
            } catch {
                print("Failed to set up channel manager: \(error)")
            }
        }
    }
    
    // MARK: - User Actions
    func joinSkiChannel() {
        // Request Mic Permission first
        AVAudioSession.sharedInstance().requestRecordPermission { allowed in
            if !allowed { print("Microphone permission denied") }
        }
        
        // Use the custom icon from Assets
        let icon = UIImage(named: "icon")
        let descriptor = PTChannelDescriptor(name: "Ski Crew", image: icon)
        channelManager?.requestJoinChannel(channelUUID: channelUUID, descriptor: descriptor)
    }
    
    func leaveSkiChannel() {
        channelManager?.leaveChannel(channelUUID: channelUUID)
    }
    
    func startTalking() {
        channelManager?.requestBeginTransmitting(channelUUID: channelUUID)
    }
    
    func stopTalking() {
        channelManager?.stopTransmitting(channelUUID: channelUUID)
    }
    
    // MARK: - Playback Logic
    func playMessage(_ message: LocalMessage) {
        do {
            // Force audio to the Loud Speaker
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)
            
            // Setup Player
            audioPlayer = try AVAudioPlayer(contentsOf: message.fileURL)
            audioPlayer?.volume = 1.0
            audioPlayer?.prepareToPlay()
            audioPlayer?.play()
            
            print("Playing message: \(message.fileURL.lastPathComponent)")
        } catch {
            print("Failed to play audio: \(error)")
        }
    }
    
    // MARK: - Internal Recording Logic
    private func startRecording() {
        let fileName = "ski_msg_\(Date().timeIntervalSince1970).m4a"
        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        
        // Settings for voice quality
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 12000,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue
        ]
        
        do {
            audioRecorder = try AVAudioRecorder(url: fileURL, settings: settings)
            audioRecorder?.record()
            print("Recording started: \(fileURL.absoluteString)")
        } catch {
            print("Failed to start recording: \(error)")
        }
    }
    
    private func stopRecording() {
        guard let recorder = audioRecorder else { return }
        
        let duration = recorder.currentTime
        recorder.stop()
        let url = recorder.url
        
        let newMessage = LocalMessage(fileURL: url, timestamp: Date(), duration: duration)
        
        DispatchQueue.main.async {
            self.messages.insert(newMessage, at: 0)
            print("Recording saved locally. Duration: \(duration)s")
        }
        
        audioRecorder = nil
        
        // Upload to Network
        Task {
            do {
                // FIX: Added "_ =" to silence the unused result warning
                let _ = try await SkiNetworkManager.shared.uploadAudio(fileURL: url, duration: duration)
            } catch {
                print("Failed to upload: \(error)")
            }
        }
    }
    
    // MARK: - Network Subscription
    private func subscribeToNetworkMessages() {
        SkiNetworkManager.shared.subscribeToChannel { [weak self] localPath in
            DispatchQueue.main.async {
                print("Playing Incoming Network Audio: \(localPath)")
                let url = URL(fileURLWithPath: localPath)
                
                // Create a temporary message struct to play it immediately
                let msg = LocalMessage(fileURL: url, timestamp: Date(), duration: 0)
                
                // Add to list so you can see it in history
                self?.messages.insert(msg, at: 0)
                
                // Auto-play the incoming message (It's a Walkie Talkie!)
                self?.playMessage(msg)
            }
        }
    }
}

// MARK: - PTChannelManagerDelegate
extension SkiPTTManager: PTChannelManagerDelegate {
    
    func channelManager(_ channelManager: PTChannelManager, didJoinChannel channelUUID: UUID, reason: PTChannelJoinReason) {
        print("Joined channel with UUID: \(channelUUID)")
        DispatchQueue.main.async { self.isJoined = true; self.statusMessage = "Joined Ski Crew" }
    }
    
    func channelManager(_ channelManager: PTChannelManager, didLeaveChannel channelUUID: UUID, reason: PTChannelLeaveReason) {
        print("Left channel with UUID: \(channelUUID)")
        DispatchQueue.main.async { self.isJoined = false; self.statusMessage = "Disconnected" }
    }
    
    func channelManager(_ channelManager: PTChannelManager, channelUUID: UUID, didBeginTransmittingFrom source: PTChannelTransmitRequestSource) {
        print("Transmission Started - Waiting for Audio Session")
        DispatchQueue.main.async { self.isTransmitting = true }
    }
    
    func channelManager(_ channelManager: PTChannelManager, channelUUID: UUID, didEndTransmittingFrom source: PTChannelTransmitRequestSource) {
        print("Transmission Ended")
        DispatchQueue.main.async { self.isTransmitting = false }
        stopRecording()
    }
    
    func channelManager(_ channelManager: PTChannelManager, failedToJoinChannel channelUUID: UUID, error: Error) {
        let error = error as NSError
        if error.domain == PTChannelError.errorDomain, error.code == PTChannelError.channelLimitReached.rawValue {
             print("The user has already joined a channel")
        } else {
             print("Failed to join: \(error)")
        }
    }
    
    func channelManager(_ channelManager: PTChannelManager, failedToLeaveChannel channelUUID: UUID, error: Error) {
        print("Failed to leave: \(error)")
    }
    
    func channelManager(_ channelManager: PTChannelManager, receivedEphemeralPushToken pushToken: Data) {
        print("Received Push Token")
        // Upload this token to your backend
        Task {
            await SkiNetworkManager.shared.uploadPushToken(token: pushToken)
        }
    }
    
    func incomingPushResult(channelManager: PTChannelManager, channelUUID: UUID, pushPayload: [String : Any]) -> PTPushResult {
        let participant = PTParticipant(name: "Ski Buddy", image: UIImage(systemName: "person.fill"))
        return .activeRemoteParticipant(participant)
    }
    
    func incomingServiceUpdatePush(channelManager: PTChannelManager, channelUUID: UUID, pushPayload: [String : Any], isHighPriority: Bool, remainingHighPriorityBudget: Int, completion: @escaping () -> Void) {
        completion()
    }
    
    // IMPORTANT: Microphone Activation
    func channelManager(_ channelManager: PTChannelManager, didActivate audioSession: AVAudioSession) {
        print("Audio Session Activated - MIC IS LIVE")
        do {
            // Use .allowBluetoothHFP (hands-free profile); .allowBluetooth is deprecated
            try audioSession.setCategory(
                .playAndRecord,
                mode: .voiceChat,
                options: [.duckOthers, .allowBluetoothHFP]
            )
            try audioSession.setActive(true)
        } catch {
            print("Failed to configure audio session: \(error)")
        }
        startRecording()
    }
    
    func channelManager(_ channelManager: PTChannelManager, didDeactivate audioSession: AVAudioSession) {
        print("Audio Session Deactivated")
    }
    
    func channelManager(_ channelManager: PTChannelManager, failedToBeginTransmittingInChannel channelUUID: UUID, error: Error) {
        print("Failed to begin transmitting: \(error)")
    }
    
    func channelManager(_ channelManager: PTChannelManager, failedToStopTransmittingInChannel channelUUID: UUID, error: Error) {
        print("Failed to stop transmitting: \(error)")
    }
}

// MARK: - Restoration Delegate
extension SkiPTTManager: PTChannelRestorationDelegate {
    func channelDescriptor(restoredChannelUUID channelUUID: UUID) -> PTChannelDescriptor {
        return PTChannelDescriptor(name: "Ski Crew", image: UIImage(named: "icon"))
    }
}
