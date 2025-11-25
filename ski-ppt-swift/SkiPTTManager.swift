//
//  SkiPTTManager.swift
//  ski-ppt-swift
//

import Foundation
import PushToTalk
import AVFoundation
import UIKit
import Combine
import AudioToolbox

// MARK: - LocalMessage model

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

// MARK: - Main PTT Manager

@MainActor
final class SkiPTTManager: NSObject, ObservableObject {
    
    static let shared = SkiPTTManager()
    
    // MARK: - PTT Channel
    
    private var channelManager: PTChannelManager?
    private let channelUUID = UUID(uuidString: "E621E1F8-C36C-495A-93FC-0C247A3E6E5F")!
    
    private let channelDescriptor = PTChannelDescriptor(
        name: "Hakuba Ski Crew",
        image: UIImage(named: "icon")
    )
    
    // MARK: - UI State
    
    @Published var isTransmitting = false
    @Published var isJoined = false
    @Published var statusMessage = "Initializing..."
    @Published var messages: [LocalMessage] = []
    @Published var userLabel: String
    @Published var currentSpeakerName: String?
    
    // MARK: - Identity
    
    /// Stable ID for this device (used as senderId to backend).
    private let senderId: String
    
    // MARK: - Live Streaming Audio
    
    /// Shared AVAudioEngine for capture + playback
    private let audioEngine = AVAudioEngine()
    
    /// Player node to play incoming audio (from remote skiers)
    private let playerNode = AVAudioPlayerNode()
    
    /// The hardware format we use for streaming
    private var streamingFormat: AVAudioFormat?
    
    /// Whether we currently have an input tap installed
    private var micTapInstalled = false
    
    /// Track if playerNode was attached already
    private var playerAttached = false
    
    /// WebSocket streaming client (Opus in/out)
    private let streamingClient = SkiStreamingClient.shared
    
    /// Work item to clear speaker name after a short delay
    private var speakerClearWorkItem: DispatchWorkItem?
    
    // MARK: - Fallback Recorder (S3/AppSync)
    
    private var fallbackRecorder: AVAudioRecorder?
    private var fallbackRecordingStartTime: Date?
    
    // MARK: - Init
    
    private override init() {
        let device = UIDevice.current
        self.userLabel = device.name
        self.senderId = device.identifierForVendor?.uuidString ?? UUID().uuidString
        
        super.init()
        
        configureAudioSession()
        setupChannelManager()
        subscribeToOfflineMessages()
        requestMicPermissionEarly()
        setupStreamingCallbacks()
    }
    
    private func requestMicPermissionEarly() {
        Task {
            _ = await MicrophonePermission.request()
        }
    }
    
