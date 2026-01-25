//
//  ContentView.swift
//  AudioPlayDemo
//
//  Created by 辛永辉 on 2026/1/20.
//

import SwiftUI
import AVFoundation
import Combine
import MediaPlayer

final class AudioPlayerViewModel: ObservableObject {
    @Published var isPlaying = false
    @Published var statusText: String = "未播放"
    @Published var errorText: String?
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
    @Published var isScrubbing: Bool = false
    
    /// 可配置的标题/艺术家，用于锁屏与控制中心展示； nil 时使用默认 "网络音乐" / " "
    var nowPlayingTitle: String?
    var nowPlayingArtist: String?
    
    private var player: AVPlayer?
    private var itemStatusObserver: NSKeyValueObservation?
    private var timeControlObserver: NSKeyValueObservation?
    private var currentURL: URL?
    private var defaultAudioURL: String?
    private var didFinishObserver: NSObjectProtocol?
    private var periodicTimeObserver: Any?
    
    init(defaultAudioURL: String? = nil) {
        self.defaultAudioURL = defaultAudioURL
        setupRemoteCommandCenter()
    }
    
    /// 使用给定 URL 开始播放
    func play(from urlString: String) {
        guard let url = URL(string: urlString) else { return }
        defaultAudioURL = urlString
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
        updateNowPlayingInfo()
    }
    
    /// 暂停播放
    func pause() {
        player?.pause()
        isPlaying = false
        statusText = "已暂停"
        updateNowPlayingInfo()
    }
    
    /// 供 MPRemoteCommandCenter 使用：从当前或默认 URL 恢复播放
    func playFromCurrentOrLast() {
        let urlString = currentURL?.absoluteString ?? defaultAudioURL ?? ""
        guard !urlString.isEmpty else { return }
        play(from: urlString)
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
            self?.updateNowPlayingInfo()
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
            self.updateNowPlayingInfo()
        }
    }
    
    private func updateDurationIfPossible(item: AVPlayerItem?) {
        guard let item else { return }
        let d = item.duration.seconds
        guard d.isFinite, d > 0 else { return }
        if duration != d { duration = d; updateNowPlayingInfo() }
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
        updateNowPlayingInfo()
    }
    
    func formattedTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "00:00" }
        let total = Int(seconds.rounded(.down))
        let m = total / 60
        let s = total % 60
        return String(format: "%02d:%02d", m, s)
    }
    
    // MARK: - 消息中心 / 锁屏 / 控制中心 (MPNowPlayingInfoCenter + MPRemoteCommandCenter)
    
    private func setupRemoteCommandCenter() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { self?.playFromCurrentOrLast() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                if self.isPlaying { self.pause() } else { self.playFromCurrentOrLast() }
            }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            DispatchQueue.main.async { self?.seek(to: e.positionTime) }
            return .success
        }
    }
    
    private func updateNowPlayingInfo() {
        guard player != nil else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: nowPlayingTitle ?? "网络音乐",
            MPMediaItemPropertyArtist: nowPlayingArtist ?? " ",
            MPMediaItemPropertyPlaybackDuration: max(duration, 0),
            MPNowPlayingInfoPropertyElapsedPlaybackTime: max(currentTime, 0),
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}

struct ContentView: View {
    private let audioURL: String
    @StateObject private var viewModel: AudioPlayerViewModel
    
    init() {
        let url = "https://image2url.com/r2/default/audio/1767341541117-848a53ed-d0b4-4a77-883c-500baacb89e4.mp3"
        self.audioURL = url
        _viewModel = StateObject(wrappedValue: AudioPlayerViewModel(defaultAudioURL: url))
    }
    
    var body: some View {
        AudioWebView(viewModel: viewModel, audioURL: audioURL)
    }
}

#Preview {
    ContentView()
}
