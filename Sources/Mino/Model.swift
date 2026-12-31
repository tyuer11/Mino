import AppKit

extension NSColor {
    convenience init(minoHex rgb: Int) {
        self.init(srgbRed: CGFloat((rgb >> 16) & 255) / 255,
                  green: CGFloat((rgb >> 8) & 255) / 255,
                  blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
}

/// Shared by the AppKit editor, SwiftUI drawer and transition snapshots.
struct MinoColors {
    let dark: Bool
    var panel: NSColor { NSColor(minoHex: dark ? 0x222222 : 0xF8F7F4) }
    var title: NSColor { NSColor(minoHex: dark ? 0xF4F2ED : 0x242422) }
    var body: NSColor { NSColor(minoHex: dark ? 0xDEDDD7 : 0x393833) }
    var secondary: NSColor { NSColor(minoHex: dark ? 0xB3B2AC : 0x62615D) }
    var muted: NSColor { NSColor(minoHex: dark ? 0x9D9C96 : 0x6B6A64) }
    var pin: NSColor { NSColor(minoHex: dark ? 0xF07860 : 0xB5422D) }
    var warning: NSColor { NSColor(minoHex: dark ? 0xFFA196 : 0xA13027) }
}

enum Paper: String, CaseIterable, Codable {
    case malt, mint, peach, mist, lilac

    // Each paper has a matching pair of inks for marks on light and dark stock.
    private var palette: (name: String, light: Int, dark: Int, lightInk: Int, darkInk: Int) {
        switch self {
        case .malt:  return ("麦芽", 0xFAF2DE, 0x302F2C, 0x795827, 0xD9B878)
        case .mint:  return ("薄荷", 0xE0EDDF, 0x28312D, 0x39634E, 0x96BDA2)
        case .peach: return ("杏桃", 0xF8E3D9, 0x372C29, 0x894C37, 0xD39B83)
        case .mist:  return ("雾蓝", 0xE0EAF2, 0x282F38, 0x385E7C, 0x93B6D1)
        case .lilac: return ("浅藤", 0xEDE6F2, 0x312D38, 0x674D7C, 0xB7A4CA)
        }
    }

    var name: String { palette.name }
    func color(dark: Bool) -> NSColor { NSColor(minoHex: dark ? palette.dark : palette.light) }
    func accent(dark: Bool) -> NSColor { NSColor(minoHex: dark ? palette.darkInk : palette.lightInk) }
    var swatchColor: NSColor { accent(dark: true) }
}

enum NoteStatus: String, Codable { case open, hidden, closed, trash }

/// Distances from the top-left corner of the display's usable frame.
/// Both dimensions always refer to the unfolded sheet.
struct Placement: Codable, Equatable {
    var display: String
    var x: CGFloat
    var y: CGFloat
    var width: CGFloat
    var height: CGFloat
}

struct NoteImage: Equatable {
    // UTF-16 position of the attachment character in the TextKit buffer.
    var offset: Int
    let data: Data
}

struct NoteContent: Equatable {
    var text: String
    var images: [NoteImage] = []

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.text.utf8.elementsEqual(rhs.text.utf8) && lhs.images == rhs.images
    }

    var plainText: String {
        guard !images.isEmpty else { return text }
        let result = NSMutableString(string: text)
        for image in images.reversed() {
            result.replaceCharacters(in: NSRange(location: image.offset, length: 1), with: "[图片]")
        }
        return result as String
    }
}

struct Note: Codable, Identifiable, Equatable {
    static let ballSize = CGSize(width: 68, height: 68)
    var id = UUID()
    var text = ""
    var images: [NoteImage] = []
    var paper: Paper = .malt
    var isPinned = false
    var isFolded = false
    var created = Date()
    var modified = Date()
    var isDraft = true
    var status = NoteStatus.open
    var trashedAt: Date?
    var placement: Placement?
    var layerOrder: Int64 = 0

    // SQLite stores image bytes separately from the frequently updated metadata.
    private enum CodingKeys: String, CodingKey {
        case id, text, paper, isPinned, isFolded, created, modified, isDraft, status, trashedAt, placement, layerOrder
    }

    var content: NoteContent { NoteContent(text: text, images: images) }
    var title: String { line(0) ?? "无标题便签" }
    var summary: String { line(1) ?? "" }

    private func line(_ index: Int) -> String? {
        var left = index
        let source = content.plainText as NSString
        var end = 0
        while end < source.length {
            let range = source.lineRange(for: NSRange(location: end, length: 0))
            end = NSMaxRange(range)
            let skip = Checklist.state(in: source, at: range.location) != nil ? 2 : 0
            let content = NSRange(location: range.location + skip, length: range.length - skip)
            let line = source.substring(with: content).trimmingCharacters(in: .whitespacesAndNewlines)
            if !line.isEmpty {
                if left == 0 { return line }
                left -= 1
            }
        }
        return nil
    }

    mutating func edit(_ value: String, at date: Date = Date()) {
        edit(NoteContent(text: value), at: date)
    }

    mutating func edit(_ value: NoteContent, at date: Date = Date()) {
        guard content != value else { return }
        text = value.text
        images = value.images
        if isDraft && !text.allSatisfy({ $0.isWhitespace }) {
            // A just-inserted, otherwise empty checklist is still a draft.
            isDraft = (text.hasPrefix(Checklist.pending) || text.hasPrefix(Checklist.checked))
                && text.dropFirst(2).allSatisfy { $0.isWhitespace }
        }
        modified = date
    }
}

struct NoteActions {
    var changed: (NoteContent) -> Void
    var togglePin: () -> Void
    var toggleFold: () -> Void
    var close: () -> Void
    var more: (NSView) -> Void
    var moved: () -> Void
    var retry: () -> Void
    var saveAs: () -> Void
    var focused: () -> Void
}

struct DrawerActions {
    var create: () -> Void
    var open: (UUID) -> Void
    var more: (UUID, NSView) -> Void
    var hideAll: () -> Void
    var restoreAll: () -> Void
    var restoreTrash: (UUID) -> Void
    var erase: (UUID) -> Void
    var emptyTrash: () -> Void
    var settings: () -> Void
    var drop: (UUID, NSPoint) -> Void = { _, _ in }
}
