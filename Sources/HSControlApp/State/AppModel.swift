import Foundation
import AppKit
import HSControlCore
import Observation

/// Model trung tâm của UI. @MainActor: mọi state UI ở đây.
///
/// Nó KHÔNG quyết định thời gian — chỉ đọc snapshot từ PlaybackEngine.
/// Render được kích hoạt bởi một display timer 60 Hz, hoàn toàn tách khỏi timecode.
@MainActor
@Observable
final class AppModel {

    // MARK: - Dữ liệu project

    var project: Project
    var documentURL: URL?
    var isDirty = false
    var statusMessage = ""
    /// Ngôn ngữ UI. Đổi giá trị này sẽ rebuild toàn bộ cây view (xem .id(model.language)).
    var language: AppLanguage = .current

    // MARK: - Transport hiển thị

    /// 60 Hz state đặt trong object riêng để không invalidate toàn bộ UI.
    let clock = ClockModel()
    var transport: TransportSnapshot {
        get { clock.transport }
        set { clock.transport = newValue }
    }
    var isPlaying: Bool { clock.transport.isPlaying }
    var speed: Double = 1
    var loop: Bool = false

    // MARK: - Lựa chọn

    var selectedFolderID: UUID?
    var selectedCueIDs: Set<UUID> = []
    var selectedClipID: UUID?
    /// Lane đang được chọn trong gutter (để tô sáng + xác nhận xoá).
    var selectedLaneID: UUID?
    /// Lane đang chờ xác nhận xoá. nil = không hiện hộp thoại.
    var pendingLaneDeletionID: UUID?
    var selectedTab: RightTab = .osc
    var timelineTool: TimelineTool = .select
    var followPlayhead = false

    enum RightTab: String, CaseIterable, Identifiable {
        case osc, lan, record, monitor
        var id: String { rawValue }

        var title: String {
            switch self {
            case .osc: return Loc.t("panel.osc")
            case .lan: return Loc.t("panel.lan")
            case .record: return Loc.t("panel.record")
            case .monitor: return Loc.t("panel.monitor")
            }
        }
    }

    enum TimelineTool: String, CaseIterable, Sendable {
        case select, cut, quickCut
    }

    // MARK: - OSC

    var listenPort: UInt16 = 7000
    var targets: [OSCTarget] = []
    var monitorRows: [OSCMonitor.Row] = []
    var monitorEnabled = false
    var monitorPaused = false
    var monitorFilter = ""
    var oscReceiveStats = OSCReceiver.Stats()
    var osLearnEnabled = false
    /// "Test OSC" mặc định OFF: không mở socket khi user chưa bật.
    var oscReceiverActive = false

    // MARK: - REC

    var isRecording = false
    /// Ghi nhớ lựa chọn REC giữa các lần chạy.
    ///
    /// Trước M12 ba lựa chọn này chỉ sống trong bộ nhớ: mở lại app, REC tự quay về
    /// OSC/Ghi thêm dù người vận hành đã chọn MIDI. Trong show thật, bấm R theo phản xạ
    /// mà nguồn đã đổi ngầm nghĩa là mất trọn một đoạn ghi. Lưu vào UserDefaults
    /// (KHÔNG đụng `.hsc`: đây là lựa chọn của máy vận hành, không phải dữ liệu project).
    var recMode: Recorder.Mode = .overdub { didSet { Self.storeRecSettings(self) } }
    var recSource: RecSource = .osc { didSet { Self.storeRecSettings(self) } }
    var recLaneName = "R1"
    var recFilter: RecFilterPreset = .connect
    var recFilterRegex = ""
    var midiTemplate = "/midi/note/{n}"
    var midiBounce = false
    var midiDevices: [MIDIDeviceInfo] = []
    var selectedMIDIDeviceID: String?
    var midiNoteMode: Recorder.NoteMode = .auto

    enum RecSource: String, CaseIterable, Sendable {
        case osc, midi
    }

    // MARK: - Cue/audio editing

    var cueSearch = ""
    var songSearch = ""

    // MARK: - Timeline view state (không phải nguồn thời gian)

