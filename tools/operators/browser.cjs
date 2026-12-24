'use strict';
const {createHash,randomBytes}=require('node:crypto');
const {chromium}=require('playwright-core');

// Each MCP session gets a fresh browser with no prior cookies or extensions.
// The host fixes every page, permitted GET and named control, including the origin.
function browser({id,title,executablePath,url,html,allow=[],controls={},identitySelector}) {
  const address=new URL(url);
  if(address.protocol!=='https:'||address.username||address.password||address.hash)throw Error('Expected HTTPS resource');
  const start=address.href, urls=new Set([start]);
  for(const path of allow){
    const target=new URL(path,start);
    if(target.origin!==address.origin||target.username||target.password||target.hash)throw Error('Cross-origin URL');
    urls.add(target.href);
  }
  const live=new Map();
  async function dispose(key){
    const state=live.get(key);
    live.delete(key);
    if(state)await state.browser.close().catch(()=>{});
  }
  async function open(session,signal){
    await dispose(session);
    if(live.size>=4)throw Error('Browser capacity');
    const env={};
    for(const key of ['SystemRoot','WINDIR','TEMP','TMP','LOCALAPPDATA','USERPROFILE','HOME','PATH','LANG'])
      if(process.env[key])env[key]=process.env[key];
    const browser=await chromium.launch({executablePath,env,headless:true,chromiumSandbox:true,timeout:8000});
    if(signal.aborted){await browser.close();signal.throwIfAborted()}
    const state={browser,blocked:false};
    live.set(session,state);
    const context=await browser.newContext({acceptDownloads:false,serviceWorkers:'block',permissions:[]});
    context.setDefaultTimeout(3200);
    await context.routeWebSocket('**/*',ws=>ws.close());
    await context.route('**/*',async route=>{
      try {
        const req=route.request();
        if(req.isNavigationRequest() && (req.method()!=='GET'||!urls.has(req.url())||req.redirectedFrom()))
          state.blocked=true;
        if(req.method()!=='GET'||!urls.has(req.url())||req.redirectedFrom())return route.abort();
        if(html!==undefined)return req.url()===start?
          route.fulfill({contentType:'text/html; charset=utf-8',body:html}):route.abort();
        // Never follow a server redirect outside the fixed list.
        const response=await route.fetch({maxRedirects:0,timeout:7000});
        if(response.status()>=300&&response.status()<400){
          if(req.isNavigationRequest())state.blocked=true;
          return route.abort();
        }
        await route.fulfill({response});
      } catch {await route.abort().catch(()=>{})}
    });
    const page=await context.newPage();
    context.on('page',other=>{if(other!==page)other.close().catch(()=>{})});
    state.page=page;
    page.on('framenavigated',frame=>{
      if(frame===page.mainFrame()){
        state.pending?.node.dispose().catch(()=>{});
        state.pending=undefined;
        if(!urls.has(frame.url()))state.blocked=true;
      }
    });
    await page.goto(start,{waitUntil:'domcontentloaded',timeout:9000});
    state.identity=await identity(page);
    return page;
  }
  async function identity(page) {
    // Compare in memory only. No cookies or account text enter the operation log.
    const cookies=(await page.context().cookies()).map(c=>[c.domain,c.path,c.name,c.value]).sort();
    const account=identitySelector?await page.locator(identitySelector).innerText():'';
    return createHash('sha256').update(JSON.stringify([cookies,account])).digest('hex');
  }
  async function verify(state) {
    if(!state || state.blocked || !urls.has(state.page.url()))throw Error('Unregistered page');
    if(await identity(state.page)!==state.identity || state.blocked)
      throw Error('Page or identity changed');
  }
  function action(key,label,field,perform) {
    return {id:key,title:label,field,run:async({session,value,signal})=>{
      const stop=()=>{void dispose(session)};
      signal.throwIfAborted();signal.addEventListener('abort',stop,{once:true});
      try {
        const page=key==='open'?await open(session,signal):live.get(session)?.page;
        const state=live.get(session);
        await verify(state);
        signal.throwIfAborted();
        const result=await perform(page,value,state,signal);
        signal.throwIfAborted();
        await verify(state);
        return result.slice(0,5000);
      } catch(e){await dispose(session);throw e}
      finally {signal.removeEventListener('abort',stop)}
    }};
  }
  const inspect=async page=>(await page.title())+'\n'+await page.locator('body').innerText();
  const actions=[action('open','打开页面','',inspect),action('inspect','读取页面','',inspect)];
  async function target(page,selector){
    const control=page.locator(selector);
    if(await control.count()!==1||!await control.isVisible()||
      await control.evaluate(el=>el.matches('input[type=password],input[type=file],input[autocomplete*=password]')))
      throw Error('Control not available');
    return control;
  }
  async function snapshot(page){
    return page.evaluate(()=>JSON.stringify([location.href,document.body.innerText,
      Array.from(document.querySelectorAll('input,select,textarea')).map(el=>[el.name,el.type,el.value,el.checked])])
    ).then(body=>createHash('sha256').update(body).digest('hex'));
  }
  let editable=false;
  for(const [alias,spec] of Object.entries(controls)){
    const {selector,mode,label}=spec;
    if(!['read','fill','click'].includes(mode)||typeof selector!=='string'||!label)throw Error('Invalid browser control');
    if(mode!=='read')editable=true;
    actions.push(action(mode+'_'+alias,mode==='read'?label:'预览 · '+label,mode==='fill'?'输入内容（限公开文本）':'',
      async(page,value,state)=>{
        const control=await target(page,selector);
        if(mode==='read')return control.innerText();
        if(mode==='fill'&&value.length>500)throw Error('Text too long');
        const code=randomBytes(4).toString('hex');
        await state.pending?.node.dispose();
        state.pending={code,mode,value,selector,node:await control.elementHandle(),digest:await snapshot(page),until:Date.now()+60000};
        return '尚未执行 · '+label+(mode==='fill'?' '+JSON.stringify(value):'')+
          '\n核对后在「确认网页操作」输入 '+code+'（60 秒内一次有效）';
      }));
  }
  if(editable)actions.push(action('confirm','确认网页操作','预览中的 8 位确认码',async(page,code,state,signal)=>{
    const p=state.pending;
    state.pending=undefined;
    if(!p||p.code!==code||Date.now()>=p.until||await snapshot(page)!==p.digest)
      throw Error('Preview expired');
    const targetNow=await target(page,p.selector);
    if(!await targetNow.evaluate((el,node)=>el===node,p.node))throw Error('Target changed');
    await verify(state);
    signal.throwIfAborted();
    if(p.mode==='fill')await p.node.fill(p.value);
    else await p.node.click();
    await p.node.dispose().catch(()=>{});
    return inspect(page);
  }));
  actions.push({id:'close',title:'关闭浏览器',run:async({session})=>{await dispose(session);return '浏览器已关闭'}});
  return {kind:'browser',id,title,actions,dispose};
}
module.exports={browser};
