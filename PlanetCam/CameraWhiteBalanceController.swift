//
//  CameraWhiteBalanceController.swift
//  PlanetCam
//
//  色温度・オートホワイトバランスの状態管理とデバイスへの適用。
//

import AVFoundation

@Observable
final class CameraWhiteBalanceController {

    var colorTemperature: Float = 5500  { didSet { onNeedsApply?() } }
    var isManualWhiteBalance = false     { didSet { onNeedsApply?() } }

    /// 状態変更時に CameraManager から設定されるコールバック
    var onNeedsApply: (() -> Void)?

    func scheduleApply(device: AVCaptureDevice) {
        let isManual = isManualWhiteBalance
        let temp     = colorTemperature
        Task { @CameraSessionActor [weak self] in
            self?.applyToDevice(device, temp: temp, isManual: isManual)
        }
    }

    @CameraSessionActor
    private func applyToDevice(_ device: AVCaptureDevice, temp: Float, isManual: Bool) {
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
}
