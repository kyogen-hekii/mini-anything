#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>
@interface Harness:NSObject<WKScriptMessageHandler>
@end
@implementation Harness
- (void)userContentController:(WKUserContentController*)c didReceiveScriptMessage:(WKScriptMessage*)msg {
    printf("%s\n",[[msg.body description] UTF8String]);fflush(stdout);
    if([msg.body hasPrefix:@"DONE"])exit(0);
    if([msg.body hasPrefix:@"FAIL"])exit(1);
}
@end
int main(){
 @autoreleasepool{
  [NSApplication sharedApplication];[NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
  WKWebViewConfiguration *c=[WKWebViewConfiguration new];
  c.websiteDataStore=[WKWebsiteDataStore nonPersistentDataStore];
  [c.userContentController addScriptMessageHandler:[Harness new] name:@"test"];
  NSRect r=NSMakeRect(0,0,744,1001);
  NSWindow *win=[[NSWindow alloc] initWithContentRect:r styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
  win.ignoresMouseEvents=YES;win.alphaValue=0.01;
  WKWebView *web=[[WKWebView alloc] initWithFrame:r configuration:c];
  win.contentView=web;[win orderBack:nil];
  NSString *s=[NSString stringWithContentsOfFile:@"fixture35.html" encoding:NSUTF8StringEncoding error:nil];
  [web loadHTMLString:s baseURL:[NSURL URLWithString:@"https://comet.example.invalid/"]];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW,16*NSEC_PER_SEC),dispatch_get_main_queue(),^{fprintf(stderr,"test timeout\n");exit(2);});
  [NSApp run];[win orderOut:nil];
 }
 return 0;
}
