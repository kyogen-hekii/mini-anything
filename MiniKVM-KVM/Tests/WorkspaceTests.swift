import AppKit
import Carbon

// 実機・画面・ネットワークを使わない試験。窓とアプリは偽物で、時計も仮想。

private var checks = 0, failures = 0
func check(_ ok: Bool, _ what: String) {
    checks += 1
    if !ok { failures += 1; print("FAIL \(what)") }
}

private let chromeID = "com.google.Chrome"
private let claudeID = "com.anthropic.claudefordesktop"
private func fakeApp(_ pid: pid_t, _ id: String, _ name: String, started: UInt64 = 1) -> WorkspaceApp {
    WorkspaceApp(pid: pid, started: started, bundleID: id, path: "/Applications/\(name).app/Contents/MacOS/\(name)", name: name)
}

final class FakeDesktop: WorkspaceBackend {
    struct Win { var app: WorkspaceApp; var frame: CGRect; var status = WorkspaceStatus.alive; var reject: String?; var frozen = false; var stuckAt: CGRect? }
    var wins: [String: Win] = [:]
    var notMain: Set<String> = []
    var postFails = false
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
    func isMain(_ window: WorkspaceWindow) -> Bool { !notMain.contains(id(window)) }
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
    func post(_ stroke: WorkspaceStroke, to app: WorkspaceApp) -> Bool { posts.append((stroke, app.pid)); return !postFails }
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

/// 2.0の試験を「2.1の機能オフ」と「すべてオン」の両方で繰り返すための既定値
private var worldFeatures = WorkspaceFeatures()

private struct World {
    static let rexA = CGRect(x: 100, y: 100, width: 900, height: 700), webA = CGRect(x: 1300, y: 200, width: 1000, height: 800)
    static let rexB = CGRect(x: 758, y: 32, width: 1044, height: 1404), webB = CGRect(x: 819, y: 32, width: 922, height: 1404)
    static let claudeA = CGRect(x: 300, y: 150, width: 1100, height: 900)
    let desk = FakeDesktop()
    let engine: WorkspaceEngine

