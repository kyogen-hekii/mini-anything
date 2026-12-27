import AppKit

// 読み取りスクロール（2.2のWeb・2.3のClaude Desktop）の試験。窓・時計・受信・送出はすべて偽物で、作った信号はどこにも送らない。

private var webChecks = 0, webFailures = 0
private func webCheck(_ ok: Bool, _ what: String) {
    webChecks += 1
    if !ok { webFailures += 1; print("FAIL WEBSCROLL \(what)") }
}

private final class FakeWeb: WebScrollBackend {
    static let app = WorkspaceApp(pid: 4242, started: 7, bundleID: "com.google.Chrome", path: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", name: "Google Chrome")
    static let window = WorkspaceWindow(raw: "web" as NSString)
    static let display = WorkspaceDisplay(frame: CGRect(x: 0, y: 0, width: 2560, height: 1440), primaryTop: 1440)
    static let frame = CGRect(x: 819, y: 32, width: 922, height: 1404)

    var keep: AnyObject?
    var clock = 100.0
    private var jobs: [(id: Int, at: Double, every: Double?, block: () -> Void)] = []
    private var nextJob = 0
    var isSmoothing = false
    var located: (windowID: CGWindowID, frame: CGRect)? = (77, FakeWeb.frame)
    var connected = true
    var front: pid_t? = 4242
    var at: CGPoint? = CGPoint(x: 1200, y: 700)
    var under: WebScrollHit? = WebScrollHit(windowID: 77, pid: 4242, frame: FakeWeb.frame)
    var modifiers = false
    var probeResult = WebScrollProbe.ok
    var probeDelay: Double? = 0.01  // nil=応答なし
    var probes = 0
    var tapAllowed = true, enabled = false
    var event: ((CGEvent) -> Bool)?, trouble: (() -> Void)?
    var posts: [(px: Int, pid: pid_t, id: CGWindowID, at: CGPoint, time: Double)] = []
    var postOK = true
    var lastHit: (at: CGPoint, time: Double)?
    var unchecked = 0  // その時刻・その位置の窓を確かめずに送った回数
    var echo: ((CGEvent) -> Void)?  // 送った信号が自分の受信へ戻る状況を作る
    var marker: CGRect?, cells: [Int] = []
    var asked: [WorkspaceKind] = []  // 配置先を問い合わせた枠
    var shows = 0, overlaps = 0      // 帯を出した回数と、前の帯を消さずに出した回数

    func now() -> Double { clock }
    private func add(_ delay: Double, _ every: Double?, _ block: @escaping () -> Void) -> Int {
        nextJob += 1
        jobs.append((nextJob, clock + delay, every, block))
        return nextJob
    }
    func every(_ seconds: Double, _ block: @escaping () -> Void) -> () -> Void {
        let id = add(seconds, seconds, block)
        return { [weak self] in self?.jobs.removeAll { $0.id == id } }
    }
    func soon(_ block: @escaping () -> Void) { _ = add(0, nil, block) }
    var timers: Int { jobs.filter { $0.every != nil }.count }

    /// 仮想時計を進め、時刻順に実行する
    func advance(_ seconds: Double) {
        let end = clock + seconds
        while let i = jobs.indices.filter({ jobs[$0].at <= end + 1e-9 }).min(by: { jobs[$0].at < jobs[$1].at }) {
            let j = jobs[i]
            clock = max(clock, j.at)
            if let e = j.every { jobs[i].at = clock + e } else { jobs.remove(at: i) }
            j.block()
        }
        clock = end
    }

    func locate(_ kind: WorkspaceKind, _ app: WorkspaceApp, _ display: WorkspaceDisplay) -> (windowID: CGWindowID, frame: CGRect)? {
        asked.append(kind)
        return located
    }
    func isConnected(_ display: WorkspaceDisplay) -> Bool { connected }
    func frontPID() -> pid_t? { front }
    func pointer() -> CGPoint? { at }
    func hit(_ p: CGPoint) -> WebScrollHit? { lastHit = (p, clock); return under }
    func modifiersDown() -> Bool { modifiers }
    func probe(_ t: WebScrollTarget, _ done: @escaping (WebScrollProbe) -> Void) {
        probes += 1
        guard let d = probeDelay else { return }
        let r = probeResult
        _ = add(d, nil) { done(r) }
    }
    func startTap(event: @escaping (CGEvent) -> Bool, trouble: @escaping () -> Void) -> Bool {
        guard tapAllowed else { return false }
        self.event = event; self.trouble = trouble; enabled = true
        return true
    }
    func stopTap() { event = nil; trouble = nil; enabled = false }
    var tapEnabled: Bool { enabled }
    func post(_ pixels: Int, to t: WebScrollTarget, at p: CGPoint) -> Bool {
        guard postOK else { return false }
        if lastHit?.at != p || lastHit?.time != clock { unchecked += 1 }
        posts.append((pixels, t.app.pid, t.windowID, p, clock))
        if let echo, let e = WebScrollDesktop.event(pixels, t, p) { echo(e) }
        return true
    }
    func showMarker(_ frame: CGRect, _ cells: [Int]) {
        shows += 1
        if marker != nil { overlaps += 1 }
        marker = frame; self.cells = cells
    }
    func hideMarker() { marker = nil }

    /// 受信したことにする。戻り値は「止めたか」。受信していなければ素通し
    func send(_ e: CGEvent) -> Bool { event?(e) ?? false }
    var total: Int { posts.reduce(0) { $0 + $1.px } }
}

private func wheel(_ lines: Int32 = -1, _ change: (CGEvent) -> Void = { _ in }) -> CGEvent {
    let e = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0)!
    e.location = CGPoint(x: 1200, y: 700)
    e.flags = []
    change(e)
    return e
}

private func started(_ setUp: (FakeWeb) -> Void = { _ in }) -> (FakeWeb, WebScrollSession) {
    let f = FakeWeb(), s = WebScrollSession(f)
    f.keep = s  // 呼び出しは弱参照のため、試験の間は必ず残す
    setUp(f)
    s.enable()
    s.arm(FakeWeb.app, FakeWeb.window, FakeWeb.display)
    f.advance(0.02)
    return (f, s)
}

/// 受信もタイマーも帯も残っていない
private func quiet(_ f: FakeWeb) -> Bool { !f.enabled && f.event == nil && f.marker == nil && f.timers == 0 }

func runWebScrollTests() {
    filterTests(); geometryTests(); authorizationTests(); timingTests(); stopTests(); postGuardTests(); staleTests(); escapeTests(); feedbackTests(); markerTests()
    claudeStartTests(); claudeWrongWindowTests(); claudeSwitchTests(); claudeStopTests(); claudeWorkspaceTests(); claudeSourceTests()
    guard webFailures == 0 else { print("FAIL WEBSCROLL (\(webFailures)/\(webChecks))"); exit(1) }
    print("PASS WEBSCROLL (\(webChecks) checks)")
}