    var rowHeight: Double = 46
    var viewPixelsPerSecond: Double?
    var viewStartSecondsStored: Double = 0
    /// Cuộn dọc của RIÊNG timeline (không phải cuộn cửa sổ/sidebar). 0 = lane trên cùng.
    var verticalScrollOffset: Double = 0
    /// Bài đang mở rộng danh sách cue trong panel trái. Cho phép nhiều Bài cùng mở.
    var expandedFolderIDs: Set<UUID> = []
    /// Cue definition đang được đổi tên inline (double-click / context menu).
    var renamingCueID: UUID?
    var converterVisibleStored = false
    var waveformStore = WaveformStore()
    var peakLevels: [UUID: [PeakLevel]] = [:]
    /// Tăng khi waveform decode xong — buộc timeline redraw.
    var peakRevision: Int = 0
    /// Tăng mỗi khi nội dung Bài đổi — timeline dùng làm chữ ký thay vì hash 5000 cue mỗi frame.
    var contentRevision: Int = 0
    var audioClipboard: [AudioClipboardItem] = []
    var cueClipboard: [CueClipboardItem] = []
    /// Placement của Float cue -> khoá "ccNcM", để gộp CC trong một phiên REC.
    var floatControllers: [UUID: String] = [:]
    /// Snapshot đầu thao tác kéo (move/trim): cả cú kéo chỉ tạo MỘT undo step.
    var interactionSnapshot: Folder?
    var interactionLabel: String = ""
    /// Frame gốc của từng cue khi bắt đầu kéo nhóm.
    var interactionBaseFrames: [UUID: Int] = [:]


    /// Note MIDI đang giữ, chờ Note Off để phân loại Trigger/Piano.
    var pendingNotes: [String: PendingNote] = [:]
    /// Phím MIDI -> cue OSC đã Learn (address + args THẬT của message đã học).
    /// Không hardcode template khi phím đã Learn — xem AppModel+Record.learnedMapping.
    var midiAddressMap: [String: LearnedMIDIMapping] = [:]

    // MARK: - Converter

    var converter = ConverterModel()

    // MARK: - Subsystems (nonisolated core)

    let engine: PlaybackEngine
    let oscReceiver = OSCReceiver()
    let learn = OSCLearn()
    let midiInput = MIDIInput()
    let recorder = Recorder()
    let projectStore = ProjectStore()
    let hub = RealtimeHub()
    /// Verify hai chiều dùng chung cho mọi target; reply đi qua handleIncomingOSC.
    let verifier = OSCVerify()

    var monitor: OSCMonitor { hub.monitor }
    var oscSender: OSCSender { hub.sender }

    var undoHistories: [UUID: UndoHistory] = [:]
    private var renderTask: Task<Void, Never>?
    private var autosaveTask: Task<Void, Never>?
    private var lastMonitorPull: Date = .distantPast
    var songURLs: [UUID: URL] = [:]
    var securityScopes: [UUID: @Sendable () -> Void] = [:]

    // MARK: - Singleton

    /// Một instance duy nhất cho toàn app. Engine và OSC receiver chỉ được có một.
    static let shared = AppModel()

    // MARK: - Khoi tao

    private init() {
        let loaded = Self.loadAutosaveOrNew()
        project = loaded
        selectedFolderID = loaded.activeSongID
        speed = loaded.settings.speedPlaceholder
        listenPort = loaded.settings.listenPort
        targets = loaded.settings.targets
        recFilter = loaded.settings.recFilter
        recFilterRegex = loaded.settings.recFilterRegex
        midiTemplate = loaded.settings.midiTemplate
        loop = loaded.settings.loop
        engine = PlaybackEngine()
        wireEngine()
        resolveLibraryURLs()
        syncHubSongURLs()
        refreshTransport()
        // Sau khi mọi thuộc tính đã có giá trị mới được đọc UserDefaults.
        restoreRecSettings()
    }

    // MARK: - Lựa chọn REC được ghi nhớ

    private enum RecDefaultsKey {
        static let mode = "com.hs.control.rec.mode"
        static let source = "com.hs.control.rec.source"
    }

    private func restoreRecSettings() {
        let defaults = UserDefaults.standard
        // Đọc CẢ HAI trước khi gán: `didSet` lưu lại toàn bộ cụm, nên nếu gán `recMode`
        // trước thì nó ghi đè `recSource` vừa đọc bằng giá trị mặc định.
        let storedMode = defaults.string(forKey: RecDefaultsKey.mode).flatMap(Recorder.Mode.init(rawValue:))
        let storedSource = defaults.string(forKey: RecDefaultsKey.source).flatMap(RecSource.init(rawValue:))
        if let storedMode { recMode = storedMode }
        if let storedSource { recSource = storedSource }
    }