    // MARK: - Audio Session
    
    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(
                .playAndRecord,
                mode: .voiceChat,
                options: [
                    .duckOthers,
                    .allowBluetoothHFP,
                    .defaultToSpeaker,
                    .allowAirPlay,
                    .interruptSpokenAudioAndMixWithOthers
                ]
            )
            // IMPORTANT: Do NOT setActive here; PTT will do that via didActivate
            print("🎚️ Audio Session configured for Ski PTT")
        } catch {
            print("❌ Audio session error: \(error)")
        }
    }
    
    // MARK: - PTT Channel Manager
    
    private func setupChannelManager() {
        Task { @MainActor in
            do {
                self.channelManager = try await PTChannelManager.channelManager(
                    delegate: self,
                    restorationDelegate: self
                )
                print("✅ PTChannelManager created successfully")
                statusMessage = "Joining Hakuba Crew..."
                self.joinSkiChannel()
            } catch {
                print("❌ PTT init failed: \(error)")
                statusMessage = "PTT unavailable"
            }
        }
    }
    
    // MARK: - Channel Actions
    
    func joinSkiChannel() {
        guard !isJoined else {
            print("ℹ️ Already joined, ignoring join request")
            return
        }
        
        channelManager?.requestJoinChannel(
            channelUUID: channelUUID,
        descriptor: channelDescriptor
        )
    }
    
    func leaveSkiChannel() {
        channelManager?.leaveChannel(channelUUID: channelUUID)
    }
    
    func startTalking() {
        guard isJoined else { return }
        channelManager?.requestBeginTransmitting(channelUUID: channelUUID)
    }
    
    func stopTalking() {
        channelManager?.stopTransmitting(channelUUID: channelUUID)
    }
    
    // MARK: - Streaming Setup (engine only, no mic tap yet)
    
    /// Configure the audio engine + player node once.
    private func setupStreamingIfNeeded() {
        // Only configure once
        if streamingFormat != nil && audioEngine.isRunning {
            return
        }
        
        let input = audioEngine.inputNode
        
        // Use the hardware format (usually 48k, 1ch, Float32)
        let format = input.outputFormat(forBus: 0)
        streamingFormat = format
        
        // Attach player node for incoming audio
        if !playerAttached {
            audioEngine.attach(playerNode)
            audioEngine.connect(
                playerNode,
                to: audioEngine.mainMixerNode,
                format: format
            )
            playerAttached = true
        }
        
        // Make sure there is no stale mic tap here.
        input.removeTap(onBus: 0)
        micTapInstalled = false
        
        do {
            if !audioEngine.isRunning {
                try audioEngine.start()
                print("✅ AudioEngine started for streaming (hw format \(format.sampleRate) Hz)")
            }
        } catch {
            print("❌ Failed to start AudioEngine for streaming: \(error)")
        }
    }
    
    /// Wire WebSocket → decoded Opus buffer → player node + speaker label.
    private func setupStreamingCallbacks() {
        streamingClient.onRemoteBufferReceived = { [weak self] speakerName, buffer in
            guard let self else { return }
            Task { @MainActor in
                if let name = speakerName {
                    self.updateCurrentSpeaker(name)
                }
                self.enqueueIncomingBuffer(buffer)
            }
        }
    }
    
    // MARK: - Mic Capture (Opus → WebSocket)
    
    /// Start microphone → Opus → WebSocket capture when PTT is live.
    private func startMicrophoneStreaming() {
        setupStreamingIfNeeded()
        guard let format = streamingFormat else {
            print("⚠️ No streamingFormat set yet; cannot start mic streaming")
            return
        }
        
        let input = audioEngine.inputNode
        
        // Remove any previous tap and install fresh one
        input.removeTap(onBus: 0)
        
        let frameDuration: TimeInterval = 0.02 // 20 ms frames
        let framesPerBuffer = AVAudioFrameCount(format.sampleRate * frameDuration)
        
        input.installTap(onBus: 0,
                         bufferSize: framesPerBuffer,
                         format: format) { [weak self] buffer, _ in
            guard let self else { return }
            
            guard let opusPacket = OpusCodec.shared.encode(buffer) else {
                return
            }
            
            self.streamingClient.sendAudioFrame(opusPacket)
        }
        
        micTapInstalled = true
        print("🎙️ Mic tap installed for live streaming")
    }
    
    /// Stop microphone capture when PTT stops transmitting.
    private func stopMicrophoneStreaming() {
        let input = audioEngine.inputNode
        input.removeTap(onBus: 0)
        micTapInstalled = false
        print("🛑 Mic tap removed")
    }
    
    // MARK: - Incoming Audio (Opus → PCM → speaker)
    
    /// Schedule a decoded Opus buffer into our player node.
    private func enqueueIncomingBuffer(_ buffer: AVAudioPCMBuffer) {
        print("🔊 [\(userLabel)] enqueueIncomingBuffer frames=\(buffer.frameLength)")
        setupStreamingIfNeeded()
        
        if !audioEngine.isRunning {
            try? audioEngine.start()
        }
        
        if !playerNode.isPlaying {
            playerNode.play()
        }
        
        playerNode.scheduleBuffer(buffer, completionHandler: nil)
    }
    
    // MARK: - Speaker tracking
    
    private func updateCurrentSpeaker(_ name: String) {
        print("👂 [\(userLabel)] setting currentSpeakerName = \(name)")
        currentSpeakerName = name
        
        // Clear after a short silence window
        speakerClearWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            // Only clear if we haven't switched to someone else
            if self?.currentSpeakerName == name {
                self?.currentSpeakerName = nil
            }
        }
        speakerClearWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: workItem)
    }
    
    // MARK: - Fallback Recording (S3/AppSync)
    
    private func startFallbackRecording() {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("fallback_\(UUID().uuidString).m4a")
        
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64_000
        ]
        
        do {
            fallbackRecorder = try AVAudioRecorder(url: url, settings: settings)
            fallbackRecorder?.record()
            fallbackRecordingStartTime = Date()
            print("🎙️ Fallback recording started")
        } catch {
            print("❌ Fallback recorder failed: \(error)")
        }
    }
    
    private func stopAndUploadFallback() {
        guard let recorder = fallbackRecorder, recorder.isRecording else { return }
        recorder.stop()
        fallbackRecorder = nil
        
        let url = recorder.url
        guard let start = fallbackRecordingStartTime else { return }
        let duration = Date().timeIntervalSince(start)
        
        Task {
            do {
                _ = try await SkiNetworkManager.shared.uploadAudio(
                    fileURL: url,
                    duration: duration
                )
                print("✅ Fallback message uploaded")
            } catch {
                print("❌ Fallback upload failed: \(error)")
            }
        }
    }
}

