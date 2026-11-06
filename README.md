# HS CONTROL

Ứng dụng timecode native cho macOS, viết lại từ bản Electron **HS TIMECODE** bằng Swift + SwiftUI + AppKit.

Mục đích giữ nguyên: bạn gõ MIDI vào Resolume Arena, app **nghe OSC** từ Resolume và **ghi lại thành cue theo timecode**, sau đó **phát lại OSC đúng frame** để Resolume tự bật clip như đã diễn.

- Bundle ID: `com.hs.control`
- Phiên bản: `0.1.0` (schema project: 1)
- Yêu cầu: macOS 14+, Apple Silicon (arm64)
- Ngôn ngữ UI: Tiếng Việt (mặc định) / English

---

## Tính năng

- **Đồng hồ timecode** `HH:MM:SS:FF` ở 24/25/30/60 fps, chạy theo nhạc hoặc tự do.
- **Một nguồn thời gian duy nhất**: `TimecodeClock`. Khi playhead nằm trong clip nhạc, frame suy ra từ sample position của `AVAudioPlayerNode` (audio-master); ngoài clip dùng đồng hồ monotonic.
- **Nghe OSC (UDP)** trên cổng cấu hình được (mặc định `7000`), monitor 2 tab OSC/MIDI, 4 preset lọc khi ghi.
- **Ghi cue từ OSC hoặc MIDI** với 2 chế độ *Ghi thêm* / *Ghi đè*, dọn trùng, một phiên REC = một bước hoàn tác.
- **Phát lại cue**: trigger + piano (note on/off), nhiều target OSC, verify 2 chiều.
- **Timeline nhiều lane** (V/A/R), cue, playhead, follow, zoom 0.5–800 px/s, multi-select, kéo nhóm.
- **Audio**: thư viện nhạc, clip trên timeline, cut/resize/mute/volume/fade, waveform LOD có cache.
- **Nhiều Bài**: mỗi Bài là project độc lập (cue/placement/lane/clip/playhead riêng), không rò dữ liệu.
- **Lưu/mở `.hsc`** với atomic write, bookmark bảo mật, autosave debounce 1 s, undo 60 bước.
- **SMALL window** 454×468, always-on-top tuỳ chọn, đồng bộ 2 chiều với cửa sổ chính.
- **Convert nhạc bằng ffmpeg**: batch, tối đa 2 job song song, pause/resume/cancel.
- **Song ngữ Việt/Anh** toàn bộ UI (182 khoá chuỗi), không hardcode string.

---

## Build & chạy

Yêu cầu: Xcode 16+/Swift 6 (đã kiểm tra Swift 6.2.4, Xcode 26.3).

```bash
# Build + đóng gói .app vào build/
Scripts/build-app.sh release

# Chạy
open "build/HS CONTROL.app"
```

Script `build-app.sh` dựng bundle chuẩn (`Contents/MacOS`, `Info.plist`, `Assets.car`, `.lproj`, PkgInfo), sau đó ký ad-hoc để chạy local.

### Script phụ

| Script | Việc |
|---|---|
| `Scripts/localize.sh` | Biên dịch `Localizable.xcstrings` → `vi.lproj` / `en.lproj` (`xcstringstool`). Chạy lại sau khi sửa chuỗi. |
| `Scripts/compile-assets.sh` | Biên dịch `Assets.xcassets` → `Assets.car` vào bundle SPM (`actool`). Thường `build-app.sh` đã làm. |
| `Scripts/make-dmg.sh` | Đóng gói DMG phát hành (ký Developer ID + notarize nếu có chứng chỉ). |

### Test

```bash
swift test
```

Hiện tại: **269 test / 43 suite** đều pass (chạy lặp 5 lần, 0 fail), gồm frame math,
timecode drift 30 phút, audio clock switching, OSC encode/decode, OSC stress 100.000 packet,
OSC verify edge cases, cue scheduling khi danh sách đổi giữa show, waveform LOD,
cut/resize audio, persistence/atomic write, recorder hardening, MIDI classify, converter,
hiệu năng timeline 5000 cue, và các invariant kiến trúc.

