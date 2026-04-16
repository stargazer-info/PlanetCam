//
//  CameraPreviewView.swift
//  PlanetCam
//

import SwiftUI
import AVFoundation

/// AVCaptureVideoPreviewLayer を SwiftUI から使うためのラッパー
/// .resizeAspect で望遠鏡の円形視野をそのまま表示する
struct CameraPreviewView: UIViewRepresentable {
    let session: AVCaptureSession
    var zoomFactor: CGFloat = 1.0

    func makeUIView(context: Context) -> PreviewUIView {
        let view = PreviewUIView()
        view.clipsToBounds = true
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspect
        view.layer.addSublayer(view.previewLayer)
        // セッション開始後に接続が確立されてから回転角を固定する
        NotificationCenter.default.addObserver(
            forName: AVCaptureSession.didStartRunningNotification,
            object: session,
            queue: .main
        ) { [weak view] _ in
            guard let conn = view?.previewLayer.connection,
                  conn.isVideoRotationAngleSupported(0) else { return }
            conn.videoRotationAngle = 0
        }
        return view
    }

    func updateUIView(_ uiView: PreviewUIView, context: Context) {
        uiView.setZoom(zoomFactor)
    }

    class PreviewUIView: UIView {
        let previewLayer = AVCaptureVideoPreviewLayer()
        private var currentZoom: CGFloat = 1.0

        func setZoom(_ zoom: CGFloat) {
            currentZoom = zoom
            updatePreviewLayerFrame()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            updatePreviewLayerFrame()
        }

        private func updatePreviewLayerFrame() {
            let w = bounds.width * currentZoom
            let h = bounds.height * currentZoom
            let x = (bounds.width - w) / 2
            let y = (bounds.height - h) / 2
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            previewLayer.frame = CGRect(x: x, y: y, width: w, height: h)
            CATransaction.commit()
        }
    }
}
