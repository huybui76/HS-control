# MILESTONE REPORT — HS CONTROL

Báo cáo lịch sử theo milestone. M1–M10 giữ nguyên nội dung đã chốt; M11 bổ sung ở cuối.

Phân loại trạng thái dùng trong tài liệu này:

| Nhãn | Nghĩa |
|---|---|
| **Implemented** | Đã viết code, build được |
| **Automated Verified** | Có test tự động chạy và pass |
| **Manual Verified** | Đã thao tác tay trên app đang chạy và quan sát kết quả |
| **Hardware Verified** | Đã chạy với thiết bị thật (MIDI / Resolume / audio interface) |
| **Not Hardware Tested** | Chưa có thiết bị để kiểm |
| **Blocked** | Cần thứ không có sẵn (chứng chỉ, phần cứng, mạng) |

---

## M1 — Skeleton, Timecode, Transport

**Implemented**: `FrameMath`, `TimecodeClock`, `TimeSource`, `PlaybackState`,
play/pause/stop/loop/speed/seek/nudge.

**Automated Verified**: drift 30 phút < 1 frame; 24/25/30/60 fps; seek/nudge
không tích luỹ sai số.

Một nguồn thời gian duy nhất: `currentFrame = anchorFrame + elapsedMonotonic × fps × speed`.

---

## M2 — OSC Receive, Monitor, Filter

**Implemented**: `OSCEncoder`/`OSCDecoder` (bundle `#bundle\0` 8 byte), `OSCReceiver`
(POSIX UDP, `SO_RCVBUF` 8 MB), `OSCMonitor`, `OSCRing`, `OSCFilter` (4 preset).

**Automated Verified**: 10.000 packet/5 s; decode gate; garbage packet; monitor bounded.

---

## M3 — REC từ OSC, Playback, Overdub/Overwrite

**Implemented**: `Recorder` (overdub/overwrite, dedupe, một phiên = một undo),
`PlaybackEngine` (+Transport/+Loop), `CueScheduler`.

**Automated Verified**: cue fire đúng một lần; không chase; Piano release đúng frame.

---

## M4 — Model, `.hsc`, Autosave, Undo

**Implemented**: `Project`/`Folder`/`Song`/`Lane`/`CueDefinition`/`CuePlacement`/`AudioClip`,
`ProjectStore` (atomic write), `SchemaMigration`, `BookmarkStore`, `UndoHistory` (60 bước),
autosave debounce 1 s.

**Automated Verified**: round-trip; atomic overwrite; truncation; migration.

---

## M5 — MIDI Input

**Implemented**: `MIDIInput` (CoreMIDI UMP, hotplug), `MIDIClassifier` (ngưỡng Piano 500 ms).

**Automated Verified**: phân loại, biên 500 ms, đồng hồ lùi.

**Not Hardware Tested**: cắm/rút controller thật.

---

## M6 — Timeline, Cue List, Inspector

**Implemented**: `TimelineView`/`TimelineDraw`/`TimelineContainer`, `CueList`, `Inspector`,
zoom 0,5–800 px/s, multi-select, kéo nhóm, follow.

**Automated Verified**: 5.000 cue; binary search; snapshot cache.
**Manual Verified**: render timeline, kéo cue, playhead.

---

## M7 — Audio, Waveform, Clock

**Implemented**: `AudioPlaybackEngine` (một `AVAudioPlayerNode` mỗi clip),
`AudioClockPolicy`, `WaveformStore` (peak pyramid), cut/resize/mute/volume/fade.

**Automated Verified**: chọn master tất định; `Voice.sourceAnchorSeconds` đúng sau seek;
`hasSamplePosition`; correction mềm 2% / hard 1,5 frame.

---

## M8 — SMALL Window

**Implemented**: cửa sổ AppKit 454×468, always-on-top tuỳ chọn, đồng bộ 2 chiều.

**Manual Verified**: đúng 454×468; chọn Bài trong SMALL đổi cả app và ngược lại.

---

## M9 — Converter, Localization

**Implemented**: `Converter`/`ConverterRunner` (ffmpeg, tối đa 2 job, pause/cancel),
song ngữ Việt/Anh (`.xcstrings`).

**Automated Verified**: converter; catalog 182 khoá đủ `vi`/`en`.

