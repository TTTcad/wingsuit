import SwiftUI

// Settings › Claude: how Claude asks and helps, in the background and with helpers too, and looks things up on the web; what Wingsuit
// does without it (InstantViews.swift); the model, how much it thinks, and how much of the user's plan is used (PlanUsageViews.swift).

struct ClaudeSettingsTab: View {
    @ObservedObject var app: AppState
    let actions: SettingsActions

    var body: some View {
        Form {
            // Each explanation sits with its own control: what the level means right under the picker,
            // and what the switch does on the switch itself.
            Section {
                Picker("Ask before acting", selection: Binding(get: { app.askLevel }, set: { app.setAskLevel($0) })) {
                    ForEach(AskLevel.allCases) { level in
                        Text(level.title).tag(level)
                    }
                }
            } header: {
                Text("While Claude helps")
            } footer: {
                Text([app.askLevel.detail, app.askLevelNote].compactMap { $0 }.joined(separator: " "))
                    .settingsFootnote()
            }

            Section {
                Toggle(isOn: Binding(get: { app.worksInBackground }, set: { app.setWorksInBackground($0) })) {
                    Text("Work in the background when possible")
                    Text(Self.backgroundDetail)
                }
                Toggle(isOn: Binding(get: { app.usesHelpers }, set: { app.setUsesHelpers($0) })) {
                    Text(HelperWording.settingTitle)
                    Text(HelperWording.settingDetail(app.askLevel))
                }
                Toggle(isOn: Binding(get: { app.advancesStepsByItself }, set: { app.setAdvancesStepsByItself($0) })) {
                    Text("Show me how: move on by itself")
                    Text(Self.movesOnDetail)
                }
                WebLookupToggle(app: app)
            }

            InstantSettingsSection(app: app)

            Section {
                LabeledContent("Model") {
                    HStack(spacing: 8) {
                        Picker("Model", selection: modelSelection) {
                            ForEach(modelOptions.filter { !$0.isEarlierVersion }, content: modelRow)
                            if app.choiceInUse(among: modelOptions) == nil {
                                Text(app.modelTitle).tag(app.modelID)
                            }
                            let earlier = modelOptions.filter(\.isEarlierVersion)
                            if !earlier.isEmpty {
                                Section("Earlier versions") { ForEach(earlier, content: modelRow) }
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                        Button("Other…") { actions.chooseOtherModel() }
                    }
                }
                Picker("Thinking", selection: Binding(get: { app.effort }, set: { app.setEffort($0) })) {
                    ForEach(EffortLevel.allCases, id: \.self) { level in
                        Text("\(level.title): \(level.detail)").tag(level)
                    }
                }
                Toggle("Think less on quick requests", isOn: Binding(get: { app.thinksLessOnQuickRequests },
                                                                     set: { app.setThinksLessOnQuickRequests($0) }))
                    .help("Requests like “click the first link” or “what app is this?” get less thinking. The rest get the Thinking level above.")
            } header: {
                Text("Model and thinking")
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    Text(claudeFootnote)
                        .settingsFootnote()
                    if let skipped = app.autoSkippedTitle {
                        Button("Try \(skipped) Again") { app.retryAutoModels() }
                            .controlSize(.small)
                    }
                }
            }
            .disabled(app.isBusy)

            PlanUsageSection(app: app, store: app.planUsage)
        }
        .modifier(ShowsPlanUsage(app: app))
    }

    /// What “Work in the background when possible” does, under it.
    static let backgroundDetail = "Claude uses one app while you go on in another. What you ask about the app you’re in is done right there. Not every app lets it work in the background: "
        + "then Claude asks before it takes over your screen, or just says so if you chose Never above. Esc stays with your app then: stop Claude from the menu bar icon or in the chat. "
        + "With this off, say “in the background” when you want it."

    /// What “Show me how: move on by itself” does, under it.
    static let movesOnDetail = "Wingsuit watches what you do. Once a quick check with Claude shows you’ve done the step, "
        + "the next one follows. Next Step works too."

    private var modelOptions: [ModelOption] { ModelCatalog.choices(listed: app.listedModels, auto: app.autoModels) }

    private func modelRow(_ option: ModelOption) -> some View {
        Text(option.mayCostExtra ? "\(option.title) (may use paid credits)" : option.title)
            .tag(option.id)
    }

    private var claudeFootnote: String {
        var parts: [String] = []
        if app.modelID == ModelCatalog.autoID { parts.append(app.autoModels.summary + ".") }
        if let skipped = app.autoSkippedTitle {
            parts.append("Claude turned down \(skipped), so Auto skips \(app.autoSkippedTitles.count == 1 ? "it" : "them") for now.")
        }
        parts.append(app.thinksLessOnQuickRequests
                     ? "Quick requests, like “click the first link”, get less thinking, so they’re done sooner."
                     : "Every request gets the Thinking level above.")
        parts.append(app.isBusy ? "You can change these once Claude is done."
                                : "Changing the model or Thinking starts a new conversation.")
        return parts.joined(separator: " ")
    }

    private var modelSelection: Binding<String> {
        // A name typed in, such as “claude-opus-5-6”, shows as the choice it stands for.
        Binding(get: { app.choiceInUse(among: modelOptions)?.id ?? app.modelID }, set: { id in
            guard id != app.modelID, let option = modelOptions.first(where: { $0.id == id }) else { return }
            // A model that can cost extra is confirmed in a dialog first.
            DispatchQueue.main.async { actions.chooseModel(option) }
        })
    }
}
