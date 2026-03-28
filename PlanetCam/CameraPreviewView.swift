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

    func makeUIView(context: Context) -> PreviewUIView {
        let view = PreviewUIView()
        view.videoPreviewLayer.session = session
        view.videoPreviewLayer.videoGravity = .resizeAspect
        // セッション開始後に接続が確立されてから回転角を固定する
        NotificationCenter.default.addObserver(
            forName: .AVCaptureSessionDidStartRunning,
            object: session,
            queue: .main
        ) { [weak view] _ in
            guard let conn = view?.videoPreviewLayer.connection,
                  conn.isVideoRotationAngleSupported(0) else { return }
            conn.videoRotationAngle = 0
        }
        return view
    }

    func updateUIView(_ uiView: PreviewUIView, context: Context) {}

    class PreviewUIView: UIView {
        override class var layerClass: AnyClass {
            AVCaptureVideoPreviewLayer.self
        }

        var videoPreviewLayer: AVCaptureVideoPreviewLayer {
            layer as! AVCaptureVideoPreviewLayer
        }
    }
}
