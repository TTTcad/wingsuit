import Foundation

// How much of the user's Claude plan is used: when Claude Code is asked, and what the chat and the menu
// bar menu say. Only the Claude Code kept ready is asked: never one started for it, never during a request,
// at most once a minute, and only one that goes on with other things while it finds out, so that a request
// made meanwhile never waits for the answer. What it says is never logged. And what the chat needs to know
// about looking things up on the web, which Core/WebLookup.swift explains.

extension AppState {
    /// The families of the models that requests go to, such as "haiku" and "sonnet" with Auto. Limits for other
    /// models don't matter here.
    var modelFamiliesInUse: Set<String> {
        let auto = autoModels
        let models = modelID == ModelCatalog.autoID ? [auto.quick, auto.full] : [modelID]
        return Set(models.compactMap { AutoModels.familyAndVersion($0)?.family })
    }

    // MARK: Asking

    /// Claude Code has started, and says what it can do.
    func claudeIntroducedItself(_ capabilities: Set<String>) {
        claudeProcess?.capabilities = capabilities
        refreshPlanUsage()
    }

    /// Asks how much of the plan is used, if that is due: once Claude Code is ready, after a request, and when
    /// what shows it opens.
    func refreshPlanUsage() {
        guard phase == .idle, session.isAlive, claudeProcess?.reportsPlanUsage == true,
              planUsage.secondsUntilDue(at: Date()) == 0 else { return }
        planUsage.startAsking()
        Task {
            let answer = await self.session.control([ClaudeStream.usageRequest()], timeout: self.planUsage.longestWait).first ?? nil
            self.planUsage.stopAsking()
            self.planUsageAnswered(answer?.usage)
        }
    }

    /// The same after a request, or once it is due again if that is later: an answer from before the request, or
    /// one still on its way, doesn't count what it used.
    private func refreshPlanUsageSoon() {
        guard planUsage.secondsUntilDue(at: Date()) > 0 else { return refreshPlanUsage() }
        let requestsEnded = planUsage.requestsEnded
        Task {
            // A request that ends meanwhile asks for itself, and one going on does once it ends.
            while self.planUsage.requestsEnded == requestsEnded, self.phase == .idle {
                let wait = self.planUsage.secondsUntilDue(at: Date())
                guard wait > 0 else { return self.refreshPlanUsage() }
                await snooze(wait + 0.1)
            }
        }
    }

    /// The answer, also one that came after the wait for it was over: it counts unless the account has changed since.
    /// Nil: none came, as when that Claude Code has ended. Then the next one may be asked at once.
    func planUsageAnswered(_ answer: PlanUsageAnswer?) {
        guard let answer else { return }
        planUsage.take(answer, now: Date())
        mentionPlanLimitIfNeeded()
    }

    // MARK: Around a request

    /// Claude Code passed on what the server says about the plan's limits while it answers a request.
    func planLimitChanged(_ news: PlanLimitNews) {
        guard phase != .idle else { return }
        planUsage.heard(news)
    }

    /// For a request that was turned away because a limit is reached: when that limit starts again, in words
    /// such as “Friday at 10 AM”. Nil if that isn't known.
    var planLimitResets: String? {
        let now = Date()
        return planUsage.usedUpUntil(for: modelFamiliesInUse, now: now).map { ResetTime.words($0, now: now) }
    }

    /// A request has ended, however it did.
    func planUsageAfterRequest(_ outcome: RequestOutcome) {
        planUsage.requestEnded(wentWell: outcome.isDone)
        mentionPlanLimitIfNeeded()
        planUsage.forgetNews()
        refreshPlanUsageSoon()
    }

    /// Once for as long as a limit runs, when the server starts to warn about it, the chat says so: under Claude's
    /// answer, never in the middle of a task that is shown step by step.
    private func mentionPlanLimitIfNeeded() {
        let now = Date()
        guard planUsage.lastRequestWentWell, phase == .idle, !items.isEmpty, !stepIsWaiting, !followUpIsPlanned,
              let meter = planUsage.toWarnAbout(for: modelFamiliesInUse, now: now) else { return }
        noteInChat(PlanUsageWording.warning(meter, now: now))
        planUsage.mentioned(meter, now: now)
    }

    // MARK: Showing it

    /// The line in the menu bar menu, such as “23% of this week used”. `usage`: what is known of the plan.
    func planUsageMenuTitle(_ usage: PlanUsage?) -> String? {
        let now = Date()
        return usage?.current(at: now).headline(for: modelFamiliesInUse).map { PlanUsageWording.menuTitle($0, now: now) }
    }

    // MARK: Looking things up

    /// What Claude said, as the chat shows it: once it has searched the web, without the Markdown that the tool asks for.
    /// `attachments`: those of the request in progress.
    func withoutMarkdownSources(_ text: String, attachments: [Attachment]) -> String {
        guard claudeProcess?.hasSearchedTheWeb == true else { return text }
        return WebLookup.plainReply(text, to: wordsOfRequest, with: attachments.compactMap(\.text))
    }

    /// What the user said for the request in progress, with anything they have added to it since. For the next step of a
    /// task, what they said last.
    private var wordsOfRequest: String {
        var words: [String] = []
        var isAtStart = false
        for item in items.reversed() {
            if item.id == requestRowID { isAtStart = true }
            guard case .user(let text) = item.kind else { continue }
            words.append(text)
            if isAtStart { break }
        }
        return words.joined(separator: "\n")
    }
}
