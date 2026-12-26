import CoreGraphics
import Foundation

// ワークスペース（Desk 2.0／2.1）の規約と状態。画面やアプリの操作はWorkspaceBackendに分離し、ここは実機なしで試験できる。

enum WorkspaceKind: Int, CaseIterable {
    case rex, web, claude

    var title: String { ["Rex", "Web", "Claude"][rawValue] }
    /// 既存配置の番号: Rex=2（アプリ全体）, Web=1（Artifact）, Claude=2（Rexと同じ。iPad側は専用の枠を保持する）
    var layout: Int { self == .web ? 1 : 2 }

    /// ネイティブのClaudeデスクトップ版（実機で確認したCFBundleIdentifier）。表示名では判定しない。
    static let claudeBundleID = "com.anthropic.claudefordesktop"
    /// Claudeは通常の大きさの主ウインドウだけ登録する（クイック入力などの小さな窓を除く）
    static let claudeMinimum = CGSize(width: 360, height: 300)

    /// ChromeとClaudeはバンドルIDの完全一致。Rexは公開されたIDを確認できていないため名前の完全一致で判定し、登録時にプロセスを固定する。
    static func classify(bundleID: String?, name: String?) -> WorkspaceKind? {
        guard let bundleID, !bundleID.isEmpty else { return nil }
        if bundleID == claudeBundleID { return .claude }
        if DesktopControl.padChromeIDs.contains(bundleID) { return .web }
        // Chromeで作った「Rex」という名前のWebアプリは対象外
        guard name == "Rex", !bundleID.hasPrefix("com.google.Chrome") else { return nil }
        return .rex
    }
}

/// 2.1で追加した任意機能。初回はオフで、オフの間はキーを登録せず2.0と同じに動く。
struct WorkspaceFeatures: Equatable {
    /// Claudeの窓（⌃⌥⇧T）
    var claude = false
    /// Rexの文字サイズ（⌃⌥⇧Y/H）
    var rexFont = false

    static let all = WorkspaceFeatures(claude: true, rexFont: true)

    func allows(_ c: WorkspaceCommand) -> Bool {
        switch c {
        case .showClaude: return claude
        case .rexFontUp, .rexFontDown: return rexFont
        case .register, .showRex, .showWeb, .rexPrevious, .rexNext, .rexList, .restore, .webPrevious, .webNext, .webList: return true
        }
    }

    func allows(_ k: WorkspaceKind) -> Bool { k != .claude || claude }

    /// 登録するホットキーのID（rawValue+1）。オフの機能のキーは登録しない。
    var hotKeyIDs: [Int] { WorkspaceCommand.allCases.filter(allows).map { $0.rawValue + 1 } }
}

struct WorkspaceStroke: Equatable {
    let keyCode: UInt16
    let flags: CGEventFlags
}

/// Control+Option+Shift+キー。rawValue+1をホットキーIDに使う。2.0の10個の番号は変えず、2.1の分は後ろに足す。
enum WorkspaceCommand: Int, CaseIterable {
    case register, showRex, showWeb, rexPrevious, rexNext, rexList, restore, webPrevious, webNext, webList
    case showClaude, rexFontUp, rexFontDown

    /// 0, 1, 2, 3, 4, 5, 6, J, K, U, T, Y, H の仮想キーコード
    var keyCode: UInt16 { [29, 18, 19, 20, 21, 23, 22, 38, 40, 32, 17, 16, 4][rawValue] }
    var title: String {
        ["窓の登録", "Rexへ切替", "Webへ切替", "Rexの前のセッション", "Rexの次のセッション", "Rexのセッション一覧",
         "登録した窓を元に戻す", "Webの前のタブ", "Webの次のタブ", "Webのタブ一覧",
         "Claudeへ切替", "Rexの文字を大きく", "Rexの文字を小さく"][rawValue]
    }

    /// 送出するキーは固定の8種類だけ。送り先はRexかWebで、Claudeへ送るキーはない。
    var navigation: (kind: WorkspaceKind, stroke: WorkspaceStroke)? {
        let rex: CGEventFlags = [.maskCommand, .maskControl, .maskShift], web: CGEventFlags = [.maskControl, .maskShift]
        switch self {
        case .rexPrevious: return (.rex, WorkspaceStroke(keyCode: 38, flags: rex))
        case .rexNext: return (.rex, WorkspaceStroke(keyCode: 40, flags: rex))
        case .rexList: return (.rex, WorkspaceStroke(keyCode: 40, flags: .maskCommand))
        case .webPrevious: return (.web, WorkspaceStroke(keyCode: 38, flags: web))
        case .webNext: return (.web, WorkspaceStroke(keyCode: 40, flags: web))
        case .webList: return (.web, WorkspaceStroke(keyCode: 32, flags: web))
        case .rexFontUp: return (.rex, WorkspaceStroke(keyCode: 24, flags: .maskCommand))   // ⌘=（Rexの既定）
        case .rexFontDown: return (.rex, WorkspaceStroke(keyCode: 27, flags: .maskCommand)) // ⌘-（Rexの既定）
        case .register, .showRex, .showWeb, .showClaude, .restore: return nil
        }
    }

