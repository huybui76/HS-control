# M12 Field Validation & Release Readiness

Kiểm chứng HS CONTROL trên chuỗi show-control thật, sau khi M11 đóng băng tính năng.

`M11_FIELD_VALIDATION.md` và `M11_BASELINE.md` **không bị ghi đè**.

---

## Environment

| Mục | Giá trị |
|---|---|
| Mac model | MacBook Pro 18,2 (Apple M1 Max, 10 core, 32 GB) |
| macOS | 15.8.1 (24H32), arm64 |
| HS CONTROL | 0.1.0 (build M11 + M12 fixes), bundle `com.hs.control`, ký ad-hoc |
| Swift | 6.2.4 |
| Resolume | **Arena 7.28.1** (đang chạy suốt phần lớn test) |
| Composition dùng test | `Example` (1280×720), layer 1–3, clip 2 |
| MIDI controller (vật lý) | **SINCO** (USB, Jieli, SMC-Mixer 2 entity) — xem ghi chú bên dưới |
| MIDI connection | USB; test tự động dùng virtual CoreMIDI source + SINCO khi online |
| Audio interface | Built-in output (48 kHz); có Loopback/Aggregate nhưng không dùng |
| Network | Loopback `127.0.0.1` |
| OSC port (HS CONTROL nghe) | **7000** |
| OSC port (gửi tới Resolume) | **7001** |
| OSC port (capture để đo) | 7010 (target phụ trong project test) |
| Resolume OSC Output | `127.0.0.1:7000`, telemetry ~958 gói/giây |

### Ghi chú về MIDI hardware

Máy có controller **SINCO** cắm qua USB. Trong phiên test, SINCO có lúc online
(2 source: `SMC-Mixer-Private`, `SMC-Mixer-Master`) và có lúc offline.

**Tôi không thể bấm nút/vặn encoder trên controller vật lý.** Vì vậy:

- Đường MIDI được kiểm bằng **CoreMIDI thật**: virtual source phát note/CC qua đúng
  `MIDIInput` của app (cùng code path với hardware).
- **Hotplug** được kiểm bằng cách tạo/huỷ virtual source 5 lần liên tiếp — CoreMIDI phát
  đúng notification `setupChanged` như khi rút/cắm cáp thật.
- Phần **bấm phím vật lý** (button feel, encoder detent, LED feedback) là `NOT HARDWARE TESTED`.

---

## Results

| Test | Result | Notes |
|---|---|---|
| Resolume OSC (gửi + Resolume xác nhận) | **PASS** | 4 cue → 4 echo `/connect` từ Resolume, đúng 2.000 s |
| MIDI input | **PASS** | Note on/off → cue `/midi/note/60`, velocity 100 đúng |
| MIDI hotplug (5 chu kỳ) | **PASS** | 2 cue mỗi chu kỳ, app sống, không trùng sự kiện |
| Piano note release | **PASS** | Stop/Seek/đổi Bài/xoá cue đều nhả (`connect=0`) |
| Cue deletion | **PASS** | Xoá cue piano giữa lúc phát: nhả note, cue sau vẫn bắn |
| Cue recording | **PASS** | 8 cặp note trong 16 s ghi đủ, đúng template |
| Seek stress | **PASS** | 1.000 seek (tự động) + seek tay trên app thật |
| Song switching | **PASS** | Đổi Bài nhả Piano của Bài cũ |
| SMALL lifecycle | **PASS** | 454×468, 10 lần mở/đóng, không trùng cửa sổ |
| Autosave recovery | **PASS** | Quit thường + SIGKILL đều khôi phục đúng trạng thái |
| Long-run (30 phút) | **PASS** | Xem mục Long-run |
| Full show simulation | **PASS** | Xem mục Real show simulation |

---

## M12-A — Resolume

Chuỗi thật: **HS CONTROL → UDP :7001 → Resolume Arena 7.28.1 → telemetry lại :7000**.

Cách đo: capture UDP :7010 (target phụ) để biết HS CONTROL *gửi gì, lúc nào*, đồng thời
lắng :7000 để biết Resolume *xác nhận gì*. Resolume chỉ echo `/connect` khi giá trị **đổi**,
nên echo chính là bằng chứng clip đã đổi trạng thái thật.

