import AppKit
import Carbon

// 実機・画面・ネットワークを使わない試験。窓とアプリは偽物で、時計も仮想。

private var checks = 0, failures = 0
func check(_ ok: Bool, _ what: String) {
    checks += 1
    if !ok { failures += 1; print("FAIL \(what)") }
}

private let chromeID = "com.google.Chrome"
private func fakeApp(_ pid: pid_t, _ id: String, _ name: String, started: UInt64 = 1) -> WorkspaceApp {
    WorkspaceApp(pid: pid, started: started, bundleID: id, path: "/Applications/\(name).app/Contents/MacOS/\(name)", name: name)
}

final class FakeDesktop: WorkspaceBackend {
    struct Win { var app: WorkspaceApp; var frame: CGRect; var status = WorkspaceStatus.alive; var reject: String?; var frozen = false; var stuckAt: CGRect? }
    var wins: [String: Win] = [:]
    var frontID: String?
    var trusted = true
    var screens = [WorkspaceDisplay(frame: CGRect(x: 0, y: 0, width: 2560, height: 1440), primaryTop: 1440)]
    var dockOverlap = false
    var clock = 0.0
    var queue: [(at: Double, block: () -> Void)] = []
    var activationDelay: Double? = 0.1
    var activatesWrongWindow: String?
    var onScreen = true
    var released = true
    var moves: [(id: String, to: CGRect)] = []
    var activations: [String] = []
    var refocused = 0
    var posts: [(stroke: WorkspaceStroke, pid: pid_t)] = []
    var legacy: [String: CGRect] = [:]

    func ref(_ id: String) -> WorkspaceWindow { WorkspaceWindow(raw: id as NSString) }
    private func id(_ w: WorkspaceWindow) -> String { w.raw as! String }

    func unavailable() -> String? { trusted ? nil : "許可が必要です" }
    func front() -> Result<(app: WorkspaceApp, window: WorkspaceWindow), WorkspaceFailure> {
        guard let f = frontID, let w = wins[f] else { return .failure(WorkspaceFailure(message: "前面なし")) }
        return .success((w.app, ref(f)))
    }
    func isFront(_ app: WorkspaceApp, _ window: WorkspaceWindow) -> Bool { frontID == id(window) && wins[id(window)]?.app == app }
    func status(_ app: WorkspaceApp, _ window: WorkspaceWindow) -> WorkspaceStatus {
        guard let w = wins[id(window)], w.app == app else { return .gone }
        return w.status
    }
    func reject(_ window: WorkspaceWindow, _ name: String) -> String? { wins[id(window)]?.reject }
    func frame(_ window: WorkspaceWindow) -> CGRect? { wins[id(window)]?.frame }
    func display(containing frame: CGRect) -> WorkspaceDisplay? {
        let all = screens.map(\.frame), top = screens[0].primaryTop
        return PadLayout.screenIndex(window: frame, frames: all, primaryTop: top).map { screens[$0] }
    }
    func isConnected(_ display: WorkspaceDisplay) -> Bool { screens.contains(display) }
    func target(_ kind: WorkspaceKind, on d: WorkspaceDisplay) -> CGRect? {
        let bottom: CGFloat = dockOverlap ? 80 : 0
        let v = CGRect(x: d.frame.minX, y: d.frame.minY + bottom, width: d.frame.width, height: d.frame.height - 25 - bottom)
        return PadLayout.target(local: DesktopControl.padTarget(kind.layout)!, screen: d.frame, visible: v, primaryTop: d.primaryTop)
    }
    func move(_ window: WorkspaceWindow, to frame: CGRect) -> Bool {
        moves.append((id(window), frame))
        guard let w = wins[id(window)], !w.frozen else { return false }
        wins[id(window)]?.frame = w.stuckAt == frame ? frame.insetBy(dx: 30, dy: 0) : frame
        return matches(window, frame)
    }
    func matches(_ window: WorkspaceWindow, _ frame: CGRect) -> Bool {
        wins[id(window)].map { DesktopControl.padEdgesMatch($0.frame, frame) } ?? false
    }
    func isOnScreen(_ app: WorkspaceApp, _ frame: CGRect) -> Bool { onScreen }
    func activate(_ app: WorkspaceApp, _ window: WorkspaceWindow) {
        activations.append(id(window))
        let to = activatesWrongWindow ?? id(window)
        if let d = activationDelay { after(d) { self.frontID = to } }
    }
    func captureFocus(before app: WorkspaceApp) -> () -> Void {
        let previous = frontID
        return {
            guard let f = self.frontID, self.wins[f]?.app == app else { return }
            self.refocused += 1
            self.frontID = previous
        }
    }
    func adoptLegacy(_ window: WorkspaceWindow, current: CGRect) -> CGRect? { legacy.removeValue(forKey: id(window)) }
    func keysReleased(_ trigger: UInt16) -> Bool { released }
    func post(_ stroke: WorkspaceStroke, to app: WorkspaceApp) -> Bool { posts.append((stroke, app.pid)); return true }
    func now() -> Double { clock }
    func after(_ seconds: Double, _ block: @escaping () -> Void) { queue.append((clock + seconds, block)) }

