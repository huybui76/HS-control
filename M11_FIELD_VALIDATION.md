# M11 Field Validation & Production Hardening

Kết quả kiểm chứng HS CONTROL như phần mềm vận hành show thật.

Không thêm tính năng. Không đổi `.hsc`. Không đổi bundle ID. Không thêm framework.

- Baseline: [`M11_BASELINE.md`](M11_BASELINE.md)
- Ngày: 2026-11-06
- Phạm vi: M1–M10 đã xong; M11 chỉ tìm và sửa lỗi vận hành.

---

## Environment

| Mục | Giá trị |
|---|---|
| macOS | 15.8.1 (24H32), arm64 |
| Swift | 6.2.4 |
| Target | arm64-apple-macos15.0 |
| ffmpeg | `/opt/homebrew/bin/ffmpeg` |
| MIDI hardware | KHÔNG có |
| Resolume | KHÔNG có |
| Developer ID | KHÔNG có |

---

## Automated Tests

| Mục | Baseline | M11 |
|---|---|---|
| Tests | 159 | **269** |
| Suites | 26 | **43** |
| Kết quả | PASS | **PASS** |
| Chạy lặp | — | 5 lần liên tiếp, 0 fail (7.5–7.6 s/lần) |

**Automated Verified.**

---

## Timecode Audit

Quét toàn bộ `Timer.scheduledTimer`, `Timer.publish`, `Date()`, `Date.now`,
`CACurrentMediaTime`, `mach_absolute_time`, `DispatchTime`.

| Vị trí | Dùng cho | Phân loại |
|---|---|---|
| `AppModel.swift:241` `Date()` | giới hạn nhịp pull monitor 60 ms | Allowed (UI refresh) |
| `AppModel+OSC.swift:102,127` | timestamp hiển thị monitor (nanos) | Allowed (telemetry) |
| `RealtimeHub.swift:128` | timestamp monitor | Allowed (telemetry) |
| `MIDIInput.swift:199,296,334` | timestamp sự kiện MIDI để tính độ dài phím | Allowed (đo elapsed, **không** quyết định playhead) |
| `OSCReceiver.swift:217,221` | ngân sách thời gian drain socket | Allowed (hiệu năng I/O) |
| `PlaybackEngine+Loop.swift:87` | timestamp monitor message ra | Allowed (telemetry) |
| `Song.swift:27,50` | `addedAt` của file nhạc | Allowed (metadata) |

**Không có** chỗ nào dùng các API trên để quyết định playhead, cue firing, timeline
position, audio timeline position, OSC cue timing, MIDI cue timing hay elapsed playback.

- `TimecodeClock` là nguồn duy nhất; frame = `anchorFrame + elapsedMonotonic × fps × speed`.
- `MIDIClassifier` tính độ dài phím từ timestamp monotonic của CoreMIDI; **frame của cue**
  vẫn lấy từ `transport.frame` (do `TimecodeClock` quyết định).

**PASS.**

---

## Playback Stress

| Test | Nội dung | Kết quả |
|---|---|---|
| `thousandPlayStop` | 1.000 × play/stop | PASS |
| `thousandPlayStopNoDuplicateCues` | 1.000 lượt, đếm cue trùng | PASS |
| `thousandSeekNoDrift` | 1.000 seek | PASS |
| `thousandSeekNoChase` | 1.000 seek qua vùng cue | PASS |
| `playSeekInterleaved` | play/seek/pause xen kẽ | PASS |
| `interleavedSeekFiresOnlyTargetFrame` | seek đúng frame cue | PASS |
| `negativeSeekClamped` | seek âm / `∞` / `NaN` | PASS (sau khi sửa P0) |
| `seekWhilePlayingDoesNotGoBackward` | seek khi đang phát | PASS |
| `loopDoesNotLeak` | loop liên tục | PASS |

**PASS.**

---

## Audio Clock

| Test | Nội dung | Kết quả |
|---|---|---|
| Case A | Music dừng → SFX tiếp quản, timeline liên tục | PASS |
| Case B | mọi audio dừng → monotonic, không nhảy 0/lùi/vọt | PASS |
| Case C | nhiều Music → `timelineStart` rồi UUID, 20 lần đảo thứ tự | PASS |
| Case D | nhiều SFX → cùng quy tắc tất định | PASS |
| Music thắng SFX | bất kể thứ tự đầu vào | PASS |
| Không có clip active | → `nil` (monotonic) | PASS |
| sourceAnchor | `clip.sourceStart = 5s`, seek tới source 8s → anchor 8s | PASS |
| hasSamplePosition | voice chưa render không drive clock | PASS |
| Voice stop | biến mất khỏi snapshot | PASS |
| File hỏng | throw, không crash, không voice | PASS |

