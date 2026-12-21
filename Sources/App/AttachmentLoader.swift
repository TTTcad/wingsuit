import AppKit
import ApplicationServices
import ImageIO
import PDFKit
import UniformTypeIdentifiers

/// An attachment just read, with a small picture of it for its chip.
struct LoadedAttachment: Sendable {
    var attachment: Attachment
    /// PNG data, for pictures.
    var thumbnail: Data?
    /// What the chat tells the user about it, if there is something they can do.
    var hint: String?
}

/// Reads files and pictures into attachments. The work is done away from the main thread.
enum AttachmentLoader {
    /// Reads a file. A file that can't be read as a picture or as text is attached by its name and place.
    /// A file is opened only to read it, or when its first bytes must tell what it is: never one
    /// that is not an ordinary file, such as a pipe, which could keep it waiting for ever, nor one
    /// in iCloud Drive that is not on this Mac, which opening it would download whole.
    nonisolated static func load(fileAt url: URL) -> LoadedAttachment {
        let url = url.standardizedFileURL
        let name = url.lastPathComponent
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .isRegularFileKey, .fileSizeKey, .typeIdentifierKey,
                                         .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]
        // What a link points to is what is read.
        let values = try? url.resolvingSymlinksInPath().resourceValues(forKeys: keys)
        let isDirectory = values?.isDirectory ?? false
        let size = values?.fileSize

        func other(_ remark: String? = nil) -> LoadedAttachment {
            var attachment = Attachment(kind: .otherFile, name: name)
            attachment.path = url.path
            attachment.byteCount = isDirectory ? nil : size
            attachment.isFolder = isDirectory && values?.isPackage != true
            attachment.remark = remark
            return LoadedAttachment(attachment: attachment)
        }

        guard FileManager.default.fileExists(atPath: url.path) else { return other("Wingsuit couldn’t find it.") }
        let fileExtension = url.pathExtension
        if isDirectory {
            if fileExtension.lowercased() == "rtfd" {
                // Its pictures are files in it, and all of them would be opened to read its text.
                guard AttachmentLimits.readsRichText(bytes: totalSize(of: url)) else { return tooLarge(other) }
                if let text = richText(at: url) {
                    return textAttachment(name: name, url: url, text: text, size: nil, readWhole: true)
                }
            }
            return other()
        }
        guard values?.isRegularFile == true else { return other() }
        if values?.isUbiquitousItem == true, values?.ubiquitousItemDownloadingStatus == .notDownloaded {
            var loaded = other("It is in iCloud Drive and not downloaded to this Mac, so Wingsuit didn’t open it.")
            loaded.hint = "“\(name)” is in iCloud Drive and not on this Mac, so Claude gets only its name. "
                + "To send what is in it, download it in the Finder, then add it again."
            return loaded
        }

