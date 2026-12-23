import AudioToolbox
import CoreAudio
import Foundation

/// The Mac's volume, and which apps play something. macOS answers in its own time, now and then in tenths of a second, so
/// it is asked on a thread of its own.
enum InstantSound {
    private static let queue = DispatchQueue(label: "wingsuit.instant.sound", qos: .userInitiated)

    private static func ask<Answer: Sendable>(_ question: @escaping @Sendable () -> Answer) async -> Answer {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: question()) }
        }
    }

    static func volume() async -> InstantVolume? {
        await ask {
            guard let device = outputDevice(), let level = level(of: device) else { return nil }
            return InstantVolume(level: level, isMuted: isMuted(device) ?? false, output: device)
        }
    }

    /// Sets the volume, from 0 to 1. What is turned up can be heard: that ends muting, as the Mac's own keys do.
    static func setVolume(_ level: Double) async -> Bool {
        await ask {
            guard let device = outputDevice(), setLevel(Float32(min(max(level, 0), 1)), of: device) else { return false }
            if level > 0, isMuted(device) == true { setMuted(false, device) }
            return true
        }
    }

    static func setMuted(_ on: Bool) async -> Bool {
        await ask {
            guard let device = outputDevice() else { return false }
            return setMuted(on, device)
        }
    }

    /// Puts the volume back as it was, on the output it was read from. What was off is off before it is loud again: nothing is heard in between.
    static func putBack(_ volume: InstantVolume) async -> Bool {
        await ask {
            guard let device = outputDevice(), volume.output.map({ $0 == device }) ?? true else { return false }
            if volume.isMuted, !setMuted(true, device) { return false }
            guard setLevel(Float32(min(max(volume.level, 0), 1)), of: device) else { return false }
            // Some outputs come on by themselves as they are turned up.
            return (isMuted(device) ?? false) == volume.isMuted || setMuted(volume.isMuted, device)
        }
    }

    /// The apps whose sound can be heard now, by identifier: not parts of macOS, nor `me`, nor apps that also listen to a
    /// microphone, which are in a call. Before macOS 14.2 there is no telling: nil.
    static func appsPlaying(besides me: pid_t) async -> [String]? {
        guard #available(macOS 14.2, *) else { return nil }
        return await ask {
            objects(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList).compactMap { process -> String? in
                guard value(process, kAudioProcessPropertyIsRunningOutput, UInt32(0)) == 1, value(process, kAudioProcessPropertyPID, pid_t(-1)) != me,
                      value(process, kAudioProcessPropertyIsRunningInput, UInt32(0)) != 1,
                      let bundleID = text(process, kAudioProcessPropertyBundleID),
                      !InstantMediaRules.isPartOfMacOS(bundleID) else { return nil }
                return bundleID
            }
        }
    }

    // MARK: Asking CoreAudio

    private static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                                _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    private static func value<Value>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ fallback: Value) -> Value {
        value(object, address(selector)) ?? fallback
    }

    private static func value<Value>(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress) -> Value? {
        var address = address
        guard AudioObjectHasProperty(object, &address) else { return nil }
        var size = UInt32(MemoryLayout<Value>.size)
        return withUnsafeTemporaryAllocation(of: Value.self, capacity: 1) { buffer -> Value? in
            guard let place = buffer.baseAddress, AudioObjectGetPropertyData(object, &address, 0, nil, &size, place) == noErr,
                  size == UInt32(MemoryLayout<Value>.size) else { return nil }
            return place.pointee
        }
    }

    private static func text(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = address(selector)
        var size = UInt32(MemoryLayout<CFString?>.size)
        var text: Unmanaged<CFString>?
        guard AudioObjectHasProperty(object, &address),
              AudioObjectGetPropertyData(object, &address, 0, nil, &size, &text) == noErr else { return nil }
        return text?.takeRetainedValue() as String?
    }

    private static func objects(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> [AudioObjectID] {
        var address = address(selector)
        var size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var list = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &list) == noErr else { return [] }
        return Array(list.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    private static func set<Value>(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ value: Value) -> Bool {
        var address = address
        var isSettable = DarwinBoolean(false)
        guard AudioObjectHasProperty(object, &address), AudioObjectIsPropertySettable(object, &address, &isSettable) == noErr, isSettable.boolValue
        else { return false }
        return withUnsafePointer(to: value) { AudioObjectSetPropertyData(object, &address, 0, nil, UInt32(MemoryLayout<Value>.size), $0) == noErr }
    }

    // MARK: The output

    private static func outputDevice() -> AudioObjectID? {
        let device: AudioObjectID = value(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectUnknown)
        return device == kAudioObjectUnknown ? nil : device
    }

    /// The volume as the Mac's own keys and Control Center have it.
    private static let mainVolume = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeOutput)
    private static func channelVolume(_ channel: UInt32) -> AudioObjectPropertyAddress {
        address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, channel)
    }

    private static func level(of device: AudioObjectID) -> Double? {
        var settable = DarwinBoolean(false)
        var main = mainVolume
        if let level: Float32 = value(device, main), AudioObjectIsPropertySettable(device, &main, &settable) == noErr,
           settable.boolValue { return Double(level) }
        let channels = (0...2).compactMap { channel -> Float32? in value(device, channelVolume(UInt32(channel))) }
        return channels.isEmpty ? nil : Double(channels.reduce(0, +)) / Double(channels.count)
    }

    private static func setLevel(_ level: Float32, of device: AudioObjectID) -> Bool {
        if set(device, mainVolume, level) { return true }
        // Outputs that only have a volume for each side.
        return (0...2).map { set(device, channelVolume(UInt32($0)), level) }.contains(true)
    }

    private static func isMuted(_ device: AudioObjectID) -> Bool? {
        let muted: UInt32? = value(device, address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput))
        return muted.map { $0 != 0 }
    }

    @discardableResult
    private static func setMuted(_ on: Bool, _ device: AudioObjectID) -> Bool {
        set(device, address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput), UInt32(on ? 1 : 0))
    }
}
