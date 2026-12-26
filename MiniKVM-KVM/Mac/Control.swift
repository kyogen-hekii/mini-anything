import AppKit
import CoreGraphics

final class DesktopControl {
    private struct Saved { let win: AXUIElement; let pid: pid_t; let rect: CGRect; var placed: CGRect }
    private var saved: Saved?
    private(set) var padDisplay: CGRect?
    private var padOriginScreen: CGRect?
    /// ワークスペース登録中の窓か。二重に位置を記録しないため、単独配置の対象から外す
    var isWorkspaceWindow: ((AXUIElement) -> Bool)?
    private static let workspaceGuide = "ワークスペースに登録中の窓です。Rex／Web／Claudeの切替を使うか、⌃⌥⇧6で元に戻してから使ってください。"
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var timer: Timer?
    private var targetPID: pid_t = 0
    private var step = 40
    private var smoother = Smoother()
    /// Deskが作ったスクロール信号の印。平滑化とWebスクロールのどちらも、この印の信号には触れない
    static let mark: Int64 = 0x4D4B5644
    static let mods: CGEventFlags = [.maskShift, .maskControl, .maskAlternate, .maskCommand, .maskSecondaryFn]
    private weak var ownWin: NSWindow?
    private var ownRect = NSRect.zero
    private var received = 0
    private var emitted = 0
    private var lastInfo = ""
    var onWheelInfo: ((String) -> Void)?
    var isSmoothing: Bool { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }
    let axGuide = "アクセシビリティの許可が必要です。システム設定 > プライバシーとセキュリティ > アクセシビリティで MiniKVM Desk をオンにしてから、もう一度押してください。"

    init() {}
    deinit { stopTap() }

    // MARK: 左寄せ

    func fit(_ app: NSRunningApplication) -> String {
        let name = app.localizedName ?? "アプリ"
        guard !app.isTerminated else { return "\(name)は終了しています。一覧を更新してください。" }
        let screens = NSScreen.screens
        guard screens.count == 1, let screen = screens.first else { return "画面が1枚のときだけ左半分に配置できます。" }
        if app.processIdentifier == getpid() { return fitOwn(screen, name) }
        guard AXIsProcessTrusted() else { return axGuide }
        let appEl = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(appEl, 1.0)
        guard let win = frontWindow(appEl) else { return "\(name)の標準ウインドウが見つかりません。" }
        AXUIElementSetMessagingTimeout(win, 1.0)
        if isWorkspaceWindow?(win) == true { return Self.workspaceGuide }
        if attr(win, "AXFullScreen") as? Bool == true { return "フルスクリーンのウインドウは配置できません。" }
        guard let old = geometry(win) else { return "\(name)のウインドウ位置を取得できません。" }
        let f = screen.frame, v = screen.visibleFrame
        let target = CGRect(x: v.minX, y: f.maxY - v.maxY, width: floor(f.midX - v.minX), height: v.height)
        _ = place(win, target)
        guard let now = geometry(win), target.insetBy(dx: -2, dy: -2).contains(now) else {
            _ = place(win, old)
            return "\(name)のウインドウを左半分に収められなかったため、元に戻しました。"
        }
        if let s = saved, s.pid == app.processIdentifier, CFEqual(s.win, win) { saved?.placed = now } else {
            padOriginScreen = nil
            saved = Saved(win: win, pid: app.processIdentifier, rect: old, placed: now)
        }
        ownWin = nil
        _ = AXUIElementPerformAction(win, kAXRaiseAction as CFString)
        _ = app.activate(options: [])
        return "\(name)のウインドウを左半分に配置しました。「元に戻す」で戻せます。"
    }