    /// Rexの既定にない割り当て（init.luaへの追加が必要）
    var needsRexBinding: Bool { self == .rexPrevious || self == .rexNext }

    /// キーを送ったときの合図。文字サイズは移動（前／次／一覧）の合図を使わない。
    var sentAck: WorkspaceAck? {
        switch self {
        case .rexFontUp: return .rexFont(up: true)
        case .rexFontDown: return .rexFont(up: false)
        default: return navigation.map { .sent($0.kind) }
        }
    }
}

/// 成功の合図。各マスは3ビットRGB。先頭2マスはシアン・マゼンタで、単独配置（マゼンタ・シアン）と区別する。
enum WorkspaceAck: Equatable {
    case registered(WorkspaceKind), activated(WorkspaceKind), sent(WorkspaceKind), restored, rexFont(up: Bool)

    static let seconds = 0.58
    var cells: [Int] {
        let r = 0b100, g = 0b010, b = 0b001, y = 0b110
        let tail: [Int]
        switch self {
        case .registered(.rex): tail = [r, r]
        case .registered(.web): tail = [r, g]
        case .registered(.claude): tail = [r, b]
        case .activated(.rex): tail = [g, r]
        case .activated(.web): tail = [g, b]
        case .activated(.claude): tail = [g, g]
        case .sent(.rex): tail = [b, r]
        case .sent(.web): tail = [b, g]
        case .sent(.claude): return []  // Claudeへはキーを送らないため合図もない
        case .restored: tail = [b, b]
        case .rexFont(up: true): tail = [y, r]
        case .rexFont(up: false): tail = [y, g]
        }
        return [0b011, 0b101] + tail
    }
}

/// 登録時に固定するプロセス。PIDの再利用を開始時刻で見分ける。
struct WorkspaceApp: Equatable {
    let pid: pid_t
    let started: UInt64
    let bundleID: String
    let path: String
    let name: String
}

struct WorkspaceWindow: Equatable {
    let raw: AnyObject
    static func == (a: Self, b: Self) -> Bool { CFEqual(a.raw, b.raw) }
}

struct WorkspaceDisplay: Equatable {
    let frame: CGRect
    let primaryTop: CGFloat
}

struct WorkspaceFailure: Error { let message: String }

enum WorkspaceStatus { case alive, gone, unresponsive }

protocol WorkspaceBackend: AnyObject {
    func unavailable() -> String?
    func front() -> Result<(app: WorkspaceApp, window: WorkspaceWindow), WorkspaceFailure>
    func isFront(_ app: WorkspaceApp, _ window: WorkspaceWindow) -> Bool
    func status(_ app: WorkspaceApp, _ window: WorkspaceWindow) -> WorkspaceStatus
    func reject(_ window: WorkspaceWindow, _ name: String) -> String?
    /// アプリの主ウインドウ（AXMain）か
    func isMain(_ window: WorkspaceWindow) -> Bool
    func frame(_ window: WorkspaceWindow) -> CGRect?
    func display(containing frame: CGRect) -> WorkspaceDisplay?
    func isConnected(_ display: WorkspaceDisplay) -> Bool
    func target(_ kind: WorkspaceKind, on display: WorkspaceDisplay) -> CGRect?
    /// 移動し、実際の位置と大きさが一致したときだけtrue
    func move(_ window: WorkspaceWindow, to frame: CGRect) -> Bool
    func matches(_ window: WorkspaceWindow, _ frame: CGRect) -> Bool
    func isOnScreen(_ app: WorkspaceApp, _ frame: CGRect) -> Bool
    func activate(_ app: WorkspaceApp, _ window: WorkspaceWindow)
    /// 現在の前面を覚え、appが前面のままなら元の前面へ戻す処理を返す
    func captureFocus(before app: WorkspaceApp) -> () -> Void
    /// 単独配置（7/8）の記録を引き継ぐ。引き継ぐ元位置がなければnil
    func adoptLegacy(_ window: WorkspaceWindow, current: CGRect) -> CGRect?
    func keysReleased(_ trigger: UInt16) -> Bool
    func post(_ stroke: WorkspaceStroke, to app: WorkspaceApp) -> Bool
    func now() -> Double
    func after(_ seconds: Double, _ block: @escaping () -> Void)
}

