//
//  SERWriter.swift
//  PlanetCam
//
//  SER（LUCAM-RECORDER）形式での動画書き込み。
//  Planet Stacker X / PSS などの惑星スタッキングソフトで直接読み込み可能。
//
//  フォーマット仕様（178バイト固定ヘッダー）:
//    Offset  0, 14: FileID = "LUCAM-RECORDER"
//    Offset 14,  4: LuID = 0
//    Offset 18,  4: ColorID = 101 (BGR)
//    Offset 22,  4: LittleEndian = 1
//    Offset 26,  4: ImageWidth
//    Offset 30,  4: ImageHeight
//    Offset 34,  4: PixelDepthPerPlane = 8
//    Offset 38,  4: FrameCount（finish() でパッチ）
//    Offset 42, 40: Observer（空）
//    Offset 82, 40: Instrument = "PlanetCam"
//    Offset122, 40: Telescope（空）
//    Offset162,  8: DateTime（100ns単位、SERエポック基準）
//    Offset170,  8: DateTimeUTC
//  フレームデータ: Width × Height × 3バイト（BGR各8bit）× FrameCount
//  トレーラー: 8バイト × FrameCount（タイムスタンプ）
//

import Accelerate
import Foundation
import CoreVideo
import CoreMedia

final class SERWriter {

    // MARK: - SER 定数

    /// BGR ピクセル順の ColorID
    nonisolated static let colorIDBGR: Int32 = 101

    /// SER エポック（0001-01-01）と Unix エポック（1970-01-01）の差（100 ns 単位）
    nonisolated static let unixToSEREpoch: UInt64 = 621_355_968_000_000_000

    nonisolated static let headerSize: UInt64 = 178

    // MARK: - 状態
    // videoQueue（nonisolated）から writeFrame を呼ぶため全プロパティを nonisolated(unsafe) で宣言

    nonisolated(unsafe) private(set) var outputURL: URL?
    nonisolated(unsafe) private var fileHandle: FileHandle?
    nonisolated(unsafe) private(set) var frameCount: Int32 = 0

    nonisolated(unsafe) private var width: Int32 = 0
    nonisolated(unsafe) private var height: Int32 = 0
    nonisolated(unsafe) private var headerWritten = false

    /// フレームごとのタイムスタンプ（トレーラー用）
    nonisolated(unsafe) private var timestamps: [UInt64] = []

    /// BGRA→BGR 変換用の事前確保バッファ（毎フレームの heap 確保を避ける）
    nonisolated(unsafe) private var bgrBuffer: UnsafeMutablePointer<UInt8>?
    nonisolated(unsafe) private var bgrBufferSize: Int = 0

    // MARK: - 開始・終了