private func filterTests() {
    func kind(_ e: CGEvent) -> WebScrollInput { WebScrollInput.classify(e) }
    for n: Int32 in [1, 2, 7, 40] {
        webCheck(kind(wheel(n)) == .pulse(1) && kind(wheel(-n)) == .pulse(-1), "量\(n)は符号だけにする")
    }
    webCheck(kind(wheel(-1) { $0.flags = .maskAlphaShift }) == .pulse(-1), "CapsLockは修飾に数えない")
    for m: CGEventFlags in [.maskShift, .maskControl, .maskAlternate, .maskCommand, .maskSecondaryFn] {
        webCheck(kind(wheel(-1) { $0.flags = m }) == .modified, "修飾キーつきは対象外 \(m.rawValue)")
    }
    webCheck(kind(wheel(-1) { $0.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1) }) == .continuous, "連続スクロールは対象外")
    webCheck(kind(wheel(-1) { $0.setIntegerValueField(.scrollWheelEventScrollPhase, value: 2) }) == .continuous, "指の段階つきは対象外")
    webCheck(kind(wheel(-1) { $0.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 1) }) == .continuous, "慣性は対象外")
    let pixel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -20, wheel2: 0, wheel3: 0)!
    pixel.flags = []
    webCheck(kind(pixel) == .continuous, "px単位の信号は対象外")
    let side = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: -1, wheel2: 1, wheel3: 0)!
    side.flags = []
    webCheck(kind(side) == .other, "横の成分があれば対象外")
    webCheck(kind(wheel(0)) == .other, "動きなしは対象外")
    webCheck(kind(wheel(-1) { $0.setIntegerValueField(.eventSourceUserData, value: DesktopControl.mark) }) == .own, "自分の印は無視")
    webCheck(DesktopControl.wheelStep(wheel(-1)) == -1 && DesktopControl.wheelStep(wheel(3)) == 1, "2.1の平滑化の判定は変えない")

    var old = Smoother(), out: [Int] = []
    old.push(-40)
    while old.pending != 0 { out.append(old.tick()) }
    webCheck(out == Array(repeating: -5, count: 8), "2.1の平滑化は8回のまま")
    old.push(9999)
    webCheck(old.pending == 240, "2.1の上限は240のまま")
}

private func geometryTests() {
    let t = WebScrollTarget(app: FakeWeb.app, window: FakeWeb.window, display: FakeWeb.display, windowID: 77, frame: FakeWeb.frame)
    func hit(_ id: CGWindowID = 77, _ pid: pid_t = 4242, _ r: CGRect = FakeWeb.frame) -> WebScrollHit { WebScrollHit(windowID: id, pid: pid, frame: r) }
    let p = CGPoint(x: 1200, y: 700)
    webCheck(t.covers(p, hit()), "登録した窓の上")
    webCheck(t.covers(CGPoint(x: 819, y: 32), hit()) && !t.covers(CGPoint(x: 818, y: 700), hit()) && !t.covers(CGPoint(x: 1741, y: 700), hit())
        && !t.covers(CGPoint(x: 1200, y: 31), hit()) && !t.covers(CGPoint(x: 1200, y: 1436), hit()), "窓の端")
    webCheck(!t.covers(p, nil) && !t.covers(p, hit(78)) && !t.covers(p, hit(77, 1)), "別の窓・別のアプリ・窓なし")
    webCheck(t.covers(p, hit(77, 4242, FakeWeb.frame.offsetBy(dx: 2, dy: 0))) && !t.covers(p, hit(77, 4242, FakeWeb.frame.offsetBy(dx: 3, dy: 0))), "窓が動いたら対象外")
    let m = WebScrollSession.markerRect
    webCheck(DesktopControl.padTarget(1)!.contains(m) && m.width / 8 == 16 && m.height == 16, "帯はWebの窓の中・16pxのマス8個")
    webCheck(!m.intersects(CGRect(x: 1152, y: 0, width: 256, height: 64)), "帯は従来の4色の合図と重ならない")
    webCheck(WebScrollSession.cells == [0b011, 0b101, 0b110, 0b001, 0b100, 0b010, 0b101, 0b011], "帯の色")
}

private func authorizationTests() {
    let f = FakeWeb(), s = WebScrollSession(f)
    webCheck(s.state == .off && !s.isOn && quiet(f), "起動時はオフ")
    s.arm(FakeWeb.app, FakeWeb.window, FakeWeb.display)
    webCheck(s.state == .off && quiet(f) && !f.send(wheel()), "オフのままWebへ切り替えても始めない")
    s.enable()
    webCheck(s.state == .waiting && quiet(f) && !f.send(wheel()) && f.probes == 0, "オンにしただけでは受信しない")
    s.arm(FakeWeb.app, FakeWeb.window, FakeWeb.display)
    webCheck(s.state == .checking && f.enabled && f.marker == nil && !f.send(wheel()), "最初の確認が済むまで帯を出さず素通し")
    f.advance(0.02)
    webCheck(s.state == .active && f.marker == CGRect(x: 1456, y: 1392, width: 128, height: 16) && f.cells == WebScrollSession.cells, "確認後に帯を出す")
    webCheck(f.send(wheel()), "動作中は1目盛りを受け取る")

    // 別の画面でも、その画面の同じ位置に帯を出す
    let right = WorkspaceDisplay(frame: CGRect(x: 2560, y: 0, width: 2560, height: 1440), primaryTop: 1440)
    s.arm(FakeWeb.app, FakeWeb.window, right); f.advance(0.02)
    webCheck(f.marker == CGRect(x: 4016, y: 1392, width: 128, height: 16), "右の画面の帯")

    func refused(_ why: WebScrollStop, _ what: String, app: WorkspaceApp = FakeWeb.app, display: WorkspaceDisplay = FakeWeb.display, _ setUp: @escaping (FakeWeb) -> Void = { _ in }) {
        let f = FakeWeb(), s = WebScrollSession(f)
        setUp(f); s.enable(); s.arm(app, FakeWeb.window, display); f.advance(1)
        webCheck(s.state == .waiting && s.lastStop == why && quiet(f) && !f.send(wheel()) && f.posts.isEmpty, "開始しない: \(what)")
    }
    func other(_ id: String, _ pid: pid_t = 4242) -> WorkspaceApp { WorkspaceApp(pid: pid, started: 7, bundleID: id, path: "/x", name: "Google Chrome") }
    refused(.ineligible, "Rex", app: other("example.rex"))
    refused(.ineligible, "ChromeのWebアプリ", app: other("com.google.Chrome.app.x"))
    refused(.ineligible, "Claude", app: other(WorkspaceKind.claudeBundleID))
    refused(.ineligible, "Desk自身", app: other("com.google.Chrome", getpid()))
    refused(.ineligible, "2560×1440以外", display: WorkspaceDisplay(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080), primaryTop: 1080))
    refused(.ineligible, "画面なし") { $0.connected = false }
    refused(.smoothing, "平滑化と同時") { $0.isSmoothing = true }
    refused(.focus, "手前が別のアプリ") { $0.front = 1 }
    refused(.ambiguous, "窓を特定できない") { $0.located = nil }
    refused(.tap, "受信を開始できない") { $0.tapAllowed = false }
    refused(.window, "確認で不一致") { $0.probeResult = .changed(.window) }
}