    func step() -> Bool {
        guard let i = queue.indices.min(by: { queue[$0].at < queue[$1].at }) else { return false }
        let e = queue.remove(at: i)
        clock = max(clock, e.at)
        e.block()
        return true
    }
}

private struct World {
    static let rexA = CGRect(x: 100, y: 100, width: 900, height: 700), webA = CGRect(x: 1300, y: 200, width: 1000, height: 800)
    static let rexB = CGRect(x: 758, y: 32, width: 1044, height: 1404), webB = CGRect(x: 819, y: 32, width: 922, height: 1404)
    let desk = FakeDesktop()
    let engine: WorkspaceEngine

    init(registered: Bool = true) {
        desk.wins = [
            "rex": .init(app: fakeApp(10, "example.unknown.rex", "Rex"), frame: Self.rexA),
            "rex2": .init(app: fakeApp(10, "example.unknown.rex", "Rex"), frame: Self.rexA),
            "web": .init(app: fakeApp(20, chromeID, "Google Chrome"), frame: Self.webA),
            "web2": .init(app: fakeApp(20, chromeID, "Google Chrome"), frame: Self.webA),
            "mail": .init(app: fakeApp(30, "com.apple.mail", "Mail"), frame: Self.webA),
        ]
        engine = WorkspaceEngine(desk)
        if registered {
            register("rex"); register("web")
            desk.frontID = "mail"
        }
    }
    @discardableResult func register(_ id: String) -> WorkspaceOutcome { desk.frontID = id; return run(.register) }
    /// 仮想時計を進めて結果を1回だけ受け取る
    @discardableResult func run(_ c: WorkspaceCommand, during: (() -> Void)? = nil) -> WorkspaceOutcome {
        var results: [WorkspaceOutcome] = []
        engine.run(c) { results.append($0) }
        during?()
        while desk.step() {}
        check(results.count == 1, "\(c)の結果は1回だけ")
        check(!engine.busy, "\(c)の後に実行中が残らない")
        return results[0]
    }
}

func runWorkspaceTests() {
    protocolTests(); classifyTests(); registerTests(); showTests(); navigationTests(); restoreTests(); cancelTests(); adapterTests()
    guard failures == 0 else { print("FAIL WORKSPACE (\(failures)/\(checks))"); exit(1) }
    print("PASS WORKSPACE (\(checks) checks)")
}