### Correction

`softCorrectionFactor = 0.02`, `hardResyncFrames = 1.5` — **giữ nguyên**, có test khoá hằng số.

| Drift | Kỳ vọng | Kết quả |
|---|---|---|
| 0 | không hiệu chỉnh | PASS |
| 0.005 frame | dưới ngưỡng nhiễu | PASS |
| 1.0 frame | soft, hội tụ, không đảo dấu | PASS |
| 1.5 frame | vẫn soft (biên) | PASS |
| 10 frame | hard resync tuyệt đối | PASS |
| −10 frame | hard resync phía âm | PASS |
| NaN / ∞ | không crash | PASS |

**PASS.**

---

## OSC

| Test | Nội dung | Kết quả |
|---|---|---|
| 100.000 packet, gate TẮT | chỉ đếm, không decode | PASS (0 decode) |
| 100.000 packet, gate BẬT | decode **100.000/100.000** | PASS |
| Paced 5.000 packet/s (mức Resolume) | 20.000 packet, 1.000 `connect` | PASS (0 mất) |
| Burst hỗn hợp telemetry+connect | 40.000 packet | PASS |
| Garbage packet | 500 packet rác | PASS |
| start/stop 20 lần | không rò file descriptor | PASS |
| Monitor 200.000 event | capped 300 row | PASS |
| OSCRing 200.000 event | capped 16.384 | PASS |

### Verify

| Case | Kết quả |
|---|---|
| token đúng | PASS |
| token sai | PASS (không verified) |
| timeout | PASS |
| duplicate reply (5 lần) | PASS (một lần) |
| reply muộn sau timeout | PASS (không hồi sinh) |
| reply thiếu token | PASS (bỏ qua) |
| 2 verify song song | PASS (không lẫn token) |
| cancelAll | PASS |

`Verify` không bao giờ coi "gửi UDP thành công" hay telemetry ngẫu nhiên là verified.

### Ghi nhận về burst

Gửi 100.000 datagram **không nghỉ** trong một vòng lặp làm tràn `net.inet.udp.recvspace`
(786.896 byte) của macOS → mất ~20% **trong kernel**, trước khi receiver đọc.
Đo thực tế: chia lô 1.000 + nghỉ 4 ms → 100.000/100.000.
Đây là giới hạn UDP loopback, không phải decoder; Resolume thật gửi theo frame (paced).

**PASS.**

---

## MIDI

Không có hardware → phần hotplug thật là **NOT HARDWARE TESTED**.

| Test | Nội dung | Kết quả |
|---|---|---|
| 10.000 sự kiện phân loại | không sai, không tràn | PASS |
| Biên 500 ms | < Trigger, = Piano, > Piano | PASS |
| Đồng hồ lùi | elapsed = 0 | PASS |
| Override | thắng auto | PASS |
| Elapsed âm | không tạo duration âm | PASS |
| `MIDIEvent.key` | phân biệt note/channel | PASS |
| 1.000 note on/off xen kẽ | không treo note | PASS |

---

## Persistence

| Test | Kết quả |
|---|---|
| Save → load giữ nguyên mọi trường (UUID, args, target, màu, thứ tự, bookmark, clip) | PASS |
| 10 vòng save/load — byte-for-byte ổn định | PASS |
| UUID cue/placement/clip/lane giữ nguyên | PASS |
| Thứ tự Bài và thứ tự lưu placement | PASS |
| Không để lại file tạm sau 5 lần ghi đè | PASS |
| File bị cắt cụt → load throw, không trả project hỏng | PASS |
| File rỗng → throw; `{}` → project tối thiểu hợp lệ | PASS |
| Migration chuẩn hoá `recLaneID` đúng một lần rồi ổn định | PASS |

### Autosave

`shutdown()` gọi `flushAutosave()` **đồng bộ** trước khi thoát, không để task detached
ghi dở. Đã kiểm tra bằng test riêng cho `writeAutosave`/`flushAutosave` (thêm ở M10).

---

## Cross-song Isolation

| Test | Kết quả |
|---|---|
| Sửa Bài A không đổi Bài B (cue, placement, volume) | PASS |
| Copy audio sang Bài B tạo **instance**, không thêm Library, không copy file | PASS |
| Xoá Bài A: Library giữ audio, `activeSongID` chuyển sang Bài còn lại | PASS |
| Copy cue sang Bài khác: UUID mới, Bài nguồn không đổi | PASS |
| Playhead/view riêng từng Bài | PASS |
| `recLaneID` thuộc đúng Bài | PASS |

---

## UI / Window Lifecycle

Kiểm tra thật trên bản release:

| Bước | Kết quả |
|---|---|
| Cold launch | cửa sổ chính 1440×860, onscreen | PASS |
| Mở SMALL từ menu Công cụ | 454×468 chính xác | PASS |
| Mở SMALL lần 2 | **không** tạo cửa sổ trùng | PASS |
| Đóng cửa sổ chính (SMALL còn) | SMALL vẫn onscreen | PASS |
| Mở lại từ Dock/`open` | cửa sổ chính hiện lại, không nhân bản | PASS |
| Quit → launch lại | đúng 1 cửa sổ chính, state restoration không mở sai | PASS |
| Keyboard monitor | cài một lần, không nhân bản khi `onAppear` lặp | PASS |

---

## Performance

| Mục | Trước | Sau |
|---|---|---|
| `snapshot()` 60 lần với 5.000 cue | 0,998 s (≈16,6 ms/lần) | **0,0005 s** |
| Seek 500 lần qua 5.000 cue | PASS (< 0,5 s) | PASS |
| Monitor/ring 200.000 event | bounds giữ | bounds giữ |

Snapshot 60 Hz từng dựng lại `flattenedCues()` + `contentEndSeconds()` (mỗi hàm sắp xếp
toàn bộ placement) **hai lần mỗi frame**. Với 5.000 cue, đó là ~16 ms/frame → main thread
không thể giữ 60 fps khi đang diễn. Nay dùng `FolderSnapshot` cache theo revision và
binary search cho "cue kế tiếp".

---

## Hardware Validation

**NOT HARDWARE TESTED** — không có thiết bị.

| Hạng mục | Trạng thái |
|---|---|
| MIDI connect before launch | NOT HARDWARE TESTED |
| MIDI hotplug (connect/disconnect/reconnect) | NOT HARDWARE TESTED |
| MIDI record + playback trên Resolume | NOT HARDWARE TESTED |
| OSC send/cue/Learn/Verify tới Resolume | NOT HARDWARE TESTED |
| MIDI Piano trên Resolume | NOT HARDWARE TESTED |
| Audio clock với nhạc thật + nhiều SFX | NOT HARDWARE TESTED (đã test bằng WAV tổng hợp) |
| Long-run 30–60 phút với show thật | NOT HARDWARE TESTED |

Không đánh dấu PASS cho bất kỳ mục nào ở trên.

---

## Bugs Found

### P0 — Show stopping

1. **`seek(to:)` với `∞` / `NaN` làm sập app.**
   `Int(Double.nan)` trap (`Fatal error: Double value cannot be converted to Int`).
   Repro: `PlaybackEngine.seek(to: .infinity)`.
   Nguồn thật: parse chuỗi SMPTE rỗng, chia 0, hoặc tính "hết nội dung" ra ∞.

2. **Piano treo note khi ngắt transport.**
   Pause / Stop / Seek / đổi Bài / xoá cue đang mở đều **không** gửi note off.
   Resolume giữ clip bật vĩnh viễn → lần diễn sau sai cảnh.
   Repro: cue Piano duration dài, play 0,1 s, `stop()` → chỉ có 1 message (note on).

3. **Bỏ sót cue phía sau khi xoá cue phía trước lúc đang phát.**
   Cursor index trỏ lệch sau khi mảng đổi → cue kế tiếp không bao giờ bắn.

4. **Cue vừa ghi bị bắn lại ngay (REC tự echo).**
   Cue tạo tại đúng frame đang chạy được scheduler coi là "đến hạn" ngay tick sau.

### P1 — Serious

5. **`snapshot()` tốn ~16 ms/frame với 5.000 cue** → main thread dưới 30 fps khi diễn.

6. **Callback `onFinish` của Converter có thể mất hoàn toàn.**
   `run()` thoát mà không báo cho item chưa chạy (cancel trước khi start) → UI treo
   ở "đang chuyển". Ngoài ra đọc `stderrPipe` bằng `bytes.lines` không kết thúc khi
   ffmpeg bị `terminate()`, và `terminationHandler` gán sau `run()` có thể hụt.

7. **`Pipe()` cho stdout không ai đọc** → ffmpeg chặn khi buffer 64 KB đầy (treo job).

8. **Autosave có thể mất khi thoát** (từ M10, xác nhận lại bằng test).

### P2 — Minor

9. 5 warning release build (README ghi sai là "sạch warning").
10. `AppModel+Record.swift` biến `var folder` không đổi.
11. Trong test cũ: `_ = await task` không hề await `Task.value` → test chập chờn
    (đây là lỗi test, không phải lỗi sản phẩm).

---

## Bugs Fixed

