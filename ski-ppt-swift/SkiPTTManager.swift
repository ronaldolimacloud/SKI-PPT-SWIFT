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

@MainActor
final class SkiPTTManager: NSObject, ObservableObject {
    static let shared = SkiPTTManager()
    
    private var channelManager: PTChannelManager?
    private let channelUUID = UUID(uuidString: "E621E1F8-C36C-495A-93FC-0C247A3E6E5F")!

    private let channelDescriptor = PTChannelDescriptor(
        name: "Hakuba Ski Crew",
        image: UIImage(named: "icon")
    )
    
    @Published var isTransmitting = false
    @Published var isJoined = false
    @Published var statusMessage = "Initializing..."
    @Published var messages: [LocalMessage] = []

    // MARK: - Live Streaming Audio (Phase 1)

    /// Shared AVAudioEngine for capture + playback
    private let audioEngine = AVAudioEngine()

    /// Player node to play incoming audio (from remote skiers in future)
    private let playerNode = AVAudioPlayerNode()

    /// The format we use for streaming – 16 kHz mono, float32
    private var streamingFormat: AVAudioFormat?

    /// Simple streaming client (loopback for now)
    private let streamingClient = SkiStreamingClient.shared


    
    private var fallbackRecorder: AVAudioRecorder?
    private var fallbackRecordingStartTime: Date?

    
    
    private override init() {
        super.init()
        // Note: PTT framework manages its own AudioSession, but we configure defaults here
        configureAudioSession()
        setupChannelManager()
        subscribeToOfflineMessages()
        requestMicPermissionEarly()
    }
    
