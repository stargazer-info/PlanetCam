//
//  CameraRecordingController.swift
//  PlanetCam
//
//  SER 録画の状態管理・フレーム書き込み・タイマー制御。
//

import AVFoundation
import CoreVideo
import CoreMedia

@Observable
final class CameraRecordingController {

    // videoQueue 上でアクセスするため nonisolated(unsafe)
    nonisolated(unsafe) var serWriter: SERWriter?
    nonisolated(unsafe) var isCapturingToSER = false

    var isRecording = false
    var recordingDuration: Double = 0
    var targetDuration: Double = 30
    var capturedCount = 0
    var lastSERFileName: String?

    var remainingDurationText: String {
        let remaining = max(0, targetDuration - recordingDuration)
        let m = Int(remaining) / 60
        let s = Int(remaining) % 60
        return m > 0 ? String(format: "%d:%02d", m, s) : "\(Int(remaining))s"
    }

    /// ビデオフレーム処理用シリアルキュー
    let videoQueue = DispatchQueue(label: "com.planetcam.videodata", qos: .userInitiated)

    private var recordingTask: Task<Void, Never>?

    // MARK: - 録画制御

    func toggleRecording() {
        if isRecording {
            // ① フラグを先に落とす（videoQueue の handleVideoFrame が書かなくなる）
            isCapturingToSER = false
            recordingTask?.cancel()
            recordingTask = nil

            // ② videoQueue でシリアルに finish()（pending な書き込み完了後に実行される）
            let writer = serWriter
            serWriter = nil
            videoQueue.async { [weak self] in
                guard let url = writer?.finish() else { return }
                let name = url.lastPathComponent
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    isRecording = false
                    recordingDuration = 0
                    lastSERFileName = name
                }
            }
        } else {
            let writer = SERWriter()
            guard (try? writer.start()) != nil else { return }
            serWriter = writer
            isCapturingToSER = true
            isRecording = true
            recordingDuration = 0

            recordingTask = Task { @MainActor [weak self] in
                guard let self else { return }
                let ticks = AsyncStream<Void>(unfolding: {
                    try? await Task.sleep(for: .seconds(1))
                    return Task.isCancelled ? nil : ()
                })
                for await _ in ticks {
                    guard isRecording else { return }
                    recordingDuration += 1
                    if recordingDuration >= targetDuration {
                        toggleRecording()
                        return
                    }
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
        writer.writeFrame(pixelBuffer, presentationTime: presentationTime, roi: roi)
    }
}
