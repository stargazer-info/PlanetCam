//
//  ControlPanelView.swift
//  PlanetCam
//

import SwiftUI

/// ISO / シャッタースピードの手動コントロールパネル
struct ControlPanelView: View {
    @Bindable var exposure: CameraExposureController
    var isRecording: Bool = false

    var body: some View {
        HStack(spacing: 24) {
            // ISO
            CameraSliderRow(
                label: "ISO",
                value: isoBinding,
                displayValue: "\(Int(exposure.isoValue))",
                color: .yellow
            )

            // シャッタースピード (約2倍刻み 1/4000s〜1/125s)
            CameraSliderRow(
                label: "SS",
                value: shutterBinding,
                displayValue: exposure.currentShutterText,
                color: .orange
            )

        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .disabled(isRecording)
        .opacity(isRecording ? 0.4 : 1.0)
    }

    // MARK: - ISO ステップバインディング（100, 200, 400, 800, ... 倍数ステップ）

    private let isoSteps: [Float] = [100, 200, 400, 800, 1600, 3200, 6400]

    /// デバイスの ISO 範囲内に収まるステップのみ返す
    private var availableISOSteps: [Float] {
        isoSteps.filter { $0 >= exposure.isoRange.lowerBound && $0 <= exposure.isoRange.upperBound }
    }

    private var isoBinding: Binding<Double> {
        let steps = availableISOSteps
        guard steps.count > 1 else { return .constant(0) }
        return Binding(
            get: {
                let nearest = steps.enumerated()
                    .min { abs($0.element - exposure.isoValue) < abs($1.element - exposure.isoValue) }
                return Double(nearest?.offset ?? 0) / Double(steps.count - 1)
            },
            set: { v in
                let idx = Int((v * Double(steps.count - 1)).rounded())
                    .clamped(to: 0...(steps.count - 1))
                exposure.isoValue = steps[idx]
            }
        )
    }

    // MARK: - Shutter speed step binding (1/4000s〜1/125s、約2倍刻み)

    private let ssSteps: [Double] = [1/4000.0, 1/2000.0, 1/1000.0, 1/500.0, 1/250.0, 1/125.0, 1/60.0, 1/30.0, 1/15.0]

    private var shutterBinding: Binding<Double> {
        let steps = ssSteps
        return Binding(
            get: {
                let nearest = steps.enumerated()
                    .min { abs($0.element - exposure.shutterSpeed) < abs($1.element - exposure.shutterSpeed) }
                return Double(nearest?.offset ?? 0) / Double(steps.count - 1)
            },
            set: { v in
                let idx = Int((v * Double(steps.count - 1)).rounded())
                    .clamped(to: 0...(steps.count - 1))
                exposure.shutterSpeed = steps[idx]
            }
        )
    }
}

// MARK: - Slider row

struct CameraSliderRow: View {
    let label: String
    let value: Binding<Double>
    let displayValue: String
    let color: Color

    var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(.caption, design: .monospaced, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 50, alignment: .leading)

            Slider(value: value)
                .tint(color)

            Text(displayValue)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.white)
                .frame(width: 58, alignment: .trailing)
        }
    }
}

// MARK: - Comparable clamp helper

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