    func restore() -> String {
        if let w = ownWin {
            ownWin = nil
            guard w.isVisible || w.isMiniaturized else { return "元に戻せませんでした。ウインドウが閉じられた可能性があります。" }
            w.setFrame(ownRect, display: true)
            return "元の位置と大きさに戻しました。"
        }
        guard let s = saved else { return "戻す配置はありません。" }
        guard AXIsProcessTrusted() else { return axGuide }
        saved = nil
        guard NSRunningApplication(processIdentifier: s.pid) != nil else { return "元のアプリは終了しています。" }
        AXUIElementSetMessagingTimeout(s.win, 1.0)
        return place(s.win, s.rect) ? "元の位置と大きさに戻しました。" : "元に戻せませんでした。ウインドウが閉じられた可能性があります。"
    }

    /// ワークスペース登録へ記録を引き継ぐ。配置したままなら配置前の位置を返し、その後動かされていれば今の位置を元とするためnil
    func releaseSaved(_ win: AXUIElement, current: CGRect) -> CGRect? {
        guard let s = saved, CFEqual(s.win, win) else { return nil }
        saved = nil
        padOriginScreen = nil
        return Self.padEdgesMatch(current, s.placed) ? s.rect : nil
    }

    private func fitOwn(_ screen: NSScreen, _ name: String) -> String {
        guard let w = NSApp.mainWindow ?? NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) else { return "\(name)のウインドウが見つかりません。" }
        if w.styleMask.contains(.fullScreen) { return "フルスクリーンのウインドウは配置できません。" }
        let f = screen.frame, v = screen.visibleFrame, old = w.frame
        let target = NSRect(x: v.minX, y: v.minY, width: floor(f.midX - v.minX), height: v.height)
        w.setFrame(target, display: true)
        guard target.insetBy(dx: -2, dy: -2).contains(w.frame) else {
            w.setFrame(old, display: true)
            return "\(name)のウインドウを左半分に収められなかったため、元に戻しました。"
        }
        if ownWin !== w { ownWin = w; ownRect = old }
        saved = nil
        return "\(name)のウインドウを左半分に配置しました。「元に戻す」で戻せます。"
    }

    func attr(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
        var ref: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, name as CFString, &ref) == .success ? ref : nil
    }

    private func frontWindow(_ appEl: AXUIElement) -> AXUIElement? {
        guard let wins = attr(appEl, kAXWindowsAttribute) as? [AXUIElement] else { return nil }
        return wins.first {
            attr($0, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole
                && attr($0, kAXMinimizedAttribute) as? Bool != true
        }
    }

    func geometry(_ w: AXUIElement) -> CGRect? {
        guard let pr = attr(w, kAXPositionAttribute), let sr = attr(w, kAXSizeAttribute),
              CFGetTypeID(pr) == AXValueGetTypeID(), CFGetTypeID(sr) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        guard AXValueGetValue(pr as! AXValue, .cgPoint, &p), AXValueGetValue(sr as! AXValue, .cgSize, &s) else { return nil }
        return CGRect(origin: p, size: s)
    }

    func place(_ w: AXUIElement, _ r: CGRect) -> Bool {
        var p = r.origin, s = r.size
        guard let pv = AXValueCreate(.cgPoint, &p), let sv = AXValueCreate(.cgSize, &s) else { return false }
        _ = AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, sv)
        let moved = AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, pv) == .success
        let sized = AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, sv) == .success
        return moved && sized
    }

    // MARK: スクロール平滑化

    func smooth(_ app: NSRunningApplication?, pixels: Int) -> String {
        guard let app else { stopTap(); return "スクロールの平滑化を解除しました。" }
        let name = app.localizedName ?? "アプリ"
        guard !app.isTerminated else { return "\(name)は終了しています。一覧を更新してください。" }
        guard AXIsProcessTrusted() else { return axGuide }
        if tap == nil {
            let mask = CGEventMask(1) << CGEventMask(CGEventType.scrollWheel.rawValue)
            guard let t = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                eventsOfInterest: mask,
                callback: { _, type, event, info in
                    guard let info else { return Unmanaged.passUnretained(event) }
                    return Unmanaged<DesktopControl>.fromOpaque(info).takeUnretainedValue().handle(type, event)
                },
                userInfo: Unmanaged.passUnretained(self).toOpaque())
            else { return "スクロールの調整を開始できません。アクセシビリティで MiniKVM Desk を許可してください。" }
            tap = t
            let src = CFMachPortCreateRunLoopSource(nil, t, 0)
            source = src
            CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
            CGEvent.tapEnable(tap: t, enable: true)
        }
        if app.processIdentifier != targetPID { discard(); lastInfo = "" }
        targetPID = app.processIdentifier
        step = max(1, min(pixels, 200))
        return "\(name)が前面でポインタが上にあるとき、縦ホイール1目盛りを\(step)pxで滑らかにします。"
    }

    private func handle(_ type: CGEventType, _ e: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(e)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            discard()
            if let t = tap { CGEvent.tapEnable(tap: t, enable: true) }
            if !isSmoothing { DispatchQueue.main.async { [weak self] in self?.stopTap(); self?.onWheelInfo?("停止") } }
            return pass
        }
        guard type == .scrollWheel, targetPID != 0, targetPID != getpid(),
              e.getIntegerValueField(.eventSourceUserData) != Self.mark else { return pass }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == targetPID else { discard(); return pass }
        switch Self.kind(e) {
        case .mods: discard(); return pass
        case .continuous: discard(); report("連続"); return pass
        case .skip, .step: break
        }
        guard ownerPID(at: e.location) == targetPID else { discard(); report("対象外"); return pass }
        let dy = Self.wheelStep(e)
        guard dy != 0 else { return pass }
        received += 1
        smoother.push(dy * step)
        startTimer()
        return nil
    }

    private func ownerPID(at p: CGPoint) -> pid_t? { hit(at: p)?.pid }

    /// ポインタの真下の実窓。窓サーバへの問い合わせだけで、対象アプリの応答は待たない
    func hit(at p: CGPoint) -> WebScrollHit? {
        // CG(主画面左上原点)→Cocoa(主画面左下原点)。窓サーバのヒットテストでクリック透過overlayを除外し、通常層の実窓だけ採用
        guard let scr = NSScreen.screens.first else { return nil }
        let num = NSWindow.windowNumber(at: NSPoint(x: p.x, y: scr.frame.maxY - p.y), belowWindowWithWindowNumber: 0)
        guard num > 0,
              let w = (CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(clamping: num)) as? [[String: Any]])?.first,
              let h = Self.windowHit(w), h.frame.contains(p) else { return nil }
        return h
    }

    /// 窓一覧の1件から、通常層の見えている窓だけを取り出す
    static func windowHit(_ w: [String: Any]) -> WebScrollHit? {
        guard w[kCGWindowLayer as String] as? Int == 0,
              let a = w[kCGWindowAlpha as String] as? Double, a > 0.05,
              let id = w[kCGWindowNumber as String] as? Int, id > 0,
              let b = w[kCGWindowBounds as String] as? NSDictionary,
              let r = CGRect(dictionaryRepresentation: b as CFDictionary),
              let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid > 0 else { return nil }
        return WebScrollHit(windowID: CGWindowID(clamping: id), pid: pid, frame: r)
    }

    private enum Kind { case step(Int), skip, mods, continuous }

    /// 縦ホイール1信号を符号つき1段へ正規化。対象外は0。
    static func wheelStep(_ event: CGEvent) -> Int {
        if case .step(let s) = kind(event) { return s }
        return 0
    }

    private static func kind(_ e: CGEvent) -> Kind {
        guard e.type == .scrollWheel, e.getIntegerValueField(.eventSourceUserData) != mark else { return .skip }
        guard e.flags.intersection(mods).isEmpty else { return .mods }
        guard e.getIntegerValueField(.scrollWheelEventScrollPhase) == 0,
              e.getIntegerValueField(.scrollWheelEventMomentumPhase) == 0 else { return .continuous }
        guard e.getIntegerValueField(.scrollWheelEventDeltaAxis2) == 0,
              e.getIntegerValueField(.scrollWheelEventPointDeltaAxis2) == 0 else { return .skip }
        let v = e.getIntegerValueField(.scrollWheelEventDeltaAxis1)
        if e.getIntegerValueField(.scrollWheelEventIsContinuous) != 0 {
            let f = e.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
            guard v != 0, f != 0, f == f.rounded(), (f > 0) == (v > 0) else { return .continuous }
        }
        return v > 0 ? .step(1) : v < 0 ? .step(-1) : .skip
    }

    private func report(_ s: String) {
        guard s != lastInfo, targetPID != 0,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == targetPID else { return }
        lastInfo = s
        DispatchQueue.main.async { [weak self] in self?.onWheelInfo?(s) }
    }

    private func startTimer() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        guard targetPID != 0,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == targetPID,
              CGEventSource.flagsState(.combinedSessionState).intersection(Self.mods).isEmpty,
              let loc = CGEvent(source: nil)?.location,
              ownerPID(at: loc) == targetPID else { discard(); return }
        let d = smoother.tick()
        if d != 0, let ev = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                    wheel1: Int32(clamping: d), wheel2: 0, wheel3: 0) {
            ev.location = loc
            ev.flags = []
            ev.setIntegerValueField(.eventSourceUserData, value: Self.mark)
            ev.post(tap: .cgSessionEventTap)
            emitted += 1
        }
        if smoother.pending == 0 {
            timer?.invalidate(); timer = nil
            if received > 0 { report("変換 \(received)/\(emitted)") }
            received = 0; emitted = 0
        }
    }

    private func discard() {
        smoother.reset()
        received = 0
        emitted = 0
        timer?.invalidate()
        timer = nil
    }

    private func stopTap() {
        discard()
        targetPID = 0
        lastInfo = ""
        if let t = tap { CGEvent.tapEnable(tap: t, enable: false); CFMachPortInvalidate(t) }
        if let s = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes) }
        tap = nil
        source = nil
    }
}