    private static func storeRecSettings(_ model: AppModel) {
        let defaults = UserDefaults.standard
        defaults.set(model.recMode.rawValue, forKey: RecDefaultsKey.mode)
        defaults.set(model.recSource.rawValue, forKey: RecDefaultsKey.source)
    }

    // MARK: - Khởi động

    func start() {
        syncHubSongURLs()
        startRenderLoop()
        startOSC()
        startMIDI()
        applySettingsToEngine()
    }

    func shutdown() {
        renderTask?.cancel()
        autosaveTask?.cancel()
        // Ghi autosave ĐỒNG BỘ khi thoát: bản ghi debounce là task detached, app có thể
        // chết trước khi nó chạy xong. File chỉ vài chục KB nên chặn ở đây là chấp nhận được.
        flushAutosave()
        stopOSC()
        midiInput.releaseAllNotes()
        midiInput.shutdown()
        engine.stop()
    }

    private func wireEngine() {
        let hub = self.hub
        engine.configure(
            // Engine chạy trên queue riêng: chỉ chạm RealtimeHub (thread-safe), không chạm model.
            songURL: { songID in hub.songURL(songID) },
            oscDispatch: { message in
                hub.dispatch(message)
            },
            outgoing: { message, frame in
                hub.noteOutgoing(message, frame: Int(frame.rounded()))
            },
            onStateChange: { [weak self] snapshot in
                Task { @MainActor in self?.transport = snapshot }
            }
        )
    }

    private func applySettingsToEngine() {
        engine.setProject(project, resetTransport: false)
        engine.setMasterVolume(project.settings.masterVolume)
        engine.setLoop(loop)
        engine.setFPS(project.settings.fps)
    }

    // MARK: - Render 60 Hz (chỉ đọc, không quyết định thời gian)

