import Foundation

// Which microphone Wingsuit listens with, and how one that delivers nothing is told: Sources/Core/MicrophoneChoice.swift.

func runMicrophoneTests() {
    typealias Device = MicrophoneChoice.Device
    let headset = Device(id: 1, identifier: "headset", name: "Headphones", kind: .bluetooth)
    let own = Device(id: 2, identifier: "own", name: "MacBook Air Microphone", kind: .builtIn)
    let plugged = Device(id: 3, identifier: "plugged", name: "USB Microphone", kind: .wired)
    let madeUp = Device(id: 4, identifier: "made up", name: "Meeting Audio", kind: .other)
    let display = Device(id: 5, identifier: "display", name: "Studio Display Microphone", kind: .display)
    let camera = Device(id: 6, identifier: "camera", name: "HD Webcam", kind: .camera)
    let another = Device(id: 7, identifier: "another", name: "Another Microphone", kind: .wired)
    func choose(_ wanted: MicrophoneChoice.Wanted, _ usual: Device?, _ all: [Device], lidIsClosed: Bool = false, silent: Set<String> = [],
                wake: Bool = false) -> MicrophoneChoice {
        MicrophoneChoice.choose(wanted, usual: usual, all: all, lidIsClosed: lidIsClosed, silent: silent, isForWakeWord: wake)
    }

    func choose(_ usual: Device?, _ all: [Device], lidIsClosed: Bool = false, silent: Set<String> = [], wake: Bool = false) -> MicrophoneChoice {
        choose(.automatic, usual, all, lidIsClosed: lidIsClosed, silent: silent, wake: wake)
    }

    section("The microphone: picked by itself")
    expectEqual(choose(own, [own]), .usual, "a laptop alone: its own")
    expectEqual(choose(own, [own, plugged]), .instead(3), "one plugged in goes before the Mac's own, also when macOS hasn't changed to it")
    expectEqual(choose(plugged, [own, plugged]), .usual, "and when it has")
    expectEqual(choose(own, [own, display]), .usual, "a laptop at a display: its own, not the display's")
    expectEqual(choose(display, [own, display]), .instead(2), "also when macOS has changed to the display's")
    expectEqual(choose(display, [own, display, plugged]), .instead(3), "one plugged in goes before both")
    expectEqual(choose(headset, [headset, own]), .instead(2), "Bluetooth headphones on: the Mac's own")
    expectEqual(choose(headset, [headset, own, plugged]), .instead(3), "or the one plugged in")
    expectEqual(choose(headset, [headset, own, display]), .instead(2))
    expectEqual(choose(camera, [camera, own]), .instead(2), "a camera's is further away than the Mac's own")
    expectEqual(choose(madeUp, [madeUp, own]), .instead(2), "one made up by an app is never picked")

    section("The microphone: a Mac without one of its own")
    expectEqual(choose(plugged, [plugged, display]), .usual)
    expectEqual(choose(display, [plugged, display]), .instead(3))
    expectEqual(choose(display, [display]), .usual, "nothing but the display's: that one")
    expectEqual(choose(headset, [headset, display]), .instead(5), "before Bluetooth headphones")
    expectEqual(choose(headset, [headset, camera]), .instead(6))
    expectEqual(choose(camera, [camera, display]), .instead(5))
    expectEqual(choose(headset, [headset]), .usual, "nothing but the headphones: those, as the user asked to be heard")
    expectEqual(choose(madeUp, [madeUp]), .usual, "nothing but what an app made up: whatever macOS uses")
    expectEqual(choose(madeUp, [madeUp, headset]), .instead(1))
    expectEqual(choose(nil, []), .usual, "with none at all, listening says so when it starts")
    expectEqual(choose(nil, [plugged]), .instead(3), "macOS uses none, but there is one")

    section("The microphone: a laptop with its lid closed")
    expectEqual(choose(own, [own, display], lidIsClosed: true), .instead(5), "its own is cut off")
    expectEqual(choose(headset, [headset, own, plugged], lidIsClosed: true), .instead(3))
    expectEqual(choose(headset, [headset, own], lidIsClosed: true), .usual)
    expectEqual(choose(own, [own], lidIsClosed: true), .usual, "there is no other")

    section("The microphone: several of a kind")
    expectEqual(choose(plugged, [own, plugged, another]), .usual, "the one macOS uses")
    expectEqual(choose(own, [own, plugged, another]), .instead(7), "otherwise the one connected last")
    expectEqual(choose(own, [another, plugged, own]), .instead(7), "in whatever order macOS names them")

    section("The microphone: one that delivers nothing")
    expectEqual(choose(own, [own, plugged], silent: ["plugged"]), .usual, "a dock with nothing plugged into it: the Mac's own")
    expectEqual(choose(plugged, [own, plugged], silent: ["plugged"]), .instead(2))
    expectEqual(choose(own, [own, plugged, another], silent: ["another"]), .instead(3), "the other one plugged in first")
    expectEqual(choose(plugged, [plugged], silent: ["plugged"]), .usual, "with no other, it is tried again")
    expectEqual(choose(plugged, [plugged, headset], silent: ["plugged"]), .instead(1))
    expectEqual(choose(own, [own, plugged], silent: ["own", "plugged"]), .instead(3), "none works: in the usual order")
    expectEqual(choose(.one(identifier: "plugged", name: ""), own, [own, plugged], silent: ["plugged"]), .instead(3), "the one the user picked stays: its switch may be off")

    section("The microphone: what Settings has")
    expectEqual(choose(.likeMac, own, [own, plugged]), .usual, "the one macOS uses, whatever there is")
    expectEqual(choose(.likeMac, headset, [headset, own]), .usual)
    expectEqual(choose(.likeMac, madeUp, [madeUp, own]), .usual)
    expectEqual(choose(.likeMac, nil, [own]), .usual)
    let one = MicrophoneChoice.Wanted.one(identifier: "headset", name: "Headphones")
    expectEqual(choose(one, own, [own, plugged, headset]), .instead(1), "a certain one")
    expectEqual(choose(one, headset, [own, headset]), .usual)
    expectEqual(choose(one, own, [own, plugged]), .instead(3), "it isn't connected: picked by itself")
    expectEqual(choose(.one(identifier: "own", name: ""), display, [own, display], lidIsClosed: true), .usual, "the Mac's own, with the lid closed")

    section("The microphone for “Hey Wingsuit”")
    expectEqual(choose(own, [own, headset], wake: true), .usual)
    expectEqual(choose(headset, [headset, own], wake: true), .instead(2), "a Bluetooth headset's would make it sound worse all day")
    expectEqual(choose(headset, [plugged, own, headset], wake: true), .instead(3))
    expectEqual(choose(headset, [headset, own], lidIsClosed: true, wake: true), .none, "lid closed, and none plugged in: none")
    expectEqual(choose(headset, [headset, madeUp], wake: true), .none, "nor one made up by an app")
    expectEqual(choose(headset, [headset], wake: true), .none)
    expectEqual(choose(headset, [headset, display], wake: true), .instead(5))
    expectEqual(choose(one, headset, [headset, own], wake: true), .instead(2), "also when the user picked the headset's")
    expectEqual(choose(.likeMac, headset, [headset, own], wake: true), .instead(2))
    expectEqual(choose(.likeMac, plugged, [plugged, own], wake: true), .usual)
    expectEqual(choose(madeUp, [madeUp], wake: true), .usual)
    expectEqual(choose(nil, [], wake: true), .usual, "with none at all, it says so when it starts")

    section("The microphone: whatever is connected, one of those is picked")
    var tried = 0
    let everything = [headset, own, plugged, madeUp, display, camera, another]
    for mask in 0..<(1 << everything.count) {
        let all = everything.indices.filter { mask & (1 << $0) != 0 }.map { everything[$0] }
        for usual in all.map(Optional.some) + [nil] {
            for lidIsClosed in [false, true] {
                for wake in [false, true] {
                    for silent in [[], ["plugged"], ["plugged", "another", "own"]] as [Set<String>] {
                        tried += 1
                        let choice = choose(usual, all, lidIsClosed: lidIsClosed, silent: silent, wake: wake)
                        let picked: Device?
                        switch choice {
                        case .usual: picked = usual
                        case .instead(let id):
                            picked = all.first { $0.id == id }
                            if picked == nil || id == usual?.id { expect(false, "\(all.map(\.identifier)): \(choice)") }
                        case .none:
                            picked = nil
                            if !wake || all.contains(where: { ![.bluetooth, .other].contains($0.kind) && !($0.kind == .builtIn && lidIsClosed) }) {
                                expect(false, "\(all.map(\.identifier)): none")
                            }
                        }
                        // Never headphones, a camera's or a display's while there is the Mac's own, and it works.
                        if all.contains(own), !lidIsClosed, !silent.contains("own"), let picked, [.bluetooth, .display, .camera, .other].contains(picked.kind) {
                            expect(false, "\(all.map(\.identifier)) with \(usual?.identifier ?? "none"): \(picked.identifier)")
                        }
                        if wake, picked?.kind == .bluetooth { expect(false, "“Hey Wingsuit” with a Bluetooth headset's") }
                    }
                }
            }
        }
    }
    expectEqual(tried, 6912, "every combination")

    section("The microphone: what each is")
    func kind(_ connection: MicrophoneChoice.Connection, _ name: String, _ identifier: String = "", _ displays: [String] = [], unnamed: Bool = false, cameras: [String] = []) -> MicrophoneChoice.Kind {
        MicrophoneChoice.kind(connection, identifier: identifier, name: name, around: .init(displays: displays, hasUnnamedDisplay: unnamed, cameras: cameras))
    }
    expectEqual(kind(.builtIn, "MacBook Air Microphone", "BuiltInMicrophoneDevice"), .builtIn)
    expectEqual(kind(.builtIn, "External Microphone", "BuiltInHeadphoneInputDevice"), .wired, "plugged into the headphone jack")
    expectEqual(kind(.builtIn, "Microphone externe", "BuiltInHeadphoneInputDevice"), .wired, "in any language")
    expectEqual(kind(.bluetooth, "Studio Display Headphones"), .bluetooth)
    expectEqual(kind(.cable, "Blue Yeti"), .wired)
    expectEqual(kind(.cable, "Scarlett 2i2 USB"), .wired)
    expectEqual(kind(.cable, "Samson Q2U Microphone", "", ["Samsung S27"]), .wired)
    expectEqual(kind(.cable, "HyperX QuadCast S", "", ["DELL U2723QE"]), .wired)
    expectEqual(kind(.cable, "Studio Display Microphone"), .display)
    expectEqual(kind(.cable, "LG UltraFine Display Audio"), .display)
    expectEqual(kind(.cable, "DELL U2723QE Audio", "", ["DELL U2723QE"]), .display)
    expectEqual(kind(.cable, "U2723QE USB", "", ["DELL U2723QE (2)"]), .display, "by its model number")
    expectEqual(kind(.cable, "LG USB Audio", "", ["LG HDR 4K"]), .display, "its maker and its chip")
    expectEqual(kind(.cable, "LG USB Audio"), .wired, "but not where there is no display")
    expectEqual(kind(.cable, "BenQ PD3220U", "", ["BenQ PD3220U"]), .display)
    expectEqual(kind(.cable, "USB Audio", "", ["USB Audio"]), .display, "called just the same")
    for nothing in ["USB Audio", "USB Audio Device", "USB PnP Sound Device", "USB2.0 Audio", "Samsung USB Audio", ""] {
        expectEqual(kind(.cable, nothing, "", ["DELL U2723QE"]), .display, "it may be the display's: “\(nothing)”")
        expectEqual(kind(.cable, nothing), .wired, "without one, it isn't: “\(nothing)”")
    }
    for own in ["USB Microphone", "Sony USB Microphone", "Samson Q2U", "Scarlett 2i2 USB", "Wireless GO II RX", "HP USB Headset", "HyperX QuadCast S", "Yeti Stereo Microphone", "RODE NT-USB"] {
        expectEqual(kind(.cable, own, "", ["DELL U2723QE"]), .wired, "plugged in for the purpose: “\(own)”")
        expectEqual(kind(.cable, own, "", [], unnamed: true), .wired, "plugged in for the purpose: “\(own)”")
    }
    expectEqual(kind(.cable, "DELL U2723QE Audio", "", [], unnamed: true), .display, "a display that shows the same as the Mac's own")
    expectEqual(kind(.cable, "DELL U2723QE Audio"), .wired)
    expectEqual(kind(.cable, "USB Microphone", "", [""]), .wired, "a display without a name")
    expectEqual(kind(.cable, "HD Pro Webcam C920"), .camera)
    expectEqual(kind(.cable, "Logitech BRIO"), .camera)
    expectEqual(kind(.cable, "Camtasia Audio"), .wired, "no camera")
    expectEqual(kind(.cable, "Microsoft LifeCam HD-3000"), .camera)
    expectEqual(kind(.cable, "Insta360 Link", "", [], cameras: ["Insta360 Link"]), .camera)
    expectEqual(kind(.cable, "Insta360 Link"), .wired)
    expectEqual(kind(.cable, "OBSBOT Tiny 2 Audio", "", [], cameras: ["OBSBOT Tiny 2"]), .camera)
    expectEqual(kind(.cable, "Razer Kiyo", "", [], cameras: ["Razer Kiyo Pro"]), .camera)
    expectEqual(kind(.cable, "USB Digital Audio", "AppleUSBAudioEngine:MACROSILICON:USB Video:2143000:3", [], cameras: ["USB Video"]), .camera, "a box that takes in a console's picture")
    expectEqual(kind(.cable, "Blue Yeti", "AppleUSBAudioEngine:Blue:Yeti:1:3", [], cameras: ["Insta360 Link", "USB Video", "USB Camera"]), .wired)
    expectEqual(kind(.cable, "USB Audio", "", [], cameras: ["USB Video"]), .wired)
    expectEqual(kind(.cable, "Studio Display Microphone", "", ["Studio Display"], cameras: ["Studio Display Camera"]), .display)
    expectEqual(kind(.display, "DELL U2723QE"), .display)
    expectEqual(kind(.other, "iPhone Microphone"), .other)

    section("The microphone: as it is kept")
    for wanted in [.automatic, .likeMac, one, .one(identifier: "a:b,c", name: ""), .one(identifier: "x", name: "Two\nlines")] as [MicrophoneChoice.Wanted] {
        expectEqual(MicrophoneChoice.Wanted(saved: wanted.saved), wanted, wanted.saved)
    }
    for nonsense in [nil, "", "one", "one\n", "one\n\nName", "mac\nx", "else"] as [String?] {
        expectEqual(MicrophoneChoice.Wanted(saved: nonsense), .automatic, nonsense ?? "nothing kept")
    }

    section("A microphone that delivers nothing")
    func findings(_ pieces: [(Double, Double)]) -> [(SilentMicrophone.Finding, Double)] {
        var microphone = SilentMicrophone()
        return pieces.compactMap { time, level in microphone.hear(level, at: time).map { ($0, time) } }
    }
    func expectFindings(_ pieces: [(Double, Double)], _ expected: [(SilentMicrophone.Finding, Double)], _ why: String, line: UInt = #line) {
        let found = findings(pieces)
        expect(found.count == expected.count && zip(found, expected).allSatisfy { $0.0 == $1.0 && abs($0.1 - $1.1) < 0.000_1 }, "\(why): \(found)", line: line)
    }
    let steps = (0...30).map { Double($0) / 10 }, long = (0...1000).map { Double($0) / 10 }
    expectFindings(steps.map { ($0, -100) }, [(.silent, 0.6)], "silent from the start: said once, after 0.6 seconds")
    expectFindings(steps.map { ($0, -72) }, [], "a quiet room with a good microphone")
    expectFindings(steps.map { ($0, -89) }, [], "a hiss")
    expectFindings(long.map { ($0, -72) }, [(.hisses, 45)], "a hiss, or a quiet room, for long")
    expectFindings(long.map { ($0, $0 < 50 ? -72 : -40) }, [(.hisses, 45), (.works, 50)], "until somebody talks")
    expectFindings(steps.map { ($0, $0 < 0.3 ? -100 : -70) }, [], "one that needs a moment to begin")
    expectFindings(steps.map { ($0, $0 < 0.3 ? -60 : -100) }, [(.works, 0)], "one that is switched off later has been heard")
    expectFindings(steps.map { ($0, $0 < 1 ? -100 : -40) }, [(.silent, 0.6), (.works, 1)], "one that is switched on")
    func onlyHissed(_ levels: [Double]) -> Bool {
        var microphone = SilentMicrophone()
        for (index, level) in levels.enumerated() { _ = microphone.hear(level, at: Double(index) / 10) }
        return microphone.onlyHissed
    }
    expect(!onlyHissed([]), "nothing came at all: that is told in another way")
    expect(onlyHissed([-100, -80, -75, -100]), "a dock's hiss")
    expect(!onlyHissed([-80, -60, -80]), "a room")

    section("A microphone that delivers nothing: for how long another is picked")
    expectEqual((0...5).map { PassedOverMicrophones.seconds(times: $0) }, [600, 600, 2400, 9600, 14400, 14400], "longer every time, four hours at most")
    expectEqual((0...6).map { PassedOverMicrophones.secondsAfterFailure(times: $0) }, [5, 5, 20, 80, 320, 600, 600])
    func passedOver(at time: Double, wake: Bool = false, _ happened: (inout PassedOverMicrophones) -> Void) -> Bool {
        var ones = PassedOverMicrophones()
        happened(&ones)
        return !ones.now(forWakeWord: wake, at: time).isEmpty
    }
    expect(!passedOver(at: 0) { _ in })
    for wake in [false, true] {
        expect(passedOver(at: 599, wake: wake) { $0.wasSilent("dock", .wired, byWakeWord: false, at: 0) })
        expect(!passedOver(at: 600, wake: wake) { $0.wasSilent("dock", .wired, byWakeWord: false, at: 0) })
        expect(passedOver(at: 4, wake: wake) { $0.wasSilent("own", .builtIn, byWakeWord: true, at: 0) }, "the Mac's own: for a moment only")
        expect(!passedOver(at: 5, wake: wake) { $0.wasSilent("own", .builtIn, byWakeWord: true, at: 0) }, "so that a display's doesn't take its place for long")
        expect(!passedOver(at: 5, wake: wake) { $0.failed("dock", at: 0) }, "one that didn't start, as while the Mac wakes up")
        expect(!passedOver(at: 1, wake: wake) { $0.wasSilent("dock", .wired, byWakeWord: false, at: 0); $0.works("dock") }, "once it has heard something, that is over")
        expect(!passedOver(at: 1, wake: wake) { $0.wasSilent("dock", .wired, byWakeWord: false, at: 0); $0.connected(["own": 1]) }, "and once it was unplugged")
        expect(passedOver(at: 1, wake: wake) { $0.wasSilent("dock", .wired, byWakeWord: false, at: 0); $0.connected(["own": 1, "dock": 2]) })
        for kind in [.builtIn, .bluetooth] as [MicrophoneChoice.Kind] {
            expect(!passedOver(at: 1, wake: wake) { ones in for _ in 0..<9 { ones.hissed("own", kind, byWakeWord: wake, at: 0) } }, "the room is as quiet")
        }
    }
    expect(passedOver(at: 2399) { $0.wasSilent("dock", .wired, byWakeWord: false, at: -700); $0.wasSilent("dock", .wired, byWakeWord: false, at: 0) }, "again: for longer")
    expect(!passedOver(at: 601, wake: true) { $0.wasSilent("dock", .wired, byWakeWord: false, at: -700); $0.wasSilent("dock", .wired, byWakeWord: false, at: 0) }, "not for “Hey Wingsuit”")
    expect(!passedOver(at: 601) { ones in for night in 0..<50 { ones.wasSilent("usb", .wired, byWakeWord: true, at: Double(night - 49) * 601) } }, "switched off for a night: soon tried again")
    expect(!passedOver(at: 1) { $0.hissed("usb", .wired, byWakeWord: false, at: 0) }, "one request in a quiet room")
    expect(passedOver(at: 1) { $0.hissed("usb", .wired, byWakeWord: false, at: 0); $0.hissed("usb", .wired, byWakeWord: false, at: 0) }, "two in a row")
    expect(!passedOver(at: 1) { $0.hissed("usb", .wired, byWakeWord: false, at: 0); $0.works("usb"); $0.hissed("usb", .wired, byWakeWord: false, at: 0) }, "not in a row")
    expect(!passedOver(at: 1) { $0.hissed("usb", .wired, byWakeWord: true, at: 0) }, "a quiet night changes nothing for requests")
    expect(passedOver(at: 1799, wake: true) { $0.hissed("usb", .wired, byWakeWord: true, at: 0) })
    expect(!passedOver(at: 1, wake: true) { $0.works("usb"); $0.hissed("usb", .wired, byWakeWord: true, at: 0) }, "one that has heard something before")
    expect(passedOver(at: 1, wake: true) { $0.works("usb"); $0.connected([:]); $0.hissed("usb", .wired, byWakeWord: true, at: 0) }, "unless it was unplugged since")
    expect(!passedOver(at: 1800, wake: true) { $0.hissed("usb", .wired, byWakeWord: true, at: 0) })
    expect(!passedOver(at: 1) { $0.connected(["usb": 7]); $0.wasSilent("usb", .wired, byWakeWord: false, at: 0); $0.connected(["usb": 9]) }, "unplugged and back, with nobody looking meanwhile")
    expect(passedOver(at: 1) { $0.connected(["usb": 7]); $0.wasSilent("usb", .wired, byWakeWord: false, at: 0); $0.connected(["usb": 7]) })

    section("The microphone: a display's, while the display is off")
    /// What each step's devices are taken for, and what is picked when the Mac has one of its own.
    func seen(_ names: [String] = [], _ steps: [(displays: [String], id: UInt32, name: String)]) -> [MicrophoneChoice.Kind] {
        var seen = DisplaysSeen(names: names)
        return steps.map { step in
            let around = seen.look(.init(displays: step.displays))
            let device = MicrophoneChoice.Device(id: step.id, identifier: "usb", name: step.name, kind: MicrophoneChoice.kind(.cable, identifier: "usb", name: step.name, around: around))
            let own = MicrophoneChoice.Device(id: 1, identifier: "own", name: "MacBook Air Microphone", kind: .builtIn)
            let all = seen.settled([own, device], around)
            expectEqual(MicrophoneChoice.choose(usual: own, all: all, lidIsClosed: false), all[1].kind == .wired ? .instead(step.id) : .usual)
            return all[1].kind
        }
    }
    expectEqual(seen([], [(["DELL U2723QE"], 5, "DELL U2723QE Audio"), ([], 5, "DELL U2723QE Audio"), ([], 9, "DELL U2723QE Audio")]), [.display, .display, .display], "its name is known from before")
    expectEqual(seen(["DELL U2723QE"], [([], 5, "DELL U2723QE Audio")]), [.display], "also since an earlier start")
    expectEqual(seen([], [(["LG HDR 4K"], 5, "USB Audio"), ([], 5, "USB Audio"), ([], 5, "USB Audio"), (["LG HDR 4K"], 5, "USB Audio")]), [.display, .display, .display, .display])
    expectEqual(seen([], [(["LG HDR 4K"], 5, "USB Audio"), ([], 8, "USB Audio")]), [.display, .wired], "plugged in anew, with no display")
    expectEqual(seen([], [([], 5, "USB Audio"), (["LG HDR 4K"], 5, "USB Audio"), ([], 5, "USB Audio")]), [.wired, .display, .display])
    expectEqual(seen([], [(["LG HDR 4K"], 5, "Yeti Stereo Microphone"), ([], 5, "Yeti Stereo Microphone")]), [.wired, .wired], "one that is clearly no display's")
    expectEqual(kind(.cable, "Realtek USB2.0 Audio", "", ["LG HDR 4K"]), .display)
    expectEqual(kind(.cable, "Realtek USB2.0 Audio"), .wired)
    var names = DisplaysSeen(names: ["A1", "B2"])
    expectEqual(names.look(.init(displays: ["A1"])).earlierDisplays, ["B2"])
    expectEqual(names.names, ["B2", "A1"], "the last one last, each once")
    for number in 0..<20 { _ = names.look(.init(displays: ["Display \(number)"])) }
    expectEqual(names.names.count, DisplaysSeen.most)
    expectEqual(names.names.last, "Display 19")
}