private func protocolTests() {
    let codes = [kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_U]
    check(WorkspaceCommand.allCases.map { Int($0.keyCode) } == codes, "キー 0〜6/J/K/U")
    check(PadKeySet.workspace.keys.map(\.code) == codes, "ホットキー表")
    check(PadKeySet.legacy.keys.map(\.code) == [kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9], "7/8/9は従来のまま")
    check(Set(codes).isDisjoint(with: PadKeySet.legacy.keys.map(\.code)), "従来のキーと重複しない")
    check(PadKeySet.workspace.signature != PadKeySet.legacy.signature, "ホットキーの組を区別")

    let acks: [(WorkspaceAck, [Int])] = [
        (.registered(.rex), [0b100, 0b100]), (.registered(.web), [0b100, 0b010]),
        (.activated(.rex), [0b010, 0b100]), (.activated(.web), [0b010, 0b001]),
        (.restored, [0b001, 0b001]), (.sent(.rex), [0b001, 0b100]), (.sent(.web), [0b001, 0b010]),
    ]
    for (ack, tail) in acks { check(ack.cells == [0b011, 0b101] + tail, "合図 \(ack)") }
    let all = acks.map { $0.0.cells } + (1...3).map(PadOutcome.legacyCells)
    check(Set(all).count == 10, "合図はすべて異なる")
    check(PadOutcome.legacyCells(1) == [0b101, 0b011, 0b110, 0b100] && PadOutcome.legacyCells(2)[3] == 0b010
        && PadOutcome.legacyCells(3)[3] == 0b001, "従来の合図")
    check(WorkspaceAck.seconds == 0.58, "合図の表示時間")

    let ccs: CGEventFlags = [.maskCommand, .maskControl, .maskShift], cs: CGEventFlags = [.maskControl, .maskShift]
    let strokes: [(WorkspaceCommand, WorkspaceKind, Int, CGEventFlags)] = [
        (.rexPrevious, .rex, kVK_ANSI_J, ccs), (.rexNext, .rex, kVK_ANSI_K, ccs), (.rexList, .rex, kVK_ANSI_K, .maskCommand),
        (.webPrevious, .web, kVK_ANSI_J, cs), (.webNext, .web, kVK_ANSI_K, cs), (.webList, .web, kVK_ANSI_U, cs),
    ]
    for (c, kind, key, flags) in strokes {
        check(c.navigation?.kind == kind && c.navigation?.stroke == WorkspaceStroke(keyCode: UInt16(key), flags: flags), "送出キー \(c)")
    }
    for c in [WorkspaceCommand.register, .showRex, .showWeb, .restore] { check(c.navigation == nil, "\(c)はキーを送らない") }
}

private func classifyTests() {
    let c = WorkspaceKind.classify
    for id in ["com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.canary", "com.google.Chrome.dev"] {
        check(c(id, "Google Chrome") == .web, id)
    }
    check(c("example.unknown", "Rex") == .rex, "Rexは名前の完全一致")
    for name in ["rex", "REX", "Rex ", "Rex Helper", "T-Rex", ""] { check(c("example.unknown", name) == nil, "「\(name)」は拒否") }
    check(c("com.google.Chrome.app.abc", "Rex") == nil, "Chromeが作ったWebアプリは拒否")
    check(c("com.google.Chromium", "Google Chrome") == nil && c("com.apple.Safari", "Safari") == nil, "他のブラウザは拒否")
    check(c(nil, "Rex") == nil && c("", "Rex") == nil && c("example.unknown", nil) == nil, "確認できないアプリは拒否")
}

