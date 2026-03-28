//
//  ControlPanelView.swift
//  PlanetCam
//

import SwiftUI

/// ISO / シャッタースピード / フォーカスの手動コントロールパネル
struct ControlPanelView: View {
    @Bindable var camera: CameraManager

    var body: some View {
        VStack(spacing: 10) {
            // ISO (ログスケール)
            CameraSliderRow(
                label: "ISO",
                value: isoBinding,
                displayValue: "\(Int(camera.isoValue))",
                isManual: $camera.isManualExposure,
                color: .yellow
            )

            // シャッタースピード (ログスケール 1/4000s〜2s)
            CameraSliderRow(
                label: "SS",
                value: shutterBinding,
                displayValue: camera.currentShutterText,
                isManual: $camera.isManualExposure,
                color: .orange
            )

        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.black.opacity(0.65))
    }

    // MARK: - ISO ステップバインディング（100, 200, 400, 800, ... 倍数ステップ）

    private let isoSteps: [Float] = [100, 200, 400, 800, 1600, 3200, 6400]

    /// デバイスの ISO 範囲内に収まるステップのみ返す
    private var availableISOSteps: [Float] {
        isoSteps.filter { $0 >= camera.isoRange.lowerBound && $0 <= camera.isoRange.upperBound }
    }

    private var isoBinding: Binding<Double> {
        let steps = availableISOSteps
        guard steps.count > 1 else { return .constant(0) }
        return Binding(
            get: {
                // 現在値に最も近いステップのインデックスを正規化して返す
                let nearest = steps.enumerated()
                    .min { abs($0.element - camera.isoValue) < abs($1.element - camera.isoValue) }
                return Double(nearest?.offset ?? 0) / Double(steps.count - 1)
            },
            set: { v in
                let idx = Int((v * Double(steps.count - 1)).rounded())
                    .clamped(to: 0...(steps.count - 1))
                camera.isoValue = steps[idx]
            }
        )
    }

    // MARK: - Shutter speed step binding (1/4000s〜1/125s、約2倍刻み)

    private let ssSteps: [Double] = [1/4000.0, 1/2000.0, 1/1000.0, 1/500.0, 1/250.0, 1/125.0]

    private var shutterBinding: Binding<Double> {
        let steps = ssSteps
        return Binding(
            get: {
                let nearest = steps.enumerated()
                    .min { abs($0.element - camera.shutterSpeed) < abs($1.element - camera.shutterSpeed) }
                return Double(nearest?.offset ?? 0) / Double(steps.count - 1)
            },
            set: { v in
                let idx = Int((v * Double(steps.count - 1)).rounded())
                    .clamped(to: 0...(steps.count - 1))
                camera.shutterSpeed = steps[idx]
            }
        )
    }
}

// MARK: - Slider row

struct CameraSliderRow: View {
    let label: String
    let value: Binding<Double>
    let displayValue: String
    let isManual: Binding<Bool>
    let color: Color

    var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(.caption, design: .monospaced, weight: .semibold))
                .foregroundStyle(isManual.wrappedValue ? color : .gray)
                .frame(width: 50, alignment: .leading)

            Slider(value: value)
                .tint(isManual.wrappedValue ? color : .gray)
                .disabled(!isManual.wrappedValue)

            Text(displayValue)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.white)
                .frame(width: 58, alignment: .trailing)

            Button {
                isManual.wrappedValue.toggle()
            } label: {
                Text(isManual.wrappedValue ? "手動" : "自動")
                    .font(.system(.caption2, weight: .medium))
                    .foregroundStyle(isManual.wrappedValue ? color : .gray)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        (isManual.wrappedValue ? color : Color.gray).opacity(0.2)
                    )
                    .clipShape(Capsule())
            }
        }
    }
}

// MARK: - Comparable clamp helper

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
