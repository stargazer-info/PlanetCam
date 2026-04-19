//
//  ShootingLogWriter.swift
//  PlanetCam
//
//  SER録画の撮影条件をテキストファイルに書き出す。
//  SERと同名・拡張子 .txt でDocumentsに保存する。
//

import Foundation
import CoreGraphics

struct ShootingConditions {
    let iso: Float
    let shutterSpeed: Double
    let colorTemperature: Float
    let isManualWhiteBalance: Bool
    let zoomFactor: CGFloat
    let frameRate: Int32
}

final class ShootingLogWriter {

    func write(serURL: URL, frameCount: Int32, duration: Double, conditions: ShootingConditions) {
        let txtURL = serURL.deletingPathExtension().appendingPathExtension("txt")

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss z"
        formatter.timeZone = .current
        let dateStr = formatter.string(from: Date())

        let ssText: String
        let ss = conditions.shutterSpeed
        if ss >= 1.0 {
            ssText = String(format: "%.1fs", ss)
        } else {
            ssText = "1/\(Int((1.0 / ss).rounded()))s"
        }

        let wbText = conditions.isManualWhiteBalance
            ? "Manual \(Int(conditions.colorTemperature))K"
            : "Auto"

        let content = """
            File:          \(serURL.lastPathComponent)
            Date:          \(dateStr)

            ISO:           \(Int(conditions.iso))
            Shutter Speed: \(ssText)
            White Balance: \(wbText)
            Zoom:          \(String(format: "%.1f", conditions.zoomFactor))x
            Frame Rate:    \(conditions.frameRate) fps
            Frame Count:   \(frameCount)
            Duration:      \(String(format: "%.1f", duration))s
            """

        try? content.write(to: txtURL, atomically: true, encoding: .utf8)
    }
}
