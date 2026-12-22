#if DEBUG
import AppKit
import SwiftUI

// The demo at the top of the README: someone asks for something out loud, and Claude does it. It isn't a recording, but
// drawn picture by picture from the real chat, the real cursor and the real glow, on a made-up screen.
//
// The README shows it as a plain image, not in a <picture>: GitHub then gives it a pause button, and doesn't play it by
// itself for people who have Reduce Motion on.

/// What happens in the demo, and when, in seconds.
@MainActor
enum DemoStory {
    static let request = "Move the dentist to Thursday and remind me an hour before"
    static let answer = "Done. The dentist is on Thursday at 9:30 now, with a reminder an hour before."
    private static let words = request.split(separator: " ").map(String.init)
    /// What Claude calls the two things it does: in the chat, and on the label beside its cursor.
    private static let dragging: JSONValue = ["label": "Moving the dentist"], clicking: JSONValue = ["label": "Adding a reminder"]
    /// How many times larger than on a screen the cursor is, and that label.
    static let cursorSize = 1.6, labelSize = 1.2

    // Listening, word by word, then a moment of quiet.
    private static let firstWord = 0.35, eachWord = 0.2
    private static let sent = 2.9
    // Claude looks, drags, clicks and answers. The cursor glides as it really does, but takes more time: it is gone in a
    // blink on a real screen, and here people want to follow it.
    private static let looks = 3.2
    private static let drags = 3.75
    private static let glide = 0.36, hold = 0.12, travel = 0.95
    private static let dropped = drags + glide + hold + travel + 0.08
    private static let clicks = dropped + 0.5
    private static let clicked = clicks + glide
    private static let answers = clicked + 0.85
    /// The cursor fades away a little later than the glow, so that what was under it is drawn last, with colours of its own.
    private static let leaving = 0.32
    /// After the answer to something that was said, Wingsuit listens on, in case there is more: here there isn't, and it
    /// stops by itself.
    static let listensOn = ListeningTimings.pressOnce.forFollowUp.firstWords
    /// It starts over once the answer can have been read, and the chat has come to rest.
    static let end = answers + listensOn + 0.9

    enum Chat: Equatable {
        /// So many words have been heard.
        case listening(Int)
        case working([TranscriptItem.Kind], String)
        /// Claude has answered, and Wingsuit listens on.
        case listeningOn
        case done

        /// The microphone is on, as the dot at the top of the screen and the icon in the menu bar say.
        var isListening: Bool {
            switch self {
            case .listening, .listeningOn: return true
            case .working, .done: return false
            }
        }
    }

    /// Everything there is to see at one moment. Nothing is drawn anew while it stays the same.
    struct Moment: Equatable {
        var chat = Chat.listening(0)
        /// How loud the voice is, in tenths.
        var voice = 0
        /// The clock of the dots that move while Claude is busy.
        var dots = 0.0
        var glow = 0.0
        var week = WeekWindow.Progress()
        /// Claude's cursor: where its tip is, how large it is while it presses, and how much of it shows.
        var cursor: CGPoint?
        var press = 1.0
        var shows = 1.0
        /// What the label beside it says, and where its top left corner is.
        var label: CursorWords?
        var labelCorner = CGPoint.zero
        /// How long ago it clicked.
        var ring: Double?
    }

    /// The week's top left corner on the screen.
    static let weekCorner = CGPoint(x: 40, y: 42)

    private static func onScreen(_ spot: CGPoint) -> CGPoint { CGPoint(x: weekCorner.x + spot.x, y: weekCorner.y + spot.y) }

    /// Everything Claude does, as the chat lists it once it is done.
    static let steps = [Pictures.step(.screenshot), Pictures.step(.drag, dragging), Pictures.step(.click, clicking)]

    static func chat(at time: Double) -> Chat {
        let look = steps[0], drag = steps[1], click = steps[2]
        switch time {
        case ..<sent: return .listening(min(max(Int(((time - firstWord) / eachWord).rounded(.down)) + 1, 0), words.count))
        case ..<looks: return .working([], "Thinking…")
        case ..<drags: return .working([Pictures.step(.screenshot, [:], .running)], Pictures.status(.screenshot))
        case ..<(dropped + 0.1): return .working([look, Pictures.step(.drag, dragging, .running)], Pictures.status(.drag, dragging))
        case ..<clicks: return .working([look, drag], "Thinking…")
        case ..<(clicked + 0.3): return .working([look, drag, Pictures.step(.click, clicking, .running)], Pictures.status(.click, clicking))
        case ..<answers: return .working([look, drag, click], "Thinking…")
        case ..<(answers + listensOn): return .listeningOn
        default: return .done
        }
    }

    /// 25 pictures a second, as far as anything changes.
    static let each = 0.04

    /// Everything the chat shows in the course of it, in order.
    static var chats: [Chat] {
        stride(from: 0, to: end, by: each).reduce(into: []) { chats, time in
            let next = chat(at: time)
            if chats.last != next { chats.append(next) }
        }
    }

