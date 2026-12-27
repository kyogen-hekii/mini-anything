import CoreGraphics
import Foundation

// Web＋Claude Desktopの読み取りスクロール（Desk 2.2でWeb、2.3でClaudeを追加・任意・起動時は必ずオフ）の規約と状態。
// 実機の操作はWebScrollBackendに分離し、ここは実機なしで試験できる。
// 対象は「⌃⌥⇧2で切替に成功した登録済みChromeの窓」か「⌃⌥⇧Tで切替に成功した登録済みClaude Desktopの窓」の、どちらか1つだけ。
// Rexとほかの窓は対象にしない。確認できない信号は必ずそのまま通す。

/// ポインタの下にある通常層の窓
struct WebScrollHit: Equatable {
    let windowID: CGWindowID
    let pid: pid_t
    let frame: CGRect
}

struct WebScrollTarget {
    let app: WorkspaceApp
    let window: WorkspaceWindow
    let display: WorkspaceDisplay
    let windowID: CGWindowID
    /// AX／CG座標（主画面の左上基準）
    let frame: CGRect
    /// 切り替えた枠。帯の種類を決める（.webか.claudeだけ）
    var kind = WorkspaceKind.web

    /// ポインタの真下が、登録した窓そのもの（番号・所有プロセス・位置と大きさ）か
    func covers(_ p: CGPoint, _ hit: WebScrollHit?) -> Bool {
        guard frame.contains(p), let hit else { return false }
        return hit.windowID == windowID && hit.pid == app.pid && DesktopControl.padEdgesMatch(hit.frame, frame)
    }
}

/// 届いた信号の分類。段つき・縦・修飾なしだけをpulseとし、量は使わず符号だけにする。
enum WebScrollInput: Equatable {
    case pulse(Int), own, modified, continuous, other

    static func classify(_ e: CGEvent) -> WebScrollInput {
        guard e.type == .scrollWheel else { return .other }
        guard e.getIntegerValueField(.eventSourceUserData) != DesktopControl.mark else { return .own }
        guard e.flags.intersection(DesktopControl.mods).isEmpty else { return .modified }
        guard e.getIntegerValueField(.scrollWheelEventIsContinuous) == 0,
              e.getIntegerValueField(.scrollWheelEventScrollPhase) == 0,
              e.getIntegerValueField(.scrollWheelEventMomentumPhase) == 0 else { return .continuous }
        let sideways: [CGEventField] = [
            .scrollWheelEventDeltaAxis2, .scrollWheelEventPointDeltaAxis2, .scrollWheelEventFixedPtDeltaAxis2,
            .scrollWheelEventDeltaAxis3, .scrollWheelEventPointDeltaAxis3, .scrollWheelEventFixedPtDeltaAxis3,
        ]
        guard sideways.allSatisfy({ e.getIntegerValueField($0) == 0 }) else { return .other }
        // 遅い1目盛りは整数の値が0になることがあるため、小数の値も見る
        let line = e.getIntegerValueField(.scrollWheelEventDeltaAxis1).signum()
        let fixed = e.getIntegerValueField(.scrollWheelEventFixedPtDeltaAxis1).signum()
        let sign = line != 0 ? line : fixed
        guard sign != 0, fixed == 0 || fixed == sign else { return .other }
        return .pulse(Int(sign))
    }
}

enum WebScrollStop: Equatable {
    case off, command, focus, window, screen, unresponsive, tap, idle, ambiguous, smoothing, ineligible, disabled

    var message: String {
        switch self {
        case .off: return "オフにしました"
        case .command: return "配置・切替の操作で停止しました"
        case .focus: return "手前のアプリか窓が変わったため停止しました"
        case .window: return "登録した窓の位置・大きさ・表示が変わったため停止しました"
        case .screen: return "画面の構成か状態が変わったため停止しました"
        case .unresponsive: return "窓の状態を確認できないため停止しました"
        case .tap: return "ホイールの受信を続けられないため停止しました（アクセシビリティの許可を確認してください）"
        case .idle: return "10分間使われなかったため停止しました"
        case .ambiguous: return "登録した窓を1つに特定できないため開始しません（同じ位置に重なった同じアプリの窓を動かしてください）"
        case .smoothing: return "「縦ホイール平滑化」がオンのため開始しません"
        case .ineligible: return "2560×1440の画面に配置した登録済みのWebかClaudeの窓ではないため開始しません"
        case .disabled: return "「Claude窓」をオフにしたため停止しました"
        }
    }
}