        let kind = AttachmentFiles.kindByName(extension: fileExtension, typeIdentifier: values?.typeIdentifier)
            ?? AttachmentFiles.kind(extension: fileExtension, typeIdentifier: values?.typeIdentifier, firstBytes: firstBytes(of: url))
        switch kind {
        case .picture:
            guard (size ?? 0) <= AttachmentLimits.pictureFileBytes,
                  let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
                  var loaded = picture(from: source, name: name) else {
                return other("Wingsuit couldn’t open it as a picture.")
            }
            loaded.attachment.path = url.path
            loaded.attachment.byteCount = size
            return loaded

        case .pdf:
            switch pdfText(at: url) {
            case .text(let text, let pages, let pagesRead, let isComplete):
                var attachment = Attachment(kind: .pdf, name: name)
                attachment.path = url.path
                attachment.byteCount = size
                attachment.text = text
                attachment.pageCount = pages
                attachment.pagesRead = pagesRead
                attachment.isComplete = isComplete
                return LoadedAttachment(attachment: attachment)
            case .locked:
                return other("It is a PDF locked with a password.")
            case .noText:
                return other("It is a PDF without text that can be read, only pictures of its pages.")
            case .unreadable:
                return other("Wingsuit couldn’t read it.")
            }

        case .richText:
            guard AttachmentLimits.readsRichText(bytes: size) else { return tooLarge(other) }
            guard let text = richText(at: url) else { return other("Wingsuit couldn’t read it.") }
            return textAttachment(name: name, url: url, text: text, size: size, readWhole: true)

        case .plainText:
            guard let handle = try? FileHandle(forReadingFrom: url) else { return other("Wingsuit couldn’t read it.") }
            defer { try? handle.close() }
            // A little more than fits, to tell a file that is just the right size from a longer one.
            let data = (try? handle.read(upToCount: AttachmentLimits.textFileBytes + 4)) ?? Data()
            let readWhole = data.count <= AttachmentLimits.textFileBytes
            guard let text = TextDecoding.decode(data, isPrefix: !readWhole) else { return other() }
            return textAttachment(name: name, url: url, text: text, size: size, readWhole: readWhole)

        case .other:
            return other()
        }
    }

    /// A document too large to read goes by its name and place, and the chat says so.
    private nonisolated static func tooLarge(_ other: (String?) -> LoadedAttachment) -> LoadedAttachment {
        var loaded = other(AttachmentLimits.tooLargeToReadRemark)
        loaded.hint = "“\(loaded.attachment.name)” is too large for Wingsuit to read, so Claude gets only its name."
        return loaded
    }

    /// All the files in a folder or package together, in bytes. Counting stops once past the
    /// most a document may be read at.
    private nonisolated static func totalSize(of folder: URL) -> Int {
        let keys: [URLResourceKey] = [.fileSizeKey, .isRegularFileKey]
        guard let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys) else { return 0 }
        var total = 0
        for case let file as URL in files {
            guard let values = try? file.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            total += values.fileSize ?? 0
            if total > AttachmentLimits.richTextFileBytes { break }
        }
        return total
    }

    /// The start of a file, to tell text from other data.
    private nonisolated static func firstBytes(of url: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        return try? handle.read(upToCount: 8192)
    }

    private nonisolated static func textAttachment(name: String, url: URL, text: String, size: Int?, readWhole: Bool) -> LoadedAttachment {
        var attachment = Attachment(kind: .textFile, name: name)
        attachment.path = url.path
        attachment.byteCount = size
        let clipped = TextClipping.prefix(text, maxBytes: AttachmentLimits.textFileBytes)
        attachment.text = clipped.text
        attachment.isComplete = clipped.isComplete && readWhole
        return LoadedAttachment(attachment: attachment)
    }

    // MARK: Pictures

    /// Larger pictures are not opened: 400 megapixels, far more than any camera takes.
    nonisolated static let largestPicturePixels = 400_000_000

    /// A picture from image data, such as one pasted or dropped. Nil if it isn't a picture.
    nonisolated static func picture(from data: Data, name: String = "") -> LoadedAttachment? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        return picture(from: source, name: name)
    }

    /// The first picture of an image source, upright, at a size Claude does not need to shrink.
    nonisolated static func picture(from source: CGImageSource, name: String) -> LoadedAttachment? {
        guard CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0, height > 0 else { return nil }
        // A small file can say it holds a picture far too big to unpack.
        let pixels = width.multipliedReportingOverflow(by: height)
        guard !pixels.overflow, pixels.partialValue <= Self.largestPicturePixels else { return nil }
        // Orientations 5 to 8 turn the picture on its side.
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let upright = orientation >= 5 ? (width: height, height: width) : (width: width, height: height)
        let target = ImageSizing.modelSize(width: upright.width, height: upright.height)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(target.width, target.height),
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let encoded = encode(image, width: target.width, height: target.height) else { return nil }
        var attachment = Attachment(kind: .picture, name: name)
        attachment.picture = encoded
        if CGImageSourceGetCount(source) > 1 { attachment.remark = "It is the first frame of a moving picture." }
        return LoadedAttachment(attachment: attachment, thumbnail: thumbnail(of: image))
    }

    /// Draws a picture at the given size and saves it as a JPEG, or as a PNG if it is see-through
    /// anywhere. Without a size, it is made as large as Claude takes pictures without shrinking them.
    /// Larger than `largestBytes`, it is saved again with less detail, and smaller if need be: a
    /// see-through one then as a JPEG, on a background it stands out from.
    nonisolated static func encode(_ image: CGImage, width: Int? = nil, height: Int? = nil, jpegQuality: Double = 0.85,
                                   largestBytes: Int = PictureBudget.largestPicture) -> EncodedPicture? {
        let fitted = ImageSizing.modelSize(width: image.width, height: image.height)
        let width = max(width ?? fitted.width, 1)
        let height = max(height ?? fitted.height, 1)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        var opaque = true
        let hasAlpha = ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        if hasAlpha, let pixels = context.data {
            let bytesPerRow = context.bytesPerRow
            let bytes = pixels.bindMemory(to: UInt8.self, capacity: bytesPerRow * height)
            rows: for row in 0..<height {
                let start = bytes + row * bytesPerRow
                for column in 0..<width where start[column * 4 + 3] != 255 {
                    opaque = false
                    break rows
                }
            }
        }
        guard let drawn = context.makeImage() else { return nil }
        if opaque {
            return jpeg(startingAt: jpegQuality, width: width, height: height, largestBytes: largestBytes) { width, height in
                width == drawn.width && height == drawn.height ? drawn : flattened(image, width: width, height: height, on: nil)
            }
        }
        if let png = save(drawn, as: .png, quality: nil), png.count <= largestBytes {
            return EncodedPicture(data: png, mediaType: "image/png", width: width, height: height)
        }
        // Too large to keep see-through.
        let background = backgroundStandingOut(from: context)
        return jpeg(startingAt: jpegQuality, width: width, height: height, largestBytes: largestBytes) { width, height in
            flattened(image, width: width, height: height, on: background)
        }
    }

    /// Saves a picture as a JPEG at the qualities, then the sizes, that bring it within `largestBytes`:
    /// the first that does, or else the smallest. `drawing` draws it at a size.
    private nonisolated static func jpeg(startingAt quality: Double, width: Int, height: Int, largestBytes: Int,
                                         drawing: (Int, Int) -> CGImage?) -> EncodedPicture? {
        var width = width
        var height = height
        var smallest: EncodedPicture?
        for step in 0...PictureBudget.shrinkSteps {
            if step > 0 {
                width = max(Int((Double(width) * PictureBudget.shrink).rounded()), 1)
                height = max(Int((Double(height) * PictureBudget.shrink).rounded()), 1)
            }
            guard let image = drawing(width, height) else { break }
            for quality in PictureBudget.qualities(startingAt: quality) {
                guard let data = save(image, as: .jpeg, quality: quality) else { continue }
                let picture = EncodedPicture(data: data, mediaType: "image/jpeg", width: width, height: height)
                if data.count <= largestBytes { return picture }
                if data.count < smallest?.data.count ?? Int.max { smallest = picture }
            }
        }
        return smallest
    }

    /// A picture drawn at a size on a background of one colour, with no see-through parts left.
    /// `background`: a grey from 0 to 1; nil for none, for a picture with no see-through parts.
    private nonisolated static func flattened(_ image: CGImage, width: Int, height: Int, on background: CGFloat?) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(CGColor(gray: background ?? 1, alpha: 1))
        context.fill(rect)
        context.interpolationQuality = .high
        context.draw(image, in: rect)
        return context.makeImage()
    }

    /// White behind a picture, unless what shows of it is mostly light, as white writing is: then dark grey.
    private nonisolated static func backgroundStandingOut(from context: CGContext) -> CGFloat {
        guard let pixels = context.data else { return 1 }
        let bytes = pixels.bindMemory(to: UInt8.self, capacity: context.bytesPerRow * context.height)
        var light = 0.0
        var shown = 0.0
        // Every fourth pixel each way is plenty to tell.
        for row in stride(from: 0, to: context.height, by: 4) {
            let start = bytes + row * context.bytesPerRow
            for column in stride(from: 0, to: context.width, by: 4) {
                let pixel = start + column * 4
                // Premultiplied: the colour counts as much as it shows.
                light += (Double(pixel[0]) + Double(pixel[1]) + Double(pixel[2])) / 3
                shown += Double(pixel[3])
            }
        }
        guard shown > 0 else { return 1 }
        return light / shown > 0.75 ? 0.2 : 1
    }

    private nonisolated static func save(_ image: CGImage, as type: UTType, quality: Double?) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
        let properties: [CFString: Any] = quality.map { [kCGImageDestinationLossyCompressionQuality: $0] } ?? [:]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// A small PNG of a picture, for its chip.
    nonisolated static func thumbnail(of image: CGImage, edge: Int = 96) -> Data? {
        let scale = min(Double(edge) / Double(max(image.width, image.height)), 1)
        let width = max(Int((Double(image.width) * scale).rounded()), 1)
        let height = max(Int((Double(image.height) * scale).rounded()), 1)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let small = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, small, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    // MARK: Documents

    enum PDFReading: Equatable {
        case text(String, pages: Int, pagesRead: Int, isComplete: Bool)
        case locked
        case noText
        case unreadable
    }

    /// The text of a PDF, up to the limits.
    nonisolated static func pdfText(at url: URL) -> PDFReading {
        guard let document = PDFDocument(url: url) else { return .unreadable }
        if document.isLocked { return .locked }
        let pages = document.pageCount
        var text = ""
        var pagesRead = 0
        var isComplete = true
        for index in 0..<min(pages, AttachmentLimits.pdfPages) {
            pagesRead = index + 1
            guard let pageText = document.page(at: index)?.string, !pageText.isEmpty else { continue }
            text += (text.isEmpty ? "" : "\n\n") + pageText
            if text.utf8.count > AttachmentLimits.pdfTextBytes {
                isComplete = false
                break
            }
        }
        let clipped = TextClipping.prefix(text, maxBytes: AttachmentLimits.pdfTextBytes)
        guard !clipped.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .noText }
        return .text(clipped.text, pages: pages, pagesRead: pagesRead, isComplete: isComplete && clipped.isComplete)
    }

    /// The text of a document such as RTF or Word.
    nonisolated static func richText(at url: URL) -> String? {
        let type: NSAttributedString.DocumentType
        switch url.pathExtension.lowercased() {
        case "rtf": type = .rtf
        case "rtfd": type = .rtfd
        case "doc": type = .docFormat
        case "docx": type = .officeOpenXML
        case "odt": type = .openDocument
        case "wordml": type = .wordML
        default: return nil
        }
        let options: [NSAttributedString.DocumentReadingOptionKey: Any] = [.documentType: type]
        return (try? NSAttributedString(url: url, options: options, documentAttributes: nil))?.string
    }
}

