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

    var isoValue: Float = 200          { didSet { onNeedsApply?() } }
    var shutterSpeed: Double = 1.0/500 { didSet { onNeedsApply?() } }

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
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            device.setExposureModeCustom(duration: duration, iso: iso, completionHandler: nil)
        } catch {}
    }
}