    func startRenderLoop() {
        renderTask?.cancel()
        renderTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.refreshTransport()
                self?.pullMonitorIfVisible()
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    func refreshTransport() {
        // Chỉ gán khi snapshot THỰC SỰ đổi. `TransportSnapshot` là Equatable; gán một giá
        // trị bằng nhau vẫn làm SwiftUI đánh dấu view bẩn và dựng lại cả cây 60 lần/giây
        // dù đang tạm dừng — đốt CPU vô ích và làm UI giật khi timeline lớn.
        let next = engine.snapshot()
        guard next != transport else { return }
        transport = next
    }

    func pullMonitorIfVisible() {
        guard monitorEnabled, !monitorPaused else { return }
        let now = Date()
        guard now.timeIntervalSince(lastMonitorPull) > 0.06 else { return }
        lastMonitorPull = now
        monitorRows = monitor.snapshot()
        oscReceiveStats = oscReceiver.stats()
    }

    // MARK: - Transport actions

    func togglePlay() {
        if engine.timecodeSnapshot().isPlaying {
            engine.pause()
        } else {
            if isRecording { prepareRecordingOnPlay() }
            engine.play()
        }
        refreshTransport()
    }

    func stop() {
        engine.stop()
        endRecordingIfNeeded()
        refreshTransport()
    }

    func seek(toFrame frame: Double) {
        engine.seek(to: max(0, frame))
        refreshTransport()
    }

    func nudge(frames: Double) {
        engine.nudge(frames: frames)
        refreshTransport()
    }

    func setSpeed(_ value: Double) {
        speed = value
        engine.setSpeed(value)
        markDirty()
        refreshTransport()
    }

    func toggleLoop() {
        loop.toggle()
        engine.setLoop(loop)
        markDirty()
        refreshTransport()
    }

    func setFPS(_ fps: FPS) {
        project.settings.fps = fps
        engine.setFPS(fps)
        markDirty()
        refreshTransport()
    }

    func setMasterVolume(_ value: Double) {
        project.settings.masterVolume = value
        engine.setMasterVolume(value)
        markDirty()
    }

    // MARK: - Persistence

    func markDirty() {
        isDirty = true
        saveAutosaveSoon()
    }

    func saveAutosaveSoon() {
        autosaveTask?.cancel()
        autosaveTask = Task { @MainActor [weak self] in
            // Debounce 1 giây.
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.writeAutosave()
        }
    }

    /// Snapshot project + settings runtime để ghi ra đĩa.
    private func autosaveSnapshot() -> Project {
        var snapshot = project
        snapshot.settings.fps = transport.fps
        snapshot.settings.listenPort = listenPort
        snapshot.settings.targets = targets
        snapshot.settings.recFilter = recFilter
        snapshot.settings.recFilterRegex = recFilterRegex
        snapshot.settings.midiTemplate = midiTemplate
        snapshot.settings.loop = loop
        return snapshot
    }

    func writeAutosave() {
        AppPaths.ensureDirectories()
        let snapshot = autosaveSnapshot()
        let store = projectStore
        let url = AppPaths.autosaveURL
        Task.detached(priority: .utility) {
            try? store.save(snapshot, to: url)
        }
    }

    /// Ghi đồng bộ, dùng khi thoát app.
    func flushAutosave() {
        AppPaths.ensureDirectories()
        try? projectStore.save(autosaveSnapshot(), to: AppPaths.autosaveURL)
    }

    nonisolated static func loadAutosaveOrNew() -> Project {
        AppPaths.ensureDirectories()
        if let data = try? Data(contentsOf: AppPaths.autosaveURL),
           let project = try? ProjectStore().decode(data) {
            return project
        }
        return .empty()
    }

    func loadProject(from url: URL) {
        do {
            let loaded = try projectStore.load(from: url)
            project = loaded
            documentURL = url
            selectedFolderID = loaded.activeSongID
            resolveLibraryURLs()
            applySettingsToEngine()
            undoHistories.removeAll()
            isDirty = false
            refreshTransport()
            statusMessage = Loc.t("status.opened")
        } catch {
            statusMessage = "\(Loc.t("status.openFailed")): \(error)"
        }
    }

    func saveProject(to url: URL? = nil) {
        let target = url ?? documentURL
        guard let target else { return }
        var snapshot = project
        snapshot.settings.fps = transport.fps
        snapshot.settings.listenPort = listenPort
        snapshot.settings.targets = targets
        snapshot.settings.recFilter = recFilter
        snapshot.settings.recFilterRegex = recFilterRegex
        snapshot.settings.midiTemplate = midiTemplate
        snapshot.settings.loop = loop
        do {
            try projectStore.save(snapshot, to: target)
            project = snapshot
            documentURL = target
            isDirty = false
            statusMessage = Loc.t("status.saved")
        } catch {
            statusMessage = "\(Loc.t("status.saveFailed")): \(error)"
        }
    }
}

private extension Settings {
    /// Bản cũ có thể không có speed trong Settings; transport dùng 1x làm mặc định.
    var speedPlaceholder: Double { 1 }
}

extension AppModel {

    /// Thay toàn bộ project (dự án mới / mở file). Reset transport và undo của mọi Bài.
    func replaceProject(_ newProject: Project) {
        project = newProject
        documentURL = nil
        selectedFolderID = newProject.activeSongID
        selectedCueIDs.removeAll()
        selectedClipID = nil
        undoHistories.removeAll()
        songURLs.removeAll()
        peakLevels.removeAll()
        isDirty = false
        resolveLibraryURLs()
        syncHubSongURLs()
        engine.setProject(newProject)
        refreshTransport()
    }
}

extension AppModel {

    func setLanguage(_ language: AppLanguage) {
        AppLanguage.set(language)
        self.language = language
    }
}

extension AppModel {

    // MARK: - Interaction (kéo/thả) = một undo step

    /// Gọi khi bắt đầu kéo clip/cue. Lưu snapshot hiện tại làm mốc hoàn tác.
    func beginInteraction(_ label: String) {
        guard interactionSnapshot == nil, let folder = activeFolder else { return }
        interactionSnapshot = folder
        interactionLabel = label
    }

    /// Gọi khi kết thúc kéo: ghi đúng một undo step từ snapshot đầu thao tác.
    func endInteraction() {
        guard let snapshot = interactionSnapshot else { return }
        defer {
            interactionSnapshot = nil
            interactionLabel = ""
            resetInteractionBaseFrames()
        }
        // Không có thay đổi thật -> không tạo undo rác.
        guard let current = activeFolder, current != snapshot else { return }
        undoHistory(for: snapshot.id).record(snapshot, label: interactionLabel)
        markDirty()
    }
}