private func registerTests() {
    let w = World(registered: false)
    check(w.register("mail").ack == nil && w.engine.entries.isEmpty, "対象外のアプリ")
    check(w.register("rex").ack == .registered(.rex), "Rexを登録")
    check(w.engine.entries[.rex]?.original == World.rexA && w.engine.entries[.web] == nil, "元の位置を保存")
    check(w.register("web").ack == .registered(.web), "Webを登録")
    check(w.desk.moves.isEmpty && w.desk.activations.isEmpty && w.desk.posts.isEmpty, "登録では動かさず前面も変えない")
    check(w.engine.owns(w.desk.ref("rex")) && !w.engine.owns(w.desk.ref("rex2")), "登録した窓の判定")

    // 同じ窓の再登録は元の位置を上書きしない。別の窓への差し替えは解除まで拒否
    w.run(.showRex)
    check(w.register("rex").ack == .registered(.rex) && w.engine.entries[.rex]?.original == World.rexA, "再登録で元の位置を保つ")
    check(w.register("rex2").ack == nil && w.engine.entries[.rex]?.window == w.desk.ref("rex"), "別の窓は拒否")
    w.desk.wins["rex"]?.status = .unresponsive
    check(w.register("rex2").ack == nil, "応答しないだけの窓は差し替えない")
    w.desk.wins["rex"]?.status = .gone
    check(w.register("rex2").ack == .registered(.rex), "閉じた窓は差し替えられる")

    let d = World(registered: false)
    d.desk.trusted = false
    check(d.register("rex").ack == nil && d.engine.entries.isEmpty, "許可なし")
    d.desk.trusted = true
    d.desk.wins["rex"]?.reject = "シート"
    check(d.register("rex").ack == nil && d.engine.entries.isEmpty, "シート表示中")
    d.desk.wins["rex"]?.reject = nil
    d.desk.screens = [WorkspaceDisplay(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080), primaryTop: 1080)]
    check(d.register("rex").ack == nil && d.engine.entries.isEmpty, "対応しない画面")

    // 2画面: 片方の窓が別の画面なら拒否
    let m = World(registered: false)
    m.desk.screens.append(WorkspaceDisplay(frame: CGRect(x: 2560, y: 0, width: 2560, height: 1440), primaryTop: 1440))
    m.register("rex")
    m.desk.wins["web"]?.frame = World.webA.offsetBy(dx: 2560, dy: 0)
    check(m.register("web").ack == nil && m.engine.entries[.web] == nil, "別の画面の窓は拒否")
    m.desk.wins["web"]?.frame = World.webA
    check(m.register("web").ack == .registered(.web), "同じ画面なら登録")

    // 7/8で配置済みの窓は、配置前の位置を引き継ぐ
    let l = World(registered: false)
    l.desk.wins["rex"]?.frame = World.rexB
    l.desk.legacy["rex"] = World.rexA
    l.register("rex")
    check(l.engine.entries[.rex]?.original == World.rexA && l.desk.legacy.isEmpty, "単独配置の記録を引き継ぐ")
}

