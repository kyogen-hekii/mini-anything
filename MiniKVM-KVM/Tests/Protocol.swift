import Foundation
let keys:[UInt16]=[0,11,8,2,14,3,5,4,34,38,40,37,46,45,31,35,12,15,1,17,32,9,13,7,16,6]
func check(_ cond:Bool,_ name:String){
 if !cond{print("FAIL",name);exit(1)}
 print("PASS",name)
}
var n=0
while let line=readLine(){
 n+=1
 let parts=line.components(separatedBy:"\t")
 var receiver=FrameDecoder(), received=[String]()
 for (i,k) in parts[1].utf8.enumerated(){
  let t=Double(i)*0.04+(i>7 && parts[0]=="gap" ? 3:0)
  if case .received(let text)=receiver.feed(keys[Int(k)-65],now:t){ received.append(text) }
 }
 check(parts[0]=="ok" ? (received.count==1 && received[0].utf8.map{String(format:"%02x",$0)}.joined()==parts[2]) : received.isEmpty,"frame \(n) "+parts[0])
}
check(n>0,"input provided")
for v in [1,-1,9,40,-75]{
 var s=Smoother()
 s.push(v)
 let ticks=(0..<32).map{_ in s.tick()}
 check(ticks.reduce(0,+)==v && ticks.allSatisfy{$0*v>=0} && s.pending==0,"net \(v)")
 if abs(v)>=40 {check(ticks.filter{$0 != 0}.count>1,"distributed \(v)")}
}
var s=Smoother()
s.push(80);_ = s.tick();s.push(-48)
check((0..<32).map{_ in s.tick()}.reduce(0,+) == -48,"reverse")
for _ in 0..<200 {s.push(56)}
check(s.pending<2048,"bounded")
s.reset();check(s.tick()==0 && s.pending==0,"reset")
