#if MINO_ORDER_TEST
import AppKit
import Metal

/// Optional, interactive-session regression. Only the two probe processes own
/// windows in the assertions. Mouse events stay in our test process.
private struct ProbeError: Error, CustomStringConvertible {
    let description: String
    init(_ detail: String) { description = detail }
}

@main
private enum OrderProbe {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let args = Array(CommandLine.arguments.dropFirst())
        do {
            switch args.first {
            case "cover": try runCover(Array(args.dropFirst()))
            case "open", "create", "drop": try verify(args[0])
            default: throw ProbeError("Use Scripts/test-order.sh")
            }
        } catch {
            fputs("FAIL window order: \(error)\n", stderr)
            exit(1)
        }
    }

    @MainActor private static func quiet(_ window: NSWindow) {
        // WindowServer must still list the window as onscreen.
        window.alphaValue = 0.009
        window.ignoresMouseEvents = true
        window.animationBehavior = .none
        window.hasShadow = false
        window.isRestorable = false
    }

    /// The helper is a separate AppKit application with one ordinary window.
    @MainActor private static func runCover(_ arguments: [String]) throws {
        let parts = arguments.compactMap { Double($0) }
        guard parts.count == 4 else { throw ProbeError("Invalid cover rectangle") }
        let frame = CGRect(x: parts[0], y: parts[1], width: parts[2], height: parts[3])
        let cover = NSWindow(contentRect: frame, styleMask: [.titled, .resizable, .closable],
                             backing: .buffered, defer: false)
        quiet(cover)
        cover.setFrame(frame, display: false)
        cover.level = .normal
        // The covering process only needs to obscure the notes. Leave the
        // user's active app alone and verify the order in WindowServer below.
        DispatchQueue.main.async {
            cover.orderFrontRegardless()
            FileHandle.standardOutput.write(Data(String(cover.windowNumber).utf8))
        }
        // Never leave a helper window behind if the test runner is interrupted.
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { exit(0) }
        NSApp.run()
    }

    private static func stack(coverPID: pid_t, numbers: Set<Int>) -> [Int] {
        let entries = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                  kCGNullWindowID) as? [[CFString: Any]] ?? []
        return entries.compactMap { item in
            guard let pid = item[kCGWindowOwnerPID] as? Int32, pid == getpid() || pid == coverPID,
                  let id = item[kCGWindowNumber] as? Int, numbers.contains(id) else { return nil }
            return id
        }
    }

    @MainActor private static func settle(_ seconds: Double) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
    }

    @MainActor private static func operate(_ panel: NSWindow, note: UUID, create: Bool, drop: NSPoint?) throws {
        func find(_ view: NSView) -> NSButton? {
            if let button = view as? NSButton {
                if create && button.accessibilityLabel() == "新建便签" { return button }
                if !create && button.identifier?.rawValue == "Mino.DrawerRow." + note.uuidString { return button }
            }
            for child in view.subviews {
                if let button = find(child) { return button }
            }
            return nil
        }
        guard let root = panel.contentView, let button = find(root), !button.visibleRect.isEmpty else {
            throw ProbeError("Missing sidebar control")
        }
        let down = button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
        let up = drop.map { panel.convertPoint(fromScreen: $0) } ?? down
        if let drop, panel.frame.contains(drop) { throw ProbeError("Drop point inside sidebar") }
        func mouse(_ type: NSEvent.EventType, _ location: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        // AppKit tracks the press synchronously. Queue the local release first,
        // then prepend the drag so that the row sees down, drag, up in order.
        NSApp.postEvent(mouse(.leftMouseUp, up), atStart: true)
        if drop != nil { NSApp.postEvent(mouse(.leftMouseDragged, up), atStart: true) }
        panel.sendEvent(mouse(.leftMouseDown, down))
    }

    @MainActor private static func verify(_ mode: String) throws {
        let create = mode == "create", drop = mode == "drop"
        guard let monitor = Monitor.underPointer() else { throw ProbeError("A macOS desktop is required") }
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("MinoOrder-\(UUID())")
        defer { try? FileManager.default.removeItem(at: scratch) }
        let file = scratch.appendingPathComponent("test.sqlite")
        let otherFrame = monitor.frame(for: nil, folded: false)
        let targetFrame = drop
            ? CGRect(x: monitor.area.minX.rounded() + 40, y: monitor.area.minY.rounded() + 40, width: 294, height: 214)
            : monitor.newFrame(avoiding: [(otherFrame, false)])
        let release = NSPoint(x: targetFrame.midX, y: targetFrame.midY)
        let other = Note(text: "Unselected", isDraft: false, placement: monitor.placement(otherFrame))
        let oldFrame = drop ? targetFrame.offsetBy(dx: 120, dy: 30) : targetFrame
        let saved = Note(text: "Selected", isFolded: drop, isDraft: false, status: drop ? .closed : .open,
                         placement: monitor.placement(oldFrame))
        var seed = Notebook(notes: [other.id: other])
        if !create { seed.notes[saved.id] = saved }
        try Database(file: file).save(seed)
        let workspace = Workspace(database: try Database(file: file))
        workspace.start()
        defer {
            workspace.notice.dismiss()
            for win in workspace.windows.values { win.orderOut(nil) }
        }
        for win in workspace.windows.values { quiet(win) }
        guard let unselected = workspace.windows[other.id] else { throw ProbeError("No unselected window") }
        workspace.hover = false
        workspace.attachDrawer()
        guard let drawer = workspace.drawer,
              let panel = NSApp.windows.first(where: { $0.title == "Mino · 便签" }) else {
            throw ProbeError("Missing test sidebar")
        }
        defer { drawer.hide() }
        NSApp.windows.first(where: { $0.frame.size == CGSize(width: 16, height: 96) })?.orderOut(nil)
        settle(0.04)

        let coverFrame = targetFrame.union(otherFrame)
        let child = Process()
        child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
            .deletingLastPathComponent().appendingPathComponent("Cover")
        child.arguments = ["cover"] + [coverFrame.minX, coverFrame.minY, coverFrame.width, coverFrame.height]
            .map { String(Double($0)) }
        let pipe = Pipe()
        child.standardOutput = pipe
        try child.run()
        defer {
            if child.isRunning { child.terminate() }
            child.waitUntilExit()
        }
        // Wait for the independent window to be ordered onscreen.
        let reader = pipe.fileHandleForReading
        var pending = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
        let timeout = Date(timeIntervalSinceNow: 2)
        while poll(&pending, 1, 0) == 0 && Date() < timeout { settle(0.01) }
        guard pending.revents & Int16(POLLIN) != 0 else { throw ProbeError("Helper did not respond") }
        let reply = String(decoding: reader.availableData, as: UTF8.self)
        guard let cover = Int(reply), cover > 0 else { throw ProbeError("Missing helper window number") }
        let pid = child.processIdentifier
        let initial = Set(workspace.windows.values.map(\.windowNumber)).union([cover])
        settle(0.025)
        let before = stack(coverPID: pid, numbers: initial)
        guard before.count == initial.count, before.first == cover else {
            throw ProbeError("Helper did not cover the initial notes")
        }

        drawer.showSearch()
        drawer.engage()
        panel.alphaValue = 0.009
        settle(0.08)
        guard panel.isKeyWindow, stack(coverPID: pid, numbers: initial).first == cover else {
            throw ProbeError("Sidebar key = \(panel.isKeyWindow), app active = \(NSApp.isActive), stack = \(stack(coverPID: pid, numbers: initial)), expected \(cover) first")
        }

        let previous = workspace.windows[saved.id]
        try operate(panel, note: saved.id, create: create, drop: drop ? release : nil)
        guard workspace.windows.count == 2,
              let target = workspace.windows.first(where: { $0.key != other.id })?.value else {
            throw ProbeError("Expected two note windows after " + mode)
        }
        quiet(target)
        guard target.frame.intersects(coverFrame) else { throw ProbeError("Target outside helper window") }
        if mode == "open" && target !== previous { throw ProbeError("Existing note was not reused") }
        let animated = drop && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && MTLCreateSystemDefaultDevice() != nil
        if drop {
            let record = workspace.database.notebook.notes[saved.id]
            guard previous == nil, workspace.windows[saved.id] === target, target.frame == targetFrame,
                  record?.status == .open, record?.isFolded == false,
                  record?.placement == monitor.placement(targetFrame) else {
                throw ProbeError("Closed note did not reopen and persist at the drop point")
            }
            if animated && target.contentView?.layer?.animation(forKey: "Mino.unfold.live") == nil {
                throw ProbeError("The actual drop did not start the paper animation")
            }
        }
        settle(drop ? PaperCrumple.duration + 0.1 : 0.35)
        guard !panel.isVisible else { throw ProbeError("Sidebar stayed open") }
        let expected = [target.windowNumber, cover, unselected.windowNumber]
        let observed = stack(coverPID: pid, numbers: Set(expected))
        guard observed == expected, target.level == .normal, unselected.level == .normal,
              target.isKeyWindow, target.firstResponder is NoteEditor else {
            throw ProbeError("Expected target > helper > unselected \(expected), observed \(observed). " +
                             "Key: \(target.isKeyWindow), editor: \(target.firstResponder is NoteEditor)")
        }
        if animated, let editor = target.firstResponder as? NoteEditor, let paper = target.contentView {
            guard paper.layer?.animation(forKey: "Mino.unfold.live") == nil else {
                throw ProbeError("The drop left the live sheet concealed")
            }
            target.unfoldAtDrop()
            editor.insertText("!", replacementRange: NSRange(location: 0, length: 0))
            guard editor.string == "!Selected", target.firstResponder === editor,
                  paper.layer?.animation(forKey: "Mino.unfold.live") == nil else {
                throw ProbeError("Typing during the drop should reveal the live sheet and retain the first character")
            }
            print("PASS drop presentation, cleanup and immediate typing")
        }
        print("PASS sidebar \(mode) raised only the target above the second app")
    }
}
#endif