// MARK: - PTChannelManagerDelegate

extension SkiPTTManager: PTChannelManagerDelegate {
    
    func channelManager(_ channelManager: PTChannelManager,
                        didActivate audioSession: AVAudioSession) {
        print("✅ PTT Audio Session Activated")
        DispatchQueue.main.async {
            self.statusMessage = "Ready to Talk"
        }
        
        do {
            try audioSession.setCategory(
                .playAndRecord,
                mode: .voiceChat,
                options: [
                    .duckOthers,
                    .allowBluetoothHFP,
                    .defaultToSpeaker,
                    .allowAirPlay,
                    .interruptSpokenAudioAndMixWithOthers
                ]
            )
            try audioSession.setActive(true)
            
            setupStreamingIfNeeded()
        } catch {
            print("❌ Failed to configure/activate audio session in didActivate: \(error)")
        }
    }
    
    func channelManager(_ channelManager: PTChannelManager,
                        didDeactivate audioSession: AVAudioSession) {
        print("🛑 PTT Audio Session Deactivated")
        DispatchQueue.main.async {
            self.statusMessage = "PTT inactive"
            self.isTransmitting = false
            if self.currentSpeakerName == self.userLabel {
                self.currentSpeakerName = nil
            }
        }
        
        stopMicrophoneStreaming()
    }
    
    func channelManager(_ channelManager: PTChannelManager,
                        didJoinChannel channelUUID: UUID,
                        reason: PTChannelJoinReason) {
        DispatchQueue.main.async {
            self.isJoined = true
            self.statusMessage = "Live on Hakuba Crew"
        }
        print("✅ Joined channel")
        
        startStreamingForChannel()
        
        channelManager.setTransmissionMode(.fullDuplex,
                                           channelUUID: channelUUID) { error in
            if let error {
                print("❌ Failed to set full-duplex: \(error)")
            }
        }
    }
    
    func channelManager(_ channelManager: PTChannelManager,
                        didLeaveChannel channelUUID: UUID,
                        reason: PTChannelLeaveReason) {
        DispatchQueue.main.async {
            self.isJoined = false
            self.statusMessage = "Left channel"
            self.isTransmitting = false
            if self.currentSpeakerName == self.userLabel {
                self.currentSpeakerName = nil
            }
        }
        stopStreamingForChannel()
        stopMicrophoneStreaming()
    }
    
    func channelManager(_ channelManager: PTChannelManager,
                        failedToJoinChannel channelUUID: UUID,
                        error: Error) {
        DispatchQueue.main.async {
            self.statusMessage = "Join failed"
        }
        print("❌ Failed to join: \(error)")
    }
    
