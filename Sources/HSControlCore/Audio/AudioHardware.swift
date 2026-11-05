import Foundation
import CoreAudio

/// Kiểm tra thiết bị ra audio trước khi chạm AVAudioEngine.
///
/// Lý do: khi không có output device (SSH, CI, test runner headless), `AVAudioEngine.prepare()`/
/// `start()` sẽ ném ObjC exception làm chết tiến trình — không thể catch từ Swift.
/// Phải kiểm tra trước bằng CoreAudio và bỏ qua audio nếu không có thiết bị.
public enum AudioHardware {

    /// ID thiết bị output mặc định. 0 = không có.
    public static func defaultOutputDeviceID() -> AudioDeviceID {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        return status == noErr ? deviceID : 0
    }

    /// Có output device và nó có stream ra không.
    public static func hasUsableOutput() -> Bool {
        let deviceID = defaultOutputDeviceID()
        guard deviceID != 0 else { return false }

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &size) == noErr, size > 0 else {
            return false
        }

        let rawPointer = UnsafeMutableRawPointer.allocate(
            byteCount: Int(size),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { rawPointer.deallocate() }
        let listPointer = rawPointer.bindMemory(to: AudioBufferList.self, capacity: 1)
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, listPointer) == noErr else {
            return false
        }

        let buffers = UnsafeMutableAudioBufferListPointer(listPointer)
        return buffers.reduce(0) { $0 + Int($1.mNumberChannels) } > 0
    }
}
