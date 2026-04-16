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

    /// ズーム倍率。変更時に onZoomChanged コールバックで CameraManager に通知する。
    var zoomFactor: CGFloat = 2.0 { didSet { onZoomChanged?(zoomFactor) } }

    /// デバイスの最大ズーム倍率。セッション起動後に CameraManager が更新する。
    var maxZoom: CGFloat = 10.0

    /// 変更通知コールバック（CameraManager が captureOutput 用キャッシュを更新する）
    var onZoomChanged: ((CGFloat) -> Void)?

    func zoomIn() {
        zoomFactor = min(zoomFactor + 0.5, maxZoom)
    }

    func zoomOut() {
        zoomFactor = max(zoomFactor - 0.5, 1.0)
    }
}
