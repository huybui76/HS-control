# M11 Baseline

Ghi lại trạng thái TRƯỚC khi sửa bất cứ dòng nào cho M11.

## Environment

| Mục | Giá trị |
|---|---|
| macOS | 15.8.1 (24H32), arm64 |
| Swift | 6.2.4 (swiftlang-6.2.4.1.4, clang-1700.6.4.2) |
| Target | arm64-apple-macos15.0 |
| Package | `swift-tools-version: 6.0`, `.macOS(.v14)` |
| ffmpeg | `/opt/homebrew/bin/ffmpeg` (có) |
| Developer ID | KHÔNG có |

## Automated tests

```
swift test
→ 159 tests / 26 suites, PASS
```

## Build

```
swift build -c release
→ Build complete
→ 5 warning(s)  ← xem dưới
```

### Warnings tồn tại ở baseline

1. `Sources/HSControlCore/MIDI/MIDIClassifier.swift:2` — `file is part of module 'HSControlCore'; ignoring import`
2. `Sources/HSControlCore/Audio/AudioEngine.swift:217` — `reference to captured var 'self' in concurrently-executing code`
3. `Sources/HSControlCore/Audio/AudioProbe.swift:29` — `left side of nil coalescing operator '??' has non-optional type 'Int64'`
4. `Sources/HSControlCore/OSC/OSCReceiver.swift:290` — `'init(cString:)' is deprecated`
5. `Sources/HSControlCore/OSC/OSCReceiver.swift:291` — `'init(cString:)' is deprecated`

> README (M1–M10) ghi "release build sạch warning". Baseline thực tế KHÔNG sạch: có 5 warning.
> Đã sửa hết trong M11; sau khi sửa con số là 0.

## App bundle

```
./Scripts/build-app.sh
→ build/HS CONTROL.app dựng thành công
→ ký ad-hoc
```

## DMG

```
./Scripts/make-dmg.sh
→ build/HS CONTROL-0.1.0.dmg, hdiutil verify VALID
```

## App launch

- Khởi động: cửa sổ chính 1440×860 hiện đúng.
- SMALL mở từ menu Công cụ: 454×468.

## Kích thước source

| Mục | Giá trị |
|---|---|
| File lớn nhất | 455 dòng (`AppModel.swift`) |
| File > 500 dòng | 0 |
| Tổng dòng | 16.187 (Sources + Tests) |

## Kiến trúc bị cấm

```
mainAudioSongID / offsetFrames / MainAudioEngine
→ chỉ xuất hiện trong comment "KHÔNG có ..." và trong test khẳng định chúng KHÔNG tồn tại.
→ không có khai báo thật.
```

## Kết luận baseline

Baseline **PASS** về test/build/DMG, nhưng có 5 warning chưa được ghi nhận đúng trong README.
Không có regression chặn M11 → được phép bắt đầu audit.

## Ghi chú môi trường

- Không có MIDI hardware, không có Resolume → phần hardware validation sẽ là `NOT HARDWARE TESTED`.
- Không có Developer ID → notarization `BLOCKED`.