    /// SER ファイルを Documents ディレクトリに作成し、書き込みを開始する。
    func start() throws -> URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let name = "PlanetCam_\(Int(Date().timeIntervalSince1970)).ser"
        let url = dir.appendingPathComponent(name)
        outputURL = url
        FileManager.default.createFile(atPath: url.path, contents: nil)
        fileHandle = try FileHandle(forWritingTo: url)
        return url
    }

    /// フレームを SER 形式で書き込む。
    /// roi を指定するとその矩形領域だけをクロップして書き込む（ズームROI録画用）。
    /// captureOutput コールバック（バックグラウンドキュー）から呼ぶこと。
    @discardableResult
    nonisolated func writeFrame(_ pixelBuffer: CVPixelBuffer, presentationTime: CMTime, roi: CGRect? = nil) -> Bool {
        let fullW = CVPixelBufferGetWidth(pixelBuffer)
        let fullH = CVPixelBufferGetHeight(pixelBuffer)

        // ROI のピクセル座標（roi 未指定時はフレーム全体）
        let startX: Int
        let startY: Int
        let w: Int
        let h: Int
        if let roi {
            startX = Int(roi.origin.x)
            startY = Int(roi.origin.y)
            w      = Int(roi.width)
            h      = Int(roi.height)
        } else {
            startX = 0; startY = 0; w = fullW; h = fullH
        }

        // 初回フレームでヘッダーを書き込み、変換バッファを確保
        if !headerWritten {
            width = Int32(w)
            height = Int32(h)
            let needed = w * h * 3
            bgrBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: needed)
            bgrBufferSize = needed
            timestamps.reserveCapacity(3_600) // 60fps × 60s 分
            do {
                try fileHandle?.write(contentsOf: makeHeader(startDate: Date()))
            } catch {
                return false
            }
            headerWritten = true
        }

        guard let fh = fileHandle, let buf = bgrBuffer else { return false }

        // BGRA ピクセルバッファを BGR に変換（ROI 範囲のみ）
        // vImageConvert_BGRA8888toBGR888 は SIMD 最適化済みで手動ループより大幅に高速
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else { return false }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)

        // ROI の先頭アドレスを srcBuffer の data として渡す。
        // rowBytes には元の bytesPerRow を渡すことで行間の余白を正しくスキップする。
        var srcBuffer = vImage_Buffer(
            data: base.advanced(by: startY * bytesPerRow + startX * 4),
            height: vImagePixelCount(h),
            width:  vImagePixelCount(w),
            rowBytes: bytesPerRow
        )
        var dstBuffer = vImage_Buffer(
            data: buf,
            height: vImagePixelCount(h),
            width:  vImagePixelCount(w),
            rowBytes: w * 3
        )
        // BGRA→BGR は「末尾の A を除去」するだけで RGBA→RGB と同じメモリ操作。
        // vImageConvert_RGBA8888toRGB888 は [x0][x1][x2][x3] → [x0][x1][x2] を行うため
        // BGRA入力に適用すると [B][G][R][A] → [B][G][R] = BGR が得られる。
        vImageConvert_RGBA8888toRGB888(&srcBuffer, &dstBuffer, 0)

        // コピーなしで書き込み
        do {
            try fh.write(contentsOf: Data(bytesNoCopy: buf, count: bgrBufferSize, deallocator: .none))
        } catch {
            return false
        }

        // タイムスタンプ記録（SER エポック基準の 100 ns 単位）
        let ticks = UInt64(max(0, CMTimeGetSeconds(presentationTime)) * 10_000_000)
                  + Self.unixToSEREpoch
        timestamps.append(ticks)
        frameCount += 1
        return true
    }

    /// 録画を終了する。トレーラーを書き込み、ヘッダのフレーム数を更新してファイルを閉じる。
    /// 戻り値: 完成した SER ファイルの URL（異常時は nil）
    func finish() -> URL? {
        guard let fh = fileHandle, let url = outputURL, headerWritten else {
            try? fileHandle?.close()
            fileHandle = nil
            cleanup()
            return nil
        }

        // トレーラー: 各フレームのタイムスタンプ（8 バイト × フレーム数）
        for var ts in timestamps {
            try? fh.write(contentsOf: Data(bytes: &ts, count: 8))
        }

        // ヘッダのフレームカウント（オフセット 38）をパッチ
        try? fh.seek(toOffset: 38)
        var count = frameCount
        try? fh.write(contentsOf: Data(bytes: &count, count: 4))

        try? fh.close()
        fileHandle = nil
        cleanup()

        return url
    }

    deinit {
        try? fileHandle?.close()
        cleanup()
    }

    // MARK: - Private

    private func cleanup() {
        bgrBuffer?.deallocate()
        bgrBuffer = nil
        bgrBufferSize = 0
    }

    nonisolated private func makeHeader(startDate: Date) -> Data {
        var h = Data(repeating: 0, count: 178)

        // FileID: "LUCAM-RECORDER"（14バイト）
        "LUCAM-RECORDER".utf8.enumerated().forEach { h[$0.offset] = $0.element }

        // LuID = 0（既にゼロ）

        // ColorID = BGR (101)
        writeInt32(Self.colorIDBGR, into: &h, at: 18)

        // LittleEndian = 1
        writeInt32(1, into: &h, at: 22)

        // Width / Height
        writeInt32(width,  into: &h, at: 26)
        writeInt32(height, into: &h, at: 30)

        // PixelDepthPerPlane = 8
        writeInt32(8, into: &h, at: 34)

        // FrameCount = 0（finish() でパッチ）

        // Instrument = "PlanetCam"（オフセット 82）
        "PlanetCam".utf8.enumerated().forEach { h[82 + $0.offset] = $0.element }

        // DateTime / DateTimeUTC（オフセット 162, 170）
        var ticks = dateTo100nsTicks(startDate)
        withUnsafeBytes(of: &ticks) {
            h.replaceSubrange(162..<170, with: $0)
            h.replaceSubrange(170..<178, with: $0)
        }

        return h
    }

    nonisolated private func writeInt32(_ value: Int32, into data: inout Data, at offset: Int) {
        var v = value
        withUnsafeBytes(of: &v) { data.replaceSubrange(offset..<(offset + 4), with: $0) }
    }

    nonisolated private func dateTo100nsTicks(_ date: Date) -> UInt64 {
        UInt64(max(0, date.timeIntervalSince1970) * 10_000_000) + Self.unixToSEREpoch
    }
}
