//
//  CameraExposureController.swift
//  PlanetCam
//
//  ISO・シャッタースピードの状態管理とデバイスへの適用。
//

import AVFoundation
import CoreMedia

@Observable
final class CameraExposureController {

    var isoValue: Float = 400          { didSet { onNeedsApply?() } }
    var shutterSpeed: Double = 1.0/125 { didSet { onNeedsApply?() } }

    /// デバイスの ISO 範囲。セッション起動後に CameraManager が更新する。
    var isoRange: ClosedRange<Float> = 50...3200

    var currentShutterText: String {
        if shutterSpeed >= 1.0 { return "\(Int(shutterSpeed.rounded()))s" }
        return "1/\(Int((1.0 / shutterSpeed).rounded()))s"
    }

    /// 状態変更時に CameraManager から設定されるコールバック
    var onNeedsApply: (() -> Void)?

    func scheduleApply(device: AVCaptureDevice) {
        let iso      = min(max(isoValue, device.activeFormat.minISO), device.activeFormat.maxISO)
        let duration = CMTimeMakeWithSeconds(shutterSpeed, preferredTimescale: 1_000_000)
        Task { @CameraSessionActor [weak self] in
            self?.applyToDevice(device, iso: iso, duration: duration)
        }
    }

    @CameraSessionActor
    private func applyToDevice(_ device: AVCaptureDevice, iso: Float, duration: CMTime) {
        let fps = targetFPS(for: CMTimeGetSeconds(duration))
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            device.setExposureModeCustom(duration: duration, iso: iso, completionHandler: nil)
            // SS に応じてフレームレートを自動切り替え（SS ≤ 1/fps が必要条件）
            let frameDuration = CMTimeMake(value: 1, timescale: fps)
            device.activeVideoMinFrameDuration = frameDuration
            device.activeVideoMaxFrameDuration = frameDuration
        } catch {}
    }

    /// SS から適切な fps を決定する
    /// - 1/15s 以下 → 15fps
    /// - 1/30s 以下 → 30fps
    /// - それより速い → 60fps
    nonisolated private func targetFPS(for shutterSpeed: Double) -> CMTimeScale {
        if shutterSpeed > 1.0 / 30.0 { return 15 }
        if shutterSpeed > 1.0 / 60.0 { return 30 }
        return 60
    }
}
