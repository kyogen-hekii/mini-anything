import AppKit
import Carbon

struct PadKeySet {
    let signature: OSType
    let keys: [(code: Int, name: String)] // コマンド 1, 2, 3, …

    static let legacy = PadKeySet(signature: 0x5044_4B59, keys: [ // "PDKY"
        (kVK_ANSI_7, "Artifact配置"), (kVK_ANSI_8, "アプリ全体配置"), (kVK_ANSI_9, "元に戻す"),
    ])
    static let workspace = PadKeySet(signature: 0x5044_4B57, // "PDKW"
                                     keys: WorkspaceCommand.allCases.map { (Int($0.keyCode), $0.title) })

    /// 登録するキー。IDはkeysの位置+1で、登録しないキーがあっても番号は変わらない。
    func active(_ include: (Int) -> Bool) -> [(id: Int, code: Int, name: String)] {
        keys.enumerated().compactMap { include($0.offset + 1) ? ($0.offset + 1, $0.element.code, $0.element.name) : nil }
    }
}

struct PadOutcome {
    let ok: Bool
    let message: String
    let screen: CGRect?
    let cells: [Int] // 3ビットRGB
    let seconds: Double

    static func legacyCells(_ command: Int) -> [Int] { [0b101, 0b011, 0b110, [0b100, 0b010, 0b001][command - 1]] }
}

final class PadKeys {
    typealias Handler = (Int, @escaping (PadOutcome) -> Void) -> Void

    private static let modifiers = UInt32(controlKey | optionKey | shiftKey)
    private static let markerRect = CGRect(x: 1152, y: 0, width: 256, height: 64) // AX 左上基準
    private static let staleHold: EventTime = 3 // 離し通知が失われた場合の保険

    private let set: PadKeySet
    var screenFrame: (() -> CGRect?)?
    var willRun: (() -> Void)? // もう一方の組の古い合図を消す
    private(set) var failure = ""
    private var eventHandler: EventHandlerRef?
    private var hotKeys: [EventHotKeyRef] = []
    private var handler: Handler?
    private var down: [Int: EventTime] = [:]
    private var busy = false
    private var quietUntil: EventTime = 0
    private var generation = 0
    private var marker: Panel?
    private var toast: Panel?
    private var markerHide: DispatchWorkItem?
    private var toastHide: DispatchWorkItem?

    init(_ set: PadKeySet = .legacy) { self.set = set }

    deinit { stop() }

    func start(_ handler: @escaping (Int) -> (Bool, String)) -> Bool {
        start(async: { [weak self] command, done in
            let (ok, message) = handler(command)
            done(PadOutcome(ok: ok, message: message, screen: self?.screenFrame?(), cells: PadOutcome.legacyCells(command), seconds: 1.6))
        })
    }

