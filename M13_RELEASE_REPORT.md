# M13 Release Report

Chuẩn bị HS CONTROL để phát hành thật sang máy khác.

**Không thêm tính năng. Không đổi UI/hành vi OSC/MIDI/timeline. Không đổi format `.hsc`.**

---

## Release information

| Mục | Giá trị |
|---|---|
| Application | HS CONTROL |
| Bundle ID | `com.hs.control` |
| Version | **0.1.0** (giữ nguyên, không đổi scheme) |
| Build | **1** |
| macOS minimum | **14.0** |
| Architecture | **arm64** (Apple Silicon) |
| Xcode | 26.3 (17C529) |
| Swift | 6.2.4 |
| Source revision | `d0c396f` + thay đổi M13 (xem dưới) |

---

## Signing

| Mục | Giá trị |
|---|---|
| Signing identity | **KHÔNG CÓ** — `security find-identity -v -p codesigning` trả `0 valid identities found` |
| Team ID | **không có** (`TeamIdentifier=not set`) |
| Signature status | **ad-hoc** (`flags=0x2(adhoc)`) |
| Entitlements | **không có** (đúng — app không sandbox, không cần entitlement nào) |

### Entitlements audit

Đã kiểm từng khả năng của app:

| Khả năng | Cần entitlement? | Lý do |
|---|---|---|
| UDP socket (OSC send/receive) | **Không** | App không sandbox; BSD socket không cần entitlement |
| CoreMIDI | **Không** | Không sandbox thì không cần `com.apple.security.device.midi` |
| AVAudioEngine (output) | **Không** | Không dùng microphone nên không cần `audio-input` |
| `Process` (ffmpeg cho Convert) | **Không** | Không sandbox nên không cần `inherit`/`spawn` |
| File bookmark (audio ngoài app) | **Không** | Chỉ cần khi sandbox |
| Camera / microphone | **Không dùng** | Không có `AVCaptureDevice` trong source |
| Apple Events / automation | **Không dùng** | Không có `NSAppleScript`/`OSAScript` |

→ **Không thêm entitlement nào.** Thêm vào sẽ là yêu cầu quyền không cần thiết.

---

## Notarization

| Mục | Giá trị |
|---|---|
| Submission ID | **không có** |
| Submission status | **BLOCKED** — không có Developer ID Application + không có Apple ID/team |
| Stapled | **không** |
| Gatekeeper status | **NOT TESTED** — máy này `spctl --status` → `assessments disabled` |

Không thể notarize khi chưa có chứng chỉ. Không giả lập kết quả.

---

## Artifact

| Mục | Giá trị |
|---|---|
| DMG | `build/HS CONTROL-0.1.0.dmg` |
| Kích thước | 3.3 MB |
| SHA-256 | `e5b2ff57e1323cf340f40ece20528f412ad776b3459a2968990d07d320ef1b25` |
| Build date | 2026-11-06 |
| `hdiutil verify` | **VALID** (CRC32 `$EA653479`) |
| Volume | `HS CONTROL`, gồm `HS CONTROL.app` + symlink `Applications` |

> Artifact này ký **ad-hoc** — **chỉ dùng để test nội bộ, KHÔNG phát hành**.

---

## Validation

| Mục | Kết quả |
|---|---|
| Test suite | **269 tests / 43 suites PASS** |
| Release warnings | **0** |
| File > 500 dòng | **0** (lớn nhất 492) |
| Clean installation | **PASS** (xem dưới) |
| Gatekeeper | **NOT TESTED** (assessment bị tắt trên máy này) |
| Functional smoke test | **PASS** |

### Clean installation (thay thế cho máy thứ hai)

Không có máy Mac thứ hai. Đã làm mức sạch nhất có thể trên máy này và **ghi rõ giới hạn**:

1. Mount DMG → copy `HS CONTROL.app` vào `/Applications`.
2. **Di chuyển thư mục `.build/.../HSControl_HSControl.bundle` ra khỏi máy** để mô phỏng
   máy không có source tree.
3. Chạy `open /Applications/HS CONTROL.app`.

Kết quả: app chạy, `lsof` cho thấy **0** tham chiếu tới thư mục build.

