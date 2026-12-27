import AppKit

final class MKReceiveWindow: NSWindow {
    var intercept: ((NSEvent) -> Bool)?
    override func sendEvent(_ e: NSEvent) {
        if let f = intercept, f(e) { return }
        super.sendEvent(e)
    }
}

final class MKDeskDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    static let keys: Set<UInt16> = [12, 0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46, 45, 31, 35, 15]
    let win = MKReceiveWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 880), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
    let runner = ClaudeRunner()
    let control = DesktopControl()
    let pad = PadKeys()  // iPad配置（⌃⌥⇧7/8/9）
    var padOn = false, padBusy = false
    let wsKeys = PadKeys(.workspace)  // ワークスペース（⌃⌥⇧0〜6/J/K/U、任意。2.1のT/Y/Hは機能ごとに任意）
    lazy var workspace = WorkspaceEngine(WorkspaceDesktop(control))
    var wsOn = false
    let wsInfo = NSTextField(wrappingLabelWithString: "")
    var wsDetail: [NSView] = []
    lazy var webScroll = WebScrollSession(WebScrollDesktop(control))  // 2.2でWeb、2.3でClaude（任意・起動時は必ずオフ）
    let webInfo = NSTextField(wrappingLabelWithString: "")
    let padInfo = NSTextField(wrappingLabelWithString: "")
    var dec = FrameDecoder()
    var rx = false, rxKeys = 0, rxStart = 0.0, rxLast = 0.0
    var rxTimer: Timer?
    var running = false, smoothOn = false, gen = 0
    var localOn = false, wSent = 0, wDrawn = 0
    var smoother = Smoother()
    weak var wheelSV: NSScrollView?
    var wheelTimer: Timer?
    let wheelInfo = NSTextField(labelWithString: "")
    var fontSize: CGFloat = 22
    var apps: [NSRunningApplication] = []
    let draftSV = NSTextView.scrollableTextView()
    let respSV = NSTextView.scrollableTextView()
    var draft: NSTextView { draftSV.documentView as! NSTextView }
    var resp: NSTextView { respSV.documentView as! NSTextView }
    let status = NSTextField(wrappingLabelWithString: "準備完了")
    let appPop = NSPopUpButton()
    let pxPop = NSPopUpButton()
    lazy var rxBtn: NSButton = b("受信待ち", #selector(beginRx))
    lazy var cancelBtn: NSButton = b("受信中止", #selector(cancelRx))
    lazy var sendBtn: NSButton = b("Claudeへ送信", #selector(send))
    lazy var stopBtn: NSButton = b("停止", #selector(stopClaude))
    lazy var smoothBox: NSButton = NSButton(checkboxWithTitle: "縦ホイール平滑化", target: self, action: #selector(smoothChanged))
    lazy var padBox: NSButton = NSButton(checkboxWithTitle: "iPad配置ホットキーを有効（⌃⌥⇧7/8/9）", target: self, action: #selector(padChanged))
    lazy var wsBox: NSButton = NSButton(checkboxWithTitle: "ワークスペース（Rex＋Web）を有効（⌃⌥⇧0〜6/J/K/U）", target: self, action: #selector(wsChanged))
    lazy var rexBox: NSButton = NSButton(checkboxWithTitle: "Rexの前／次を設定済み（init.lua）", target: self, action: #selector(rexChanged))
    // 2.1（任意・初回はオフ）。ワークスペースが無効でも常に表示し、設定だけ先に変えられる
    lazy var claudeBox: NSButton = NSButton(checkboxWithTitle: "Claude窓（⌃⌥⇧T）", target: self, action: #selector(featureChanged))
    lazy var fontBox: NSButton = NSButton(checkboxWithTitle: "Rex文字サイズ（⌃⌥⇧Y/H）", target: self, action: #selector(featureChanged))

    lazy var webBox: NSButton = NSButton(checkboxWithTitle: "Web＋Claude Desktop読み取りスクロール（1目盛り20px）", target: self, action: #selector(webChanged))

    func b(_ t: String, _ s: Selector) -> NSButton { let x = NSButton(title: t, target: self, action: s); x.controlSize = .large; return x }
    func label(_ s: String) -> NSTextField { let l = NSTextField(labelWithString: s); l.font = .boldSystemFont(ofSize: 14); return l }
    func row(_ v: [NSView]) -> NSStackView { let r = NSStackView(views: v); r.orientation = .horizontal; r.spacing = 8; r.setHuggingPriority(.defaultHigh, for: .vertical); return r }
    func say(_ m: String) { status.stringValue = m }

    func applicationDidFinishLaunching(_ n: Notification) {
        buildMenu()
        for tv in [draft, resp] {
            tv.isRichText = false; tv.allowsUndo = true
            tv.isAutomaticQuoteSubstitutionEnabled = false; tv.isAutomaticDashSubstitutionEnabled = false; tv.isAutomaticTextReplacementEnabled = false
        }
        resp.isEditable = false
        applyFont()
        status.font = .systemFont(ofSize: 14)
        padInfo.font = .systemFont(ofSize: 13); wsInfo.font = .systemFont(ofSize: 13)
        webInfo.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        wheelInfo.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular); wheelInfo.textColor = .secondaryLabelColor
        wheelInfo.lineBreakMode = .byTruncatingTail; wheelInfo.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        control.onWheelInfo = { [weak self] s in DispatchQueue.main.async { guard let self, !self.localOn else { return }; self.wheelInfo.stringValue = s } }
        pxPop.addItems(withTitles: ["1段 40px", "1段 80px", "1段 120px", "1段 160px"]); pxPop.selectItem(at: 0)
        pxPop.target = self; pxPop.action = #selector(pxChanged)
        appPop.target = self; appPop.action = #selector(appChanged)
        refreshApps()
        wsDetail = [wsInfo, row([rexBox, b("設定例をコピー", #selector(copyRexExample))]),
                    row([b("元に戻して解除", #selector(wsRestore)), b("登録だけ消去", #selector(wsForget))])]
        let st = NSStackView(views: [
            row([rxBtn, cancelBtn]),
            label("下書き（Claudeへの指示・受信結果）"), draftSV,
            row([b("下書きをコピー", #selector(copyDraft)), sendBtn, stopBtn]),
            label("回答"), respSV,
            row([b("回答をコピー", #selector(copyResp)), b("文字 −", #selector(smaller)), b("文字 ＋", #selector(larger))]),
            row([label("対象アプリ"), appPop, b("一覧更新", #selector(refreshApps))]),
            row([b("左半分に配置", #selector(fit)), b("元に戻す", #selector(restore))]),
            row([smoothBox, pxPop, wheelInfo]),
            row([padBox]), padInfo,
            row([wsBox]), row([claudeBox, fontBox]), wsDetail[0], wsDetail[1], wsDetail[2],
            row([webBox]), webInfo,
            status])
        st.orientation = .vertical; st.alignment = .leading; st.distribution = .fill; st.spacing = 8
        st.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        win.contentView = st
        for v in [draftSV, respSV, status, padInfo, wsInfo, webInfo] as [NSView] { v.widthAnchor.constraint(equalTo: st.widthAnchor, constant: -24).isActive = true }
        for v in [draftSV, respSV] { v.setContentHuggingPriority(.init(1), for: .vertical) }
        draftSV.heightAnchor.constraint(equalTo: respSV.heightAnchor, multiplier: 0.45).isActive = true
        respSV.heightAnchor.constraint(greaterThanOrEqualToConstant: 140).isActive = true
        win.title = "MiniKVM Desk 2.3.0"; win.delegate = self; win.isReleasedWhenClosed = false; win.isRestorable = false
        win.minSize = NSSize(width: 420, height: 720)
        if let v = NSScreen.main?.visibleFrame { win.setContentSize(NSSize(width: 520, height: min(940, v.height - 60))) }
        win.intercept = { [weak self] e in self?.handle(e) ?? false }
        updateButtons()
        control.isWorkspaceWindow = { [weak self] w in self?.workspace.owns(WorkspaceWindow(raw: w)) ?? false }
        pad.willRun = { [weak self] in self?.wsKeys.clearMarker() }
        wsKeys.willRun = { [weak self] in self?.pad.clearMarker() }
        padBox.state = .on; startPad()
        rexBox.state = UserDefaults.standard.bool(forKey: Self.rexKey) ? .on : .off
        workspace.rexBindingsReady = rexBox.state == .on
        for (box, help) in [(claudeBox, "Claudeデスクトップ版（com.anthropic.claudefordesktop）の主ウインドウを3つ目の窓として⌃⌥⇧0で登録し、⌃⌥⇧Tで切り替えます。Claudeへはキーを送りません。"),
                            (fontBox, "登録したRexが手前のときだけ、⌃⌥⇧Yで⌘=、⌃⌥⇧Hで⌘−を1回送ります。")] {
            box.toolTip = help; box.setAccessibilityHelp(help)
        }
        claudeBox.state = UserDefaults.standard.bool(forKey: Self.claudeKey) ? .on : .off
        fontBox.state = UserDefaults.standard.bool(forKey: Self.fontKey) ? .on : .off
        _ = workspace.update(boxFeatures)  // 起動直後は登録がないため必ず反映される
        if UserDefaults.standard.bool(forKey: Self.wsKey) { startWorkspace() } else { showWorkspace() }
        setUpWebScroll()
        if NSScreen.screens.count == 1 { placeLeft() } else { win.center() }; win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func buildMenu() {
        let m = NSMenu(), c: NSEvent.ModifierFlags = .command
        func add(_ title: String, _ items: [(String, Selector, String, NSEvent.ModifierFlags)]) -> NSMenu {
            let sub = NSMenu(title: title)
            for (t, s, k, f) in items { sub.addItem(withTitle: t, action: s, keyEquivalent: k).keyEquivalentModifierMask = f }
            let it = NSMenuItem(); it.submenu = sub; m.addItem(it); return sub
        }
        _ = add("MiniKVM Desk", [("MiniKVM Deskを隠す", #selector(NSApplication.hide(_:)), "h", c), ("MiniKVM Deskを終了", #selector(NSApplication.terminate(_:)), "q", c)])
        _ = add("編集", [("取り消す", Selector(("undo:")), "z", c), ("やり直す", Selector(("redo:")), "z", [.command, .shift]),
                       ("カット", #selector(NSText.cut(_:)), "x", c), ("コピー", #selector(NSText.copy(_:)), "c", c),
                       ("ペースト", #selector(NSText.paste(_:)), "v", c), ("すべてを選択", #selector(NSText.selectAll(_:)), "a", c)])
        NSApp.windowsMenu = add("ウインドウ", [("しまう", #selector(NSWindow.performMiniaturize(_:)), "m", c), ("閉じる", #selector(NSWindow.performClose(_:)), "w", c)])
        NSApp.mainMenu = m
    }

    func updateButtons() { rxBtn.isEnabled = !rx && !running; cancelBtn.isEnabled = rx; sendBtn.isEnabled = !running && !rx; stopBtn.isEnabled = running }

    // 受信
    @objc func beginRx() {
        guard !rx else { return }
        if running { say("Claudeの処理中は受信待ちできません"); return }
        guard NSApp.isActive, win.isKeyWindow else { say("専用ウインドウを前面にしてから押してください"); return }
        dec.reset(); rxKeys = 0; rxStart = ProcessInfo.processInfo.systemUptime; rxLast = rxStart
        rx = true
        win.makeFirstResponder(nil); draft.isEditable = false
        rxTimer = Timer.scheduledTimer(timeInterval: 0.25, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        updateButtons()
        say("受信待ち。iPadの「Macへ」で送信してください。受信中は他のウインドウに触れないでください")
    }
    @objc func cancelRx() { if rx { endRx("受信を中止しました") } }
    func endRx(_ m: String) { rx = false; draft.isEditable = true; rxTimer?.invalidate(); rxTimer = nil; dec.reset(); updateButtons(); say(m) }
    @objc func tick() {
        guard rx else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if rxKeys == 0 { if now - rxStart > 120 { endRx("受信待ちタイムアウト（2分）") } }
        else if now - rxLast > 2 { endRx("中止: キー間隔が2秒を超えました") }
    }
    func windowDidResignKey(_ n: Notification) { dropLocal(); if rx { endRx("中止: 専用ウインドウが前面でなくなりました") } }

    func handle(_ e: NSEvent) -> Bool {
        if e.type == .scrollWheel { return wheel(e) }
        if e.type == .flagsChanged { dropLocal() }
        if !rx, e.type == .keyDown, (padOn && Self.isPadKey(e)) || (wsOn && Self.isWorkspaceKey(e, workspace.features)) { return true }  // ホットキーの文字を入力欄へ渡さない
        guard rx else { return false }
        switch e.type {
        case .keyUp: return true
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            if e.type == .leftMouseDown, cancelBtn.bounds.contains(cancelBtn.convert(e.locationInWindow, from: nil)) { return false }
            say("受信中は「受信中止」以外は操作できません"); return true
        case .flagsChanged: endRx("中止: 修飾キーを検出"); return true
        case .keyDown:
            if e.isARepeat { endRx("中止: キーリピートを検出"); return true }
            if !e.modifierFlags.intersection([.command, .control, .option, .shift, .function]).isEmpty { endRx("中止: 修飾キーを検出"); return true }
            guard Self.keys.contains(e.keyCode) else { endRx("中止: 想定外のキー"); return true }
            rxKeys += 1; rxLast = e.timestamp
            switch dec.feed(e.keyCode, now: e.timestamp) {
            case .waiting: say("受信中… \(dec.count)")
            case .received(let s):
                draft.isEditable = true
                let r = NSRange(location: 0, length: (draft.string as NSString).length)
                if draft.shouldChangeText(in: r, replacementString: s) { draft.replaceCharacters(in: r, with: s); draft.didChangeText() }
                endRx("受信成功（\(s.count)文字）。確認してコピーかClaudeへの送信を選んでください")
                win.makeFirstResponder(draft)
            case .rejected(let why): endRx("破棄: \(why)")
            }
            return true
        default: return false
        }
    }

    // Claude
    @objc func send() {
        if rx { say("受信中はClaudeへ送信できません"); return }
        let t = draft.string.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { say("下書きが空です"); return }
        if running { return }
        gen += 1; let g = gen
        running = true; resp.string = ""; updateButtons(); say("Claudeに相談中…")
        runner.start(t, update: { [weak self] s in
            guard let self, self.gen == g else { return }
            let clip = self.respSV.contentView
            let o = clip.bounds.origin, atEnd = clip.bounds.maxY >= self.resp.frame.maxY - 40
            self.resp.string = s
            if atEnd { self.resp.scrollToEndOfDocument(nil) } else { clip.scroll(to: o); self.respSV.reflectScrolledClipView(clip) }
        }, done: { [weak self] err in
            guard let self, self.gen == g else { return }
            self.running = false; self.updateButtons(); self.say(err ?? "回答が完了しました")
        })
    }
    @objc func stopClaude() { runner.stop(); gen += 1; running = false; updateButtons(); say("停止しました") }

    // コピー・文字サイズ
    func copy(_ s: String) {
        guard !s.isEmpty else { say("コピーする内容がありません"); return }
        let p = NSPasteboard.general; p.clearContents(); p.setString(s, forType: .string); say("コピーしました（\(s.count)文字）")
    }
    @objc func copyDraft() { copy(draft.string) }
    @objc func copyResp() { copy(resp.string) }
    func applyFont() { for tv in [draft, resp] { tv.font = .systemFont(ofSize: fontSize) } }
    @objc func larger() { fontSize = min(48, fontSize + 2); applyFont() }
    @objc func smaller() { fontSize = max(12, fontSize - 2); applyFont() }

    // アプリ・配置・スクロール
    var selected: NSRunningApplication? {
        let i = appPop.indexOfSelectedItem
        return apps.indices.contains(i) && !apps[i].isTerminated ? apps[i] : nil
    }
    @objc func refreshApps() {
        let keep: pid_t? = apps.isEmpty ? NSRunningApplication.current.processIdentifier : selected?.processIdentifier
        apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isTerminated }
        appPop.removeAllItems()
        appPop.addItems(withTitles: apps.map { "\($0.localizedName ?? $0.bundleIdentifier ?? "不明") (\($0.processIdentifier))" })
        let i = keep.flatMap { k in apps.firstIndex { $0.processIdentifier == k } }
        if let i { appPop.selectItem(at: i) } else if smoothOn { smoothOff("対象アプリが見つからないため平滑化を解除しました") }
    }
    @objc func appChanged() { if smoothOn { smoothOff("対象アプリを変更したため平滑化を解除しました。必要なら再度オンにしてください") } }
    func placeLeft() {
        guard let v = (win.screen ?? NSScreen.main)?.visibleFrame else { return }
        win.setFrame(NSRect(x: v.minX, y: v.minY, width: v.width / 2, height: v.height), display: true)
    }
    @objc func fit() { guard let a = selected else { say("対象アプリを選んでください"); return }; say(control.fit(a)) }
    @objc func restore() { say(control.restore()) }
    var px: Int { [40, 80, 120, 160][max(0, min(3, pxPop.indexOfSelectedItem))] }
    @objc func smoothChanged() {
        if smoothBox.state == .on {
            guard let a = selected else { smoothBox.state = .off; say("対象アプリを選んでください"); return }
            startSmooth(a)
        } else { smoothOff(nil) }
    }
    @objc func pxChanged() { if smoothOn, let a = selected { startSmooth(a) } }
    func startSmooth(_ a: NSRunningApplication) {
        dropLocal()
        webScroll.disable()  // 2つの調整を同時に使わない
        if a.processIdentifier == NSRunningApplication.current.processIdentifier {
            _ = control.smooth(nil, pixels: 0)
            if !localOn { wSent = 0; wDrawn = 0 }
            localOn = true; smoothOn = true; smoothBox.state = .on; showLocal()
            say("Desk内の下書き・回答欄で縦ホイールを平滑化します（1段 \(px)px）"); return
        }
        localOn = false; wheelInfo.stringValue = ""
        let r = control.smooth(a, pixels: px)
        smoothOn = control.isSmoothing; smoothBox.state = smoothOn ? .on : .off; say(r)
    }
    func smoothOff(_ m: String?) {
        smoothBox.state = .off
        let r = control.smooth(nil, pixels: 0)
        smoothOn = false; localOn = false; dropLocal(); say(m ?? r)
    }

    func applicationDidResignActive(_ n: Notification) { dropLocal() }
    // Desk内の縦ホイール平滑化（自ウインドウのイベントのみ）
    func wheel(_ e: NSEvent) -> Bool {
        guard localOn else { return false }
        let dx = e.scrollingDeltaX, dy = e.scrollingDeltaY
        let phased = !e.phase.isEmpty || !e.momentumPhase.isEmpty
        if !phased && dx == 0 && dy == 0 { return false }
        if phased || dx != 0 || !e.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty { dropLocal(); return false }
        let p = e.locationInWindow
        guard let sv = [draftSV, respSV].first(where: { $0.contentView.bounds.contains($0.contentView.convert(p, from: nil)) }) else { dropLocal(); return false }
        pushLocal(sv, pixels: dy > 0 ? -px : px)
        return true
    }
    func pushLocal(_ view: NSScrollView, pixels: Int) {
        if view !== wheelSV { smoother.reset(); wheelSV = view }
        smoother.push(pixels); wSent += 1; showLocal()
        guard wheelTimer == nil, smoother.pending != 0 else { return }
        let t = Timer(timeInterval: 1.0 / 60, target: self, selector: #selector(wheelTick), userInfo: nil, repeats: true)
        RunLoop.main.add(t, forMode: .common); wheelTimer = t
    }
    @objc func wheelTick() {
        let d = smoother.tick()
        guard let sv = wheelSV, d != 0 else { dropLocal(); return }
        let clip = sv.contentView, b = clip.bounds
        var o = b.origin; o.y += clip.isFlipped ? CGFloat(d) : -CGFloat(d)
        o = clip.constrainBoundsRect(NSRect(origin: o, size: b.size)).origin
        guard o != b.origin else { dropLocal(); return }
        clip.scroll(to: o); sv.reflectScrolledClipView(clip)
        wDrawn += 1; showLocal()
    }
    func dropLocal() { smoother.reset(); wheelTimer?.invalidate(); wheelTimer = nil; wheelSV = nil }
    func showLocal() { if localOn || !smoothOn { wheelInfo.stringValue = "内蔵 \(wSent)/\(wDrawn)" } }

    // iPad配置: ⌃⌥⇧7/8/9 → 1=Artifact, 2=アプリ全体, 3=元に戻す。Deskを隠しても有効
    static let padNames = [1: "Artifact", 2: "アプリ全体", 3: "元に戻す"]
    static func isPadKey(_ e: NSEvent) -> Bool { [25, 26, 28].contains(e.keyCode) && hotKeyMods(e) }
    static func isWorkspaceKey(_ e: NSEvent, _ f: WorkspaceFeatures) -> Bool {
        WorkspaceCommand.allCases.contains { f.allows($0) && $0.keyCode == e.keyCode } && hotKeyMods(e)
    }
    static func hotKeyMods(_ e: NSEvent) -> Bool {
        e.modifierFlags.intersection([.command, .control, .option, .shift]) == [.control, .option, .shift]
    }
    func showPad(_ m: String, ok: Bool) {
        padInfo.stringValue = m; padInfo.textColor = ok ? NSColor.labelColor : NSColor.systemRed; say(m)
    }
    func startPad() {
        if padOn { pad.stop(); padOn = false }
        pad.screenFrame = { [weak self] in self?.control.padDisplay }
        let ok = pad.start { [weak self] c in
            guard let self else { return (false, "MiniKVM Deskが終了しています") }
            if Thread.isMainThread { return self.padRun(c) }
            return DispatchQueue.main.sync { self.padRun(c) }
        }
        if !ok { pad.stop() }
        padOn = ok; padBox.state = ok ? .on : .off
        if ok { showPad("MiniKVM Desk 2.3.0:iPad配置が使用可能です（⌃⌥⇧7=Artifact / 8=アプリ全体 / 9=元に戻す）。Deskを隠しても有効です", ok: true) }
        else { showPad("エラー: iPad配置ホットキー（⌃⌥⇧7/8/9）を登録できませんでした。他のアプリとの重複を確認し、チェックを入れ直して再試行してください", ok: false) }
    }
    func stopPad(_ m: String) { if padOn { pad.stop() }; padOn = false; padBox.state = .off; showPad(m, ok: true) }
    @objc func padChanged() {
        if padBox.state == .on { startPad() } else { stopPad("iPad配置ホットキーを無効にしました。チェックを入れると再度有効になります") }
    }
    func padRun(_ c: Int) -> (Bool, String) {
        webScroll.stop(.command)
        let name = Self.padNames[c] ?? "不明"
        let r: (Bool, String)
        if !padOn { r = (false, "iPad配置ホットキーは無効です") }
        else if Self.padNames[c] == nil { r = (false, "不明なコマンドです") }
        else if rx { r = (false, "受信中のため拒否しました") }
        else if running { r = (false, "Claude実行中のため拒否しました") }
        else if workspace.busy { r = (false, "ワークスペースの操作中のため拒否しました") }
        else if padBusy { r = (false, "iPad配置の実行中のため拒否しました") }
        else { padBusy = true; r = control.arrangePad(c); padBusy = false }
        let detail = r.1.isEmpty ? (r.0 ? "完了" : "失敗しました") : r.1
        say((r.0 ? "iPad配置 " : "iPad配置エラー ") + "\(c)（\(name)）: \(detail)")
        return r
    }

    // ワークスペース（2.0）: 初回はオフ。利用者がオンにしたときだけキーを登録する
    // 2.1: Claude窓（T）とRex文字サイズ（Y/H）はそれぞれ任意。オフの機能のキーは登録しない
    static let wsKey = "workspaceEnabled", rexKey = "rexBindingsReady", claudeKey = "claudeEnabled", fontKey = "rexFontEnabled"
    var boxFeatures: WorkspaceFeatures { WorkspaceFeatures(claude: claudeBox.state == .on, rexFont: fontBox.state == .on) }
    func showWorkspace(_ m: String? = nil) {
        // 戻していない窓が残る間は「元に戻して解除」を隠さない
        for v in wsDetail { v.isHidden = !wsOn && workspace.entries.isEmpty }
        wsBox.state = wsOn ? .on : .off
        let f = workspace.features
        claudeBox.state = f.claude ? .on : .off; fontBox.state = f.rexFont ? .on : .off
        let list = WorkspaceKind.allCases.filter { f.allows($0) || workspace.entries[$0] != nil }.map { k in
            workspace.entries[k].map { "\(k.title): 登録済み（\($0.app.bundleID)・PID \($0.app.pid)）" } ?? "\(k.title): 未登録"
        }
        let keys = "1=Rex / 2=Web" + (f.claude ? " / T=Claude" : "") + " / 6=元に戻す" + (f.rexFont ? " / Y・H=Rexの文字 大・小" : "")
        wsInfo.stringValue = list.joined(separator: "\n") + "\n対象の窓を手前にして⌃⌥⇧0で登録。" + keys
        if let m { say(m) }
    }
    func registerWorkspaceKeys() -> Bool {
        let ids = workspace.features.hotKeyIDs
        return wsKeys.start(async: { [weak self] id, done in self?.workspaceRun(id, done) }, include: { ids.contains($0) })
    }
    func startWorkspace() {
        wsOn = registerWorkspaceKeys()
        if wsOn { UserDefaults.standard.set(true, forKey: Self.wsKey) }
        showWorkspace(wsOn ? "ワークスペースを有効にしました。RexとChrome" + (workspace.features.claude ? "（とClaude）" : "") + "の窓を1つずつ手前にして⌃⌥⇧0で登録してください"
            : "エラー: ワークスペースのホットキーを登録できませんでした: \(wsKeys.failure)。他のアプリとの重複を確認し、チェックを入れ直してください")
    }
    @objc func featureChanged() {
        let old = workspace.features, want = boxFeatures
        guard want != old else { showWorkspace(); return }
        if let e = workspace.update(want) { showWorkspace(e.message); return }
        webScroll.restrict(to: want)  // Claudeをオフにしたら、Claudeの読み取りスクロールも止める
        // 有効中はキーを登録し直す。追加のキーが登録できなければ元の設定へ戻す
        if wsOn, !registerWorkspaceKeys() {
            let why = wsKeys.failure
            _ = workspace.update(old)
            wsOn = registerWorkspaceKeys()
            showWorkspace("エラー: 追加のホットキーを登録できませんでした: \(why)。他のアプリとの重複を確認してください"
                + (wsOn ? "。設定は元のままです" : "。ワークスペースのキーも登録できなくなりました。チェックを入れ直してください"))
            return
        }
        UserDefaults.standard.set(want.claude, forKey: Self.claudeKey); UserDefaults.standard.set(want.rexFont, forKey: Self.fontKey)
        var m: [String] = []
        if want.claude != old.claude {
            m.append(want.claude ? "Claude窓（⌃⌥⇧T）を使います。Claudeのメインの窓を手前にして⌃⌥⇧0で登録してください。Claudeへはキーを送りません"
                : "Claude窓（⌃⌥⇧T）を使わない設定にしました")
        }
        if want.rexFont != old.rexFont {
            m.append(want.rexFont ? "Rex文字サイズ（⌃⌥⇧Y=大 / H=小）を使います。登録したRexが手前のときだけ⌘=／⌘−を1回送ります"
                : "Rex文字サイズ（⌃⌥⇧Y/H）を使わない設定にしました")
        }
        showWorkspace(m.joined(separator: "。") + (wsOn ? "" : "（ワークスペースを有効にすると使えます）"))
    }
    @objc func wsChanged() {
        webScroll.stop(.command)
        if wsBox.state == .on { startWorkspace(); return }
        workspace.cancel()
        func off(_ m: String) {
            wsKeys.stop(); wsOn = false
            UserDefaults.standard.set(false, forKey: Self.wsKey); showWorkspace(m)
        }
        if workspace.entries.isEmpty { off("ワークスペースを無効にしました"); return }
        workspace.run(.restore) { [weak self] o in
            guard let self else { return }
            // 戻せない窓が残る間は、元の位置の記録を失わないよう有効のままにする
            if self.workspace.entries.isEmpty { off("ワークスペースを無効にしました。" + o.message) }
            else { self.showWorkspace("ワークスペースを無効にできません: " + o.message) }
        }
    }
    @objc func rexChanged() {
        let on = rexBox.state == .on
        workspace.rexBindingsReady = on; UserDefaults.standard.set(on, forKey: Self.rexKey)
        say(on ? "Rexの前／次（⌃⌥⇧3/4）を許可しました" : "Rexの前／次（⌃⌥⇧3/4）を送らない設定にしました")
    }
    @objc func copyRexExample() {
        guard let u = Bundle.main.url(forResource: "rex-init-example", withExtension: "lua"),
              let s = try? String(contentsOf: u, encoding: .utf8) else { say("設定例を読み込めませんでした"); return }
        copy(s)
    }
    @objc func wsRestore() { webScroll.stop(.command); workspace.run(.restore) { [weak self] o in self?.showWorkspace(o.message) } }
    @objc func wsForget() { webScroll.stop(.command); workspace.forget(); showWorkspace("登録だけを消去しました。窓は動かしていません") }
    func workspaceRun(_ id: Int, _ done: @escaping (PadOutcome) -> Void) {
        webScroll.stop(.command)  // どの操作でも、窓に触る前に止める
        func reply(_ o: WorkspaceOutcome) {
            showWorkspace((o.ack != nil ? "ワークスペース: " : "ワークスペース エラー: ") + o.message)
            done(o.pad)
            // 始めるのは、登録したChromeかClaudeの窓への切替を確認できたときだけ
            webScroll.arm(after: o, in: workspace)
        }
        func refuse(_ m: String) { reply(WorkspaceOutcome(ack: nil, message: m, screen: workspace.entries.values.first?.display.frame)) }
        guard let c = WorkspaceCommand(rawValue: id - 1) else { refuse("不明なコマンドです"); return }
        if rx { refuse("受信中のため拒否しました") }
        else if running { refuse("Claude実行中のため拒否しました") }
        else if padBusy { refuse("iPad配置の実行中のため拒否しました") }
        else { workspace.run(c, done: reply) }
    }

    // Web＋Claude Desktop読み取りスクロール（2.2／2.3）: 設定は保存せず、起動時は必ずオフ
    static let webNote = "iPad用。動作中は、切り替えたWebかClaude Desktopの登録済みの窓の上で使うMacの段つきホイールも1目盛り20pxになります。トラックパッドと、Rexなどほかの窓は変わりません。"
    func setUpWebScroll() {
        webBox.toolTip = Self.webNote; webBox.setAccessibilityHelp(Self.webNote)
        webScroll.onUpdate = { [weak self] in self?.showWeb() }
        let center = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            center.addObserver(self, selector: #selector(webRecheck), name: n, object: nil)
        }
        for n in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            center.addObserver(self, selector: #selector(webScreenChanged), name: n, object: nil)
        }
        showWeb()
    }
    @objc func webRecheck() { webScroll.watch() }
    @objc func webScreenChanged() { webScroll.stop(.screen) }
    func applicationDidChangeScreenParameters(_ n: Notification) { webScroll.stop(.screen) }
    func showWeb() {
        webBox.state = webScroll.isOn ? .on : .off
        webInfo.stringValue = webScroll.summary + (webScroll.isOn ? "\n" + Self.webNote : "")
        webInfo.textColor = webScroll.state == .active ? .systemGreen : .labelColor
    }
    @objc func webChanged() {
        guard webBox.state == .on else { webScroll.disable(); say("Web＋Claude Desktop読み取りスクロールをオフにしました。通常のスクロールに戻りました"); return }
        guard AXIsProcessTrusted() else { webBox.state = .off; say(control.axGuide); return }
        let was = smoothOn
        if was { smoothOff(nil) }
        webScroll.enable()
        say((was ? "縦ホイール平滑化を解除しました。" : "") + "Web＋Claude Desktop読み取りスクロールを準備しました。"
            + (wsOn ? "" : "ワークスペースを有効にして窓を登録し、") + "⌃⌥⇧2でWeb、⌃⌥⇧TでClaudeへ切り替えると始まります"
            + (workspace.features.claude ? "" : "（Claudeは「Claude窓」をオンにしてから）"))
    }

    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows f: Bool) -> Bool { win.makeKeyAndOrderFront(nil); return true }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ n: Notification) {
        webScroll.disable()
        if padOn { pad.stop(); padOn = false }
        workspace.cancel(); wsKeys.stop(); wsOn = false
        if rx { endRx("終了") }
        runner.stop()
        dropLocal(); localOn = false
        if smoothOn { _ = control.smooth(nil, pixels: 0) }
    }
}

_ = NSApplication.shared
let miniKVMDesk = MKDeskDelegate()
NSApplication.shared.delegate = miniKVMDesk
NSApplication.shared.setActivationPolicy(.regular)
NSApplication.shared.run()
