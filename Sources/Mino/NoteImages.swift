import AppKit
import ImageIO
import UniformTypeIdentifiers

/// TextKit keeps the attachment with its character during editing and undo.
/// Keep the original bytes for saving and copying, and render a bounded preview.
final class NoteImageAttachment: NSTextAttachment {
    private let preview: CGImage
    private let seed: UInt32
    private var ordinal = 0
    private(set) var groupIndex: Int?
    private(set) var hasNextPrint = false
    private(set) var slot: PhotoPrint.Slot?
    private var ink: NSColor?
    private var heightLimit = CGFloat.greatestFiniteMagnitude
    private var rendered: NSImage?

    init?(imageData: Data) {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let type = CGImageSourceGetType(source) as String?, UTType(type)?.conforms(to: .image) == true,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 2048
              ] as CFDictionary) else { return nil }
        preview = image
        // A few samples suffice for stable visual variation, even for large files.
        var sample = UInt32(truncatingIfNeeded: imageData.count)
        for i in stride(from: 0, to: imageData.count, by: max(1, imageData.count / 16)) {
            sample = sample &* 31 &+ UInt32(imageData[imageData.startIndex + i])
        }
        seed = sample
        super.init(data: imageData, ofType: type)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    // Pick a repeatable starting point in the fastener rotation.
    var firstStyle: Int { Int(seed >> 30) }
    private var widthLimit: CGFloat { max(72, CGFloat(preview.width) * 1.35) }

    var previewImage: NSImage { NSImage(cgImage: preview, size: .zero) }

    func arrange(ordinal: Int, heightLimit: CGFloat, groupIndex: Int? = nil,
                 hasNextPrint: Bool = false, ink: NSColor? = nil, slot: PhotoPrint.Slot? = nil) -> Bool {
        let groupingChanged = self.groupIndex != groupIndex || self.hasNextPrint != hasNextPrint
            || self.ink != ink || self.slot != slot
        guard groupingChanged || self.ordinal != ordinal || self.heightLimit != heightLimit else { return false }
        let previous = rendered.map { printLayout(width: $0.size.width) }
        self.groupIndex = groupIndex
        self.hasNextPrint = hasNextPrint
        self.slot = slot
        self.ink = ink
        self.ordinal = ordinal
        self.heightLimit = heightLimit
        if !groupingChanged, let previous, previous == printLayout(width: previous.size.width) { return false }
        rendered = nil
        return true
    }

    func printLayout(width: CGFloat) -> PhotoPrint {
        PhotoPrint(width: width, heightLimit: heightLimit, aspect: CGFloat(preview.height) / CGFloat(preview.width),
                   seed: seed, ordinal: ordinal, groupIndex: groupIndex, widthLimit: widthLimit, slot: slot)
    }

    override func image(forBounds bounds: CGRect, textContainer: NSTextContainer?, characterIndex: Int) -> NSImage? {
        if let rendered, rendered.size == bounds.size { return rendered }
        let layout = printLayout(width: bounds.width)
        guard let image = layout.render(preview, ink: ink) else {
            return super.image(forBounds: bounds, textContainer: textContainer, characterIndex: characterIndex)
        }
        image.accessibilityDescription = "照片"
        rendered = image
        return image
    }

    func printLayout(in line: CGRect, storage: NSTextStorage?, at index: Int) -> PhotoPrint {
        let style = storage?.attribute(.paragraphStyle, at: index, effectiveRange: nil) as? NSParagraphStyle
        let available = max(1, floor(line.width - (style?.headIndent ?? 0)) - 1)
        // A row shares the available measure. Keep the source magnification
        // limit inside each slot, even when the window is very wide.
        let limit = groupIndex == nil ? widthLimit : 2048 * 1.35
        return printLayout(width: floor(min(slot?.width(in: available) ?? available, limit)))
    }

    override func attachmentBounds(for textContainer: NSTextContainer?, proposedLineFragment line: CGRect,
                                   glyphPosition: CGPoint, characterIndex: Int) -> CGRect {
        // TextKit asks again as the sheet resizes, including indented checklist rows.
        let storage = textContainer?.layoutManager?.textStorage
        let layout = printLayout(in: line, storage: storage, at: characterIndex)
        var bounds = CGRect(origin: .zero, size: layout.size)
        // TextKit shares a baseline across the row. Raise shorter images
        // without changing that baseline or stretching any of the originals.
        if let slot, let storage {
            let start = characterIndex - slot.column
            guard start >= 0, start + slot.columns <= storage.length else { return bounds }
            for i in start..<(start + slot.columns) where i != characterIndex {
                guard let other = storage.attribute(.attachment, at: i, effectiveRange: nil) as? NoteImageAttachment else { continue }
                let height = other.printLayout(in: line, storage: storage, at: i).size.height
                bounds.origin.y = max(bounds.minY, floor((height - bounds.height) * 0.5))
            }
        }
        return bounds
    }
}

