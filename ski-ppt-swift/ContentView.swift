import SwiftUI
import Amplify

struct ContentView: View {
    @StateObject private var pttManager = SkiPTTManager.shared
    @State private var isPressingPTT = false
    
    private var statusColor: Color {
        if !pttManager.isJoined {
            return .orange
        }
        if pttManager.isTransmitting {
            return .red
        }
        return .green
    }
    
    var body: some View {
        VStack(spacing: 24) {
            // MARK: - Header
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Hakuba Ski Crew")
                        .font(.title2.bold())
                    Text(pttManager.statusMessage)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    Text("You: \(pttManager.userLabel)")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    
                    if let speaker = pttManager.currentSpeakerName {
                        HStack(spacing: 6) {
                            Image(systemName: speaker == pttManager.userLabel ? "person.crop.circle.badge.checkmark" : "person.wave.2.fill")
                            Text("Currently talking: \(speaker == pttManager.userLabel ? "You" : speaker)")
                        }
                        .font(.caption)
                        .foregroundColor(speaker == pttManager.userLabel ? .green : .blue)
                    } else if pttManager.isJoined {
                        HStack(spacing: 6) {
                            Image(systemName: "person.wave.2")
                            Text("Currently talking: —")
                        }
                        .font(.caption)
                        .foregroundColor(.secondary)
                    }
                }
                
                Spacer()
                
                Button("Sign Out") {
                    Task { await Amplify.Auth.signOut() }
                }
                .font(.caption)
            }
            
            // MARK: - Status pill
            HStack(spacing: 10) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 12, height: 12)
                
                Text(pttManager.isJoined ? "Channel joined" : "Connecting / Tap Join")
                    .font(.footnote)
                    .foregroundColor(.secondary)
                
                Spacer()
                
                if pttManager.isJoined {
                    Button {
                        pttManager.leaveSkiChannel()
                    } label: {
                        Text("Leave")
                            .font(.caption2.bold())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.red.opacity(0.1))
                            .cornerRadius(999)
                    }
                } else {
                    Button {
                        pttManager.joinSkiChannel()
                    } label: {
                        Text("Join")
                            .font(.caption2.bold())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.blue.opacity(0.1))
                            .cornerRadius(999)
                    }
                }
            }
            .padding(12)
            .background(.thinMaterial)
            .cornerRadius(16)
            
            // MARK: - PTT Button
            VStack(spacing: 12) {
                Text("Push-to-Talk")
                    .font(.headline)
                
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: pttManager.isTransmitting ? [Color.red, Color.orange] : [Color.blue, Color.cyan],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 180, height: 180)
                        .shadow(radius: pttManager.isTransmitting || isPressingPTT ? 16 : 8)
                        .scaleEffect(pttManager.isTransmitting || isPressingPTT ? 1.08 : 1.0)
                    
                    VStack(spacing: 4) {
                        Image(systemName: pttManager.isTransmitting ? "waveform.circle.fill" : "mic.circle.fill")
                            .font(.system(size: 48, weight: .bold))
                            .foregroundColor(.white)
                        
                        Text(pttManager.isTransmitting ? "LIVE" : "HOLD TO TALK")
                            .font(.headline.weight(.semibold))
                            .foregroundColor(.white)
                        
                        Text(pttManager.isJoined ? "Release to stop" : "Join channel to talk")
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.9))
                    }
                }
                .opacity(pttManager.isJoined ? 1.0 : 0.5)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in
                            guard pttManager.isJoined else { return }
                            if !isPressingPTT {
                                isPressingPTT = true
                                pttManager.startTalking()
                            }
                        }
                        .onEnded { _ in
                            guard pttManager.isJoined else { return }
                            isPressingPTT = false
                            pttManager.stopTalking()
                        }
                )
                .animation(.spring(response: 0.25, dampingFraction: 0.7), value: pttManager.isTransmitting)
                .animation(.spring(response: 0.25, dampingFraction: 0.7), value: isPressingPTT)
                
                if !pttManager.isJoined {
                    Text("Waiting for PTT service / join to complete…")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding()
            .background(.ultraThinMaterial)
            .cornerRadius(24)
            
            // MARK: - Recent Messages
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Recent voice messages")
                        .font(.headline)
                    Spacer()
                }
                
                if pttManager.messages.isEmpty {
                    Text("No saved messages yet. When someone sends offline audio it will appear here.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .padding(.top, 4)
                } else {
                    List(pttManager.messages) { message in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Voice message")
                                    .font(.subheadline)
                                Text(message.timeString)
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            Button {
                                pttManager.playMessage(message)
                            } label: {
                                Image(systemName: "play.circle.fill")
                                    .font(.system(size: 30))
                                    .foregroundColor(.accentColor)
                            }
                            .buttonStyle(.borderless)
                        }
                        .padding(.vertical, 4)
                    }
                    .listStyle(.plain)
                    .frame(maxHeight: 220)
                }
            }
            
            Spacer()
        }
        .padding()
    }
}