// MARK: iPad配置

extension DesktopControl {
    static let padChromeIDs: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.canary", "com.google.Chrome.dev",
    ]
    private static let padTolerance: CGFloat = 2

    static func padTarget(_ command: Int) -> CGRect? {
        switch command {
        case 1: return CGRect(x: 819, y: 32, width: 922, height: 1404)
        case 2: return CGRect(x: 758, y: 32, width: 1044, height: 1404)
        default: return nil
        }
    }

    static func padEdgesMatch(_ actual: CGRect, _ target: CGRect) -> Bool {
        abs(actual.minX - target.minX) <= padTolerance
            && abs(actual.minY - target.minY) <= padTolerance
            && abs(actual.maxX - target.maxX) <= padTolerance
            && abs(actual.maxY - target.maxY) <= padTolerance
    }

    static func padVisibleAX(frame f: CGRect, visible v: CGRect) -> CGRect {
        CGRect(x: v.minX, y: f.maxY - v.maxY, width: v.width, height: v.height)
    }

    func arrangePad(_ command: Int) -> (Bool, String) {
        guard command == 3 || DesktopControl.padTarget(command) != nil else { return (false, "不明な操作です。") }
        let screens = NSScreen.screens
        padDisplay = nil
        guard let primaryTop = screens.first?.frame.maxY else { return (false, "画面が見つかりません。") }
        if command == 3, saved == nil { return (false, "戻す配置はありません。") }
        guard AXIsProcessTrusted() else { return (false, axGuide) }
        guard let app = NSWorkspace.shared.frontmostApplication, !app.isTerminated else {
            return (false, "前面のアプリが見つかりません。")
        }
        let pid = app.processIdentifier
        let name = app.localizedName ?? "アプリ"
        guard pid != getpid() else {
            return (false, "MiniKVM Desk自身のウインドウは配置できません。対象のアプリを前面にしてから押してください。")
        }
        guard app.activationPolicy == .regular else { return (false, "\(name)は通常のアプリではないため配置できません。") }
        let appEl = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appEl, 1.0)
        guard let ref = attr(appEl, kAXFocusedWindowAttribute), CFGetTypeID(ref) == AXUIElementGetTypeID() else {
            return (false, "\(name)の操作中のウインドウが見つかりません。")
        }
        let win = ref as! AXUIElement
        AXUIElementSetMessagingTimeout(win, 1.0)
        if isWorkspaceWindow?(win) == true { return (false, Self.workspaceGuide) }
        guard let old = geometry(win) else { return (false, "ウインドウ位置を取得できません。") }
        guard let index = PadLayout.screenIndex(window: old, frames: screens.map({ $0.frame }), primaryTop: primaryTop) else {
            return (false, "対象の窓の半分より多くを2560×1440ポイントの画面内に置いてください。")
        }
        let screen = screens[index]
        padDisplay = screen.frame
        if command == 3 {
            guard padOriginScreen == screen.frame else { return (false, "元の画面で配置した窓を選んでください。") }
            return restorePad(win, pid, name)
        }
        if command == 1, !DesktopControl.padChromeIDs.contains(app.bundleIdentifier ?? "") {
            return (false, "Artifact配置はGoogle Chrome(Beta/Canary/Dev含む)の通常ウインドウだけに使えます。")
        }
        if let why = padReject(win, name) { return (false, why) }
        guard let local = DesktopControl.padTarget(command),
              let target = PadLayout.target(local: local, screen: screen.frame, visible: screen.visibleFrame, primaryTop: primaryTop) else {
            return (false, "Dockやメニューバーと重なり表示領域に収まらないため配置できません。")
        }
        guard padSettable(win, kAXPositionAttribute), padSettable(win, kAXSizeAttribute) else {
            return (false, "\(name)のウインドウは位置や大きさを変更できません。")
        }
        _ = place(win, target)
        guard let now = geometry(win), DesktopControl.padEdgesMatch(now, target) else {
            _ = place(win, old)
            return (false, "\(name)のウインドウを指定の位置と大きさにできなかったため、元に戻しました。")
        }
        if let s = saved, s.pid == pid, CFEqual(s.win, win), padOriginScreen == screen.frame { saved?.placed = now } else {
            padOriginScreen = screen.frame
            saved = Saved(win: win, pid: pid, rect: old, placed: now)
        }
        ownWin = nil
        return (true, command == 1
            ? "\(name)のウインドウをArtifact表示用に配置しました。"
            : "\(name)のウインドウをiPad表示用に配置しました。")
    }

    private func restorePad(_ win: AXUIElement, _ pid: pid_t, _ name: String) -> (Bool, String) {
        guard let s = saved else { return (false, "戻す配置はありません。") }
        guard s.pid == pid, CFEqual(s.win, win) else {
            return (false, "配置したウインドウを前面にしてから押してください。")
        }
        if let why = padReject(win, name) { return (false, why) }
        _ = place(win, s.rect)
        guard let now = geometry(win), DesktopControl.padEdgesMatch(now, s.rect) else {
            return (false, "\(name)のウインドウを元に戻せませんでした。もう一度押してください。")
        }
        saved = nil
        return (true, "\(name)のウインドウを元の位置と大きさに戻しました。")
    }

    func padReject(_ win: AXUIElement, _ name: String) -> String? {
        guard attr(win, kAXRoleAttribute) as? String == kAXWindowRole,
              attr(win, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole else {
            return "\(name)の標準ウインドウではないため配置できません。"
        }
        if attr(win, kAXMinimizedAttribute) as? Bool == true { return "最小化されたウインドウは配置できません。" }
        if attr(win, "AXFullScreen") as? Bool == true { return "フルスクリーンのウインドウは配置できません。" }
        if attr(win, kAXModalAttribute) as? Bool == true { return "モーダルなウインドウは配置できません。" }
        if let kids = attr(win, kAXChildrenAttribute) as? [AXUIElement],
           kids.contains(where: {
               AXUIElementSetMessagingTimeout($0, 1.0)
               return attr($0, kAXRoleAttribute) as? String == kAXSheetRole
           }) {
            return "\(name)のシートやダイアログを閉じてから押してください。"
        }
        return nil
    }

    func padSettable(_ w: AXUIElement, _ name: String) -> Bool {
        var ok: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(w, name as CFString, &ok) == .success && ok.boolValue
    }
}
