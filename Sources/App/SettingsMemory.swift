import SwiftUI

// Settings › Memory: what Claude remembers about the user (the section is in MemoryViews.swift).

struct MemorySettingsTab: View {
    @ObservedObject var memory: MemoryStore
    let actions: SettingsActions

    var body: some View {
        ScrollViewReader { proxy in
            Form {
                MemorySettingsSection(memory: memory, actions: actions)
            }
            .onReceive(memory.$wantsToBeShown) { wanted in
                // Opened from the line in the chat that says Claude saved something: the top of
                // Memory, with the field to add to it, even if the list was scrolled down.
                guard wanted else { return }
                DispatchQueue.main.async {
                    proxy.scrollTo(MemorySettingsSection.anchor, anchor: .top)
                    memory.wantsToBeShown = false
                }
            }
        }
    }
}
