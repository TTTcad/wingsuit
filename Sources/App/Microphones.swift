import AppKit
import AudioToolbox
import CoreAudio
import IOKit

/// What macOS says about its microphones; see `MicrophoneChoice`. Reading this asks the user nothing, and turns no microphone on.
/// Never used in the self-test's safe mode.
@MainActor
enum Microphones {
    /// Which one to listen with, as things are now. Cheap enough for every second.
    static func choose(_ wanted: MicrophoneChoice.Wanted, isForWakeWord: Bool = false) -> MicrophoneChoice {
        let all = connected(), usual = defaultInput()
        return MicrophoneChoice.choose(wanted, usual: all.first { $0.id == usual } ?? usual.map { device($0, around()) }, all: all,
                                       lidIsClosed: lidIsClosed(), silent: passedOver.now(forWakeWord: isForWakeWord, at: SpeechController.clock()),
                                       isForWakeWord: isForWakeWord)
    }

    /// Those that can be picked in Settings, by name.
    static func all() -> [MicrophoneChoice.Device] {
        connected().filter { !$0.identifier.isEmpty && !$0.name.isEmpty }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// What Settings calls it. Nil if there is none.
    static func title(_ choice: MicrophoneChoice) -> String? {
        number(choice).flatMap { text($0, kAudioObjectPropertyName) }
    }

    /// What the microphone in use is called for `UsualLoudness`: something that only tells it from others. Nil if there is none.
    static func nameNow(_ choice: MicrophoneChoice = .usual) -> String? {
        number(choice).flatMap { text($0, kAudioDevicePropertyDeviceUID) }.map(UsualLoudness.name(of:))
    }

    private static func number(_ choice: MicrophoneChoice) -> AudioDeviceID? {
        switch choice {
        case .usual: return defaultInput()
        case .instead(let device): return device
        case .none: return nil
        }
    }

    // MARK: Those that deliver nothing

    private static var passedOver = PassedOverMicrophones()

    // MARK: Those of displays

    private static let displaysKey = "displaysSeen"
    private static var displaysSeen = DisplaysSeen(names: UserDefaults.standard.stringArray(forKey: displaysKey) ?? [])

    /// Every microphone connected now. Whatever asks, what was seen of displays and of those unplugged is kept up to date.
    @discardableResult
    static func connected() -> [MicrophoneChoice.Device] {
        let before = displaysSeen.names, around = displaysSeen.look(around())
        let all = displaysSeen.settled(inputs().map { device($0, around) }, around)
        if displaysSeen.names != before { UserDefaults.standard.set(displaysSeen.names, forKey: displaysKey) }
        passedOver.connected(Dictionary(all.map { ($0.identifier, $0.id) }, uniquingKeysWith: { $1 }))
        return all
    }

    enum Finding: Equatable {
        case heard(SilentMicrophone.Finding)
        /// It delivered nothing at all, not even silence.
        case noSound
        /// It couldn't be turned on.
        case didNotStart
        /// Nobody was heard in a whole request, and nothing louder than a hiss.
        case nobodyHeard
    }

    /// What was found out about this one while listening with it.
    static func note(_ finding: Finding, about choice: MicrophoneChoice, byWakeWord: Bool = false) {
        guard let number = number(choice), case let device = connected().first(where: { $0.id == number }) ?? device(number, around()), !device.identifier.isEmpty else { return }
        let now = SpeechController.clock()
        switch finding {
        case .heard(.works): passedOver.works(device.identifier)
        case .heard(.silent), .noSound: passedOver.wasSilent(device.identifier, device.kind, byWakeWord: byWakeWord, at: now)
        case .heard(.hisses):
            // The one macOS uses was picked by the user, or by macOS.
            if byWakeWord, choice != .usual { passedOver.hissed(device.identifier, device.kind, byWakeWord: true, at: now) }
        case .nobodyHeard: passedOver.hissed(device.identifier, device.kind, byWakeWord: false, at: now)
        case .didNotStart: passedOver.failed(device.identifier, at: now)
        }
    }

    // MARK: Asking macOS

    private static let system = AudioObjectID(kAudioObjectSystemObject)

    private static func defaultInput() -> AudioDeviceID? {
        guard let id = value(of: system, kAudioHardwarePropertyDefaultInputDevice), id != AudioDeviceID(kAudioObjectUnknown) else { return nil }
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
        return ids.prefix(Int(size) / MemoryLayout<AudioDeviceID>.size).filter { id in
            // macOS makes up one of its own while an app listens with the microphone macOS uses.
            hasInput(id) && value(of: id, kAudioDevicePropertyIsHidden) != 1
                && text(id, kAudioDevicePropertyDeviceUID).map { uid in !madeUpByMacOS.contains { uid.hasPrefix($0) } } ?? true
        }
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

    private static let madeUpByMacOS = ["CADefaultDeviceAggregate", "VPAUAggregateAudioDevice"]

    private static func device(_ id: AudioDeviceID, _ around: MicrophoneChoice.Around) -> MicrophoneChoice.Device {
        let connection: MicrophoneChoice.Connection
        switch value(of: id, kAudioDevicePropertyTransportType) ?? 0 {
        case kAudioDeviceTransportTypeBuiltIn:
            connection = .builtIn
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            connection = .bluetooth
        case kAudioDeviceTransportTypeUSB, kAudioDeviceTransportTypeFireWire, kAudioDeviceTransportTypeThunderbolt, kAudioDeviceTransportTypePCI:
            connection = .cable
        case kAudioDeviceTransportTypeDisplayPort, kAudioDeviceTransportTypeHDMI:
            connection = .display
        default:
            connection = .other
        }
        let identifier = text(id, kAudioDevicePropertyDeviceUID) ?? "", name = text(id, kAudioObjectPropertyName) ?? ""
        return MicrophoneChoice.Device(id: id, identifier: identifier, name: name,
                                       kind: MicrophoneChoice.kind(connection, identifier: identifier, name: name, around: around))
    }

    /// A property of a device, or of the system, that is a number: such as a device's number, or how it is connected.
    private static func value(of object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    /// The same for one that is a text, such as a name.
    private static func text(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    private static func around() -> MicrophoneChoice.Around {
        var count: UInt32 = 0
        var ids = [CGDirectDisplayID](repeating: 0, count: 32)
        // Also those that only show the same as another: NSScreen leaves them out.
        let connected = CGGetOnlineDisplayList(UInt32(ids.count), &ids, &count) == .success ? ids.prefix(Int(count)).filter { CGDisplayIsBuiltin($0) == 0 } : []
        let named = NSScreen.screens.filter { screen in
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { connected.contains($0.uint32Value) } ?? false
        }
        return MicrophoneChoice.Around(displays: named.map(\.localizedName), hasUnnamedDisplay: connected.count > named.count, cameras: cameras())
    }

    /// What the devices that send a picture by USB are called. This only reads what macOS lists: no camera is asked for anything.
    private static func cameras() -> [String] {
        guard let wanted = IOServiceMatching("IOUSBHostInterface") as NSMutableDictionary? else { return [] }
        wanted["IOPropertyMatch"] = ["bInterfaceClass": 14]    // video
        var found: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, wanted, &found) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(found) }
        var names: Set<String> = []
        while case let interface = IOIteratorNext(found), interface != 0 {
            defer { IOObjectRelease(interface) }
            if let name = IORegistryEntrySearchCFProperty(interface, kIOServicePlane, "USB Product Name" as CFString, kCFAllocatorDefault,
                                                          IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)) as? String { names.insert(name) }
        }
        return Array(names)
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
