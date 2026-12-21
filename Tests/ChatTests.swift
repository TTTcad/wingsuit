import CoreGraphics
import Foundation

// Unit tests for the chat lane: “Just answer”, step marks and the step count, the chat's size,
// and the glow styles. Called from main.swift.

func runChatTests() {
    section("Just answer")
    do {
        expectEqual(AssistMode.allCases, [.act, .guide, .answer])
        expectEqual(AssistMode(rawValue: "answer"), .answer, "the choice is saved and read back")
        expectEqual(AssistMode.answer.tag, "answer")
        expectEqual(Set(AssistMode.allCases.map(\.tag)).count, 3)
        expectEqual(AssistMode.allCases.map(\.title), ["Do it for me", "Show me how", "Just answer"])
        expectEqual(Prompts.userMessage(" what is this? ", mode: .answer), "[mode: answer] [ask: important]\nwhat is this?",
                    "no steps tag outside Show me how")
        expectEqual(Prompts.userMessage("hi", mode: .answer, time: "Monday 2026-12-21 09:00"),
                    "[mode: answer] [ask: important] [time: Monday 2026-12-21 09:00]\nhi")
        expect(Prompts.system.contains("[mode: answer]"), "the prompt explains [mode: answer]")
        expect(Prompts.system.contains("answer it from a screenshot in any mode"))
        for mode in AssistMode.allCases {
            expect(Prompts.system.contains("[mode: \(mode.tag)]"), "the prompt explains [mode: \(mode.tag)]")
        }

        expect(AssistMode.act.mayOperate && !AssistMode.guide.mayOperate && !AssistMode.answer.mayOperate)
        expect(AssistMode.act.mayCircle && AssistMode.guide.mayCircle && !AssistMode.answer.mayCircle)
        expectEqual(AssistMode.allCases.filter(\.onlyAnswers), [.answer],
                    "only in Just answer is the answer all there is to see, so it is shown also with the chat closed")
        for tool in ToolName.allCases {
            expect(AssistMode.act.refusal(for: tool) == nil, "Do it for me may use \(tool.rawValue)")
            expectEqual(AssistMode.guide.refusal(for: tool) != nil, tool.operatesComputer,
                        "Show me how refuses exactly what operates the computer: \(tool.rawValue)")
            let refusedInAnswer = tool.operatesComputer || tool == .highlight || tool == .requestApproval
            expectEqual(AssistMode.answer.refusal(for: tool) != nil, refusedInAnswer, "Just answer and \(tool.rawValue)")
            if let refusal = AssistMode.answer.refusal(for: tool) {
                expect(refusal.contains("\"Just answer\""), refusal)
            }
            if let refusal = AssistMode.guide.refusal(for: tool) {
                expect(refusal.contains("\"Show me how\"") && refusal.contains("must not operate the computer"), refusal)
            }
        }
        for tool in [ToolName.screenshot, .wait, .clearHighlights] {
            expect(AssistMode.answer.refusal(for: tool) == nil, "Just answer may look, wait and clear circles: \(tool.rawValue)")
        }
        expect(AssistMode.answer.refusal(for: .highlight)?.contains("circle") == true)
        expect(AssistMode.answer.refusal(for: .click)?.contains("screenshot") == true, "Claude is told what it may do instead")
    }

    section("Step marks")
    do {
        func mark(_ text: String) -> StepMark? { StepMark.removed(from: text).mark }
        func shown(_ text: String) -> String { StepMark.removed(from: text).text }

        expectEqual(mark("Click the Apple menu. [step 1/4]"), StepMark(number: 1, total: 4))
        expectEqual(shown("Click the Apple menu. [step 1/4]"), "Click the Apple menu.")
        expectEqual(mark("Press Return. [step 3]"), StepMark(number: 3, total: nil), "the total may be left out")
        expectEqual(mark("Press Command-Space. [step]"), StepMark(number: nil, total: nil), "the plain mark still counts")
        expectEqual(shown("Press Command-Space. [step]"), "Press Command-Space.")
        expectEqual(mark("Now Save. [Step 2 of 5]"), StepMark(number: 2, total: 5), "“of” and capitals are understood")
        expectEqual(mark("[STEP 2/5]"), StepMark(number: 2, total: 5))
        expectEqual(mark("Go on. [ step 4 / 6 ]"), StepMark(number: 4, total: 6), "spaces inside are fine")
        expectEqual(mark("Go on. [step2/6]"), StepMark(number: 2, total: 6))
        expectEqual(shown("[step 2/5]"), "")
        expectEqual(shown("Type it.\n[step 2/4]"), "Type it.")
        expectEqual(shown("Tap 👍 then Send. [step 1/2]"), "Tap 👍 then Send.", "characters of any width come before it")

        // Numbers that make no sense are no numbers.
        expectEqual(mark("x [step 0/5]"), StepMark(number: nil, total: 5))
        expectEqual(mark("x [step 2/0]"), StepMark(number: 2, total: nil))
        expectEqual(mark("x [step 100/120]"), StepMark(number: nil, total: nil))
        expectEqual(mark("x [step 99/99]"), StepMark(number: 99, total: 99))

        // What only looks like a mark is left alone.
        for text in ["See [steps: watched] here", "x [step 1234567890]", "x [step 2/]", "x [step-by-step]", "x [stepping]", "x step 2/5"] {
            expect(mark(text) == nil && shown(text) == text, "not a mark: \(text)")
        }
        expectEqual(shown("  spaced  "), "  spaced  ", "text without a mark is left exactly as it is")

        // Several marks: all go, and the last one with a number counts.
        expectEqual(shown("Do this [step 1/3] then that [step 2/3]"), "Do this then that")
        expectEqual(mark("Do this [step 1/3] then that [step 2/3]"), StepMark(number: 2, total: 3))
        expectEqual(mark("First [step 1/3] and [step]"), StepMark(number: 1, total: 3))
        expectEqual(mark("[step] and [step 2]"), StepMark(number: 2, total: nil))
        expectEqual(StepMark.latest(nil, StepMark()), StepMark())
        expectEqual(StepMark.latest(StepMark(number: 1, total: 3), StepMark(number: 2, total: 4)), StepMark(number: 2, total: 4))
        expectEqual(StepMark.latest(StepMark(number: 1, total: 3), StepMark()), StepMark(number: 1, total: 3),
                    "a later plain mark does not undo a number")
        expectEqual(StepMark.latest(StepMark(), StepMark(number: 2, total: nil)), StepMark(number: 2, total: nil))

        // The function the rest of the app has always used.
        expect(Prompts.withoutStepMarker("Save it. [step 2/5]").isStep)
        expectEqual(Prompts.withoutStepMarker("Save it. [step 2/5]").text, "Save it.")
        expect(!Prompts.withoutStepMarker("All done.").isStep)

        // What Claude is taught.
        expectEqual(Prompts.stepMarker, "[step N/M]")
        expect(Prompts.system.contains("[step 2/5]") && Prompts.system.contains("“Step 2 of 5”"), "the prompt shows an example")
        expect(Prompts.system.contains("Back"), "Claude knows about Back")
        expect(Prompts.system.contains("without a step mark"), "a finished task carries no mark")
    }

    section("Step count and Back")
    do {
        let start = StepProgress.after(nil, mark: StepMark(number: 1, total: 4), move: .start)
        expectEqual(start, StepProgress(number: 1, total: 4))
        expectEqual(start.title, "Step 1 of 4")
        expect(!start.hasStepBefore, "no Back on the first step")
        let second = StepProgress.after(start, mark: StepMark(number: 2, total: nil), move: .forward)
        expectEqual(second, StepProgress(number: 2, total: 4), "an estimate stays until Claude changes it")
        expect(second.hasStepBefore)
        expectEqual(StepProgress.after(second, mark: nil, move: .forward), StepProgress(number: 3, total: 4),
                    "a step Claude left unnumbered comes next")
        expectEqual(StepProgress.after(second, mark: StepMark(number: 3, total: 6), move: .forward), StepProgress(number: 3, total: 6),
                    "Claude may change its estimate")
        expectEqual(StepProgress.after(StepProgress(number: 4, total: 4), mark: nil, move: .forward), StepProgress(number: 5, total: nil),
                    "an estimate the steps have gone past is dropped")
        expectEqual(StepProgress.after(StepProgress(number: 3, total: 6), mark: StepMark(number: 2, total: 6), move: .back),
                    StepProgress(number: 2, total: 6))
        expectEqual(StepProgress.after(StepProgress(number: 3, total: 6), mark: nil, move: .back), StepProgress(number: 2, total: 6),
                    "Back goes one step back if Claude gives no number")
        expectEqual(StepProgress.after(StepProgress(number: 1, total: nil), mark: StepMark(), move: .back),
                    StepProgress(number: 1, total: nil), "never before the first")
        expectEqual(StepProgress.after(StepProgress(number: 5, total: 6), mark: nil, move: .start), StepProgress(number: 1, total: nil),
                    "a new request counts afresh")
        expectEqual(StepProgress.after(StepProgress(number: 5, total: 6), mark: StepMark(number: 3, total: nil), move: .start),
                    StepProgress(number: 3, total: nil))
        expectEqual(StepProgress.after(nil, mark: StepMark(number: 3, total: 2), move: .start), StepProgress(number: 3, total: nil),
                    "a total below the step's number is no total")
        expectEqual(StepProgress.after(StepProgress(number: 99, total: nil), mark: nil, move: .forward).number, 99)
        expectEqual(StepProgress(number: 2, total: nil).title, "Step 2")
        expectEqual(StepMove(nil), .start)
        expectEqual(StepMove(.pressedBack), .back)
        for how in [StepDone.clicked, .pressedNextStep, .seen] {
            expectEqual(StepMove(how), .forward)
            let followUp = Prompts.guideFollowUp(how)
            expect(followUp.contains("show it again, with the same number") && followUp.contains(Prompts.stepMarker), followUp)
            expect(!followUp.contains(Prompts.backTag))
        }

        let back = Prompts.guideFollowUp(.pressedBack)
        expect(back.hasPrefix("[mode: show] [steps: watched] [go: back]\n"), back)
        expect(back.contains("The user pressed Back") && back.contains("step before the one you showed last"), back)
        expect(back.contains(Prompts.stepMarker) && back.contains("numbered as it was then"), back)
        expect(back.contains("get back to it"), "Claude says how to get back to a step the screen has moved on from")
        expect(!back.contains("Next Step"), back)
        expect(Prompts.guideFollowUp(.pressedBack, watchesSteps: false).hasPrefix("[mode: show] [steps: next-step] [go: back]\n"))
    }

    section("Chat size")
    do {
        expectEqual(ChatSize.allCases, [.small, .standard, .large])
        expectEqual(ChatSize.standard.scale, 1)
        expectEqual(ChatSize.standard.width(standard: 580), 580, "Standard is the chat as it always was")
        expect(ChatSize.small.scale < 1 && ChatSize.large.scale > 1)
        expectEqual(ChatSize.small.width(standard: 580), 522)
        expectEqual(ChatSize.large.width(standard: 580), 667)
        for size in ChatSize.allCases {
            expectEqual(ChatSize(rawValue: size.rawValue), size)
            expect(!size.title.isEmpty)
            expectEqual(size.width(standard: 580), size.width(standard: 580).rounded(), "whole points")
        }
        for standard in [7.5, 10, 11.5, 12, 12.5, 13.5, 15, 18] as [CGFloat] {
            expectEqual(ChatSize.standard.fontSize(standard), standard, "Standard keeps every font size: \(standard)")
            expect(ChatSize.small.fontSize(standard) < standard && ChatSize.large.fontSize(standard) > standard,
                   "the other sizes change every font: \(standard)")
            for size in ChatSize.allCases {
                let font = size.fontSize(standard)
                expectEqual(font, (font * 2).rounded() / 2, "half points")
                expect(abs(font - standard * size.scale) <= 0.25, "close to the exact size")
            }
        }
        expectEqual(ChatSize.small.fontSize(15), 13.5)
        expectEqual(ChatSize.large.fontSize(15), 17.5)
        expectEqual(ChatSize.large.fontSize(13.5), 15.5)
        let home = BarHome(x: 430, y: 28, edge: .bottom)
        let wider = home.keepingCentre(from: 580, to: 667)
        expectEqual(wider, BarHome(x: 386.5, y: 28, edge: .bottom))
        expectEqual(wider.frame(size: CGSize(width: 667, height: 100)).midX, home.frame(size: CGSize(width: 580, height: 100)).midX,
                    "the bar keeps its middle")
        expectEqual(wider.keepingCentre(from: 667, to: 580), home, "and is back where it was at the old size")
        expectEqual(BarHome(x: 100, y: 800, edge: .top).keepingCentre(from: 580, to: 522), BarHome(x: 129, y: 800, edge: .top))
        expectEqual(home.keepingCentre(from: 580, to: 580), home)
    }

    section("Glow styles")
    do {
        expectEqual(GlowStyle.allCases, [.soft, .pulse, .rainbow, .line])
        expectEqual(GlowStyle.standard, .soft)
        expectEqual(Set(GlowStyle.allCases.map(\.title)).count, 4)
        for style in GlowStyle.allCases {
            expectEqual(GlowStyle(rawValue: style.rawValue), style)
            expect(!style.detail.isEmpty)
            let still = style.look(reducesMotion: true)
            expect(!still.moves && still.glowBreath == nil && still.lineBreath == nil && still.turnSeconds == nil,
                   "with Reduce Motion, \(style.title) stands still")
            let look = style.look(reducesMotion: false)
            expect(look.lineWidth > 0 && look.lineOpacity > 0, "\(style.title) has a line along the edge")
            expectEqual(still.depth, look.depth, "and otherwise looks the same")
            for breath in [look.glowBreath, look.lineBreath].compactMap({ $0 }) {
                expect(breath.low >= 0 && breath.low < breath.high && breath.high <= 1 && breath.seconds >= 2, "a slow, gentle breath")
            }
        }
        let soft = GlowStyle.soft.look(reducesMotion: false)
        expectEqual(soft, GlowLook(depth: 34, glowOpacity: 0.8, glowBreath: .init(low: 0.55, high: 1, seconds: 2.8),
                                   lineWidth: 2.5, lineOpacity: 0.9), "Soft is the glow from the start")
        let pulse = GlowStyle.pulse.look(reducesMotion: false)
        expect(pulse.depth > soft.depth && (pulse.glowBreath?.seconds ?? 0) > (soft.glowBreath?.seconds ?? 0)
               && (pulse.glowBreath?.low ?? 1) < (soft.glowBreath?.low ?? 0), "Pulse breathes deeper and slower")
        let rainbow = GlowStyle.rainbow.look(reducesMotion: false)
        expect(rainbow.isRainbow && rainbow.moves && (rainbow.turnSeconds ?? 0) >= 8, "the rainbow moves, slowly")
        expect(!GlowStyle.rainbow.look(reducesMotion: true).moves && GlowStyle.rainbow.look(reducesMotion: true).isRainbow)
        let line = GlowStyle.line.look(reducesMotion: false)
        expect(!line.moves && line.depth == 0 && line.lineWidth <= soft.lineWidth, "Line is thin and still, with no glow")
        expect(GlowStyle.allCases.filter { !$0.look(reducesMotion: false).isRainbow }.count == 3, "the others take the accent color")
        let colors = GlowLook.rainbow
        expect(colors.count >= 6, "\(colors.count) colors")
        if let first = colors.first, let last = colors.last {
            expect(first == last, "no seam where the colors meet")
        }
        expect(colors.allSatisfy { [$0.red, $0.green, $0.blue].allSatisfy { (0...1).contains($0) } })

        // The whole screen is put together again for every frame, so a slow glow asks for few.
        expect(GlowLook.breathFramesPerSecond <= 15, "a breath is drawn no more often than the glow from the start")
        expect(GlowLook.turnFramesPerSecond <= 20 && GlowLook.turnFramesPerSecond >= GlowLook.breathFramesPerSecond,
               "the rainbow's turn a little more smoothly, and no more")
        for rate in [GlowLook.breathFramesPerSecond, GlowLook.turnFramesPerSecond] {
            expect(rate >= 10, "still smooth: \(rate) a second")
            expect(60.0.truncatingRemainder(dividingBy: rate) == 0 && 120.0.truncatingRemainder(dividingBy: rate) == 0,
                   "\(rate) a second falls on whole frames of a 60 Hz and a 120 Hz screen")
        }
    }
}