private func timingTests() {
    for sign: Int32 in [-1, 1] {
        let (f, s) = started(), t0 = f.clock
        webCheck(f.send(wheel(sign * 9)) && f.posts.isEmpty, "受信の処理中には送らない")
        f.advance(0.0501)
        webCheck(f.posts.map(\.px) == [7, 7, 6].map { $0 * Int(sign) }, "1目盛りは20px・3回・向きを保つ \(f.posts.map(\.px))")
        webCheck(f.posts.allSatisfy { $0.time - t0 <= 0.0501 }, "約50ms以内")
        f.advance(1)
        webCheck(f.posts.count == 3 && f.timers == 1, "送り終えたら60Hzの処理を止める")
        webCheck(s.stats == .init(received: 1, sent: 3, pixels: 20, passed: 0, trimmed: 0), "カウンター")
    }
    // iPadの想定: 40ms間隔で8目盛り
    let (f, s) = started(), t0 = f.clock
    for _ in 0..<8 { webCheck(f.send(wheel()), "連続した目盛り"); f.advance(0.04) }
    f.advance(0.05)
    webCheck(f.total == -160 && f.posts.last!.time - t0 <= 0.04 * 7 + 0.0667, "8目盛りで正確に160px・遅れを残さない \(f.total)")
    webCheck(f.posts.allSatisfy { abs($0.px) <= 14 } && s.stats.trimmed == 0, "1回の量が跳ねない")

    // まとめて届いてもためる量に上限がある
    let (g, u) = started()
    for _ in 0..<50 { _ = g.send(wheel()) }
    g.advance(1)
    webCheck(g.total == -WebScrollSession.limit && u.stats.trimmed == 45 && g.posts.count == 3, "上限100px \(g.total)")

    // 反転は残りを捨てて新しい向きだけ
    let (h, _) = started()
    _ = h.send(wheel(-1)); h.advance(0.017); _ = h.send(wheel(1)); h.advance(1)
    webCheck(h.posts.map(\.px) == [-7, 7, 7, 6], "反転 \(h.posts.map(\.px))")

    // 処理が詰まった後に、古い分をまとめて動かさない
    let (k, _) = started()
    webCheck(k.send(wheel()), "詰まる前に受け取る")
    k.clock += 0.4; k.advance(0.5)
    webCheck(k.posts.isEmpty, "古い分は捨てる")
    webCheck(k.send(wheel()), "その後の目盛りは受け取る")
    k.advance(0.1)
    webCheck(k.total == -20, "新しい分だけ動かす")
}

private func stopTests() {
    // 受け取った直後に止める。残りは送らず、受信・帯・タイマーを残さない
    func stops(_ why: WebScrollStop, _ what: String, state: WebScrollSession.State = .waiting, _ act: (FakeWeb, WebScrollSession) -> Void) {
        let (f, s) = started()
        _ = f.send(wheel()); f.advance(0.017)
        let n = f.posts.count
        webCheck(n == 1 && f.marker != nil, "停止前は動作中: \(what)")
        act(f, s)
        f.advance(0.2)
        webCheck(s.state == state && s.lastStop == why && quiet(f), "停止: \(what) \(s.state) \(String(describing: s.lastStop))")
        webCheck(!f.send(wheel()), "停止後は素通し: \(what)")
        f.front = 4242; f.probeResult = .ok; f.connected = true
        f.advance(5)
        webCheck(s.state == state && quiet(f), "自動で再開しない: \(what)")
    }
    stops(.command, "ワークスペースの操作") { _, s in s.stop(.command) }
    stops(.off, "チェックを外す", state: .off) { _, s in s.disable() }
    stops(.screen, "画面の変更") { _, s in s.stop(.screen) }
    stops(.tap, "受信の停止通知") { f, _ in f.trouble?() }
    stops(.tap, "受信が無効になっていた") { f, _ in f.enabled = false }
    stops(.focus, "手前のアプリの変更") { f, _ in f.front = 1 }
    stops(.focus, "同じアプリの別の窓") { f, _ in f.probeResult = .changed(.focus) }
    stops(.window, "窓の移動") { f, _ in f.probeResult = .changed(.window) }
    stops(.screen, "画面が外れた") { f, _ in f.connected = false }

    // 止めた瞬間に送出が止まる
    for act in [{ (f: FakeWeb, s: WebScrollSession) in s.stop(.command) }, { f, s in s.disable() }, { f, s in f.trouble?() }, { f, s in f.front = 1 }] {
        let (f, s) = started()
        _ = f.send(wheel()); f.advance(0.017)
        act(f, s); f.advance(1)
        webCheck(f.posts.count == 1, "残りの12〜13pxを送らない")
    }
    // 送る直前の確認: 窓を外れた・別の窓が重なった・修飾キー・ポインタ不明・送出失敗
    for (what, act) in [("窓の外", { $0.at = CGPoint(x: 10, y: 10) }), ("別の窓", { $0.under = WebScrollHit(windowID: 5, pid: 4242, frame: FakeWeb.frame) }),
                        ("修飾キー", { $0.modifiers = true }), ("ポインタ不明", { $0.at = nil }), ("送出失敗", { $0.postOK = false })] as [(String, (FakeWeb) -> Void)] {
        let (f, s) = started()
        _ = f.send(wheel()); act(f); f.advance(1)
        webCheck(f.posts.isEmpty && f.timers == 1 && s.state == .active, "送る直前に中止: \(what)")
    }
    // 受信時の確認
    for (what, act) in [("窓の外", { (f: FakeWeb) in f.under = nil }), ("別のアプリの窓", { f in f.under = WebScrollHit(windowID: 77, pid: 9, frame: FakeWeb.frame) }),
                        ("手前が別のアプリ", { f in f.front = 9 })] as [(String, (FakeWeb) -> Void)] {
        let (f, s) = started()
        act(f)
        webCheck(!f.send(wheel()) && s.stats.passed == 1 && s.stats.received == 0, "素通し: \(what)")
        f.advance(0.1)
        webCheck(f.posts.isEmpty, "素通しのとき何も送らない: \(what)")
    }
    // トラックパッドに切り替えたら残りを捨てる
    let (f, _) = started()
    webCheck(f.send(wheel()), "切り替える前は受け取る")
    webCheck(!f.send(wheel(-1) { $0.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1) }), "連続スクロールは素通し")
    f.advance(1)
    webCheck(f.posts.isEmpty, "残りを捨てる")

    // 10分
    let (g, s) = started()
    g.advance(500); webCheck(s.state == .active, "10分未満は続ける")
    _ = g.send(wheel()); g.advance(590); webCheck(s.state == .active && g.marker != nil, "使うと延びる")
    _ = g.send(wheel(-1) { $0.flags = .maskCommand }); g.advance(11)
    webCheck(s.state == .waiting && s.lastStop == .idle && quiet(g), "10分で停止（素通しの信号では延びない）")
    s.arm(FakeWeb.app, FakeWeb.window, FakeWeb.display); g.advance(0.02)
    webCheck(s.state == .active && s.stats == .init(), "もう一度切り替えると始まる")
}