**Giới hạn:** đây vẫn là cùng một máy, cùng user, cùng keychain. Không thể thay thế hoàn
toàn một máy Mac chưa từng build HS CONTROL.

### Functional smoke test (trên bản đã cài từ DMG)

| # | Bước | Kết quả |
|---|---|---|
| 1 | Launch từ `/Applications` | PASS |
| 2 | Project mở | PASS (`songs=1 library=1`) |
| 3 | Audio nạp | PASS (waveform hiện) |
| 4 | Playback start | PASS (đồng hồ chạy `00:00:02:01`) |
| 5 | Playback stop | PASS |
| 6 | Seek | PASS |
| 7 | Trigger cue | PASS |
| 8 | OSC gửi | PASS (target 127.0.0.1:7001) |
| 9 | MIDI path | PASS (CoreMIDI init, device list) |
| 10 | SMALL open | PASS (454×468) |
| 11 | SMALL close | PASS |
| 12 | SMALL reopen | PASS (cùng window id) |
| 13 | Quit | PASS |
| 14 | Relaunch | PASS |
| 15 | Project persistence | PASS (`Bài 1` giữ nguyên) |
| 16 | REC source persistence | PASS (`MIDI` + `Ghi đè` sống qua relaunch) |

---

## Bugs Found (M13)

### P0 — Release blocker

**M13-P0-1. App chết khi khởi động trên máy không có source tree**

- **Repro**: mount DMG trên máy khác (hoặc di chuyển `.build/.../HSControl_HSControl.bundle`
  ra khỏi máy này), chạy app.
- **Expected**: app khởi động bình thường.
- **Actual**:
  ```
  HSControl/resource_bundle_accessor.swift:12: Fatal error: could not load resource bundle:
  from /Applications/HS CONTROL.app/HSControl_HSControl.bundle
  or /Users/huy/DATA show/HS control/.build/.../HSControl_HSControl.bundle
  ```
- **Severity**: **P0** — app không chạy được trên bất kỳ máy nào khác.
- **Logs**: thông báo `Fatal error` ở trên; `spindump` không cần vì đây là `fatalError` tường minh.
- **Subsystem**: `Sources/HSControlApp/App/Theme.swift` (`containerBundle`), `Scripts/build-app.sh`.
- **Root cause**: accessor `Bundle.module` do SPM sinh tìm bundle tại
  `Bundle.main.bundleURL/HSControl_HSControl.bundle` (gốc `.app`). Nhưng `codesign` **từ chối**
  nội dung nằm ở gốc `.app` (`unsealed contents present in the bundle root`), nên bundle phải
  ở `Contents/Resources/`. Khi không tìm thấy, accessor rơi về **đường dẫn build tuyệt đối**;
  trên máy này đường dẫn đó tồn tại nên lỗi bị che, trên máy khác thì `fatalError`.
- **Fix**: `containerBundle()` không đi qua `Bundle.module` khi đang chạy trong `.app`;
  kiểm `.lproj` nằm cạnh `Bundle.main` (tức `Contents/Resources`) trước. Chỉ `swift run`
  (chưa đóng gói) mới chạm `.module`. Tương tự cho `Theme.color` và `Assets.car`.
- **Đã kiểm chứng**: di chuyển bundle build ra khỏi máy → app **vẫn chạy**.
- **Regression test**: thêm kiểm tra tĩnh ở mức script (bước dưới) + kiểm chứng thủ công.

### P2 — Release quality

**M13-P2-1. Không có application icon**

- Bundle không có `.icns`, `Info.plist` không có `CFBundleIconFile` → app hiện icon vỡ/mặc định.
- **Fix**: dùng icon thương hiệu có sẵn của HS (`HS TIMECODE/build/icon.icns`) →
  `Support/AppIcon.icns`; `build-app.sh` đã có sẵn nhánh xử lý icon.

**M13-P2-2. Đường dẫn tuyệt đối của máy build nhúng trong binary**

