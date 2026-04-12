//
//  CameraManager+Session.swift
//  PlanetCam
//
//  AVCaptureSession の設定・起動とフォーカスロック。
//

import AVFoundation

extension CameraManager {

    // MARK: - CameraSessionActor: セッション設定

    /// セッションの設定・起動を CameraSessionActor 上で行う。
    /// ポイント: commitConfiguration() を明示的に呼んでから startRunning() を実行する。
    @CameraSessionActor
    func doConfigureSession() async {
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

            videoOut.setSampleBufferDelegate(self, queue: recording.videoQueue)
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
            // デバイス確定後に各コントローラーの依存情報を更新
            exposure.isoRange = device.activeFormat.minISO...device.activeFormat.maxISO
            zoom.maxZoom = min(device.activeFormat.videoMaxZoomFactor, 10)
            scheduleApplyExposure()
            scheduleApplyWhiteBalance()
        }
    }

    @CameraSessionActor
    func doLockFocusAtInfinity(device: AVCaptureDevice) {
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            if device.isFocusModeSupported(.locked) {
                device.setFocusModeLocked(lensPosition: 1.0, completionHandler: nil)
            }
        } catch {}
    }

    /// 1080p/60fps の最適フォーマットを選択する。
    /// session の begin/commit ブロック外から lockForConfiguration で呼ぶ。
    nonisolated static func configure60fps(for device: AVCaptureDevice) {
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
}