/// 1目盛りを3回に分けて送る途中で状況が変わったとき。確認は受信時の1度だけでなく、送るたびに行う
private func postGuardTests() {
    // ポインタが同じ窓の中で動いたら、その都度、今の位置の窓を確かめて今の位置へ送る
    let (m, _) = started()
    let path = [CGPoint(x: 1200, y: 700), CGPoint(x: 900, y: 100), CGPoint(x: 1700, y: 1400)]
    webCheck(m.send(wheel()) && m.lastHit?.at == path[0], "受信時は信号の位置の窓を確かめる")
    for p in path { m.at = p; m.advance(0.017) }
    webCheck(m.posts.map { $0.at } == path && m.total == -20 && m.unchecked == 0, "送るたびに今の位置の窓を確かめる \(m.posts.map { $0.at }) \(m.unchecked)")

    func restore(_ f: FakeWeb) {
        f.at = CGPoint(x: 1200, y: 700); f.modifiers = false; f.postOK = true
        f.under = WebScrollHit(windowID: 77, pid: 4242, frame: FakeWeb.frame)
    }
    let changes: [(String, (FakeWeb) -> Void)] = [
        ("ポインタが窓の外へ", { $0.at = CGPoint(x: 10, y: 10) }),
        ("ポインタ不明", { $0.at = nil }),
        ("同じアプリの別の窓が重なる", { $0.under = WebScrollHit(windowID: 5, pid: 4242, frame: FakeWeb.frame) }),
        ("窓番号は同じで別のプロセス", { $0.under = WebScrollHit(windowID: 77, pid: 9, frame: FakeWeb.frame) }),
        ("窓が動いた", { $0.under = WebScrollHit(windowID: 77, pid: 4242, frame: FakeWeb.frame.offsetBy(dx: 3, dy: 0)) }),
        ("窓なし", { $0.under = nil }),
        ("修飾キー", { $0.modifiers = true }),
        ("送出側の確認で拒否", { $0.postOK = false }),
    ]
    for (what, change) in changes {
        let (f, s) = started()
        _ = f.send(wheel()); f.advance(0.017)
        webCheck(f.posts.map { $0.px } == [-7], "変わる前に1回送る: \(what)")
        change(f); f.advance(0.1)
        webCheck(f.posts.count == 1 && s.stats.sent == 1 && s.stats.pixels == 7 && f.timers == 1 && s.state == .active, "途中で中止: \(what)")
        restore(f); f.advance(0.2)
        webCheck(f.posts.count == 1, "元に戻っても残りを送らない: \(what)")
        webCheck(f.send(wheel()), "次の目盛りは受け取る: \(what)")
        f.advance(0.1)
        webCheck(f.posts.map { $0.px } == [-7, -7, -7, -6] && f.unchecked == 0, "次の目盛りは20pxだけ: \(what)")
    }
    // 手前のアプリが変わったら（不明も含む）残りを送らず停止し、戻っても再開しない
    let fronts: [pid_t?] = [nil, 1, getpid()]
    for front in fronts {
        let (f, s) = started()
        _ = f.send(wheel()); f.advance(0.017)
        f.front = front; f.advance(0.1)
        webCheck(f.posts.count == 1 && s.state == .waiting && s.lastStop == .focus && quiet(f), "途中で手前が変わる \(String(describing: front))")
        f.front = 4242; f.advance(1)
        webCheck(f.posts.count == 1 && !f.send(wheel()) && quiet(f), "手前に戻っても再開しない \(String(describing: front))")
    }
}

private func staleTests() {
    // 応答が途切れたら帯を消して素通し。戻れば再開し、2秒で停止
    let (f, s) = started()
    f.probeResult = .unknown
    f.advance(0.9)
    webCheck(s.state == .paused && f.marker == nil && !f.send(wheel()), "応答待ちの間は帯なし・素通し")
    f.probeResult = .ok; f.advance(0.3)
    webCheck(s.state == .active && f.marker != nil && f.send(wheel()), "応答が戻れば再開")
    f.probeDelay = nil; f.advance(2.5)
    webCheck(s.state == .waiting && s.lastStop == .unresponsive && quiet(f), "2秒確認できなければ停止")

    // 遅すぎる結果は使わない。問い合わせは重ねない
    let (g, u) = started { $0.probeDelay = 0.7 }
    g.advance(1.2)
    webCheck(u.state != .active && g.marker == nil && g.probes <= 2, "遅い結果では始めない \(u.state) \(g.probes)")

    // 止めた後に届いた古い結果は無視
    let (h, v) = started { $0.probeDelay = 0.3 }
    v.stop(.command); h.advance(1)
    webCheck(v.state == .waiting && quiet(h), "停止後の古い結果で帯を出さない")
    let (k, w) = started { $0.probeDelay = 0.3 }
    k.probeResult = .changed(.focus); w.arm(FakeWeb.app, FakeWeb.window, FakeWeb.display); k.probeResult = .ok
    let old = k.trouble; w.arm(FakeWeb.app, FakeWeb.window, FakeWeb.display); old?()
    k.advance(0.35)
    webCheck(w.state == .active, "前回の結果や停止通知で今回を止めない \(w.state)")
}

private func escapeTests() {
    // 実際に送る信号の中身（作るだけで送らない）
    let t = WebScrollTarget(app: FakeWeb.app, window: FakeWeb.window, display: FakeWeb.display, windowID: 77, frame: FakeWeb.frame)
    let p = CGPoint(x: 1200, y: 700)
    webCheck(WebScrollDesktop.event(0, t, p) == nil, "0pxは作らない")
    for px in [-7, 6, 7, -6, 14, -14] {
        guard let e = WebScrollDesktop.event(px, t, p),
              let plain = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(px), wheel2: 0, wheel3: 0)
        else { webCheck(false, "信号の作成"); return }
        plain.location = p; plain.flags = []
        // 送り先の窓はWindowServerが位置から決める。窓番号もプロセスも書き込まない
        for field: CGEventField in [.mouseEventWindowUnderMousePointer, .mouseEventWindowUnderMousePointerThatCanHandleThisEvent, .eventTargetUnixProcessID] {
            let v = e.getIntegerValueField(field)
            webCheck(v == plain.getIntegerValueField(field) && v != 77 && v != 4242, "送り先を上書きしない \(field.rawValue)=\(v)")
        }
        webCheck(e.getIntegerValueField(.scrollWheelEventScrollPhase) == 0 && e.getIntegerValueField(.scrollWheelEventMomentumPhase) == 0
            && e.getIntegerValueField(.scrollWheelEventPointDeltaAxis3) == 0, "指の段階・慣性・3つ目の軸なし \(px)")
        webCheck(e.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1) * Double(px) >= 0
            && e.getIntegerValueField(.scrollWheelEventDeltaAxis1) * Int64(px) >= 0, "行単位の値と向きが食い違わない \(px)")
        webCheck(e.type == .scrollWheel && e.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == Int64(px)
            && e.getIntegerValueField(.scrollWheelEventIsContinuous) == 1 && e.getIntegerValueField(.scrollWheelEventPointDeltaAxis2) == 0, "px単位の縦だけ \(px)")
        webCheck(e.location == p && e.flags.intersection(DesktopControl.mods).isEmpty
            && e.getIntegerValueField(.eventSourceUserData) == DesktopControl.mark, "位置・修飾なし・印")
        webCheck(WebScrollInput.classify(e) == .own && DesktopControl.wheelStep(e) == 0, "Webスクロールも平滑化も自分の信号に触れない")
        // 自分の信号が戻ってきても、止めず・数えず・増やさない
        let (f, s) = started()
        for _ in 0..<20 { webCheck(!f.send(e), "自分の信号は素通し") }
        f.advance(1)
        webCheck(f.posts.isEmpty && s.stats == .init() && s.state == .active, "自分の信号で増えない")
    }
    // 送るのは登録した窓の上だけ
    let (f, _) = started()
    for _ in 0..<5 { _ = f.send(wheel()); f.advance(0.05) }
    webCheck(!f.posts.isEmpty && f.posts.allSatisfy { $0.pid == 4242 && $0.id == 77 && FakeWeb.frame.contains($0.at) }, "送り先と位置")

    // 実機側のコード。postToPidはWindowServerの振り分けを通らず画面が動かなかったため、.cgSessionEventTapの1か所だけにする
    // 実物のpostは、確認が壊れていると本当に送ってしまうため呼ばず、書かれている内容だけを見る
    let sources = ["Mac/WebScroll.swift", "Mac/WebScrollCore.swift"].compactMap { try? String(contentsOfFile: $0, encoding: .utf8) }
    let code = sources.map(withoutComments).joined()
    webCheck(sources.count == 2 && code.components(separatedBy: ".post(tap:").count == 2 && code.contains(".post(tap:.cgSessionEventTap)")
        && code.components(separatedBy: "backend.post(").count == 2, "送出は.cgSessionEventTapへの1か所だけ")
    for banned in ["postToPid(", "cghidEventTap", "cgAnnotatedSessionEventTap", "mouseEventWindowUnderMousePointer", "eventTargetUnixProcessID"] {
        webCheck(!code.contains(banned), "使わない: \(banned)")
    }
    // 全体へ流す以上、送る側でも直前に確かめる
    let parts = (sources.first ?? "").components(separatedBy: "// MARK: 送出")
    let sending = parts.count == 2 ? withoutComments(parts[1].components(separatedBy: "// MARK: 帯")[0]) : ""
    webCheck(sending.contains(".post(tap:"), "送出の区画")
    for needed in ["processStart(", "frontPID()", "pointer()", "modifiersDown()", "covers(", "hit("] {
        webCheck(sending.contains(needed), "送る直前の確認: \(needed)")
    }
    webCheck(code.components(separatedBy: "tapCreate(").count == 2 && !code.contains("keyDown") && !code.contains("UserDefaults"), "受信はスクロールの1つだけ・設定を保存しない")

    // 実機側を作っただけでは、受信も表示もしない
    let real = WebScrollDesktop(DesktopControl())
    webCheck(!real.tapEnabled && !real.isSmoothing, "作っただけでは受信しない")
}

