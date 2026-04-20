//
//  CameraSession.swift
//  PlanetCam
//
//  AVCaptureSession の設定・操作・delegate をすべて担う @CameraSessionActor クラス。
//  View/状態管理 (@MainActor) と AVFoundation 操作 (@CameraSessionActor) を明確に分離する。
//

import AVFoundation
import Photos

@CameraSessionActor
final class CameraSession: NSObject {

    // MARK: - AVFoundation オブジェクト
    // 作成後に参照が変わらないため nonisolated let → cross-actor から安全に参照可能

    nonisolated let session         = AVCaptureSession()
    nonisolated let photoOutput     = AVCapturePhotoOutput()
    nonisolated let videoDataOutput = AVCaptureVideoDataOutput()
    nonisolated let audioDataOutput = AVCaptureAudioDataOutput()

    /// セッション設定後に確定するデバイス（@CameraSessionActor isolated）
    private(set) var videoDevice: AVCaptureDevice?

    // MARK: - captureOutput パス用キャッシュ
    // captureOutput は nonisolated（videoQueue 上）で動く。
    // @CameraSessionActor クラスに nonisolated(unsafe) を付けると正常動作する
    // （@Observable マクロの @MainActor ラッピング問題が起きないため）。

    nonisolated(unsafe) var captureRecording: CameraRecordingController?
    nonisolated(unsafe) var captureAudioHandler: ((CMSampleBuffer) -> Void)?
    nonisolated(unsafe) private(set) var currentFPS: Int32 = 60

    // MARK: - ヒストグラム用 AsyncStream
    nonisolated let histogramStream: AsyncStream<[Int]>
    nonisolated(unsafe) private var histogramContinuation: AsyncStream<[Int]>.Continuation?
    nonisolated(unsafe) private var histogramFrameCounter = 0

    // MARK: - コールバック（@MainActor 側への通知）

    /// セッション設定完了時。引数のデバイスで isoRange / maxZoom / videoDevice を更新する
    nonisolated(unsafe) var onConfigured: ((AVCaptureDevice) -> Void)?
    /// 写真保存完了時。capturedCount インクリメントに使う
    nonisolated(unsafe) var onPhotoCaptured: (() -> Void)?

    // MARK: - Init

    nonisolated override init() {
        var cont: AsyncStream<[Int]>.Continuation?
        histogramStream = AsyncStream { cont = $0 }
        super.init()
        histogramContinuation = cont
    }

    // MARK: - セッション設定

    func configure(recording: CameraRecordingController) async {
        captureRecording = recording

        session.beginConfiguration()

        guard
            let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
            let input  = try? AVCaptureDeviceInput(device: device),
            session.canAddInput(input)
        else {
            session.commitConfiguration()
            return
        }

        session.addInput(input)

        // マイク入力（音声コマンド認識用）
        if let micDevice = AVCaptureDevice.default(for: .audio),
           let micInput  = try? AVCaptureDeviceInput(device: micDevice),
           session.canAddInput(micInput) {
            session.addInput(micInput)
        }

        // 写真出力
        if session.canAddOutput(photoOutput) {
            session.addOutput(photoOutput)
            if let dimensions = device.activeFormat.supportedMaxPhotoDimensions.first {
                photoOutput.maxPhotoDimensions = dimensions
            }
            photoOutput.maxPhotoQualityPrioritization = .quality
        }

        // 動画データ出力: BGRA ピクセル、OIS 無効（望遠鏡マウントと干渉するため）
        if session.canAddOutput(videoDataOutput) {
            videoDataOutput.videoSettings = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ]
            videoDataOutput.alwaysDiscardsLateVideoFrames = true
            session.addOutput(videoDataOutput)

            if let conn = videoDataOutput.connection(with: .video),
               conn.isVideoRotationAngleSupported(0) {
                // 赤道儀追尾中のデバイス回転で映像向きが変わらないようランドスケープに固定
                conn.videoRotationAngle = 0
            }

            videoDataOutput.setSampleBufferDelegate(self, queue: recording.videoQueue)
        }

        // 音声データ出力（音声コマンド認識用）
        if session.canAddOutput(audioDataOutput) {
            session.addOutput(audioDataOutput)
            audioDataOutput.setSampleBufferDelegate(
                self,
                queue: DispatchQueue(label: "com.planetcam.audiodata", qos: .userInteractive)
            )
        }

        // ① commitConfiguration — startRunning より必ず先
        session.commitConfiguration()

        // ② 高解像度フォーマット設定（セッション設定ブロック外で lockForConfiguration を使う）
        configureHighResFormat(for: device)

        // ③ startRunning — commitConfiguration の後
        session.startRunning()

        // ④ フォーカスを無限遠に固定（コリメート法では lensPosition=1.0 が正しい）
        lockFocusAtInfinity(device: device)

        videoDevice = device

