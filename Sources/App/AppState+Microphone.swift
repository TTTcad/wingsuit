import AVFoundation
import SwiftUI

// The microphone (Settings › Voice): which one Wingsuit listens with, whichever way it is called. How one is picked is in
// Sources/Core/MicrophoneChoice.swift.
extension AppState {
    /// Called once, from start(), before anything listens.
    func connectMicrophone() {
        guard !SafeMode.isOn else { return }    // the self-test plays the microphone's part
        speech.chooseMicrophone = { [weak self] in Microphones.choose(self?.wantedMicrophone ?? .automatic) }
        wakeListener.chooseMicrophone = { [weak self] in Microphones.choose(self?.wantedMicrophone ?? .automatic, isForWakeWord: true) }
        lookAtMicrophones()
        prepareToHear()
    }

    /// Which microphone is a display's is known best while the display is on: now, and a moment after one was connected.
    func lookAtMicrophones() {
        guard !SafeMode.isOn else { return }
        Microphones.connected()
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            Microphones.connected()
        }
    }

    /// So that the first request is heard with the newer recognition, too. Not before the user has let Wingsuit listen.
    func prepareToHear() {
        guard !SafeMode.isOn, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { return }
        NewerRecognition.prepare(voiceLanguage.locale())
    }

    func setWantedMicrophone(_ wanted: MicrophoneChoice.Wanted) {
        guard wanted != wantedMicrophone else { return }
        keepWantedMicrophone(wanted)
        // “Hey Wingsuit” goes by it from now on, once nothing is being said to it. What is being said now goes on as it began.
        updateWakeListening()
    }
}

/// “Microphone”: a row of the section “Listening” in Settings. It is looked up again every two seconds while it shows, as one may be plugged in meanwhile.
struct MicrophoneRow: View {
    @ObservedObject var app: AppState
    /// What is connected; made up for the self-test and for pictures.
    var connected: @MainActor () -> [MicrophoneChoice.Device] = { SafeMode.isOn ? Self.madeUp : Microphones.all() }
    var inUse: @MainActor (MicrophoneChoice.Wanted) -> String? = { wanted in
        SafeMode.isOn ? "MacBook Air Microphone" : Microphones.title(Microphones.choose(wanted))
    }

    static let title = "Microphone"
    static let madeUp = [MicrophoneChoice.Device(id: 1, identifier: "own", name: "MacBook Air Microphone", kind: .builtIn),
                         MicrophoneChoice.Device(id: 2, identifier: "plugged", name: "USB Microphone", kind: .wired)]

    var body: some View {
        TimelineView(.periodic(from: .now, by: 2)) { _ in
            let devices = connected(), wanted = app.wantedMicrophone
            Picker(selection: Binding(get: { app.wantedMicrophone }, set: { app.setWantedMicrophone($0) })) {
                Text("Automatic").tag(MicrophoneChoice.Wanted.automatic)
                Text("Same as macOS").tag(MicrophoneChoice.Wanted.likeMac)
                Divider()
                ForEach(Self.choices(devices, wanted: wanted), id: \.saved) { one in
                    Text(Self.name(one, devices)).tag(one)
                }
            } label: {
                Text(Self.title)
                Text(Self.footnote(wanted, inUse: inUse(wanted), devices: devices))
            }
        }
    }

    /// The microphones to pick from, with the one picked before even while it isn't connected.
    static func choices(_ devices: [MicrophoneChoice.Device], wanted: MicrophoneChoice.Wanted) -> [MicrophoneChoice.Wanted] {
        var choices = devices.map { device -> MicrophoneChoice.Wanted in
            // A microphone keeps the name it was picked with, so that it stays the one picked when macOS calls it something else.
            if case .one(device.identifier, _) = wanted { return wanted }
            return .one(identifier: device.identifier, name: device.name)
        }
        if case .one = wanted, !choices.contains(wanted) { choices.append(wanted) }
        return choices
    }

    static func name(_ choice: MicrophoneChoice.Wanted, _ devices: [MicrophoneChoice.Device]) -> String {
        guard case .one(let identifier, let name) = choice else { return "" }
        return devices.first { $0.identifier == identifier }?.name ?? "\(name) (not connected)"
    }

    static func footnote(_ wanted: MicrophoneChoice.Wanted, inUse: String?, devices: [MicrophoneChoice.Device]) -> String {
        let now = inUse.map { "Now: \($0)." } ?? "None is connected."
        switch wanted {
        case .automatic:
            return "One you’ve plugged in, or else your Mac’s own. \(now)"
        case .likeMac:
            return now
        case .one(let identifier, _):
            guard let device = devices.first(where: { $0.identifier == identifier }) else { return "Until it’s connected, Wingsuit picks one. \(now)" }
            // The Mac's own is still listed then.
            return device.kind == .builtIn && inUse != device.name ? "It’s off while your Mac’s lid is closed. \(now)" : "Used whenever it’s connected."
        }
    }
}
