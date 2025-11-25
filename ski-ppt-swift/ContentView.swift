import SwiftUI
import Amplify

struct ContentView: View {
    @StateObject private var pttManager = SkiPTTManager.shared
    
    var body: some View {
        VStack(spacing: 20) {
            // Header
            VStack {
                HStack {
                    Spacer()
                    Button("Sign Out") {
                        Task { await Amplify.Auth.signOut() }
                    }
                    .font(.caption)
                    .foregroundColor(.red)
                    .padding(.trailing)
                }
                
                Image("icon")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 80, height: 80)
                
                Text(pttManager.statusMessage)
                    .font(.headline)
                    .multilineTextAlignment(.center)
            }
            .padding(.top)
            
            // Join / PTT Controls
            if !pttManager.isJoined {
                Button("Join Hakuba Ski Crew") {
                    pttManager.joinSkiChannel()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            } else {
                Button {} label: {
                    VStack {
                        Image(systemName: pttManager.isTransmitting ? "mic.fill" : "mic")
                            .font(.system(size: 50))
                        Text(pttManager.isTransmitting ? "TALKING…" : "Hold to Talk")
                            .fontWeight(.bold)
                    }
                    .frame(width: 220, height: 220)
                    .background(pttManager.isTransmitting ? Color.red : Color.blue)
                    .foregroundColor(.white)
                    .clipShape(Circle())
                    .shadow(radius: 12)
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in
                            if !pttManager.isTransmitting {
                                pttManager.startTalking()
                            }
                        }
                        .onEnded { _ in
                            pttManager.stopTalking()
                        }
                )
                
                Button("Leave Group") {
                    pttManager.leaveSkiChannel()
                }
                .tint(.red)
            }
            
            Divider()
            
            // Offline message history
            VStack(alignment: .leading) {
                Text("Missed Audio")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .padding(.horizontal)
                
                List(pttManager.messages) { message in
                    HStack {
                        VStack(alignment: .leading) {
                            Text("Voice message")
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
                }
                .listStyle(.plain)
            }
        }
        .padding()
    }
}