---

## M10 — Packaging

**Implemented**: `Scripts/build-app.sh`, `Scripts/localize.sh`, `Scripts/compile-assets.sh`,
`Scripts/make-dmg.sh`, `Support/Info.plist`, `README.md`.

**Manual Verified**: `build/HS CONTROL.app` chạy; `build/HS CONTROL-0.1.0.dmg`
`hdiutil verify` VALID.

**Blocked**: notarization (không có Developer ID).

---

# M11 — Field Validation & Production Hardening

Chi tiết đầy đủ: [`M11_FIELD_VALIDATION.md`](M11_FIELD_VALIDATION.md).
Baseline trước khi sửa: [`M11_BASELINE.md`](M11_BASELINE.md).

Mục tiêu M11 **không phải** thêm tính năng, mà tìm lỗi chỉ xuất hiện khi vận hành show thật.

## Kết quả theo hạng mục

| Hạng mục | Trạng thái |
|---|---|
| Timecode audit (nguồn thời gian duy nhất) | **Automated Verified** |
| Playback stress (1.000 play/stop, 1.000 seek) | **Automated Verified** |
| Cue firing correctness (biên frame, danh sách đổi giữa show) | **Automated Verified** |
| Audio clock switching (4 ca) | **Automated Verified** |
| `sourceAnchorSeconds` / `hasSamplePosition` | **Automated Verified** |
| Clock correction (soft/hard) | **Automated Verified** |
| AudioEngine crash safety | **Automated Verified** (file hỏng, engine không sẵn sàng) |
| OSC stress 100.000 packet | **Automated Verified** |
| OSC verify edge cases | **Automated Verified** |
| OSC learn | **Automated Verified** (logic) |
| OSC decode gate | **Automated Verified** |
| MIDI stress / recorder | **Automated Verified** (logic) |
| MIDI hotplug thật | **Not Hardware Tested** |
| Persistence / crash safety | **Automated Verified** |
| Autosave flush khi thoát | **Automated Verified** |
| Cross-song isolation + copy/paste | **Automated Verified** |
| Window lifecycle (main/SMALL, reopen, quit) | **Manual Verified** |
| Localization (182 khoá, 0 thiếu, 0 hardcode) | **Automated Verified** |
| Performance (snapshot 5.000 cue) | **Automated Verified** |
| Long-run 30–60 phút với show thật | **Not Hardware Tested** |
| Notarization | **Blocked** (không có Developer ID) |

## Số liệu trước/sau

| Mục | Trước M11 | Sau M11 |
|---|---|---|
| Tests | 159 | **269** |
| Suites | 26 | **43** |
| Release warnings | 5 | **0** |
| File lớn nhất | 455 dòng | 455 dòng (0 file > 500) |
| `snapshot()` × 60 (5.000 cue) | 0,998 s | **0,0005 s** |
| DMG | 0.1.0 ad-hoc | 0.1.0 ad-hoc (`hdiutil verify` VALID) |

## Lỗi đã tìm và sửa

**P0 (show stopping) — 4**

1. `seek(to: .infinity / .nan)` làm **sập app** (`Int(NaN)` trap).
2. **Piano treo note** khi pause/stop/seek/đổi Bài/xoá cue → Resolume giữ clip bật vĩnh viễn.
3. **Mất cue phía sau** khi xoá cue phía trước trong lúc đang phát.
4. **Cue vừa ghi bị bắn lại** ngay trong cùng lượt (REC tự echo).

**P1 (serious) — 4**

5. `snapshot()` dựng lại toàn bộ danh sách cue 2 lần mỗi frame (~16 ms/frame với 5.000 cue).
6. `ConverterRunner` có thể **mất callback `onFinish`**; đọc stderr không kết thúc khi process bị kill.
7. `Pipe()` cho stdout không ai đọc → ffmpeg treo khi buffer đầy.
8. Autosave có thể mất khi thoát (flush đồng bộ).

**P2 (minor) — 3**

9. 5 warning release build.
10. Biến `var` không đổi.
11. Test cũ dùng `_ = await task` nên không thật sự await.

## Thay đổi kiến trúc

Không đổi kiến trúc. Chỉ:

