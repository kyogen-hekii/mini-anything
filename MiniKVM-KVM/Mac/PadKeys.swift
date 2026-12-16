import AppKit
import Carbon

final class PadKeys {
    private typealias Handler = (Int) -> (Bool, String)

    private static let signature: OSType = 0x5044_4B59 // "PDKY"
    private static let modifiers = UInt32(controlKey | optionKey | shiftKey)
    private static let keyCodes = [kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9] // コマンド 1, 2, 3
    private static let names = ["Artifact配置", "アプリ全体配置", "元に戻す"]
    private static let markerRect = CGRect(x: 1152, y: 0, width: 256, height: 64) // AX 左上基準
    private static let staleHold: EventTime = 3 // 離し通知が失われた場合の保険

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

    init() {}

    deinit { stop() }

    func start(_ handler: @escaping (Int) -> (Bool, String)) -> Bool {
        if !Thread.isMainThread { return DispatchQueue.main.sync { start(handler) } }
        stop()
        let target = GetApplicationEventTarget()
        let specs = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        let status = InstallEventHandler(target, { _, event, data in
            guard let event, let data else { return OSStatus(eventNotHandledErr) }
            return Unmanaged<PadKeys>.fromOpaque(data).takeUnretainedValue().receive(event)
        }, numericCast(specs.count), specs, Unmanaged.passUnretained(self).toOpaque(), &eventHandler)
        guard status == noErr else { stop(); return false }
        for (index, code) in Self.keyCodes.enumerated() {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: Self.signature, id: UInt32(index + 1))
            guard RegisterEventHotKey(UInt32(code), Self.modifiers, id, target,
                                      OptionBits(kEventHotKeyExclusive), &ref) == noErr,
                  let ref else { stop(); return false }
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
              id.signature == Self.signature, (1...3).contains(id.id) else { return OSStatus(eventNotHandledErr) }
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
        let token = generation
        DispatchQueue.main.async { [weak self] in
            guard let self, self.generation == token else { return }
            let (ok, message) = handler(command)
            guard self.generation == token else { return }
            self.busy = false
            self.quietUntil = GetCurrentEventTime()
            if ok { self.showMarker(command) } else { self.showError(command, message) }
        }
        return noErr
    }

    private func showMarker(_ command: Int) {
        hide(toast, &toastHide)
        guard let frame = Self.appKit(Self.markerRect) else { return }
        let panel = marker ?? Self.makePanel(opaque: true)
        marker = panel
        let swatch = Swatch()
        swatch.colors = [Self.rgb(1, 0, 1), Self.rgb(0, 1, 1), Self.rgb(1, 1, 0),
                         [Self.rgb(1, 0, 0), Self.rgb(0, 1, 0), Self.rgb(0, 0, 1)][command - 1]]
        panel.setFrame(frame, display: false)
        panel.contentView = swatch
        present(panel, 1.6, &markerHide)
    }

    private func showError(_ command: Int, _ message: String) {
        hide(marker, &markerHide)
        guard let screen = NSScreen.screens.first?.frame else { return }
        let detail = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = "「\(Self.names[command - 1])」に失敗しました" + (detail.isEmpty ? "" : "\n" + detail)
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

    private static func appKit(_ rect: CGRect) -> CGRect? {
        guard let primary = NSScreen.screens.first else { return nil }
        return CGRect(x: rect.minX, y: primary.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
    }

    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSColor {
        NSColor(deviceRed: r, green: g, blue: b, alpha: 1)
    }

    private static func makePanel(opaque: Bool) -> Panel {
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

    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    }

    private final class Swatch: NSView {
        var colors: [NSColor] = []

        override func draw(_ dirtyRect: NSRect) {
            guard !colors.isEmpty else { return }
            let width = bounds.width / CGFloat(colors.count)
            for (index, color) in colors.enumerated() {
                color.setFill()
                NSRect(x: width * CGFloat(index), y: 0, width: width, height: bounds.height).fill()
            }
        }
    }
}
