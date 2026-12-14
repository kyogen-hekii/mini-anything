final class WindowWheel: NSEvent {
    var pt = NSPoint.zero
    var mods = NSEvent.ModifierFlags()
    var scrollPhase = NSEvent.Phase()
    override var type: NSEvent.EventType { .scrollWheel }
    override var locationInWindow: NSPoint { pt }
    override var scrollingDeltaY: CGFloat { -1 }
    override var scrollingDeltaX: CGFloat { 0 }
    override var phase: NSEvent.Phase { scrollPhase }
    override var momentumPhase: NSEvent.Phase { [] }
    override var modifierFlags: NSEvent.ModifierFlags { mods }
}
func accept(_ ok: Bool, _ label: String) {
    if !ok { print("FAIL", label); exit(1) }
    print("PASS",label)
}
DispatchQueue.main.asyncAfter(deadline:.now()+1.1) {
    let d = miniKVMDesk, own = NSRunningApplication.current
    accept(d.win.isKeyWindow && !d.smoothOn && d.px == 40, "40 default, initially off")
    func event(_ y:Int32, _ x:Int32=0) -> CGEvent {
        let e = CGEvent(scrollWheelEvent2Source:nil, units:.line, wheelCount:2, wheel1:y, wheel2:x, wheel3:0)!
        e.flags = [];return e
    }
    let step = DesktopControl.wheelStep
    accept(step(event(-6)) == -1 && step(event(4)) == 1, "normalise vertical")
    accept(step(event(1,2)) == 0, "horizontal pass")
    let mods = event(1);mods.flags = .maskCommand
    accept(step(mods) == 0, "modifier pass")
    let precision = event(1);precision.setIntegerValueField(.scrollWheelEventIsContinuous,value:1)
    accept(step(precision) == 1, "phase free high precision wheel")
    precision.setIntegerValueField(.scrollWheelEventScrollPhase,value:2)
    accept(step(precision) == 0, "phase pass")
    let inertia = event(-1);inertia.setIntegerValueField(.scrollWheelEventMomentumPhase,value:1)
    accept(step(inertia)==0,"trackpad momentum pass")
    d.startSmooth(own)
    accept(d.localOn && d.smoothOn && !d.control.isSmoothing, "selected Desk without global tap")
    for tv in [d.draft,d.resp] {
        tv.string = (1...180).map(String.init).joined(separator:"\n")
        tv.layoutManager!.ensureLayout(for:tv.textContainer!)
        tv.scrollToBeginningOfDocument(nil)
    }
    d.win.contentView?.layoutSubtreeIfNeeded()
    let a=d.draftSV.contentView,b=d.respSV.contentView
    func y()-> CGFloat { a.bounds.minY }
    let begin=y(), ans=b.bounds.minY
    let start=d.wDrawn
    let wheel=WindowWheel()
    wheel.pt=a.convert(NSPoint(x:a.bounds.midX,y:a.bounds.midY),to:nil)
    wheel.scrollPhase = .changed
    accept(!d.handle(wheel),"trackpad not intercepted")
    wheel.scrollPhase = [];wheel.mods = .command
    accept(!d.handle(wheel),"command wheel not intercepted")
    wheel.mods = []
    d.win.sendEvent(wheel)
    accept(d.wSent==1,"NSWindow routed wheel to draft")
    DispatchQueue.main.asyncAfter(deadline:.now()+0.45) {
        print("observed",d.wheelInfo.stringValue,begin,y(),a.documentRect)
        accept(abs(y()-begin-40)<1 && d.wDrawn-start==8 && d.wheelTimer==nil,"one 40px pulse in eight actual clip steps")
        accept(b.bounds.minY==ans,"answer stayed still")
        d.pushLocal(d.draftSV,pixels:80)
        d.wheelTick();let before=y()
        d.pushLocal(d.draftSV,pixels:-40);d.wheelTick()
        accept(y()<before,"immediate reverse")
        let draft=y()
        d.pushLocal(d.respSV,pixels:40);d.wheelTick()
        accept(draft==y() && b.bounds.minY>ans,"switched to answer")
        d.windowDidResignKey(Notification(name:NSWindow.didResignKeyNotification,object:d.win))
        accept(d.wheelTimer==nil && d.smoother.pending==0,"focus loss stops motion")
        for _ in 0..<5 { d.pushLocal(d.draftSV,pixels:40); for _ in 0..<8 {d.wheelTick()} }
        accept(abs(y()-draft-200)<1,"five inputs 200px")
        d.pushLocal(d.draftSV,pixels:40);d.smoothOff(nil)
        accept(!d.smoothOn && !d.localOn && d.smoother.pending==0 && d.wheelTimer==nil,"off cancels queued motion")
        accept(!d.handle(wheel),"normal wheel restored")
        exit(0)
    }
}
DispatchQueue.main.asyncAfter(deadline:.now()+7){print("FAIL timeout");exit(1)}