/// 行末までの注釈と空白を除く。注釈に書いた名前や書式の違いで判定を変えない
private func withoutComments(_ s: String) -> String {
    s.components(separatedBy: "\n").map { $0.components(separatedBy: "//")[0] }.joined(separator: "\n").filter { !$0.isWhitespace }
}

/// .cgSessionEventTapへ送った信号は自分の受信にも戻る。その場で戻っても後から戻っても、止めず・増やさず・残りを捨てない
private func feedbackTests() {
    for later in [false, true] {
        let (f, s) = started()
        var echoed = 0, stopped = 0
        f.echo = { [unowned f] e in
            let back: () -> Void = { echoed += 1; if f.send(e) { stopped += 1 } }
            if later { f.soon(back) } else { back() }
        }
        for _ in 0..<3 { webCheck(f.send(wheel()), "戻る信号があっても目盛りを受け取る"); f.advance(0.1) }
        f.advance(1)
        webCheck(f.posts.map { $0.px } == [-7, -7, -6, -7, -7, -6, -7, -7, -6], "戻った信号で増減しない \(f.posts.map { $0.px })")
        webCheck(echoed == 9 && stopped == 0, "戻った信号はすべて素通し \(echoed) \(stopped)")
        webCheck(s.stats == .init(received: 3, sent: 9, pixels: 60, passed: 0, trimmed: 0) && s.state == .active && f.timers == 1, "戻った信号を数えない \(s.stats)")
    }
    // 途中で修飾キーが付いても、手前のアプリが変わっていても、印だけで自分の信号と分かる
    let t = WebScrollTarget(app: FakeWeb.app, window: FakeWeb.window, display: FakeWeb.display, windowID: 77, frame: FakeWeb.frame)
    guard let e = WebScrollDesktop.event(-7, t, CGPoint(x: 1200, y: 700)) else { webCheck(false, "信号の作成"); return }
    e.flags = .maskCommand
    let (f, s) = started()
    f.front = 1
    webCheck(WebScrollInput.classify(e) == .own && !f.send(e) && s.stats == .init(), "印を最初に見る")

    // 印のないほかの信号は変えずに通し、何も送らない
    let (g, u) = started()
    let pixel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -20, wheel2: 0, wheel3: 0)!
    pixel.flags = []
    let side = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: 0, wheel2: 1, wheel3: 0)!
    side.flags = []
    for other in [pixel, side, wheel(-1) { $0.flags = .maskShift }] { webCheck(!g.send(other), "ほかの入力は素通し") }
    g.advance(1)
    webCheck(g.posts.isEmpty && u.stats.passed == 3 && u.stats.received == 0 && u.state == .active, "ほかの入力で何も送らない")
}

private func markerTests() {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 128, pixelsHigh: 16, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let swatch = PadKeys.Swatch(frame: NSRect(x: 0, y: 0, width: 128, height: 16))
    swatch.cells = WebScrollSession.cells
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    swatch.draw(swatch.bounds)
    NSGraphicsContext.restoreGraphicsState()
    for (i, c) in [3, 5, 6, 1, 4, 2, 5, 3].enumerated() {
        for (x, y) in [(0, 0), (8, 8), (15, 15)] {
            var p = [Int](repeating: 0, count: 4)
            rep.getPixel(&p, atX: i * 16 + x, y: y)
            webCheck(p[0] == (c >> 2 & 1) * 255 && p[1] == (c >> 1 & 1) * 255 && p[2] == (c & 1) * 255, "帯の色 \(i)")
        }
    }
    let (_, s) = started()
    webCheck(s.summary.hasPrefix("● 動作中"), "動作中の表示")
    s.stop(.focus)
    webCheck(s.summary.hasPrefix("○ 待機中") && s.summary.contains("⌃⌥⇧2"), "待機中の表示")
    s.disable()
    webCheck(s.summary.hasPrefix("○ オフ"), "オフの表示")
}

// MARK: Claude Desktop（2.3）

private enum FakeClaude {
    static let app = WorkspaceApp(pid: 5151, started: 9, bundleID: "com.anthropic.claudefordesktop", path: "/Applications/Claude.app/Contents/MacOS/Claude", name: "Claude")
    static let window = WorkspaceWindow(raw: "claude" as NSString)
    static let frame = CGRect(x: 758, y: 32, width: 1044, height: 1404)
    static let hit = WebScrollHit(windowID: 88, pid: 5151, frame: frame)
    static let cells = [6, 2, 4, 3, 5, 1, 2, 6]
    static let marker = CGRect(x: 600, y: 1392, width: 128, height: 16)  // 左下基準。上からはy=32

    /// Claudeの窓が手前で、ポインタがその上にある状態
    static func front(_ f: FakeWeb) { f.front = app.pid; f.located = (88, frame); f.under = hit }
    static func arm(_ s: WebScrollSession) { s.arm(app, window, FakeWeb.display, as: .claude) }
}

private func startedClaude(_ setUp: (FakeWeb) -> Void = { _ in }) -> (FakeWeb, WebScrollSession) {
    let f = FakeWeb(), s = WebScrollSession(f)
    f.keep = s
    FakeClaude.front(f); setUp(f)
    s.enable()
    FakeClaude.arm(s)
    f.advance(0.02)
    return (f, s)
}

