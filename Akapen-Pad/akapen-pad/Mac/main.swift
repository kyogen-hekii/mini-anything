import AppKit
import WebKit
import UniformTypeIdentifiers

let testMode = ProcessInfo.processInfo.arguments.contains("--pad-test")
let offlineRules = #"[{"trigger":{"url-filter":".*"},"action":{"type":"block"}},{"trigger":{"url-filter":"^file:"},"action":{"type":"ignore-previous-rules"}},{"trigger":{"url-filter":"^data:"},"action":{"type":"ignore-previous-rules"}},{"trigger":{"url-filter":"^blob:"},"action":{"type":"ignore-previous-rules"}},{"trigger":{"url-filter":"^about:"},"action":{"type":"ignore-previous-rules"}}]"#

struct Cfg: Codable { var mode = "half", pos = "left", sid = 0, w = 744.0, h = 1001.0, locked = false }

final class PadWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func constrainFrameRect(_ r: NSRect, to s: NSScreen?) -> NSRect { r }
}

final class PadWeb: WKWebView {
    var menuMaker: (() -> NSMenu)?
    var onDrop: ((URL) -> Void)?
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        guard let m = menuMaker?() else { return }
        menu.addItem(.separator())
        menu.addItem(withTitle: "枠", action: nil, keyEquivalent: "").submenu = m
    }
    override func performDragOperation(_ s: NSDraggingInfo) -> Bool {
        if let u = (s.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?.first {
            onDrop?(u); return true
        }
        return super.performDragOperation(s)
    }
}

final class App: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKUIDelegate {
    var cfg = Cfg()
    var win: PadWindow!
    var web: PadWeb!
    var current: URL?
    var ready = false, blocked = false, testStarted = false
    let frameMenu = NSMenu(title: "枠")
    let ucc = WKUserContentController()