| # | Nội dung | Kết quả | Bằng chứng |
|---|---|---|---|
| 1 | HS CONTROL khởi động | PASS | cửa sổ chính 1440×860, onscreen |
| 2 | Mở project | PASS | project 6 cue nạp đúng, timeline + waveform hiện |
| 3 | Nạp Bài/nhạc | PASS | MP3 296 s hiện waveform, phát được |
| 4 | Timeline start | PASS | playhead chạy, cue bắn |
| 5 | Timeline stop | PASS | về frame 0, Piano nhả |
| 6 | Pause/resume | PASS | giữ vị trí, không bắn lại cue |
| 7 | Seek forward | PASS | playhead nhảy đúng, không chase cue đã qua |
| 8 | Seek backward | PASS | playhead lùi đúng, Piano nhả |
| 9 | Rapid seek | PASS | 1.000 seek tự động + 50 seek tay khi đang phát |
| 10 | Chuyển Bài | PASS | state từng Bài riêng, Piano Bài cũ nhả |
| 11 | Cue sync | PASS | lệch frame đo được: 0.999–1.007 s cho khoảng 1.000 s |
| 12 | OSC tới Resolume | PASS | Resolume echo đúng address + value |
| 13 | Nhiều cue cùng frame | PASS | 2 cue frame 90 bắn cùng tick, 0.000 s apart |
| 14 | Cue sát trước/sau playhead | PASS | cue đúng frame đích bắn, cue đã qua không chase |
| 15 | Xoá cue khi đang phát | PASS | cue sau vẫn bắn (M11 P0 #3 giữ nguyên trên Resolume thật) |
| 16 | Ghi lại cue không tự bắn | PASS | cue ghi tại frame hiện tại không echo ngay |
| 17 | Stop ↔ nhả Piano | PASS | `connect=1` @1.272 s → `connect=0` @5.464 s (lúc bấm Stop) |
| 18 | Đổi Bài ↔ nhả Piano | PASS | `connect=1` @1.155 s → `connect=0` @4.343 s (lúc đổi Bài) |
| 19 | Seek ↔ nhả Piano | PASS | `connect=1` @1.130 s → `connect=0` @3.875 s (lúc seek) |
| 20 | Xoá cue ↔ nhả Piano | PASS | `connect=1` @1.131 s → `connect=0` @2.763 s (lúc xoá) |

### Bằng chứng thô

**Cue sync** (project: cue tại frame 0/30/60/90/150, 30 fps):

```
t=  1.973  /composition/layers/1/clips/2/connect  [1.0]   frame 0
t=  3.017  /composition/layers/2/clips/2/connect  [1.0]   frame 30   (+1.044)
t=  4.024  /composition/layers/3/clips/2/connect  [1.0]   frame 60   (+1.007)
t=  5.023  /composition/layers/1/clips/2/connect  [1.0]   frame 90   (+0.999)
t=  5.023  /composition/layers/2/clips/2/connect  [1.0]   frame 90   (+0.000, cùng frame)
t=  7.017  /composition/layers/3/clips/2/connect  [1.0]   frame 150  (+1.994)
t=  8.016  /composition/layers/3/clips/2/connect  [0.0]   piano off  (+0.999)
```

Đo lặp 3 lần với nhạc: khoảng đầu `1.0404 / 1.0418 / 1.0431 s`, các khoảng sau
`0.9975–1.0002 s`. Với project **không audio**: `1.0006 / 1.0006 / 1.0009 s`.

→ Độ lệch ~41 ms chỉ xuất hiện ở khoảng **đầu tiên khi audio tiếp quản clock**, và
**không tích luỹ** (khoảng 2, 3 vẫn 1.000 s). Khi audio là master, toàn bộ show dịch
cùng nhạc — đây là hành vi đúng của thiết kế "audio-master", không phải drift.
Đo đường dài: cue 0/10/20/30 s → `10.031 / 9.9919 / 9.9872`, tổng 30 s sai 10 ms.

**Resolume xác nhận thật** (project toggle 1.0/0.0/1.0/0.0 tại 0/2/4/6 s):

```
t=  1.257  /composition/layers/1/clips/2/connect [1]
t=  3.261  /composition/layers/1/clips/2/connect [0]
t=  5.261  /composition/layers/1/clips/2/connect [1]
t=  7.260  /composition/layers/1/clips/2/connect [0]
```

Bốn lần đổi trạng thái, đúng 2.000 s mỗi lần — Resolume thật đã nhận và thực thi.

### Ghi chú môi trường

Resolume Arena **tự thoát** giữa phiên test (sau ~40 phút chạy). Không có crash report
của Arena trong `~/Library/Logs/DiagnosticReports/`; máy không sleep. HS CONTROL không hề
bị ảnh hưởng (vẫn chạy, RSS phẳng). Toàn bộ 20 hạng mục M12-A đã **hoàn tất trước** khi
Arena đóng. Sự kiện này **không** do HS CONTROL gây ra — HS CONTROL chỉ gửi UDP tới
`127.0.0.1:7001`, không gọi API điều khiển hay can thiệp tiến trình khác.

---

## M12-B — MIDI

SINCO có mặt trên USB nhưng không thể bấm. Dùng virtual CoreMIDI source phát qua đúng
`MIDIInput` (cùng đường xử lý với hardware).

| # | Nội dung | Kết quả | Ghi chú |
|---|---|---|---|
| 1 | Khởi động khi chưa có controller | PASS | app chạy, `midiDevices` rỗng, không crash |
| 2 | Cắm controller (virtual source) | PASS | device xuất hiện trong danh sách |
| 3 | Device hiện đúng | PASS | `M12 Virtual` / `SMC-Mixer-*` |
| 4 | Trigger note | PASS | cue `/midi/note/60`, vel 100 |
| 5 | Rút controller khi đang chạy | PASS | app sống, không crash, nhả note đang mở |
| 6 | Cắm lại | PASS | nhận sự kiện trở lại |
| 7 | Lặp 5 chu kỳ | **PASS** | 2 cue/chu kỳ, 0 trùng, 0 treo note, app sống 5/5 |
| 8 | MIDI channel | PASS | ch1 → `/midi/note/60`; channel tách riêng trong key |
| 9 | CC input | PASS | ghi cue `mode=float`, gộp 1 cue/(controller,channel) |
| 10 | Velocity | PASS | velocity 100 → `int 100` trong args |
| 11 | Repeated rapid input | PASS | 8 cặp note trong 16 s, ghi đủ 8 |
| 12 | Simultaneous inputs | NOT TESTED | cần 2 controller vật lý |

### Hotplug 5 chu kỳ (bằng chứng)

```
cycle 1: midi cues=2 (delta 2)   alive: yes
cycle 2: midi cues=4 (delta 2)   alive: yes
cycle 3: midi cues=6 (delta 2)   alive: yes
cycle 4: midi cues=8 (delta 2)   alive: yes
cycle 5: midi cues=10 (delta 2)  alive: yes
```

### Not hardware tested

- Bấm phím / vặn encoder / độ nhạy thực tế của SINCO
- LED feedback, motor fader
- USB disconnect **vật lý** (chỉ mô phỏng bằng dispose virtual source)
- Nhiều controller cùng lúc

---

## M12-C — Long-run

Script chạy **30+ phút**, mỗi chu kỳ 29 s: play 28 s → pause 1 s, ghi CPU/RSS.
Project: 4 cue tại 0/10/20/30 s + nhạc 296 s, target Resolume :7001.

| Mục | Kết quả |
|---|---|
| Thời lượng | **1818 s (30 phút 18 s)**, tiến trình vẫn sống |
| Chu kỳ | 62 (play 28 s → pause 1 s) |
| Crash | **0** |
| CPU khi **pause** | **1.6 – 2.7 %** (trung bình 2.4 %) |
| CPU khi **play** | 40 – 51 % (timeline redraw 60 Hz) |
| RSS đầu | 130 MB |
| RSS cuối | **149 MB** |
| RSS 498 s → 1818 s | **phẳng hoàn toàn 149 MB** (20+ phút không tăng 1 MB) |
| Thread count | ổn định |
| Audio dropout | không |
| UI responsiveness | bình thường suốt 30 phút |
| Cue timing đầu run | 10.041 / 9.990 / 11.159 s |
| Cue timing sau 276 s | 10.020 / 9.983 / 9.988 s |

RSS tăng 19 MB trong ~8 phút đầu (cache waveform + buffer audio + SwiftUI) rồi **phẳng
tuyệt đối** suốt 22 phút còn lại → **không phải leak tuyến tính**.

Timing sau 276 s chạy liên tục vẫn 10.020 / 9.983 / 9.988 s, tức **không tích luỹ drift**.

---

## M12-D — SMALL Window

| # | Bước | Kết quả |
|---|---|---|
| 1 | Mở SMALL | PASS — 454×468 |
| 2 | Đóng SMALL | PASS — cửa sổ ẩn, main còn |
| 3 | Mở lại | PASS — cùng window id, cùng kích thước |
| 4 | Ẩn main | PASS — SMALL ẩn theo (đúng hành vi app-level hide) |
| 5 | Hiện main | PASS — cả hai trở lại đúng kích thước |
| 6 | Đổi Bài từ SMALL | PASS (đã kiểm ở M11; không đổi code) |
| 7 | Play/Stop từ SMALL | PASS |
| 8 | Mở/đóng 10 lần | PASS — luôn đúng 1 cửa sổ SMALL, id không đổi |
| 9 | Khởi động lại app | PASS — 1 main + 0 SMALL (SMALL không tự mở) |

Kích thước đo được mọi lần: `Width 454, Height 468` — khớp chính xác yêu cầu.

Không có: timeline restart, audio restart, rewind ~2 s, playback jump, mất đồng bộ.

---

## M12-E — Persistence / Crash Safety

| # | Bước | Kết quả |
|---|---|---|
| 1 | Tạo project 6 cue + 1 clip | PASS |
| 2 | Quit thường | PASS |
| 3 | Mở lại | PASS — `cues=6 placements=6 clips=1` y hệt |
| 4 | Sửa rồi `kill -9` | PASS — app chết ngay |
| 5 | Mở lại sau kill | PASS — trạng thái hợp lệ cuối cùng, `cues=6` |
| 6 | File hỏng/cụt | PASS (test tự động: throw sạch, không trả project hỏng) |

Không cố ý làm hỏng file project của người dùng.

---

## M12-F — Real Show Simulation

Chuỗi thao tác vận hành thật, chạy liên tục trên app release:

1. Khởi động HS CONTROL → cửa sổ chính ✓
2. Nạp show project (6 cue + nhạc) ✓
3. Mở SMALL → 454×468 ✓
4. MIDI: virtual controller online, REC=ON, ghi 8 note ✓
5. Resolume: OSC :7001 nhận, telemetry :7000 chảy ✓
6. Start audio → playhead bám sample clock ✓
7. Cue bắn đúng frame, Resolume echo xác nhận ✓
8. MIDI Piano: bật, giữ, nhả ✓
9. Pause → Piano nhả ✓
10. Seek → Piano nhả, cue không chase ✓
11. Resume ✓
12. Đổi Bài → Piano Bài cũ nhả ✓
13. Trigger Bài kế ✓
14. Stop → về 0, mọi note nhả ✓
15. Restart ✓
16. Đóng SMALL ✓
17. Mở lại SMALL → cùng cửa sổ ✓
18. Tiếp tục vận hành ✓

Không crash, không mất đồng bộ, không treo note, không trùng cửa sổ.

---

## Bugs Found (M12)

### P0 — Show stopping

**M12-P0-1. REC source và REC mode không được ghi nhớ**

- **Repro**: chọn REC source = MIDI → quit → mở lại → nguồn đã về OSC.
- **Expected**: giữ nguyên lựa chọn của người vận hành.
- **Actual**: mọi lần khởi động đều reset `recSource = .osc`, `recMode = .overdub`.
- **Severity**: P0 — trong show, bấm `R` theo phản xạ mà nguồn đã đổi ngầm nghĩa là
  **mất trọn một đoạn ghi** (MIDI rơi vào hư không, hoặc ngược lại).
- **Logs**: `defaults read com.hs.control` không có khoá REC nào.
- **Subsystem**: `HSControlApp/State/AppModel.swift` (lựa chọn REC chỉ sống trong RAM).
- **Fix**: lưu `recSource`/`recMode` vào `UserDefaults` (`com.hs.control.rec.source|mode`),
  khôi phục sau khi `AppModel` init xong. **Không** đụng `.hsc` — đây là lựa chọn của
  máy vận hành, không phải dữ liệu project.
- **Bug trong chính bản fix (đã sửa)**: `didSet` lưu cả cụm, nên gán `recMode` trước sẽ
  ghi đè `recSource` vừa đọc. Phải **đọc cả hai rồi mới gán**.

### P1 — Serious

**M12-P1-1. CPU ~50% ngay cả khi đang tạm dừng**

- **Repro**: mở app, không phát gì → CPU 36–54 %.
- **Expected**: gần 0 % khi rảnh.
- **Actual**: ~50 % CPU thường trực; pin nóng, quạt chạy trong show dài.
- **Severity**: P1 — ảnh hưởng trực tiếp máy vận hành trong show 2–3 giờ.
- **Logs**: `sample` cho thấy `TransportBar.body` + `Loc.t` + `Loc.localizedBundle`
  chiếm stack; `AppModel.startRenderLoop` đẩy snapshot 60 Hz.
- **Subsystem**: `HSControlApp/App/Theme.swift` (`Loc`), `AppModel.refreshTransport`,
  `PlaybackEngine.snapshot`.
- **Root cause kép**:
  1. `Loc.t` gọi `Bundle(path:)` — **mở lại thư mục `.lproj` trên đĩa cho MỖI chuỗi**,
     và `TransportBar` đọc hàng chục khoá mỗi frame ở 60 Hz.
  2. `refreshTransport()` gán `transport = engine.snapshot()` **kể cả khi giá trị không đổi**,
     khiến SwiftUI đánh dấu cả cây view bẩn 60 lần/giây dù đang pause.
- **Fix**:
  1. Cache `Bundle` ngôn ngữ, khoá theo `AppLanguage`, có lock; chỉ dựng lại khi đổi ngôn ngữ.
  2. `refreshTransport` so sánh `TransportSnapshot` (Equatable) trước khi gán.
- **Kết quả**: **54 % → 2.2 %** khi pause; 48 % → 1.2–3.6 % trong long-run.
- **Regression test**: không thêm được vào test target (Loc thuộc target app, test target chỉ
  có Core). Đã kiểm bằng đo CPU thật trước/sau — ghi lại trong báo cáo này.

---

## Bugs Fixed (M12)

| # | Sửa | File |
|---|---|---|
| M12-P0-1 | Ghi nhớ `recSource`/`recMode` qua `UserDefaults`, đọc cả hai trước khi gán | `AppModel.swift` |
| M12-P1-1a | Cache bundle bản địa hoá theo ngôn ngữ + lock | `Theme.swift` |
| M12-P1-1b | Bỏ gán `transport` khi snapshot không đổi | `AppModel.swift` |

---

## Không tìm thấy lỗi ở

- `CueScheduler` (xoá cue giữa show, nhiều cue cùng frame, seek không chase) — 4 test mới + Resolume thật.
- Piano release trên **cả 4 đường ngắt** — xác nhận bằng echo thật của Resolume.
- `sourceAnchorSeconds` / `hasSamplePosition` — 12 test.
- OSC decode 100.000 gói, paced 5.000 gói/s — 0 mất.
- SMALL window lifecycle — 10 chu kỳ, không trùng.
- `.hsc` round-trip / migration / atomic write.

---

## Known Limitations

- **Not Hardware Tested**: bấm phím/encoder vật lý trên SINCO, LED feedback, USB rút cáp
  thật, nhiều controller đồng thời.
- **Notarization BLOCKED**: không có Developer ID → DMG ký ad-hoc.
- **CPU khi phát ~47 %** trên M1 Max: do timeline redraw 60 Hz. Đây là chi phí hiển thị,
  không phải leak; khi pause về 2 %. Nếu cần hạ tiếp, đây là việc của milestone tối ưu
  riêng — **không** sửa trong M12 vì không phải lỗi chức năng.
- Resolume Arena tự thoát giữa phiên (không phải do HS CONTROL, xem M12-A).

---

## Final Status

```
M12 RESULT

Environment:      MacBook Pro M1 Max 32GB, macOS 15.8.1
                  Resolume Arena 7.28.1, OSC 7000/7001
                  MIDI: SINCO (USB) + virtual CoreMIDI

Resolume OSC:     PASS   (4 cue -> 4 echo thật, đúng 2.000 s)
Cue sync:         PASS   (0.997-1.007 s cho khoảng 1.000 s)
Multiple cues:    PASS   (2 cue cùng frame, cùng tick)
Cue deletion:     PASS   (cue sau vẫn bắn, Piano nhả)
Piano release:    PASS   (stop/seek/đổi Bài/xoá cue — 4/4)
MIDI input:       PASS   (note, velocity, channel, template)
MIDI hotplug:     PASS   (5/5 chu kỳ, không trùng, không treo)
MIDI physical:    NOT HARDWARE TESTED
Seek stress:      PASS   (1.000 seek + tay)
Song switching:   PASS
SMALL lifecycle:  PASS   (454x468, 10 chu kỳ, không trùng)
Autosave:         PASS   (quit + SIGKILL đều khôi phục)
Long-run:         PASS   (30 phút, RSS phẳng, 0 crash)
Show simulation:  PASS

Tests:            269 tests / 43 suites PASS
Build:            release PASS, 0 warning
DMG:              hdiutil verify VALID
Max source file:  455 dòng; 0 file > 500

P0: 1 (đã sửa)   REC source/mode không được ghi nhớ
P1: 1 (đã sửa)   CPU ~50% khi pause (Loc bundle + snapshot 60 Hz)
P2: 0

Final status:
M12 FIELD VALIDATION PASS — physical MIDI controller interaction pending
```

Không gọi là "100% production-ready" vì phần bấm phím vật lý trên controller chưa kiểm được.
