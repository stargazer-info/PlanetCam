//
//  CameraWhiteBalanceController.swift
//  PlanetCam
//
//  色温度・オートホワイトバランスの状態管理。
//  デバイスへの適用は CameraSession が担う。
//

import AVFoundation

@Observable
final class CameraWhiteBalanceController {

    var colorTemperature: Float = 5500  { didSet { onNeedsApply?() } }
    var isManualWhiteBalance = false     { didSet { onNeedsApply?() } }

    /// 状態変更時に CameraManager から設定されるコールバック
    var onNeedsApply: (() -> Void)?
}