private func claudeStartTests() {
    let f = FakeWeb(), s = WebScrollSession(f)
    FakeClaude.front(f)
    FakeClaude.arm(s)
    webCheck(s.state == .off && quiet(f) && !f.send(wheel()), "Claude: オフのまま切り替えても始めない")
    s.enable()
    webCheck(quiet(f) && !f.send(wheel()), "Claude: オンにしただけでは受信しない")
    FakeClaude.arm(s)
    webCheck(s.state == .checking && f.marker == nil && !f.send(wheel()), "Claude: 最初の確認が済むまで帯を出さず素通し")
    f.advance(0.02)
    webCheck(s.state == .active && f.marker == FakeClaude.marker && f.cells == FakeClaude.cells, "Claude: 確認後に専用の帯 \(String(describing: f.marker)) \(f.cells)")
    webCheck(f.asked == [.claude] && s.target?.kind == .claude && s.target?.frame == FakeClaude.frame, "Claude: Claudeの枠で確かめる")
    webCheck(s.summary.hasPrefix("● 動作中（Claude"), "Claude: 動作中の表示")

    // 物理量はWebと同じ20px・3回
    for sign: Int32 in [-1, 1] {
        let (f, s) = startedClaude()
        webCheck(f.send(wheel(sign * 9)), "Claude: 1目盛りを受け取る")
        f.advance(1)
        webCheck(f.posts.map(\.px) == [7, 7, 6].map { $0 * Int(sign) } && f.unchecked == 0, "Claude: 1目盛りは20px \(f.posts.map(\.px))")
        webCheck(f.posts.allSatisfy { $0.pid == 5151 && $0.id == 88 && FakeClaude.frame.contains($0.at) }, "Claude: 送り先は登録した窓だけ")
        webCheck(s.stats == .init(received: 1, sent: 3, pixels: 20, passed: 0, trimmed: 0), "Claude: カウンター")
    }
    webCheck(WebScrollSession.step == 20 && WebScrollSession.frames == 3 && WebScrollSession.limit == 100, "量・回数・上限は変えない")

    // 別の画面でも、その画面の同じ位置
    let (g, u) = startedClaude()
    u.arm(FakeClaude.app, FakeClaude.window, WorkspaceDisplay(frame: CGRect(x: 2560, y: 0, width: 2560, height: 1440), primaryTop: 1440), as: .claude)
    g.advance(0.02)
    webCheck(g.marker == CGRect(x: 3160, y: 1392, width: 128, height: 16), "Claude: 右の画面の帯")

    // 帯の規約
    let c = WebScrollSession.claudeMarkerRect, w = WebScrollSession.markerRect
    webCheck(c == CGRect(x: 600, y: 32, width: 128, height: 16) && w == CGRect(x: 1456, y: 32, width: 128, height: 16), "帯の位置")
    webCheck(PadLayout.ax(FakeClaude.marker, primaryTop: 1440) == c, "帯は画面の上から32")
    webCheck(DesktopControl.padTarget(WorkspaceKind.claude.layout) == FakeClaude.frame && c.maxX <= FakeClaude.frame.minX, "Claudeの帯は枠の左外")
    webCheck(!c.intersects(w) && !c.intersects(CGRect(x: 1152, y: 0, width: 256, height: 64)) && !c.intersects(FakeWeb.frame), "Webの帯・4色の合図・Webの窓と重ならない")
    webCheck(WebScrollSession.claudeCells == FakeClaude.cells && FakeClaude.cells.count == 8
        && zip(FakeClaude.cells, WebScrollSession.cells).allSatisfy { $0 != $1 }, "Claudeの帯はWebとすべてのマスが違う")
    webCheck(WebScrollSession.marker(.web)?.cells == [3, 5, 6, 1, 4, 2, 5, 3] && WebScrollSession.marker(.web)?.rect == w
        && WebScrollSession.marker(.claude)?.rect == c && WebScrollSession.marker(.rex) == nil, "枠ごとの帯。Rexにはない")
}

private func claudeWrongWindowTests() {
    // 開始しない組み合わせ
    func refused(_ why: WebScrollStop, _ what: String, as kind: WorkspaceKind = .claude, app: WorkspaceApp = FakeClaude.app,
                 display: WorkspaceDisplay = FakeWeb.display, _ setUp: @escaping (FakeWeb) -> Void = { _ in }) {
        let f = FakeWeb(), s = WebScrollSession(f)
        FakeClaude.front(f); f.front = app.pid; setUp(f)
        s.enable(); s.arm(app, FakeClaude.window, display, as: kind); f.advance(1)
        webCheck(s.state == .waiting && s.lastStop == why && quiet(f) && f.shows == 0 && !f.send(wheel()) && f.posts.isEmpty,
                 "Claude: 開始しない: \(what) \(String(describing: s.lastStop))")
    }
    func other(_ id: String, _ name: String = "Claude", pid: pid_t = 5151) -> WorkspaceApp { WorkspaceApp(pid: pid, started: 9, bundleID: id, path: "/x", name: name) }
    refused(.ineligible, "Chromeの窓をClaudeの枠で", app: other("com.google.Chrome", "Google Chrome"))
    refused(.ineligible, "Claudeの窓をWebの枠で", as: .web)
    refused(.ineligible, "名前だけClaude", app: other("com.example.claude"))
    refused(.ineligible, "ChromeのClaude Webアプリ", app: other("com.google.Chrome.app.claude"))
    for id in ["com.anthropic.claudefordesktop.helper", "com.anthropic.claudeForDesktop", "com.anthropic.claude", ""] {
        refused(.ineligible, "バンドルIDが完全一致しない \(id)", app: other(id))
    }
    refused(.ineligible, "Desk自身", app: other("com.anthropic.claudefordesktop", pid: getpid()))
    for app in [other("example.rex", "Rex"), FakeClaude.app, FakeWeb.app] { refused(.ineligible, "Rexの枠は常に対象外 \(app.name)", as: .rex, app: app) }
    refused(.ineligible, "Webの枠の大きさ") { $0.located = (88, FakeWeb.frame) }
    refused(.ineligible, "2560×1440以外", display: WorkspaceDisplay(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080), primaryTop: 1080))
    refused(.ineligible, "画面なし") { $0.connected = false }
    refused(.smoothing, "平滑化と同時") { $0.isSmoothing = true }
    refused(.focus, "手前がRex") { $0.front = 10 }
    refused(.ambiguous, "窓を特定できない") { $0.located = nil }
    refused(.tap, "受信を開始できない") { $0.tapAllowed = false }
    refused(.window, "確認で不一致") { $0.probeResult = .changed(.window) }
    refused(.focus, "Claudeの別の窓が手前") { $0.probeResult = .changed(.focus) }

    // Rexは同じ位置と大きさに置かれる。窓番号とプロセスで見分け、信号に触れない
    let wrong: [(String, WebScrollHit?)] = [
        ("同じ枠のRex", WebScrollHit(windowID: 66, pid: 10, frame: FakeClaude.frame)),
        ("同じ枠の別のClaudeの窓", WebScrollHit(windowID: 89, pid: 5151, frame: FakeClaude.frame)),
        ("Claudeの小さな窓", WebScrollHit(windowID: 90, pid: 5151, frame: CGRect(x: 1000, y: 600, width: 500, height: 200))),
        ("窓番号は同じで別のプロセス", WebScrollHit(windowID: 88, pid: 10, frame: FakeClaude.frame)),
        ("Webの窓", WebScrollHit(windowID: 77, pid: 4242, frame: FakeWeb.frame)),
        ("動いた後の窓", WebScrollHit(windowID: 88, pid: 5151, frame: FakeClaude.frame.offsetBy(dx: 3, dy: 0))),
        ("窓なし", nil),
    ]
    for (what, under) in wrong {
        let (f, s) = startedClaude()
        f.under = under
        webCheck(!f.send(wheel()) && s.stats.passed == 1 && s.stats.received == 0, "Claude: 素通し: \(what)")
        f.advance(0.1)
        webCheck(f.posts.isEmpty, "Claude: 素通しのとき何も送らない: \(what)")
        // 1目盛りの途中で重なったら残りを送らない
        let (g, u) = startedClaude()
        _ = g.send(wheel()); g.advance(0.017)
        g.under = under; g.advance(0.2); g.under = FakeClaude.hit; g.advance(0.2)
        webCheck(g.posts.map(\.px) == [-7] && u.state == .active && g.timers == 1, "Claude: 途中で中止: \(what)")
    }
    // Claudeの枠の中でWebの枠の外（左右の端）はClaudeだけ。帯の上は枠の外なのでどちらも対象外
    for (x, inClaude) in [(CGFloat(770), true), (1790, true), (757, false), (1802, false), (664, false)] {
        let (f, _) = startedClaude(), p = CGPoint(x: x, y: 40)
        webCheck(f.send(wheel(-1) { $0.location = p }) == inClaude, "Claudeの枠の端 \(x)")
        let (g, _) = started()
        webCheck(!g.send(wheel(-1) { $0.location = p }), "Webの枠は広げない \(x)")
    }
    // トラックパッドと修飾キーは素通し
    let (f, s) = startedClaude()
    webCheck(!f.send(wheel(-1) { $0.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1) }) && !f.send(wheel(-1) { $0.flags = .maskCommand }), "Claude: ほかの入力は素通し")
    f.advance(0.1)
    webCheck(f.posts.isEmpty && s.stats.passed == 2, "Claude: ほかの入力で何も送らない")
}