// MARK: - What a pasteboard holds

/// Files and pictures on a pasteboard: what is dropped on the chat, or pasted into it. Pictures
/// are listed, not read: their data is read later, away from the main thread, and only for as
/// many as there is room for.
struct AttachableContent {
    /// A picture on a pasteboard, not read yet.
    struct Picture {
        let pasteboard: NSPasteboard
        /// The pasteboard's change count when it was listed: if it has changed since, the picture is gone.
        let changeCount: Int
        /// Which item it is, counted from 0, and the kind of data to read of it.
        let item: Int
        let type: NSPasteboard.PasteboardType
        let name: String
    }

    var files: [URL] = []
    var pictures: [Picture] = []
    /// Files an app such as a web browser or Mail only writes out once they are dropped.
    var promises: [NSFilePromiseReceiver] = []

    var isEmpty: Bool { files.isEmpty && pictures.isEmpty && promises.isEmpty }
    var count: Int { files.count + pictures.count + promises.count }

    /// The kinds of picture data looked for, most wanted first.
    static let pictureTypes: [NSPasteboard.PasteboardType] = [
        .png, NSPasteboard.PasteboardType(UTType.jpeg.identifier), NSPasteboard.PasteboardType(UTType.heic.identifier),
        NSPasteboard.PasteboardType(UTType.webP.identifier), NSPasteboard.PasteboardType(UTType.gif.identifier), .tiff,
    ]

