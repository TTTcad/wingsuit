import AppKit

/// Takes files and pictures dropped on the chat or pasted into its text field.
@MainActor
protocol AttachmentReceiving: AnyObject {
    /// Whether what is on the pasteboard would be attached if it were dropped now. Nil: there is
    /// nothing that could be attached. False: there is, but it can't be attached now.
    func acceptsDrop(from pasteboard: NSPasteboard) -> Bool?
    /// Attaches what was dropped. Returns false if nothing was.
    func attachDropped(from pasteboard: NSPasteboard) -> Bool
    /// Attaches pictures and files that are pasted. Returns false if there are none, and what is
    /// on the pasteboard pastes as text.
    func attachPasted(from pasteboard: NSPasteboard) -> Bool
    /// Where a paste reads from: the user's clipboard, or a stand-in in the self-test. Nil: nowhere.
    var pasteboardForPasting: NSPasteboard? { get }
    func dropHighlight(_ on: Bool, refused: Bool)
}

/// The kinds of things the chat takes when they are dragged onto it.
enum AttachmentDragTypes {
    static let all: [NSPasteboard.PasteboardType] = [.fileURL]
        + AttachableContent.pictureTypes
        + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
}

/// Hands the drag-and-drop calls of a view over to the attachment receiver.
@MainActor
struct AttachmentDropHandling {
    weak var receiver: AttachmentReceiving?

    func entered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let receiver, let accepted = receiver.acceptsDrop(from: sender.draggingPasteboard) else { return [] }
        receiver.dropHighlight(true, refused: !accepted)
        return accepted ? .copy : []
    }

    func exited() {
        receiver?.dropHighlight(false, refused: false)
    }

    func perform(_ sender: NSDraggingInfo) -> Bool {
        guard let receiver else { return false }
        receiver.dropHighlight(false, refused: false)
        return receiver.attachDropped(from: sender.draggingPasteboard)
    }

    /// Whether a drag over the text field is one for attaching, rather than text to put in it:
    /// files, or pictures that come without text other than a link, as from a web browser.
    func isForAttaching(_ sender: NSDraggingInfo) -> Bool {
        guard receiver != nil else { return false }
        let pasteboard = sender.draggingPasteboard
        if pasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) { return true }
        if let text = pasteboard.string(forType: .string), !AttachmentFiles.isJustALink(text) { return false }
        return AttachableContent.hasAny(on: pasteboard)
    }
}

/// The view under the chat's contents. It takes what is dropped anywhere on the chat, except
/// on the text field while it is being typed in; the text field's editor handles that.
final class AttachmentDropView: NSView {
    var dropHandling = AttachmentDropHandling()

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes(AttachmentDragTypes.all)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes(AttachmentDragTypes.all)
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        dropHandling.entered(sender)
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        dropHandling.entered(sender)
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        dropHandling.exited()
    }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        true
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        dropHandling.perform(sender)
    }

    override func draggingEnded(_ sender: any NSDraggingInfo) {
        dropHandling.exited()
    }
}

/// The editor of the chat's text field. Pictures and files dropped on it or pasted into it
/// become attachments; text is typed, dropped and pasted as usual.
final class ComposerFieldEditor: NSTextView {
    var dropHandling = AttachmentDropHandling()
    /// The drag going on is one for attaching.
    private var dragIsForAttaching = false

    /// A click in the text field counts while the chat has the keyboard already, too: see `ComposerTextField`.
    override func mouseDown(with event: NSEvent) {
        if !InputController.isClaudes(event) { (window as? FloatingPanel)?.onKeyboardWanted() }
        super.mouseDown(with: event)
    }

    override func paste(_ sender: Any?) {
        guard let receiver = dropHandling.receiver else { return super.paste(sender) }
        guard let pasteboard = receiver.pasteboardForPasting else { return }
        if receiver.attachPasted(from: pasteboard) { return }
        if pasteboard == NSPasteboard.general {
            super.paste(sender)
        } else {
            readSelection(from: pasteboard)
        }
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        dragIsForAttaching = dropHandling.isForAttaching(sender)
        return dragIsForAttaching ? dropHandling.entered(sender) : super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        dragIsForAttaching ? dropHandling.entered(sender) : super.draggingUpdated(sender)
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        if dragIsForAttaching { dropHandling.exited() } else { super.draggingExited(sender) }
    }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        dragIsForAttaching ? true : super.prepareForDragOperation(sender)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        dragIsForAttaching ? dropHandling.perform(sender) : super.performDragOperation(sender)
    }

    override func concludeDragOperation(_ sender: (any NSDraggingInfo)?) {
        if !dragIsForAttaching { super.concludeDragOperation(sender) }
    }

    override func draggingEnded(_ sender: any NSDraggingInfo) {
        if dragIsForAttaching {
            dropHandling.exited()
            dragIsForAttaching = false
        } else {
            super.draggingEnded(sender)
        }
    }
}
