import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class CommandItem: NSMenuItem {
    private let command: () -> Void

    init(_ title: String, _ icon: String?, enabled: Bool, command: @escaping () -> Void) {
        self.command = command
        super.init(title: title, action: #selector(invoke), keyEquivalent: "")
        if let icon { image = NSImage(systemSymbolName: icon, accessibilityDescription: nil) }
        isEnabled = enabled
        target = self
    }

    @available(*, unavailable) required init(coder: NSCoder) { fatalError() }
    @objc private func invoke() { command() }
}

@MainActor extension NSMenu {
    @discardableResult
    func command(_ name: String, icon: String? = nil, enabled: Bool = true,
                 perform: @escaping () -> Void) -> NSMenuItem {
        let item = CommandItem(name, icon, enabled: enabled, command: perform)
        addItem(item)
        return item
    }

    static func paperPalette(selected: Paper, choose: @escaping (Paper) -> Void) -> NSMenu {
        let menu = NSMenu()
        menu.presentationStyle = .palette
        menu.selectionMode = .selectOne
        menu.autoenablesItems = false
        for paper in Paper.allCases {
            let current = paper == selected
            let item = menu.command(paper.name) { choose(paper) }
            item.image = paper.swatch(selected: current)
            item.toolTip = paper.name
            // The image carries the checkmark. Keep the selection available
            // to VoiceOver without AppKit adding a second selection tile.
            item.setAccessibilityLabel(paper.name)
            if current { item.setAccessibilityValue("当前纸色") }
        }
        return menu
    }
}

private extension Paper {
    func swatch(selected: Bool) -> NSImage {
        let fill = swatchColor
        return NSImage(size: NSSize(width: 20, height: 20), flipped: false) { bounds in
            let margin: CGFloat = selected ? 2.5 : 1.25
            let dot = NSBezierPath(ovalIn: bounds.insetBy(dx: margin, dy: margin))
            fill.setFill()
            dot.fill()
            NSColor.black.withAlphaComponent(0.09).setStroke()
            dot.lineWidth = 0.65
            dot.stroke()
            guard selected else { return true }

            let dark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 0.65, dy: 0.65))
            MinoColors(dark: dark).title.setStroke()
            ring.lineWidth = 1.3
            ring.stroke()

            let tick = NSBezierPath()
            tick.move(to: NSPoint(x: 6.6, y: 10))
            tick.line(to: NSPoint(x: 9.2, y: 7.4))
            tick.line(to: NSPoint(x: 13.4, y: 12.6))
            tick.lineWidth = 1.65
            tick.lineCapStyle = .round
            tick.lineJoinStyle = .round
            MinoColors(dark: false).title.setStroke()
            tick.stroke()
            return true
        }
    }
}

extension Workspace {
    func options(_ id: UUID, button: NSView) {
        guard let note = book.notes[id], note.status != .trash, button.window != nil else { return }
        let menu = NSMenu()
        menu.autoenablesItems = false
        let colorItem = NSMenuItem(title: "纸色", action: nil, keyEquivalent: "")
        colorItem.submenu = .paperPalette(selected: note.paper) { [weak self] paper in
            self?.recolor(id, paper: paper)
        }
        menu.addItem(colorItem)
        menu.addItem(.separator())
        menu.command(note.isPinned ? "取消置顶" : "置顶便签", icon: note.isPinned ? "pin.slash" : "pin") { [weak self] in self?.pin(id) }
        if note.status == .open {
            menu.command("只留这张", icon: "rectangle.on.rectangle.slash", enabled: book.visible.count > 1) { [weak self] in self?.hide(keeping: id) }
            menu.command("关闭便签", icon: "xmark") { [weak self] in self?.close(id) }
        } else {
            menu.command("打开便签", icon: "arrow.up.forward.app") { [weak self] in self?.open(id) }
        }
        menu.addItem(.separator())
        menu.command("移入废纸篓", icon: "trash", enabled: !note.isDraft) { [weak self] in self?.trash(id) }
        let origin = NSPoint(x: button.bounds.maxX - menu.size.width, y: button.isFlipped ? button.bounds.maxY + 4 : -4)
        menu.popUp(positioning: nil, at: origin, in: button)
    }

