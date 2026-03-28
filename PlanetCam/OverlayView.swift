//
//  OverlayView.swift
//  PlanetCam
//

import SwiftUI

/// グリッドとクロスヘアを Canvas で描画するオーバーレイ
/// allowsHitTesting = false なのでタッチを素通りする
struct OverlayView: View {
    let showGrid: Bool
    let showCrosshair: Bool

    var body: some View {
        Canvas { context, size in
            if showGrid    { drawGrid(context: context, size: size) }
            if showCrosshair { drawCrosshair(context: context, size: size) }
        }
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }

    // MARK: - Grid (3×3)

    private func drawGrid(context: GraphicsContext, size: CGSize) {
        var path = Path()
        for col in 1..<3 {
            let x = size.width * CGFloat(col) / 3
            path.move(to: CGPoint(x: x, y: 0))
            path.addLine(to: CGPoint(x: x, y: size.height))
        }
        for row in 1..<3 {
            let y = size.height * CGFloat(row) / 3
            path.move(to: CGPoint(x: 0, y: y))
            path.addLine(to: CGPoint(x: size.width, y: y))
        }
        context.stroke(path, with: .color(.white.opacity(0.35)), lineWidth: 0.5)
    }

    // MARK: - Crosshair (中央, ギャップあり)

    private func drawCrosshair(context: GraphicsContext, size: CGSize) {
        let cx = size.width  / 2
        let cy = size.height / 2
        let arm: CGFloat = 44
        let gap: CGFloat = 10

        var path = Path()
        // Horizontal
        path.move(to: CGPoint(x: cx - arm, y: cy))
        path.addLine(to: CGPoint(x: cx - gap, y: cy))
        path.move(to: CGPoint(x: cx + gap, y: cy))
        path.addLine(to: CGPoint(x: cx + arm, y: cy))
        // Vertical
        path.move(to: CGPoint(x: cx, y: cy - arm))
        path.addLine(to: CGPoint(x: cx, y: cy - gap))
        path.move(to: CGPoint(x: cx, y: cy + gap))
        path.addLine(to: CGPoint(x: cx, y: cy + arm))

        context.stroke(path, with: .color(.red.opacity(0.85)), lineWidth: 1.5)
    }
}