Kết quả:
[`M11_FIELD_VALIDATION.md`](M11_FIELD_VALIDATION.md) — **M11 SOFTWARE HARDENING PASS**
[`M12_FIELD_VALIDATION.md`](M12_FIELD_VALIDATION.md) — **M12 FIELD VALIDATION PASS**
[`M13_RELEASE_REPORT.md`](M13_RELEASE_REPORT.md) — M13 release engineering (signing blocked)
[`RELEASE_CHECKLIST.md`](RELEASE_CHECKLIST.md) — checklist phát hành
Baseline: [`M11_BASELINE.md`](M11_BASELINE.md). Báo cáo milestone: [`MILESTONE_REPORT.md`](MILESTONE_REPORT.md).

---

## Thiết lập Resolume Arena

| Thiết bị | Cổng |
|---|---|
| HS CONTROL **nghe** (Resolume OSC **Output** gửi về) | `7000` |
| HS CONTROL **gửi lệnh** (Resolume OSC **Input**) | `7001` |

Trong Resolume: **Arena → Preferences → OSC**

1. **Input** port: `7001` (mặc định Resolume).
2. **Output**: bật, địa chỉ `127.0.0.1`, cổng `7000`.

Nếu cổng `7000` báo bận: app khác đang chiếm — tắt app đó rồi bấm **Áp dụng** ở ô *Cổng nghe*, hoặc đổi cổng và sửa Output port trong Resolume cho khớp.

Bật **Test OSC** trong app để mở socket; khi tắt hết REC/MON/LEARN, packet chỉ được đếm mà không decode (tối ưu cho telemetry dày của Resolume).

---

## Quy trình làm show

1. Chọn **Bài**, chọn **NGUỒN = Nhạc** (hoặc để Tự do nếu nhạc chạy máy khác).
2. Bật **● REC** (`R`), chọn *Ghi thêm* hoặc *Ghi đè*, chọn bộ lọc.
3. Bấm **▶** (`Space`) — đồng hồ chạy theo nhạc.
4. Gõ MIDI vào Resolume như biểu diễn bình thường; mỗi clip bật ra thành một cue trong **DANH SÁCH CUE** và trên timeline.
5. Bấm **■** để dừng. Muốn ghi thêm đoạn giữa: seek tới vị trí rồi *Ghi thêm*; muốn ghi lại đoạn: *Ghi đè*.
6. **Phát lại**: tắt REC, về đầu, bấm **▶** — app gửi OSC đúng frame.

> Seek không "chase": tua qua cue thì cue đó không bắn; chỉ cue rơi đúng cửa sổ tick mới bắn.

---

## Phím tắt

| Phím | Chức năng |
|---|---|
| `Space` | Phát / tạm dừng |
| `R` | Bật/tắt REC |
| `S` | Dừng |
| `L` | Lặp |
| `F` | Theo thanh đỏ (follow) |
| `C` / `X` / `T` | Cut / Quick-cut / Select tool |
| `Home` | Về đầu |
| `←` / `→` | Tua ±1 frame (`Shift` = ±1 giây) |
| `Delete` | Xoá cue/clip đang chọn |
| `⌘S` / `⇧⌘S` / `⌘O` / `⌘N` | Lưu / Lưu thành / Mở / Dự án mới |
| `⌘C` / `⌘X` / `⌘V` / `⌘Z` / `⇧⌘Z` / `⌘A` | Clipboard & hoàn tác cho cue/clip |
| `⌘+` / `⌘-` | Zoom timeline |

Phím "trần" do `KeyboardRouter` xử lý và **không nuốt ký tự khi đang gõ** trong text field.

---

## Kiến trúc

