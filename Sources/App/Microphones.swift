import AVFoundation
import AudioToolbox
import CoreAudio
import IOKit

/// What macOS says about its microphones, for the “Hey Wingsuit” listener; see `WakeMicrophone`. Reading
/// this asks the user nothing, and turns no microphone on. Never used in the self-test's safe mode.
enum Microphones {
    /// Which microphone to listen for “Hey Wingsuit” with, as things are now. Cheap enough for every second.
    static func choiceForWakeWord() -> WakeMicrophone {
        guard let usual = defaultInput().map(device) else { return .usual }
        // Every microphone is looked at only when it matters.
        guard usual.kind == .bluetooth else { return .usual }
        return WakeMicrophone.choose(usual: usual, all: inputs().map(device), lidIsClosed: lidIsClosed())
    }

    /// What the microphone in use is called for `UsualLoudness`: something that only tells it from others. Nil if there is none.
    static func nameNow(_ choice: WakeMicrophone = .usual) -> String? {
        let device: AudioDeviceID?
        if case .instead(let other) = choice { device = other } else { device = defaultInput() }
        guard let device else { return nil }
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceUID, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var identifier: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &identifier) == noErr, let identifier else { return nil }
        return UsualLoudness.name(of: identifier.takeRetainedValue() as String)
    }

    /// Makes `input` hear `device` rather than the microphone macOS uses. Before its engine is started.
    static func use(_ device: UInt32, for input: AVAudioInputNode) -> Bool {
        guard let unit = input.audioUnit else { return false }
        var id = AudioDeviceID(device)
        return AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                    &id, UInt32(MemoryLayout<AudioDeviceID>.size)) == noErr
    }

    private static let system = AudioObjectID(kAudioObjectSystemObject)

    private static func defaultInput() -> AudioDeviceID? {
        guard let id = number(of: system, kAudioHardwarePropertyDefaultInputDevice), id != AudioDeviceID(kAudioObjectUnknown) else { return nil }
        return id
    }

    /// Every device with a microphone.
    private static func inputs() -> [AudioDeviceID] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.prefix(Int(size) / MemoryLayout<AudioDeviceID>.size).filter(hasInput)
    }

    private static func hasInput(_ id: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration, mScope: kAudioDevicePropertyScopeInput,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size >= UInt32(MemoryLayout<AudioBufferList>.size) else {
            return false
        }
        let list = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { list.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, list) == noErr else { return false }
        let buffers = UnsafeMutableAudioBufferListPointer(list.assumingMemoryBound(to: AudioBufferList.self))
        return buffers.contains { $0.mNumberChannels > 0 }
    }

    private static func device(_ id: AudioDeviceID) -> WakeMicrophone.Device {
        let kind: WakeMicrophone.Kind
        switch number(of: id, kAudioDevicePropertyTransportType) ?? 0 {
        case kAudioDeviceTransportTypeBuiltIn:
            kind = .builtIn
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            kind = .bluetooth
        case kAudioDeviceTransportTypeUSB, kAudioDeviceTransportTypeFireWire, kAudioDeviceTransportTypeThunderbolt,
             kAudioDeviceTransportTypePCI, kAudioDeviceTransportTypeDisplayPort, kAudioDeviceTransportTypeHDMI:
            kind = .wired
        default:
            kind = .other
        }
        return WakeMicrophone.Device(id: id, kind: kind)
    }

    /// A property of a device, or of the system, that is a number: such as a device's number, or how it is connected.
    private static func number(of object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    /// A laptop with its lid closed, which cuts off its own microphone.
    private static func lidIsClosed() -> Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }
        let state = IORegistryEntryCreateCFProperty(service, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)
        return (state?.takeRetainedValue() as? Bool) ?? false
    }
}