    /// includeで選んだIDのキーだけを登録する（既定はすべて）。
    func start(async handler: @escaping Handler, include: (Int) -> Bool = { _ in true }) -> Bool {
        if !Thread.isMainThread { return DispatchQueue.main.sync { start(async: handler, include: include) } }
        stop()
        failure = ""
        let target = GetApplicationEventTarget()
        let specs = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        let status = InstallEventHandler(target, { _, event, data in
            guard let event, let data else { return OSStatus(eventNotHandledErr) }
            return Unmanaged<PadKeys>.fromOpaque(data).takeUnretainedValue().receive(event)
        }, numericCast(specs.count), specs, Unmanaged.passUnretained(self).toOpaque(), &eventHandler)
        guard status == noErr else { stop(); failure = "イベント受信（\(status)）"; return false }
        for key in set.active(include) {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: set.signature, id: UInt32(key.id))
            let result = RegisterEventHotKey(UInt32(key.code), Self.modifiers, id, target, OptionBits(kEventHotKeyExclusive), &ref)
            guard result == noErr, let ref else { stop(); failure = "「\(key.name)」のキー（\(result)）"; return false }
            hotKeys.append(ref)
        }
        self.handler = handler
        return true
    }

    func stop() {
        if !Thread.isMainThread { DispatchQueue.main.sync { stop() }; return }
        for ref in hotKeys { UnregisterEventHotKey(ref) }
        hotKeys.removeAll()
        if let eventHandler { RemoveEventHandler(eventHandler) }
        eventHandler = nil
        handler = nil
        down.removeAll()
        busy = false
        generation &+= 1
        hide(marker, &markerHide)
        hide(toast, &toastHide)
    }

    private func receive(_ event: EventRef) -> OSStatus {
        var id = EventHotKeyID()
        guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                nil, numericCast(MemoryLayout<EventHotKeyID>.size), nil, &id) == noErr,
              id.signature == set.signature, (1...set.keys.count).contains(Int(id.id)) else { return OSStatus(eventNotHandledErr) }
        let command = Int(id.id)
        let time = GetEventTime(event)
        if GetEventKind(event) == UInt32(kEventHotKeyReleased) {
            down[command] = nil
            return noErr
        }
        let previous = down.updateValue(time, forKey: command)
        guard previous.map({ time - $0 > Self.staleHold }) ?? true,
              !busy, time >= quietUntil, let handler else { return noErr }
        busy = true
        clearMarker()
        willRun?()
        let token = generation
        DispatchQueue.main.async { [weak self] in
            guard let self, self.generation == token else { return }
            handler(command) { [weak self] outcome in
                guard let self, self.generation == token else { return }
                self.busy = false
                self.quietUntil = GetCurrentEventTime()
                if outcome.ok { self.showMarker(outcome) } else { self.showError(command, outcome) }
            }
        }
        return noErr
    }

    func clearMarker() { hide(marker, &markerHide) }

    private func showMarker(_ outcome: PadOutcome) {
        hide(toast, &toastHide)
        guard let screen = outcome.screen else { return }
        let frame = PadLayout.marker(local: Self.markerRect, screen: screen)
        let panel = marker ?? Self.makePanel(opaque: true)
        marker = panel
        let swatch = Swatch()
        swatch.cells = outcome.cells
        panel.setFrame(frame, display: false)
        panel.contentView = swatch
        present(panel, outcome.seconds, &markerHide)
    }

    private func showError(_ command: Int, _ outcome: PadOutcome) {
        hide(marker, &markerHide)
        guard let screen = outcome.screen ?? NSScreen.main?.frame else { return }
        let detail = outcome.message.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = "「\(set.keys[command - 1].name)」に失敗しました" + (detail.isEmpty ? "" : "\n" + detail)
        let label = NSTextField(wrappingLabelWithString: text)
        label.isSelectable = false
        label.font = .boldSystemFont(ofSize: 22)
        label.textColor = .white
        label.alignment = .center
        label.preferredMaxLayoutWidth = 720
        let size = label.fittingSize
        let pad: CGFloat = 24
        let frame = NSRect(x: screen.midX - size.width / 2 - pad, y: screen.midY - size.height / 2 - pad,
                           width: size.width + pad * 2, height: size.height + pad * 2)
        let background = NSView(frame: NSRect(origin: .zero, size: frame.size))
        background.wantsLayer = true
        background.layer?.backgroundColor = NSColor(white: 0, alpha: 0.85).cgColor
        background.layer?.cornerRadius = 14
        label.frame = NSRect(x: pad, y: pad, width: size.width, height: size.height)
        background.addSubview(label)
        let panel = toast ?? Self.makePanel(opaque: false)
        toast = panel
        panel.setFrame(frame, display: false)
        panel.contentView = background
        present(panel, 2.0, &toastHide)
    }

    private func present(_ panel: Panel, _ seconds: Double, _ timer: inout DispatchWorkItem?) {
        timer?.cancel()
        panel.orderFrontRegardless()
        let item = DispatchWorkItem { [weak panel] in panel?.orderOut(nil) }
        timer = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    private func hide(_ panel: Panel?, _ timer: inout DispatchWorkItem?) {
        timer?.cancel()
        timer = nil
        panel?.orderOut(nil)
    }

    /// 手前に出ず、クリックもスクロールも受けない表示専用の窓
    static func makePanel(opaque: Bool) -> Panel {
        let panel = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.hasShadow = false
        panel.animationBehavior = .none
        panel.isOpaque = opaque
        panel.backgroundColor = opaque ? .black : .clear
        panel.colorSpace = .deviceRGB
        return panel
    }

    final class Panel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    }

    final class Swatch: NSView {
        var cells: [Int] = []

        override func draw(_ dirtyRect: NSRect) {
            guard !cells.isEmpty else { return }
            let width = bounds.width / CGFloat(cells.count)
            for (index, c) in cells.enumerated() {
                NSColor(deviceRed: CGFloat(c >> 2 & 1), green: CGFloat(c >> 1 & 1), blue: CGFloat(c & 1), alpha: 1).setFill()
                NSRect(x: width * CGFloat(index), y: 0, width: width, height: bounds.height).fill()
            }
        }
    }
}
