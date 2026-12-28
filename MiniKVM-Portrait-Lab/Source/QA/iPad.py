"""Manual check of ../Client/Demo.html in one isolated Safari automation window on the only USB iPad.
Usage: iPad.py   or   iPad.py --self-check (offline stub, no device)
Touches go to the viewer's canvas inside the demo's same-origin iframe: +1 button, then the code area up and down.
Exit: 0 PASS, 1 FAIL, 2 INCONCLUSIVE (page animates by itself)."""
import asyncio,base64,inspect,io,json,re,secrets,sys,time
from pathlib import Path
from urllib.parse import quote
HERE=Path(__file__).resolve().parent
DEMO=HERE.parent/'Client'/'Demo.html'
TITLE='VPad QA blank'
BLANK='data:text/html,'+quote(f'<!doctype html><meta name="viewport" content="width=device-width,initial-scale=1"><title>{TITLE}</title><body></body>')
CSP='''<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline' 'unsafe-eval'; style-src 'unsafe-inline'; img-src data: blob:; font-src data:; media-src data: blob:; form-action 'none'">'''
NETWORK=re.compile(r'''(?:src|srcset|href|action|poster)\s*=\s*["'`]?\s*(?:https?:)?//|url\(\s*["']?(?:https?:)?//|@import|\bfetch\s*\(|XMLHttpRequest|WebSocket|EventSource|sendBeacon|\bimport\s*\(''',re.I)
# Fixed layout of the demo in portrait pixels (left, top, right, bottom). load() compares it with Demo.html.
PW,PH=1440,1976
BUTTON=(80,180,940,400)
CODE=(40,760,1400,1880)
LAYOUT=('PW=1440,PH=1976','ADD={x:80,y:180,w:860,h:220}','TOP=760,BOTTOM=1880','window.__vpadDemo={state:st')
# Touches happen in the iframe, so listeners on the top window would miss them.
LOG="""const v=window.__vpadDemo&&window.__vpadDemo.view();if(!v||!v.state().shown)throw Error('demo viewer is not shown');
  window.__vpadFrame=v.frame;window.__vpadLog=[];
  for(const type of ['touchstart','touchend','touchcancel','pointerdown','pointerup','pointercancel'])v.frame.contentWindow.addEventListener(type,e=>{
    const p=e.changedTouches?e.changedTouches[0]:e;
    window.__vpadLog.push([type,e.isTrusted&&e.target===v.canvas,Math.round(p.clientX),Math.round(p.clientY)])},{capture:true,passive:true});
  return true"""
STATE="""const d=window.__vpadDemo,v=d&&d.view();if(!v)return [false,0,0];
  return [v.frame===window.__vpadFrame&&v.state().shown,d.state.count,d.state.scroll]"""
# Offsets, then the viewer's own fit() in device pixels, then the viewport in CSS pixels.
GEOMETRY="""const v=window.__vpadDemo.view(),f=v.state().fit,z=window.visualViewport;
  return [z?z.offsetLeft:0,z?z.offsetTop:0,f.left,f.top,f.w,f.h,f.k,innerWidth,innerHeight]"""
HIT="""const v=window.__vpadDemo.view(),x=arguments[0];return [arguments[1],arguments[2]].every(y=>x>=0&&y>=0&&x<innerWidth&&y<innerHeight&&
  document.elementFromPoint(x,y)===v.frame&&v.frame.contentDocument.elementFromPoint(x,y)===v.canvas)"""

def place(geometry,u,v):
    """Portrait pixel -> CSS point in the page. The iframe covers the viewport, so its points are the same."""
    ox,oy,left,top,w,h,k=geometry[:7]
    return ox+(left+(u+.5)/PW*w)/k,oy+(top+(v+.5)/PH*h)/k

def fraction(geometry,area):
    """Portrait rectangle -> fractions of the viewport, for cropping screenshots."""
    (a,b),(c,d)=place(geometry,*area[:2]),place(geometry,*area[2:]);w,h=geometry[7:]
    return a/w,b/h,c/w,d/h