struct WorkspaceOutcome {
    let ack: WorkspaceAck?
    let message: String
    let screen: CGRect?

    /// iPadへの合図。確認できた成功だけ色を出し、失敗や未定義の合図は何も出さない（楽観的な表示をしない）。
    var pad: PadOutcome {
        let cells = ack?.cells ?? []
        return PadOutcome(ok: !cells.isEmpty, message: message, screen: screen, cells: cells, seconds: WorkspaceAck.seconds)
    }
}

final class WorkspaceEngine {
    struct Entry {
        let app: WorkspaceApp
        let window: WorkspaceWindow
        let original: CGRect
        let display: WorkspaceDisplay
    }

    static let activationLimit = 1.5
    static let releaseLimit = 1.5
    static let poll = 0.03

    private let backend: WorkspaceBackend
    private(set) var entries: [WorkspaceKind: Entry] = [:]
    private(set) var busy = false
    /// init.luaへの追加を利用者が確認済みか。未確認なら独自の割り当てを送らない。
    var rexBindingsReady = false
    /// 2.1の任意機能。update(_:)で変える。
    private(set) var features = WorkspaceFeatures()
    private var generation = 0
    private var abort: (() -> Void)?

    init(_ backend: WorkspaceBackend) { self.backend = backend }

    func owns(_ window: WorkspaceWindow) -> Bool { entries.values.contains { $0.window == window } }

    /// 窓を動かさずに登録だけを消す。
    func forget() { cancel(); entries.removeAll() }

    /// 待機中の処理を止める。切替の途中なら操作前の状態へ戻す。
    func cancel() { generation &+= 1; abort?() }

    /// 任意機能を切り替える。登録中のClaudeの窓がある間は、元の位置の記録を失わないようClaudeをオフにしない。
    func update(_ f: WorkspaceFeatures) -> WorkspaceFailure? {
        guard !busy else { return WorkspaceFailure(message: "ワークスペースの操作中です。終わってからもう一度切り替えてください。") }
        if !f.claude, let e = entries[.claude] {
            guard backend.status(e.app, e.window) == .gone else {
                return WorkspaceFailure(message: "Claudeの窓が登録中のためオフにできません。⌃⌥⇧6で元に戻すか「登録だけ消去」を使ってから、もう一度オフにしてください。")
            }
            entries[.claude] = nil
        }
        features = f
        return nil
    }

    func run(_ command: WorkspaceCommand, done: @escaping (WorkspaceOutcome) -> Void) {
        guard features.allows(command) else {
            done(failure(command == .showClaude
                ? "Claudeの切替（⌃⌥⇧T）はオフです。Deskの「Claude窓」をオンにしてください。"
                : "Rexの文字サイズ（⌃⌥⇧Y/H）はオフです。Deskの「Rex文字サイズ」をオンにしてください。"))
            return
        }
        guard !busy else { done(failure("前の操作を実行中です。")); return }
        if let why = backend.unavailable() { done(failure(why)); return }
        busy = true
        let finish: (WorkspaceOutcome) -> Void = { [weak self] outcome in
            self?.busy = false
            self?.abort = nil
            done(outcome)
        }
        switch command {
        case .register: finish(register())
        case .restore: finish(restoreAll())
        case .showRex: show(.rex, finish)
        case .showWeb: show(.web, finish)
        case .showClaude: show(.claude, finish)
        case .rexPrevious, .rexNext, .rexList, .webPrevious, .webNext, .webList, .rexFontUp, .rexFontDown: navigate(command, finish)
        }
    }

    // MARK: 登録

