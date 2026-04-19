//
//  HistogramView.swift
//  PlanetCam
//
//  輝度ヒストグラムをカメラ映像に重ねて表示する半透明オーバーレイ。
//

import SwiftUI

struct HistogramView: View {
    let bins: [Int]

    var body: some View {
        Canvas { ctx, size in
            let maxVal = bins.max() ?? 1
            guard maxVal > 0 else { return }
            let barWidth = size.width / CGFloat(bins.count)
            for (i, count) in bins.enumerated() {
                let height = CGFloat(count) / CGFloat(maxVal) * size.height
                let x = CGFloat(i) * barWidth
                let rect = CGRect(x: x, y: size.height - height,
                                  width: max(barWidth - 0.5, 0.5), height: height)
                ctx.fill(Path(rect), with: .color(.white.opacity(0.85)))
            }
        }
        .background(.black.opacity(0.3))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}