enum WebScrollProbe: Equatable { case ok, changed(WebScrollStop), unknown }

protocol WebScrollBackend: AnyObject {
    func now() -> Double
    /// 一定間隔で呼ぶ。戻り値を呼ぶと止まる
    func every(_ seconds: Double, _ block: @escaping () -> Void) -> () -> Void
    /// 今の処理（受信中のコールバックなど）が終わってから呼ぶ
    func soon(_ block: @escaping () -> Void)

    var isSmoothing: Bool { get }
    /// 切替に成功した窓の、その枠（kind）の配置先と窓番号。1つに決まらなければnil
    func locate(_ kind: WorkspaceKind, _ app: WorkspaceApp, _ display: WorkspaceDisplay) -> (windowID: CGWindowID, frame: CGRect)?
    func isConnected(_ display: WorkspaceDisplay) -> Bool

    /// ここから4つは受信中にも呼ぶため、対象アプリの応答を待つ処理を入れない
    func frontPID() -> pid_t?
    func pointer() -> CGPoint?
    func hit(_ p: CGPoint) -> WebScrollHit?
    func modifiersDown() -> Bool

    /// 対象アプリに問い合わせる確認（手前の窓・位置）。別スレッドで行い、結果はメインスレッドへ返す
    func probe(_ t: WebScrollTarget, _ done: @escaping (WebScrollProbe) -> Void)

    /// eventがtrueを返した信号だけを止める。troubleは受信が止められたときに呼ぶ
    func startTap(event: @escaping (CGEvent) -> Bool, trouble: @escaping () -> Void) -> Bool
    func stopTap()
    var tapEnabled: Bool { get }
    /// 送る直前に対象を確かめ直し、登録した窓に届くときだけ送る。送らなければfalse
    func post(_ pixels: Int, to t: WebScrollTarget, at p: CGPoint) -> Bool

    func showMarker(_ frame: CGRect, _ cells: [Int])
    func hideMarker()
}

final class WebScrollSession {
    /// off=チェックなし, waiting=⌃⌥⇧2か⌃⌥⇧T待ち, checking=最初の確認中, active=動作中（帯を表示）, paused=確認が途切れ素通し中
    enum State: Equatable { case off, waiting, checking, active, paused }

    struct Stats: Equatable { var received = 0, sent = 0, pixels = 0, passed = 0, trimmed = 0 }

    static let step = 20          // 1目盛りのpx
    static let frames = 3         // 60Hzで3回＝約50ms
    static let limit = 100        // ためる上限（5目盛り）
    static let tickInterval = 1.0 / 60
    static let watchInterval = 0.15
    static let fresh = 0.6        // 窓の確認がこれより古ければ素通しにする
    static let giveUp = 2.0
    static let pendingLife = 0.25 // 処理が詰まったとき、古い分を後から動かさない
    static let idleLimit = 600.0
    /// iPadが読み取るWebの帯。3ビットRGBで8マス（シアン・マゼンタ・黄・青・赤・緑・マゼンタ・シアン）
    static let cells = [3, 5, 6, 1, 4, 2, 5, 3]
    static let markerRect = CGRect(x: 1456, y: 32, width: 128, height: 16)
    /// Claudeの帯（黄・緑・赤・シアン・マゼンタ・青・緑・黄）。Claudeの枠（x=758〜1802）の左外に出し、本文に重ねない
    static let claudeCells = [6, 2, 4, 3, 5, 1, 2, 6]
    static let claudeMarkerRect = CGRect(x: 600, y: 32, width: 128, height: 16)

    /// 枠ごとの帯。対象にしない枠はnil
    static func marker(_ kind: WorkspaceKind) -> (rect: CGRect, cells: [Int])? {
        switch kind {
        case .web: return (markerRect, cells)
        case .claude: return (claudeMarkerRect, claudeCells)
        case .rex: return nil
        }
    }

