//
//  CameraRecordingController.swift
//  PlanetCam
//
//  SER 録画のフレーム書き込みとタイマー制御。
//  @Observable を持たない plain class。
//  observable な状態（isRecording 等）は CameraManager 側が保持し、
//  コールバック経由で更新される。
//

import AVFoundation
import CoreVideo
import CoreMedia

final class CameraRecordingController {

    // videoQueue（nonisolated）からアクセスするため nonisolated(unsafe)
    // @Observable がないためこのアノテーションは正常に機能する
    nonisolated(unsafe) var serWriter: SERWriter?
    nonisolated(unsafe) var isCapturingToSER = false

    /// captureOutput から読む ROI 計算用ズームキャッシュ。
    /// CameraManager の zoom.onZoomChanged コールバックで同期される。
    nonisolated(unsafe) var captureZoom: CGFloat = 2.0

    /// ビデオフレーム処理用シリアルキュー
    let videoQueue = DispatchQueue(label: "com.planetcam.videodata", qos: .userInitiated)

    /// 録画目標秒数（CameraManager から同期される）
    var targetDuration: Double = 30

    // MARK: - Callbacks（@MainActor 上で呼ばれる）

    /// 録画開始時
    var onStarted: (() -> Void)?
    /// 1 秒ごとのタイマー刻み
    var onTick: (() -> Void)?
    /// 録画終了時。引数は保存ファイル名（finish 失敗時は nil）
    var onStopped: ((String?) -> Void)?

    private var recordingTask: Task<Void, Never>?
    private var conditions: ShootingConditions?
    private var elapsedSeconds: Double = 0

    // MARK: - 録画制御

    func toggleRecording(conditions: ShootingConditions? = nil) {
        if isCapturingToSER {
            // ① フラグを先に落とす（videoQueue の handleVideoFrame が書かなくなる）
            isCapturingToSER = false
            recordingTask?.cancel()
            recordingTask = nil

            let writer = serWriter
            serWriter = nil
            let cond = self.conditions
            let duration = elapsedSeconds
            self.conditions = nil
            elapsedSeconds = 0

            // ② videoQueue でシリアルに finish()（pending な書き込み完了後に実行される）
            videoQueue.async { [weak self] in
                guard let url = writer?.finish() else {
                    Task { @MainActor [weak self] in self?.onStopped?(nil) }
                    return
                }
                if let cond {
                    ShootingLogWriter().write(serURL: url, frameCount: writer?.frameCount ?? 0, duration: duration, conditions: cond)
                }
                let name = url.lastPathComponent
                Task { @MainActor [weak self] in
                    self?.onStopped?(name)
                }
            }
        } else {
            let writer = SERWriter()
            guard (try? writer.start()) != nil else { return }
            serWriter = writer
            isCapturingToSER = true
            self.conditions = conditions
            elapsedSeconds = 0
            onStarted?()

            recordingTask = Task { @MainActor [weak self] in
                guard let self else { return }
                let ticks = AsyncStream<Void>(unfolding: {
                    try? await Task.sleep(for: .seconds(1))
                    return Task.isCancelled ? nil : ()
                })
                for await _ in ticks {
                    guard isCapturingToSER else { return }
                    elapsedSeconds += 1
                    onTick?()
                }
            }
        }
    }

    // MARK: - フレーム書き込み（videoQueue から呼ぶ）

    nonisolated func handleVideoFrame(
        _ pixelBuffer: CVPixelBuffer,
        presentationTime: CMTime,
        roi: CGRect?
    ) {
        guard isCapturingToSER, let writer = serWriter else { return }
        guard writer.writeFrame(pixelBuffer, presentationTime: presentationTime, roi: roi) else {
            // 書き込み失敗（ストレージ不足）→ 録画を安全停止
            isCapturingToSER = false
            serWriter = nil
            let url = writer.finish()
            let name = url?.lastPathComponent
            Task { @MainActor [weak self] in
                guard let self else { return }
                recordingTask?.cancel()
                recordingTask = nil
                onStopped?(name)
            }
            return
        }
    }
}
