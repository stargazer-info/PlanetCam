//
//  SERPlayer.swift
//  PlanetCam
//
//  SER ファイルの読み込みと再生状態を管理する @Observable クラス。
//  CADisplayLink で 30fps 再生を駆動し、BGR フレームデータを CGImage に変換して公開する。
//

import Foundation
import CoreGraphics
import QuartzCore

@Observable
final class SERPlayer: NSObject {

    // MARK: - メタデータ（初期化時に確定）

    let url: URL
    let width: Int
    let height: Int
    let frameCount: Int
    let frameSize: Int      // = width × height × 3（BGR 8bit）
    let fileSizeBytes: Int64

    /// 再生フレームレート（SER ヘッダに記録されないため固定値）
    static let frameRate: Double = 60.0

    // MARK: - 再生状態（@MainActor で変更）

    var currentFrameIndex: Int = 0 { didSet { loadFrame(currentFrameIndex) } }
    var isPlaying = false
    var currentImage: CGImage?

    // MARK: - Private

    private var fileHandle: FileHandle?
    private var displayLink: CADisplayLink?
    private var lastFrameTime: CFTimeInterval = 0

    private static let headerSize: Int = 178
    private static let colorSpace = CGColorSpaceCreateDeviceRGB()

    // MARK: - 初期化

    /// ヘッダを解析して初期化する。SER 以外や読み込み失敗時は nil を返す。
    init?(url: URL) {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }

        // FileID 確認（14バイト）
        let fileID = fh.readData(ofLength: 14)
        guard String(data: fileID, encoding: .utf8) == "LUCAM-RECORDER" else { return nil }

        // LuID をスキップ（4バイト）
        fh.seek(toFileOffset: 18)

        // ColorID（4バイト）
        let colorIDData = fh.readData(ofLength: 4)
        let colorID = colorIDData.withUnsafeBytes { $0.load(as: Int32.self) }
        // 100=RGB, 101=BGR のみサポート
        guard colorID == 100 || colorID == 101 else { return nil }

        // LittleEndian をスキップ（4バイト）、Width/Height を読む
        fh.seek(toFileOffset: 26)
        let wData = fh.readData(ofLength: 4)
        let hData = fh.readData(ofLength: 4)
        let w = Int(wData.withUnsafeBytes { $0.load(as: Int32.self) })
        let h = Int(hData.withUnsafeBytes { $0.load(as: Int32.self) })
        guard w > 0, h > 0 else { return nil }

        // PixelDepthPerPlane をスキップ（4バイト）、FrameCount
        fh.seek(toFileOffset: 38)
        let fcData = fh.readData(ofLength: 4)
        let fc = Int(fcData.withUnsafeBytes { $0.load(as: Int32.self) })
        guard fc > 0 else { return nil }

        self.url = url
        self.width = w
        self.height = h
        self.frameCount = fc
        self.frameSize = w * h * 3
        self.fileSizeBytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { Int64($0) } ?? 0

        super.init()

        // 初回フレームを表示
        loadFrame(0)
    }

    deinit {
        stopDisplayLink()
        try? fileHandle?.close()
    }

    // MARK: - 再生制御

    func play() {
        guard !isPlaying else { return }
        isPlaying = true
        lastFrameTime = 0
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 30, preferred: 30)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    func pause() {
        isPlaying = false
        stopDisplayLink()
    }

    func stepForward() {
        pause()
        currentFrameIndex = min(currentFrameIndex + 1, frameCount - 1)
    }

    func stepBackward() {
        pause()
        currentFrameIndex = max(currentFrameIndex - 1, 0)
    }

    // MARK: - CADisplayLink コールバック

    @objc private func tick(_ link: CADisplayLink) {
        let now = link.timestamp
        if lastFrameTime == 0 {
            lastFrameTime = now
        }
        let elapsed = now - lastFrameTime
        let frameDuration = 1.0 / Self.frameRate

        if elapsed >= frameDuration {
            lastFrameTime = now
            let next = currentFrameIndex + 1
            if next >= frameCount {
                // 末尾で停止
                pause()
                return
            }
            currentFrameIndex = next
        }
    }

    // MARK: - フレーム読み込み

    private func loadFrame(_ index: Int) {
        guard index >= 0, index < frameCount else { return }

        let offset = UInt64(Self.headerSize) + UInt64(index) * UInt64(frameSize)

        // FileHandle をキャッシュして再利用
        if fileHandle == nil {
            fileHandle = try? FileHandle(forReadingFrom: url)
        }
        guard let fh = fileHandle else { return }

        fh.seek(toFileOffset: offset)
        let data = fh.readData(ofLength: frameSize)
        guard data.count == frameSize else { return }

        currentImage = makeCGImage(from: data)
    }

    // MARK: - BGR → CGImage 変換

    private func makeCGImage(from bgrData: Data) -> CGImage? {
        // BGR → RGB バイトスワップ（BとRを入れ替える）
        var rgb = bgrData
        rgb.withUnsafeMutableBytes { ptr in
            let p = ptr.baseAddress!.assumingMemoryBound(to: UInt8.self)
            var i = 0
            while i < frameSize {
                let b = p[i]
                p[i] = p[i + 2] // R ← B
                p[i + 2] = b    // B ← R
                i += 3
            }
        }

        // CFData として渡すことで CGDataProvider がデータの所有権を保持する。
        // 生ポインターを渡す方式は SwiftUI が非同期で描画する際にダングリングポインターになるため NG。
        guard let provider = CGDataProvider(data: rgb as CFData) else { return nil }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 24,
            bytesPerRow: width * 3,
            space: Self.colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }
}
