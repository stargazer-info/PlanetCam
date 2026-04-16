//
//  VoiceCommandManager.swift
//  PlanetCam
//

import Speech
import AVFoundation

/// 音声コマンドでの録画スタート／ストップを管理する。
/// AVCaptureSession の音声バッファを直接受け取るため、録画中も動作する。
/// "スタート" / "録画" → .start
/// "ストップ" / "停止" → .stop
final class VoiceCommandManager {

    enum Command { case start, stop }

    var onCommand: ((Command) -> Void)?
    /// 認識待機状態の変化通知（@MainActor 上で呼ばれる）
    var onListeningChanged: ((Bool) -> Void)?

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "ja-JP"))
    // 音声キャプチャスレッドから append() で読むため nonisolated(unsafe)
    nonisolated(unsafe) private var activeRequest: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var cycleID = 0

    // MARK: - 起動

    func requestPermission() {
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            guard status == .authorized else { return }
            Task { @MainActor [weak self] in
                self?.startCycle()
                self?.onListeningChanged?(true)
            }
        }
    }

    // MARK: - 音声バッファ受け取り（CameraManager の音声キャプチャスレッドから呼ばれる）

    nonisolated func append(_ buffer: CMSampleBuffer) {
        activeRequest?.appendAudioSampleBuffer(buffer)
    }

    // MARK: - 認識サイクル

    private func startCycle() {
        task?.cancel()
        task = nil
        cycleID += 1
        let currentID = cycleID

        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        activeRequest = req

        task = recognizer?.recognitionTask(with: req) { [weak self] result, error in
            Task { @MainActor [weak self] in
                self?.handleRecognitionResult(result: result, error: error, cycleID: currentID)
            }
        }
    }

    private func handleRecognitionResult(
        result: SFSpeechRecognitionResult?,
        error: Error?,
        cycleID: Int
    ) {
        guard self.cycleID == cycleID else { return }

        if let text = result?.bestTranscription.formattedString {
            if text.contains("スタート") || text.contains("録画") {
                onCommand?(.start)
                startCycle()
                return
            } else if text.contains("ストップ") || text.contains("停止") {
                onCommand?(.stop)
                startCycle()
                return
            }
        }

        if error != nil || result?.isFinal == true {
            startCycle()
        }
    }
}
