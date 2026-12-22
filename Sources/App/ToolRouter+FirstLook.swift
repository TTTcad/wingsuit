import Foundation

// What the screen shows as the user asks for something, to go along with the request (FirstLook.swift).

extension ToolRouter {
    /// How long a request waits for the picture at most, in seconds. As a rule it is there well before that.
    static let longestFirstLook = 0.7

    /// The screen as it is now, for the message to Claude: a line about it, and the picture. To Claude, it is a screenshot like any
    /// other: the coordinates of what comes first are pixels of it. Empty if there is none in time.
    func firstLook() async -> [JSONValue] {
        guard isTurnActive, !isCancelled else { return [] }
        let serial = turnSerial, began = Date(), deadline = began.addingTimeInterval(Self.longestFirstLook)
        // One that comes too late must not count: Claude would never have seen it.
        let isOver = { [weak self] in
            guard let self else { return true }
            return self.isCancelled || !self.isTurnActive || self.turnSerial != serial || Date() > deadline
        }
        guard let shot = try? await capture(stopped: isOver), !isOver(), let result = try? screenshotResult(Prompts.firstLook, shot, counts: false) else {
            Log.write("The request goes without a picture of the screen")
            return []
        }
        Log.write("The request goes with a picture of the screen, ready after \(Int(Date().timeIntervalSince(began) * 1000)) ms")
        return result.content.map { block in
            switch block {
            case .text(let text): return AttachmentMessage.textBlock(text)
            case .image(let base64, let kind): return ["type": "image", "source": ["type": "base64", "media_type": .string(kind), "data": .string(base64)]]
            }
        }
    }

    /// The picture has gone to Claude with the request. It counts among those the conversation can hold. It is no permission: after a request in the
    /// background, Claude may still think that it works in its window, and only what is plainly about the screen is meant to be done there.
    func firstLookWasSent() {
        noteImagesSent(1)
        if background.pointsAtScreen || !mode.mayOperate { background.windowWasLeft = false }
    }
}