    func applicationWillFinishLaunching(_ n: Notification) {
        if !testMode, let d = UserDefaults.standard.data(forKey: "padFrame"), let c = try? JSONDecoder().decode(Cfg.self, from: d) { cfg = c; if !(320.0...100000.0).contains(cfg.w) { cfg.w = 744 }; if !(320.0...100000.0).contains(cfg.h) { cfg.h = 1001 } }
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .nonPersistent()
        c.userContentController = ucc
        c.preferences.javaScriptCanOpenWindowsAutomatically = false
        web = PadWeb(frame: .zero, configuration: c)
        web.navigationDelegate = self; web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = false; web.allowsMagnification = false; web.allowsLinkPreview = false
        web.menuMaker = { [weak self] in let m = NSMenu(title: "枠"); self?.buildFrame(m); return m }
        web.onDrop = { [weak self] in self?.open($0) }
        win = PadWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        win.title = "Akapen Pad"; win.isMovable = false; win.isReleasedWhenClosed = false; win.hasShadow = false
        win.isOpaque = true; win.backgroundColor = .white; win.collectionBehavior = [.fullScreenNone]; win.contentView = web
        buildMenus()
        let nc = NotificationCenter.default
        for n in [NSApplication.didChangeScreenParametersNotification, NSApplication.didBecomeActiveNotification] {
            nc.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in self?.apply() }
        }
        for n in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
            nc.addObserver(forName: n, object: win, queue: .main) { [weak self] _ in self?.apply() }
        }
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "AkapenPadOffline", encodedContentRuleList: offlineRules) { [weak self] list, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                if let list { self.ucc.add(list); self.ready = true } else { self.blocked = true }
                self.load()
            }
        }
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        if testMode {
            DispatchQueue.main.asyncAfter(deadline: .now() + 40) { print("PAD-TEST FAIL timeout"); exit(1) }
            guard let d = Bundle.main.url(forResource: "Demo", withExtension: "html") else { print("PAD-TEST FAIL Demo.htmlなし"); exit(1) }
            current = d
        } else if current == nil {
            let arg = ProcessInfo.processInfo.arguments.dropFirst().first { ["html", "htm"].contains(($0 as NSString).pathExtension.lowercased()) }
            current = arg.map { URL(fileURLWithPath: $0).standardizedFileURL } ?? Bundle.main.url(forResource: "Demo", withExtension: "html")
        }
        apply()
        if testMode { win.orderFrontRegardless() } else { win.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) }
        win.makeFirstResponder(web)
        load()
    }

    func application(_ a: NSApplication, open urls: [URL]) { if let u = urls.first { open(u) } }
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows f: Bool) -> Bool { win.makeKeyAndOrderFront(nil); apply(); return true }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ n: Notification) { if !testMode { NSApp.presentationOptions = [] } }

    func open(_ u: URL) {
        guard !testMode, u.isFileURL, ["html", "htm"].contains(u.pathExtension.lowercased()) else { return }
        current = u.standardizedFileURL
        win.title = "Akapen Pad — \(u.lastPathComponent)"
        load()
    }

    func note(_ s: String) {
        web.loadHTMLString("<!doctype html><meta charset=utf-8><body style=\"font:22px -apple-system;padding:2em\">Akapen Pad<br>\(s)</body>", baseURL: nil)
    }

    func load() {
        if blocked {
            note("通信遮断を準備できないため表示を停止しました。")
            if testMode { print("PAD-TEST FAIL 通信遮断ルール"); exit(1) }
            return
        }
        guard ready else { return }
        if let u = current { web.loadFileURL(u, allowingReadAccessTo: u) } else { note("HTMLを開いてください（⌘O またはドロップ）。") }
    }

    func sid(_ s: NSScreen) -> Int { (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.intValue ?? 0 }
    func screen() -> NSScreen? { NSScreen.screens.first { sid($0) == cfg.sid } ?? NSScreen.screens.first }

    func target() -> (NSRect, NSScreen)? {
        guard let s = screen() else { return nil }
        let f = s.frame
        var w = (f.width / 2).rounded(.down), h = f.height
        if cfg.mode == "ipad" { w = (h * 744 / 1001).rounded(); if w > f.width { w = f.width; h = (w * 1001 / 744).rounded(.down) } }
        if cfg.mode == "custom" { w = min(max(cfg.w, 320), f.width); h = min(max(cfg.h, 320), f.height) }
        let x = cfg.pos == "right" ? f.maxX - w : cfg.pos == "center" ? (f.midX - w / 2).rounded(.down) : f.minX
        let y = cfg.mode == "custom" || h < f.height ? (f.midY - h / 2).rounded(.down) : f.minY
        return (NSRect(x: x, y: y, width: w, height: h), s)
    }

    func apply() {
        guard let win, let t = target() else { return }
        let (r, s) = t
        if win.frame != r { win.setFrame(r, display: true) }
        if !testMode { NSApp.presentationOptions = s.visibleFrame.contains(r) ? [] : [.autoHideDock, .autoHideMenuBar] }
        buildFrame(frameMenu)
    }

    func save() { if !testMode, let d = try? JSONEncoder().encode(cfg) { UserDefaults.standard.set(d, forKey: "padFrame") } }

    func buildMenus() {
        let main = NSMenu()
        func it(_ t: String, _ a: Selector, _ k: String = "", _ mine: Bool = false) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: a, keyEquivalent: k); if mine { i.target = self }; return i
        }
        func sub(_ t: String, _ items: [NSMenuItem]) {
            let m = NSMenu(title: t); for i in items { m.addItem(i) }
            main.addItem(withTitle: t, action: nil, keyEquivalent: "").submenu = m
        }
        sub("Akapen Pad", [it("Akapen Pad について", #selector(NSApplication.orderFrontStandardAboutPanel(_:))), .separator(),
                           it("枠の設定…", #selector(settings(_:)), ",", true), .separator(),
                           it("Akapen Pad を隠す", #selector(NSApplication.hide(_:)), "h"),
                           it("Akapen Pad を終了", #selector(NSApplication.terminate(_:)), "q")])
        sub("ファイル", [it("開く…", #selector(openDoc(_:)), "o", true), it("再読み込み", #selector(reloadDoc(_:)), "r", true)])
        let redo = it("やり直す", Selector(("redo:")), "z"); redo.keyEquivalentModifierMask = [.command, .shift]
        sub("編集", [it("取り消す", Selector(("undo:")), "z"), redo, .separator(),
                    it("カット", #selector(NSText.cut(_:)), "x"), it("コピー", #selector(NSText.copy(_:)), "c"),
                    it("ペースト", #selector(NSText.paste(_:)), "v"), it("すべてを選択", #selector(NSText.selectAll(_:)), "a")])
        main.addItem(withTitle: "枠", action: nil, keyEquivalent: "").submenu = frameMenu
        NSApp.mainMenu = main
    }

    func buildFrame(_ m: NSMenu) {
        m.removeAllItems(); m.autoenablesItems = false
        func add(_ t: String, _ k: String, _ on: Bool, _ key: String = "", free: Bool = false) {
            let i = m.addItem(withTitle: t, action: #selector(pick(_:)), keyEquivalent: key)
            i.target = self; i.representedObject = k; i.state = on ? .on : .off; i.isEnabled = free || !cfg.locked
        }
        add("左半分ぴったり（標準）", "m:half", cfg.mode == "half", "1")
        add("iPad mini 縦 744:1001（フル高さ）", "m:ipad", cfg.mode == "ipad", "2")
        add("数値指定 \(Int(cfg.w))×\(Int(cfg.h))", "m:custom", cfg.mode == "custom", "3")
        m.addItem(.separator())
        for (t, k) in [("左", "left"), ("中央", "center"), ("右", "right")] { add("位置: " + t, "p:" + k, cfg.pos == k) }
        m.addItem(.separator())
        let cur = screen().map { sid($0) }
        for s in NSScreen.screens { add("モニター: " + s.localizedName, "s:\(sid(s))", sid(s) == cur) }
        m.addItem(.separator())
        add("枠を固定（誤操作防止）", "lock", cfg.locked, free: true)
        add("枠を再適用", "apply", false, free: true)
        let s = m.addItem(withTitle: "枠の設定…（数値・モニター）", action: #selector(settings(_:)), keyEquivalent: ""); s.target = self
    }

    @objc func pick(_ i: NSMenuItem) {
        guard let k = i.representedObject as? String else { return }
        let v = String(k.dropFirst(2))
        if k == "lock" { cfg.locked.toggle() } else if !cfg.locked {
            if k.hasPrefix("m:") { cfg.mode = v } else if k.hasPrefix("p:") { cfg.pos = v } else if k.hasPrefix("s:") { cfg.sid = Int(v) ?? cfg.sid }
        }
        save(); apply()
    }

    func num(_ s: String) -> Double? {
        Double((s.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? s).trimmingCharacters(in: .whitespaces)).flatMap { (v: Double) -> Double? in v.isFinite && (320.0...100000.0).contains(v) ? v : nil }
    }

    @objc func settings(_ x: Any?) {
        let a = NSAlert(); a.messageText = "枠の設定"; a.informativeText = "設定は保存され、次回起動時に同じ位置へ復元されます。数値は320〜100000（範囲外は無視）。"
        a.addButton(withTitle: "適用"); a.addButton(withTitle: "キャンセル")
        let screens = NSScreen.screens, modes = ["half", "ipad", "custom"], poss = ["left", "center", "right"]
        let scr = NSPopUpButton(), mode = NSPopUpButton(), pos = NSPopUpButton()
        scr.addItems(withTitles: screens.enumerated().map { "\($0.offset + 1). \($0.element.localizedName)" })
        let cur = screen().map { sid($0) }
        scr.selectItem(at: screens.firstIndex { sid($0) == cur } ?? 0)
        mode.addItems(withTitles: ["左半分ぴったり", "iPad mini 縦 744:1001", "数値指定"]); mode.selectItem(at: modes.firstIndex(of: cfg.mode) ?? 0)
        pos.addItems(withTitles: ["左", "中央", "右"]); pos.selectItem(at: poss.firstIndex(of: cfg.pos) ?? 0)
        let w = NSTextField(string: String(Int(cfg.w))), h = NSTextField(string: String(Int(cfg.h)))
        for f in [w, h] { f.widthAnchor.constraint(equalToConstant: 80).isActive = true }
        let lock = NSButton(checkboxWithTitle: "枠を固定（メニューからの誤変更を防ぐ）", target: nil, action: nil)
        lock.state = cfg.locked ? .on : .off
        func row(_ t: String, _ v: [NSView]) -> NSStackView { NSStackView(views: [NSTextField(labelWithString: t)] + v) }
        let st = NSStackView(views: [row("モニター", [scr]), row("サイズ", [mode]), row("位置", [pos]),
                                     row("数値（幅×高さ）", [w, NSTextField(labelWithString: "×"), h]), lock])
        st.orientation = .vertical; st.alignment = .leading; st.setFrameSize(st.fittingSize)
        a.accessoryView = st
        guard a.runModal() == .alertFirstButtonReturn else { return }
        if screens.indices.contains(scr.indexOfSelectedItem) { cfg.sid = sid(screens[scr.indexOfSelectedItem]) }
        cfg.mode = modes[max(0, mode.indexOfSelectedItem)]; cfg.pos = poss[max(0, pos.indexOfSelectedItem)]
        if let v = num(w.stringValue), v >= 320 { cfg.w = v }
        if let v = num(h.stringValue), v >= 320 { cfg.h = v }
        cfg.locked = lock.state == .on
        save(); apply()
    }

    @objc func openDoc(_ x: Any?) {
        let p = NSOpenPanel(); p.allowedContentTypes = [.html]; p.allowsMultipleSelection = false
        if p.runModal() == .OK, let u = p.url { open(u) }
    }
    @objc func reloadDoc(_ x: Any?) { load() }

    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler h: @escaping (WKNavigationActionPolicy) -> Void) {
        let u = a.request.url
        let same = u?.isFileURL == true && u?.standardizedFileURL.path == current?.standardizedFileURL.path
        h(u?.scheme == "about" || same ? .allow : .cancel)
    }
    func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures f: WKWindowFeatures) -> WKWebView? { nil }
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) { if testMode && !testStarted && w.url?.isFileURL == true { runTest() } }
    func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { failTest(e) }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { failTest(e) }
    func failTest(_ e: Error) {
        let c = (e as NSError).code
        if testMode && c != NSURLErrorCancelled && c != 102 { print("PAD-TEST FAIL load \(e.localizedDescription)"); exit(1) }
    }

    func poll(_ s: String, _ n: Int, _ k: @escaping (Bool) -> Void) {
        web.evaluateJavaScript(s) { r, _ in
            let b: Bool = (r as? Bool) ?? false
            if b || n <= 0 { k(b) } else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.poll(s, n - 1, k) } }
        }
    }

    func extraTest(_ ok0: Bool) {
        var ok = ok0
        func chk(_ n: String, _ b: Bool) { ok = ok && b; print("\(b ? "OK  " : "FAIL") \(n)") }
        cfg = Cfg(mode: "custom", pos: "right", w: 520, h: 780, locked: true); apply()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            guard let sf = self.screen()?.frame else { print("PAD-TEST FAIL 画面なし"); exit(1) }
            let f0 = self.win.frame
            let ew: CGFloat = min(520, sf.width), eh: CGFloat = min(780, sf.height)
            let ey: CGFloat = (sf.midY - eh / 2).rounded(.down)
            let dp: CGFloat = abs(f0.minX - (sf.maxX - ew)) + abs(f0.minY - ey)
            let ds: CGFloat = abs(f0.width - ew) + abs(f0.height - eh)
            chk("custom 枠520×780右寄せ", dp + ds < 1); chk("custom 画面内", sf.contains(f0))
            print("     custom frame=\(Int(f0.minX)),\(Int(f0.minY)) \(Int(f0.width))×\(Int(f0.height))")
            let half = self.frameMenu.items.first { ($0.representedObject as? String) == "m:half" }
            for k in ["m:half", "p:left"] { let i = NSMenuItem(); i.representedObject = k; self.pick(i) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                let kept: Bool = self.cfg.mode == "custom" && self.cfg.pos == "right" && self.win.frame == f0
                chk("custom 固定中pickで左半分への変更を阻止", kept && half?.isEnabled == false)
                self.poll("(()=>{const t=document.querySelector('table,[role=table]');if(!t)return false;const r=t.getBoundingClientRect(),c=getComputedStyle(t);return r.width>0&&r.height>0&&c.display!='none'&&c.visibility!='hidden'&&t.innerText.trim().length>0})()", 8) { tb in
                    chk("demo 最初の比較表を表示", tb)
                    self.poll("!!document.querySelector('#scroll [data-opt=eve]')", 0) { pre in
                        self.poll("(()=>{const b=document.querySelector('[data-opt=all]');if(b)b.click();return !!b})()", 0) { _ in
                            self.poll("document.querySelector('[data-opt=all]')?.getAttribute('aria-pressed')=='true'", 8) { p in
                                chk("demo [data-opt=all] クリックで aria-pressed=true", p)
                                self.poll("(()=>{const d=document.getElementById('decide');if(d)d.click();return !!d})()", 0) { _ in
                                    self.poll("!!document.querySelector('#scroll [data-opt=eve]')", 20) { e in
                                        chk("demo #decide後 #scroll内に [data-opt=eve] 出現", !pre && e)
                                        print("PAD-TEST " + (ok ? "OK" : "FAIL")); exit(ok ? 0 : 1)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    func runTest() {
        testStarted = true
        var ok = true
        let modes = ["half", "ipad"]
        func step(_ i: Int, _ tries: Int) {
            guard i < modes.count else { return extraTest(ok) }
            cfg = Cfg(mode: modes[i]); apply()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                self.web.evaluateJavaScript("[innerWidth, document.documentElement.scrollWidth, !!document.getElementById('decide')]") { r, _ in
                    let a = r as? [Any] ?? []
                    let iw: Double = (a.first as? Double) ?? 0
                    let sw: Double = (a.dropFirst().first as? Double) ?? Double.infinity
                    let dec: Bool = (a.last as? Bool) ?? false
                    if !dec && tries < 10 { return step(i, tries + 1) }
                    guard let t = self.target() else { print("PAD-TEST FAIL 画面なし"); exit(1) }
                    let f = self.win.frame, r0 = t.0, sf = t.1.frame
                    let dx: CGFloat = abs(f.minX - r0.minX)
                    let dy: CGFloat = abs(f.minY - r0.minY)
                    let dw: CGFloat = abs(f.width - r0.width)
                    let dh: CGFloat = abs(f.height - r0.height)
                    let dsum: CGFloat = dx + dy + dw + dh
                    let pos: Bool = dsum < 1
                    let halfW: CGFloat = sf.width / 2
                    let halfOK: Bool = abs(f.width - halfW) <= 1
                    let aspect: CGFloat = f.width / f.height
                    let padAspect: CGFloat = 744.0 / 1001.0
                    let padOK: Bool = abs(aspect - padAspect) < 0.003
                    let isHalf: Bool = modes[i] == "half"
                    let size: Bool = isHalf ? halfOK : padOK
                    let fw: Double = Double(f.width)
                    let noOverflow: Bool = sw <= iw + 0.5
                    let noGap: Bool = abs(iw - fw) <= 1
                    let fits: Bool = isHalf || (sf.height * 744 / 1001).rounded() <= sf.width
                    let fitW: Bool = abs(f.width - sf.width) <= 1 && f.height < sf.height
                    let fullH: Bool = fits ? f.height == sf.height : fitW
                    let checks: [(String, Bool)] = [("#decide", dec), ("枠座標", pos), ("画面内", sf.contains(f)),
                                                    ("横溢れなし", noOverflow), ("余白なし", noGap),
                                                    ("寸法", size && fullH)]
                    for (n, b) in checks { ok = ok && b; print("\(b ? "OK  " : "FAIL") \(modes[i]) \(n)") }
                    print("     \(modes[i]) frame=\(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))×\(Int(f.height)) inner=\(Int(iw)) scroll=\(sw)")
                    step(i + 1, 0)
                }
            }
        }
        step(0, 0)
    }
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
