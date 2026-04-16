//
//  CameraExposureController.swift
//  PlanetCam
//
//  ISO・シャッタースピードの状態管理。
//  デバイスへの適用は CameraSession が担う。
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
}