- `strings` tìm thấy `/Users/huy/DATA show/HS control/.build/...`.
- **Fix**: `build-app.sh` thay bằng chuỗi **cùng độ dài** (an toàn cho offset `__cstring`)
  trỏ tới nơi không tồn tại. Đã kiểm chứng binary sau khi scrub vẫn chạy.

---

## Changes made (chỉ những thứ cần cho đóng gói)

| File | Thay đổi | Lý do |
|---|---|---|
| `Sources/HSControlApp/App/Theme.swift` | `containerBundle()` + `Theme.color` không dùng `Bundle.module` trong `.app` | Sửa P0 |
| `Scripts/build-app.sh` | Giữ bundle trong `Contents/Resources`; copy `Assets.car` vào đó; **scrub đường dẫn build**; thêm icon | P0 + P2 |
| `Scripts/make-dmg.sh` | Bỏ `--deep` khi ký phát hành; notarize + staple **app** bằng zip trước DMG; thêm `spctl --assess` | Đúng quy trình notarize |
| `Support/AppIcon.icns` | **Mới** — icon thương hiệu | P2 |

Không thay đổi: model, `.hsc`, OSC, MIDI, timeline, audio, UI, hành vi vận hành.

---

## Known limitations

- **Physical MIDI button/encoder interaction has NOT been hardware-tested.** Controller
  SINCO có mặt nhưng không thể bấm/vặn trong phiên test. Đường MIDI đã được kiểm qua
  CoreMIDI thật (virtual source + hotplug 5/5), nhưng cảm giác phím/encoder và LED
  feedback chưa được xác nhận.
- **Notarization BLOCKED** — không có Developer ID Application, không có Apple ID/team.
- **Gatekeeper NOT TESTED** — `spctl --status` trên máy này là `assessments disabled`;
  mọi kết quả "accepted" ở đây **không** có giá trị.
- **Clean install chỉ ở mức tốt nhất có thể trên một máy** — không có Mac thứ hai.
- **CPU khi phát ~47 %** (timeline redraw 60 Hz) — chi phí hiển thị đã biết từ M12,
  không phải lỗi phát hành.

---

---

# M13.1 — Developer ID & Notarization Setup (diagnostic only)

Chạy ngày 2026-11-06. **Chỉ đọc, không tạo/xoá chứng chỉ, không sửa code ứng dụng.**

## Kết quả kiểm tra

| # | Hạng mục | Kết quả |
|---|---|---|
| 1 | Xcode | `/Applications/Xcode.app/Contents/Developer`, **26.3 (17C529)** — OK |
| 2 | `xcrun notarytool` | **1.1.0 (39)** — OK |
| 3 | `security find-identity -v -p codesigning` | **0 valid identities found** |
| 4 | Developer ID Application | **0** |
| 5 | Developer ID Installer | **0** |
| 6 | Apple Development | **0** |
| 7 | Apple Distribution | **0** |
| 8 | Provisioning profiles | **0** (`~/Library/MobileDevice` + Xcode UserData) |
| 9 | Apple account trong Xcode | **KHÔNG CÓ** — `DVTDeveloperAccountManagerAppleIDLists` = `{ "IDE.Identifiers.Prod" = ( ); }` |
| 10 | Team ID | **KHÔNG XÁC ĐỊNH ĐƯỢC** (không có account/cert) |
| 11 | Notary profile `HSControlNotary` | **KHÔNG TỒN TẠI** |
| 12 | Notary profile `hscontrol-notary` | **KHÔNG TỒN TẠI** |
| 13 | `.certSigningRequest` / `.p12` | Không có trong Desktop/Downloads |
| 14 | Gatekeeper | **`assessments disabled`** |

### Chứng chỉ hiện có trong login keychain

Chỉ có chứng chỉ **không liên quan** tới Apple Developer:

- `localhost` — *Renewed Vision* (Resolume)
- `Adobe Content Certificate 10-7`, `10-8`, `Adobe Intermediate CA` (Adobe)

Không có bất kỳ chứng chỉ nào của Apple.

## Kết luận

Không thể thực hiện STEP 4–STEP 12. Nguyên nhân **duy nhất**:

> Máy này không có **Developer ID Application** certificate, không có Apple Developer
> account trong Xcode, và không có notarytool credential profile.