private func claudeSwitchTests() {
    // Web → Claude → Web。帯は常に1つだけで、前の窓の残りを次の窓へ送らない
    for explicit in [true, false] {  // 本体は切替の前に必ず止める。止め忘れてもarmの中で止まる
        let (f, s) = started()
        webCheck(f.cells == WebScrollSession.cells && f.marker?.minX == 1456, "切替前はWebの帯")
        _ = f.send(wheel()); f.advance(0.017)
        if explicit { s.stop(.command); webCheck(quiet(f) && s.state == .waiting, "切替の操作でWebを解除") }
        FakeClaude.front(f); FakeClaude.arm(s)
        webCheck(f.marker == nil && s.state == .checking, "切替の間は帯なし")
        f.advance(0.3)
        webCheck(f.marker == FakeClaude.marker && f.cells == FakeClaude.cells && s.stats == .init(), "Claudeの帯だけになる")
        webCheck(f.posts.count == 1 && f.posts[0].pid == 4242, "Webの残りをClaudeへ送らない")
        _ = f.send(wheel()); f.advance(0.017)
        if explicit { s.stop(.command); webCheck(quiet(f) && s.state == .waiting, "切替の操作でClaudeを解除") }
        f.front = 4242; f.located = (77, FakeWeb.frame); f.under = WebScrollHit(windowID: 77, pid: 4242, frame: FakeWeb.frame)
        s.arm(FakeWeb.app, FakeWeb.window, FakeWeb.display); f.advance(0.3)
        webCheck(f.marker == CGRect(x: 1456, y: 1392, width: 128, height: 16) && f.cells == WebScrollSession.cells, "Webの帯へ戻る")
        webCheck(f.posts.map(\.pid) == [4242, 5151], "Claudeの残りをWebへ送らない")
        webCheck(f.asked == [.web, .claude, .web] && f.shows == 3 && f.overlaps == 0, "帯を同時に出さない \(f.shows) \(f.overlaps)")
    }
    // Claudeを始められなければ、前のWebの帯も残さない
    let (f, s) = started()
    f.front = 5151; f.located = nil
    FakeClaude.arm(s); f.advance(1)
    webCheck(s.state == .waiting && s.lastStop == .ambiguous && quiet(f), "Claudeを始められなければどちらの帯もない")
    // 前のWebの確認結果が後から届いても、Claudeの動作に使わない
    let (g, u) = started { $0.probeDelay = 0.3 }
    FakeClaude.front(g); FakeClaude.arm(u); g.advance(0.29)
    webCheck(u.state == .checking && g.marker == nil, "Webの確認結果でClaudeの帯を出さない")
    g.advance(0.05)
    webCheck(u.state == .active && g.cells == FakeClaude.cells, "Claude自身の確認で帯を出す")
}

private func claudeStopTests() {
    func stops(_ why: WebScrollStop, _ what: String, state: WebScrollSession.State = .waiting, _ act: (FakeWeb, WebScrollSession) -> Void) {
        let (f, s) = startedClaude()
        _ = f.send(wheel()); f.advance(0.017)
        webCheck(f.posts.count == 1 && f.marker == FakeClaude.marker, "Claude: 停止前は動作中: \(what)")
        act(f, s); f.advance(0.2)
        webCheck(s.state == state && s.lastStop == why && quiet(f) && !f.send(wheel()), "Claude: 停止: \(what) \(s.state) \(String(describing: s.lastStop))")
        let sent = f.posts.count
        FakeClaude.front(f); f.probeResult = .ok; f.connected = true; f.advance(5)
        webCheck(s.state == state && quiet(f) && f.shows == 1 && f.posts.count == sent, "Claude: 自動で再開しない: \(what)")
    }
    stops(.command, "切替・配置の操作") { _, s in s.stop(.command) }
    stops(.off, "チェックを外す", state: .off) { _, s in s.disable() }
    stops(.disabled, "Claude窓をオフ") { _, s in s.restrict(to: WorkspaceFeatures(claude: false, rexFont: true)) }
    stops(.screen, "画面の変更") { _, s in s.stop(.screen) }
    stops(.screen, "画面が外れた") { f, _ in f.connected = false }
    stops(.focus, "Rexが手前") { f, _ in f.front = 10 }
    stops(.focus, "Webが手前") { f, _ in f.front = 4242 }
    stops(.focus, "Claudeの別の窓が手前") { f, _ in f.probeResult = .changed(.focus) }
    stops(.window, "窓の移動・終了") { f, _ in f.probeResult = .changed(.window) }
    stops(.tap, "受信の停止通知") { f, _ in f.trouble?() }
    // 止めた瞬間に残りの送出も止まる
    let (f, s) = startedClaude()
    _ = f.send(wheel()); f.advance(0.017); s.restrict(to: WorkspaceFeatures()); f.advance(1)
    webCheck(f.posts.count == 1, "Claude: オフにしたら残りを送らない")
    // 応答待ちの間は帯なし・素通し。2秒で停止
    let (g, u) = startedClaude()
    g.probeDelay = nil; g.advance(0.9)
    webCheck(u.state == .paused && g.marker == nil && !g.send(wheel()), "Claude: 応答待ちの間は帯なし・素通し")
    g.advance(2)
    webCheck(u.lastStop == .unresponsive && quiet(g), "Claude: 2秒確認できなければ停止")
    let (h, v) = startedClaude()
    h.advance(601)
    webCheck(v.lastStop == .idle && quiet(h), "Claude: 10分で停止")

    // 関係のない設定の変更では止めない。Webの動作はClaude窓の設定に左右されない
    let (k, w) = startedClaude()
    w.restrict(to: WorkspaceFeatures(claude: true, rexFont: false)); k.advance(0.2)
    webCheck(w.state == .active && k.marker == FakeClaude.marker, "Claude: 文字サイズの設定では止めない")
    let (m, x) = started()
    x.restrict(to: WorkspaceFeatures()); m.advance(0.2)
    webCheck(x.state == .active && m.cells == WebScrollSession.cells, "WebはClaude窓がオフでも動く")
    let idle = WebScrollSession(FakeWeb())
    idle.restrict(to: WorkspaceFeatures())
    webCheck(idle.state == .off && idle.lastStop == nil, "動作中でなければ何もしない")
}