    private func requestMicPermissionEarly() {
        Task { await MicrophonePermission.request() }
    }
    
    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord,
                                   mode: .voiceChat,
                                   options: [.duckOthers,
                                             .allowBluetoothHFP,
                                             .defaultToSpeaker,
                                             .allowAirPlay,
                                             .interruptSpokenAudioAndMixWithOthers])
            // Do not activate here; PTT framework activates it for us in didActivate
            print("Audio Session configured for Ski PTT")
        } catch {
            print("Audio session error: \(error)")
        }
    }
    
    private func setupChannelManager() {
        Task { @MainActor in
            do {
                self.channelManager = try await PTChannelManager.channelManager(
                    delegate: self,
                    restorationDelegate: self
                )
                print("PTChannelManager created successfully")
                statusMessage = "Joining Hakuba Crew..."
                self.joinSkiChannel()
            } catch {
                print("PTT init failed: \(error)")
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


    // MARK: - Streaming Audio Setup (Phase 1)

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
    if !audioEngine.attachedNodes.contains(playerNode) {
        audioEngine.attach(playerNode)
        audioEngine.connect(playerNode,
                            to: audioEngine.mainMixerNode,
                            format: format)
    }

    // Remove any previous taps
    input.removeTap(onBus: 0)

    // ~20 ms of audio at the hardware sample rate
    let bufferDuration: Double = 0.02
    let framesPerBuffer = AVAudioFrameCount(format.sampleRate * bufferDuration)

    input.installTap(onBus: 0,
                 bufferSize: framesPerBuffer,
                 format: format) { [weak self] buffer, _ in
    guard let self else { return }

    print("🎤 Captured \(buffer.frameLength) frames")

    guard let data = self.pcmData(from: buffer, format: format) else { return }
        self.streamingClient.sendAudioFrame(data)
}

    streamingClient.onFrameReceived = { [weak self] data in
        guard let self else { return }
        print("🔁 Remote frame received, bytes=\(data.count)")
        Task { @MainActor in
            self.handleIncomingPcmData(data)
        }
    }

    do {
        if !audioEngine.isRunning {
            try audioEngine.start()
            print("✅ AudioEngine started for streaming (hw format \(format.sampleRate) Hz)")
        }
    } catch {
        print("❌ AudioEngine failed to start: \(error)")
    }
}

    private func pcmData(from buffer: AVAudioPCMBuffer,
                         format: AVAudioFormat) -> Data? {
        guard let channelData = buffer.floatChannelData?.pointee else {
            return nil
        }

        let frames = Int(buffer.frameLength)
        let bytesPerFrame = Int(format.streamDescription.pointee.mBytesPerFrame)
        let dataSize = frames * bytesPerFrame

        return Data(bytes: channelData, count: dataSize)
    }

    private func handleIncomingPcmData(_ data: Data) {
    guard let format = streamingFormat else { return }

    let bytesPerFrame = Int(format.streamDescription.pointee.mBytesPerFrame)
    let frameCount = data.count / bytesPerFrame
    guard frameCount > 0 else { return }

    // Make sure engine is running
    if !audioEngine.isRunning {
        try? audioEngine.start()
    }

    guard let buffer = AVAudioPCMBuffer(pcmFormat: format,
                                        frameCapacity: AVAudioFrameCount(frameCount)) else {
        return
    }

    buffer.frameLength = AVAudioFrameCount(frameCount)

    // Copy Data -> Float channel buffer safely
    data.withUnsafeBytes { rawBuffer in
        guard let src = rawBuffer.bindMemory(to: Float.self).baseAddress,
              let dst = buffer.floatChannelData?.pointee else {
            return
        }

        // frameCount == number of Float samples
        dst.update(from: src, count: frameCount)
    }

    if !playerNode.isPlaying {
        playerNode.play()
    }

    playerNode.scheduleBuffer(buffer, completionHandler: nil)
}

    private func startStreamingForChannel() {
        // Use whatever channel id you want here; we'll align with AWS later.
        let channelId = "HakubaSkiCrew"
        let senderId = UIDevice.current.identifierForVendor?.uuidString ?? "unknown-device"
        streamingClient.connect(channelId: channelId, senderId: senderId)
    }

    private func stopStreamingForChannel() {
        streamingClient.disconnect()
    }
    
    // MARK: - Fallback Recording
    private func startFallbackRecording() {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("fallback_\(UUID().uuidString).m4a")
        
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44100,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64000
        ]
        
        do {
            fallbackRecorder = try AVAudioRecorder(url: url, settings: settings)
            fallbackRecorder?.record()
            fallbackRecordingStartTime = Date()
            print("Fallback recording started")
        } catch {
            print("Fallback recorder failed: \(error)")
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
                let _ = try await SkiNetworkManager.shared.uploadAudio(fileURL: url, duration: duration)
                print("Fallback message uploaded")
            } catch {
                print("Fallback upload failed: \(error)")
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
        // Keep same category/mode you set in configureAudioSession
        try audioSession.setCategory(.playAndRecord,
                                     mode: .voiceChat,
                                     options: [
                                        .duckOthers,
                                        .allowBluetoothHFP,
                                        .defaultToSpeaker,
                                        .allowAirPlay,
                                        .interruptSpokenAudioAndMixWithOthers
                                     ])
        try audioSession.setActive(true)

        // 🔑 Start our streaming audio engine
        setupStreamingIfNeeded()
    } catch {
        print("Failed to configure/activate audio session in didActivate: \(error)")
    }
}
    
    // FIX 2: Added Missing Required Method 'didDeactivate'
    func channelManager(_ channelManager: PTChannelManager,
                    didDeactivate audioSession: AVAudioSession) {
        print("🛑 PTT Audio Session Deactivated")
        DispatchQueue.main.async {
            self.statusMessage = "Standby"
        }

        playerNode.stop()
        audioEngine.stop()
    }
    
    func channelManager(_ channelManager: PTChannelManager,
                    didJoinChannel channelUUID: UUID,
                    reason: PTChannelJoinReason) {
        DispatchQueue.main.async {
            self.isJoined = true
            self.statusMessage = "Live on Hakuba Crew"
        }
        print("Joined channel")

        // Start our (loopback) streaming client
        startStreamingForChannel()

        channelManager.setTransmissionMode(.fullDuplex, channelUUID: channelUUID) { error in
            if let error = error { print("Failed to set full-duplex: \(error)") }
        }
    }
    
    func channelManager(_ channelManager: PTChannelManager,
                        didLeaveChannel channelUUID: UUID,
                        reason: PTChannelLeaveReason) {
        DispatchQueue.main.async {
            self.isJoined = false
            self.statusMessage = "Left channel"
        }
    }
    
    // FIX 3: Use 'Error' instead of 'PTChannelError'
    func channelManager(_ channelManager: PTChannelManager,
                        failedToJoinChannel channelUUID: UUID,
                        error: Error) {
        DispatchQueue.main.async {
            self.statusMessage = "Join failed"
        }
        print("Failed to join: \(error)")
    }
    
    func channelManager(_ channelManager: PTChannelManager,
                        failedToLeaveChannel channelUUID: UUID,
                        error: Error) {
        DispatchQueue.main.async {
            self.statusMessage = "Leave failed"
        }
        print("Failed to leave: \(error)")
    }
    
    func channelManager(_ channelManager: PTChannelManager,
                    channelUUID: UUID,
                    didBeginTransmittingFrom source: PTChannelTransmitRequestSource) {
    DispatchQueue.main.async {
        self.isTransmitting = true
        self.statusMessage = "YOU'RE LIVE"
    }

    // Phase 1: we rely on live streaming via AVAudioEngine taps.
    // So we DO NOT start the fallback recorder here.
    // startFallbackRecording()
}

func channelManager(_ channelManager: PTChannelManager,
                    channelUUID: UUID,
                    didEndTransmittingFrom source: PTChannelTransmitRequestSource) {
    DispatchQueue.main.async {
        self.isTransmitting = false
        self.statusMessage = "Listening"
    }

    // Phase 1: live streaming only, no S3/AppSync upload
    // stopAndUploadFallback()
}
    
    func incomingPushResult(channelManager: PTChannelManager,
                            channelUUID: UUID,
                            pushPayload: [String : Any]) -> PTPushResult {
        let speakerName = pushPayload["activeSpeaker"] as? String ?? "Skier"
        
        let participant = PTParticipant(name: speakerName,
                                       image: UIImage(systemName: "mic.fill"))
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
        print("Live TX failed: \(error)")
    }
    
    func channelManager(_ channelManager: PTChannelManager,
                        failedToStopTransmittingInChannel channelUUID: UUID,
                        error: Error) {
        print("Live TX stop failed: \(error)")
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

// MARK: - Offline / Missed Message Handling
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
}
