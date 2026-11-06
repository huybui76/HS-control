# AI-2 I/O/UI Report

Ngày: 2026-11-06 · Phạm vi: OSC / MIDI / Persistence / UI-Window / Integration · Nguyên tắc: code thực tế là nguồn sự thật (§24).

## Baseline

- `swift test` lần 1 (máy đang tải nặng bởi tiến trình khác): **251 tests / 39 suites — FAIL 2 issues** trong suite "OSC high-volume stress".
- Chạy riêng suite đó: PASS (7.6s). Chạy lại full trên máy rỗi: **PASS 251/39**.
- Kết luận: stress test OSC nhạy timing khi CPU đang tải nặng — ghi nhận ở "Remaining Issues".
- Trước khi sửa: **không có thay đổi nào trong phạm vi AI-1** (TimecodeClock, PlaybackEngine, CueScheduler, AudioEngine, AudioClockPolicy, sourceAnchorSeconds) được chạm suốt phiên audit.

## OSC

Audit toàn bộ 9 file trong `Sources/HSControlCore/OSC/`:

- **OSCEncoder**: bundle header ghi `"#bundle" + 0x00` = đúng 8 byte, timetag big-endian ở offset 8 (có test mới assert byte-by-byte). Big endian toàn bộ, padding 4 byte cho string/blob, depth limit 16, từ chối address rỗng/thiếu `/`.
- **OSCDecoder**: Reader đọc tuần tự có kiểm tra biên, không bao giờ trap; depth limit 16; type tag phải bắt đầu `,`; `T/F/N` không có payload. Fuzz cắt packet ở **mọi** độ dài (message + bundle lồng) không crash — xem "Tests Added". Prefix kết thúc đúng biên arg không-payload decode thành message ngắn hơn hợp lệ (args luôn là prefix gốc).
- **OSCReceiver**: POSIX socket + DispatchSourceRead, SO_RCVBUF 8 MB, non-blocking, drain có budget 8 ms/lần wake (burst không giữ queue lâu). **Decode gate**: gate tắt → chỉ tăng `packets/bytes/dropped`, không `Data`, không `String`, không `getnameinfo`, không parse (§4 đạt).
- **OSCSender**: 1 socket + `sendto` từng target, non-blocking, lỗi 1 target không chặn target khác; socket chết → tự đóng và tạo lại; resolve có cache + invalidate.
- **OSCFilter**: preset connect/connectColumns/all/regex giữ đúng hành vi Electron; `blockedSegments` chặn cứng telemetry trước mọi pipeline.
- **OSCRing**: bounded 16384 slot, 4096 address, không cấp phát trong hot path, đếm `overflowed/dropped`.
- **OSCMonitor**: bounded 300 rows, chỉ nhận khi enabled, filter snapshot, stats có cap.
- **RealtimeHub**: bridge lock-based giữa engine queue và MainActor; echo suppression ±2 frame bounded 1024 entries.
- Lưu ý (không sửa, ghi nhận): counters của receiver là *eventually consistent* — packet được đếm trước khi decode xong; bên đọc stats (UI/test) phải chờ counters dừng hẳn. `deinit` của OSCReceiver đóng fd ngoài queue (an toàn với cách dùng hiện tại — receiver sống cùng AppModel).

## OSC Stress

Test sẵn có + test mới, toàn bộ PASS:

- 100.000 packet burst, gate tắt: không decode, không sập.
- 100.000 packet burst, gate bật: decode, monitor bounded.
- Paced 5.000 packet/s × 4s: không mất packet.
- Receiver start/stop × 20: không rò fd.
- Monitor + OSCRing với 200.000 event: bộ nhớ không tăng.
- **Mới**: 10.000 packet gate tắt — assert đúng contract `decoded=0, malformed=0, dropped=packets, bytes>0`.
- **Mới**: 10.000 packet gate bật — decode đủ 10.000, không malformed, không drop.
- **Mới**: bật/tắt gate 10 nhịp giữa dòng 5.000 packet — mọi packet rơi vào đúng một nhóm (decoded/dropped/malformed).

## OSC Performance Gate

Điều kiện REC OFF + Monitor CLOSED + Learn OFF → `AppModel.needsDecode()` trả false → `OSCReceiver.setDecodeEnabled(false)` → hot path chỉ `count &+= 1` rồi bỏ, không decode payload (đã kiểm chứng bằng test 10k ở trên). Logic `needsDecode` nằm ở AppModel (app target) nên không test headless trực tiếp được — hành vi được kiểm chứng qua receiver; không refactor vì §1 cấm redesign ngoài phạm vi.

## OSC Learn

