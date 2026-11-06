# RELEASE CHECKLIST — HS CONTROL

Phiên bản: **0.1.0** (build 1)
Ngày: 2026-11-06
Trạng thái tổng: **BLOCKED ở bước Signing/Notarization** (không có Developer ID).

Đánh dấu: `[x]` = đã thực sự kiểm chứng · `[ ]` = chưa/không thể · `[~]` = làm được một phần

---

## Build

- [x] Clean release build (`swift build -c release`)
- [x] 269 / 43 tests pass
- [x] 0 warnings
- [x] architecture verified — arm64
- [x] deployment target verified — minos 14.0 (`LC_BUILD_VERSION`)

## Bundle

- [x] bundle ID correct — `com.hs.control`
- [x] resources complete — `Assets.car`, `.lproj` vi/en, SPM bundle
- [x] localization complete — 182/182 khoá, parity vi↔en
- [x] no development paths — đã scrub `/Users/huy/...`, kiểm lại bằng `strings`
- [x] no debug dependencies — chỉ framework hệ thống (`otool -L`)
- [x] application icon — `Support/AppIcon.icns` → `CFBundleIconFile=AppIcon`

## Signing

- [ ] Developer ID Application — **KHÔNG CÓ CHỨNG CHỈ**
- [ ] valid Team ID — **không có** (`TeamIdentifier=not set`)
- [x] signature verified — `codesign --verify --deep --strict` → *valid on disk*
- [x] entitlements audited — **không cần entitlement nào** (non-sandbox)
- [x] nested code verified — không có helper app/framework lồng

## Notarization

- [ ] submission successful — **không thể** (chưa có chứng chỉ)
- [ ] notarization accepted — **không thể**
- [ ] ticket stapled — **không thể**
- [ ] Gatekeeper assessment PASS — **NOT TESTED**, `spctl --status` = *assessments disabled*

## Distribution

- [x] DMG created — `build/HS CONTROL-0.1.0.dmg`
- [x] DMG verified — `hdiutil verify` VALID
- [x] SHA-256 generated — `e5b2ff57e1323cf340f40ece20528f412ad776b3459a2968990d07d320ef1b25`
- [~] clean installation tested — trên cùng máy, đã di chuyển `.build` bundle ra ngoài
- [x] application launches outside Xcode — chạy từ `/Applications`, 0 tham chiếu `.build`

## Functional smoke test

- [x] project opens
- [x] audio works
- [x] playback works
- [x] seek works
- [x] cues work
- [x] OSC works
- [x] MIDI path works
- [x] SMALL works (454×468, open/close/reopen)
- [x] persistence works (project + REC source)

---

## Blocker để chuyển sang PASS

Chẩn đoán M13.1 + M13.2 (2026-11-06): **vẫn 0 signing identity**, không có Apple account
trong Xcode, không có notary profile `HSControlNotary`. Gatekeeper = `assessments disabled`.

Yêu cầu bắt buộc: **Apple Developer Program** (trả phí). Tài khoản Apple miễn phí
**không** tạo được Developer ID.

1. Đăng nhập Apple Developer trong Xcode (cần **Apple Developer Program**).
2. Cài **Developer ID Application** certificate **kèm private key**; xác nhận bằng
   `security find-identity -v -p codesigning`.
3. `xcrun notarytool store-credentials HSControlNotary --apple-id ... --team-id ... --password ...`
   (nhập tương tác; không lưu mật khẩu vào script).
4. Chạy:
   ```bash
   CODESIGN_IDENTITY="Developer ID Application: Ten (TEAMID)" \
   NOTARY_PROFILE="HSControlNotary" Scripts/make-dmg.sh
   ```
5. Test cài đặt trên Mac thứ hai với Gatekeeper **bật** (không dùng `xattr -d`).
6. Điền Submission ID + Gatekeeper status vào `M13_RELEASE_REPORT.md`.

## Hạn chế phải giữ nguyên khi phát hành

- **Physical MIDI button/encoder interaction has NOT been hardware-tested.**
- Clean installation chưa thử trên máy thứ hai thật.
- CPU khi phát ~47 % (timeline redraw 60 Hz) — đã biết, không phải lỗi phát hành.