- `CueScheduler`: bỏ con trỏ index → quét theo dải frame (chịu được danh sách đổi giữa show).
- `PlaybackEngine.snapshot()`: dùng cache có sẵn thay vì dựng lại mỗi frame.
- `ClockCorrection`: tách công thức hiệu chỉnh thành hàm thuần để test được.
- `ConverterRunner`: chạy theo lô, bảo đảm đúng một callback mỗi item.

Không thêm phụ thuộc, không đổi `.hsc`, không đổi bundle ID, không thêm clock song song.

## Final Status

> **M11 SOFTWARE HARDENING PASS — HARDWARE VALIDATION PENDING**

Không gọi là "100% production-ready" cho tới khi chạy field test với MIDI controller
và Resolume thật.

---

# M12 — Field Validation & Release Readiness

Chi tiết: [`M12_FIELD_VALIDATION.md`](M12_FIELD_VALIDATION.md).

Chạy trên chuỗi thật: **HS CONTROL → OSC :7001 → Resolume Arena 7.28.1 → telemetry :7000**,
cộng MIDI qua CoreMIDI thật (SINCO USB + virtual source).

## Kết quả

| Hạng mục | Trạng thái |
|---|---|
| Resolume OSC (gửi + Resolume xác nhận) | **Manual Verified** — 4 cue → 4 echo, đúng 2.000 s |
| Cue sync | **Manual Verified** — 0.997–1.007 s cho khoảng 1.000 s |
| Nhiều cue cùng frame | **Manual Verified** |
| Xoá cue khi đang phát | **Manual Verified** — cue sau vẫn bắn trên Resolume thật |
| Piano release (stop/seek/đổi Bài/xoá) | **Manual Verified** — 4/4 |
| MIDI input | **Manual Verified** — note, velocity, channel, template |
| MIDI hotplug 5 chu kỳ | **Manual Verified** — 2 cue/chu kỳ, 0 trùng, 0 treo |
| MIDI bấm phím vật lý | **Not Hardware Tested** |
| Seek stress | **Automated Verified** (1.000) + **Manual Verified** |
| Chuyển Bài | **Manual Verified** |
| SMALL lifecycle | **Manual Verified** — 454×468, 10 chu kỳ |
| Autosave / crash recovery | **Manual Verified** — quit + SIGKILL |
| Long-run 30 phút | **Manual Verified** — 1818 s, 0 crash, RSS phẳng |
| Show simulation | **Manual Verified** |
| Notarization | **Blocked** (không có Developer ID) |

## Lỗi M12 tìm và sửa

**P0 — 1**

1. **REC source và REC mode không được ghi nhớ.** Mở lại app, nguồn REC tự về OSC.
   Trong show, bấm `R` theo phản xạ nghĩa là mất trọn một đoạn ghi.
   Sửa: lưu vào `UserDefaults`, đọc cả hai giá trị trước khi gán.

**P1 — 1**

2. **CPU ~50 % ngay cả khi tạm dừng.** Hai nguyên nhân cộng dồn:
   `Loc.t` mở lại `Bundle(.lproj)` từ đĩa cho **mỗi chuỗi** (TransportBar đọc hàng chục
   khoá ở 60 Hz), và `refreshTransport()` gán snapshot mới kể cả khi không đổi khiến
   SwiftUI dựng lại cả cây view 60 lần/giây.
   Sửa: cache bundle theo ngôn ngữ; bỏ gán khi snapshot bằng nhau.
   Kết quả: **54 % → 2.2 %** khi pause, **48 % → 2.4 %** trong long-run.

## Số liệu sau M12

| Mục | Giá trị |
|---|---|
| Tests | 269 / 43 suites PASS |
| Release warnings | 0 |
| File lớn nhất | 455 dòng; 0 file > 500 |
| DMG | `hdiutil verify` VALID |
| CPU khi pause | 1.6 – 2.7 % |
| CPU khi play | 40 – 51 % (timeline redraw 60 Hz) |
| RSS sau 30 phút | 149 MB, phẳng 22 phút cuối |

## Final Status

> **M11 SOFTWARE HARDENING PASS**
> **M12 FIELD VALIDATION PASS** — physical MIDI controller interaction pending

