import AppKit

/// 読み取りスクロール（Web＋Claude Desktop）の実機側。受信（イベントタップ）は動作中だけ作り、送出は登録した窓が手前でポインタの下にあるときだけ行う。
final class WebScrollDesktop: WebScrollBackend {
    private static let axTimeout: Float = 0.3
    private let control: DesktopControl
    private let desk: WorkspaceDesktop
    private let queue = DispatchQueue(label: "local.minikvm.desk.webscroll", qos: .userInitiated)
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var onEvent: ((CGEvent) -> Bool)?
    private var onTrouble: (() -> Void)?
    private var panel: PadKeys.Panel?

    init(_ control: DesktopControl) {
        self.control = control
        desk = WorkspaceDesktop(control)
    }

    deinit { stopTap(); panel?.orderOut(nil) }

    // MARK: 時計

    func now() -> Double { ProcessInfo.processInfo.systemUptime }
    func soon(_ block: @escaping () -> Void) { DispatchQueue.main.async(execute: block) }
    func every(_ seconds: Double, _ block: @escaping () -> Void) -> () -> Void {
        let t = Timer(timeInterval: seconds, repeats: true) { _ in block() }
        RunLoop.main.add(t, forMode: .common)
        return { t.invalidate() }
    }

    // MARK: 対象の確認

    var isSmoothing: Bool { control.isSmoothing }
    func isConnected(_ display: WorkspaceDisplay) -> Bool { desk.isConnected(display) }

    func locate(_ kind: WorkspaceKind, _ app: WorkspaceApp, _ display: WorkspaceDisplay) -> (windowID: CGWindowID, frame: CGRect)? {
        guard let frame = desk.target(kind, on: display) else { return nil }
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let found = list.compactMap(DesktopControl.windowHit).filter { $0.pid == app.pid && DesktopControl.padEdgesMatch($0.frame, frame) }
        return found.count == 1 ? (found[0].windowID, frame) : nil
    }

    func frontPID() -> pid_t? { NSWorkspace.shared.frontmostApplication?.processIdentifier }
    func pointer() -> CGPoint? { CGEvent(source: nil)?.location }
    func hit(_ p: CGPoint) -> WebScrollHit? { control.hit(at: p) }
    func modifiersDown() -> Bool { !CGEventSource.flagsState(.combinedSessionState).intersection(DesktopControl.mods).isEmpty }

    func probe(_ t: WebScrollTarget, _ done: @escaping (WebScrollProbe) -> Void) {
        queue.async {
            let r = Self.check(t)
            DispatchQueue.main.async { done(r) }
        }
    }

