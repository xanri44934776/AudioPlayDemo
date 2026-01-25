//
//  AudioWebView.swift
//  AudioPlayDemo
//
//  WebView 内嵌播放按钮和进度条，通过 JS-Native 桥接与原生 AVPlayer 交互。
//

import SwiftUI
import WebKit

// MARK: - 内嵌 HTML（播放按钮 + 进度条）

private let webPlayerHTML = """
<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, user-scalable=no">
<style>
  * { box-sizing: border-box; }
  body {
    font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
    margin: 0;
    padding: 24px;
    display: flex;
    flex-direction: column;
    align-items: center;
    justify-content: center;
    min-height: 100vh;
    background: #f5f5f7;
  }
  .player {
    background: #fff;
    border-radius: 16px;
    padding: 24px;
    min-width: 280px;
    box-shadow: 0 4px 20px rgba(0,0,0,0.08);
  }
  h3 { margin: 0 0 20px 0; font-size: 18px; color: #333; }
  .progress-wrap { margin: 16px 0; }
  .progress-bar {
    width: 100%;
    height: 6px;
    -webkit-appearance: none;
    appearance: none;
    background: #e0e0e0;
    border-radius: 3px;
    outline: none;
  }
  .progress-bar::-webkit-slider-thumb {
    -webkit-appearance: none;
    width: 20px;
    height: 20px;
    border-radius: 50%;
    background: #007AFF;
    cursor: pointer;
    margin-top: -7px;
  }
  .progress-bar::-moz-range-thumb {
    width: 20px;
    height: 20px;
    border-radius: 50%;
    background: #007AFF;
    cursor: pointer;
    border: none;
  }
  .time { font-size: 12px; color: #888; margin-top: 6px; }
  .btn {
    display: flex;
    align-items: center;
    justify-content: center;
    gap: 8px;
    width: 100%;
    padding: 14px 24px;
    margin-top: 16px;
    font-size: 16px;
    font-weight: 600;
    color: #007AFF;
    background: rgba(0,122,255,0.12);
    border: none;
    border-radius: 12px;
    cursor: pointer;
    -webkit-tap-highlight-color: transparent;
  }
  .btn:active { opacity: 0.8; }
</style>
</head>
<body>
  <div class="player">
    <h3>🎵 网络音乐</h3>
    <div class="progress-wrap">
      <input type="range" id="slider" class="progress-bar" min="0" max="100" value="0" step="0.1">
      <div class="time"><span id="cur">00:00</span> / <span id="dur">00:00</span></div>
    </div>
    <button class="btn" id="playBtn">▶ 播放</button>
  </div>
  <script>
    (function() {
      var slider = document.getElementById('slider');
      var playBtn = document.getElementById('playBtn');
      var curSpan = document.getElementById('cur');
      var durSpan = document.getElementById('dur');
      var userDragging = false;

      function fmt(s) {
        if (typeof s !== 'number' || !isFinite(s) || s < 0) return '00:00';
        var m = Math.floor(s / 60), sec = Math.floor(s % 60);
        return (m < 10 ? '0' : '') + m + ':' + (sec < 10 ? '0' : '') + sec;
      }

      playBtn.addEventListener('click', function() {
        if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.togglePlay) {
          window.webkit.messageHandlers.togglePlay.postMessage({});
        }
      });

      slider.addEventListener('input', function() {
        userDragging = true;
        var sec = parseFloat(slider.value) || 0;
        if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.seek) {
          window.webkit.messageHandlers.seek.postMessage({ seconds: sec });
        }
      });
      slider.addEventListener('change', function() { userDragging = false; });

      window.__nativeUpdate = function(data) {
        var isPlaying = !!data.isPlaying;
        var cur = Number(data.currentTime);
        var dur = Number(data.duration);
        if (!isFinite(cur)) cur = 0;
        if (!isFinite(dur) || dur <= 0) dur = 0.01;
        playBtn.textContent = isPlaying ? '⏸ 暂停' : '▶ 播放';
        curSpan.textContent = fmt(cur);
        durSpan.textContent = fmt(dur);
        slider.max = dur;
        if (!userDragging) slider.value = Math.max(0, Math.min(cur, dur));
      };
    })();
  </script>
</body>
</html>
"""

// MARK: - SwiftUI WebView + 消息处理

struct AudioWebView: View {
    @ObservedObject var viewModel: AudioPlayerViewModel
    let audioURL: String

    var body: some View {
        WebViewRepresentable(viewModel: viewModel, audioURL: audioURL, html: webPlayerHTML)
            .ignoresSafeArea(edges: [])
    }
}

// MARK: - UIViewRepresentable

private final class WebViewCoordinator: NSObject, WKScriptMessageHandler {
    var viewModel: AudioPlayerViewModel
    let audioURL: String

    init(viewModel: AudioPlayerViewModel, audioURL: String) {
        self.viewModel = viewModel
        self.audioURL = audioURL
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        switch message.name {
        case "togglePlay":
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.viewModel.togglePlay(urlString: self.audioURL)
            }
        case "seek":
            if let dict = message.body as? [String: Any],
               let sec = (dict["seconds"] as? NSNumber)?.doubleValue ?? (dict["seconds"] as? Double) {
                DispatchQueue.main.async { [weak self] in
                    self?.viewModel.seek(to: sec)
                }
            }
        default:
            break
        }
    }
}

private struct WebViewRepresentable: UIViewRepresentable {
    @ObservedObject var viewModel: AudioPlayerViewModel
    let audioURL: String
    let html: String

    func makeCoordinator() -> WebViewCoordinator {
        WebViewCoordinator(viewModel: viewModel, audioURL: audioURL)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        let uc = config.userContentController
        uc.add(context.coordinator, name: "togglePlay")
        uc.add(context.coordinator, name: "seek")

        let wv = WKWebView(frame: .zero, configuration: config)
        wv.scrollView.bounces = false
        wv.isOpaque = false
        wv.backgroundColor = .systemBackground
        wv.loadHTMLString(html, baseURL: nil)
        return wv
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        let isPlaying = viewModel.isPlaying
        let cur = viewModel.currentTime
        let dur = max(viewModel.duration, 0.01)
        let js = "window.__nativeUpdate&&window.__nativeUpdate({isPlaying:\(isPlaying),currentTime:\(cur),duration:\(dur)});"
        webView.evaluateJavaScript(js) { _, _ in }
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: WebViewCoordinator) {
        let uc = webView.configuration.userContentController
        uc.removeScriptMessageHandler(forName: "togglePlay")
        uc.removeScriptMessageHandler(forName: "seek")
    }
}
