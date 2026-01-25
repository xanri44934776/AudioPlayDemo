//
//  AudioPlayDemoApp.swift
//  AudioPlayDemo
//
//  Created by 辛永辉 on 2026/1/20.
//

import SwiftUI
import AVFoundation

@main
struct AudioPlayDemoApp: App {
    @Environment(\.scenePhase) private var scenePhase

    init() {
        Self.activateAudioSessionForBackground()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                Self.activateAudioSessionForBackground()
            }
        }
    }

    /// 激活音频会话以支持后台播放（.playback 且 setActive）；启动与切回前台时调用
    private static func activateAudioSessionForBackground() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true, options: [])
        } catch {}
    }
}