    private func register() -> WorkspaceOutcome {
        let app: WorkspaceApp, window: WorkspaceWindow
        switch backend.front() {
        case .failure(let e): return failure(e.message)
        case .success(let f): (app, window) = f
        }
        guard let kind = WorkspaceKind.classify(bundleID: app.bundleID, name: app.name) else {
            return failure("\(app.name)は登録できません。" + (features.claude ? "Rex、Google Chrome、Claudeのいずれか" : "RexまたはGoogle Chrome") + "の窓を手前にしてください。")
        }
        guard features.allows(kind) else {
            return failure("Claudeの窓を使う設定がオフのため登録しません。Deskの「Claude窓」をオンにしてから登録してください。")
        }
        if let e = entries[kind] {
            if e.app == app, e.window == window {
                return success(.registered(kind), "\(kind.title)は登録済みです。元の位置の記録は変えていません。", e.display)
            }
            guard backend.status(e.app, e.window) == .gone else {
                return failure("別の\(kind.title)の窓が登録済みです。先に⌃⌥⇧6で元に戻してから登録してください。")
            }
            entries[kind] = nil
        }
        if let why = backend.reject(window, app.name) { return failure(why) }
        if kind == .claude, !backend.isMain(window) {
            return failure("Claudeの主ウインドウではないため登録できません。Claudeのメインの窓を手前にしてください。")
        }
        guard let current = backend.frame(window) else { return failure("ウインドウ位置を取得できません。") }
        if kind == .claude, current.width < WorkspaceKind.claudeMinimum.width || current.height < WorkspaceKind.claudeMinimum.height {
            return failure("Claudeの窓が小さいため登録できません。通常の大きさのメインの窓を手前にしてください。")
        }
        guard let display = backend.display(containing: current) else {
            return failure("対象の窓の半分より多くを2560×1440ポイントの画面内に置いてください。")
        }
        if let other = entries.values.first, other.display != display {
            return failure("登録する窓はすべて同じ画面に置いてください。")
        }
        let original = backend.adoptLegacy(window, current: current) ?? current
        entries[kind] = Entry(app: app, window: window, original: original, display: display)
        return success(.registered(kind), "\(kind.title)として\(app.name)の窓を登録しました。", display)
    }

    // MARK: 切替

    private func show(_ kind: WorkspaceKind, _ finish: @escaping (WorkspaceOutcome) -> Void) {
        let entry: Entry
        switch usable(kind) {
        case .failure(let e): finish(failure(e.message)); return
        case .success(let e): entry = e
        }
        guard let target = backend.target(kind, on: entry.display) else {
            finish(failure("Dockやメニューバーと重なり表示領域に収まらないため配置できません。")); return
        }
        guard let before = backend.frame(entry.window) else { finish(failure("ウインドウ位置を取得できません。")); return }
        let backend = self.backend
        func undo(_ why: String) -> WorkspaceOutcome {
            let back = backend.move(entry.window, to: before)
            return failure(why + (back ? "窓は操作前の位置に戻しました。" : "窓を操作前の位置に戻せませんでした。⌃⌥⇧6で元に戻してください。"))
        }
        guard backend.move(entry.window, to: target) else {
            finish(undo("\(kind.title)の窓を指定の位置と大きさにできませんでした。")); return
        }
        let refocus = backend.captureFocus(before: entry.app)
        abort = { refocus(); finish(undo("切替を中止しました。")) }
        backend.activate(entry.app, entry.window)
        wait(Self.activationLimit, until: {
            backend.isFront(entry.app, entry.window) && backend.isOnScreen(entry.app, target)
        }) { [weak self] ready in
            guard let self else { return }
            guard ready, backend.matches(entry.window, target) else {
                refocus()
                finish(undo(ready ? "\(kind.title)の窓の配置が切替中に変わりました。" : "\(kind.title)の窓を手前にできませんでした。"))
                return
            }
            finish(self.success(.activated(kind), "\(kind.title)へ切り替えました。", entry.display))
        }
    }

    // MARK: キー送出

    private func navigate(_ command: WorkspaceCommand, _ finish: @escaping (WorkspaceOutcome) -> Void) {
        guard let (kind, stroke) = command.navigation, kind != .claude, let ack = command.sentAck else {
            finish(failure("不明な操作です。")); return
        }
        guard !command.needsRexBinding || rexBindingsReady else {
            finish(failure("Rexのinit.luaに前／次の割り当てを追加し、Deskの「Rexの前／次を設定済み」をオンにしてください。")); return
        }
        func ready() -> Result<Entry, WorkspaceFailure> {
            usable(kind).flatMap { e in
                // Claudeへは何も送らない（分類上起きないが、送り先の確認を二重にする）
                guard e.app.bundleID != WorkspaceKind.claudeBundleID else {
                    return .failure(WorkspaceFailure(message: "Claudeへはキーを送りません。"))
                }
                return backend.isFront(e.app, e.window) ? .success(e)
                    : .failure(WorkspaceFailure(message: "登録した\(kind.title)の窓が手前にないため、キーを送りませんでした。先に\(kind.title)へ切り替えてください。"))
            }
        }
        if case .failure(let e) = ready() { finish(failure(e.message)); return }
        abort = { [weak self] in if let self { finish(self.failure("キー送出を中止しました。")) } }
        wait(Self.releaseLimit, until: { [backend] in backend.keysReleased(command.keyCode) }) { [weak self] released in
            guard let self else { return }
            guard released else { finish(self.failure("修飾キーが離されていないため、キーを送りませんでした。")); return }
            // 待っている間に前面が変わることがあるため、送る直前にもう一度確認する。送るのは1回だけで再送しない
            switch ready() {
            case .failure(let e): finish(self.failure(e.message))
            case .success(let e):
                finish(self.backend.post(stroke, to: e.app)
                    ? self.success(ack, "\(command.title)のキーを送りました。", e.display)
                    : self.failure("キーを送れませんでした。"))
            }
        }
    }