    /// 対象アプリの応答を待つため、必ず別スレッドで呼ぶ。登録した窓の参照は待ち時間の設定を変えないよう比較だけに使う。
    private static func check(_ t: WebScrollTarget) -> WebScrollProbe {
        guard WorkspaceDesktop.processStart(t.app.pid) == t.app.started else { return .changed(.window) }
        let window = t.window.raw as! AXUIElement
        var owner: pid_t = 0
        guard AXUIElementGetPid(window, &owner) == .success, owner == t.app.pid else { return .changed(.window) }
        let info = (CGWindowListCopyWindowInfo(.optionIncludingWindow, t.windowID) as? [[String: Any]])?.first
        guard let info, info[kCGWindowIsOnscreen as String] as? Bool == true, let shown = DesktopControl.windowHit(info),
              shown.windowID == t.windowID, shown.pid == t.app.pid,
              DesktopControl.padEdgesMatch(shown.frame, t.frame) else { return .changed(.window) }

        let app = AXUIElementCreateApplication(t.app.pid)
        AXUIElementSetMessagingTimeout(app, axTimeout)
        var ref: CFTypeRef?
        switch AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &ref) {
        case .success: break
        case .noValue, .invalidUIElement: return .changed(.focus)
        default: return .unknown
        }
        guard let ref, CFGetTypeID(ref) == AXUIElementGetTypeID(), CFEqual(ref, window) else { return .changed(.focus) }
        let focused = ref as! AXUIElement
        AXUIElementSetMessagingTimeout(focused, axTimeout)
        var pr: CFTypeRef?, sr: CFTypeRef?
        guard AXUIElementCopyAttributeValue(focused, kAXPositionAttribute as CFString, &pr) == .success,
              AXUIElementCopyAttributeValue(focused, kAXSizeAttribute as CFString, &sr) == .success,
              let pr, let sr, CFGetTypeID(pr) == AXValueGetTypeID(), CFGetTypeID(sr) == AXValueGetTypeID() else { return .unknown }
        var p = CGPoint.zero, s = CGSize.zero
        guard AXValueGetValue(pr as! AXValue, .cgPoint, &p), AXValueGetValue(sr as! AXValue, .cgSize, &s) else { return .unknown }
        return DesktopControl.padEdgesMatch(CGRect(origin: p, size: s), t.frame) ? .ok : .changed(.window)
    }

    // MARK: 受信

    var tapEnabled: Bool { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

    func startTap(event: @escaping (CGEvent) -> Bool, trouble: @escaping () -> Void) -> Bool {
        stopTap()
        guard AXIsProcessTrusted() else { return false }
        guard let t = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: CGEventMask(1) << CGEventMask(CGEventType.scrollWheel.rawValue),
            callback: { _, type, event, info in
                guard let info else { return Unmanaged.passUnretained(event) }
                return Unmanaged<WebScrollDesktop>.fromOpaque(info).takeUnretainedValue().receive(type, event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        onEvent = event; onTrouble = trouble
        tap = t
        source = CFMachPortCreateRunLoopSource(nil, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        return true
    }

    func stopTap() {
        onEvent = nil; onTrouble = nil
        if let t = tap { CGEvent.tapEnable(tap: t, enable: false); CFMachPortInvalidate(t) }
        if let s = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes) }
        tap = nil; source = nil
    }

    private func receive(_ type: CGEventType, _ e: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(e)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            let trouble = onTrouble
            onEvent = nil  // 自動では再開しない
            DispatchQueue.main.async { trouble?() }
            return pass
        }
        guard type == .scrollWheel, onEvent?(e) == true else { return pass }
        return nil
    }

    // MARK: 送出

    /// 加速のかからないpx単位の信号。自分の印をつけ、受信側で必ず無視する。届け先の窓は書き込まず、窓サーバに決めさせる。
    static func event(_ pixels: Int, _ t: WebScrollTarget, _ p: CGPoint) -> CGEvent? {
        guard pixels != 0, let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                           wheel1: Int32(clamping: pixels), wheel2: 0, wheel3: 0),
              e.getIntegerValueField(.scrollWheelEventIsContinuous) == 1,
              e.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == Int64(pixels) else { return nil }
        e.location = p
        e.flags = []
        e.setIntegerValueField(.eventSourceUserData, value: DesktopControl.mark)
        return e
    }

    /// 通常のホイールと同じ経路へ流すため、宛先は窓サーバがポインタの位置で決める。
    /// 別の窓へ漏らさないよう、送る直前に対象をもう一度確かめ、1つでも違えば送らない（手前の窓は直近のprobeで確認済み）。
    func post(_ pixels: Int, to t: WebScrollTarget, at p: CGPoint) -> Bool {
        guard t.app.pid > 0, t.app.pid != getpid(), let e = Self.event(pixels, t, p),
              WorkspaceDesktop.processStart(t.app.pid) == t.app.started, t.covers(p, hit(p)),
              !modifiersDown(), frontPID() == t.app.pid, pointer() == p else { return false }
        e.post(tap: .cgSessionEventTap)
        return true
    }

    // MARK: 帯

    func showMarker(_ frame: CGRect, _ cells: [Int]) {
        let p = panel ?? PadKeys.makePanel(opaque: true)
        panel = p
        let swatch = PadKeys.Swatch()
        swatch.cells = cells
        p.setFrame(frame, display: false)
        p.contentView = swatch
        p.orderFrontRegardless()
    }

    func hideMarker() { panel?.orderOut(nil) }
}
