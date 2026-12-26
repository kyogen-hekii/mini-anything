import AppKit

/// ワークスペースの実機側。アクセシビリティで窓を操作し、固定のキーだけを対象プロセス（RexかChrome）へ送る。
final class WorkspaceDesktop: WorkspaceBackend {
    private static let modifiers: CGEventFlags = [.maskShift, .maskControl, .maskAlternate, .maskCommand]
    private let control: DesktopControl

    init(_ control: DesktopControl) { self.control = control }

    func unavailable() -> String? { AXIsProcessTrusted() ? nil : control.axGuide }

    // MARK: プロセス

    /// カーネルが記録したプロセス開始時刻（マイクロ秒）
    static func processStart(_ pid: pid_t) -> UInt64? {
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0, size > 0, info.kp_proc.p_pid == pid else { return nil }
        let t = info.kp_proc.p_un.__p_starttime
        return UInt64(t.tv_sec) * 1_000_000 + UInt64(t.tv_usec)
    }

    static func identify(_ app: NSRunningApplication) -> WorkspaceApp? {
        guard !app.isTerminated, app.activationPolicy == .regular, let started = processStart(app.processIdentifier),
              let id = app.bundleIdentifier, let name = app.localizedName,
              let bundle = app.bundleURL?.resolvingSymlinksInPath().path,
              let path = app.executableURL?.resolvingSymlinksInPath().path, path.hasPrefix(bundle + "/") else { return nil }
        return WorkspaceApp(pid: app.processIdentifier, started: started, bundleID: id, path: path, name: name)
    }

    private func running(_ app: WorkspaceApp) -> NSRunningApplication? {
        guard let r = NSRunningApplication(processIdentifier: app.pid), Self.identify(r) == app else { return nil }
        return r
    }

    private func focusedWindow(_ pid: pid_t) -> WorkspaceWindow? {
        let el = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(el, 1.0)
        guard let ref = control.attr(el, kAXFocusedWindowAttribute), CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
        AXUIElementSetMessagingTimeout(ref as! AXUIElement, 1.0)
        return WorkspaceWindow(raw: ref)
    }

    private func ax(_ w: WorkspaceWindow) -> AXUIElement { w.raw as! AXUIElement }

    // MARK: 状態

    func front() -> Result<(app: WorkspaceApp, window: WorkspaceWindow), WorkspaceFailure> {
        func no(_ m: String) -> Result<(app: WorkspaceApp, window: WorkspaceWindow), WorkspaceFailure> { .failure(WorkspaceFailure(message: m)) }
        guard let r = NSWorkspace.shared.frontmostApplication else { return no("前面のアプリが見つかりません。") }
        guard r.processIdentifier != getpid() else { return no("MiniKVM Desk自身は登録できません。Rex・Chrome・Claudeの窓を手前にしてください。") }
        let name = r.localizedName ?? "アプリ"
        guard let app = Self.identify(r) else { return no("\(name)のプロセスを確認できないため登録できません。") }
        guard let w = focusedWindow(app.pid) else { return no("\(name)の操作中のウインドウが見つかりません。") }
        return .success((app, w))
    }

    func isFront(_ app: WorkspaceApp, _ window: WorkspaceWindow) -> Bool {
        guard let r = NSWorkspace.shared.frontmostApplication, Self.identify(r) == app else { return false }
        return focusedWindow(app.pid) == window
    }

    func status(_ app: WorkspaceApp, _ window: WorkspaceWindow) -> WorkspaceStatus {
        guard running(app) != nil else { return .gone }
        var ref: CFTypeRef?
        switch AXUIElementCopyAttributeValue(ax(window), kAXRoleAttribute as CFString, &ref) {
        case .success: return .alive
        case .invalidUIElement: return .gone
        default: return .unresponsive
        }
    }

    func reject(_ window: WorkspaceWindow, _ name: String) -> String? {
        if let why = control.padReject(ax(window), name) { return why }
        guard control.padSettable(ax(window), kAXPositionAttribute), control.padSettable(ax(window), kAXSizeAttribute) else {
            return "\(name)のウインドウは位置や大きさを変更できません。"
        }
        return nil
    }

    func isMain(_ window: WorkspaceWindow) -> Bool { control.attr(ax(window), kAXMainAttribute) as? Bool == true }

    // MARK: 位置

    func frame(_ window: WorkspaceWindow) -> CGRect? { control.geometry(ax(window)) }

    func display(containing frame: CGRect) -> WorkspaceDisplay? {
        let frames = NSScreen.screens.map(\.frame)
        guard let top = frames.first?.maxY,
              let i = PadLayout.screenIndex(window: frame, frames: frames, primaryTop: top) else { return nil }
        return WorkspaceDisplay(frame: frames[i], primaryTop: top)
    }