def prepare(html):
    """Refuse network references, then add a CSP that blocks any that were missed."""
    hit=NETWORK.search(html)
    if hit:raise ValueError('network reference in Demo.html: '+hit.group(0)[:60])
    at=re.search(r'<head(?:\s[^>]*)?>',html,re.I) or re.match(r'\s*<!doctype[^>]*>',html,re.I)
    at=at.end() if at else 0
    return html[:at]+CSP+html[at:]

def load():
    html=DEMO.read_text('utf-8')
    for text in LAYOUT:
        if text not in html:raise ValueError('Demo.html layout differs, update iPad.py: '+text)
    return prepare(html)

def changed(a,b,box=None):
    """Fraction of changed pixels, inside box if given; without PIL any byte difference counts as 1."""
    if a==b:return 0.0
    try:from PIL import Image,ImageChops
    except ImportError:return 1.0
    x,y=(Image.open(io.BytesIO(p)).convert('RGB') for p in (a,b))
    if x.size!=y.size:return 1.0
    if box:x,y=(i.crop([round(f*i.size[n%2]) for n,f in enumerate(box)]) for i in (x,y))
    return sum(ImageChops.difference(x,y).convert('L').histogram()[13:])/(x.size[0]*x.size[1])

async def swipe(session,x,y,end,ms):
    finger='finger'+str(time.time_ns())
    def step(y,down,t):
        state=dict(sourceId=finger,location=dict(x=x,y=y),duration=t)
        if down:state['pressedButton']='Left'
        return dict(states=[state])
    await session.perform_interaction_sequence([dict(sourceId=finger,sourceType='Touch')],
        [step(y,True,60),step(end,True,ms),step(end,True,300 if end!=y else 0),step(end,False,0)])

# pause is longer than the 2.5 s the viewer shows its own touch report, so screenshots contain only the demo.
async def probe(driver,touch,html,save,pause=3.0):
    js=driver.execute_script;token=secrets.token_hex(8);bad=[];unclear=[]
    async def guard():
        state=await js("return [window.__vpadQA||'',location.protocol,document.visibilityState]")
        if list(state or [])!=[token,'data:','visible']:raise RuntimeError('dedicated test document is not active; stopped')
    async def shot(name):
        await guard()
        png=base64.b64decode(await driver._get_screenshot_as_base64());save(name,png);return png
    async def state():
        await guard();shown,count,scroll=await js(STATE)
        if shown is not True:raise RuntimeError('demo viewer is not shown; stopped')
        return count,scroll
    await driver.get(BLANK)
    if list(await js('return [location.protocol,document.title]') or [])!=['data:',TITLE]:raise RuntimeError('blank test document did not open')
    await js('document.open();document.write(arguments[0]);document.close();window.__vpadQA=arguments[1]',html,token)
    await asyncio.sleep(pause);await guard();await js(LOG);await state()
    first=await shot('idle-a');await asyncio.sleep(pause);second=await shot('idle-b');u=PW//2
    for name,area,a,b,ms in (('tap',BUTTON,(510,290),(510,290),50),('swipe-up',CODE,(u,1660),(u,980),550),('swipe-down',CODE,(u,980),(u,1660),550)):
        await guard();geometry=await js(GEOMETRY);box=fraction(geometry,area);noise=changed(first,second,box)
        (x,y),(_,end)=([round(n) for n in place(geometry,*p)] for p in (a,b))
        if await js(HIT,x,y,end) is not True:raise RuntimeError(name+' target is covered or off screen; stopped')
        before=await shot(name+'-before');count,scroll=await state();await js('window.__vpadLog.length=0');await guard()
        await touch(x,y,end,ms);await asyncio.sleep(pause)
        after=await shot(name+'-after');events=await js('return window.__vpadLog') or [];count2,scroll2=await state()
        delta=changed(before,after,box)
        down=[e for e in events if e[0]=='touchstart'];up=[e for e in events if e[0]=='touchend']
        trusted=bool(down and up) and all(e[1] for e in events) and not any('cancel' in e[0] for e in events)
        moved=trusted and (a==b or (up[-1][3]-down[0][3])*(end-y)>0)
        # The demo scrolls 1:1 with the finger. Half the distance is enough to prove direction and rule out jitter.
        wanted=a[1]-b[1];travel=scroll2-scroll
        right=(count2,travel)==(count+1,0) if a==b else count2==count and travel*wanted>=wanted*wanted/2
        if not moved:bad.append(name+' touch')
        if not right:bad.append(name+' demo state')
        if delta<=noise*3+.0001:(unclear if noise else bad).append(name+' no visible change')
        print(name,json.dumps(dict(trusted=trusted,direction=moved,count=[count,count2],scroll=[round(scroll),round(scroll2)],
            idle=round(noise,5),change=round(delta,5),events=events)),flush=True)
    print('RESULT','FAIL' if bad else 'INCONCLUSIVE' if unclear else 'PASS',bad+unclear,flush=True)
    return 1 if bad else 2 if unclear else 0

