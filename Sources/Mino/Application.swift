import AppKit

#if !MINO_TEST
@main
enum MinoApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
#endif

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var workspace: Workspace?
    private var preferences: PreferencesController?
    private var status: NSStatusItem?
    private var lockFile: Int32 = -1

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
        NSApp.mainMenu = editMenu()
        guard let database = loadDatabase() else { NSApp.terminate(nil); return }
        let workspace = Workspace(database: database)
        self.workspace = workspace
        preferences = PreferencesController(
            onNew: { [weak workspace] in workspace?.create() },
            onSearch: { [weak workspace] in workspace?.drawer?.showSearch() },
            onChange: { [weak self] in self?.preferencesChanged() }
        )
        workspace.settings = { [weak self] in self?.showPreferences() }
        workspace.onDrawerMoved = { [weak self] in self?.preferences?.placement = $0 }
        preferencesChanged()
        PaperCrumple.prewarm()
        workspace.attachDrawer()
        installMenu()
        workspace.start()
        if let updates = preferences?.updates {
            updates.onAvailabilityChanged = { [weak workspace] in workspace?.drawer?.setUpdateAvailable($0) }
            updates.onReminder = { [weak workspace, weak updates] version in
                guard let notice = workspace?.notice, !notice.isVisible else { return false }
                notice.show("发现新版本 Mino \(version)", icon: "arrow.down.circle", button: "查看更新", seconds: 8) {
                    updates?.checkForUpdates()
                }
                return notice.isVisible
            }
            updates.start()
        }
        if let message = preferences?.startupWarning {
            workspace.notice.show(message, icon: "keyboard", button: "设置", seconds: 7) { [weak self] in self?.showPreferences() }
        }
    }

    private func loadDatabase() -> Database? {
        let url = Database.defaultURL
        var recovery: URL?
        while true {
            do {
                // Launch Services normally routes reopens to us. Also protect the
                // database if a second executable is invoked from Terminal.
                if lockFile < 0 {
                    let folder = url.deletingLastPathComponent()
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                            attributes: [.posixPermissions: 0o700])
                    lockFile = Darwin.open(folder.appendingPathComponent("Session.lock").path, O_CREAT | O_RDWR, 0o600)
                    guard lockFile >= 0 else { throw DatabaseError.failure("无法写入应用数据文件夹。") }
                    if flock(lockFile, LOCK_EX | LOCK_NB) != 0 {
                        let busy = errno == EWOULDBLOCK
                        Darwin.close(lockFile)
                        lockFile = -1
                        if busy { return nil }
                        throw DatabaseError.failure("无法锁定本地数据库。")
                    }
                }
                return try Database(file: url)
            } catch {
                if recovery == nil { recovery = Database.recoveryCopy(of: url) }
                NSApp.activate()
                let alert = NSAlert()
                alert.alertStyle = .critical
                alert.messageText = "无法读取便签"
                let info = recovery.map { "已在数据文件夹中保留恢复副本「\($0.lastPathComponent)」。" } ?? "请检查读写权限和磁盘空间。"
                alert.informativeText = error.localizedDescription + "\n" + info
                alert.addButton(withTitle: "重试")
                alert.addButton(withTitle: "查看数据位置")
                alert.addButton(withTitle: "退出")
                switch alert.runModal() {
                case .alertFirstButtonReturn: continue
                case .alertSecondButtonReturn:
                    NSWorkspace.shared.activateFileViewerSelecting([recovery ?? url])
                default: return nil
                }
            }
        }
    }

    private func preferencesChanged() {
        guard let workspace, let preferences else { return }
        workspace.drawerPlacement = preferences.placement
        workspace.typography = preferences.typography
        workspace.catStyle = preferences.catStyle
        workspace.hover = preferences.hover
        workspace.refreshList()
    }

    @objc private func showPreferences() {
        workspace?.drawer?.hide()
        preferences?.show()
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        workspace?.screensChanged()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        workspace?.drawer?.showSearch()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        workspace?.shouldTerminate() ?? .terminateNow
    }

    private func installMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let mark = NSImage(systemSymbolName: "square.on.square", accessibilityDescription: "Mino 便签")?
            .withSymbolConfiguration(.init(pointSize: 15, weight: .medium))
        mark?.isTemplate = true
        item.button?.image = mark
        item.button?.toolTip = "Mino 便签"
        item.button?.setAccessibilityLabel("Mino 便签菜单")
        let menu = NSMenu(title: "Mino")
        menu.autoenablesItems = false
        menu.delegate = self
        item.menu = menu
        status = item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard let space = workspace, let prefs = preferences else { return }
        menu.removeAllItems()
        menu.addItem(.sectionHeader(title: "Mino"))
        func shortcut(_ name: String, _ key: String, _ icon: String, command: @escaping () -> Void) {
            let item = menu.command(name, icon: icon, perform: command)
            if !key.isEmpty {
                let label = NSMutableAttributedString(string: name + "     ")
                label.append(NSAttributedString(string: key, attributes: [.foregroundColor: NSColor.secondaryLabelColor,
                                                                         .font: NSFont.systemFont(ofSize: 12)]))
                item.attributedTitle = label
            }
        }
        shortcut("新建便签", prefs.newLabel, "square.and.pencil") { [weak space] in space?.create() }
        shortcut("搜索便签", prefs.searchLabel, "magnifyingglass") { [weak space] in space?.drawer?.showSearch() }
        menu.addItem(.separator())
        let any = !space.book.visible.isEmpty
        menu.command("全部暂藏", icon: "eye.slash", enabled: any) { [weak space] in space?.hide() }
        let count = space.book.hiddenCount
        if count > 0 {
            menu.command("恢复 \(count) 张便签", icon: "eye") { [weak space] in space?.restoreAll() }
        }
        menu.command("移回当前屏", icon: "display", enabled: any) { [weak space] in space?.gather() }
        menu.addItem(.separator())
        let exportable = space.book.notes.values.contains { !$0.isDraft && $0.status != .trash }
        menu.command("导出全部便签…", icon: "square.and.arrow.up", enabled: exportable) { [weak space] in space?.exportAll() }
        menu.command("设置…", icon: "gearshape") { [weak self] in self?.showPreferences() }.keyEquivalent = ","
        let updates = prefs.updates
        let title = updates.availableVersion.map { "更新至 Mino \($0)…" } ?? "检查更新…"
        menu.command(title, icon: "arrow.down.circle", enabled: updates.canCheck) { [weak updates] in
            updates?.checkForUpdates()
        }
        menu.addItem(.separator())
        menu.command("退出 Mino") { NSApp.terminate(nil) }.keyEquivalent = "q"
    }

    private func editMenu() -> NSMenu {
        let bar = NSMenu()
        let app = NSMenu(title: "Mino")
        let parent = bar.addItem(withTitle: "Mino", action: nil, keyEquivalent: "")
        parent.submenu = app
        app.addItem(withTitle: "设置…", action: #selector(showPreferences), keyEquivalent: ",").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "退出 Mino", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let file = NSMenu(title: "文件")
        bar.addItem(withTitle: "文件", action: nil, keyEquivalent: "").submenu = file
        file.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let edit = NSMenu(title: "编辑")
        bar.addItem(withTitle: "编辑", action: nil, keyEquivalent: "").submenu = edit
        edit.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        return bar
    }
}