    /// 枠とアプリの組が正しいか。バンドルIDの完全一致だけで判定し、Rexは常に対象外
    static func supports(_ kind: WorkspaceKind, _ bundleID: String) -> Bool {
        switch kind {
        case .web: return DesktopControl.padChromeIDs.contains(bundleID)
        case .claude: return bundleID == WorkspaceKind.claudeBundleID
        case .rex: return false
        }
    }

    private let backend: WebScrollBackend
    private(set) var state = State.off
    private(set) var stats = Stats()
    private(set) var lastStop: WebScrollStop?
    private(set) var target: WebScrollTarget?
    var onUpdate: (() -> Void)?

    private var smoother = Smoother(frames: WebScrollSession.frames, limit: WebScrollSession.limit)
    private var generation = 0
    private var confirmed = 0.0, lastUsed = 0.0, lastPush = 0.0
    private var probing = false
    private var shown = Stats()
    private var stopWatch: (() -> Void)?
    private var stopTicks: (() -> Void)?

    init(_ backend: WebScrollBackend) { self.backend = backend }

    var isOn: Bool { state != .off }

    // MARK: オン・オフ

    /// 使う許可だけを与える。信号の受信は、WebかClaudeへの切替に成功するまで始めない。
    func enable() {
        guard state == .off else { return }
        stats = Stats(); lastStop = nil
        set(.waiting)
    }

    func disable() {
        guard state != .off else { return }
        end(.off, then: .off)
    }

    func stop(_ why: WebScrollStop) {
        guard target != nil else { return }
        end(why, then: .waiting)
    }

    /// 任意機能の変更後に呼ぶ。使えなくなった枠で動作中なら止める
    func restrict(to features: WorkspaceFeatures) {
        if let t = target, !features.allows(t.kind) { stop(.disabled) }
    }

    /// ワークスペースの操作の結果から始める。確認できた切替と同じ枠に登録した窓だけを使い、Rexやほかの操作、失敗では何もしない
    func arm(after outcome: WorkspaceOutcome, in workspace: WorkspaceEngine) {
        guard case .activated(let kind)? = outcome.ack, Self.marker(kind) != nil,
              workspace.features.allows(kind), let e = workspace.entries[kind] else { return }
        arm(e.app, e.window, e.display, as: kind)
    }

    /// WebかClaudeへの切替に成功した直後だけ呼ぶ。
    func arm(_ app: WorkspaceApp, _ window: WorkspaceWindow, _ display: WorkspaceDisplay, as kind: WorkspaceKind = .web) {
        guard state != .off else { return }
        stop(.command)
        func no(_ why: WebScrollStop) { end(why, then: .waiting) }
        guard Self.supports(kind, app.bundleID), app.pid > 0, app.pid != getpid(),
              display.frame.size == CGSize(width: 2560, height: 1440), backend.isConnected(display) else { no(.ineligible); return }
        guard !backend.isSmoothing else { no(.smoothing); return }
        guard backend.frontPID() == app.pid else { no(.focus); return }
        guard let found = backend.locate(kind, app, display) else { no(.ambiguous); return }
        guard found.frame.size == DesktopControl.padTarget(kind.layout)?.size else { no(.ineligible); return }  // 別の枠の大きさなら使わない
        generation &+= 1
        let token = generation
        target = WebScrollTarget(app: app, window: window, display: display, windowID: found.windowID, frame: found.frame, kind: kind)
        stats = Stats(); lastStop = nil; probing = false
        confirmed = backend.now(); lastUsed = confirmed
        guard backend.startTap(event: { [weak self] e in self?.consume(e) ?? false }, trouble: { [weak self] in
            guard let self, self.generation == token else { return }
            self.stop(.tap)
        }), backend.tapEnabled else { no(.tap); return }
        set(.checking)
        stopWatch = backend.every(Self.watchInterval) { [weak self] in self?.watch() }
        watch()
    }

    private func end(_ why: WebScrollStop, then next: State) {
        generation &+= 1
        drop()
        stopWatch?(); stopWatch = nil
        target = nil
        probing = false
        backend.hideMarker()
        backend.stopTap()
        lastStop = why
        state = next
        update()
    }

    private func set(_ s: State) {
        if s != state {
            state = s
            if s == .active, let t = target, let m = Self.marker(t.kind) {
                backend.showMarker(PadLayout.marker(local: m.rect, screen: t.display.frame), m.cells)
            } else { backend.hideMarker() }
        }
        update()
    }