- Learn mặc định TẮT, chỉ bật khi user bật (`setLearnEnabled`) — không permanent listen: `observe()` thoát ngay khi disabled (có test).
- Telemetry (`/position`, `/values`, `/speed`, `/masterfader`, `/tempocontroller`) + blocked segments không bao giờ thành ứng viên học (có test).
- Observation giữ đúng **args gốc** (có test) — nền cho fix bên dưới.

**FIX §6 (AppModel+Record.swift, AppModel.swift):** trước đây MIDI Piano chỉ dùng *address* đã Learn còn args luôn bị ép thành `[velocity]`, và đường **bounce** (bắn pad khi không REC) bỏ qua hẳn mapping đã học, hardcode template `/midi/note/{n}`. Sau fix: `midiAddressMap` lưu `LearnedMIDIMapping {address, args}`; cả `bounceMIDI` lẫn `endMIDINote` dùng address + args thật của cue đã Learn, chỉ fallback về template khi phím chưa Learn.

## OSC Verify

Verify hai chiều bằng token — đã kiểm chứng đủ 8 tình huống bằng test (có sẵn): nhận đúng token → verified; không reply → timeout 500 ms; **token sai** → không verified; telemetry address khác → không tính; reply thiếu token → bỏ; **reply trùng token** → chỉ tính một lần; **reply muộn sau timeout** → không verified; nhiều verify song song không lẫn token; `cancelAll` hoàn tất mọi giao dịch với verified=false. Không bao giờ coi "UDP send succeeded" là verified.

## MIDI

- **MIDIClassifier**: ngưỡng 500 ms (đúng biên = Piano), override thắng auto, elapsed từ nanosecond monotonic, đồng hồ lùi → 0, không duration âm. 10.000 sự kiện phân loại không sai (test sẵn).
- **MIDIInput**: UMP MIDI 1.0 (mt=2) parse note-on/off + CC; noteOn velocity 0 → noteOff; tracking `openNotes` theo `note+channel`; **hotplug**: `msgSetupChanged` reconnect toàn bộ + ngắt source stale, `msgObjectRemoved` ngắt đúng endpoint và **phát Note Off cho mọi note đang mở** (không stuck note); chống connect trùng qua `connectedSources`. `releaseAllNotes` gọi khi dừng REC/đổi Bài/thoát.
- REC OFF vẫn bounce được pad khi `midiBounce` bật; REC ON + MIDI source → begin/end note phân loại Trigger/Piano; CC gộp một cue mỗi (controller, channel), không sinh hàng trăm cue khi kéo fader.

## Recorder

- **Overdub**: cue cũ giữ nguyên (test `overdubPreserves`).
- **Overwrite**: xoá đúng phạm vi **một lần** lúc begin, không đụng ngoài phạm vi (test với 1.000 cue).
- **Undo**: một phiên REC = một undo step — `end()` trả snapshot TRƯỚC phiên, caller ghi đúng 1 entry (test snapshot 3 cue sau 1.000 ingest).
- Dedupe (address+args+frame, không phụ thuộc thứ tự args), không begin chồng phiên, regex filter — đều có test ở cả hai cấp unit và quy mô 5.000 ingest.

## Persistence

- **ProjectStore**: ghi atomic (temp → fsync → replaceItemAt), crash giữa chừng giữ file cũ; file cắt cụt → load throw, không trả project hỏng; không để lại temp.
- **Round-trip đầy đủ (test mới)**: 2 Bài + Library song + 2 targets (verified cả true/false) + colors + isHidden + mọi kiểu OSCArg (int/float/string-Unicode/blob/bool/null) + thứ tự cue/placement + audio instance trỏ songID của Library → `decoded == project` (Equatable). Lưu ý phát hiện: `Song.addedAt` dùng ISO8601 không fractional seconds — mốc thời gian lẻ millisecond sẽ mất phần nhỏ; dữ liệu thực tế không bị ảnh hưởng vì `addedAt` chỉ là metadata thêm-into-library.
- **Migration**: chuẩn hoá `recLaneID` nil → record lane đầu tiên; bỏ placement mồ côi; schema tương lai bị từ chối (`unsupportedSchema`); **không tự đổi schema** — `currentSchemaVersion` giữ nguyên 1.

## Autosave

- Edit → `markDirty` → debounce 1s → `writeAutosave` (Task.detached, ghi atomic).
- **Quit**: `AppDelegate.applicationWillTerminate` → `AppModel.shutdown()` → `flushAutosave()` **đồng bộ** trước khi process chết — detached task không thể làm mất dữ liệu khi thoát bình thường (§12 đạt). Force-kill có thể mất tối đa ~1s edit cuối: trade-off đã chấp nhận của thiết kế, ghi nhận tại đây.
- Reopen: `loadAutosaveOrNew` đọc autosave.hsc, decode lỗi → project trống hợp lệ.

