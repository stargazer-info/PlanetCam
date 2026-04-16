//
//  SERPlayerView.swift
//  PlanetCam
//
//  SER ファイルをフレーム単位で再生するフルスクリーンビュー。
//  シークスライダー・1フレーム送り/戻し・再生/一時停止を提供する。
//

import SwiftUI

struct SERPlayerView: View {

    let url: URL
    @Environment(\.dismiss) private var dismiss
    @State private var player: SERPlayer?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let player {
                VStack(spacing: 0) {
                    topBar(player: player)
                    frameView(player: player)
                    controls(player: player)
                }
            } else {
                ProgressView("読み込み中…")
                    .foregroundStyle(.white)
            }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(true)
        .onAppear {
            player = SERPlayer(url: url)
        }
        .onDisappear {
            player?.pause()
        }
    }

    // MARK: - Top bar

    private func topBar(player: SERPlayer) -> some View {
        HStack {
            Button {
                player.pause()
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.white.opacity(0.8))
            }

            Spacer()

            Text("フレーム \(player.currentFrameIndex + 1) / \(player.frameCount)")
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.white.opacity(0.7))
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    // MARK: - Frame display

    private func frameView(player: SERPlayer) -> some View {
        GeometryReader { geo in
            if let img = player.currentImage {
                Image(decorative: img, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .frame(width: geo.size.width, height: geo.size.height)
            } else {
                Color.black
            }
        }
    }

    // MARK: - Controls

    private func controls(player: SERPlayer) -> some View {
        VStack(spacing: 12) {
            // シークスライダー
            Slider(
                value: Binding(
                    get: { Double(player.currentFrameIndex) },
                    set: { player.currentFrameIndex = Int($0.rounded()) }
                ),
                in: 0...Double(max(player.frameCount - 1, 1)),
                step: 1
            )
            .tint(.white)
            .padding(.horizontal, 20)

            // 再生コントロール
            HStack(spacing: 40) {
                Button {
                    player.stepBackward()
                } label: {
                    Image(systemName: "backward.frame.fill")
                        .font(.title2)
                        .foregroundStyle(.white)
                }

                Button {
                    if player.isPlaying {
                        player.pause()
                    } else {
                        player.play()
                    }
                } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 36))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                }

                Button {
                    player.stepForward()
                } label: {
                    Image(systemName: "forward.frame.fill")
                        .font(.title2)
                        .foregroundStyle(.white)
                }
            }
        }
        .padding(.vertical, 16)
        .background(.black.opacity(0.6))
    }
}