    /// What can be attached from a pasteboard. For pasting, `forPasting`: text that is there pastes as
    /// text, so pictures count only without it, or when the text is no more than a link, as when
    /// a browser copies a picture.
    @MainActor
    static func read(from pasteboard: NSPasteboard, forPasting: Bool) -> AttachableContent {
        var content = AttachableContent()
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        // As the Finder hands them over, they may stand for a file by its number: by its path, they are readable.
        content.files = urls.filter(\.isFileURL).map { ($0 as NSURL).filePathURL ?? $0 }
        if !content.files.isEmpty { return content }

        if forPasting, let text = pasteboard.string(forType: .string), !AttachmentFiles.isJustALink(text) { return content }
        let changeCount = pasteboard.changeCount
        for (index, item) in (pasteboard.pasteboardItems ?? []).enumerated() {
            // Which kinds of data an item has is known without reading any of it.
            guard let type = item.availableType(from: pictureTypes) else { continue }
            content.pictures.append(Picture(pasteboard: pasteboard, changeCount: changeCount, item: index, type: type,
                                            name: AttachmentFiles.pictureName(fromAddress: item.string(forType: .URL))))
        }
        if !content.pictures.isEmpty || forPasting { return content }

        content.promises = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver] ?? []
        return content
    }

    /// One kind of data of one item of a pasteboard, read through a pasteboard reference of its
    /// own, so it can be read away from the main thread: an app can take a long time to hand
    /// over a large picture, as Photos does one it first downloads. `item` counts from 0. Nil if
    /// the item, or that kind of data of it, isn't there.
    nonisolated static func data(onPasteboardNamed name: String, item: Int, type: String) -> Data? {
        var reference: Pasteboard?
        guard PasteboardCreate(name as CFString, &reference) == OSStatus(noErr), let board = reference else { return nil }
        PasteboardSynchronize(board)
        var count = 0
        guard PasteboardGetItemCount(board, &count) == OSStatus(noErr), item < count else { return nil }
        var identifier: PasteboardItemID?
        guard PasteboardGetItemIdentifier(board, item + 1, &identifier) == OSStatus(noErr), let identifier else { return nil }
        var flavors: CFArray?
        guard PasteboardCopyItemFlavors(board, identifier, &flavors) == OSStatus(noErr),
              let listed = flavors as? [String], listed.contains(type) else { return nil }
        var value: CFData?
        guard PasteboardCopyItemFlavorData(board, identifier, type as CFString, &value) == OSStatus(noErr), let value else { return nil }
        return value as Data
    }

    /// Whether a pasteboard holds anything that could be attached, without reading it.
    @MainActor
    static func hasAny(on pasteboard: NSPasteboard) -> Bool {
        pasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
            || pasteboard.availableType(from: pictureTypes) != nil
            || pasteboard.canReadObject(forClasses: [NSFilePromiseReceiver.self])
    }

}
