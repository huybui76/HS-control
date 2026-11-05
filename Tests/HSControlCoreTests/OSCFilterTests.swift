import Testing
import Foundation
@testable import HSControlCore

@Suite("OSC Filter")
struct OSCFilterTests {

    @Test("Preset connect chỉ nhận /connect")
    func connectPreset() {
        #expect(OSCFilter.passes("/composition/layers/1/clips/1/connect", preset: .connect))
        #expect(!OSCFilter.passes("/composition/layers/1/clips/1/position", preset: .connect))
        #expect(!OSCFilter.passes("/composition/master", preset: .connect))
    }

    @Test("Telemetry bị nhận diện là noise")
    func noiseDetection() {
        #expect(OSCFilter.isNoise("/composition/layers/1/clips/1/position"))
        #expect(OSCFilter.isNoise("/composition/position"))
        #expect(OSCFilter.isNoise("/composition/layers/1/clips/1/values"))
        #expect(OSCFilter.isNoise("/composition/tempocontroller/tempo"))
        #expect(!OSCFilter.isNoise("/composition/layers/1/clips/1/connect"))
    }

    @Test("Preset all bỏ telemetry nhưng giữ connect")
    func allPreset() {
        #expect(OSCFilter.passes("/composition/layers/1/clips/1/connect", preset: .all))
        #expect(!OSCFilter.passes("/composition/layers/1/clips/1/position", preset: .all))
        #expect(!OSCFilter.passes("/composition/layers/1/clips/1/speed", preset: .all))
    }

    @Test("Preset connectColumns nhận cả cột")
    func connectColumns() {
        #expect(OSCFilter.passes("/composition/layers/1/clips/1/connect", preset: .connectColumns))
        #expect(OSCFilter.passes("/composition/columns/3/connect", preset: .connectColumns))
        #expect(OSCFilter.isColumnConnect("/composition/columns/3/connect"))
    }

    @Test("Preset regex")
    func regexPreset() {
        #expect(OSCFilter.passes("/foo/bar", preset: .regex, regex: "bar"))
        #expect(!OSCFilter.passes("/foo/bar", preset: .regex, regex: "^/baz"))
        #expect(!OSCFilter.passes("/foo/bar", preset: .regex, regex: "[unclosed"))
    }

    @Test("Blocked segments")
    func blockedSegments() {
        #expect(OSCFilter.isBlockedAddress("/composition/position"))
        #expect(OSCFilter.isBlockedAddress("/composition/audio/1/volume"))
        #expect(!OSCFilter.isBlockedAddress("/composition/layers/1/clips/1/connect"))
    }

    @Test("Learn chỉ học address quan trọng")
    func learnable() {
        #expect(OSCLearn.isLearnable("/composition/layers/1/clips/1/connect"))
        #expect(OSCLearn.isLearnable("/composition/columns/2/connect"))
        #expect(!OSCLearn.isLearnable("/composition/layers/1/clips/1/position"))
        #expect(!OSCLearn.isLearnable("/composition/layers/1/clips/1/values"))
        #expect(!OSCLearn.isLearnable("/composition/masterfader"))
    }
}