    private func screen(_ d: WorkspaceDisplay) -> NSScreen? {
        guard NSScreen.screens.first?.frame.maxY == d.primaryTop else { return nil }
        return NSScreen.screens.first { $0.frame == d.frame }
    }

    func isConnected(_ display: WorkspaceDisplay) -> Bool { screen(display) != nil }

    func target(_ kind: WorkspaceKind, on display: WorkspaceDisplay) -> CGRect? {
        guard let s = screen(display), let local = DesktopControl.padTarget(kind.layout) else { return nil }
        return PadLayout.target(local: local, screen: s.frame, visible: s.visibleFrame, primaryTop: display.primaryTop)
    }

    func matches(_ window: WorkspaceWindow, _ frame: CGRect) -> Bool {
        control.geometry(ax(window)).map { DesktopControl.padEdgesMatch($0, frame) } ?? false
    }

    func move(_ window: WorkspaceWindow, to frame: CGRect) -> Bool {
        _ = control.place(ax(window), frame)
        for _ in 0..<5 {  // 反映が遅れるアプリを最大0.1秒待つ
            if matches(window, frame) { return true }
            usleep(20_000)
        }
        return matches(window, frame)
    }

    /// 別のデスクトップにある窓を成功と扱わないため、現在表示中の窓一覧でも確かめる。
    func isOnScreen(_ app: WorkspaceApp, _ frame: CGRect) -> Bool {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.contains { w in
            guard w[kCGWindowOwnerPID as String] as? pid_t == app.pid, w[kCGWindowLayer as String] as? Int == 0,
                  let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b as CFDictionary) else { return false }
            return DesktopControl.padEdgesMatch(r, frame)
        }
    }

    // MARK: 前面

    func activate(_ app: WorkspaceApp, _ window: WorkspaceWindow) {
        guard let r = running(app) else { return }
        if r.isHidden { _ = r.unhide() }
        let el = AXUIElementCreateApplication(app.pid)
        AXUIElementSetMessagingTimeout(el, 1.0)
        _ = AXUIElementSetAttributeValue(ax(window), kAXMainAttribute as CFString, kCFBooleanTrue)
        _ = AXUIElementPerformAction(ax(window), kAXRaiseAction as CFString)
        _ = AXUIElementSetAttributeValue(el, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        _ = r.activate(options: .activateIgnoringOtherApps)
    }

    func captureFocus(before app: WorkspaceApp) -> () -> Void {
        let wasHidden = running(app)?.isHidden ?? false
        let previous = NSWorkspace.shared.frontmostApplication
        let own = previous?.processIdentifier == getpid()
        let last = own ? nil : try? front().get()
        return { [weak self] in
            // 利用者がすでに別のアプリへ移っていれば触らない
            guard let self, NSWorkspace.shared.frontmostApplication?.processIdentifier == app.pid else { return }
            if wasHidden { _ = self.running(app)?.hide() }
            if own { NSApp.activate(ignoringOtherApps: true) }
            else if let last { self.activate(last.app, last.window) }
            else { _ = previous?.activate(options: .activateIgnoringOtherApps) }
        }
    }

    func adoptLegacy(_ window: WorkspaceWindow, current: CGRect) -> CGRect? { control.releaseSaved(ax(window), current: current) }

    // MARK: キー

    func keysReleased(_ trigger: UInt16) -> Bool {
        CGEventSource.flagsState(.hidSystemState).intersection(Self.modifiers).isEmpty
            && CGEventSource.flagsState(.combinedSessionState).intersection(Self.modifiers).isEmpty
            && !CGEventSource.keyState(.hidSystemState, key: trigger)
    }

    static func events(_ stroke: WorkspaceStroke) -> (down: CGEvent, up: CGEvent)? {
        let source = CGEventSource(stateID: .privateState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: stroke.keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: stroke.keyCode, keyDown: false) else { return nil }
        down.flags = stroke.flags
        up.flags = stroke.flags
        return (down, up)
    }

    /// Claudeにはどのキーも送らない（エンジン側の確認に加えて実機側でも止める）
    static func mayPost(to app: WorkspaceApp) -> Bool { app.bundleID != WorkspaceKind.claudeBundleID }

    func post(_ stroke: WorkspaceStroke, to app: WorkspaceApp) -> Bool {
        guard Self.mayPost(to: app), let e = Self.events(stroke) else { return false }
        e.down.postToPid(app.pid)
        e.up.postToPid(app.pid)
        return true
    }

    func now() -> Double { ProcessInfo.processInfo.systemUptime }
    func after(_ seconds: Double, _ block: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: block)
    }
}