    func channelManager(_ channelManager: PTChannelManager,
                        failedToLeaveChannel channelUUID: UUID,
                        error: Error) {
        DispatchQueue.main.async {
            self.statusMessage = "Leave failed"
        }
        print("❌ Failed to leave: \(error)")
    }
    
    func channelManager(_ channelManager: PTChannelManager,
                        channelUUID: UUID,
                        didBeginTransmittingFrom source: PTChannelTransmitRequestSource) {
        DispatchQueue.main.async {
            self.isTransmitting = true
            self.statusMessage = "YOU'RE LIVE"
            self.currentSpeakerName = self.userLabel
        }
        
        startMicrophoneStreaming()
        // startFallbackRecording() // if you want S3/AppSync too
    }
    
    func channelManager(_ channelManager: PTChannelManager,
                        channelUUID: UUID,
                        didEndTransmittingFrom source: PTChannelTransmitRequestSource) {
        DispatchQueue.main.async {
            self.isTransmitting = false
            self.statusMessage = "Listening"
            if self.currentSpeakerName == self.userLabel {
                self.currentSpeakerName = nil
            }
        }
        
        stopMicrophoneStreaming()
        // stopAndUploadFallback()
    }
    
    func incomingPushResult(channelManager: PTChannelManager,
                            channelUUID: UUID,
                            pushPayload: [String : Any]) -> PTPushResult {
        let speakerName = pushPayload["activeSpeaker"] as? String ?? "Skier"
        
        let participant = PTParticipant(
            name: speakerName,
            image: UIImage(systemName: "mic.fill")
        )
        return .activeRemoteParticipant(participant)
    }
    
    func channelManager(_ channelManager: PTChannelManager,
                        receivedEphemeralPushToken pushToken: Data) {
        Task {
            await SkiNetworkManager.shared.uploadPushToken(token: pushToken)
        }
    }
    
    func channelManager(_ channelManager: PTChannelManager,
                        failedToBeginTransmittingInChannel channelUUID: UUID,
                        error: Error) {
        print("❌ Live TX start failed: \(error)")
    }
    
    func channelManager(_ channelManager: PTChannelManager,
                        failedToStopTransmittingInChannel channelUUID: UUID,
                        error: Error) {
        print("❌ Live TX stop failed: \(error)")
    }
    
    func incomingServiceUpdatePush(channelManager: PTChannelManager,
                                   channelUUID: UUID,
                                   pushPayload: [String : Any],
                                   isHighPriority: Bool,
                                   remainingHighPriorityBudget: Int,
                                   completion: @escaping () -> Void) {
        completion()
    }
}

// MARK: - PTChannelRestorationDelegate

extension SkiPTTManager: PTChannelRestorationDelegate {
    func channelDescriptor(restoredChannelUUID channelUUID: UUID) -> PTChannelDescriptor {
        return channelDescriptor
    }
}

// MARK: - Offline / Missed Message Handling + WebSocket helpers

extension SkiPTTManager {
    private func subscribeToOfflineMessages() {
        SkiNetworkManager.shared.subscribeToChannel { [weak self] localPath in
            guard let self else { return }
            let url = URL(fileURLWithPath: localPath)
            
            DispatchQueue.main.async {
                if UIApplication.shared.applicationState == .active {
                    let msg = LocalMessage(fileURL: url, timestamp: Date())
                    self.playMessage(msg)
                }
                
                let msg = LocalMessage(fileURL: url, timestamp: Date())
                self.messages.insert(msg, at: 0)
            }
        }
    }
    
    func playMessage(_ message: LocalMessage) {
        try? AVAudioSession.sharedInstance().setActive(true)
        let player = try? AVAudioPlayer(contentsOf: message.fileURL)
        player?.play()
    }
    
    // WebSocket connect helpers
    
    private func startStreamingForChannel() {
        let channelId = "HakubaSkiCrew"
        streamingClient.connect(
            channelId: channelId,
            senderId: senderId,
            displayName: userLabel
        )
    }
    
    private func stopStreamingForChannel() {
        streamingClient.disconnect()
    }
}
