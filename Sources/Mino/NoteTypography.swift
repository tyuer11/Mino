import AppKit

/// A display preference. Note text, including checklist markers, stays plain.
struct NoteTypography: Equatable {
    enum Face: String, CaseIterable { case handwriting, system, monoLisa }

    static let sizeRange = 12...26
    var face: Face {
        didSet {
            if face == .monoLisa && !Self.hasMonoLisa { face = oldValue }
        }
    }
    var size: Int {
        didSet { size = Self.clamp(size) }
    }

    init(face: Face = .handwriting, size: Int = 17) {
        self.face = face == .monoLisa && !Self.hasMonoLisa ? .handwriting : face
        self.size = Self.clamp(size)
    }

    private static func clamp(_ size: Int) -> Int {
        min(sizeRange.upperBound, max(sizeRange.lowerBound, size))
    }

    var bodyFont: NSFont { font(CGFloat(size)) }
    var titleFont: NSFont { font(CGFloat(size + 4), bold: true) }
    var titleHeight: CGFloat { ceil(CGFloat(size + 4) * 1.46) }
    var lineHeight: CGFloat { ceil(CGFloat(size) * 1.5) }

    // Drawer rows have a fixed height, including titles with emoji.
    var listFont: NSFont { font(min(19, max(13, CGFloat(size) - 0.5)), bold: true) }

    static var hasMonoLisa: Bool { monoLisaFont(17, bold: false) != nil }
    static func refreshFonts() { monoLisaFamily = installedFamily() }

    // Prefer the base family over a build with a suffix. Some custom builds
    // retain the MonoLisa prefix only in their PostScript names.
    static func monoLisaName(in names: [String]) -> String? {
        names.filter { $0.lowercased().filter(\.isLetter).hasPrefix("monolisa") }
            .min { $0.count < $1.count }
    }

    private static var monoLisaFamily = installedFamily()

    private static func installedFamily() -> String? {
        let manager = NSFontManager.shared
        if let family = monoLisaName(in: manager.availableFontFamilies) { return family }
        guard let name = monoLisaName(in: manager.availableFonts) else { return nil }
        return NSFont(name: name, size: 17)?.familyName
    }

    private static func monoLisaFont(_ points: CGFloat, bold: Bool) -> NSFont? {
        guard let family = monoLisaFamily,
              let font = NSFontManager.shared.font(withFamily: family, traits: [], weight: bold ? 8 : 5, size: points),
              monoLisaName(in: [font.familyName ?? "", font.fontName]) != nil else { return nil }
        return font
    }

    private func font(_ points: CGFloat, bold: Bool = false) -> NSFont {
        if face == .monoLisa, let installed = Self.monoLisaFont(points, bold: bold) { return installed }
        if face != .system {
            let names = bold ? ["HanziPenSC-W5", "HannotateSC-W7", "STKaitiSC-Bold", "STKaiti"]
                             : ["HanziPenSC-W3", "HannotateSC-W5", "STKaitiSC-Regular", "STKaiti"]
            for name in names {
                if let font = NSFont(name: name, size: points) { return font }
            }
        }
        return .systemFont(ofSize: points, weight: bold ? .semibold : .regular)
    }
}
