//
//  CameraManager.swift
//  PlanetCam
//

import AVFoundation
import Photos
import SwiftUI

// MARK: - CameraSessionActor

/// カメラセッション操作専用の GlobalActor。
/// DispatchQueue による排他制御の代わりに Swift actor を使い、
/// beginConfiguration / commitConfiguration / startRunning の実行順を保証する。
@globalActor
actor CameraSessionActor {
    static let shared = CameraSessionActor()
}

// MARK: - CameraManager

@Observable
class CameraManager: NSObject {

    // AVFoundation オブジェクトは初期化後に参照が変わらない。
    // @MainActor クラスだが CameraSessionActor / videoQueue からも触るため nonisolated(unsafe) で宣言。
    nonisolated(unsafe) let session = AVCaptureSession()
    nonisolated(unsafe) private let photoOutput = AVCapturePhotoOutput()
    nonisolated(unsafe) private let videoDataOutput = AVCaptureVideoDataOutput()
    nonisolated(unsafe) private let audioDataOutput = AVCaptureAudioDataOutput()

    /// SER 録画用（videoQueue 上でアクセス）
    nonisolated(unsafe) private var serWriter: SERWriter?
    nonisolated(unsafe) private var isCapturingToSER = false

    /// ビデオフレーム処理用シリアルキュー
    private let videoQueue = DispatchQueue(label: "com.planetcam.videodata", qos: .userInitiated)

    /// 音声バッファを受け取るハンドラ（VoiceCommandManager が設定する）
    nonisolated(unsafe) var audioBufferHandler: ((CMSampleBuffer) -> Void)?

    // MARK: @MainActor 状態

    var videoDevice: AVCaptureDevice?
    private var videoInput: AVCaptureDeviceInput?
    var isSessionRunning = false
    var isRecording = false
    var recordingDuration: Double = 0
    var capturedCount = 0
    var errorMessage: String?

    /// 録画完了後に表示するファイル名（3秒後に ContentView 側でクリア）
    var lastSERFileName: String?

    // MARK: 露出

    var isoValue: Float = 200         { didSet { scheduleApplyExposure() } }
    var shutterSpeed: Double = 1.0/500 { didSet { scheduleApplyExposure() } }

    // MARK: ホワイトバランス

    var colorTemperature: Float = 5500 { didSet { scheduleApplyWhiteBalance() } }
    var isManualWhiteBalance = false    { didSet { scheduleApplyWhiteBalance() } }

    // MARK: ズーム

    var zoomFactor: CGFloat = 1.0     { didSet { scheduleApplyZoom() } }

    var targetDuration: Double = 30
    private var recordingTask: Task<Void, Never>?

    // MARK: - Computed

    var isoRange: ClosedRange<Float> {
        guard let fmt = videoDevice?.activeFormat else { return 50...3200 }
        return fmt.minISO...fmt.maxISO
    }

    var maxZoom: CGFloat {
        guard let fmt = videoDevice?.activeFormat else { return 10 }
        return min(fmt.videoMaxZoomFactor, 10)
    }

    var currentShutterText: String {
        if shutterSpeed >= 1.0 { return "\(Int(shutterSpeed.rounded()))s" }
        return "1/\(Int((1.0 / shutterSpeed).rounded()))s"
    }

    var remainingDurationText: String {
        let remaining = max(0, targetDuration - recordingDuration)
        let m = Int(remaining) / 60
        let s = Int(remaining) % 60
        return m > 0 ? String(format: "%d:%02d", m, s) : "\(Int(remaining))s"
    }

    // MARK: - Setup