async def verify(html):
    from pymobiledevice3.lockdown import create_using_usbmux
    from pymobiledevice3.usbmux import list_devices
    from pymobiledevice3.cli.webinspector import webinspector_service,SAFARI,WebDriver
    found=list_devices()
    if inspect.isawaitable(found):found=await found
    ipads=[]
    for serial in sorted({d.serial for d in found if str(d.connection_type).upper()=='USB'}):
        device=await create_using_usbmux(serial=serial,connection_type='USB',autopair=False)
        async with device:
            if str(device.product_type).startswith('iPad'):ipads.append(serial)
    if len(ipads)!=1:raise RuntimeError(f'need exactly 1 USB iPad, found {len(ipads)}')
    device=await create_using_usbmux(serial=ipads[0],connection_type='USB',autopair=False)
    async with device:
        if not device.paired:raise RuntimeError('Trust this Mac in Finder and on iPad first')
        folder=HERE/'run'/str(time.time_ns());folder.mkdir(parents=True)
        async with webinspector_service(device) as inspector:
            session=await inspector.automation_session(await inspector.open_app(SAFARI,10))
            try:
                driver=WebDriver(session);await driver.start_session()
                return await probe(driver,lambda *a:swipe(session,*a),html,lambda n,p:(folder/(n+'.png')).write_bytes(p))
            finally:await asyncio.wait_for(session.stop_session(),5)

class Stub:
    """Offline driver with a model of the demo. fault names one thing that goes wrong."""
    GEOMETRY=[0,0,100,50,1080,1482,2,640,800]
    def __init__(self,fault=''):self.fault=fault;self.touches=0;self.token='';self.log=[];self.count=self.scroll=0
    async def get(self,url):assert url==BLANK
    async def execute_script(self,code,*args):
        if 'document.title' in code:return ['data:',TITLE]
        if 'document.write' in code:self.token=args[1]
        elif 'visibilityState' in code:return ['' if self.fault=='lost' else self.token,'data:','visible']
        elif code==STATE:return [self.fault!='hidden',self.count,self.scroll]
        elif code==GEOMETRY:return self.GEOMETRY
        elif code==HIT:return self.fault!='covered'
        elif code=='window.__vpadLog.length=0':self.log=[]
        elif code=='return window.__vpadLog':return self.log
        else:assert code==LOG,'unknown script'
    async def _get_screenshot_as_base64(self):return base64.b64encode(b'same' if self.fault=='still' else b'%d'%self.touches)
    async def touch(self,x,y,end,ms):
        self.touches+=1;_,_,left,top,w,h,k=self.GEOMETRY[:7]
        u,v,to=(x*k-left)/w*PW,(y*k-top)/h*PH,(end*k-top)/h*PH # inverse of place()
        if self.fault!='top-level only':
            self.log=[[t,self.fault!='untrusted',x,n] for t,n in (('pointerdown',y),('touchstart',y),('pointerup',end),('touchend',end))]
        if self.fault=='cancel':self.log.append(['touchcancel',True,x,end])
        if self.fault=='stuck':return
        if y==end:self.count+=80<=u<940 and 180<=v<400
        elif 40<=u<1400 and 760<=min(v,to) and max(v,to)<1880:self.scroll=max(0,self.scroll+(to-v if self.fault=='reversed' else v-to))