    // MARK: 元に戻す

    /// 全部戻せたときだけ登録を消す。1つでも失敗したら、動かした窓も操作前の位置へ戻す。
    private func restoreAll() -> WorkspaceOutcome {
        guard !entries.isEmpty else { return failure("登録した窓はありません。") }
        let screen = entries.values.first?.display
        var plan: [(kind: WorkspaceKind, entry: Entry, before: CGRect)] = []
        var closed: [String] = []
        for kind in WorkspaceKind.allCases {
            guard let e = entries[kind] else { continue }
            if backend.status(e.app, e.window) == .gone { closed.append(kind.title); continue }
            if case .failure(let why) = usable(kind) { return failure(why.message) }
            guard let before = backend.frame(e.window) else { return failure("\(kind.title)のウインドウ位置を取得できません。") }
            plan.append((kind, e, before))
        }
        guard !plan.isEmpty else {
            entries.removeAll()
            return failure("登録した窓は閉じられていました。戻す窓がないため登録だけを解除しました。", screen)
        }
        for (i, item) in plan.enumerated() where !backend.move(item.entry.window, to: item.entry.original) {
            var stuck: [String] = []
            for moved in plan[...i].reversed() where !backend.move(moved.entry.window, to: moved.before) { stuck.append(moved.kind.title) }
            return failure("\(item.kind.title)の窓を元に戻せませんでした。登録は残しています。"
                + (stuck.isEmpty ? "窓は操作前の位置のままです。" : "\(stuck.joined(separator: "・"))の位置を確認してください。"))
        }
        entries.removeAll()
        let note = closed.isEmpty ? "" : "（\(closed.joined(separator: "・"))は閉じられていたため登録だけ解除）"
        return success(.restored, "登録した窓を元の位置と大きさに戻し、登録を解除しました。" + note, screen)
    }

    // MARK: 共通

    private func usable(_ kind: WorkspaceKind) -> Result<Entry, WorkspaceFailure> {
        func no(_ m: String) -> Result<Entry, WorkspaceFailure> { .failure(WorkspaceFailure(message: m)) }
        guard let e = entries[kind] else { return no("\(kind.title)は未登録です。対象の窓を手前にして⌃⌥⇧0で登録してください。") }
        switch backend.status(e.app, e.window) {
        case .gone:
            entries[kind] = nil
            return no("登録した\(kind.title)の窓は閉じられています。新しい窓を手前にして⌃⌥⇧0で登録してください。")
        case .unresponsive: return no("\(kind.title)が応答しません。続く場合はDeskの「登録だけ消去」を使ってください。")
        case .alive: break
        }
        guard backend.isConnected(e.display) else {
            return no("登録したときの画面が見つかりません。画面構成を戻すか、Deskの「登録だけ消去」後に登録し直してください。")
        }
        if let why = backend.reject(e.window, e.app.name) { return no(why) }
        return .success(e)
    }

    private func wait(_ limit: Double, until ready: @escaping () -> Bool, then: @escaping (Bool) -> Void) {
        let token = generation, deadline = backend.now() + limit
        func step() {
            guard token == generation else { return }
            if ready() { then(true) }
            else if backend.now() >= deadline { then(false) }
            else { backend.after(Self.poll) { step() } }
        }
        step()
    }

    private func success(_ ack: WorkspaceAck, _ message: String, _ display: WorkspaceDisplay?) -> WorkspaceOutcome {
        WorkspaceOutcome(ack: ack, message: message, screen: display?.frame)
    }

    private func failure(_ message: String, _ display: WorkspaceDisplay? = nil) -> WorkspaceOutcome {
        WorkspaceOutcome(ack: nil, message: message, screen: (display ?? entries.values.first?.display)?.frame)
    }
}