    static func moment(at time: Double, on screen: CGSize) -> Moment {
        var moment = Moment()
        let beat = (time / 0.08).rounded(.down)
        moment.chat = chat(at: time)
        if time > firstWord, time < firstWord + eachWord * Double(words.count) {
            moment.voice = Int((3.5 + 3 * sin(beat * 1.9) * cos(beat * 0.7)).rounded())
        }
        if case .working = moment.chat { moment.dots = beat * 0.08 }

        // The glow comes and goes in a few steps.
        let glowing = time < answers ? (time - sent) / 0.24 : 1 - (time - answers) / 0.24
        moment.glow = min(max((glowing * 3).rounded(.up) / 3, 0), 1)

        // The week.
        let taken = drags + glide + hold
        let way = min(max((time - taken) / travel, 0), 1)
        moment.week.moved = way * way * (3 - 2 * way)
        moment.week.isHeld = time >= drags + glide + 0.04 && time < dropped
        moment.week.showsCard = time >= dropped + 0.12
        moment.week.reminds = time >= clicked + 0.08

        // The cursor.
        let old = WeekWindow.dentist(moved: 0), grip = CGPoint(x: 60, y: 19)
        let start = onScreen(CGPoint(x: old.minX + grip.x, y: old.minY + grip.y))
        let button = onScreen(WeekWindow.reminderSwitch)
        if time >= drags, time < answers + leaving {
            let label = CursorWords(text: time < clicks ? Pictures.words(.drag, dragging) : Pictures.words(.click, clicking), size: labelSize)
            // The label goes where the cursor goes, in the same time.
            func go(from: CGPoint, to: CGPoint, _ share: Double) {
                moment.cursor = between(from, to, share)
                moment.labelCorner = between(label.corner(beside: from, cursor: cursorSize, on: screen), label.corner(beside: to, cursor: cursorSize, on: screen), share)
            }
            if time < taken {
                go(from: CursorGlide.entry(for: start, on: screen), to: start, (time - drags) / glide)
                moment.shows = min((time - drags) / (CursorGlide.fadeIn * 1.6), 1)
            } else {
                let place = WeekWindow.dentist(moved: moment.week.moved)
                let held = onScreen(CGPoint(x: place.minX + grip.x, y: place.minY + grip.y))
                go(from: held, to: time < clicks ? held : button, (time - clicks) / glide)
            }
            moment.label = label
            if time >= answers { moment.shows = max(1 - (time - answers) / leaving, 0) }
        }
        if moment.week.isHeld { moment.press = CursorGlide.pressedScale }
        let pressing = time - clicked
        if pressing >= 0, pressing < 0.2 { moment.press = pressing < 0.12 ? CursorGlide.pressedScale : 0.95 }
        if pressing >= 0, pressing < ClickRipple.duration { moment.ring = pressing }
        return moment
    }

    /// Where a glide is after a share of its time: quick at first, then slower, as the real one.
    private static func between(_ from: CGPoint, _ to: CGPoint, _ share: Double) -> CGPoint {
        let way = ClaudeCursorView.slowingDown.value(at: min(max(share, 0), 1))
        return CGPoint(x: from.x + (to.x - from.x) * way, y: from.y + (to.y - from.y) * way)
    }

    /// The words heard so far.
    static func heard(_ count: Int) -> String { words.prefix(count).joined(separator: " ") }
}

extension CAMediaTimingFunction {
    /// How far a movement with this timing has come after a share of its time.
    func value(at time: Double) -> Double {
        var points: [(x: Double, y: Double)] = []
        for index in 0..<4 {
            var point: [Float] = [0, 0]
            getControlPoint(at: index, values: &point)
            points.append((Double(point[0]), Double(point[1])))
        }
        func curve(_ share: Double, _ values: [Double]) -> Double {
            let rest = 1 - share
            return rest * rest * rest * values[0] + 3 * rest * rest * share * values[1] + 3 * rest * share * share * values[2] + share * share * share * values[3]
        }
        var low = 0.0, high = 1.0
        for _ in 0..<24 {
            let middle = (low + high) / 2
            if curve(middle, points.map(\.x)) < time { low = middle } else { high = middle }
        }
        return curve((low + high) / 2, points.map(\.y))
    }
}

/// Draws the moments of the demo.
@MainActor
private final class DemoStage {
    /// As high as it takes for the chat never to cover the week.
    let size: CGSize
    private let studio: Studio
    private let chat: PicturedChat
    private let wallpaper: CGImage?
    private let glow: CGImage?
    // The parts that were drawn last, and for which moment.
    private var last: DemoStory.Moment?
    private var scene: CGImage?
    private var chatPicture: CGImage?
    private var dots: [Int: CGImage?] = [:]

    init(_ studio: Studio) {
        self.studio = studio
        chat = PicturedChat(studio)
        var tallest: CGFloat = 0
        for state in DemoStory.chats {
            Self.put(DemoStory.Moment(chat: state), in: chat)
            tallest = max(tallest, CGFloat(chat.picture()?.height ?? 0) / 2)
        }
        size = CGSize(width: 660, height: (DemoStory.weekCorner.y + WeekWindow.size.height + 14 + tallest + Self.margin).rounded(.up))
        wallpaper = Wallpaper(light: .dusk, disc: nil).image(size, scale: 2)
        glow = Pictures.glow(studio, size)
    }

