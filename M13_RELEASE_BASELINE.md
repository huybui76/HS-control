# M13 Release Baseline

Snapshot trước khi thay đổi bất cứ thứ gì cho M13.

## Snapshot nguồn

| Mục | Giá trị |
|---|---|
| Repo | git, `/Users/huy/DATA show/HS control` |
| Commit trước M13 | `d999bc5` (Initial commit) |
| Commit baseline M11+M12 | **`d0c396f`** — "M11 software hardening + M12 field validation" |
| Trạng thái làm việc | sạch (đã commit toàn bộ M11 + M12) |
| `graphify-out/` | đã thêm vào `.gitignore` (cache 7.7 MB, không thuộc source) |

`build/` và `.build/` đã được `.gitignore` loại trừ từ trước.

## Kiểm chứng baseline

```
swift test          → 269 tests / 43 suites PASS
swift build -c release → Build complete, 0 warning
```

## Thông tin build

| Mục | Giá trị |
|---|---|
| Ứng dụng | HS CONTROL |
| Bundle ID | `com.hs.control` |
| Version | `CFBundleShortVersionString` = **0.1.0** |
| Build | `CFBundleVersion` = **1** |
| Kiến trúc | **arm64** (Apple Silicon) |
| macOS tối thiểu (Info.plist) | **14.0** |
| Deployment target (`LC_BUILD_VERSION minos`) | **14.0** |
| Swift | 6.2.4 (swiftlang-6.2.4.1.4) |
| Xcode | 26.3 (Build 17C529) |
| macOS máy build | 15.8.1 (24H32) |
| Máy | MacBook Pro 18,2, Apple M1 Max, 32 GB |
| Package | `swift-tools-version: 6.0`, `platforms: [.macOS(.v14)]` |

## Trạng thái ký và Gatekeeper (baseline)

| Mục | Trạng thái |
|---|---|
| Danh tính ký khả dụng | **0** (`security find-identity -v -p codesigning`) |
| Developer ID Application | **KHÔNG CÓ** |
| Apple Development | **KHÔNG CÓ** |
| Tài khoản Apple trong Xcode | **KHÔNG CÓ** (`DVTDeveloperAccountManagerAppleIDLists` rỗng) |
| Notary profile | **KHÔNG CÓ** (`hscontrol-notary` không tồn tại) |
| Ký hiện tại | ad-hoc (`flags=0x2(adhoc)`, `TeamIdentifier=not set`) |
| Gatekeeper assessment | **TẮT** — `spctl --status` → `assessments disabled` |

> **Hệ quả:** M13-D…M13-G (Developer ID, notarization, Gatekeeper) **không thể thực hiện**
> trên máy này. Mọi kết quả `spctl` ở đây đều vô nghĩa vì assessment bị tắt.

## Bundle baseline (trước khi sửa)

```
Contents/Info.plist
Contents/MacOS/HSControl
Contents/PkgInfo
Contents/Resources/Assets.car
Contents/Resources/HSControl_HSControl.bundle/{Assets.car,Info.plist,Localizable.xcstrings,en.lproj,vi.lproj}
Contents/Resources/{en.lproj,vi.lproj}/Localizable.strings
Contents/_CodeSignature/CodeResources
```

Hai khiếm khuyết phát hiện ngay ở bước audit:

1. **Không có application icon** — `Info.plist` không có `CFBundleIconFile`, bundle không có `.icns`.
2. **Đường dẫn build tuyệt đối nhúng trong binary**:
   `/Users/huy/DATA show/HS control/.build/arm64-apple-macosx/release/HSControl_HSControl.bundle`

## Kết luận baseline

Baseline **PASS** về test/build. Nhưng audit bundle phát hiện **1 lỗi chặn phát hành (P0)**
và **1 thiếu sót phát hành (icon)** — chi tiết trong `M13_RELEASE_REPORT.md`.

Không sửa gì ngoài phạm vi đóng gói/ký.
