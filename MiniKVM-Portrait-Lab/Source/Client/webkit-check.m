// Optional check in the system WebKit without any visible window, using in-memory pages only.
// clang -fobjc-arc -framework Cocoa -framework WebKit webkit-check.m -o .build/webkit-check && .build/webkit-check .
#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>
static NSString *Read(NSString *dir, NSString *name) {
    return [NSString stringWithContentsOfFile:[dir stringByAppendingPathComponent:name] encoding:NSUTF8StringEncoding error:nil];
}
@interface Check : NSObject <WKNavigationDelegate>
@property WKWebView *web;
@property NSWindow *holder;
@property NSString *dir;
@property int step, failed;
@end
@implementation Check
- (void)run {
    WKWebViewConfiguration *c = [WKWebViewConfiguration new];
    c.websiteDataStore = WKWebsiteDataStore.nonPersistentDataStore;
    c.mediaTypesRequiringUserActionForPlayback = WKAudiovisualMediaTypeNone;
    c.preferences.inactiveSchedulingPolicy = WKInactiveSchedulingPolicyNone;
    // Test only: hidden pages otherwise run timers about once a second and the check runs out of time.
    @try { [c.preferences setValue:@NO forKey:@"hiddenPageDOMTimerThrottlingEnabled"]; } @catch (NSException *e) { puts("note: timer throttling stays on"); }
    // A view without a window counts as hidden, so frames are driven by a timer here.
    NSString *shim = @"window.requestAnimationFrame=f=>setTimeout(()=>f(performance.now()),16);window.cancelAnimationFrame=clearTimeout;"
        "Object.defineProperty(document,'hidden',{get:()=>false});window.alerts=[];window.alert=m=>alerts.push(m);";
    [c.userContentController addUserScript:[[WKUserScript alloc] initWithSource:shim injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:YES]];
    self.web = [[WKWebView alloc] initWithFrame:NSMakeRect(0, 0, 1620, 2020) configuration:c];
    self.web.navigationDelegate = self;
    // WebKit only starts media for a view that belongs to a window. This one is never ordered in, so nothing appears on screen.
    self.holder = [[NSWindow alloc] initWithContentRect:self.web.frame styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:YES];
    self.holder.releasedWhenClosed = NO;
    self.holder.contentView = self.web;
    [self.web loadHTMLString:Read(self.dir, @"Demo.html") baseURL:nil];
}
- (void)webView:(WKWebView *)w didFinishNavigation:(WKNavigation *)n {
    NSString *head = @"const wait=ms=>new Promise(r=>setTimeout(r,ms));const until=async f=>{for(let i=0;i<100;i++){window.__ticks=(window.__ticks||0)+1;if(f())return true;await wait(100)}return false};"
        "const px=(c,x,y)=>[...c.getContext('2d').getImageData(x,y,1,1).data].slice(0,3);const near=(a,b)=>a.every((v,i)=>Math.abs(v-b[i])<=60);";
    NSString *demo = @"const D=__vpadDemo,V=D.view(),st=()=>V.state(),r={};r.shown=await until(()=>st().shown);r.scale=st().fit.s;"
        "const a=D.P.getContext('2d').getImageData(0,0,1440,1976).data,b=V.canvas.getContext('2d').getImageData(0,0,V.canvas.width,V.canvas.height).data;"
        "let diff=a.length===b.length?0:-1;if(!diff)for(let i=0;i<a.length;i++)if(a[i]!==b[i])diff++;r.differentBytes=diff;"
        "const ev=(t,u,v)=>{const f=st().fit,W=V.frame.contentWindow;V.canvas.dispatchEvent(new W.PointerEvent(t,{pointerId:1,isPrimary:true,button:0,clientX:(f.left+(u+.5)/1440*f.w)/f.k,clientY:(f.top+(v+.5)/1976*f.h)/f.k}))};"
        "ev('pointerdown',300,300);ev('pointerup',300,300);r.count=D.state.count;ev('pointerdown',700,1500);ev('pointermove',700,1000);ev('pointerup',700,1000);r.scroll=D.state.scroll;"
        "D.state.hidden=true;D.state.dirty=true;r.blanked=await until(()=>!st().shown);D.state.hidden=false;D.state.dirty=true;r.back=await until(()=>st().shown);V.close();r.closed=!document.querySelector('iframe');"
        "r.ok=r.shown&&r.scale===1&&diff===0&&r.count===1&&r.scroll===500&&r.blanked&&r.back&&r.closed;return JSON.stringify(r)";
    NSString *live = @"const r=window.__r={origin:location.origin},C=document.createElement('canvas');C.width=2560;C.height=1440;const x=C.getContext('2d');let mark=true;"
        "const draw=()=>{x.fillStyle='#050505';x.fillRect(0,0,2560,1440);x.fillStyle='#406080';x.fillRect(292,0,1976,1440);"
        "[['#ff0000',2068,0],['#00ff00',2068,1240],['#0000ff',292,0],['#ffff00',292,1240]].forEach(([c,a,b])=>{x.fillStyle=c;x.fillRect(a,b,200,200)});"
        "if(mark)['00FFFF','FF00FF','FFFF00','00FF00','0000FF','FF0000','FFFFFF','00FFFF'].forEach((c,i)=>{x.fillStyle='#'+c;x.fillRect(96,512+i*48,64,48)})};"
        "draw();const timer=setInterval(draw,50),v=document.querySelector('video');v.srcObject=C.captureStream(30);v.play().catch(e=>{r.play=e.name});"
        "r.video=await until(()=>v.videoWidth===2560&&v.readyState>=2);const before=v.outerHTML;(0,eval)(code);const V=window.__vpadPortrait;r.alerts=alerts;if(!V)return JSON.stringify(r);"
        "r.shown=await until(()=>V.state().shown);r.message=V.state().message;"
        "if(r.shown){r.corners=[px(V.canvas,100,100),px(V.canvas,1340,100),px(V.canvas,100,1876),px(V.canvas,1340,1876)];r.right=[[255,0,0],[0,255,0],[0,0,255],[255,255,0]].every((c,i)=>near(r.corners[i],c));"
        "mark=false;r.blanked=await until(()=>!V.state().shown);mark=true;r.back=await until(()=>V.state().shown)}"
        "V.close();clearInterval(timer);r.untouched=before===v.outerHTML&&!v.paused;r.closed=!document.querySelector('iframe');r.ok=!!(r.shown&&r.right&&r.blanked&&r.back&&r.untouched&&r.closed);return JSON.stringify(r)";
    BOOL first = self.step == 0;
    NSString *code = [[[Read(self.dir, @"bookmark.txt") stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] substringFromIndex:11] stringByRemovingPercentEncoding];
    [w callAsyncJavaScript:[head stringByAppendingString:first ? demo : live] arguments:@{@"code": code} inFrame:nil inContentWorld:WKContentWorld.pageWorld completionHandler:^(id result, NSError *error) {
        printf("%s %s\n", first ? "demo" : "live", [(error ? error.description : [result description]) UTF8String]);
        if (error || ![result containsString:@"\"ok\":true"]) self.failed++;
        if (!first) exit(self.failed ? 1 : 0);
        self.step = 1;
        // Real allowed origin, but the page itself comes from this string and its policy forbids loading anything.
        [w loadHTMLString:@"<!doctype html><meta http-equiv='Content-Security-Policy' content=\"default-src 'none'; script-src 'unsafe-eval'\"><div id='stream-box'><video muted playsinline></video></div>" baseURL:[NSURL URLWithString:@"https://comet-alt.example.invalid/"]];
    }];
}
@end
int main(int argc, char **argv) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSApp.activationPolicy = NSApplicationActivationPolicyProhibited;
        Check *c = [Check new];
        c.dir = argc > 1 ? @(argv[1]) : @".";
        [c run];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 80 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            printf("timeout step=%d loading=%d\n", c.step, c.web.loading);
            [c.web evaluateJavaScript:@"(()=>{const v=document.querySelector('video'),k=v&&v.srcObject&&v.srcObject.getVideoTracks()[0];return JSON.stringify({r:window.__r,ticks:window.__ticks,t:performance.now(),vis:document.visibilityState,video:v&&{w:v.videoWidth,ready:v.readyState,net:v.networkState,paused:v.paused,err:v.error&&v.error.message},track:k&&{state:k.readyState,muted:k.muted,enabled:k.enabled}})})()" completionHandler:^(id v, NSError *e) { printf("partial %s\n", [(e ? e.description : [v description]) UTF8String]); exit(2); }];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ puts("page unresponsive"); exit(2); });
        });
        [NSApp run];
    }
}