    /// The room under the chat.
    private static let margin: CGFloat = 20

    func close() { chat.close() }

    func draw(_ moment: DemoStory.Moment) -> Stage {
        let whole = CGRect(origin: .zero, size: size)
        let isListening = moment.chat.isListening

        // The screen without Wingsuit.
        if scene == nil || moment.week != last?.week || moment.chat != last?.chat {
            let activity: MenuController.Activity = isListening ? .listening : moment.chat == .done ? .resting : .working
            let stage = Stage(size)
            stage.draw(wallpaper, in: whole)
            stage.draw(studio.scenery(ExampleMenuBar(app: "Planner", activity: activity, isDark: true).frame(width: size.width), isDark: true), at: .zero)
            stage.window(studio.scenery(WeekWindow(colors: .light, progress: moment.week), isDark: false), at: DemoStory.weekCorner)
            scene = stage.image
        }
        // The chat.
        if chatPicture == nil || moment.chat != last?.chat || moment.voice != last?.voice {
            Self.put(moment, in: chat)
            chatPicture = chat.picture(at: moment.dots, settling: moment.chat == last?.chat ? 0.2 : 0.45)
        } else if moment.dots != last?.dots {
            chatPicture = chat.picture(at: moment.dots, settling: 0.03)
        }
        last = moment

        let stage = Stage(size)
        stage.draw(scene, in: whole)
        let chatSize = CGSize(width: CGFloat(chatPicture?.width ?? 0) / 2, height: CGFloat(chatPicture?.height ?? 0) / 2)
        stage.chat(chatPicture, at: CGPoint(x: (size.width - chatSize.width) / 2, y: size.height - Self.margin - chatSize.height))
        stage.draw(glow, in: whole, opacity: moment.glow)
        if isListening {
            let window = ListeningDotController.windowSize
            stage.draw(dot(moment.voice), at: CGPoint(x: (size.width - window.width) / 2, y: (ExampleMenuBar.height - window.height) / 2))
        }
        if let cursor = moment.cursor {
            if let ring = moment.ring { stage.draw(Pictures.ring(studio, size, at: cursor, after: ring), in: whole) }
            if let label = moment.label { stage.words(label, at: moment.labelCorner, opacity: moment.shows) }
            stage.cursor(at: cursor, press: moment.press, opacity: moment.shows, size: DemoStory.cursorSize)
        }
        return stage
    }

    private static func put(_ moment: DemoStory.Moment, in chat: PicturedChat) {
        let answered = [.user(DemoStory.request)] + DemoStory.steps + [.assistant(DemoStory.answer)]
        chat.app.setVoiceSourceForPreview(moment.chat == .listeningOn ? .followUp : .pressOnce)
        switch moment.chat {
        case .listening(let count):
            chat.app.setStateForPreview(draft: DemoStory.heard(count), voice: .listening, voiceLevel: Float(moment.voice) / 10)
        case .working(let steps, let status):
            chat.app.setStateForPreview(items: [.user(DemoStory.request)] + steps, phase: .working, statusLine: status)
        case .listeningOn:
            chat.app.setStateForPreview(items: answered, voice: .listening)
        case .done:
            chat.app.setStateForPreview(items: answered)
        }
    }

    /// The dot at the top of the screen, for each loudness.
    private func dot(_ voice: Int) -> CGImage? {
        if let known = dots[voice] { return known }
        let model = ListeningDotModel()
        model.isOn = true
        model.level = Float(voice) / 10
        let picture = studio.picture(ListeningDotView(model: model), size: ListeningDotController.windowSize, settling: 0.3)
        dots[voice] = picture
        return picture
    }
}

extension Pictures {
    static func drawDemo(_ studio: Studio) {
        let stage = DemoStage(studio)
        defer { stage.close() }
        let each = DemoStory.each
        var writer = GIFWriter(width: Int(stage.size.width * 2), height: Int(stage.size.height * 2))
        var shown: (moment: DemoStory.Moment, pixels: [UInt32], since: Double)?
        for index in 0...Int((DemoStory.end / each).rounded()) {
            let time = Double(index) * each, isOver = time >= DemoStory.end - each / 2
            let moment = DemoStory.moment(at: time, on: stage.size)
            if !isOver, moment == shown?.moment { continue }
            if let shown { writer.add(shown.pixels, seconds: time - shown.since) }
            if isOver { break }
            let picture = stage.draw(moment)
            guard !picture.lacksSomething else { return studio.failed("demo", "part of it couldn’t be drawn") }
            picture.roundCorners(14)
            shown = (moment, picture.pixels, time)
        }
        Studio.say("demo: \(writer.frameCount) frames, \(String(format: "%.1f", writer.seconds)) seconds")
        studio.keep(writer.file(), as: "demo.gif", writer.width, writer.height)
    }
}
#endif