/// ワークスペースの実際の切替処理とつないで、結果ごとに始まるかどうかを確かめる
private func claudeWorkspaceTests() {
    let rex = WorkspaceApp(pid: 10, started: 1, bundleID: "example.unknown.rex", path: "/Applications/Rex.app/Contents/MacOS/Rex", name: "Rex")
    let apps: [(id: String, app: WorkspaceApp, number: CGWindowID)] = [("rex", rex, 66), ("web", FakeWeb.app, 77), ("claude", FakeClaude.app, 88)]

    func world(_ features: WorkspaceFeatures = .all) -> (desk: FakeDesktop, engine: WorkspaceEngine, web: FakeWeb, session: WebScrollSession, run: (WorkspaceCommand) -> WorkspaceOutcome?) {
        let desk = FakeDesktop(), engine = WorkspaceEngine(desk), f = FakeWeb(), s = WebScrollSession(f)
        f.keep = s
        for a in apps { desk.wins[a.id] = .init(app: a.app, frame: CGRect(x: 300, y: 150, width: 1100, height: 900)) }
        webCheck(engine.update(features) == nil, "機能の設定")
        /// 本体のworkspaceRunと同じ順序: 止める → 操作 → 結果から始める
        func run(_ c: WorkspaceCommand) -> WorkspaceOutcome? {
            var result: WorkspaceOutcome?
            s.stop(.command)
            webCheck(quiet(f), "操作の前に解除 \(c)")
            engine.run(c) { result = $0 }
            while desk.step() {}
            if let a = apps.first(where: { $0.id == desk.frontID }), let frame = desk.wins[a.id]?.frame {
                f.front = a.app.pid; f.located = (a.number, frame); f.under = WebScrollHit(windowID: a.number, pid: a.app.pid, frame: frame)
            } else { f.front = nil; f.located = nil; f.under = nil }
            if let result { s.arm(after: result, in: engine) }
            f.advance(0.02)
            return result
        }
        for a in apps where a.id != "claude" || features.claude { desk.frontID = a.id; _ = run(.register) }
        webCheck(engine.entries.count == (features.claude ? 3 : 2) && f.asked.isEmpty, "登録では始めない")
        s.enable()
        return (desk, engine, f, s, run)
    }

    let w = world()
    webCheck(w.run(.showClaude)?.ack == .activated(.claude) && w.session.state == .active, "Claudeへの切替に成功すると始まる")
    webCheck(w.web.marker == FakeClaude.marker && w.web.cells == FakeClaude.cells && w.session.target?.app == FakeClaude.app
        && w.session.target?.window == w.engine.entries[.claude]?.window && w.session.target?.frame == FakeClaude.frame, "登録したClaudeの窓・枠・帯")
    webCheck(w.web.send(wheel()), "Claude: 目盛りを受け取る")
    w.web.advance(0.1)
    webCheck(w.web.total == -20 && w.web.posts.allSatisfy { $0.pid == 5151 && $0.id == 88 }, "Claude: 20pxを登録した窓へ")
    webCheck(w.run(.showWeb)?.ack == .activated(.web) && w.web.cells == WebScrollSession.cells && w.web.marker?.minX == 1456 && w.session.target?.app == FakeWeb.app, "Webへの切替でWebの帯")
    webCheck(w.run(.showRex)?.ack == .activated(.rex) && w.session.state == .waiting && quiet(w.web) && !w.web.send(wheel()), "Rexへの切替では始めない")
    webCheck(w.web.asked == [.claude, .web] && w.web.overlaps == 0, "Rexは対象として調べもしない")

    // 切替以外の操作はすべて解除し、始めない
    for c in WorkspaceCommand.allCases where ![.showWeb, .showClaude].contains(c) {
        let v = world()
        _ = v.run(.showClaude)
        webCheck(v.session.state == .active, "操作の前は動作中 \(c)")
        _ = v.run(c); v.web.advance(1)
        webCheck(v.session.state == .waiting && quiet(v.web) && v.web.shows == 1, "\(c)では解除したまま")
    }
    // 切替に失敗したら始めない
    let failures: [(String, (FakeDesktop) -> Void)] = [
        ("手前にできない", { $0.activationDelay = nil }), ("Rexが手前になった", { $0.activatesWrongWindow = "rex" }),
        ("別のデスクトップ", { $0.onScreen = false }), ("窓を動かせない", { $0.wins["claude"]?.frozen = true }),
        ("窓が閉じられた", { $0.wins["claude"] = nil }), ("別のプロセスになった", { $0.wins["claude"]?.app = WorkspaceApp(pid: 5151, started: 10, bundleID: FakeClaude.app.bundleID, path: FakeClaude.app.path, name: "Claude") }),
        ("画面が外れた", { $0.screens = [WorkspaceDisplay(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080), primaryTop: 1080)] }),
    ]
    for (what, change) in failures {
        let v = world()
        v.desk.frontID = "web"  // Claudeが手前でない状態から切り替える
        change(v.desk)
        let o = v.run(.showClaude)
        webCheck(o != nil && o?.ack == nil && v.session.state == .waiting && v.web.asked.isEmpty && v.web.shows == 0, "切替に失敗: \(what)")
    }
    // Claude窓がオフ・未登録・チェックなし
    let off = world(WorkspaceFeatures())
    webCheck(off.run(.showClaude)?.ack == nil && off.web.asked.isEmpty && off.web.shows == 0, "Claude窓がオフなら始めない")
    let success = WorkspaceOutcome(ack: .activated(.claude), message: "", screen: nil)
    off.session.arm(after: success, in: off.engine); off.web.advance(0.1)
    webCheck(off.session.state == .waiting && off.web.asked.isEmpty, "Claude窓がオフなら、成功の結果だけでは始めない")
    webCheck(off.run(.showWeb)?.ack == .activated(.web) && off.web.cells == WebScrollSession.cells, "Claude窓がオフでもWebは2.2と同じ")
    let forgot = world()
    forgot.engine.forget(); forgot.session.arm(after: success, in: forgot.engine); forgot.web.advance(0.1)
    webCheck(forgot.session.state == .waiting && forgot.web.asked.isEmpty, "登録がなければ始めない")
    let unchecked = world()
    unchecked.session.disable()
    webCheck(unchecked.run(.showClaude)?.ack == .activated(.claude) && unchecked.session.state == .off && quiet(unchecked.web), "チェックがなければ切替だけ")
}

/// 本体と実機側のつなぎ方。起動せず、書かれている内容だけを見る
private func claudeSourceTests() {
    func read(_ p: String) -> String { (try? String(contentsOfFile: p, encoding: .utf8)) ?? "" }
    func part(_ s: String, _ from: String, _ to: String) -> String {
        let a = s.components(separatedBy: from)
        return a.count == 2 ? withoutComments(a[1].components(separatedBy: to)[0]) : ""
    }
    let main = read("Mac/main.swift"), real = read("Mac/WebScroll.swift"), plist = read("Mac/Info.plist")
    webCheck(part(real, "func locate(", "func frontPID").contains("desk.target(kind,on:display)"), "実機側は切り替えた枠の配置先で探す")
    webCheck(part(real, "func locate(", "func frontPID").contains("$0.pid==app.pid"), "実機側は登録したプロセスの窓だけを探す")
    let run = part(main, "func workspaceRun(", "func setUpWebScroll")
    if let stop = run.range(of: "webScroll.stop(.command)"), let arm = run.range(of: "webScroll.arm(after:o,in:workspace)") {
        webCheck(stop.lowerBound < arm.lowerBound, "本体は操作の前に必ず解除")
    } else { webCheck(false, "本体の解除と開始") }
    webCheck(withoutComments(main).components(separatedBy: "webScroll.arm(").count == 2, "本体が始めるのは切替の結果からだけ")
    webCheck(part(main, "@objc func featureChanged()", "@objc func wsChanged()").contains("webScroll.restrict(to:want)"), "Claude窓をオフにしたら解除")
    for f in ["func padRun(", "@objc func wsChanged()", "@objc func wsRestore()", "@objc func wsForget()"] {
        webCheck(part(main, f, "\n    }\n").contains("webScroll.stop(.command)"), "解除する操作 \(f)")
    }
    webCheck(part(main, "func applicationDidChangeScreenParameters(", "\n").contains("webScroll.stop(.screen)"), "画面の変化で解除")
    webCheck(main.contains("checkboxWithTitle: \"Web＋Claude Desktop読み取りスクロール"), "チェックに対象を明記")
    webCheck(plist.contains("<key>CFBundleShortVersionString</key><string>2.3.0</string>") && main.contains("\"MiniKVM Desk 2.3.0\"") && !main.contains("2.2.1"), "版の表示は2.3.0")
}
