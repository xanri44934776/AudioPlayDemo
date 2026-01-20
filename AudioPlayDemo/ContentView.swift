//
//  ContentView.swift
//  AudioPlayDemo
//
//  Created by 辛永辉 on 2026/1/20.
//

import SwiftUI
import AVFoundation
import Combine

final class AudioPlayerViewModel: ObservableObject {
    @Published var isPlaying = false
    @Published var statusText: String = "未播放"
    @Published var errorText: String?
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
    @Published var isScrubbing: Bool = false
    
    private var player: AVPlayer?
    private var itemStatusObserver: NSKeyValueObservation?
    private var timeControlObserver: NSKeyValueObservation?
    private var currentURL: URL?
    private var didFinishObserver: NSObjectProtocol?
    private var periodicTimeObserver: Any?
    
    /// 使用给定 URL 开始播放
    func play(from urlString: String) {
        guard let url = URL(string: urlString) else { return }
        
        errorText = nil
        configureAudioSessionIfNeeded()
        
        // 只有当 URL 变化（或还没创建 item）时，才重新创建 item；
        // 否则暂停后继续播放会从当前进度继续。
        if player == nil || currentURL != url || player?.currentItem == nil {
            let item = AVPlayerItem(url: url)
            currentURL = url
            currentTime = 0
            duration = 0
            observeItemStatus(item)
            observeDidFinish(for: item)
            
            if player == nil {
                player = AVPlayer(playerItem: item)
                observeTimeControlStatus()
                attachPeriodicTimeObserverIfNeeded()
            } else {
                player?.replaceCurrentItem(with: item)
            }
        }
        
        player?.play()
        isPlaying = true
    }
    
    /// 暂停播放
    func pause() {
        player?.pause()
        isPlaying = false
        statusText = "已暂停"
    }
    
    /// 播放 / 暂停 切换
    func togglePlay(urlString: String) {
        if isPlaying {
            pause()
        } else {
            play(from: urlString)
        }
    }
    
    private func configureAudioSessionIfNeeded() {
        // 让静音键打开时也能播放；并激活音频会话
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true, options: [])
        } catch {
            errorText = "AVAudioSession 配置失败：\(error.localizedDescription)"
        }
    }
    
    private func observeItemStatus(_ item: AVPlayerItem) {
        itemStatusObserver?.invalidate()
        itemStatusObserver = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            DispatchQueue.main.async {
                switch item.status {
                case .unknown:
                    self?.statusText = "资源加载中…"
                case .readyToPlay:
                    self?.statusText = "已就绪，开始播放"
                    self?.updateDurationIfPossible(item: item)
                case .failed:
                    self?.statusText = "加载失败"
                    self?.errorText = item.error?.localizedDescription ?? "未知错误"
                    self?.isPlaying = false
                @unknown default:
                    self?.statusText = "未知状态"
                }
            }
        }
    }

    private func observeDidFinish(for item: AVPlayerItem) {
        if let didFinishObserver {
            NotificationCenter.default.removeObserver(didFinishObserver)
        }
        didFinishObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            self?.isPlaying = false
            self?.statusText = "播放结束"
            if let d = self?.duration, d > 0 {
                self?.currentTime = d
            }
        }
    }
    
    private func observeTimeControlStatus() {
        guard let player else { return }
        timeControlObserver?.invalidate()
        timeControlObserver = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, _ in
            DispatchQueue.main.async {
                switch player.timeControlStatus {
                case .paused:
                    // 这里不直接改 isPlaying，避免和按钮状态冲突；以按钮点击为准
                    if self?.isPlaying == true {
                        self?.statusText = "已暂停"
                    }
                case .waitingToPlayAtSpecifiedRate:
                    self?.statusText = "缓冲中…"
                case .playing:
                    self?.statusText = "播放中"
                @unknown default:
                    self?.statusText = "未知播放状态"
                }
            }
        }
    }
    
    private func attachPeriodicTimeObserverIfNeeded() {
        guard let player else { return }
        if let periodicTimeObserver {
            player.removeTimeObserver(periodicTimeObserver)
            self.periodicTimeObserver = nil
        }
        
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        periodicTimeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            guard let self else { return }
            if self.isScrubbing { return }
            let seconds = max(0, time.seconds.isFinite ? time.seconds : 0)
            self.currentTime = seconds
            self.updateDurationIfPossible(item: player.currentItem)
        }
    }
    
    private func updateDurationIfPossible(item: AVPlayerItem?) {
        guard let item else { return }
        let d = item.duration.seconds
        guard d.isFinite, d > 0 else { return }
        if duration != d { duration = d }
    }
    
    func beginScrub() {
        isScrubbing = true
    }
    
    func endScrub(seekTo seconds: Double) {
        isScrubbing = false
        seek(to: seconds)
    }
    
    func seek(to seconds: Double) {
        guard let player else { return }
        let safe = max(0, min(seconds, duration > 0 ? duration : seconds))
        let time = CMTime(seconds: safe, preferredTimescale: 600)
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = safe
    }
    
    func formattedTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "00:00" }
        let total = Int(seconds.rounded(.down))
        let m = total / 60
        let s = total % 60
        return String(format: "%02d:%02d", m, s)
    }
}

struct ContentView: View {
    /// 在这里替换成你自己的音乐 URL
    private let audioURL = "https://image2url.com/r2/default/audio/1767341541117-848a53ed-d0b4-4a77-883c-500baacb89e4.mp3"
    
    @StateObject private var viewModel = AudioPlayerViewModel()
    
    var body: some View {
        VStack(spacing: 24) {
            Text("网络音乐播放")
                .font(.title)
                .fontWeight(.bold)
            
            Text(audioURL)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .padding(.horizontal)
            
            VStack(spacing: 6) {
                Text(viewModel.statusText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                
                if let error = viewModel.errorText {
                    Text("错误：\(error)")
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                }
            }

            VStack(spacing: 8) {
                Slider(
                    value: Binding(
                        get: { viewModel.currentTime },
                        set: { viewModel.currentTime = $0 }
                    ),
                    in: 0...(max(viewModel.duration, 0.01)),
                    onEditingChanged: { editing in
                        if editing {
                            viewModel.beginScrub()
                        } else {
                            viewModel.endScrub(seekTo: viewModel.currentTime)
                        }
                    }
                )
                .disabled(viewModel.duration <= 0)
                
                HStack {
                    Text(viewModel.formattedTime(viewModel.currentTime))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(viewModel.formattedTime(viewModel.duration))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 4)
            }
            .padding(.horizontal)
            
            Button(action: {
                viewModel.togglePlay(urlString: audioURL)
            }) {
                HStack(spacing: 12) {
                    Image(systemName: viewModel.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 40))
                    Text(viewModel.isPlaying ? "暂停" : "播放")
                        .font(.title3)
                        .fontWeight(.semibold)
                }
                .padding(.vertical, 12)
                .padding(.horizontal, 24)
                .background(Color.blue.opacity(0.15))
                .foregroundStyle(.blue)
                .clipShape(Capsule())
            }
        }
        .padding()
    }
}

#Preview {
    ContentView()
}