private func showTests() {
    let w = World()
    let a = w.run(.showRex)
    check(a.ack == .activated(.rex) && a.screen == w.desk.screens[0].frame, "Rexへ切替")
    check(w.desk.wins["rex"]?.frame == World.rexB && w.desk.frontID == "rex", "Rexはアプリ全体配置")
    check(w.run(.showWeb).ack == .activated(.web) && w.desk.wins["web"]?.frame == World.webB && w.desk.frontID == "web", "WebはArtifact配置")
    check(w.desk.wins["rex"]?.frame == World.rexB && w.desk.posts.isEmpty, "もう一方の窓は動かさない")

    // 片方だけの登録
    let one = World(registered: false)
    one.register("web")
    check(one.run(.showRex).ack == nil && one.desk.moves.isEmpty && one.desk.activations.isEmpty, "未登録なら何もしない")
    check(one.run(.showWeb).ack == .activated(.web), "片方だけでも切替可能")

    func fails(_ what: String, focusReturned: Int = 0, front: String = "mail", activated: Bool = true, _ setup: (World) -> Void, during: ((World) -> Void)? = nil) {
        let f = World()
        setup(f)
        let o = f.run(.showRex) { during?(f) }
        check(o.ack == nil, "\(what): 成功にしない")
        check(f.desk.wins["rex"]?.frame == World.rexA, "\(what): 操作前の位置")
        check(f.desk.refocused == focusReturned && f.desk.frontID == front, "\(what): 前面")
        check(f.desk.activations.isEmpty == !activated, "\(what): 切替の有無")
        check(f.engine.entries[.rex]?.original == World.rexA, "\(what): 登録を保つ")
        check(f.desk.clock <= WorkspaceEngine.activationLimit + 0.2, "\(what): 時間内に終わる")
    }
    fails("配置できない", activated: false) { $0.desk.wins["rex"]?.stuckAt = World.rexB }
    fails("Dockと重なる", activated: false) { $0.desk.dockOverlap = true }
    fails("画面が外れた", activated: false) {
        $0.desk.screens = [WorkspaceDisplay(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080), primaryTop: 1080)]
    }
    fails("主画面の高さが変わった", activated: false) {
        $0.desk.screens = [WorkspaceDisplay(frame: $0.desk.screens[0].frame, primaryTop: 900)]
    }
    fails("シート表示中", activated: false) { $0.desk.wins["rex"]?.reject = "シート" }
    fails("応答なし", activated: false) { $0.desk.wins["rex"]?.status = .unresponsive }
    fails("前面にならない") { $0.desk.activationDelay = nil }
    fails("同じアプリの別の窓が前面", focusReturned: 1) { $0.desk.activatesWrongWindow = "rex2" }
    fails("別のデスクトップにある", focusReturned: 1) { $0.desk.onScreen = false }
    fails("利用者が別のアプリへ移った", front: "web") { $0.desk.activatesWrongWindow = "web" }
    fails("切替中に位置が変わった", focusReturned: 1, { _ in }, during: { f in
        f.desk.after(0.05) { f.desk.wins["rex"]?.frame = World.webA }
    })

    // 終了・PID再利用
    let g = World()
    g.desk.wins["rex"]?.app = fakeApp(10, "example.unknown.rex", "Rex", started: 2)
    check(g.run(.showRex).ack == nil && g.engine.entries[.rex] == nil && g.desk.moves.isEmpty, "PIDが同じ別プロセスは触らない")
    check(g.run(.showWeb).ack == .activated(.web), "もう一方の登録は残る")

    // 実行中の二重操作
    let b = World()
    var second: WorkspaceOutcome?
    let first = b.run(.showRex) { b.engine.run(.showWeb) { second = $0 } }
    check(first.ack == .activated(.rex) && second != nil && second?.ack == nil && b.desk.activations == ["rex"], "実行中の次の操作は拒否")
}

private func navigationTests() {
    let w = World()
    w.desk.frontID = "rex"
    check(w.run(.rexPrevious).ack == nil && w.run(.rexNext).ack == nil && w.desk.posts.isEmpty, "Rexの前/次は設定確認まで送らない")
    check(w.run(.rexList).ack == .sent(.rex) && w.desk.posts.count == 1, "一覧は既定の割り当てで送る")
    w.engine.rexBindingsReady = true
    for c in [WorkspaceCommand.rexPrevious, .rexNext, .webPrevious, .webNext, .webList] {
        let kind = c.navigation!.kind
        w.desk.frontID = kind == .rex ? "rex" : "web"
        w.desk.posts = []
        check(w.run(c).ack == .sent(kind), "\(c)を送出")
        check(w.desk.posts.count == 1 && w.desk.posts[0].stroke == c.navigation!.stroke && w.desk.posts[0].pid == (kind == .rex ? 10 : 20), "\(c)は1回だけ対象へ送る")
        for other in ["mail", kind == .rex ? "web" : "rex", kind == .rex ? "rex2" : "web2"] {
            w.desk.frontID = other
            w.desk.posts = []
            check(w.run(c).ack == nil && w.desk.posts.isEmpty, "\(c): 前面が\(other)なら送らない")
        }
    }
    check(w.desk.moves.isEmpty && w.desk.activations.isEmpty, "キー送出では窓も前面も変えない")

    // 修飾キーが離れるまで待つ
    w.desk.frontID = "web"
    w.desk.posts = []
    w.desk.released = false
    let start = w.desk.clock
    let o = w.run(.webNext) { w.desk.after(0.3) { check(w.desk.posts.isEmpty, "離すまで送らない"); w.desk.released = true } }
    check(o.ack == .sent(.web) && w.desk.posts.count == 1 && w.desk.clock - start >= 0.3, "離した後に送る")
    w.desk.posts = []
    w.desk.released = false
    check(w.run(.webNext).ack == nil && w.desk.posts.isEmpty, "離されなければ送らない")
    // 待つ間に前面が変わった
    let c = w.run(.webNext) { w.desk.after(0.2) { w.desk.frontID = "mail"; w.desk.released = true } }
    check(c.ack == nil && w.desk.posts.isEmpty, "送る直前に前面を再確認")
    // 未登録
    let e = World(registered: false)
    e.desk.frontID = "web"
    check(e.run(.webNext).ack == nil && e.desk.posts.isEmpty, "未登録なら送らない")
}

