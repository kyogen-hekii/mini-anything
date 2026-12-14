import Foundation
func check(_ ok:Bool, _ name:String) {
 guard ok else{print("FAIL",name);exit(1)}
 print("PASS",name)
}
let r=ClaudeRunner()
func run(_ text:String,expect:String?,stop:Bool=false,live:Bool=false) {
 var calls=0,updates=[String](),msg:String?=nil
 let deadline=Date().addingTimeInterval(live ? 180:12)
 r.start(text,update:{updates.append($0)},done:{calls+=1;msg=$0})
 if stop { DispatchQueue.main.asyncAfter(deadline:.now()+0.35){r.stop()} }
 while calls==0 && Date()<deadline{RunLoop.main.run(until:Date().addingTimeInterval(0.04))}
 check(calls==1,"callback")
 if let expected=expect {
  if msg != nil {print("FAIL CLI error");exit(1)}
  check(updates.last?.trimmingCharacters(in:.whitespacesAndNewlines)==expected,live ? "Claude live Japanese" : "stdin and final once")
 }else{check(msg != nil,stop ? "stopped":"reject/error")}
}
if CommandLine.arguments.contains("live"){
 run("動作試験です。「青空435」だけをかぎ括弧なしで一度だけ返してください。",expect:"青空435",live:true)
}else{
 run(" ",expect:nil)
 run("漢字\n$HOME; echo x",expect:"受信成功")
 run("hold",expect:nil,stop:true)
 run("bad",expect:nil)
 run("missing",expect:nil)
 run("漢字\n$HOME; echo x",expect:"受信成功")
}