```
Sources/
├── HSControlCore/          # logic realtime, không import AppKit/SwiftUI → test headless
│   ├── Timecode/           TimecodeClock, FrameMath, TimeSource
│   ├── Model/              Project, Song (Bài), Lane, CueDefinition, CuePlacement, AudioClip, Settings
│   ├── Persistence/        ProjectStore (atomic), SchemaMigration, BookmarkStore
│   ├── History/            UndoHistory (snapshot, cap 60)
│   ├── OSC/                Encoder/Decoder, Receiver (POSIX UDP 8 MB), Sender, Filter, Ring, Monitor, Learn, Verify
│   ├── Audio/              AudioEngine (AVAudioEngine), AudioClockPolicy, WaveformStore, AudioProbe, Converter(+Runner)
│   ├── MIDI/               MIDIInput (CoreMIDI UMP, hotplug), MIDIClassifier
│   └── Playback/           PlaybackEngine (+Transport/+Loop), CueScheduler, Recorder, FolderSnapshot
├── HSControlApp/           # UI + vòng đời app, toàn bộ @MainActor
│   ├── App/                HSControlApp, AppDelegate, AppCommands, KeyboardRouter, AppLanguage, Theme
│   ├── State/              AppModel (+Editing/+Folders/+OSC/+Record/+Timeline), ClockModel, RealtimeHub, ConverterModel
│   └── UI/                 MainWindow, OSCPanel (OSC/GHI/MON + Convert), MiniWindow (SMALL)
└── HSControlObjCShim/      # chỉ bắt NSException từ AVFAudio (Swift không bắt được)
```

**Nguyên tắc cứng đã thực thi**

1. **Một nguồn thời gian duy nhất** — `TimecodeClock`. Không `Timer`/`Date()` nào dùng làm nguồn timecode.
2. **Audio là master khi có clip** — frame suy từ sample position; `AudioClockPolicy` chọn Music trước (music đầu tiên theo `timelineStart`, rồi UUID cho tất định), fallback SFX, rồi monotonic. Hiệu chỉnh mềm 2%, resync cứng khi lệch > 1.5 frame.
3. **UI không quyết định thời gian** — render 60 Hz chỉ đọc snapshot; playhead cập nhật layer, không `needsDisplay`.
4. **OSC receive/send tách tuyệt đối** — receiver không chặn sender; gate decode khi REC/MON/LEARN đều tắt.
5. **Không block main thread** — file I/O, decode waveform, ffmpeg đều ngoài main.
6. **Project isolation** — mỗi Bài độc lập; chuyển Bài lưu/nạp state riêng; không có `offsetFrames`, không có "Main Audio" dùng chung.
7. **Không thư viện bên thứ ba** — chỉ Apple frameworks cho OSC/CoreMIDI/audio/UI. ffmpeg là công cụ ngoài, chỉ dùng cho tính năng Convert.

### Dữ liệu lưu ở đâu

| Việc | Đường dẫn |
|---|---|
| Project người dùng | file `.hsc` tuỳ chọn (JSON, atomic write) |
| Autosave | `~/Library/Application Support/com.hs.control/autosave.hsc` |
| Cache waveform | `~/Library/Caches/com.hs.control/peaks/` |
| Ngôn ngữ UI | `UserDefaults` khoá `com.hs.control.language` |

Audio file **không** được copy vào project; `Song` giữ security-scoped bookmark + `relativeHint` để khôi phục.

---

## Phát hành (M10)

```bash
# Ký Developer ID + notarize + staple (cần chứng chỉ & Apple ID đã cấu hình)
CODESIGN_IDENTITY="Developer ID Application: …" \
NOTARY_PROFILE="hscontrol-notary" \
Scripts/make-dmg.sh
```

Không có chứng chỉ thì script vẫn tạo DMG với chữ ký ad-hoc và in cảnh báo; máy đích sẽ thấy cảnh báo Gatekeeper (mở bằng chuột phải → Open). Xem mục dưới.

---

## Chưa có ở bản 1 (không phải bug)

Các mục dưới đây **cố tình chưa làm** trong v1:

- **LAN sync nhiều máy** (master/backup). Chưa có đồng bộ timecode/OSC giữa các máy.
- **Float automation playback** — Float chỉ được ghi và hiển thị, chưa phát lại automation.
- **Curve editor** cho automation/fade.
- **Đọc file `.json` v12 cũ** của bản Electron — không có công cụ migration một lần.
- **Decode LTC / SMPTE Input** — cờ `SMPTE Input` chỉ lưu và hiển thị, chưa đọc tín hiệu.
- **MIDI clock / MTC input**.
- **App Store / sandbox** — bản phát hành ngoài App Store.
- **Windows / Intel / iPad**.
- **Notarization** yêu cầu Developer ID + Apple ID/team ID của bạn; repo không kèm chứng chỉ nên bản phát hành hiện ký ad-hoc (Gatekeeper sẽ cảnh báo trên máy khác).