private func restoreTests() {
    // A→B→A
    let w = World()
    w.run(.showRex); w.run(.showWeb); w.run(.showRex)
    let front = w.desk.frontID
    check(w.run(.restore).ack == .restored, "元に戻す")
    check(w.desk.wins["rex"]?.frame == World.rexA && w.desk.wins["web"]?.frame == World.webA, "両方とも元の位置")
    check(w.engine.entries.isEmpty && w.desk.frontID == front && w.desk.refocused == 0, "登録を解除し前面は変えない")
    check(w.run(.restore).ack == nil, "登録がなければ失敗")
    check(w.register("rex2").ack == .registered(.rex), "解除後は別の窓を登録できる")

    // 事前確認で失敗: どちらも動かさない
    let p = World()
    p.run(.showRex); p.run(.showWeb)
    p.desk.moves = []
    p.desk.wins["web"]?.reject = "シート"
    check(p.run(.restore).ack == nil && p.desk.moves.isEmpty && p.engine.entries.count == 2, "確認で失敗したら動かさない")
    p.desk.wins["web"]?.reject = nil
    // 2つ目で失敗: 1つ目も操作前へ戻し、登録を残す
    p.desk.wins["web"]?.stuckAt = World.webA
    check(p.run(.restore).ack == nil && p.engine.entries.count == 2, "一部失敗は成功にしない")
    check(p.desk.wins["rex"]?.frame == World.rexB && p.desk.wins["web"]?.frame == World.webB, "両方とも操作前の位置")
    p.desk.wins["web"]?.stuckAt = nil
    check(p.run(.restore).ack == .restored && p.desk.wins["rex"]?.frame == World.rexA, "再試行で戻せる")

    // 画面が外れたら、見えない場所へ動かさない
    let s = World()
    s.run(.showRex)
    s.desk.moves = []
    let screens = s.desk.screens
    s.desk.screens = [WorkspaceDisplay(frame: CGRect(x: 0, y: 0, width: 1440, height: 900), primaryTop: 900)]
    check(s.run(.restore).ack == nil && s.desk.moves.isEmpty && s.engine.entries.count == 2, "画面がなければ戻さない")
    s.desk.screens = screens
    check(s.run(.restore).ack == .restored, "画面が戻れば戻せる")

    // 閉じた窓
    let g = World()
    g.run(.showWeb)
    g.desk.wins["rex"] = nil
    check(g.run(.restore).ack == .restored && g.desk.wins["web"]?.frame == World.webA, "残った窓を戻す")
    let n = World()
    n.desk.wins["rex"] = nil; n.desk.wins["web"] = nil
    let o = n.run(.restore)
    check(o.ack == nil && o.screen != nil && n.engine.entries.isEmpty, "全部閉じていたら合図なしで登録だけ解除")

    let f = World()
    f.run(.showRex)
    f.desk.moves = []
    f.engine.forget()
    check(f.engine.entries.isEmpty && f.desk.moves.isEmpty, "登録だけ消去")
}

