import CoreAudio
import Foundation

struct AudioInput {
    private var id = AudioDeviceID(kAudioObjectUnknown)
    private var pcm = AudioObjectPropertyAddress(mSelector: 0x6e6d3136, // 'nm16'
        mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var available: Bool { id != kAudioObjectUnknown }

    mutating func discover() {
        var query = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslateUIDToDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var uid: CFString = "app.nearmic.input" as CFString
        var size = UInt32(MemoryLayout.size(ofValue: id))
        var found = AudioDeviceID(kAudioObjectUnknown)
        let status = withUnsafePointer(to: &uid) {
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &query,
                UInt32(MemoryLayout<CFString>.size), $0, &size, &found)
        }
        id = status == noErr && found != kAudioObjectUnknown && AudioObjectHasProperty(found, &pcm)
            ? found : AudioDeviceID(kAudioObjectUnknown)
    }

    mutating func write(_ data: Data = Data()) {
        guard available else { return }
        var block = data as CFData
        let result = withUnsafePointer(to: &block) {
            AudioObjectSetPropertyData(id, &pcm, 0, nil, UInt32(MemoryLayout<CFData>.size), $0)
        }
        if result != noErr { id = AudioDeviceID(kAudioObjectUnknown) }
    }
}