extension NoteContent {
    init(_ value: NSAttributedString) {
        self.init(text: value.string)
        guard text.utf16.contains(0xFFFC) else { return }
        value.enumerateAttribute(.attachment, in: NSRange(location: 0, length: value.length)) { attr, range, _ in
            guard let attachment = attr as? NSTextAttachment, let data = attachment.contents else { return }
            for offset in range.location..<NSMaxRange(range) {
                images.append(NoteImage(offset: offset, data: data))
            }
        }
    }

    func attributedText() -> NSMutableAttributedString {
        let result = NSMutableAttributedString(string: text)
        for image in images {
            // Keep even an unreadable attachment intact on the next text edit.
            let attachment = NoteImageAttachment(imageData: image.data)
                ?? NSTextAttachment(data: image.data, ofType: UTType.data.identifier)
            result.addAttribute(.attachment, value: attachment, range: NSRange(location: image.offset, length: 1))
        }
        return result
    }
}

@MainActor
enum NotePasteboard {
    // Prefer the original compressed format to an automatically generated TIFF.
    // Accept the same set of ImageIO formats from Finder and from Copy / Cut.
    static let imageTypes: [NSPasteboard.PasteboardType] = {
        let identifiers = CGImageSourceCopyTypeIdentifiers() as? [String] ?? []
        let types = identifiers.compactMap { id -> NSPasteboard.PasteboardType? in
            guard id != UTType.png.identifier, id != UTType.tiff.identifier,
                  UTType(id)?.conforms(to: .image) == true else { return nil }
            return .init(id)
        }
        return [.png] + types + [.tiff]
    }()

    static func images(from board: NSPasteboard) -> NSAttributedString? {
        let files = board.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: [UTType.image.identifier]
        ]) as? [URL] ?? []
        let result = NSMutableAttributedString(string: "")
        for file in files {
            guard (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  let data = try? Data(contentsOf: file),
                  let image = NoteImageAttachment(imageData: data) else { continue }
            result.append(NSAttributedString(attachment: image))
        }
        if result.length > 0 { return result }

        // Browsers can offer the image's URL as text alongside its pixels.
        for item in board.pasteboardItems ?? [] {
            let types = Set(item.types)
            for type in imageTypes where types.contains(type) {
                guard let data = item.data(forType: type), let image = NoteImageAttachment(imageData: data) else { continue }
                result.append(NSAttributedString(attachment: image))
                break
            }
        }
        if result.length > 0 { return result }

        // Mixed selections copied from Mino or another native editor. Import
        // only image attachments and plain text, never another app's styling.
        guard let data = board.data(forType: .rtfd),
              let rich = NSAttributedString(rtfd: data, documentAttributes: nil) else { return nil }
        result.append(NSAttributedString(string: rich.string))
        rich.enumerateAttribute(.attachment, in: NSRange(location: 0, length: rich.length)) { attr, range, _ in
            guard let attachment = attr as? NSTextAttachment, let file = attachment.fileWrapper, file.isRegularFile,
                  let bytes = file.regularFileContents, let image = NoteImageAttachment(imageData: bytes) else { return }
            result.addAttribute(.attachment, value: image, range: range)
        }
        return result.containsAttachments(in: NSRange(location: 0, length: result.length)) ? result : nil
    }

    static func write(_ value: NSAttributedString, to board: NSPasteboard) -> Bool {
        let item = NSPasteboardItem()
        let range = NSRange(location: 0, length: value.length)
        if value.length == 1, let image = value.attribute(.attachment, at: 0, effectiveRange: nil) as? NSTextAttachment,
           let type = image.fileType, let bytes = image.contents {
            guard item.setData(bytes, forType: .init(type)) else { return false }
        } else if value.containsAttachments(in: range) {
            guard let data = value.rtfd(from: range, documentAttributes: [:]),
                  item.setData(data, forType: .rtfd) else { return false }
        }
        guard item.setString(NoteContent(value).plainText, forType: .string) else { return false }
        board.clearContents()
        return board.writeObjects([item])
    }
}