async def self_check():
    global changed
    real,changed=changed,lambda a,b,box=None:float(a!=b) # stub pictures are not PNG files
    html=load();print('Demo.html layout ok, no network reference')
    async def run(fault=''):
        stub=Stub(fault);print('--',fault or 'good',flush=True)
        try:return await probe(stub,stub.touch,html,lambda *a:None,0),stub
        except RuntimeError as exc:print('stopped:',exc);return 'stopped',stub
    code,stub=await run();assert code==0 and stub.touches==3 and stub.count==1 and stub.scroll<5
    for fault in ('still','stuck','reversed','top-level only','untrusted','cancel'):
        assert (await run(fault))[0]==1,fault+' accepted'
    for fault in ('lost','hidden','covered'):
        code,stub=await run(fault);assert code=='stopped' and stub.touches==0,fault+' accepted'
    changed=real;assert changed(b'x',b'x')==0
    try:
        from PIL import Image
        def png(at):
            image=Image.new('RGB',(100,200));image.paste((255,255,255),(at,100,at+10,110));out=io.BytesIO();image.save(out,'PNG');return out.getvalue()
        a,b=png(20),png(80);assert abs(changed(a,b)-.01)<1e-9 and changed(a,b,(0,0,1,.4))==0 and abs(changed(a,b,(0,.5,.5,1))-.02)<1e-9
        print('screenshot crop ok')
    except ImportError:print('SKIP screenshot crop: no PIL, any byte difference counts as a change')
    assert prepare('<!doctype html><head></head><header>').startswith('<!doctype html><head><meta http-equiv')
    for text in ('<script src="https://a.b/c.js">','<style>@import "x"','fetch("/x")',"<img src='//a.b/c'>"):
        try:prepare(text)
        except ValueError:continue
        raise AssertionError('accepted '+text)
    prepare('<svg xmlns="http://www.w3.org/2000/svg">')
    try:
        from pymobiledevice3.lockdown import create_using_usbmux,LockdownClient
        from pymobiledevice3.usbmux import list_devices
        from pymobiledevice3.cli.webinspector import webinspector_service,SAFARI,WebDriver
        from pymobiledevice3.services.webinspector import WebinspectorService
        from pymobiledevice3.services.web_protocol.automation_session import AutomationSession
        # product_type and paired are set per instance, so only verify() can read them, from a live device.
        names=inspect.signature(create_using_usbmux).parameters
        assert {'serial','connection_type','autopair'}<=set(names),'create_using_usbmux differs'
        for owner,name,count in ((LockdownClient,'__aenter__',1),(WebinspectorService,'open_app',3),(WebinspectorService,'automation_session',2),
            (WebDriver,'__init__',2),(WebDriver,'start_session',1),(WebDriver,'get',2),(WebDriver,'execute_script',4),
            (WebDriver,'_get_screenshot_as_base64',1),(AutomationSession,'perform_interaction_sequence',3),(AutomationSession,'stop_session',1)):
            call=getattr(owner,name,None);assert call,f'{owner.__name__}.{name} missing'
            try:inspect.signature(call).bind(*[None]*count)
            except TypeError as exc:raise AssertionError(f'{owner.__name__}.{name}: {exc}')
        inspect.signature(list_devices).bind();inspect.signature(webinspector_service).bind(None)
        print('pymobiledevice3 API ok')
    except ImportError as exc:print('SKIP pymobiledevice3 API:',exc)
    print('self-check PASS');return 0

if __name__=='__main__':
    try:
        if sys.argv[1:]==['--self-check']:sys.exit(asyncio.run(self_check()))
        if sys.argv[1:]:sys.exit('usage: iPad.py [--self-check]')
        sys.exit(asyncio.run(asyncio.wait_for(verify(load()),75)))
    except Exception as exc:
        hint=' (unlock the iPad, keep its screen on, enable Safari Web Inspector and Remote Automation)' if type(exc).__name__=='LaunchingApplicationError' else ''
        sys.exit(type(exc).__name__+' '+str(exc)[:200]+hint)
