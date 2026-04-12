//
//  CameraManager.swift
//  PlanetCam
//
//  カメラ制御のオーケストレーター。
//  各責務は専用コントローラーに委譲し、セッション状態のみをここで管理する。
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
    // @MainActor クラスだが CameraSessionActor からも触るため nonisolated(unsafe) で宣言。
    nonisolated(unsafe) let session          = AVCaptureSession()
    nonisolated(unsafe) let photoOutput      = AVCapturePhotoOutput()
    nonisolated(unsafe) let videoDataOutput  = AVCaptureVideoDataOutput()
    nonisolated(unsafe) let audioDataOutput  = AVCaptureAudioDataOutput()

    /// 音声バッファを受け取るハンドラ（VoiceCommandManager が設定する）
    /// captureOutput（nonisolated）から呼ぶため @ObservationIgnored + nonisolated(unsafe)
    @ObservationIgnored nonisolated(unsafe) var audioBufferHandler: ((CMSampleBuffer) -> Void)?

    // MARK: セッション状態

    var videoDevice: AVCaptureDevice?
    var videoInput: AVCaptureDeviceInput?
    var isSessionRunning = false
    var errorMessage: String?

    // MARK: 録画状態（CameraRecordingController のコールバックで更新される）

    var isRecording = false
    var recordingDuration: Double = 0
    var targetDuration: Double = 30 {
        didSet { recording.targetDuration = targetDuration }
    }
    var lastSERFileName: String?
    var capturedCount = 0

    var remainingDurationText: String {
        let remaining = max(0, targetDuration - recordingDuration)
        let m = Int(remaining) / 60
        let s = Int(remaining) % 60
        return m > 0 ? String(format: "%d:%02d", m, s) : "\(Int(remaining))s"
    }

    // MARK: Sub-controllers

    let exposure     = CameraExposureController()
    let whiteBalance = CameraWhiteBalanceController()
    let zoom         = CameraZoomController()
    let recording    = CameraRecordingController()

    // MARK: - Init

    override init() {
        super.init()

        // 露出・WB の状態変更コールバック
        exposure.onNeedsApply     = { [weak self] in self?.scheduleApplyExposure() }
        whiteBalance.onNeedsApply = { [weak self] in self?.scheduleApplyWhiteBalance() }

        // ズームキャッシュの同期（captureOutput から nonisolated に読まれるため）
        // recording は plain class なので nonisolated(unsafe) が正常に機能する
        zoom.onZoomChanged = { [weak self] z in self?.recording.captureZoom = z }

        // 録画コントローラーのコールバック → CameraManager の observable 状態を更新
        recording.onStarted = { [weak self] in
            guard let self else { return }
            isRecording = true
            recordingDuration = 0
        }
        recording.onTick = { [weak self] in
            guard let self else { return }
            recordingDuration += 1
            if recordingDuration >= targetDuration {
                recording.toggleRecording()
            }
        }
        recording.onStopped = { [weak self] name in
            guard let self else { return }
            isRecording = false
            recordingDuration = 0
            if let name { lastSERFileName = name }
        }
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

    // MARK: - 録画

    func toggleRecording() {
        recording.toggleRecording()
    }

    // MARK: - Schedule helpers（didSet コールバックから呼ばれる）

    func scheduleApplyExposure() {
        guard let device = videoDevice else { return }
        exposure.scheduleApply(device: device)
    }

    func scheduleApplyWhiteBalance() {
        guard let device = videoDevice else { return }
        whiteBalance.scheduleApply(device: device)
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
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)

            // ズーム倍率に応じた中央 ROI を計算（1.0x 時は nil = フレーム全体）
            // recording.captureZoom は plain class の nonisolated(unsafe) プロパティ
            let z = recording.captureZoom
            let roi: CGRect? = z > 1.01 ? {
                let fw = CGFloat(CVPixelBufferGetWidth(pixelBuffer))
                let fh = CGFloat(CVPixelBufferGetHeight(pixelBuffer))
                let roiW = (fw / z).rounded()
                let roiH = (fh / z).rounded()
                let originX = ((fw - roiW) / 2).rounded()
                let originY = ((fh - roiH) / 2).rounded()
                return CGRect(x: originX, y: originY, width: roiW, height: roiH)
            }() : nil

            recording.handleVideoFrame(pixelBuffer, presentationTime: pts, roi: roi)
        } else {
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