    private func update() { shown = stats; onUpdate?() }

    // MARK: 見張り

    /// 前面の切替などの通知を受けたときも、次の周期を待たずに呼ぶ。
    func watch() {
        guard let t = target else { return }
        let now = backend.now(), age = now - confirmed
        guard backend.tapEnabled else { stop(.tap); return }
        guard backend.frontPID() == t.app.pid else { stop(.focus); return }
        guard backend.isConnected(t.display) else { stop(.screen); return }
        guard now - lastUsed < Self.idleLimit else { stop(.idle); return }
        guard age < Self.giveUp else { stop(.unresponsive); return }
        if age > Self.fresh, state == .active { drop(); set(.paused) }
        if stats != shown { update() }
        guard !probing else { return }
        probing = true
        let token = generation
        backend.probe(t) { [weak self] result in
            guard let self, self.generation == token else { return }
            self.probing = false
            switch result {
            case .unknown: break
            case .changed(let why): self.stop(why)
            case .ok:
                self.confirmed = now  // 結果が届いた時刻ではなく、問い合わせを始めた時刻を使う
                guard self.backend.now() - now <= Self.fresh else { return }
                guard self.backend.tapEnabled else { self.stop(.tap); return }
                guard self.backend.frontPID() == t.app.pid else { self.stop(.focus); return }
                if self.state != .active { self.set(.active) }
            }
        }
    }

    /// 受信時と送出時の両方で使う。1つでも確かめられなければfalse。
    private func authorized(_ t: WebScrollTarget, _ p: CGPoint, _ now: Double) -> Bool {
        guard state == .active, now - confirmed <= Self.fresh, now - lastUsed < Self.idleLimit else { return false }
        guard backend.frontPID() == t.app.pid else {
            let token = generation
            backend.soon { [weak self] in if let self, self.generation == token { self.watch() } }
            return false
        }
        return t.covers(p, backend.hit(p))
    }

    // MARK: 受信と送出

    /// trueなら元の信号を止め、代わりに20px分を送る。
    func consume(_ e: CGEvent) -> Bool {
        guard let t = target else { return false }
        let input = WebScrollInput.classify(e), now = backend.now()
        if input == .own { return false }
        guard case .pulse(let sign) = input, authorized(t, e.location, now) else {
            drop()
            stats.passed += 1
            return false
        }
        let before = smoother.pending
        stats.received += 1
        smoother.push(sign * Self.step)
        if before * sign > 0, abs(before) + Self.step > Self.limit { stats.trimmed += 1 }
        lastPush = now; lastUsed = now
        if stopTicks == nil { stopTicks = backend.every(Self.tickInterval) { [weak self] in self?.tick() } }
        return true
    }

    private func tick() {
        let now = backend.now()
        guard let t = target, now - lastPush <= Self.pendingLife, !backend.modifiersDown(),
              let p = backend.pointer(), authorized(t, p, now) else { drop(); return }
        let d = smoother.tick()
        if d != 0 {
            guard backend.post(d, to: t, at: p) else { drop(); return }
            stats.sent += 1; stats.pixels += abs(d)
        }
        if smoother.pending == 0 { drop() }
    }

    private func drop() {
        smoother.reset()
        stopTicks?(); stopTicks = nil
    }

    // MARK: 表示

    var summary: String {
        let count = "受信 \(stats.received)目盛り → 送出 \(stats.sent)回・\(stats.pixels)px／素通し \(stats.passed)"
            + (stats.trimmed > 0 ? "／上限超え \(stats.trimmed)" : "")
        switch state {
        case .off: return "○ オフ（通常のスクロール）"
        case .waiting:
            let why = lastStop.map { $0.message + "。" } ?? ""
            return "○ 待機中: \(why)⌃⌥⇧2（Webへ切替）か⌃⌥⇧T（Claudeへ切替）で始まります" + (stats.received > 0 ? "\n前回: " + count : "")
        case .checking: return "○ 確認中（まだ通常のスクロール）"
        case .active: return "● 動作中（\(target?.kind.title ?? "")・1目盛り\(Self.step)px）\n" + count
        case .paused: return "○ 一時停止（窓の応答待ち・通常のスクロール）\n" + count
        }
    }
}
