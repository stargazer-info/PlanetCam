//
//  ContentView.swift
//  PlanetCam
//

import SwiftUI
import UIKit

struct ContentView: View {
    @State private var camera = CameraManager()
    @State private var voice = VoiceCommandManager()
    @State private var showControls = true
    @State private var baseZoom: CGFloat = 1.0

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // カメラプレビュー (ピンチでズーム)
            CameraPreviewView(session: camera.session)
                .ignoresSafeArea()
                .gesture(pinchGesture)

            // グリッド・クロスヘアオーバーレイ
            OverlayView(showGrid: camera.showGrid, showCrosshair: camera.showCrosshair)

            // UI レイヤー
            VStack(spacing: 0) {
                topBar

                Spacer()

                bottomBar
            }

            // REC インジケーター
            if camera.isRecording {
                recIndicator
            }

            // 音声コマンド待機インジケーター
            if voice.isListening {
                voiceIndicator
            }

            // 権限エラー
            if let msg = camera.errorMessage {
                permissionErrorOverlay(message: msg)
            }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(true)
        .onTapGesture(count: 2) {
            withAnimation(.easeInOut(duration: 0.2)) {
                showControls.toggle()
            }
        }
        .onAppear {
            camera.requestPermissionAndSetup()
            voice.onCommand = { [weak camera] cmd in
                guard let camera else { return }
                switch cmd {
                case .start: if !camera.isRecording { camera.toggleRecording() }
                case .stop:  if  camera.isRecording { camera.toggleRecording() }
                }
            }
            camera.audioBufferHandler = { [weak voice] buffer in
                voice?.append(buffer)
            }
            voice.requestPermission()
        }
    }

    // MARK: - Top bar

    private var topBar: some View {
        HStack(spacing: 0) {
            // グリッドトグル
            overlayToggleButton(
                icon: camera.showGrid ? "grid" : "square.dashed",
                action: { camera.showGrid.toggle() }
            )

            Spacer()

            // ズームコントロール
            HStack(spacing: 4) {
                zoomButton(icon: "minus.circle.fill") {
                    camera.zoomOut()
                    baseZoom = camera.zoomFactor
                }

                Text(String(format: "%.1fx", camera.zoomFactor))
                    .font(.system(.callout, design: .monospaced, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(minWidth: 52)
                    .contentTransition(.numericText())

                zoomButton(icon: "plus.circle.fill") {
                    camera.zoomIn()
                    baseZoom = camera.zoomFactor
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.black.opacity(0.45))
            .clipShape(Capsule())

            Spacer()

            // クロスヘアトグル
            overlayToggleButton(
                icon: camera.showCrosshair ? "plus.circle.fill" : "plus.circle",
                action: { camera.showCrosshair.toggle() }
            )
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .background(.black.opacity(0.4))
    }

    private func overlayToggleButton(icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
        }
    }

    private func zoomButton(icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
        }
    }

    // MARK: - Bottom bar（ランドスケープ: スライダー + 録画ボタンを1行に）

    private var bottomBar: some View {
        HStack(spacing: 16) {
            if showControls {
                ControlPanelView(camera: camera)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                Spacer()
            }
            recordButton
                .padding(.trailing, 8)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.black.opacity(0.65))
    }

    private var recordButton: some View {
        Button {
            camera.toggleRecording()
        } label: {
            ZStack {
                Circle()
                    .stroke(.white, lineWidth: 3)
                    .frame(width: 72, height: 72)

                if camera.isRecording {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(.red)
                        .frame(width: 28, height: 28)
                } else {
                    Circle()
                        .fill(.red)
                        .frame(width: 60, height: 60)
                }
            }
        }
        .animation(.spring(duration: 0.2), value: camera.isRecording)
    }

    // MARK: - REC indicator

    private var recIndicator: some View {
        VStack {
            HStack(spacing: 6) {
                Circle()
                    .fill(.red)
                    .frame(width: 8, height: 8)
                    .opacity(0.9)
                Text("REC \(camera.recordingDurationText)")
                    .font(.system(.caption, design: .monospaced, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.black.opacity(0.65))
            .clipShape(Capsule())

            Spacer()
        }
        .padding(.top, 64)
        .allowsHitTesting(false)
    }

    // MARK: - Voice indicator

    private var voiceIndicator: some View {
        VStack {
            Spacer()
            HStack(spacing: 5) {
                Image(systemName: "mic.fill")
                    .font(.caption2)
                    .foregroundStyle(.green)
                Text("音声待機中")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.black.opacity(0.65))
            .clipShape(Capsule())
            .padding(.bottom, 8)
        }
        .allowsHitTesting(false)
    }

    // MARK: - Permission error overlay

    private func permissionErrorOverlay(message: String) -> some View {
        ZStack {
            Color.black.opacity(0.85).ignoresSafeArea()

            VStack(spacing: 20) {
                Image(systemName: "camera.fill")
                    .font(.system(size: 52))
                    .foregroundStyle(.gray)

                Text(message)
                    .font(.body)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 24)

                Button("設定を開く") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    // MARK: - Pinch gesture

    private var pinchGesture: some Gesture {
        MagnificationGesture()
            .onChanged { scale in
                let newZoom = (baseZoom * scale).clamped(to: 1.0...camera.maxZoom)
                camera.zoomFactor = newZoom
            }
            .onEnded { scale in
                baseZoom = (baseZoom * scale).clamped(to: 1.0...camera.maxZoom)
                camera.zoomFactor = baseZoom
            }
    }
}

#Preview {
    ContentView()
}
