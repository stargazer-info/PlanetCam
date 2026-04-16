//
//  SERLibraryView.swift
//  PlanetCam
//
//  Documents フォルダ内の SER ファイル一覧を表示するシート。
//  タップで SERPlayerView を全画面表示し、左スワイプで削除できる。
//

import SwiftUI

struct SERLibraryView: View {

    @Environment(\.dismiss) private var dismiss
    @State private var files: [SERFileInfo] = []
    @State private var selectedURL: URL?

    var body: some View {
        NavigationStack {
            Group {
                if files.isEmpty {
                    emptyState
                } else {
                    fileList
                }
            }
            .navigationTitle("録画ライブラリ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }
                }
            }
        }
        .onAppear { loadFiles() }
        .fullScreenCover(item: $selectedURL) { url in
            SERPlayerView(url: url)
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Empty state

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "film.stack")
                .font(.system(size: 52))
                .foregroundStyle(.secondary)
            Text("録画がありません")
                .font(.headline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - File list

    private var fileList: some View {
        List {
            ForEach(files) { info in
                Button {
                    selectedURL = info.url
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(info.displayName)
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(.white)
                        HStack(spacing: 12) {
                            Text(info.dateText)
                            Text(info.sizeText)
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
            }
            .onDelete(perform: deleteFiles)
        }
        .listStyle(.plain)
    }

    // MARK: - Data

    private func loadFiles() {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let all = (try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
            options: []
        )) ?? []

        files = all
            .filter { $0.pathExtension.lowercased() == "ser" }
            .compactMap { SERFileInfo(url: $0) }
            .sorted { $0.modificationDate > $1.modificationDate }
    }

    private func deleteFiles(at offsets: IndexSet) {
        for i in offsets {
            try? FileManager.default.removeItem(at: files[i].url)
        }
        files.remove(atOffsets: offsets)
    }
}

// MARK: - SERFileInfo

struct SERFileInfo: Identifiable {
    let id = UUID()
    let url: URL
    let modificationDate: Date
    let fileSize: Int64

    init?(url: URL) {
        guard let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
              let date = vals.contentModificationDate else { return nil }
        self.url = url
        self.modificationDate = date
        self.fileSize = Int64(vals.fileSize ?? 0)
    }

    var displayName: String { url.lastPathComponent }

    var dateText: String {
        let f = DateFormatter()
        f.dateFormat = "MM/dd HH:mm"
        return f.string(from: modificationDate)
    }

    var sizeText: String {
        let gb = Double(fileSize) / 1_073_741_824
        if gb >= 1 { return String(format: "%.1f GB", gb) }
        let mb = Double(fileSize) / 1_048_576
        return String(format: "%.0f MB", mb)
    }
}

// MARK: - URL: Identifiable（fullScreenCover 用）

extension URL: @retroactive Identifiable {
    public var id: String { absoluteString }
}
