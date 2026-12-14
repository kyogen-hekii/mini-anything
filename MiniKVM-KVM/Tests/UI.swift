func verify(_ v:Bool,_ name:String){
 if !v{ print("FAIL",name);exit(1) }
 print("PASS",name)
}
DispatchQueue.main.asyncAfter(deadline:.now()+1.2){
 let d=miniKVMDesk
 let win=d.win
 verify(win.isVisible && win.isKeyWindow,"visible and key")
 verify(d.draftSV.bounds.height>50 && d.respSV.bounds.height>130 && d.rxBtn.bounds.width>30,"visible fields")
 let text="漢字\n🚀"
 let keys=FrameDecoder.encode(text)!
 func dispatch(_ k:UInt16, _ flags:NSEvent.ModifierFlags=[]){
  for t:NSEvent.EventType in [.keyDown,.keyUp]{
   let e=NSEvent.keyEvent(with:t,location:.zero,modifierFlags:flags,timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:win.windowNumber,context:nil,characters:"x",charactersIgnoringModifiers:"x",isARepeat:false,keyCode:k)!
   win.sendEvent(e)
  }
 }
 d.draft.string="old"
 d.beginRx()
 verify(d.rx && !d.sendBtn.isEnabled,"armed without Claude")
 dispatch(12);dispatch(42)
 verify(!d.rx && d.draft.string=="old","unknown key rejected")
 d.beginRx()
 dispatch(12)
 d.windowDidResignKey(Notification(name:NSWindow.didResignKeyNotification,object:win))
 verify(!d.rx && d.draft.string=="old","focus loss")
 d.beginRx()
 for k in keys {dispatch(k)}
 verify(!d.rx && d.draft.string==text && d.running==false && d.resp.string.isEmpty,"HID draft no automatic action")
 d.beginRx()
 dispatch(12,.shift)
 verify(!d.rx && d.draft.string==text,"modified key rejected")
 d.beginRx()
 dispatch(12);d.rxLast=ProcessInfo.processInfo.systemUptime-3;d.tick()
 verify(!d.rx && d.draft.string==text,"idle timeout preserves draft")
 let initial=d.draft.font?.pointSize ?? 0
 d.larger()
 verify((d.draft.font?.pointSize ?? 0)>initial,"increase type")
 d.smaller()
 verify(!d.smoothOn,"scroll opt in")
 if NSScreen.screens.count==1,let screen=NSScreen.main {
  let before=win.frame
  win.setFrameOrigin(NSPoint(x:before.minX+42,y:before.minY))
  let offset=win.frame
  _=d.control.fit(NSRunningApplication.current)
  verify(abs(win.frame.minX-screen.visibleFrame.minX)<=2 && win.frame.maxX<=screen.frame.midX+2,"own window left")
  _=d.control.restore()
  verify(abs(win.frame.minX-offset.minX)<=2 && abs(win.frame.width-offset.width)<=2,"own window restore")
 }else{print("SKIP multiple screens")}
 print("PASS UI complete")
 exit(0)
}
DispatchQueue.main.asyncAfter(deadline:.now()+8){ print("FAIL UI timeout");exit(1) }
