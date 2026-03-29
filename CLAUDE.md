# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Build & Run

ビルド・実行はXcodeから行う。CLIでのビルドは以下:

```bash
xcodebuild -project PlanetCam.xcodeproj -scheme PlanetCam -destination 'platform=iOS Simulator,name=iPhone 16' build
```

実機での実行はXcode (⌘R) を使用する。テストターゲットは存在しない。

## Swift Concurrency 設定

以下の2つのビルド設定が全ファイルに影響する:

- `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` — 明示的なアクター指定のないすべての型・メソッドが暗黙的に `@MainActor` になる
- `SWIFT_APPROACHABLE_CONCURRENCY = YES` — Swift 6.2 の緩和された並行性ルール (Xcode 26)

AVFoundation オブジェクト (`session`, `photoOutput`, `movieOutput`) は `nonisolated(unsafe)` で宣言し、`@CameraSessionActor` メソッドからアクセスする。

## アーキテクチャ

### 全体構成

```
ContentView (SwiftUI ルートビュー)
├── CameraPreviewView   AVCaptureVideoPreviewLayer をラップする UIViewRepresentable
├── OverlayView         Canvas でグリッド(3×3)とクロスヘアを描画、タッチ透過
└── ControlPanelView    ISO / SS の手動スライダー (CameraSliderRow)
        └── CameraManager (@Observable)  カメラ制御の唯一の状態ソース
```

### CameraManager の並行性モデル

- `CameraSessionActor` — `@globalActor` として定義したカスタムアクター。AVCaptureSession の排他制御に使用
- メインスレッドの状態変更 (`didSet`) → `scheduleApplyXxx()` でキャプチャ → `Task { @CameraSessionActor }` でデバイス設定を適用
- `doConfigureSession()` の順序は厳守: `beginConfiguration()` → `commitConfiguration()` → `startRunning()` の順。`startRunning()` を begin/commit ブロック内で呼ぶとクラッシュする

### フォーカス

コリメート法（接眼レンズからの平行光線）のため `lensPosition = 1.0` に固定。セッション起動後に `doLockFocusAtInfinity(device:)` を一度だけ呼ぶ。フォーカス変更 UI は存在しない。

### ControlPanelView のバインディング

- ISO: 離散ステップ `[100, 200, 400, 800, 1600, 3200, 6400]` を 0–1 の正規化インデックスに変換するカスタム Binding
- シャッタースピード: 1/4000s〜2s の対数スケール Binding

### ファイル追加

`PBXFileSystemSynchronizedRootGroup` を使用しているため、`PlanetCam/` ディレクトリに Swift ファイルを追加するだけで自動的にビルド対象に含まれる。`project.pbxproj` の編集は不要。

## 対象環境

- iOS 26.2以上
- 使用フレームワーク: AVFoundation, SwiftUI, Photos
- 動画フォーマット: H.264 MOV、1080p/60fps、OIS無効
