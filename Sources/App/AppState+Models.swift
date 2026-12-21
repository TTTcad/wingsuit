import Foundation

// Newer Claude models: the user is told of each once, by a line in the chat, and by a quiet
// notification while the chat can't be seen. Core/ModelNews.swift decides what is new, and has the words.

extension AppState {
    static let modelNewsKey = "modelNews"
    static let newModelsNoticeID = "wingsuit-new-models"
    /// How long the chat shows the line: it may come up while the chat is open and the user looks elsewhere.
    static let newModelsHintSeconds = 20.0

    static func savedModelNews(in defaults: UserDefaults) -> ModelNews {
        defaults.data(forKey: modelNewsKey).flatMap { try? JSONDecoder().decode(ModelNews.self, from: $0) } ?? ModelNews()
    }

    private func saveModelNews() {
        if let data = try? JSONEncoder().encode(modelNews) { defaults.set(data, forKey: Self.modelNewsKey) }
    }

    /// Claude Code lists other models than before. `former`: the list until now.
    func noteNewModels(before former: [ListedModel]) {
        let kept = modelNews
        let news = modelNews.note(listedModels, before: former)
        if modelNews != kept { saveModelNews() }
        guard !news.isEmpty else { return }
        Log.write("New Claude models: \(news.joined(separator: ", "))")
        tellOfNewModelsIfWaiting()
        notifyOfNewModels()
    }

    /// What the user is still to be told about newer models, in words that suit the model chosen now.
    var newModelsNotice: DoneNotice? {
        let new = modelNews.titles(listed: listedModels)
        guard !new.isEmpty else { return nil }
        return DoneNotice(kind: .done, title: new.count == 1 ? "New Claude model" : "New Claude models", subtitle: "",
                          body: ModelNews.text(new, chosen: modelID, auto: autoModels, listed: listedModels), playsSound: false)
    }

    /// Tells of newer models under the text field, as soon as the user can see the chat and there is
    /// nothing else to say there. Asked every second, so it also waits for its turn after another remark.
    func tellOfNewModelsIfWaiting() {
        guard modelNews.hasNews, hint == nil, phase == .idle, voiceState == .off, !stepIsWaiting, !followUpIsPlanned,
              !showsChecklist, notifier.chatVisibility() == .seen, let notice = newModelsNotice else { return }
        setHint(Hint(text: notice.body, isNews: true), seconds: Self.newModelsHintSeconds)
        modelNews.told()
        saveModelNews()
        // Said here, it needn't be said again there.
        notifier.poster?.withdraw(id: Self.newModelsNoticeID)
    }

    /// While the chat can't be seen, a notification tells of newer models too, without a sound, if
    /// notifications are on and allowed. The chat says so all the same when it is next opened, such as
    /// by a click on the notification.
    private func notifyOfNewModels() {
        guard notifier.isOn, let poster = notifier.poster else { return }
        Task {
            // The chat may only just have been opened: whether it can be seen is known a moment later.
            await snooze(DoneNotifier.secondsToSettle)
            guard await poster.permission() == .allowed, notifier.isOn, notifier.poster === poster,
                  notifier.chatVisibility() != .seen, let notice = newModelsNotice else { return }
            poster.post(notice, id: Self.newModelsNoticeID)
            Log.write("Posted a notification (new models)")
        }
    }
}