    func requestPermissionAndSetup() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            Task { @CameraSessionActor [weak self] in
                await self?.doConfigureSession()
            }
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                Task { @MainActor [weak self] in
                    if granted {
                        Task { @CameraSessionActor [weak self] in
                            await self?.doConfigureSession()
                        }
                    } else {
                        self?.errorMessage = "カメラへのアクセスが拒否されました。設定アプリで許可してください。"
                    }
                }
            }
        default:
            errorMessage = "設定アプリでカメラへのアクセスを許可してください。"
        }
    }

    // MARK: - CameraSessionActor: セッション設定

    /// セッションの設定・起動を CameraSessionActor 上で行う。
    /// ポイント: commitConfiguration() を明示的に呼んでから startRunning() を実行する。
    @CameraSessionActor
    private func doConfigureSession() async {
        let sess      = session
        let photoOut  = photoOutput
        let videoOut  = videoDataOutput
        let audioOut  = audioDataOutput

        sess.beginConfiguration()

        guard
            let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
            let input  = try? AVCaptureDeviceInput(device: device),
            sess.canAddInput(input)
        else {
            sess.commitConfiguration()
            return
        }

        sess.addInput(input)

        // マイク入力（音声コマンド認識用）
        if let micDevice = AVCaptureDevice.default(for: .audio),
           let micInput = try? AVCaptureDeviceInput(device: micDevice),
           sess.canAddInput(micInput) {
            sess.addInput(micInput)
        }

        // 写真出力
        if sess.canAddOutput(photoOut) {
            sess.addOutput(photoOut)
            if let dimensions = device.activeFormat.supportedMaxPhotoDimensions.first {
                photoOut.maxPhotoDimensions = dimensions
            }
            photoOut.maxPhotoQualityPrioritization = .quality
        }

        // 動画データ出力: BGRA ピクセル、OIS無効（望遠鏡マウントと干渉するため）
        if sess.canAddOutput(videoOut) {
            videoOut.videoSettings = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ]
            videoOut.alwaysDiscardsLateVideoFrames = true
            sess.addOutput(videoOut)

            if let conn = videoOut.connection(with: .video) {
                // 赤道儀追尾中のデバイス回転で映像向きが変わらないようランドスケープに固定
                if conn.isVideoRotationAngleSupported(0) {
                    conn.videoRotationAngle = 0
                }
            }

            videoOut.setSampleBufferDelegate(self, queue: videoQueue)
        }

        // 音声データ出力（音声コマンド認識用）
        if sess.canAddOutput(audioOut) {
            sess.addOutput(audioOut)
            audioOut.setSampleBufferDelegate(
                self,
                queue: DispatchQueue(label: "com.planetcam.audiodata", qos: .userInteractive)
            )
        }

        // ① commitConfiguration — startRunning より必ず先
        sess.commitConfiguration()

        // ② 60fps フォーマット設定（セッション設定ブロック外で lockForConfiguration を使う）
        Self.configure60fps(for: device)

        // ③ startRunning — commitConfiguration の後
        sess.startRunning()

        // ④ フォーカスを無限遠に固定（コリメート法では lensPosition=1.0 が正しい）
        doLockFocusAtInfinity(device: device)

        // ⑤ @MainActor の状態を更新
        await MainActor.run { [weak self] in
            guard let self else { return }
            videoDevice      = device
            videoInput       = input
            isSessionRunning = true
            scheduleApplyExposure()
            scheduleApplyWhiteBalance()
        }
    }

    /// 1080p/60fps の最適フォーマットを選択する。
    /// session の begin/commit ブロック外から lockForConfiguration で呼ぶ。
    nonisolated private static func configure60fps(for device: AVCaptureDevice) {
        var bestFormat: AVCaptureDevice.Format?
        var bestFPS: Double = 0

        for fmt in device.formats {
            let dims = CMVideoFormatDescriptionGetDimensions(fmt.formatDescription)
            guard dims.width == 1920, dims.height == 1080 else { continue }
            for range in fmt.videoSupportedFrameRateRanges where range.maxFrameRate >= 60 {
                if range.maxFrameRate > bestFPS {
                    bestFPS = range.maxFrameRate
                    bestFormat = fmt
                }
            }
        }

        guard let format = bestFormat else { return }
        do {
            try device.lockForConfiguration()
            device.activeFormat = format
            let t = CMTimeMake(value: 1, timescale: 60)
            device.activeVideoMinFrameDuration = t
            device.activeVideoMaxFrameDuration = t
            device.unlockForConfiguration()
        } catch {}
    }

    // MARK: - @MainActor: 設定変更スケジュール（didSet から呼ぶ）

    private func scheduleApplyExposure() {
        guard let device = videoDevice else { return }
        let iso      = min(max(isoValue, device.activeFormat.minISO), device.activeFormat.maxISO)
        let duration = CMTimeMakeWithSeconds(shutterSpeed, preferredTimescale: 1_000_000)
        Task { @CameraSessionActor [weak self] in
            self?.doApplyExposure(device: device, iso: iso, duration: duration)
        }
    }

    private func scheduleApplyWhiteBalance() {
        guard let device = videoDevice else { return }
        let isManual = isManualWhiteBalance
        let temp     = colorTemperature
        Task { @CameraSessionActor [weak self] in
            self?.doApplyWhiteBalance(device: device, temp: temp, isManual: isManual)
        }
    }

    private func scheduleApplyZoom() {
        guard let device = videoDevice else { return }
        let factor = max(1.0, min(zoomFactor, device.activeFormat.videoMaxZoomFactor))
        Task { @CameraSessionActor [weak self] in
            self?.doApplyZoom(device: device, factor: factor)
        }
    }

    // MARK: - CameraSessionActor: 設定適用

    @CameraSessionActor
    private func doLockFocusAtInfinity(device: AVCaptureDevice) {
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            if device.isFocusModeSupported(.locked) {
                device.setFocusModeLocked(lensPosition: 1.0, completionHandler: nil)
            }
        } catch {}
    }

    @CameraSessionActor
    private func doApplyExposure(device: AVCaptureDevice, iso: Float, duration: CMTime) {
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            device.setExposureModeCustom(duration: duration, iso: iso, completionHandler: nil)
        } catch {}
    }

    @CameraSessionActor
    private func doApplyWhiteBalance(device: AVCaptureDevice, temp: Float, isManual: Bool) {
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            if isManual && device.isWhiteBalanceModeSupported(.locked) {
                let ttv = AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(temperature: temp, tint: 0)
                var gains = device.deviceWhiteBalanceGains(for: ttv)
                let maxG  = device.maxWhiteBalanceGain
                gains.redGain   = max(1, min(gains.redGain,   maxG))
                gains.greenGain = max(1, min(gains.greenGain, maxG))
                gains.blueGain  = max(1, min(gains.blueGain,  maxG))
                device.setWhiteBalanceModeLocked(with: gains, completionHandler: nil)
            } else if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                device.whiteBalanceMode = .continuousAutoWhiteBalance
            }
        } catch {}
    }

    @CameraSessionActor
    private func doApplyZoom(device: AVCaptureDevice, factor: CGFloat) {
        // ズームはソフトウェア（プレビューレイヤー変換 + SER ROIクロップ）で行う
        // デバイスの videoZoomFactor は常に 1.0 に固定し、フルセンサー出力を取得する
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            device.videoZoomFactor = 1.0
        } catch {}
    }

    // MARK: - Zoom controls（ケラレ除去用）

    func zoomIn() {
        zoomFactor = min(zoomFactor + 0.1, maxZoom)
    }

    func zoomOut() {
        zoomFactor = max(zoomFactor - 0.1, 1.0)
    }

    // MARK: - Recording

    func toggleRecording() {
        if isRecording {
            // ① フラグを先に落とす（videoQueue の writeFrame が新規フレームを書かなくなる）
            isCapturingToSER = false
            recordingTask?.cancel()
            recordingTask = nil

            // ② videoQueue でシリアルに finish()（pending な writeFrame 完了後に実行される）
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
}

// MARK: - AVCaptureVideoDataOutputSampleBufferDelegate / AVCaptureAudioDataOutputSampleBufferDelegate

extension CameraManager: AVCaptureVideoDataOutputSampleBufferDelegate,
                         AVCaptureAudioDataOutputSampleBufferDelegate {

    nonisolated func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        if output === videoDataOutput {
            // SER フレーム書き込み
            guard isCapturingToSER,
                  let writer = serWriter,
                  let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)

            // ズーム倍率に応じた中央 ROI を計算（1.0x 時は nil = フレーム全体）
            let z = zoomFactor
            let roi: CGRect? = z > 1.01 ? {
                let fw = CGFloat(CVPixelBufferGetWidth(pixelBuffer))
                let fh = CGFloat(CVPixelBufferGetHeight(pixelBuffer))
                let roiW = (fw / z).rounded()
                let roiH = (fh / z).rounded()
                let originX = ((fw - roiW) / 2).rounded()
                let originY = ((fh - roiH) / 2).rounded()
                return CGRect(x: originX, y: originY, width: roiW, height: roiH)
            }() : nil

            writer.writeFrame(pixelBuffer, presentationTime: pts, roi: roi)
        } else {
            // 音声コマンド認識へ転送
            audioBufferHandler?(sampleBuffer)
        }
    }
}

// MARK: - AVCapturePhotoCaptureDelegate

extension CameraManager: AVCapturePhotoCaptureDelegate {
    nonisolated func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: Error?
    ) {
        guard error == nil, let data = photo.fileDataRepresentation() else { return }
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else { return }
            PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
            } completionHandler: { success, _ in
                if success {
                    Task { @MainActor [weak self] in
                        self?.capturedCount += 1
                    }
                }
            }
        }
    }
}