Bước tiếp theo là **RELEASE / SIGNING / NOTARIZATION**, không phải thêm tính năng.

---

# M13 — Release / Signing / Notarization

Chi tiết: [`M13_RELEASE_REPORT.md`](M13_RELEASE_REPORT.md),
baseline: [`M13_RELEASE_BASELINE.md`](M13_RELEASE_BASELINE.md),
checklist: [`RELEASE_CHECKLIST.md`](RELEASE_CHECKLIST.md).

## Đã làm

- Snapshot baseline: commit `d0c396f` (M11 + M12), 269 test / 43 suite PASS, 0 warning.
- **Bundle audit** toàn bộ `.app`: Info.plist, kiến trúc, framework, tài nguyên, bản địa hoá,
  entitlement, đường dẫn phát triển.
- **Tìm và sửa P0 chặn phát hành**: app `fatalError` khi khởi động trên máy không có source
  tree, vì `Bundle.module` rơi về đường dẫn build tuyệt đối. Đã kiểm chứng bằng cách di
  chuyển `.build` bundle ra khỏi máy — app vẫn chạy.
- Thêm **application icon** (thiếu từ trước).
- Loại **đường dẫn máy build** khỏi binary.
- Cải `make-dmg.sh`: notarize + staple **app** (zip) trước, rồi DMG, thêm `spctl --assess`;
  bỏ `--deep` khi ký phát hành.
- Entitlements audit: **không cần entitlement nào** (app non-sandbox, không dùng mic/camera/
  AppleEvents).
- Clean install từ DMG vào `/Applications`, smoke test 16/16 PASS.

## BLOCKED

| Hạng mục | Lý do |
|---|---|
| Developer ID Application | `security find-identity -p codesigning` → **0 identities** |
| Notarization | Không có chứng chỉ, không có Apple ID/team, không có notary profile |
| Gatekeeper PASS | `spctl --status` → **assessments disabled** trên máy này |

Không đánh dấu PASS cho phần chưa thực sự kiểm chứng được.

## Final Status

> **M11 SOFTWARE HARDENING PASS**
> **M12 FIELD VALIDATION PASS** — physical MIDI controller interaction pending
> **M13 BLOCKED** — release engineering xong, chờ Developer ID + Apple ID để ký và notarize

## M13.1 — Developer ID & Notarization Setup

Chẩn đoán chỉ-đọc ngày 2026-11-06. Xác nhận: Xcode 26.3 và `notarytool` hoạt động,
nhưng **`security find-identity -p codesigning` = 0 identity**; không có Developer ID /
Apple Development / Apple Distribution; không có Apple account trong Xcode;
không có provisioning profile; không có notary profile; Gatekeeper = `assessments disabled`;
chỉ có chứng chỉ Renewed Vision + Adobe (không liên quan).

Không sửa code. Working tree sạch. Baseline `d0c396f` nguyên vẹn, fix P0 của M13 vẫn còn,
269 test / 43 suite PASS, 0 warning.

> **M13.1 BLOCKED** — thiếu Developer ID Application certificate + Apple Developer account
> + notarytool credentials. Đây là bước chỉ chủ tài khoản Apple Developer thực hiện được.

## M13.2 — Final Signing & Release Verification

Kiểm tra lại ngày 2026-11-06 (sau M13.1). Điều kiện vẫn chưa đạt:

- `security find-identity -v -p codesigning` → **0 valid identities**
- `login.keychain-db`: 0 Developer ID; `System.keychain`: 0 Developer ID
- Xcode vẫn **không có** Apple account
- `xcrun notarytool history --keychain-profile HSControlNotary` → **không tồn tại**
- Gatekeeper: **`assessments disabled`**

Đã dừng đúng tại STEP 1/2. Không ký, không notarize, không sửa code sản phẩm.
Baseline `f1c75e2` sạch; `d0c396f` nguyên vẹn; fix P0 của M13 còn nguyên.
269 test / 43 suite PASS, 0 warning.

> **M13.2 BLOCKED** — RELEASE BLOCKED. Apple signing credentials absent.

Không có artifact đủ điều kiện phát hành. DMG hiện tại vẫn ad-hoc, **không phân phối**.

Artifact hiện tại ký ad-hoc, **chỉ dùng nội bộ, không phát hành**.