    func confirmErasure(_ id: UUID?) {
        let count = book.notes.values.filter { $0.status == .trash && (id == nil || id == $0.id) }.count
        guard count > 0 else { return }
        let alert = NSAlert()
        alert.messageText = id == nil ? "清空废纸篓中的 \(count) 张便签？" : "永久删除这 1 张便签？"
        alert.informativeText = "删除后将无法恢复。此操作不可撤销。"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "取消")
        let delete = alert.addButton(withTitle: id == nil ? "清空废纸篓" : "永久删除")
        delete.hasDestructiveAction = true
        // A camera-anchored list sits above the menu bar and normal modals.
        alert.window.level = .init(rawValue: max(NSWindow.Level.modalPanel.rawValue,
                                                  drawerPlacement.kind.sheetLevel.rawValue + 1))
        NSApp.activate()
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        erase(id)
    }

    func saveAs(_ id: UUID) {
        whenReady { [weak self] in
            guard let self, let note = self.book.notes[id] else { return }
            let panel = NSSavePanel()
            panel.title = "另存便签副本"
            panel.allowedContentTypes = [note.images.isEmpty ? .plainText : .rtfd]
            panel.nameFieldStringValue = NoteExport.filename(for: note) + "." + NoteExport.fileExtension(for: note)
            panel.level = .modalPanel
            NSApp.activate()
            guard panel.runModal() == .OK, let url = panel.url else { return }
            do {
                try NoteExport.writeCopy(note, to: url, overwrite: true)
                self.notice.show(note.images.isEmpty ? "已另存为文本文件" : "已另存为图文文件")
            } catch {
                let alert = NSAlert(error: error)
                alert.window.level = .modalPanel
                alert.runModal()
            }
        }
    }

    func exportAll() {
        whenReady { [weak self] in
            guard let self, self.save() else { return }
            let records = self.book.ordered.filter { !$0.isDraft && $0.status != .trash }
            guard !records.isEmpty else { return }
            self.export(records)
        }
    }

    private func export(_ notes: [Note]) {
        let panel = NSOpenPanel()
        panel.title = "导出 \(notes.count) 张便签"
        panel.prompt = "导出到此处"
        panel.message = "文字便签保存为 TXT，含图片的便签保存为 RTFD。跳过废纸篓，遇到同名文件会自动加序号。"
        panel.allowsMultipleSelection = false
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.level = .modalPanel
        NSApp.activate()
        guard panel.runModal() == .OK, let directory = panel.url else { return }
        let failed = NoteExport.write(notes, to: directory)
        if failed.isEmpty {
            notice.show("已导出 \(notes.count) 张便签", icon: "checkmark.circle", button: "在访达中显示") {
                NSWorkspace.shared.open(directory)
            }
        } else {
            let names = failed.prefix(6).map { String($0.title.prefix(45)) }.joined(separator: "\n")
            let alert = NSAlert()
            alert.messageText = "\(failed.count) 张便签导出失败"
            alert.informativeText = names + (failed.count > 6 ? "\n…" : "") + "\n\n请检查文件夹权限和剩余空间，再为失败的便签选择文件夹。"
            alert.addButton(withTitle: "重试")
            alert.addButton(withTitle: "取消")
            alert.window.level = .modalPanel
            if alert.runModal() == .alertFirstButtonReturn { export(failed) }
        }
    }
}

private struct NoticeView: View {
    var message: String
    var icon: String
    var button: String?
    var action: () -> Void
    @Environment(\.colorScheme) var scheme
    var body: some View {
        let colors = MinoColors(dark: scheme == .dark)
        let accent = Color(nsColor: colors.title)
        HStack(spacing: 9) {
            Image(systemName: icon).foregroundStyle(accent).font(.system(size: 14, weight: .medium))
            Text(message).font(.system(size: 13, weight: .medium))
            if let button {
                Button(action: action) {
                    Text(button).font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(accent).padding(.horizontal, 9).frame(height: 29)
                        .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(.plain)
            }
        }
        .padding(.leading, 15).padding(.trailing, button == nil ? 15 : 9)
        .frame(height: 45)
        .foregroundStyle(accent)
        .background(Color(nsColor: colors.panel), in: RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(.primary.opacity(0.09)))
        .fixedSize()
    }
}

@MainActor
final class Notice {
    private final class Host: NSHostingView<NoticeView> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
    private var panel: NSPanel?
    private var removal: DispatchWorkItem?
    var isVisible: Bool { panel?.isVisible == true }

    func dismiss() {
        removal?.cancel()
        removal = nil
        panel?.orderOut(nil)
        panel = nil
    }

    func show(_ message: String, icon: String = "checkmark.circle", button: String? = nil,
              seconds: Double = 3.2, action: @escaping () -> Void = {}) {
        dismiss()
        guard let area = Monitor.underPointer()?.area else { return }
        let host = Host(rootView: NoticeView(message: message, icon: icon, button: button) { [weak self] in
            self?.dismiss()
            action()
        })
        let size = host.fittingSize
        let frame = CGRect(x: round(area.midX - size.width / 2), y: area.minY + 24, width: size.width, height: size.height)
        let window = NSPanel(contentRect: frame, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.hidesOnDeactivate = false
        window.becomesKeyOnlyIfNeeded = true
        window.level = .init(rawValue: NSWindow.Level.floating.rawValue + 4)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.collectionBehavior = [.transient, .ignoresCycle]
        window.orderFrontRegardless()
        panel = window
        let job = DispatchWorkItem { [weak self] in self?.dismiss() }
        removal = job
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: job)
    }
}