| # | Sửa | File |
|---|---|---|
| 1 | `TimecodeClock.sanitized` chặn NaN/∞; `PlaybackEngine.seek/setSpeed/nudge` cũng chặn; `CueScheduler.safeFrame` | `TimecodeClock.swift`, `PlaybackEngine+Transport.swift`, `CueScheduler.swift` |
| 2 | `releaseOpenPianoNotes` gọi ở pause/stop/seek/speed-change/đổi Bài/loop/xoá cue | `PlaybackEngine+Loop.swift`, `PlaybackEngine+Transport.swift` |
| 3 | Bỏ con trỏ index → quét theo **dải frame** `(scanFrame, frame]` + binary search | `CueScheduler.swift` |
| 4 | `adoptNewCues` đánh dấu cue mới ở/trước playhead là đã xử lý (chỉ khi revision đổi) | `CueScheduler.swift` |
| 5 | `snapshot()` dùng `FolderSnapshot` cache + `CueScheduler.upperBound` | `PlaybackEngine.swift` |
| 6 | `run()` chạy theo lô, `ReportedBox` bảo đảm **đúng một** callback mỗi item; `waitUntilExit()` trên thread nền | `ConverterRunner.swift` |
| 7 | `standardOutput = FileHandle.nullDevice` | `ConverterRunner.swift` |
| 8 | (đã có từ M10) `flushAutosave()` đồng bộ trong `shutdown()` | `AppModel.swift` |
| 9 | Sửa cả 5 warning: bỏ self-import, weak box cho callback audio, `NSNumber.int64Value`, `String(decoding:)` thay `String(cString:)`, `let` thay `var`, `_ =` cho `withUnsafeMutablePointer` | nhiều file |
| 10 | `guard let folder` thay `var` | `AppModel+Record.swift` |
| 11 | `await task.value` thay `_ = await task` | `ConverterRunnerTests.swift` |

---

## Known Limitations

- **Not Hardware Tested**: MIDI, Resolume, long-run show thật (xem trên).
- **Notarization BLOCKED**: không có Developer ID → DMG ký ad-hoc, máy khác sẽ thấy
  cảnh báo Gatekeeper.
- 100.000 datagram **không nghỉ** mất packet ở tầng kernel UDP (giới hạn macOS, không
  phải decoder). Ở tốc độ thực tế (5.000 pkt/s) không mất packet nào.
- Menu hệ thống của macOS (Apple/File/Edit/View/Window/Help và mục con mặc định) vẫn
  theo ngôn ngữ hệ thống; menu riêng của app (Cue, Phát, Dòng thời gian, Công cụ) đổi theo
  ngôn ngữ đã chọn.
- Float automation chỉ ghi/hiển thị, chưa phát lại (giữ nguyên phạm vi v1).

---

## Localization

| Kiểm tra | Kết quả |
|---|---|
| Tổng khoá | 182 |
| Khoá thiếu ở `vi` hoặc `en` | 0 |
| Khoá rỗng | 0 |
| Khoá dùng trong code | 181 |
| Khoá dùng nhưng thiếu trong catalog | **0** |
| Chuỗi tiếng Việt hardcode trong `Text/Button/Label` | **0** |
| Khoá không dùng | 1 (`convert.concurrent`) — vô hại, giữ lại |

---

## Final Status

```
M11 RESULT

Tests:            269 tests / 43 suites PASS (5 lần liên tiếp)
Build:            release PASS, 0 warning
DMG:              build/HS CONTROL-0.1.0.dmg, hdiutil verify VALID (1.5 MB)
Max source file:  455 dòng (AppModel.swift); 0 file > 500
Timecode audit:   PASS — TimecodeClock là nguồn duy nhất
Playback stress:  PASS — 1.000 play/stop, 1.000 seek, play+seek xen kẽ
Audio clock:      PASS — 4 ca chuyển nguồn, anchor, hasSamplePosition, correction
OSC:              PASS — 100k decode 100%, paced 5k/s 0 mất, verify edge cases
MIDI:             PASS (logic) / NOT HARDWARE TESTED (hotplug)
Persistence:      PASS — round-trip, 10 vòng ổn định, crash-safe
Window lifecycle: PASS — SMALL 454×468, không trùng cửa sổ, reopen đúng
Localization:     PASS — 182 khoá, 0 thiếu, 0 hardcode
Hardware:         NOT HARDWARE TESTED

P0: 4 (đã sửa)   1 seek ∞/NaN crash · 2 Piano treo note · 3 mất cue sau khi xoá · 4 REC tự echo
P1: 4 (đã sửa)   5 snapshot 16 ms/frame · 6 onFinish mất / pipe treo · 7 stdout pipe đầy · 8 autosave khi thoát
P2: 3 (đã sửa)   9 5 warning release · 10 var thừa · 11 test không await

Final status:
M11 SOFTWARE HARDENING PASS — HARDWARE VALIDATION PENDING
```