    init(registered: Bool = true, features: WorkspaceFeatures? = nil, claude: Bool = false) {
        desk.wins = [
            "rex": .init(app: fakeApp(10, "example.unknown.rex", "Rex"), frame: Self.rexA),
            "rex2": .init(app: fakeApp(10, "example.unknown.rex", "Rex"), frame: Self.rexA),
            "web": .init(app: fakeApp(20, chromeID, "Google Chrome"), frame: Self.webA),
            "web2": .init(app: fakeApp(20, chromeID, "Google Chrome"), frame: Self.webA),
            "mail": .init(app: fakeApp(30, "com.apple.mail", "Mail"), frame: Self.webA),
            "claude": .init(app: fakeApp(40, claudeID, "Claude"), frame: Self.claudeA),
            "claude2": .init(app: fakeApp(40, claudeID, "Claude"), frame: Self.claudeA),
            // 表示名だけClaude（別のバンドルID）と、Chromeで作ったClaudeのWebアプリ
            "nameOnly": .init(app: fakeApp(50, "com.example.claude", "Claude"), frame: Self.claudeA),
            "claudeWeb": .init(app: fakeApp(60, "com.google.Chrome.app.claude", "Claude"), frame: Self.claudeA),
        ]
        engine = WorkspaceEngine(desk)
        check(engine.update(features ?? worldFeatures) == nil, "機能の初期設定")
        if registered {
            register("rex"); register("web")
            if claude { check(register("claude").ack == .registered(.claude), "Claudeを登録（準備）") }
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
    protocolTests(); classifyTests()
    // 2.0の試験は、2.1の機能がオフでもオンでも同じ結果になることを確かめる
    for f in [WorkspaceFeatures(), .all] {
        worldFeatures = f
        registerTests(); showTests(); navigationTests(); restoreTests(); cancelTests()
    }
    worldFeatures = WorkspaceFeatures()
    claudeRegisterTests(); claudeShowTests(); claudeSafetyTests(); fontTests(); featureTests(); ackTests(); adapterTests()
    guard failures == 0 else { print("FAIL WORKSPACE (\(failures)/\(checks))"); exit(1) }
    print("PASS WORKSPACE (\(checks) checks)")
}

private let codes20 = [kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_U]
private let codes21 = [kVK_ANSI_T, kVK_ANSI_Y, kVK_ANSI_H]
/// Deskが送ってよいキーの全一覧（固定の8種類）
private let allowedStrokes: [WorkspaceStroke] = {
    let ccs: CGEventFlags = [.maskCommand, .maskControl, .maskShift], cs: CGEventFlags = [.maskControl, .maskShift]
    return [(kVK_ANSI_J, ccs), (kVK_ANSI_K, ccs), (kVK_ANSI_K, .maskCommand), (kVK_ANSI_J, cs), (kVK_ANSI_K, cs), (kVK_ANSI_U, cs),
            (kVK_ANSI_Equal, .maskCommand), (kVK_ANSI_Minus, .maskCommand)].map { WorkspaceStroke(keyCode: UInt16($0.0), flags: $0.1) }
}()

private func protocolTests() {
    let codes = codes20
    check(codes21 == [17, 16, 4] && kVK_ANSI_Equal == 24 && kVK_ANSI_Minus == 27, "T=17 Y=16 H=4 / ⌘=は24 ⌘-は27")
    check(WorkspaceCommand.allCases.map { Int($0.keyCode) } == codes + codes21, "キー 0〜6/J/K/U と 2.1のT/Y/H")
    check(WorkspaceCommand.allCases.prefix(10).map(\.rawValue) == Array(0..<10)
        && [WorkspaceCommand.showClaude, .rexFontUp, .rexFontDown].map(\.rawValue) == [10, 11, 12], "2.0のホットキーIDは変えず、2.1は11〜13")
    check(PadKeySet.workspace.keys.map(\.code) == codes + codes21, "ホットキー表")
    check(PadKeySet.legacy.keys.map(\.code) == [kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9], "7/8/9は従来のまま")
    check(Set(codes + codes21).count == 13 && Set(codes + codes21).isDisjoint(with: PadKeySet.legacy.keys.map(\.code)), "従来のキーと重複しない")
    check(PadKeySet.workspace.signature != PadKeySet.legacy.signature, "ホットキーの組を区別")

    // 登録するホットキー: オフなら2.0と同じ10個だけ
    func active(_ f: WorkspaceFeatures) -> [(id: Int, code: Int, name: String)] { PadKeySet.workspace.active { f.hotKeyIDs.contains($0) } }
    check(WorkspaceFeatures().hotKeyIDs == Array(1...10) && active(WorkspaceFeatures()).map(\.code) == codes, "機能オフなら2.0のキーだけ登録")
    check(active(WorkspaceFeatures()).map(\.id) == Array(1...10), "2.0のID")
    check(active(WorkspaceFeatures(claude: true, rexFont: false)).map(\.code) == codes + [kVK_ANSI_T]
        && WorkspaceFeatures(claude: true, rexFont: false).hotKeyIDs == Array(1...11), "Claudeだけオン: Tを追加")
    check(active(WorkspaceFeatures(claude: false, rexFont: true)).map(\.code) == codes + [kVK_ANSI_Y, kVK_ANSI_H]
        && WorkspaceFeatures(claude: false, rexFont: true).hotKeyIDs == Array(1...10) + [12, 13], "文字サイズだけオン: Y/Hを追加（IDは12/13のまま）")
    check(active(.all).map(\.code) == codes + codes21 && active(.all).map(\.id) == Array(1...13), "すべてオン")
    check(PadKeySet.legacy.active { _ in true }.map(\.id) == [1, 2, 3], "7/8/9のIDは従来のまま")
    for c in WorkspaceCommand.allCases {
        check(WorkspaceFeatures().allows(c) == (c.rawValue < 10) && WorkspaceFeatures.all.allows(c), "\(c)の有効条件")
    }

    let acks: [(WorkspaceAck, [Int])] = [
        (.registered(.rex), [0b100, 0b100]), (.registered(.web), [0b100, 0b010]),
        (.activated(.rex), [0b010, 0b100]), (.activated(.web), [0b010, 0b001]),
        (.restored, [0b001, 0b001]), (.sent(.rex), [0b001, 0b100]), (.sent(.web), [0b001, 0b010]),
        // 2.1: Claude登録=赤・青 / Claude切替=緑・緑 / Rex文字大=黄・赤 / Rex文字小=黄・緑
        (.registered(.claude), [0b100, 0b001]), (.activated(.claude), [0b010, 0b010]),
        (.rexFont(up: true), [0b110, 0b100]), (.rexFont(up: false), [0b110, 0b010]),
    ]
    for (ack, tail) in acks { check(ack.cells == [0b011, 0b101] + tail, "合図 \(ack)") }
    let all = acks.map { $0.0.cells } + (1...3).map(PadOutcome.legacyCells)
    check(Set(all).count == 14, "合図はすべて異なる")
    check(WorkspaceAck.sent(.claude).cells.isEmpty, "Claudeへの送出の合図は存在しない")
    check(PadOutcome.legacyCells(1) == [0b101, 0b011, 0b110, 0b100] && PadOutcome.legacyCells(2)[3] == 0b010
        && PadOutcome.legacyCells(3)[3] == 0b001, "従来の合図")
    check(WorkspaceAck.seconds == 0.58, "合図の表示時間")

    let ccs: CGEventFlags = [.maskCommand, .maskControl, .maskShift], cs: CGEventFlags = [.maskControl, .maskShift]
    let strokes: [(WorkspaceCommand, WorkspaceKind, Int, CGEventFlags)] = [
        (.rexPrevious, .rex, kVK_ANSI_J, ccs), (.rexNext, .rex, kVK_ANSI_K, ccs), (.rexList, .rex, kVK_ANSI_K, .maskCommand),
        (.webPrevious, .web, kVK_ANSI_J, cs), (.webNext, .web, kVK_ANSI_K, cs), (.webList, .web, kVK_ANSI_U, cs),
        (.rexFontUp, .rex, kVK_ANSI_Equal, .maskCommand), (.rexFontDown, .rex, kVK_ANSI_Minus, .maskCommand),
    ]
    for (c, kind, key, flags) in strokes {
        check(c.navigation?.kind == kind && c.navigation?.stroke == WorkspaceStroke(keyCode: UInt16(key), flags: flags), "送出キー \(c)")
    }
    for c in [WorkspaceCommand.register, .showRex, .showWeb, .showClaude, .restore] { check(c.navigation == nil && c.sentAck == nil, "\(c)はキーを送らない") }
    let sending = WorkspaceCommand.allCases.compactMap(\.navigation)
    check(sending.count == 8 && sending.allSatisfy { $0.kind != .claude } && sending.allSatisfy { allowedStrokes.contains($0.stroke) },
          "送出は固定の8種類だけで、送り先にClaudeはない")
    check(WorkspaceCommand.allCases.filter(\.needsRexBinding) == [.rexPrevious, .rexNext], "init.luaが必要なのは前／次だけ（文字サイズは不要）")
    check(WorkspaceCommand.rexFontUp.sentAck == .rexFont(up: true) && WorkspaceCommand.rexFontDown.sentAck == .rexFont(up: false)
        && [WorkspaceCommand.rexPrevious, .rexNext, .rexList].allSatisfy { $0.sentAck == .sent(.rex) }
        && [WorkspaceCommand.webPrevious, .webNext, .webList].allSatisfy { $0.sentAck == .sent(.web) }, "送出の合図（文字サイズは移動と別）")
    check(WorkspaceKind.claude.layout == 2 && WorkspaceKind.rex.layout == 2 && WorkspaceKind.web.layout == 1, "ClaudeはRexと同じ配置2")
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

    // ClaudeはバンドルIDの完全一致だけ。表示名は見ない
    check(WorkspaceKind.claudeBundleID == claudeID, "ClaudeのバンドルID")
    for name in ["Claude", "クロード", "", "Rex", "Google Chrome"] { check(c(claudeID, name) == .claude, "バンドルIDが一致すれば名前「\(name)」でもClaude") }
    check(c(claudeID, nil) == .claude, "名前がなくてもバンドルIDで判定")
    for id in ["com.anthropic.claude", "com.anthropic.claudefordesktop.helper", "com.anthropic.ClaudeForDesktop", "COM.ANTHROPIC.CLAUDEFORDESKTOP",
               " com.anthropic.claudefordesktop", "com.example.claude", "com.google.Chrome.app.claude", "com.todesktop.claude"] {
        check(c(id, "Claude") == nil, "\(id)（名前Claude）は拒否")
    }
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

// MARK: 2.1 Claude（3つ目の窓）

private let claudeOn = WorkspaceFeatures(claude: true, rexFont: false)

private func claudeRegisterTests() {
    // オフの間は2.0と同じ: Claudeは登録しない
    let off = World()
    check(off.register("claude").ack == nil && off.engine.entries[.claude] == nil && off.engine.entries.count == 2, "オフならClaudeを登録しない")
    off.desk.frontID = "mail"
    check(off.run(.showClaude).ack == nil, "オフならTは拒否")
    check(off.desk.moves.isEmpty && off.desk.activations.isEmpty && off.desk.posts.isEmpty, "オフなら窓もキーも触らない")

    let w = World(features: claudeOn)
    let r = w.register("claude")
    check(r.ack == .registered(.claude) && r.pad.ok && r.pad.cells == [0b011, 0b101, 0b100, 0b001] && r.screen == w.desk.screens[0].frame, "Claudeを登録（赤・青）")
    check(w.engine.entries[.claude]?.original == World.claudeA && w.engine.entries[.claude]?.app.pid == 40 && w.engine.entries.count == 3, "Claudeの元の位置とプロセス")
    check(w.desk.moves.isEmpty && w.desk.activations.isEmpty && w.desk.posts.isEmpty, "Claudeの登録では動かさず前面も変えない")
    check(w.engine.entries[.rex]?.original == World.rexA && w.engine.entries[.web]?.original == World.webA, "Rex/Webの登録は変わらない")
    check(w.engine.owns(w.desk.ref("claude")) && !w.engine.owns(w.desk.ref("claude2")), "Claudeの窓も単独配置の対象外")
    // 差し替えない
    check(w.register("claude2").ack == nil && w.engine.entries[.claude]?.window == w.desk.ref("claude"), "別のClaudeの窓で差し替えない")
    w.run(.showClaude)
    check(w.register("claude").ack == .registered(.claude) && w.engine.entries[.claude]?.original == World.claudeA, "同じ窓の再登録で元の位置を保つ")
    w.desk.wins["claude"]?.status = .unresponsive
    check(w.register("claude2").ack == nil, "応答しないだけのClaudeは差し替えない")

    // Claudeだけでも登録・切替できる
    let only = World(registered: false, features: claudeOn)
    check(only.register("claude").ack == .registered(.claude) && only.engine.entries.count == 1, "Claudeだけ登録")
    check(only.run(.showClaude).ack == .activated(.claude), "Claudeだけでも切替")

    // 違うアプリや窓は拒否
    func rejects(_ what: String, _ front: String = "claude", _ setup: (World) -> Void = { _ in }) {
        let x = World(features: claudeOn)
        setup(x)
        check(x.register(front).ack == nil && x.engine.entries[.claude] == nil && x.engine.entries.count == 2, "\(what)は登録しない")
        check(x.desk.moves.isEmpty && x.desk.activations.isEmpty && x.desk.posts.isEmpty, "\(what): 何も触らない")
    }
    rejects("表示名だけClaudeのアプリ", "nameOnly")
    rejects("ChromeのClaude Webアプリ", "claudeWeb")
    rejects("主ウインドウでない窓") { $0.desk.notMain = ["claude"] }
    rejects("小さな補助窓") { $0.desk.wins["claude"]?.frame = CGRect(x: 900, y: 300, width: 640, height: 120) }
    rejects("幅が足りない窓") { $0.desk.wins["claude"]?.frame = CGRect(x: 900, y: 300, width: 359, height: 900) }
    rejects("シートや最小化・全画面の窓") { $0.desk.wins["claude"]?.reject = "標準ウインドウではない" }
    rejects("許可なし") { $0.desk.trusted = false }
    rejects("半分以上が画面外の窓") { $0.desk.wins["claude"]?.frame = CGRect(x: 2100, y: 100, width: 1100, height: 900) }
    rejects("Rex/Webと別の画面の窓") {
        $0.desk.screens.append(WorkspaceDisplay(frame: CGRect(x: 2560, y: 0, width: 2560, height: 1440), primaryTop: 1440))
        $0.desk.wins["claude"]?.frame = World.claudeA.offsetBy(dx: 2560, dy: 0)
    }
    let edge = World(features: claudeOn)
    edge.desk.wins["claude"]?.frame = CGRect(x: 900, y: 300, width: 360, height: 300)
    check(edge.register("claude").ack == .registered(.claude), "最小の大きさちょうどは登録できる")
    // 主ウインドウの条件はClaudeだけ（2.0のRex/Webは変えない）
    let rexAux = World(registered: false, features: claudeOn)
    rexAux.desk.notMain = ["rex", "web"]
    check(rexAux.register("rex").ack == .registered(.rex) && rexAux.register("web").ack == .registered(.web), "Rex/Webの登録条件は2.0のまま")
    // 閉じたClaudeは新しい窓を登録できる
    let gone = World(features: claudeOn, claude: true)
    gone.desk.wins["claude"]?.status = .gone
    check(gone.register("claude2").ack == .registered(.claude) && gone.engine.entries[.claude]?.window == gone.desk.ref("claude2"), "閉じたClaudeの窓は登録し直せる")
}

private func claudeShowTests() {
    let s = World(features: claudeOn, claude: true)
    let a = s.run(.showClaude)
    check(a.ack == .activated(.claude) && a.pad.cells == [0b011, 0b101, 0b010, 0b010] && a.screen == s.desk.screens[0].frame, "Claudeへ切替（緑・緑）")
    check(s.desk.wins["claude"]?.frame == World.rexB && s.desk.frontID == "claude", "ClaudeはRexと同じアプリ全体配置")
    check(s.desk.wins["rex"]?.frame == World.rexA && s.desk.wins["web"]?.frame == World.webA, "Claudeの切替で他の窓は動かさない")
    check(s.run(.showRex).ack == .activated(.rex) && s.desk.frontID == "rex" && s.desk.wins["claude"]?.frame == World.rexB, "Rexへ切替してもClaudeは動かさない")
    check(s.run(.showWeb).ack == .activated(.web) && s.run(.showClaude).ack == .activated(.claude) && s.desk.frontID == "claude", "Web→Claude")
    check(s.run(.showClaude).ack == .activated(.claude), "Claudeが手前でももう一度切替できる")
    check(s.desk.activations == ["claude", "rex", "web", "claude", "claude"], "前面にしたのは指定の窓だけ")
    check(s.desk.posts.isEmpty, "切替ではキーを送らない（Claudeにも、Rexの文字サイズも）")
    check(s.engine.entries[.claude]?.original == World.claudeA && s.engine.entries[.rex]?.original == World.rexA
        && s.engine.entries[.web]?.original == World.webA, "元の位置の記録は役割ごとに独立")
    let front = s.desk.frontID
    check(s.run(.restore).ack == .restored, "3つとも元に戻す")
    check(s.desk.wins["claude"]?.frame == World.claudeA && s.desk.wins["rex"]?.frame == World.rexA && s.desk.wins["web"]?.frame == World.webA
        && s.engine.entries.isEmpty && s.desk.frontID == front, "3つとも元の位置で登録を解除")
    check(s.run(.showClaude).ack == nil && s.desk.wins["claude"]?.frame == World.claudeA, "解除後のTは何もしない")

    // 未登録・閉じた・PID再利用
    let u = World(features: claudeOn)
    check(u.run(.showClaude).ack == nil && u.desk.moves.isEmpty && u.desk.activations.isEmpty, "Claude未登録なら何もしない")
    let g = World(features: claudeOn, claude: true)
    g.desk.wins["claude"] = nil
    check(g.run(.showClaude).ack == nil && g.engine.entries[.claude] == nil && g.desk.moves.isEmpty, "閉じたClaudeは登録を外す")
    check(g.run(.showRex).ack == .activated(.rex), "Claudeが閉じてもRexは使える")
    let p = World(features: claudeOn, claude: true)
    p.desk.wins["claude"]?.app = fakeApp(40, claudeID, "Claude", started: 2)
    check(p.run(.showClaude).ack == nil && p.engine.entries[.claude] == nil && p.desk.moves.isEmpty, "PIDが同じ別プロセスのClaudeは触らない")

    // 失敗は時間内に操作前へ戻す（合図なし）
    func fails(_ what: String, focusReturned: Int = 0, front: String = "mail", activated: Bool = true, _ setup: (World) -> Void) {
        let f = World(features: claudeOn, claude: true)
        setup(f)
        let o = f.run(.showClaude)
        check(o.ack == nil && !o.pad.ok && o.pad.cells.isEmpty, "\(what): 成功にしない")
        check(f.desk.wins["claude"]?.frame == World.claudeA, "\(what): 操作前の位置")
        check(f.desk.refocused == focusReturned && f.desk.frontID == front, "\(what): 前面")
        check(f.desk.activations.isEmpty == !activated, "\(what): 切替の有無")
        check(f.engine.entries[.claude]?.original == World.claudeA && f.engine.entries.count == 3, "\(what): 登録を保つ")
        check(f.desk.clock <= WorkspaceEngine.activationLimit + 0.2 && f.desk.posts.isEmpty, "\(what): 時間内に終わりキーは送らない")
    }
    fails("Claudeが前面にならない（時間切れ）") { $0.desk.activationDelay = nil }
    fails("Claudeの別の窓が前面", focusReturned: 1) { $0.desk.activatesWrongWindow = "claude2" }
    fails("別のデスクトップのClaude", focusReturned: 1) { $0.desk.onScreen = false }
    fails("利用者が別のアプリへ移った", front: "rex") { $0.desk.activatesWrongWindow = "rex" }
    fails("Claudeを配置できない", activated: false) { $0.desk.wins["claude"]?.stuckAt = World.rexB }
    fails("Claudeが応答しない", activated: false) { $0.desk.wins["claude"]?.status = .unresponsive }
    fails("Claudeにシート", activated: false) { $0.desk.wins["claude"]?.reject = "シート" }
    fails("画面が外れた", activated: false) {
        $0.desk.screens = [WorkspaceDisplay(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080), primaryTop: 1080)]
    }
    let c = World(features: claudeOn, claude: true)
    let o = c.run(.showClaude) { c.engine.cancel() }
    check(o.ack == nil && c.desk.wins["claude"]?.frame == World.claudeA && c.engine.entries.count == 3, "Claude切替中の中止は操作前へ戻す")

    // 元に戻す: Claudeだけ戻せなければ全部を操作前へ戻して登録を残す
    let r = World(features: claudeOn, claude: true)
    r.run(.showRex); r.run(.showClaude)
    r.desk.wins["claude"]?.stuckAt = World.claudeA
    check(r.run(.restore).ack == nil && r.engine.entries.count == 3, "Claudeを戻せなければ成功にしない")
    check(r.desk.wins["rex"]?.frame == World.rexB && r.desk.wins["claude"]?.frame == World.rexB && r.desk.wins["web"]?.frame == World.webA, "操作前の位置")
    r.desk.wins["claude"]?.stuckAt = nil
    check(r.run(.restore).ack == .restored && r.desk.wins["claude"]?.frame == World.claudeA, "再試行で戻せる")
    let k = World(features: claudeOn, claude: true)
    k.run(.showClaude)
    k.desk.wins["claude"] = nil
    check(k.run(.restore).ack == .restored && k.engine.entries.isEmpty, "閉じたClaudeは登録だけ解除し、残りを戻す")
}

/// Claudeが手前でも、Deskは移動・一覧・文字サイズなどのキーを一切送らない
private func claudeSafetyTests() {
    let sending = WorkspaceCommand.allCases.filter { $0.navigation != nil }
    let w = World(features: .all, claude: true)
    w.engine.rexBindingsReady = true
    check(w.run(.showClaude).ack == .activated(.claude) && w.desk.frontID == "claude", "Claudeが手前")
    for c in sending {
        for front in ["claude", "claude2"] {
            w.desk.frontID = front
            w.desk.posts = []
            check(w.run(c).ack == nil && w.desk.posts.isEmpty, "\(c): Claude（\(front)）が手前なら送らない")
        }
    }
    // 未登録のClaudeが手前でも同じ
    let u = World(features: .all)
    u.engine.rexBindingsReady = true
    u.desk.frontID = "claude"
    for c in sending { check(u.run(c).ack == nil, "\(c): 未登録のClaudeが手前なら送らない") }
    check(u.desk.posts.isEmpty, "未登録のClaudeにも送らない")
    // すべての操作をどの前面でも実行して、Claudeのプロセスへは1度も送らず、送るのは固定のキーだけ
    let all = World(features: .all, claude: true)
    all.engine.rexBindingsReady = true
    for c in WorkspaceCommand.allCases where c != .restore {
        for front in ["rex", "web", "claude", "claude2", "mail"] { all.desk.frontID = front; all.run(c) }
    }
    check(!all.desk.posts.isEmpty && !all.desk.posts.contains { $0.pid == 40 }, "Claudeへは何も送らない")
    check(all.desk.posts.allSatisfy { allowedStrokes.contains($0.stroke) && ($0.pid == 10 || $0.pid == 20) }, "送るのは固定のキーをRex/Chromeへだけ")
    check(!all.desk.posts.contains { $0.stroke.keyCode == UInt16(kVK_Return) || $0.stroke.keyCode == UInt16(kVK_ANSI_KeypadEnter) }, "Enterは送らない")
    check(all.engine.entries.count == 3, "Claudeの登録は保たれる")
    // 実機側でもClaudeへの送出は止める（送出はしない）
    check(!WorkspaceDesktop.mayPost(to: fakeApp(40, claudeID, "Claude")) && WorkspaceDesktop.mayPost(to: fakeApp(10, "example.unknown.rex", "Rex"))
        && WorkspaceDesktop.mayPost(to: fakeApp(20, chromeID, "Google Chrome")), "実機側の送り先確認")
}

// MARK: 2.1 Rexの文字サイズ

private func fontTests() {
    let font = WorkspaceFeatures(claude: false, rexFont: true)
    // オフなら送らない
    let off = World(features: claudeOn)
    off.desk.frontID = "rex"
    for c in [WorkspaceCommand.rexFontUp, .rexFontDown] { check(off.run(c).ack == nil, "\(c): オフなら拒否") }
    check(off.desk.posts.isEmpty, "文字サイズがオフなら送らない")

    // Rexの前／次の設定がなくても使える
    let w = World(features: font)
    check(!w.engine.rexBindingsReady, "前／次は未設定")
    for (c, up, key) in [(WorkspaceCommand.rexFontUp, true, kVK_ANSI_Equal), (.rexFontDown, false, kVK_ANSI_Minus)] {
        w.desk.frontID = "rex"
        w.desk.posts = []
        let o = w.run(c)
        check(o.ack == .rexFont(up: up) && o.pad.ok && o.pad.cells == [0b011, 0b101, 0b110, up ? 0b100 : 0b010], "\(c): 合図（黄・\(up ? "赤" : "緑")）")
        check(o.pad.cells != WorkspaceAck.sent(.rex).cells, "\(c): 移動の合図を使わない")
        check(w.desk.posts.count == 1 && w.desk.posts[0].pid == 10 && w.desk.posts[0].stroke == WorkspaceStroke(keyCode: UInt16(key), flags: .maskCommand),
              "\(c): ⌘\(up ? "=" : "-")を1回だけRexへ")
        for other in ["mail", "web", "rex2", "claude", "nameOnly"] {
            w.desk.frontID = other
            w.desk.posts = []
            check(w.run(c).ack == nil && w.desk.posts.isEmpty, "\(c): 前面が\(other)なら送らない")
        }
    }
    w.desk.frontID = "rex"
    w.desk.posts = []
    check(w.run(.rexPrevious).ack == nil && w.run(.rexNext).ack == nil && w.desk.posts.isEmpty, "前／次は設定確認まで送らないまま")
    check(w.desk.moves.isEmpty && w.desk.activations.isEmpty, "文字サイズでは窓も前面も変えない")
    // 切替のたびに自動で送らない
    w.run(.showRex); w.run(.showWeb); w.run(.showRex)
    check(w.desk.posts.isEmpty, "切替で文字サイズを自動送出しない")

    // 修飾キーが離れない → 時間切れで送らない（再送もしない）
    w.desk.frontID = "rex"
    w.desk.released = false
    let start = w.desk.clock
    check(w.run(.rexFontUp).ack == nil && w.desk.posts.isEmpty && w.desk.clock - start <= WorkspaceEngine.releaseLimit + 0.1, "時間切れなら送らない")
    let later = w.run(.rexFontUp) { w.desk.after(0.3) { w.desk.released = true } }
    check(later.ack == .rexFont(up: true) && w.desk.posts.count == 1, "離した後に1回だけ送る")
    // 待つ間に前面がClaudeへ変わった
    let x = World(features: .all, claude: true)
    x.desk.frontID = "rex"
    x.desk.released = false
    let o = x.run(.rexFontDown) { x.desk.after(0.2) { x.desk.frontID = "claude"; x.desk.released = true } }
    check(o.ack == nil && x.desk.posts.isEmpty, "待つ間にClaudeが手前になったら送らない")
    // 待機中の中止
    x.desk.frontID = "rex"
    x.desk.released = false
    check(x.run(.rexFontUp, during: { x.engine.cancel(); x.desk.released = true }).ack == nil && x.desk.posts.isEmpty, "中止後は送らない")
    // 送れなかったら失敗にし、再送しない
    let f = World(features: font)
    f.desk.frontID = "rex"
    f.desk.postFails = true
    check(f.run(.rexFontUp).ack == nil && f.desk.posts.count == 1, "送出失敗は合図なし・再送なし")
    // 未登録・応答なし・閉じた・許可なし
    let u = World(registered: false, features: font)
    u.desk.frontID = "rex"
    check(u.run(.rexFontUp).ack == nil && u.desk.posts.isEmpty, "Rex未登録なら送らない")
    let broken: [(String, (World) -> Void)] = [
        ("応答なし", { $0.desk.wins["rex"]?.status = .unresponsive }), ("閉じた", { $0.desk.wins["rex"]?.status = .gone }),
        ("シート表示中", { $0.desk.wins["rex"]?.reject = "シート" }), ("許可なし", { $0.desk.trusted = false }),
    ]
    for (what, setup) in broken {
        let v = World(features: font)
        v.desk.frontID = "rex"
        setup(v)
        check(v.run(.rexFontDown).ack == nil && v.desk.posts.isEmpty, "Rexが\(what)なら送らない")
    }
}

// MARK: 2.1 機能の切り替え

private func featureTests() {
    let w = World(features: claudeOn, claude: true)
    check(w.engine.update(WorkspaceFeatures()) != nil && w.engine.features == claudeOn && w.engine.entries[.claude] != nil, "Claude登録中はオフにしない")
    check(w.engine.update(.all) == nil && w.engine.features == .all, "オンへの追加はできる")
    check(w.engine.update(WorkspaceFeatures(claude: true, rexFont: false)) == nil, "文字サイズだけのオフはできる")
    w.run(.restore)
    check(w.engine.update(WorkspaceFeatures()) == nil && w.engine.features == WorkspaceFeatures(), "元に戻した後はオフにできる")
    let g = World(features: claudeOn, claude: true)
    g.desk.wins["claude"] = nil
    check(g.engine.update(WorkspaceFeatures()) == nil && g.engine.entries[.claude] == nil && g.engine.entries.count == 2, "閉じたClaudeは登録を外してオフ")
    let h = World(features: claudeOn, claude: true)
    h.engine.forget()
    check(h.engine.update(WorkspaceFeatures()) == nil, "登録だけ消去した後はオフにできる")
    // 実行中は切り替えない
    let b = World(features: claudeOn, claude: true)
    var refused = false
    b.run(.showClaude) { refused = b.engine.update(.all) != nil }
    check(refused && b.engine.features == claudeOn, "実行中は機能を切り替えない")
    // オフにした後の2.0の操作は変わらない
    let z = World(features: .all)
    check(z.engine.update(WorkspaceFeatures()) == nil, "登録なしならオフにできる")
    check(z.run(.showRex).ack == .activated(.rex) && z.run(.showClaude).ack == nil && z.desk.posts.isEmpty, "オフにした後のTは拒否")
    z.desk.frontID = "rex"
    check(z.run(.rexFontUp).ack == nil && z.run(.rexList).ack == .sent(.rex) && z.desk.posts.count == 1, "オフにした後もRexの一覧は送る")
}

// MARK: 合図（iPadへ）

private func ackTests() {
    let frame = CGRect(x: 0, y: 0, width: 2560, height: 1440)
    for ack in [WorkspaceAck.registered(.claude), .activated(.claude), .rexFont(up: true), .rexFont(up: false), .registered(.rex), .sent(.web), .restored] {
        let p = WorkspaceOutcome(ack: ack, message: "m", screen: frame).pad
        check(p.ok && p.cells == ack.cells && p.cells.count == 4 && p.seconds == WorkspaceAck.seconds && p.screen == frame && p.message == "m", "合図 \(ack)")
    }
    let ng = WorkspaceOutcome(ack: nil, message: "失敗", screen: frame).pad
    check(!ng.ok && ng.cells.isEmpty && ng.message == "失敗", "失敗は合図なし")
    let never = WorkspaceOutcome(ack: .sent(.claude), message: "", screen: frame).pad
    check(!never.ok && never.cells.isEmpty, "定義のない合図は成功にしない")
    // 成功の直後の失敗に前の合図が残らない（古い合図を使い回さない）
    let w = World(features: .all, claude: true)
    let ok = w.run(.showClaude)
    w.desk.frontID = "mail"
    w.desk.activationDelay = nil
    let bad = w.run(.showClaude)
    check(ok.pad.ok && bad.ack == nil && bad.pad.cells.isEmpty && w.desk.frontID == "mail", "失敗（時間切れ）に前の合図を使わない")
    w.desk.activationDelay = 0.1
    // 操作ごとの合図は1対1（2.0の合図は変えない）
    w.desk.frontID = "rex"
    let rexList = w.run(.rexList), up = w.run(.rexFontUp), down = w.run(.rexFontDown)
    check(rexList.ack == .sent(.rex) && up.ack == .rexFont(up: true) && down.ack == .rexFont(up: false), "Rexの一覧と文字サイズの合図")
    check(Set([rexList.pad.cells, up.pad.cells, down.pad.cells, ok.pad.cells]).count == 4, "移動・文字大・文字小・Claude切替の合図は別")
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
    for ack in [WorkspaceAck.registered(.rex), .activated(.web), .sent(.web), .restored,
                .registered(.claude), .activated(.claude), .rexFont(up: true), .rexFont(up: false)] {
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