Đây là việc **chỉ chủ tài khoản Apple Developer làm được** (đăng nhập Apple ID, tạo
certificate, tạo app-specific password). Không thể và không được giả lập.

## Trạng thái M13.1

```
Signing identity:     MISSING  (Developer ID Application)
Private key:          MISSING  (không có cert nên không có key)
Team ID:              UNKNOWN
Notary credentials:   MISSING  (không có profile nào)
Hardened runtime:     NOT APPLIED (chưa có chứng chỉ để ký)
Notarization:         BLOCKED
Stapling:             BLOCKED
Gatekeeper:           NOT TESTED (assessments disabled)
Clean install (2nd Mac): BLOCKED (không có artifact đã ký + không có máy thứ hai)

M13.1: BLOCKED
```

## Điều đã xác nhận nguyên vẹn

- Commit baseline bảo vệ **`d0c396f`** vẫn tồn tại.
- Working tree **sạch** — không có thay đổi code nào trong M13.1.
- Fix M13 P0 trong `Theme.swift:containerBundle()` **vẫn còn**: `.lproj` nằm cạnh
  `Bundle.main` (`Contents/Resources`) được ưu tiên; `Bundle.module` chỉ còn ở nhánh
  `#if SWIFT_PACKAGE` mà bản đóng gói `.app` không bao giờ đi vào.
- `269 tests / 43 suites PASS`, `0 warning`.
- Artifact nội bộ cũ vẫn nguyên: `build/HS CONTROL-0.1.0.dmg`,
  SHA-256 `e5b2ff57e1323cf340f40ece20528f412ad776b3459a2968990d07d320ef1b25`
  — **vẫn ad-hoc, KHÔNG phát hành**.

## Việc cần làm để mở khoá M13 (do chủ tài khoản thực hiện)

1. **Đăng nhập Apple Developer** trong Xcode → Settings → Accounts
   (hoặc tải `.cer` từ developer.apple.com rồi cài kèm private key).
   Cần tư cách **Apple Developer Program** (trả phí) để có Developer ID.
2. **Tạo + cài Developer ID Application certificate** (Xcode → Manage Certificates →
   Developer ID Application, hoặc Certificates, Identifiers & Profiles trên web).
3. Xác nhận:
   ```bash
   security find-identity -v -p codesigning
   # phải thấy: "Developer ID Application: <Tên> (<TEAMID>)"
   ```
4. **Tạo app-specific password** tại appleid.apple.com rồi lưu credential:
   ```bash
   xcrun notarytool store-credentials HSControlNotary \
     --apple-id "<apple-id>" --team-id "<TEAMID>" --password "<app-specific-password>"
   ```
   (Mật khẩu chỉ nhập tương tác, **không** đưa vào script/source.)
5. Báo lại Team ID + tên identity. Khi đó chạy:
   ```bash
   CODESIGN_IDENTITY="Developer ID Application: <Tên> (<TEAMID>)" \
   NOTARY_PROFILE="HSControlNotary" Scripts/make-dmg.sh
   ```
6. Bật Gatekeeper trên máy test thứ hai (`sudo spctl --master-enable`) — **không** bật/tắt
   trên máy này để tạo PASS giả, và không dùng `xattr -d`.

---

---

# M13.2 — Final Signing, Notarization & Release Verification

Chạy ngày 2026-11-06. Chỉ thực hiện các bước **kiểm tra điều kiện** (STEP 1–4).
Dừng tại STEP 1/2 theo đúng quy định. **Không ký, không notarize, không sửa code sản phẩm.**

## STEP 1 — Apple signing prerequisites

```
$ security find-identity -v -p codesigning
     0 valid identities found
```

| Mục | Kết quả |
|---|---|
| Developer ID identity | **KHÔNG CÓ** |
| Team ID | **KHÔNG XÁC ĐỊNH ĐƯỢC** |
| Private key available | **NO** (không có chứng chỉ nên không có khoá) |
| Developer ID Application trong `login.keychain-db` | **0** |
| Developer ID Application trong `System.keychain` | **0** |
| Apple account trong Xcode | **KHÔNG CÓ** (`"IDE.Identifiers.Prod" = ( )`) |

