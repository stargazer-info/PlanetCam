//
//  CameraManager.swift
//  PlanetCam
//
//  カメラ制御のオーケストレーター（UI 状態管理のみ）。
//  AVCaptureSession の操作は CameraSession に委譲する。
//

import AVFoundation
import CoreMedia
import SwiftUI

// MARK: - CameraSessionActor

/// カメラセッション操作専用の GlobalActor。
/// Swift actor による排他制御で beginConfiguration / commitConfiguration / startRunning の順を保証する。
@globalActor
actor CameraSessionActor {
    static let shared = CameraSessionActor()
}

// MARK: - CameraManager

@Observable
class CameraManager {

    // MARK: AVFoundation セッション（nonisolated let で cross-actor 参照可）
    nonisolated let cameraSession = CameraSession()

    // MARK: セッション状態

    var videoDevice: AVCaptureDevice?
    var isSessionRunning = false
    var errorMessage: String?

    // MARK: 録画状態（CameraRecordingController のコールバックで更新）

    var isRecording = false
    var recordingDuration: Double = 0
    var targetDuration: Double = 30 {
        didSet { recording.targetDuration = targetDuration }
    }
    var lastSERFileName: String?
    var capturedCount = 0

    // MARK: ヒストグラム
    var histogramBins: [Int] = Array(repeating: 0, count: 256)

    // MARK: キャプチャ解像度（セッション起動後に確定）
    var captureSize: CGSize = .zero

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

    init() {
        // 露出・WB の状態変更 → CameraSession にデバイス設定を依頼
        exposure.onNeedsApply     = { [weak self] in self?.scheduleApplyExposure() }
        whiteBalance.onNeedsApply = { [weak self] in self?.scheduleApplyWhiteBalance() }

        // ズームキャッシュの同期（captureOutput から nonisolated に読まれるため）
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

        // CameraSession のコールバック設定
        cameraSession.onConfigured = { [weak self] device in
            guard let self else { return }
            videoDevice      = device
            isSessionRunning = true
            exposure.isoRange = device.activeFormat.minISO...device.activeFormat.maxISO
            zoom.maxZoom = min(device.activeFormat.videoMaxZoomFactor, 10)
            let dims = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
            captureSize = CGSize(width: CGFloat(dims.width), height: CGFloat(dims.height))
            scheduleApplyExposure()
            scheduleApplyWhiteBalance()
        }
        cameraSession.onPhotoCaptured = { [weak self] in
            self?.capturedCount += 1
        }
    }

    // MARK: - 音声バッファハンドラ（VoiceCommandManager が設定する）
    // cameraSession.captureAudioHandler は nonisolated(unsafe) なので直接ラップ可能

    var audioBufferHandler: ((CMSampleBuffer) -> Void)? {
        get { cameraSession.captureAudioHandler }
        set { cameraSession.captureAudioHandler = newValue }
    }

    // MARK: - Setup

    func requestPermissionAndSetup() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            startSession()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                Task { @MainActor [weak self] in
                    if granted { self?.startSession() }
                    else { self?.errorMessage = "カメラへのアクセスが拒否されました。設定アプリで許可してください。" }
                }
            }
        default:
            errorMessage = "設定アプリでカメラへのアクセスを許可してください。"
        }
    }

    private func startSession() {
        let session = cameraSession
        let rec = recording
        Task { @CameraSessionActor in
            await session.configure(recording: rec)
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            for await bins in cameraSession.histogramStream {
                histogramBins = bins
            }
        }
    }

    // MARK: - 録画

    func toggleRecording() {
        let conditions = ShootingConditions(
            iso: exposure.isoValue,
            shutterSpeed: exposure.shutterSpeed,
            colorTemperature: whiteBalance.colorTemperature,
            isManualWhiteBalance: whiteBalance.isManualWhiteBalance,
            zoomFactor: zoom.zoomFactor,
            frameRate: cameraSession.currentFPS
        )
        recording.toggleRecording(conditions: conditions)
    }

    // MARK: - デバイス設定スケジューリング

    func scheduleApplyExposure() {
        guard let device = videoDevice else { return }
        let iso = exposure.isoValue
        let dur = CMTimeMakeWithSeconds(exposure.shutterSpeed, preferredTimescale: 1_000_000)
        let session = cameraSession
        Task { @CameraSessionActor in
            session.applyExposure(device: device, iso: iso, duration: dur)
        }
    }

    func scheduleApplyWhiteBalance() {
        guard let device = videoDevice else { return }
        let temp     = whiteBalance.colorTemperature
        let isManual = whiteBalance.isManualWhiteBalance
        let session  = cameraSession
        Task { @CameraSessionActor in
            session.applyWhiteBalance(device: device, temp: temp, isManual: isManual)
        }
    }
}