Ngoài ra: các menu do macOS cung cấp (Apple, File, Edit, View, Window, Help ở thanh menu chuẩn, và các mục con mặc định của chúng) vẫn theo ngôn ngữ hệ thống — đó là hành vi của OS, không phải chuỗi chưa localize. Các menu riêng của app (Cue, Phát, Dòng thời gian, Công cụ) đổi theo ngôn ngữ đã chọn.

---

## Đối chiếu milestone

| M | Nội dung | Trạng thái |
|---|---|---|
| M1 | Skeleton + timecode, play/pause/stop/loop/speed, seek, nudge | Xong — test drift 30 phút < 1 frame |
| M2 | OSC receive + monitor + 4 preset filter | Xong — 10k packet/5 s không crash |
| M3 | REC từ OSC + playback, overdub/overwrite, dedupe, undo phiên | Xong — 1000 cue phát 10 phút |
| M4 | Model + `.hsc` + autosave + atomic write + bookmark + undo 60 | Xong — test crash giữa save |
| M5 | CoreMIDI input, hotplug, phân loại Trigger/Piano, bounce | Xong (hotplug cần hardware thật để kiểm tay) |
| M6 | Timeline + cue list + inspector, 5000 cue | Xong — 5000 cue giữ 60 fps |
| M7 | Audio + waveform LOD + cache, cut/resize/mute/volume/fade | Xong — zoom 0.5–800 px/s |
| M8 | SMALL 454×468, always-on-top, đồng bộ 2 chiều | Xong |
| M9 | Convert ffmpeg batch + song ngữ Việt/Anh | Xong |
| M10 | DMG, ký Developer ID, notarize, staple | Xong phần DMG (`build/HS CONTROL-0.1.0.dmg`, ad-hoc); ký/notarize cần chứng chỉ của bạn |
| M11 | Software hardening | **PASS** (269 test, 0 warning) |
| M12 | Field validation trên Resolume + MIDI thật | **PASS** — 30 phút long-run, 0 crash, CPU khi rảnh 2 % |
| M13 | Release / signing / notarization | **BLOCKED** — đóng gói xong, thiếu Developer ID để ký + notarize |

---

## Ghi chú kỹ thuật đã xử lý

- **AVFAudio ném NSException** (Swift không catch được) → shim ObjC `HSAudioPrepareEngine` / `HSAudioStartEngine`; chạm `mainMixerNode` trước khi prepare.
- **`Voice.sourceAnchorSeconds`** phải là vị trí source sau khi seek, không phải `clip.sourceStart`.
- **`AudioVoiceSnapshot.hasSamplePosition`** quyết định voice có được làm clock hay không.
- **OSC bundle header** đúng 8 byte `#bundle\0`; decoder chặn depth > 16.
- **OSC receiver** đặt `SO_RCVBUF` 8 MB để không rơi packet khi Resolume xả telemetry.
- **SPM không chạy `actool`** → `Assets.car` phải được biên dịch và copy thủ công vào bundle.
- **`Bundle.main.localizedString` sẽ theo ngôn ngữ hệ thống** → `Loc` đọc trực tiếp `.lproj` đã chọn, mặc định `vi`.
- **macOS state restoration** từng làm mất cửa sổ chính khi mở lại → tắt restore (`NSQuitAlwaysKeepsWindows=false`, `NSSupportsAutomaticTermination/SuddenTermination=false`, không save state trong `AppDelegate`).
- **SMALL window** là cửa sổ AppKit (`SmallWindowController`), không phải `Scene` thứ hai: nếu để hai `Scene`, macOS khôi phục trạng thái "chỉ SMALL mở" và app khởi động thiếu cửa sổ chính. Cửa sổ SMALL vẫn `setFrameAutosaveName("")` trước `setContentSize(454×468)` để không bị khôi phục kích thước cũ.
- **Cửa sổ chính** dùng `Window` (không phải `WindowGroup`) để `openWindow`/Dock reopen chỉ focus cửa sổ cũ thay vì tạo thêm cửa sổ thứ hai; `isReleasedWhenClosed = false` để mở lại được sau khi đóng mà không mất state.