Không có Apple Development / Apple Distribution / Mac Development nào khác.
Không có chứng chỉ Renewed Vision hay Adobe được dùng thay thế.

> **STEP 1 FAIL → M13.2 BLOCKED.**

## STEP 2 — Notarization credential

```
$ xcrun notarytool history --keychain-profile HSControlNotary
Error: No Keychain password item found for profile: HSControlNotary
```

Profile `HSControlNotary` **không tồn tại**. (Profile cũ `hscontrol-notary` cũng không có.)

> **STEP 2 FAIL → M13.2 BLOCKED.**

## STEP 3 — Project baseline

| Mục | Giá trị |
|---|---|
| `git rev-parse HEAD` | `f1c75e2` (M13.1 diagnostics) |
| Baseline bảo vệ `d0c396f` | còn nguyên |
| Working tree | sạch (chỉ có thay đổi `.gitignore`) |
| M13 fix `containerBundle()` | **còn nguyên** — `.lproj` tra qua `Bundle.main` trước |

Đã thêm `.swiftpm/` vào `.gitignore` (Xcode tạo `xcuserstate`, 20 KB, không thuộc source).
Đây là vệ sinh đóng gói, không đụng hành vi sản phẩm.

## STEP 4 — Full test suite

```
swift test                  → 269 tests / 43 suites PASS
swift build -c release      → 0 warnings
```

Baseline test giữ nguyên.

## Trạng thái các bước còn lại

Không thực hiện được, vì STEP 1 và STEP 2 chưa đạt:

| STEP | Nội dung | Trạng thái |
|---|---|---|
| 5 | Build release có ký | **BLOCKED** |
| 6 | Verify signature / hardened runtime | **BLOCKED** |
| 7 | Verify self-contained (ẩn `.build`) | **PASS ở M13.0** (đã kiểm); chưa kiểm lại trên bản ký |
| 8 | Bundle/resource content | **PASS ở M13.0**; chưa kiểm lại trên bản ký |
| 9 | Notarization `status: Accepted` | **BLOCKED** |
| 10 | Staple app | **BLOCKED** |
| 11 | DMG ký + notarize + staple | **BLOCKED** |
| 12 | Gatekeeper | **NOT TESTED** — `spctl --status` = `assessments disabled` |
| 13 | Clean-machine install trên máy thứ hai | **BLOCKED** — không có artifact đã ký, không có máy thứ hai |
| 14 | Final smoke 16/16 | **PASS ở M13.0** trên bản ad-hoc; chưa lặp trên bản ký |
| 15 | SHA-256 của DMG cuối | Chưa có (DMG cuối chưa tồn tại) |
| 16 | Final release audit | Xem dưới |

## Final release audit (M13.2)

```
M11 Software Hardening:            PASS
M12 Field Validation:              PASS
M13 Packaging Audit:               PASS
M13 Apple Signing:                 BLOCKED  (no Developer ID)
M13 Application Notarization:      BLOCKED  (no credentials)
M13 DMG Notarization:              BLOCKED
M13 Stapling:                      BLOCKED
M13 Gatekeeper:                    NOT TESTED (assessments disabled)
M13 Clean Install:                 NOT TESTED on a second Mac
M13 Physical MIDI:                 NOT TESTED

Bundle ID:        com.hs.control
Developer ID:     MISSING
Team ID:          UNKNOWN
Notary profile:   HSControlNotary (MISSING)
Version:          0.1.0 (build 1)
DMG:              build/HS CONTROL-0.1.0.dmg (AD-HOC, INTERNAL ONLY)
SHA-256:          e5b2ff57e1323cf340f40ece20528f412ad776b3459a2968990d07d320ef1b25
Git commit:       f1c75e2
Test count:       269
Test suites:      43
Warnings:         0

M13.2: BLOCKED
```

## Release decision

```
RELEASE BLOCKED — Apple signing credentials absent
```

Không có artifact nào đủ điều kiện phát hành. `build/HS CONTROL-0.1.0.dmg` hiện tại
ký ad-hoc và **không được phân phối**.

## Chính xác những gì cần có để mở khoá