## Cross-song Isolation

- `duplicateFolder`: UUID mới cho copy/placements/cues/audioClips (test code-audit + value semantics).
- Copy A → B: cue paste cấp UUID mới, không đụng placement của A (test sẵn có); audio paste tạo **instance mới** trỏ cùng Library song, không copy file (test sẵn có).
- Delete A: Library giữ nguyên (test sẵn có + `removeFolder` không đụng `library`).
- Undo per-folder, float controller per-folder (test sẵn có).

## Main Window

Code-audit (AppKit lifecycle không headless-test được):

- Chỉ **một** Scene (`Window` id `main`) — macOS không thể khôi phục trạng thái "chỉ SMALL".
- `MainWindowRegistry` giữ **weak** window; `isReleasedWhenClosed = false` → đóng cửa sổ không huỷ content; Dock reopen → `applicationShouldHandleReopen` → `makeKeyAndOrderFront` — **không có đường tạo cửa sổ thứ hai**.
- Launch: sau 0.35s force-show để cửa sổ chính luôn hiện.
- State restoration tắt cả chiều save/restore (`applicationShould[Save|Restore]SecureApplicationState = false`) — có chủ đích, tránh mở app thiếu cửa sổ chính.
- Thoát khi REC: alert chặn (`applicationShouldTerminate`).

## SMALL

- Kích thước chuẩn **454×468** đặt bằng `setContentSize` + `setFrameAutosaveName("")` để macOS không đè kích thước cũ; min 340×360.
- Window do AppKit quản lý, controller cache 1 window → open/close/reopen không duplicate; pin-on-top qua level.
- Đồng bộ Bài hai chiều nhờ dùng chung `AppModel`: SMALL chọn Song A → `selectFolder(A)` cập nhật `selectedFolderID` + `project.activeSongID` + engine → Main theo; Main chọn Song B → SMALL render theo model. Không có state song riêng của SMALL.

## Keyboard Monitor

- `KeyboardRouter.install()` tự guard `monitor == nil`; caller (onAppear cửa sổ chính) cũng guard `keyboard.router == nil` trước khi tạo → reopen cửa sổ ×N vẫn chỉ có đúng **một** NSEvent monitor (§16 đạt — code-audit).
- Monitor nuốt phím chỉ khi không gõ text (`isEditingText`), ⌘-shortcut không nuốt khi đang edit.

## Localization

- Nguồn sự thật `Localizable.xcstrings`; `.strings` trong vi.lproj/en.lproj sinh bởi `Scripts/localize.sh` — key parity vi/en kiểm tra bằng diff: **không lệch key**.
- `Loc.t`: bundle theo ngôn ngữ chọn → fallback Bundle.module → **missing key trả về chính key** (raw key, không crash).
- Đổi ngôn ngữ: `AppLanguage.set` post `.hsLanguageChanged`; SwiftUI rebuild qua `.id(model.language)`; tiêu đề AppKit window (Main/SMALL) cập nhật qua observer riêng.
- Menu hệ thống (File/Window/Help) do OS cung cấp có thể giữ English — được phép theo đề bài.

## UI Performance

Không phát hiện vi phạm §18:

- OSC decode nằm trên queue của receiver (`userInteractive`), chỉ message cuối cùng mới `Task { @MainActor }` — MainActor không decode.
- Waveform decode chạy `DispatchQueue.global(.utility)`; Converter chạy TaskGroup nền.
- Timeline không hash 5000 cue mỗi redraw — dùng `contentRevision`/`peakRevision`/`fps`/selection làm chữ ký O(1) (`TimelineContainer`); **FolderSnapshot** và **CueScheduler revision cursor** được giữ nguyên.
- Monitor pull throttle 60 ms; `pullMonitorIfVisible` chỉ làm việc khi monitor bật.
- Không thấy blocking audio/MIDI operation trên Main thread; `Date()` duy nhất trong AppModel là throttle monitor (không phải timecode).

## Integration

- **OSC**: receiver → `handleIncomingOSC` (MainActor) → verify-reply xử lý trước filter → blocked-address chặn → monitor/learn/REC; engine bắn cue → `hub.dispatch` → từng target độc lập + echo suppression ±2 frame khi REC. Nhánh receiver→Recorder có test tích hợp socket thật (`OSCRecordIntegrationTests`).
- **MIDI**: MIDIInput → `processMIDIEvent` → begin/end note → CueDefinition/Placement → `commitFolder` → `engine.updateActiveFolder`. Nhánh headless (classifier/recorder) có test; glue AppModel code-audit (không test headless được).
- **SMALL ↔ MainWindow ↔ AppModel**: dùng chung một AppModel; mọi thay đổi Bài đi qua `selectFolder` — một nguồn sự thật.
- **Persistence**: edit → autosave (debounce) → quit (flush đồng bộ) → reopen (load + migration). Round-trip equality test mới phủ toàn bộ mô hình dữ liệu.