private func cancelTests() {
    let w = World()
    let o = w.run(.showRex) { w.engine.cancel() }
    check(o.ack == nil && w.desk.wins["rex"]?.frame == World.rexA && w.engine.entries.count == 2, "切替中の中止は操作前へ戻す")
    w.desk.frontID = "web"
    w.desk.released = false
    check(w.run(.webNext, during: { w.engine.cancel(); w.desk.released = true }).ack == nil && w.desk.posts.isEmpty, "待機中の中止後は送らない")
    w.desk.frontID = "mail"
    check(w.run(.showWeb).ack == .activated(.web), "中止後も使える")
}

/// 実機側のうち、画面表示・キー送出・許可なしで確かめられる部分
private func adapterTests() {
    check(DesktopControl.padTarget(1) == World.webB && DesktopControl.padTarget(2) == World.rexB && DesktopControl.padTarget(3) == nil, "配置の座標")
    check(DesktopControl.padEdgesMatch(World.rexB, World.rexB.offsetBy(dx: 2, dy: 0)) && !DesktopControl.padEdgesMatch(World.rexB, World.rexB.offsetBy(dx: 3, dy: 0)), "許容差2")

    let me = WorkspaceDesktop.processStart(getpid())
    check(me != nil && me == WorkspaceDesktop.processStart(getpid()) && me != WorkspaceDesktop.processStart(1), "プロセス開始時刻")
    check(WorkspaceDesktop.processStart(pid_t.max) == nil, "存在しないPID")

    for c in WorkspaceCommand.allCases {
        guard let s = c.navigation?.stroke else { continue }
        guard let e = WorkspaceDesktop.events(s) else { check(false, "イベント作成"); return }
        for (event, type) in [(e.down, CGEventType.keyDown), (e.up, .keyUp)] {
            let mods: CGEventFlags = [.maskShift, .maskControl, .maskAlternate, .maskCommand]
            check(event.type == type && event.getIntegerValueField(.keyboardEventKeycode) == Int64(s.keyCode)
                && event.flags.intersection(mods) == s.flags, "\(c)の\(type == .keyDown ? "押下" : "解放")イベント（送出はしない）")
        }
    }

    // 合図の描画（画面には出さず画像へ描く）
    for ack in [WorkspaceAck.registered(.rex), .activated(.web), .sent(.web), .restored] {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 256, pixelsHigh: 64, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let swatch = PadKeys.Swatch(frame: NSRect(x: 0, y: 0, width: 256, height: 64))
        swatch.cells = ack.cells
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        swatch.draw(swatch.bounds)
        NSGraphicsContext.restoreGraphicsState()
        for (i, cell) in ack.cells.enumerated() {
            for (x, y) in [(32, 32), (1, 1), (62, 62)] {
                var p = [Int](repeating: 0, count: 4)
                rep.getPixel(&p, atX: i * 64 + x, y: y)
                check(p[0] == (cell >> 2 & 1) * 255 && p[1] == (cell >> 1 & 1) * 255 && p[2] == (cell & 1) * 255, "合図の色 \(ack) \(i)")
            }
        }
    }

    // 同梱のLua例とDeskが送るキーの一致
    guard let path = CommandLine.arguments.last, path.hasSuffix(".lua"), let lua = try? String(contentsOfFile: path, encoding: .utf8) else {
        check(false, "Luaの例を読めない（引数にrex-init-example.luaが必要）"); return
    }
    let binds = lua.split(separator: "\n").filter { $0.hasPrefix("rex.") }
    check(binds == ["rex.bind(\"ctrl+shift+cmd+j\", \"session.previous\")", "rex.bind(\"ctrl+shift+cmd+k\", \"session.next\")"], "Luaの割り当て")
}