Chỉ chủ tài khoản Apple Developer thực hiện được:

**A. Developer ID Application certificate**

Cần **Apple Developer Program** (trả phí, 99 USD/năm). Tài khoản miễn phí **không** có
quyền tạo Developer ID.

```bash
# Sau khi đăng nhập Apple ID trong Xcode → Settings → Accounts
# và tạo certificate (Manage Certificates → Developer ID Application):
security find-identity -v -p codesigning
# PHẢI thấy:
#   1) <40 hex> "Developer ID Application: <Tên> (<TEAMID>)"
```

**B. Notary credentials**

Tạo app-specific password tại https://appleid.apple.com → Sign-In and Security →
App-Specific Passwords, rồi:

```bash
xcrun notarytool store-credentials HSControlNotary \
  --apple-id "<apple-id-cua-ban>" \
  --team-id "<TEAMID>" \
  --password "<app-specific-password>"
```

Nhập tương tác. **Không** đưa mật khẩu vào script, README, hay git — tôi sẽ không làm
điều đó và không cần biết mật khẩu.

**C. Xác nhận**

```bash
xcrun notarytool history --keychain-profile HSControlNotary
# phải trả về lịch sử (kể cả rỗng) thay vì "No Keychain password item found"
```

Khi A, B, C đều đạt, chạy:

```bash
CODESIGN_IDENTITY="Developer ID Application: <Tên> (<TEAMID>)" \
NOTARY_PROFILE="HSControlNotary" \
Scripts/make-dmg.sh
```

Script đã sẵn sàng toàn bộ chuỗi: hardened runtime → timestamp → zip → notarize app →
staple app → DMG → notarize DMG → staple DMG → `spctl --assess`.

**D. Máy thứ hai cho Gatekeeper**

Cần một Mac bật Gatekeeper bình thường (`spctl --status` = `assessments enabled`),
không cài Xcode, không có source tree. Không dùng `xattr -d` hay tắt bảo vệ.

---

## Final Status

```
M13 RESULT

Build:            release PASS, 0 warning
Tests:            269 tests / 43 suites PASS
Max source file:  492 dòng; 0 file > 500
Bundle audit:     PASS (sau khi sửa 2 lỗi)
Localization:     PASS — 182/182 khoá vi+en, render đúng ở runtime
DMG:              build/HS CONTROL-0.1.0.dmg, hdiutil verify VALID
SHA-256:          e5b2ff57e1323cf340f40ece20528f412ad776b3459a2968990d07d320ef1b25
Clean install:    PASS (mức tốt nhất có thể trên 1 máy)
Smoke test:       PASS 16/16
Signing:          BLOCKED — không có Developer ID Application
Notarization:     BLOCKED — không có chứng chỉ / Apple ID
Gatekeeper:       NOT TESTED — assessments disabled trên máy này

P0: 1 (đã sửa)   app fatalError khi không có source tree
P2: 2 (đã sửa)   thiếu icon; đường dẫn build nhúng trong binary

Final status:
M13 RELEASE ENGINEERING COMPLETE — SIGNING/NOTARIZATION BLOCKED (không có chứng chỉ)
```

### Điều kiện để M13 PASS

M13 **chưa PASS** và **không thể PASS** trên máy này. Cần:

1. **Developer ID Application** certificate (Apple Developer Program).
2. Apple ID + Team ID, hoặc API key, để `xcrun notarytool store-credentials`.
3. Một máy Mac thứ hai (hoặc máy ảo sạch) với Gatekeeper **bật** để test cài đặt.

Khi có đủ, chạy:

```bash
xcrun notarytool store-credentials hscontrol-notary \
  --apple-id "you@example.com" --team-id "TEAMID" --password "app-specific-password"

CODESIGN_IDENTITY="Developer ID Application: Ten (TEAMID)" \
NOTARY_PROFILE="hscontrol-notary" \
Scripts/make-dmg.sh
```

Script đã sẵn sàng: ký hardened runtime + timestamp → notarize app (zip) → staple app →
tạo DMG → notarize DMG → staple DMG → `spctl --assess`.

**Không phát hành artifact ad-hoc hiện tại.**