        // ⑤ @MainActor の状態を更新
        let d = device
        let callback = onConfigured
        await MainActor.run {
            callback?(d)
        }
    }

    // MARK: - デバイス設定

    func applyExposure(device: AVCaptureDevice, iso: Float, duration: CMTime) {
        let clampedISO = min(max(iso, device.activeFormat.minISO), device.activeFormat.maxISO)
        let fps = targetFPS(for: CMTimeGetSeconds(duration))
        currentFPS = fps
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            device.setExposureModeCustom(duration: duration, iso: clampedISO, completionHandler: nil)
            let frameDuration = CMTimeMake(value: 1, timescale: fps)
            device.activeVideoMinFrameDuration = frameDuration
            device.activeVideoMaxFrameDuration = frameDuration
        } catch {}
    }

    func applyWhiteBalance(device: AVCaptureDevice, temp: Float, isManual: Bool) {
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

    func capturePhoto() {
        let settings = AVCapturePhotoSettings()
        photoOutput.capturePhoto(with: settings, delegate: self)
    }

    // MARK: - Private

    private func configureHighResFormat(for device: AVCaptureDevice) {
        typealias Candidate = (format: AVCaptureDevice.Format, width: Int, maxFPS: Double)

        var best60: Candidate?
        var best30: Candidate?

        for fmt in device.formats {
            let dims   = CMVideoFormatDescriptionGetDimensions(fmt.formatDescription)
            let maxFPS = fmt.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0
            let w      = Int(dims.width)

            if maxFPS >= 60 {
                if best60 == nil || w > best60!.width { best60 = (fmt, w, maxFPS) }
            } else if maxFPS >= 30 {
                if best30 == nil || w > best30!.width { best30 = (fmt, w, maxFPS) }
            }
        }

        guard let candidate = best60 ?? best30 else { return }
        do {
            try device.lockForConfiguration()
            device.activeFormat = candidate.format
            let fps: CMTimeScale = candidate.maxFPS >= 60 ? 60 : 30
            let t = CMTimeMake(value: 1, timescale: fps)
            device.activeVideoMinFrameDuration = t
            device.activeVideoMaxFrameDuration = t
            currentFPS = fps
            device.unlockForConfiguration()
        } catch {}
    }

    private func lockFocusAtInfinity(device: AVCaptureDevice) {
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            if device.isFocusModeSupported(.locked) {
                device.setFocusModeLocked(lensPosition: 1.0, completionHandler: nil)
            }
        } catch {}
    }

    /// BGRA ピクセルバッファから輝度ヒストグラム（256 bin）を計算する。
    /// stride=4 でサンプリングして負荷を軽減。
    nonisolated private func computeLuminanceHistogram(pixelBuffer: CVPixelBuffer, roi: CGRect?) -> [Int] {
        var bins = [Int](repeating: 0, count: 256)
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else { return bins }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let fullW = CVPixelBufferGetWidth(pixelBuffer)
        let fullH = CVPixelBufferGetHeight(pixelBuffer)
        let startX = roi.map { Int($0.origin.x) } ?? 0
        let startY = roi.map { Int($0.origin.y) } ?? 0
        let w = roi.map { Int($0.width) } ?? fullW
        let h = roi.map { Int($0.height) } ?? fullH
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        let step = 4
        for row in stride(from: 0, to: h, by: step) {
            for col in stride(from: 0, to: w, by: step) {
                let offset = (startY + row) * bytesPerRow + (startX + col) * 4
                let b = Float(bytes[offset])
                let g = Float(bytes[offset + 1])
                let r = Float(bytes[offset + 2])
                let luma = Int(0.114 * b + 0.587 * g + 0.299 * r)
                bins[min(luma, 255)] += 1
            }
        }
        return bins
    }

    /// SS から適切な fps を決定する
    nonisolated private func targetFPS(for shutterSpeed: Double) -> CMTimeScale {
        if shutterSpeed > 1.0 / 30.0 { return 15 }
        if shutterSpeed > 1.0 / 60.0 { return 30 }
        return 60
    }
}

// MARK: - AVCaptureVideoDataOutputSampleBufferDelegate / AVCaptureAudioDataOutputSampleBufferDelegate

extension CameraSession: AVCaptureVideoDataOutputSampleBufferDelegate,
                         AVCaptureAudioDataOutputSampleBufferDelegate {

    nonisolated func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        if output === videoDataOutput {
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)

            // ズーム倍率に応じた中央 ROI を計算（1.0x 時は nil = フレーム全体）
            let z = captureRecording?.captureZoom ?? 1.0
            let roi: CGRect? = z > 1.01 ? {
                let fw = CGFloat(CVPixelBufferGetWidth(pixelBuffer))
                let fh = CGFloat(CVPixelBufferGetHeight(pixelBuffer))
                let roiW = (fw / z).rounded()
                let roiH = (fh / z).rounded()
                let originX = ((fw - roiW) / 2).rounded()
                let originY = ((fh - roiH) / 2).rounded()
                return CGRect(x: originX, y: originY, width: roiW, height: roiH)
            }() : nil

            captureRecording?.handleVideoFrame(pixelBuffer, presentationTime: pts, roi: roi)

            // 録画中以外で30フレームに1回ヒストグラムを計算
            histogramFrameCounter += 1
            if histogramFrameCounter >= 30, captureRecording?.isCapturingToSER != true {
                histogramFrameCounter = 0
                let bins = computeLuminanceHistogram(pixelBuffer: pixelBuffer, roi: roi)
                histogramContinuation?.yield(bins)
            }
        } else {
            captureAudioHandler?(sampleBuffer)
        }
    }
}

// MARK: - AVCapturePhotoCaptureDelegate

extension CameraSession: AVCapturePhotoCaptureDelegate {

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
            } completionHandler: { [weak self] success, _ in
                guard success else { return }
                Task { @CameraSessionActor [weak self] in
                    let cb = self?.onPhotoCaptured
                    await MainActor.run { cb?() }
                }
            }
        }
    }
}
