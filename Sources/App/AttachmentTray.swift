import AppKit

/// What goes with the next request: the chips above the text field. Files are read in the
/// background, so a chip can stand for one that is still on its way.
@MainActor
final class AttachmentTray: ObservableObject {
    struct Chip: Identifiable {
        let id: UUID
        /// Nil while the file is still being read.
        var attachment: Attachment?
        /// What the chip says while the file is being read: its name.
        let pendingTitle: String
        /// Where the file being read is, so it is not added twice.
        let pendingPath: String?
        var thumbnail: NSImage?

        var isLoading: Bool { attachment == nil }
        var label: AttachmentLabel { attachment?.label ?? AttachmentLabel(symbol: "doc", title: pendingTitle) }
    }

    @Published private(set) var chips: [Chip] = []
    /// Something that can be attached is being dragged over the chat.
    @Published private(set) var isDropTargeted = false
    /// What is dragged over the chat can't be attached right now, e.g. because there are 5 attachments already.
    @Published private(set) var dropIsRefused = false

    var attachments: [Attachment] { chips.compactMap(\.attachment) }
    var isEmpty: Bool { chips.isEmpty }
    var isLoading: Bool { chips.contains(where: \.isLoading) }
    /// How many more can be attached.
    var room: Int { max(AttachmentLimits.maximumCount - chips.count, 0) }
    var isFull: Bool { room == 0 }
    /// Text selected in an app is among the attachments: the chat offers what to do with it.
    var hasSelection: Bool { chips.contains { $0.attachment?.kind == .selection } }
    /// The newest selection among the attachments.
    var selection: Attachment? { chips.last { $0.attachment?.kind == .selection }?.attachment }
    /// Whether Rewrite can type over the newest selection: not one read in Wingsuit's own chat.
    var selectionCanBeTypedOver: Bool { selection.map { !SelectionReader.isOwn($0.source) } ?? false }
    /// The buttons the chat offers for the newest selection.
    var quickActions: [QuickAction] { QuickAction.offered(canTypeOver: selectionCanBeTypedOver) }

    static let fullHint = "You can attach up to \(AttachmentLimits.maximumCount) things at a time."
    static let stillLoadingHint = "One moment: an attachment is still being added."

    /// Adds an attachment that is ready. Returns false if it is already there, or there is no room.
    @discardableResult
    func add(_ attachment: Attachment, thumbnail: NSImage? = nil) -> Bool {
        guard !isFull, !contains(attachment) else { return false }
        chips.append(Chip(id: attachment.id, attachment: attachment, pendingTitle: attachment.name, pendingPath: attachment.path,
                          thumbnail: thumbnail))
        return true
    }

    /// Adds the newest read of a selection. The same text read before goes: the chip says where
    /// it was selected last, and comes last, as the newest. Returns false if there is no room.
    @discardableResult
    func addSelection(_ attachment: Attachment) -> Bool {
        chips.removeAll { chip in chip.attachment.map { $0.isSame(as: attachment) } == true }
        return add(attachment)
    }

    func contains(_ attachment: Attachment) -> Bool {
        chips.contains { chip in
            if let other = chip.attachment { return other.isSame(as: attachment) }
            return attachment.path != nil && chip.pendingPath == attachment.path
        }
    }

    /// Whether a file at this path is attached, or on its way.
    func containsFile(atPath path: String) -> Bool {
        chips.contains { $0.attachment?.path == path || $0.pendingPath == path }
    }

    /// A chip for a file that is still being read. Nil if there is no room.
    func startLoading(title: String, path: String?) -> UUID? {
        guard !isFull else { return nil }
        let id = UUID()
        chips.append(Chip(id: id, attachment: nil, pendingTitle: title, pendingPath: path, thumbnail: nil))
        return id
    }

    /// The file has been read. Nil: it could not be, and its chip goes. Does nothing if the chip was removed meanwhile.
    func finishLoading(_ id: UUID, with attachment: Attachment?, thumbnail: NSImage?) {
        guard let index = chips.firstIndex(where: { $0.id == id }) else { return }
        guard let attachment else {
            chips.remove(at: index)
            return
        }
        // The same file may have arrived another way meanwhile.
        let others = chips.enumerated().filter { $0.offset != index }.compactMap(\.element.attachment)
        if others.contains(where: { $0.isSame(as: attachment) }) {
            chips.remove(at: index)
            return
        }
        chips[index].attachment = attachment
        chips[index].thumbnail = thumbnail
    }

    func remove(_ id: UUID) {
        chips.removeAll { $0.id == id }
    }

    /// Everything that is ready, for the request being sent. The tray is empty afterwards,
    /// and files still being read are dropped.
    func takeAll() -> [Attachment] {
        let ready = attachments
        chips.removeAll()
        return ready
    }

    /// Puts attachments back after a request that never reached Claude, ahead of anything added since.
    func putBack(_ returned: [Attachment]) {
        var restored: [Chip] = []
        for attachment in returned where !contains(attachment) && !restored.contains(where: { $0.attachment?.isSame(as: attachment) == true }) {
            restored.append(Chip(id: attachment.id, attachment: attachment, pendingTitle: attachment.name,
                                 pendingPath: attachment.path, thumbnail: Self.thumbnail(for: attachment)))
        }
        chips = Array((restored + chips).prefix(AttachmentLimits.maximumCount))
    }

    func clear() {
        chips.removeAll()
        isDropTargeted = false
        dropIsRefused = false
    }

    func setDropTargeted(_ targeted: Bool, refused: Bool = false) {
        if isDropTargeted != targeted { isDropTargeted = targeted }
        let refused = targeted && refused
        if dropIsRefused != refused { dropIsRefused = refused }
    }

    /// A small picture of what an attachment shows, for its chip.
    static func thumbnail(for attachment: Attachment) -> NSImage? {
        guard let picture = attachment.picture else { return nil }
        return NSImage(data: picture.data)
    }

    // MARK: For snapshots and the self-test

    func setForPreview(_ attachments: [Attachment], loading: [String] = []) {
        chips = attachments.map { Chip(id: $0.id, attachment: $0, pendingTitle: $0.name, pendingPath: $0.path,
                                       thumbnail: Self.thumbnail(for: $0)) }
            + loading.map { Chip(id: UUID(), attachment: nil, pendingTitle: $0, pendingPath: nil, thumbnail: nil) }
    }
}
