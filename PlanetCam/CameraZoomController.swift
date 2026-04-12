//
//  CameraZoomController.swift
//  PlanetCam
//
//  ズーム倍率の状態管理と ROI 計算。
//  ハードウェアズームは使わず、プレビューレイヤー変換と SER クロップで実現する。
//

import Foundation
import CoreGraphics

@Observable
final class CameraZoomController {

    var zoomFactor: CGFloat = 2.0

    /// デバイスの最大ズーム倍率。セッション起動後に CameraManager が更新する。
    var maxZoom: CGFloat = 10.0

    func zoomIn() {
        zoomFactor = min(zoomFactor + 0.5, maxZoom)
    }

    func zoomOut() {
        zoomFactor = max(zoomFactor - 0.5, 1.0)
    }
}
