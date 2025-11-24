//
//  ski_ppt_swiftApp.swift
//  ski-ppt-swift
//
//  Created by Ronaldo Lima on 24/11/2025.
//

import SwiftUI
import Authenticator // <--- 1. Import this

@main
struct ski_ppt_swiftApp: App {
    
    init() {
        // We configure Amplify when the app launches
        SkiNetworkManager.shared.configure()
    }

    var body: some Scene {
        WindowGroup {
            // 2. Wrap your ContentView in the Authenticator
            Authenticator { state in
                ContentView()
            }
        }
    }
}