## Bugs Found

1. **§6 — MIDI bounce hardcode template**: bấm pad khi không REC luôn gửi `/midi/note/{n}` dù phím đã Learn address khác.
2. **§6 — Learned args bị bỏ**: MIDI Piano chỉ dùng address đã Learn, args luôn bị thay bằng `[velocity]` thay vì args thật của message đã học.
3. **Flaky stress suite khi CPU tải nặng**: "OSC high-volume stress" fail 2 issues trong baseline chạy song song với tiến trình nặng khác; chạy riêng/đặt lại trên máy rỗi PASS nhất quán.
4. *(Quan sát, không sửa)*: counters receiver eventually-consistent (đếm trước, decode sau) — stats/test đọc ngay sau khi `packets` đủ có thể thấy `decoded+dropped+malformed < packets` thoáng qua.

## Bugs Fixed

1. + 2. `LearnedMIDIMapping {address, args}` thay `midiAddressMap: [String: String]`; `bounceMIDI` và `endMIDINote` dùng address + args đã Learn, fallback template khi chưa Learn. (AppModel.swift, AppModel+Record.swift — comments tiếng Việt, không đụng AI-1 scope.)

## Tests Added

`Tests/HSControlCoreTests/AI2HardeningTests.swift` — **18 tests / 4 suites**, tất cả PASS:

- **AI2 codec hardening** (8): header bundle đúng 8 byte + timetag offset; timetag round-trip; bundle rỗng; fuzz cắt mọi độ dài (message + bundle) không crash/trap; byte không-UTF8 không crash; thiếu type tag; type tag thiếu `,`; bundle lồng 2 cấp đúng thứ tự flattened.
- **AI2 receiver gate** (3): 10k gate tắt đúng contract; 10k gate bật decode đủ; gate toggle 10 nhịp giữa dòng — counters nhất quán.
- **AI2 learn hardening** (5): mặc định tắt; telemetry không bao giờ học; args gốc giữ nguyên; tắt giữa chừng giữ observation cũ; clear().
- **AI2 store hardening** (2): round-trip equality toàn diện; copy giữa Bài độc lập (value semantics + UUID mới).

## Hardware Status

- **MIDI hardware: NOT HARDWARE TESTED** — không có thiết bị MIDI trong phiên này. Hotplug/connect/disconnect/reconnect chỉ được audit code + test logic tất định; không giả vờ hardware PASS.
- OSC: loopback UDP thật (127.0.0.1) — test qua socket thật, không mock transport.
- AppKit window lifecycle (Main/SMALL/reopen/pin): code-audit, cần 1 lần chạy thủ công để xác nhận cảm giác thực.

## Remaining Issues

1. Stress suite OSC nhạy khi máy tải nặng — nên chạy serialized hoặc chấp nhận chạy lại trên máy rỗi; không phải bug chức năng (packet-loss assertion có thể gãy khi kernel drop).
2. Glue trong AppModel (nhu cầu decode, learned mapping, bounce) không test headless được vì nằm ở app target — nếu sau này muốn test, cần tách policy sang HSControlCore (out of scope phiên này theo §1).
3. `Song.addedAt` qua ISO8601 mất fractional seconds — chỉ là metadata, không ảnh hưởng vận hành; ghi nhận để nếu sau này dùng mốc thời gian chính xác thì đổi strategy.
4. Không phát hiện issue nào thuộc phạm vi AI-1 (TimecodeClock/PlaybackEngine/CueScheduler/AudioEngine/AudioClockPolicy/sourceAnchorSeconds) — không có mục cần report sang AI-1.

## Final Status

- `swift test` cuối phiên: **269 tests / 43 suites — PASS, exit 0** (251 cũ + 18 mới).
- `rg "mainAudioSongID|offsetFrames|MainAudioEngine" Sources`: chỉ còn trong comment/tài liệu khẳng định sự vắng mặt + test invariant — không có symbol thật.
- Không file nào >500 dòng (lớn nhất 455 — AppModel.swift).
- Thay đổi code: 2 file trong phạm vi AI-2 (AppModel.swift, AppModel+Record.swift) + 1 file test mới. Không thêm third-party, không đổi `.hsc`, không đụng AI-1.
