//
//  ContentView.swift
//  PlanetCam
//

import SwiftUI
import UIKit

struct ContentView: View {
    @State private var camera = CameraManager()
    @State private var voice = VoiceCommandManager()
    @State private var isVoiceListening = false
    @State private var showControls = true
    @State private var baseZoom: CGFloat = 2.0
    @State private var showLibrary = false
    @State private var showHistogram = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // カメラプレビュー (タップで UI 表示切り替え、ピンチでズーム)
            CameraPreviewView(session: camera.cameraSession.session, zoomFactor: camera.zoom.zoomFactor)
                .ignoresSafeArea()
                .gesture(pinchGesture)
                .onTapGesture {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showControls.toggle()
                    }
                }

            // UI レイヤー
            VStack(spacing: 0) {
                if showControls {
                    topBar
                }

                Spacer()

                bottomBar
            }

            // REC インジケーター
            if camera.isRecording {
                recIndicator
            }

            // 音声コマンド待機インジケーター
            if isVoiceListening {
                voiceIndicator
            }

            // ヒストグラム（録画中・非表示時は除く）
            if showHistogram && !camera.isRecording {
                HistogramView(bins: camera.histogramBins)
                    .frame(width: 160, height: 60)
                    .padding(.leading, 16)
                    .padding(.bottom, 100)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .allowsHitTesting(false)
            }

            // 保存完了バナー
            if let name = camera.lastSERFileName {
                savedBanner(name: name)
            }

            // 権限エラー
            if let msg = camera.errorMessage {
                permissionErrorOverlay(message: msg)
            }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(true)
        .sheet(isPresented: $showLibrary) {
            SERLibraryView()
        }
        .onChange(of: camera.isRecording) { _, recording in
            if recording { showHistogram = false }
        }
        .onChange(of: camera.lastSERFileName) { _, name in
            guard name != nil else { return }
            Task {
                try? await Task.sleep(for: .seconds(3))
                camera.lastSERFileName = nil
            }
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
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
            voice.onListeningChanged = { listening in
                isVoiceListening = listening
            }
            voice.requestPermission()
        }
    }

    // MARK: - Top bar

    private var topBar: some View {
        HStack(spacing: 12) {
            // ライブラリボタン・ヒストグラムトグル（録画中は非表示）
            if !camera.isRecording {
                Button {
                    showLibrary = true
                } label: {
                    Image(systemName: "film.stack")
                        .font(.title3)
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                }

                Button {
                    showHistogram.toggle()
                } label: {
                    Image(systemName: "chart.bar.xaxis")
                        .font(.title3)
                        .foregroundStyle(showHistogram ? .yellow : .white)
                        .frame(width: 36, height: 36)
                }
                .padding(.leading, 4)
            }

            Spacer()

            // ズームコントロール
            HStack(spacing: 4) {
                zoomButton(icon: "minus.circle.fill") {
                    camera.zoom.zoomOut()
                    baseZoom = camera.zoom.zoomFactor
                }

                VStack(spacing: 1) {
                    Text(String(format: "%.1fx", camera.zoom.zoomFactor))
                        .font(.system(.callout, design: .monospaced, weight: .semibold))
                        .foregroundStyle(.white)
                        .contentTransition(.numericText())
                    if camera.captureSize != .zero {
                        Text(effectiveResolutionLabel)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.gray)
                    }
                }
                .frame(minWidth: 52)

                zoomButton(icon: "plus.circle.fill") {
                    camera.zoom.zoomIn()
                    baseZoom = camera.zoom.zoomFactor
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.black.opacity(0.45))
            .clipShape(Capsule())
            .disabled(camera.isRecording)
            .opacity(camera.isRecording ? 0.4 : 1.0)

            Spacer()

            // 録画時間
            CameraSliderRow(
                label: "REC",
                value: durationBinding,
                displayValue: durationLabel(camera.targetDuration),
                color: .red
            )
            .disabled(camera.isRecording)
            .opacity(camera.isRecording ? 0.4 : 1.0)
            .frame(width: 300)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.black.opacity(0.45))
            .clipShape(Capsule())
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .background(.black.opacity(0.4))
    }

    // MARK: - REC duration binding

    private let durationSteps: [Double] = [30, 60, 90, 120, 180, 300]

    private func durationLabel(_ secs: Double) -> String {
        let m = Int(secs) / 60
        let s = Int(secs) % 60
        return s == 0 ? "\(m):00" : "\(Int(secs))s"
    }

    private var durationBinding: Binding<Double> {
        let steps = durationSteps
        return Binding(
            get: {
                let nearest = steps.enumerated()
                    .min { abs($0.element - camera.targetDuration) < abs($1.element - camera.targetDuration) }
                return Double(nearest?.offset ?? 0) / Double(steps.count - 1)
            },
            set: { v in
                let idx = Int((v * Double(steps.count - 1)).rounded())
                    .clamped(to: 0...(steps.count - 1))
                camera.targetDuration = steps[idx]
            }
        )
    }

    private var effectiveResolutionLabel: String {
        let z = camera.zoom.zoomFactor
        let w = Int((camera.captureSize.width  / z).rounded())
        let h = Int((camera.captureSize.height / z).rounded())
        return "\(w)×\(h)"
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
                ControlPanelView(exposure: camera.exposure, isRecording: camera.isRecording)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                Spacer()
            }
            recordButton
                .padding(.trailing, 8)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(showControls ? .black.opacity(0.65) : .clear)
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
                Text("REC \(camera.remainingDurationText)")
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

    // MARK: - Saved banner

    private func savedBanner(name: String) -> some View {
        VStack {
            Spacer()
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text("保存完了: \(name)")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.black.opacity(0.75))
            .clipShape(Capsule())
            .padding(.bottom, 24)
        }
        .allowsHitTesting(false)
        .transition(.opacity)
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
                let newZoom = (baseZoom * scale).clamped(to: 1.0...camera.zoom.maxZoom)
                camera.zoom.zoomFactor = newZoom
            }
            .onEnded { scale in
                baseZoom = (baseZoom * scale).clamped(to: 1.0...camera.zoom.maxZoom)
                camera.zoom.zoomFactor = baseZoom
            }
    }
}

#Preview {
    ContentView()
}
