import SwiftUI
import Amplify // Required for Sign Out

struct ContentView: View {
    @StateObject var pttManager = SkiPTTManager.shared
    
    var body: some View {
        VStack(spacing: 20) {
            
            // MARK: - Header & Sign Out
            VStack {
                // Sign Out Button (Top Right)
                HStack {
                    Spacer()
                    Button("Sign Out") {
                        Task {
                            await Amplify.Auth.signOut()
                        }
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
            }
            .padding(.top, 10)
            
            // MARK: - PTT Controls
            if !pttManager.isJoined {
                Button("Join Ski Group") {
                    pttManager.joinSkiChannel()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            } else {
                // The Big PTT Button
                Button(action: {}) {
                    VStack {
                        Image(systemName: pttManager.isTransmitting ? "mic.fill" : "mic")
                            .font(.system(size: 40))
                        Text(pttManager.isTransmitting ? "Talking..." : "Hold to Talk")
                            .fontWeight(.bold)
                    }
                    .frame(width: 220, height: 220)
                    .background(pttManager.isTransmitting ? Color.red : Color.blue)
                    .foregroundColor(.white)
                    .clipShape(Circle())
                    .shadow(radius: 10)
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged({ _ in
                            if !pttManager.isTransmitting {
                                pttManager.startTalking()
                            }
                        })
                        .onEnded({ _ in
                            pttManager.stopTalking()
                        })
                )
                
                Button("Leave Group") {
                    pttManager.leaveSkiChannel()
                }
                .tint(.red)
            }
            
            Divider()
            
            // MARK: - Message History List
            VStack(alignment: .leading) {
                Text("Recent Audio")
                    .font(.caption)
                    .foregroundColor(.gray)
                    .padding(.leading)
                
                List(pttManager.messages) { message in
                    HStack {
                        VStack(alignment: .leading) {
                            Text("Voice Note")
                                .font(.system(size: 16, weight: .medium))
                            Text(message.timeString)
                                .font(.caption)
                                .foregroundColor(.gray)
                        }
                        
                        Spacer()
                        
                        Text(String(format: "%.1fs", message.duration))
                            .font(.caption)
                            .foregroundColor(.gray)
                        
                        Button(action: {
                            pttManager.playMessage(message)
                        }) {
                            Image(systemName: "play.circle.fill")
                                .font(.system(size: 30))
                                .foregroundColor(.blue)
                        }
                        .buttonStyle(BorderlessButtonStyle())
                    }
                }
                .listStyle(.plain)
            }
        }
    }
}
