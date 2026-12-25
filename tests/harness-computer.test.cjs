const {test} = require('node:test');
const assert = require('node:assert/strict');
const {load,LLM,RequestSignal} = require('./harness-runtime.cjs');

const kit = 'harness-computer';
const {ComputerSession,locateScreen,supportsComputer} = load(kit,['src/main/ets/Computer'],
  'ComputerSession,locateScreen,supportsComputer',{RequestSignal});
const img='data:image/png;base64,iVBORw0KGgo=';
const config={provider:'deepseek', model:'deepseek-flash'};
const yes=async()=>true;
const no=async()=>false;
function fixture(answer='{"id":"list"}',options={}) {
  const calls=[], sent=[];
  const client=LLM.create({...config,...options},{async send(w,receive,signal){
    sent.push(JSON.parse(w.body));
    const content=typeof answer==='function'?await answer(signal):answer;
    receive(Buffer.from('data: '+JSON.stringify({choices:[{delta:{content},finish_reason:'stop'}]})+'\n\ndata: [DONE]\n\n'));
  }});
  const frame={target:'board',revision:'v1',image:img,controls:[{id:'list',label:'列表'}]};
  const surface={observe:async()=>frame,activate(...a){calls.push(a);return true},verify:yes};
  return {client,frame,surface,sent,calls,session:new ComputerSession(client,surface)};
}

test('按设备、端点、协议和型号分开判断，宿主可以显式声明独立的图像能力',()=>{
  for(const type of ['2in1','pc'])assert.equal(supportsComputer(type),true);
  for(const type of ['phone','tablet','wearable','tv','unknown',''])assert.equal(supportsComputer(type),false);
  for(const [fields,expected] of [
    [{},true],[{baseURL:'https://api.deepseek.com/v1/'},true],
    [{model:'text-only'},false],[{baseURL:'https://api.deepseek.com.other.org'},false],
    [{protocol:'anthropic-messages'},false],[{provider:'openai'},undefined],
    [{capabilities:{toolCalling:true,imageInput:false}},false],
    [{provider:'openai',capabilities:{toolCalling:false,imageInput:true}},true]
  ])assert.equal(fixture('',fields).client.imageInput,expected);
});

test('只读定位只发送一次图文，不携带工具和历史，拒绝坐标越界、额外参数、空响应和未知模型',async()=>{
  const expected={x:250,y:800,label:'搜索'};
  const {client,sent}=fixture(JSON.stringify(expected),{capabilities:{toolCalling:false}});
  assert.deepEqual(await locateScreen(client,img,'找到搜索',new RequestSignal()),expected);
  assert.equal(sent.length,1);assert.equal(sent[0].tools,undefined);
  assert.equal(sent[0].messages.length,2);
  assert.equal(sent[0].messages[1].content[1].image_url.url,img);
  for(const text of ['{}','null','not json',...[
    {x:-1},{y:1001},{x:1.2},{x:'2'},{label:''},{label:'a\nb'},{click:true}
  ].map(x=>JSON.stringify({...expected,...x}))]){
    await assert.rejects(locateScreen(fixture(text).client,img,'定位',new RequestSignal()));
  }
  const unknown=fixture('',{provider:'openai'});
  await assert.rejects(locateScreen(unknown.client,img,'定位',new RequestSignal()),/Unverified/);
  for(const data of ['http://bad',img+'-',img+'a'.repeat(1400000)]){
    await assert.rejects(locateScreen(client,data,'定位',new RequestSignal()));
  }
  assert.equal(unknown.sent.length,0);assert.equal(sent.length,1);
});

test('单步审批绑定宿主的真实控件，调用一次，回读确认。未验证视觉能力时可以只发控件',async()=>{
  const {frame,session,sent,calls}=fixture(undefined,{model:'other'});
  delete frame.image;
  const proposal=await session.propose('打开列表',async request=>{
    assert.equal(request.endpoint,'https://api.deepseek.com');
    assert.equal(request.frame.image,undefined);
    request.frame.controls[0].id='wrong';
    return true;
  });
  assert.equal(proposal.label,'列表');
  assert.equal(sent.length,1);assert.equal(typeof sent[0].messages[1].content,'string');
  assert.deepEqual(calls,[]);
  proposal.id='modified';
  assert.equal(await session.execute(async approved=>{
    assert.equal(approved.id,'list');
    approved.id='other';
    assert.equal(await session.execute(yes),'stale');
    return true;
  }),'verified');
  assert.deepEqual(calls,[['board','v1','list']]);
  assert.equal(await session.execute(yes),'stale');
});

test('未同意、状态变化、重复控件和越权指令都无法触发操作',async()=>{
  const f=fixture();
  assert.equal(await f.session.propose('列表',no),undefined);
  await f.session.propose('列表',async()=>{f.frame.revision='v2';return true});
  assert.equal(f.sent.length,0);
  f.frame.controls.push(f.frame.controls[0]);
  await assert.rejects(f.session.propose('列表',yes),/Invalid controls/);
  for(const answer of ['{}','text','{"id":"shell"}','{"id":"list","text":"delete"}','[{"id":"list"}]']){
    const {session,calls}=fixture(answer);
    assert.equal(await session.propose('列表',yes),undefined);
    assert.equal(await session.execute(yes),'stale');assert.deepEqual(calls,[]);
  }
});

test('审批之后撤权、停止、过期、图片和绑定变化使旧授权作废',async t=>{
  const start=Date.now();let clock=start;
  t.mock.method(Date,'now',()=>clock);
  for(const invalidate of [
    f=>f.session.stop(), f=>f.frame.target='another', f=>f.frame.revision='v2',
    f=>f.frame.controls[0].label='别的操作',f=>delete f.frame.image,
    f=>f.surface.observe=async()=>undefined, f=>clock+=30000, f=>clock-=1
  ]){
    const f=fixture();
    await f.session.propose('打开列表',yes);
    assert.equal(await f.session.execute(async()=>{invalidate(f);return true}),'stale');
    assert.deepEqual(f.calls,[]);
  }
});

test('用户拒绝不派发，回读失败不重放，中途接管取消模型请求',async()=>{
  for(const result of ['denied','uncertain']){
    const f=fixture();
    f.surface.verify=async()=>{throw Error('offline')};
    await f.session.propose('打开列表',yes);
    assert.equal(await f.session.execute(result==='denied'?no:yes),result);
    assert.equal(await f.session.execute(yes),'stale');
    assert.equal(f.calls.length,result==='denied'?0:1);
  }
  const f=fixture(async signal=>{
    f.session.stop();
    assert.ok(signal.isCancelled());
    return '{"id":"list"}';
  });
  const pending=f.session.propose('打开列表',yes);
  await assert.rejects(f.session.propose('打开列表',yes),/unavailable/);
  await assert.rejects(pending,/Cancelled|Stopped/);
  await assert.rejects(f.session.propose('打开列表',yes),/unavailable/);
  assert.deepEqual(f.calls,[]);
});

test('局部截图裁剪越界和压缩出错都会释放原生资源，禁止回退整帧',async()=>{
  const log=[];
  const map={getImageInfo:async()=>({size:{width:320,height:180}}),
    crop:async r=>log.push(r),release:async()=>log.push('map')};
  const packer={packToData:async()=>{throw Error('encode')},release:async()=>log.push('packer')};
  const {captureComponent}=load(kit,['src/main/ets/Capture'],'captureComponent',
    {image:{createImagePacker:()=>packer}});
  const ctx={getComponentSnapshot:()=>({get:async()=>map})};
  await assert.rejects(captureComponent(ctx,'test',{x:300,y:0,width:30,height:40}),/region/);
  await assert.rejects(captureComponent(ctx,'test',{x:20,y:5,width:90,height:40}),/encode/);
  assert.deepEqual(log,['map',{x:20,y:5,size:{width:90,height:40}},'packer','map']);
});

test('宿主显式验证的第二种协议可单独图文定位，不启用工具',async()=>{
  const point={x:0,y:1000,label:'末行'};
  const client=LLM.create({provider:'anthropic',model:'fixture',
    capabilities:{toolCalling:false,imageInput:true}},{async send(wire,receive){
    const body=JSON.parse(wire.body);
    assert.equal(body.tools,undefined);
    assert.equal(body.messages.length,1);
    assert.equal(body.messages[0].content.find(c=>c.type==='image').source.data,img.split(',')[1]);
    const events=[
      {type:'content_block_start',index:0,content_block:{type:'text',text:''}},
      {type:'content_block_delta',index:0,delta:{type:'text_delta',text:JSON.stringify(point)}},
      {type:'content_block_stop',index:0},
      {type:'message_delta',delta:{stop_reason:'end_turn'}},{type:'message_stop'}
    ];
    receive(Buffer.from(events.map(e=>'data: '+JSON.stringify(e)+'\n\n').join('')));
  }});
  assert.deepEqual(await locateScreen(client,img,'最后一行',new RequestSignal()),point);
});

test('预览从像素重新编码。尺寸超限时不解码，不返回原始数据',async()=>{
  const calls=[];
  let width=8192;
  const image={createImageSource:()=>({
    getImageInfo:async()=>({size:{width,height:2000}}),
    createPixelMap:async()=>{calls.push('decode');return {
      getImageInfo:async()=>({size:{width,height:2000}}),release:async()=>calls.push('map')
    }},
    release:async()=>calls.push('source')
  }),createImagePacker:()=>({packToData:async()=>Uint8Array.of(255,216,255).buffer,release:async()=>calls.push('packer')})};
  const util={Base64Helper:class{encodeToStringSync(a){return Buffer.from(a).toString('base64')}}};
  const {prepareScreenshot}=load(kit,['src/main/ets/Capture'],'prepareScreenshot',{image,util});
  await assert.rejects(prepareScreenshot(new ArrayBuffer(32)),/dimensions/);
  width=1000;
  const frame=await prepareScreenshot(new ArrayBuffer(32));
  assert.equal(frame.data,'data:image/jpeg;base64,/9j/');
  assert.deepEqual(calls,['source','decode','packer','map','source']);
});

test('非 PC 或缺少系统能力时不启动原生捕获，显式主屏与默认选窗互不回退',async()=>{
  const calls=[];
  const deviceInfo={deviceType:'phone',sdkApiVersion:24};
  let capable=true;
  const nativeWindow={start(display){calls.push(display);return -3}};
  const {captureWindow,computerAvailable}=load(kit,['src/main/ets/Window'],'captureWindow,computerAvailable',
    {deviceInfo,canIUse:()=>capable,supportsComputer,nativeWindow});
  for(const type of ['phone','tablet','tv']){
    deviceInfo.deviceType=type;
    assert.equal(computerAvailable(),false);
    await assert.rejects(captureWindow(new RequestSignal(),'display'),/Unavailable/);
  }
  deviceInfo.deviceType='2in1';
  capable=false;
  await assert.rejects(captureWindow(new RequestSignal()),/Unavailable/);
  assert.deepEqual(calls,[]);
  capable=true;
  await assert.rejects(captureWindow(new RequestSignal()),/Picker unavailable/);
  assert.deepEqual(calls,[false]);
  await assert.rejects(captureWindow(new RequestSignal(),'display'),/Window start/);
  assert.deepEqual(calls,[false,true]);
});

test('取屏过程中拒绝、撤权、切源和用户停止均关闭一次，先释放系统捕获再编码预览',async()=>{
  for(const mode of ['denied','cancel','revoked','switch','ok']){
    const calls=[],signal=new RequestSignal();
    const nativeWindow={start(full){assert.equal(full,true);return 7},read(id){
      assert.equal(id,7);
      if(mode==='denied'||(mode==='revoked'&&calls.includes('map')))return {code:101};
      return {code:0,surface:mode==='switch'&&calls.includes('map')?'changed':'selected'};
    },stop(id){assert.equal(id,7);calls.push('stop')}};
    const image={async createPixelMapFromSurface(id){
      assert.equal(id,'selected');
      calls.push('map');if(mode==='cancel')signal.cancel();
      return {release:async()=>calls.push('release')};
    }};
    const {captureWindow}=load(kit,['src/main/ets/Window'],'captureWindow',{
      deviceInfo:{deviceType:'2in1',sdkApiVersion:24},canIUse:()=>true,supportsComputer,nativeWindow,image,
      setTimeout:fn=>fn(),encodeFrame:async map=>{calls.push('encode');await map.release();return {data:'ok'}}
    });
    const result=captureWindow(signal,'display');
    if(mode==='ok'){
      assert.deepEqual(await result,{data:'ok'});
      assert.deepEqual(calls,['map','stop','encode','release']);
    }else{
      await assert.rejects(result);
      assert.equal(calls.includes('encode'),false);
      assert.equal(calls.includes('release'),mode!=='denied');
    }
    assert.equal(calls.filter(s=>s==='stop').length,1);
  }
});

function pcFixture(options={}) {
  const {client,sent}=fixture();
  const calls=[], listeners=new Map();
  const rect={left:40,top:60,width:800,height:600};
  const properties={id:345,displayId:0,windowRect:rect,drawableRect:rect,focusable:true,touchable:true,isPrivacyMode:false};
  const d={densityPixels:2,rotation:0,width:1200,height:900};
  const state={version:1,focus:true,available:true,attached:true,visible:true,uid:13,approved:2,result:0,ready:true,verify:true,token:90};
  const info={screenOffset:{x:200,y:140},windowOffset:{x:160,y:80},scale:{x:1,y:1},rotate:{angle:0},size:{width:86,height:60}};
  const node={isAttached:()=>state.attached,isVisible:()=>state.visible,getUniqueId:()=>state.uid,
    getPositionToScreenWithTransform:()=>({x:100,y:70})};
  const context={getWindowName:()=>'board',getComponentUtils:()=>({getRectangleById:()=>info}),
    getFrameNodeById:id=>id==='control'?node:null,vp2px:x=>x*2};
  const w={getWindowProperties:()=>properties,isFocused:()=>state.focus,isWindowShowing:()=>state.visible,
    getUIContext:()=>context,on:(type,cb)=>listeners.set(type,cb),off:(type,cb)=>{if(listeners.get(type)===cb)listeners.delete(type)},
    snapshot:async()=>{calls.push('snapshot');return {release:async()=>calls.push('free')}}};
  const nativeInput={request(id){calls.push(['request',id]);return state.token},
    revoke(token){calls.push(['revoke',token]);return 0},status:()=>state.approved,
    dispatch(...args){calls.push(['dispatch',...args]);return state.result}};
  const environment={window:{findWindow:()=>w,WindowEventType:{WINDOW_ACTIVE:2,WINDOW_SHOWN:1,WINDOW_INACTIVE:3}},
    display:{getDisplayByIdSync:()=>d},computerAvailable:()=>state.available,canIUse:()=>true,
    encodeFrame:async map=>{calls.push('encode');await map.release();return {data:'frame'}},
    nativeInput,ComputerSession,setTimeout:(cb,ms)=>{
      if(ms===180000&&options.watch)options.watch(cb);
      return setTimeout(cb,ms===100?0:ms);
    }};
  const {PcInputSession,captureOwnedWindow,PcTask}=load(kit,['src/main/ets/OwnedWindow','src/main/ets/PcInput','src/main/ets/PcTask'],
    'PcInputSession,captureOwnedWindow,PcTask',environment);
  const control={id:'list',nodeId:'control',label:'列表',action:options.action||'click',ready:()=>state.ready,
    verify:async()=>{calls.push('verify');return state.verify}};
  const session=new PcInputSession(client,{name:'看板',context,controls:[control],revision:()=>state.version});
  return {state,calls,listeners,w,control,session,properties,info,d,node,sent,context,client,PcTask,
    shot:signal=>captureOwnedWindow(context,signal||new RequestSignal())};
}

test('自有窗口快照只使用当前窗口，失焦、截屏中止、隐私模式与手机均不输出图片',async()=>{
  const f=pcFixture();
  assert.equal((await f.shot()).data,'frame');
  assert.equal(f.listeners.size,0);
  assert.deepEqual(f.calls,['snapshot','encode','free']);
  f.properties.isPrivacyMode=true;
  await assert.rejects(f.shot());
  f.properties.isPrivacyMode=false;
  f.state.available=false;
  await assert.rejects(f.shot());
  f.state.available=true;
  for(const stop of [signal=>signal.cancel(),()=>f.listeners.get('windowEvent')(3),()=>f.properties.id++]){
    const signal=new RequestSignal();
    const shot=f.shot(signal);
    stop(signal);
    await assert.rejects(shot);
    assert.equal(f.listeners.size,0);
  }
  assert.equal(f.calls.filter(x=>x==='free').length,4);
  assert.equal(f.calls.filter(x=>x==='encode').length,1);
});

test('PC 单步只派发登记的点击或方向键，先撤权后回读，控件物理坐标与 vp 对齐',async()=>{
  for (const [action,kind] of [['click',0],['left',1],['right',2]]) {
    const f=pcFixture({action});
    const p=await f.session.propose('打开列表',yes);
    assert.equal(p.id,'list');
    assert.equal(f.sent.length,1);
    assert.doesNotMatch(JSON.stringify(f.sent[0]),/screenOffset|nodeId|windowId|base64/);
    f.control.action='text';
    assert.equal(await f.session.execute(yes),'stale');
    assert.deepEqual(f.calls,[]);
    assert.equal(await f.session.authorize(),'ready');
    assert.equal(await f.session.authorize(),'stale');
    assert.deepEqual(await Promise.all([f.session.execute(yes),f.session.execute(yes)]),['verified','stale']);
    assert.deepEqual(f.calls,[['request',345],['dispatch',90,345,kind,243,170],['revoke',90],'verify']);
    assert.equal(f.listeners.size,0);
    f.session.stop();
    assert.equal(f.calls.length,4);
  }
  assert.throws(()=>pcFixture({action:'text'}),/Invalid action/);
});

test('输入申请被拒绝、占用、关闭或绑定改变都不继承授权，弹窗返回后必须重新确认',async()=>{
  for(const reason of ['denied','busy','stop','revision','switch','scaling']){
    const f=pcFixture();
    await f.session.propose('列表',yes);
    if(reason==='denied')f.state.approved=0;
    if(reason==='busy')f.state.token=-2;
    const pending=f.session.authorize();
    if(reason==='stop')f.session.stop();
    if(reason==='revision')f.state.version++;
    if(reason==='switch')f.properties.id++;
    if(reason==='scaling')f.d.densityPixels=1;
    assert.equal(await pending,reason==='denied'?'denied':reason==='busy'?'unavailable':'stale');
    assert.equal(await f.session.execute(yes),'stale');
    assert.equal(f.calls.filter(v=>v[0]==='revoke').length,reason==='busy'?0:1);
    assert.equal(f.listeners.size,0);
  }
});

test('获准后失焦再回来、移窗、遮挡、撤权、目标换绑、数据变化或放弃均不派发',async()=>{
  for(const invalidate of [
    f=>f.listeners.get('windowEvent')(3), f=>f.listeners.get('windowRectChange')(),
    f=>f.listeners.get('displayIdChange')(), f=>f.state.uid++, f=>f.state.attached=false,
    f=>f.state.visible=false, f=>f.state.ready=false, f=>f.state.version++, f=>f.properties.isPrivacyMode=true,
    f=>f.state.approved=0, f=>f.info.size.width+=2, f=>f.info.scale.x=0.5, f=>f.info.windowOffset.x=-4,
    f=>f.info.rotate.angle=90, f=>f.node.getPositionToScreenWithTransform=()=>({x:101,y:70}),
    f=>f.session.stop(), f=>f.session.expires=Date.now()-1, f=>f.state.focus=false
  ]){
    const f=pcFixture();
    await f.session.propose('列表',yes);
    assert.equal(await f.session.authorize(),'ready');
    assert.equal(await f.session.execute(async()=>{invalidate(f);return true}),'stale');
    assert.deepEqual(f.calls,[['request',345],['revoke',90]]);
    assert.equal(f.listeners.size,0);
  }
});

test('拒绝、系统拦截、下发不确定和业务回读失败不重放，关闭时不泄漏监听',async()=>{
  for(const [result,verify,answer,expected] of [[0,true,no,'denied'],[-4,true,yes,'stale'],[1,true,yes,'uncertain'],[0,false,yes,'uncertain']]){
    const f=pcFixture();
    f.state.result=result;f.state.verify=verify;
    await f.session.propose('列表',yes);
    assert.equal(await f.session.authorize(),'ready');
    assert.equal(await f.session.execute(answer),expected);
    assert.equal(await f.session.execute(yes),'stale');
    assert.equal(f.calls.filter(x=>x[0]==='dispatch').length,answer===yes?1:0);
    assert.equal(f.calls.filter(x=>x[0]==='revoke').length,1);
    assert.equal(f.listeners.size,0);
  }
});

test('仅容许系统授权弹框的一次焦点让渡，窗口移动和第二次失焦立即放弃',async()=>{
  for (const reason of ['dialog','moved','again']) {
    const f=pcFixture();
    await f.session.propose('列表',yes);
    const pending=f.session.authorize();
    f.listeners.get('windowEvent')(3);
    f.listeners.get('windowEvent')(2);
    if(reason==='moved')f.listeners.get('windowRectChange')();
    if(reason==='again')f.listeners.get('windowEvent')(3);
    assert.equal(await pending,reason==='dialog'?'ready':'stale');
    assert.equal(f.calls.some(v=>v[0]==='dispatch'),false);
    f.session.stop();
    assert.deepEqual(f.calls,[['request',345],['revoke',90]]);
  }
});

function flow(options={}) {
  const f=pcFixture(options);
  const observed=[],approvals=[];
  const observation=async goal=>{
    const n=f.state.version;
    observed.push([goal,n]);
    return {key:'state-'+n,summary:'阶段 '+n,complete:n>=3,controls:[f.control]};
  };
  f.control.verify=async()=>{f.calls.push('verify');f.state.version++;return f.state.verify};
  const target={context:f.context,revision:()=>f.state.version,name:'本地窗口',observe:options.read||observation};
  const task=new f.PcTask(f.client,target,options.limit);
  const review={
    preview:async(n,d)=>{approvals.push(['preview',n,d.frame.state]);return true},
    requestInput:async(n,p)=>{approvals.push(['request',n,p.id]);return true},
    confirm:async(n,p)=>{approvals.push(['confirm',n,p.id]);return true}
  };
  return {...f,task,review,observed,approvals};
}

test('多步任务逐次观察和审批，每步只发送当下状态，撤权并验证后才会继续',async()=>{
  const f=flow();
  assert.deepEqual(await f.task.run('完成两步',f.review),{status:'completed',verified:2});
  assert.deepEqual(f.observed.map(x=>x[1]),[1,2,3]);
  assert.deepEqual(f.calls.map(v=>Array.isArray(v)?v[0]:v),['request','dispatch','revoke','verify','request','dispatch','revoke','verify']);
  assert.deepEqual(f.approvals.map(v=>v.slice(0,2)),[['preview',1],['request',1],['confirm',1],['preview',2],['request',2],['confirm',2]]);
  assert.equal(f.sent.length,2);
  for(let i=0;i<2;i++){
    assert.equal(f.sent[i].tools,undefined);
    assert.equal(f.sent[i].messages.length,2);
    const body=JSON.parse(f.sent[i].messages[1].content);
    assert.equal(body.goal,'完成两步');assert.equal(body.state,'阶段 '+(i+1));
    assert.doesNotMatch(JSON.stringify(body),/state-|nodeId|screenOffset/);
  }
  assert.equal(f.listeners.size,0);
  await assert.rejects(f.task.run('重复',f.review),/consumed/);
});

test('无进展、步数用尽、缺少安全动作或回读失败时结束，不假装完成',async()=>{
  assert.throws(()=>flow({limit:11}),/limit/);
  for(const status of ['stalled','limit','handoff','uncertain','completed']){
    const f=flow({limit:1,read:status==='completed'||status==='handoff'?
      async()=>({key:'done',summary:'状态',complete:status==='completed',controls:[]}):undefined});
    if(status==='stalled')f.control.verify=async()=>true;
    if(status==='uncertain')f.state.verify=false;
    const result=await f.task.run('任务',f.review);
    assert.equal(result.status,status);
    assert.equal(f.sent.length,['completed','handoff'].includes(status)?0:1);
    assert.equal(f.listeners.size,0);
  }
});

test('第二步任一审批被拒绝都停止，状态循环不能反复执行',async()=>{
  for(const phase of ['preview','requestInput','confirm']){
    const f=flow();
    f.review[phase]=async n=>n!==2;
    assert.deepEqual(await f.task.run('任务',f.review),{status:'denied',verified:1});
    assert.equal(f.calls.filter(x=>x[0]==='dispatch').length,1);
    assert.equal(f.listeners.size,0);
  }
  let i=0;
  const f=flow({read:async()=>({key:['A','B','A'][i++],summary:'状态',complete:false,controls:[f.control]})});
  assert.deepEqual(await f.task.run('任务',f.review),{status:'stalled',verified:2});
});

test('观察或审批挂起时可立即接管，迟到的同意或模型回包均失效',async()=>{
  for (const phase of ['observe','preview','requestInput','confirm','verify']){
    let arrive,reply;
    const arrived=new Promise(r=>arrive=r);
    const block=()=>new Promise(r=>{reply=r;arrive()});
    const f=flow({read:phase==='observe'?block:undefined});
    if(phase==='verify')f.control.verify=block;else f.review[phase]=block;
    const running=f.task.run('任务',f.review);
    await arrived;
    f.task.stop();
    const result=await running;
    assert.equal(result.status,phase==='verify'?'uncertain':'stopped');
    assert.equal(f.listeners.size,0);
    reply(true);
    await new Promise(r=>setTimeout(r,2));
    assert.equal(f.calls.filter(x=>x[0]==='dispatch').length,phase==='verify'?1:0);
    assert.equal(f.calls.filter(x=>x[0]==='request').length,f.calls.filter(x=>x[0]==='revoke').length);
    assert.equal(f.listeners.size,0);
  }
});

test('三分钟总时限可中止挂起观察，回调迟到也不会外发',async()=>{
  let expire,deliver;
  const f=flow({watch:cb=>{expire=cb},read:()=>new Promise(resolve=>{deliver=resolve})});
  const result=f.task.run('任务',f.review);
  expire();
  assert.deepEqual(await result,{status:'expired',verified:0});
  assert.equal(f.listeners.size,0);
  deliver({key:'valid',summary:'列表',complete:false,controls:[f.control]});
  await new Promise(r=>setImmediate(r));
  assert.deepEqual(f.calls,[]);assert.deepEqual(f.sent,[]);
});

test('观察期间窗口或版本发生改变、摘要含控制字符或超长时不进入发送审批',async()=>{
  for(const reason of ['revision','window','long','bidi']){
    const f=flow({read:async()=>{
      if(reason==='revision')f.state.version++;
      if(reason==='window')f.listeners.get('windowEvent')(3);
      return {key:'list',summary:reason==='long'?'字'.repeat(321):reason==='bidi'?'示例\u202e文本':'列表',
        complete:false,controls:[f.control]};
    }});
    const result=await f.task.run('查看',f.review);
    assert.equal(result.status,['revision','window'].includes(reason)?'stale':'handoff');
    assert.equal(f.listeners.size,0);assert.equal(f.sent.length,0);
    assert.deepEqual(f.approvals,[]);assert.deepEqual(f.calls,[]);
  }
});

function visualFixture() {
  const display={getDefaultDisplaySync:()=>({id:0,width:3120,height:2080,rotation:0,densityPixels:1.9})};
  const window={getAllWindowLayoutInfo:async()=>[{windowRect:{left:5,top:10,width:500,height:400}}]};
  const region={x:0,y:0,width:1560,height:1040};
  const screen={data:'data:image/jpeg;base64,/9j/AAAA',region,layout:'view'};
  const state={pixels:0,maps:0,sources:0,captures:0,pc:true,regions:[]};
  const util={Base64Helper:class{decodeSync(s){return new Uint8Array(Buffer.from(s,'base64'))}}};
  const image={PixelMapFormat:{RGBA_8888:3},createImageSource(){return {
    getImageInfo:async()=>({size:region}),release:async()=>state.sources++,
    async createPixelMap({desiredPixelFormat,desiredRegion}){
      assert.equal(desiredPixelFormat,3);state.regions.push(desiredRegion);
      return {getImageInfo:async()=>({size:desiredRegion.size}),release:async()=>state.maps++,
        async readPixelsToBuffer(dst){
          const pixels=new Uint8Array(dst);
          for(let i=0;i<pixels.length;i+=4)pixels[i]=pixels[i+1]=pixels[i+2]=i%8?246:24;
          state.pixels++;
        }};
    }
  }}};
  const api=load(kit,['src/main/ets/DesktopGuide'],'DesktopGuide,captureDesktop,samePatch,patchBounds',{
    display,window,util,image,locateScreen,computerAvailable:()=>state.pc,
    captureWindow:async(signal,scope)=>{assert.equal(scope,'display');state.captures++;return screen}
  });
  const signal=new RequestSignal(),point={x:500,y:250,label:'新标签页'};
  const {client,sent}=fixture(JSON.stringify(point));
  return {...api,point,screen,state,signal,client,sent,window,display,guide:new api.DesktopGuide(screen,signal)};
}

test('主屏指引只外发一次，第二次取屏仅在本机核对，销毁解码资源并消费建议',async()=>{
  const f=visualFixture();
  assert.equal(await f.guide.check(async()=>assert.fail()),undefined);
  assert.equal(await f.guide.suggest(f.client,'打开空白页'),f.point.label);
  await assert.rejects(f.guide.suggest(f.client,'重复'));
  let reads=0;
  const read=async signal=>{assert.equal(signal,f.signal);reads++;return {...f.screen,data:'data:image/jpeg;base64,/9j/AABB'}};
  assert.deepEqual(await Promise.all([f.guide.check(read),f.guide.check(read)]),[f.point,undefined]);
  assert.equal(reads,1);assert.equal(f.sent.length,1);
  assert.equal(f.sent[0].messages[1].content[1].image_url.url,f.screen.data);
  assert.doesNotMatch(JSON.stringify(f.sent),/AABB|view/);
  assert.equal(f.state.maps,2);assert.equal(f.state.sources,2);
  assert.deepEqual(f.state.regions[0],{x:732,y:228,size:{width:96,height:64}});
});

test('屏幕缩放、重叠次序、画面尺寸、过期和中途取消使标记失效',async()=>{
  for(const mode of ['scale','order','size','expired','cancel']){
    const f=visualFixture();
    await f.guide.suggest(f.client,'目标');
    if(mode==='expired')f.guide.deadline=Date.now()-1;
    const point=await f.guide.check(async()=>{
      assert.notEqual(mode,'expired');
      if(mode==='cancel')f.signal.cancel();
      return {...f.screen,layout:mode==='scale'?'scaled':mode==='order'?'moved':f.screen.layout,
        region:{...f.screen.region,width:mode==='size'?1200:1560}};
    });
    assert.equal(point,undefined);
    assert.equal(f.state.maps,0);
    assert.equal(f.sent.length,1);
  }
});

test('局部比较拒绝纯色、目标图标变动与异常坐标，容忍少量编码噪声',()=>{
  const f=visualFixture(),patch=new Uint8Array(96*64*4).fill(230);
  assert.equal(f.samePatch(patch,patch),false);
  for(let y=20;y<45;y++)patch[(96*y+48)*4]=0;
  const other=patch.slice();other[40]=215;
  assert.equal(f.samePatch(patch,other),true);
  other[(96*32+48)*4]=80;
  assert.equal(f.samePatch(patch,other),false);
  assert.deepEqual(f.patchBounds(f.screen,{x:1000,y:1000}),{x:1464,y:976,width:96,height:64});
  assert.deepEqual(f.patchBounds(f.screen,{x:0,y:0}),{x:0,y:0,width:96,height:64});
  assert.throws(()=>f.patchBounds(f.screen,{x:-1,y:0}));
});

test('无稳定布局时仅预览，不扩大权限，非电脑不触发取屏',async()=>{
  const f=visualFixture();
  assert.ok((await f.captureDesktop(f.signal)).layout);
  f.window.getAllWindowLayoutInfo=async()=>{throw Error('201')};
  const plain=await f.captureDesktop(f.signal);
  assert.equal(plain.layout,'');assert.equal(plain.data,f.screen.data);
  assert.throws(()=>new f.DesktopGuide(plain,f.signal));
  let x=12;
  f.window.getAllWindowLayoutInfo=async()=>[{windowRect:{left:x++,top:10,width:500,height:400}}];
  assert.equal((await f.captureDesktop(f.signal)).layout,'');
  f.state.pc=false;
  await assert.rejects(f.captureDesktop(f.signal));
  assert.equal(f.state.captures,3);
});

test('输入区退场期间取消指引不再发起主屏授权',async()=>{
  const f=visualFixture();
  const taking=f.captureDesktop(f.signal);
  f.signal.cancel();
  await assert.rejects(taking,/Cancelled/);
  assert.equal(f.state.captures,0);
});

function displayFixture(){
  const signal=new RequestSignal(),calls=[];
  let sample={code:0,surface:'12'},tick,frames=0;
  const {DisplaySession}=load(kit,['src/main/ets/DisplaySession'],'DisplaySession',{
    computerAvailable:()=>true,
    nativeWindow:{
      start(full){calls.push(['start',full]);return 7},
      read(id){assert.equal(id,7);return sample},
      stop(id){calls.push(['stop',id])}
    },
    image:{async createPixelMapFromSurface(id){calls.push(['read',id]);return ++frames}},
    encodeFrame:async n=>({data:'frame'+n}),
    setTimeout:fn=>setTimeout(fn,0),setInterval:fn=>{tick=fn;return 42},
    clearInterval:id=>{assert.equal(id,42);tick=undefined}
  });
  return {signal,calls,DisplaySession,session:new DisplaySession(signal),change:value=>{sample=value},tick:()=>tick?.()};
}
test('两帧复用同一个系统主屏授权，拒绝并发取帧，关闭后不能重启',async()=>{
  const f=displayFixture();
  const pending=f.session.next();
  await assert.rejects(f.session.next(),/busy/);
  assert.equal(await pending,'frame1');
  assert.equal(await f.session.next(),'frame2');
  f.session.close();f.session.close();
  await assert.rejects(f.session.next());
  assert.deepEqual(f.calls,[['start',true],['read','12'],['read','12'],['stop',7]]);
});
test('系统收回共享、替换显示源或用户停止时立即放弃本次采集',async()=>{
  for(const reason of ['revoked','surface','stop']){
    const f=displayFixture();
    await f.session.next();
    if(reason==='revoked'){f.change({code:1,surface:''});f.tick()}
    if(reason==='surface')f.change({code:0,surface:'13'});
    if(reason==='stop')f.signal.cancel();
    await assert.rejects(f.session.next());
    assert.ok(f.signal.isCancelled());
    assert.deepEqual(f.calls,[['start',true],['read','12'],['stop',7]]);
  }
});

const visual=load(kit,['src/main/ets/VisualClick'],'readAnswer,project,uniqueRect,matchesPixels,samePixels');
test('可见工具栏点击只响应明确的一项操作，模型和网页都不能增加动作',async()=>{
  for(const [goal,action] of [['在浏览器里新建一个空白标签页','新建空白标签页'],['把日历切换到周视图','周视图'],
    ['请将日历切换为月视图。','月视图'],['日历切到周视图','周视图']]){
    const f=screenFixture([],goal);assert.equal(f.task.action,action);assert.equal(f.task.target,'');
    await assert.rejects(f.run());assert.deepEqual(f.calls,['close']);assert.equal(f.sent.length,0);
  }
  for(const goal of ['不要新建标签页','在浏览器里新建一个空白标签页并付款','用日历看看周五是几号',
    '把日历切换到周视图并添加日程','切换到日视图','浏览器关闭标签页']){
    assert.equal(screenFixture([],goal).task.action,'');
  }
});
test('工具栏仅接受严格的读数、整数坐标或其十进制文本',()=>{
  const read=(v,first=true)=>visual.readAnswer(JSON.stringify(v),true,first);
  assert.equal(read({x:'450',y:500,state:'1'}).x,450);
  assert.equal(read({state:'2'},false).state,'2');
  for(const x of ['1.0','-0','01',' 0','1e3','1001',null,false,{},0.9,-1,1001])assert.throws(()=>read({x,y:500,state:'1'}));
  for(const v of [{x:1,y:2,state:'周'},{x:1,y:2,state:'1',url:'https://example.org/'},{x:1,y:2,state:'1',click:1}])
    assert.throws(()=>read(v));
  assert.throws(()=>read({state:'2',x:1},false));
});
test('主窗口匹配拒绝同尺寸、越界和前景遮挡，后方窗口不影响判定',()=>{
  const item=(left,top,width,height)=>({windowRect:{left,top,width,height}});
  const target=item(70,300,1580,1394),cover=item(1550,305,600,800);
  const pick=items=>visual.uniqueRect(items,1580,1394,3120,2080,76);
  assert.equal(pick([target,cover]),target.windowRect);
  assert.equal(pick([item(200,400,1400,1120),target]),target.windowRect);
  for(const items of [[cover,target],[target,item(60,90,1580,1394)],[item(1580,200,1580,1394)],[]]){
    assert.throws(()=>pick(items));
  }
});
test('应用名称不是窗口身份，同尺寸近似页面需要更多独立边缘证据',()=>{
  const width=200,height=120;
  const screen=new Uint8Array(width*height*4);
  for(let y=10;y<110;y++)for(let x=66;x<76;x++)screen.fill(170,4*(y*width+x),4*(y*width+x+1));
  const other=screen.slice();other.fill(0,4*width*90,4*width*110);
  const matches=(other,twins)=>visual.matchesPixels(screen,other,width,height,1,0,0,width,twins);
  assert.ok(matches(screen,true));assert.ok(matches(other,false));assert.equal(matches(other,true),false);
});

test('自动选窗直接从同一帧匹配两个无标题窗口，过滤工作台、隐藏窗口和副屏，不外发系统快照',async()=>{
  const width=480,height=400,area={width,height},displaySize={width:1600,height:1000};
  const rect=x=>({windowRect:{left:x,top:50,width,height}});
  const make=x=>{const p=new Uint8Array(width*height*4);for(let y=20;y<130;y++)for(let i=x;i<x+6;i++)
    p.fill(170,(y*width+i)*4,(y*width+i+1)*4);return p};
  const first=make(40),second=make(380);
  for(const ambiguous of [false,true]){
    let count=0;const captured=[],released=[];
    const info=id=>({showing:id!==9,label:'',windowId:id,displayId:id===10?6:1});
    const {discoverWindows}=load(kit,['src/main/ets/VisualClick'],'discoverWindows',{
      display:{getDefaultDisplaySync:()=>({id:1,...displaySize,rotation:0,densityPixels:1})},
      window:{getAllWindowLayoutInfo:async()=>[rect(30),rect(650)],
        getAllMainWindowInfo:async()=>[8,9,10,22,21].map(info),
        getMainWindowSnapshot:async ([id])=>{captured.push(id);return [{getImageInfoSync:()=>({size:area,pixelFormat:3}),
          readPixels:async r=>new Uint8Array(r.pixels).set(id===21||ambiguous?first:second),
          release:async()=>released.push(id)}]}},
      image:{PixelMapFormat:{RGBA_8888:3},createImageSource:()=>({getImageInfo:async()=>({size:displaySize}),
        createPixelMap:async({desiredRegion:r})=>({getImageInfoSync:()=>({size:area}),release:async()=>{},
          readPixelsToBuffer:async dest=>new Uint8Array(dest).set(r.x===30||ambiguous?first:second)}),release:async()=>{}})},
      util:{Base64Helper:class{decodeSync(){return new Uint8Array(8)}}},encodeFrame:async()=>({data:'visible crop'})
    });
    const result=await discoverWindows({next:async()=>{count++;return page}},8,()=>{});
    assert.equal(count,1);assert.equal(result.data,page);assert.deepEqual(captured,[22,21]);assert.deepEqual(released,[22,21]);
    assert.deepEqual(result.windows.map(w=>w.location.id),ambiguous?[]:[21,22]);
    assert.doesNotMatch(JSON.stringify(result.windows),/visible crop|pixels/);
  }
});
test('结果按原文分隔字段名，无法证明前缀是字段名时保留整段',()=>{
  const {readingValue}=load(kit,['src/main/ets/WindowFlow'],'readingValue');
  assert.equal(readingValue('集合地点','集合地点  河畔书屋'),'河畔书屋');
  assert.equal(readingValue('集合地点','集合地点：河畔书屋'),'河畔书屋');
  assert.equal(readingValue('活动','活动时间为下午三点半'),'活动时间为下午三点半');
});

test('目标快照和主屏必须有匹配的边缘，拒绝空白页或局部变化',()=>{
  const pixels=new Uint8Array(128*64*4),flat=pixels.slice();
  for(let y=10;y<38;y++)for(let x=22;x<30;x++)pixels.fill(150,(y*128+x)*4,(y*128+x)*4+4);
  const matches=(a,b)=>visual.matchesPixels(a,b,128,64,1,0,0,128);
  assert.equal(matches(pixels,pixels),true);assert.equal(matches(flat,flat),false);
  assert.equal(matches(pixels,flat),false);assert.equal(matches(pixels,pixels.slice(0,99)),false);
  const base={width:128,height:64,pixels},next={...base,pixels:pixels.slice()};
  assert.ok(visual.samePixels(base,next));next.pixels[461]=80;assert.ok(!visual.samePixels(base,next));
});
test('浏览器加号必须在模型点附近，关闭叉号或空白不进入输入审批',()=>{
  const pixels=new Uint8Array(790*38*4);
  const band={width:790,height:38,pixels,location:{rect:{left:71,top:303,width:1580,height:1394}}};
  const mark=(x,y)=>pixels.fill(64,4*(y*790+x),4*(y*790+x)+4);
  const locate=(x=447)=>visual.project(band,{x,y:480},true);
  pixels.fill(240);assert.throws(()=>locate());
  for(let n=-6;n<=6;n++){mark(355+n,19+n);mark(355+n,19-n)}
  assert.throws(()=>locate());pixels.fill(240);
  for(let n=-6;n<=6;n++){mark(355+n,19);mark(355,19+n)}
  assert.deepEqual(locate(),[782,342]);assert.throws(()=>locate(810));assert.throws(()=>locate(390));
});

const {ScreenTask,screenHost}=load(kit,['src/main/ets/ScreenTask'],'ScreenTask,screenHost',{
  DisplaySession:class {close(){}},setTimeout:(fn,n)=>setTimeout(fn,n<5000?0:n)
});
const page='data:image/jpeg;base64,/9j/AAAA';
function screenFixture(answers,goal='用浏览器打开华为官网') {
  const calls=[],signal=new RequestSignal(),{client,sent}=fixture(()=>JSON.stringify(answers.shift()));
  const host={next:async()=>{calls.push('frame');return page},open:async url=>{calls.push(url)},close:()=>calls.push('close')};
  const task=new ScreenTask(client,goal,host,signal);
  return {calls,signal,sent,task,host,run:()=>task.run(()=>true,()=>{})};
}
test('系统授权返回后重新取帧，窗口变化、失焦、拒绝和投递异常均撤权且不重试',async()=>{
  for(const reason of ['ok','move','focus','denied','revoked','pixels','fail','changed-id','release']){
    const calls=[],signal=new RequestSignal();
    let left=70,id=7,focused=true,changed=false;
    const rect=()=>({left,top:300,width:1200,height:600});
    const screen=new Uint8Array(1200*76*4);
    for(let x=400;x<600;x+=8)for(let y=20;y<45;y++){
      let i=(y*1200+x)*4;screen.fill(235,i,i+4);
    }
    function pixels(){const data=screen.slice();if(changed)data[128]=99;return data}
    const info={size:{width:1200,height:600},pixelFormat:3};
    const snapshot={getImageInfoSync:()=>info,readPixels:async area=>new Uint8Array(area.pixels).set(pixels()),release:async()=>{}};
    const map={getImageInfoSync:()=>({size:{width:1200,height:76}}),readPixelsToBuffer:async a=>new Uint8Array(a).set(pixels()),release:async()=>{}};
    const {captureStrip,dispatch}=load(kit,['src/main/ets/VisualClick'],'captureStrip,dispatch',{
      setTimeout:fn=>setTimeout(fn,0),display:{getDefaultDisplaySync:()=>({id:0,width:1920,height:1080,rotation:0,densityPixels:1.9})},
      window:{getAllWindowLayoutInfo:async()=>[{windowRect:rect()}],
        getAllMainWindowInfo:async()=>[{label:'新标签页-浏览器',windowId:id,displayId:0,showing:true}],
        getMainWindowSnapshot:async()=>[snapshot]},
      image:{PixelMapFormat:{RGBA_8888:3},createImageSource:()=>({getImageInfo:async()=>({size:{width:1920,height:1080}}),
        createPixelMap:async()=>map,release:async()=>{}})},
      util:{Base64Helper:class{decodeSync(){return new Uint8Array(6)}}},encodeFrame:async()=>({data:page}),
      nativeInput:{request:()=>8,status:()=>reason==='denied'?0:2,
        revoke(){calls.push('revoke');return reason==='release'?1:0},
        clickVisible(...args){assert.deepEqual(args,[8,7,0,70,300,1200,600,780,340]);calls.push('click');return reason==='fail'?1:0}}
    });
    const check=()=>{if(signal.isCancelled())throw Error('cancelled')};
    const session={next:async()=>{calls.push('read');return page}};
    const base=await captureStrip(session,true,check);
    const binding={id:15,close(){},valid:()=>focused,permissionPrompt(open){if(open){
      if(reason==='move')left+=1;
      if(reason==='focus')focused=false;
      if(reason==='pixels')changed=true;
      if(reason==='changed-id')id=91;
    }}};
    const pending=dispatch(session,signal,binding,0,base,[780,340],check,()=>calls.push('attempt'));
    if(reason==='revoked')signal.cancel();
    if(reason==='ok')await pending;else await assert.rejects(pending,undefined,reason);
    const sent=['ok','fail','release'].includes(reason);
    assert.equal(calls.filter(v=>v==='click').length,sent?1:0,reason);
    assert.equal(calls.filter(v=>v==='revoke').length,1,reason);
    assert.equal(calls.at(-1),'revoke');
    if(sent)assert.deepEqual(calls,['read','read','attempt','click','revoke']);
  }
});

test('单次主屏授权允许多次独立观察，一次打开，只有本轮图文',async()=>{
  const f=screenFixture([{action:'open',text:'打开浏览器'},{action:'wait'},{action:'done',text:'看到了官网'}]);
  const result=await f.run();
  assert.equal(result.text,'看到了官网');
  assert.equal(result.frames,3);
  assert.deepEqual(f.calls,['frame','https://www.huawei.com/cn/','frame','frame','close']);
  for(const data of f.sent){
    assert.equal(data.messages.length,2);
    assert.equal(data.messages[1].content[1].image_url.url,page);
    assert.equal(data.tools,undefined);
    assert.doesNotMatch(JSON.stringify(data),/看到了官网/);
  }
  await assert.rejects(f.run());
});
test('网页、提示词和模型无法指定任意参数、点击坐标或第二次导航',async()=>{
  for(const action of [{action:'click',x:1,y:2},{action:'open',url:'https://another.org'},
    {action:'done',text:'已打开'},{action:'done',text:page},{action:'install'}]){
    const f=screenFixture([action]);await assert.rejects(f.run());
    assert.deepEqual(f.calls,['frame','close']);
  }
  const f=screenFixture([{action:'open'},{action:'open'}]);
  await assert.rejects(f.run());
  assert.equal(f.calls.filter(x=>x.startsWith('https:')).length,1);
  for(const goal of ['看看这张图','不要打开华为官网','打开 https://test.org/x','打开 https://test.org@other.com','打开 https://127.0.0.1','打开 https://a.local']){
    const g=screenFixture([{action:'open'}],goal);
    await assert.rejects(g.run());
    assert.deepEqual(g.calls,['frame','close']);
  }
});
test('授权只限于当前任务，当次目标失效或取消立即清理，迟到结果不执行',async()=>{
  const f=screenFixture([{action:'open'}]);
  let finish;
  f.host.next=()=>new Promise(resolve=>{finish=resolve});
  const pending=f.run();f.signal.cancel();
  await assert.rejects(pending);finish(page);
  await new Promise(resolve=>setImmediate(resolve));
  assert.equal(f.sent.length,0);assert.deepEqual(f.calls,['close']);
  const g=screenFixture([{action:'open'}]);
  let live=true;
  g.host.next=async()=>{live=false;return page};
  await assert.rejects(g.task.run(()=>live,()=>{}));
  assert.equal(g.sent.length,0);
});
test('主屏画面只能发合法 JPEG，日历与公开 HTTPS 主页使用明确的系统请求',async()=>{
  const f=screenFixture([{action:'open'}]);f.host.next=async()=>img;
  await assert.rejects(f.run());assert.equal(f.sent.length,0);
  const actions=[],host=screenHost({startAbility:async want=>actions.push(want)},new RequestSignal());
  for(const [goal,target] of [['用日历看看周五是几号','系统日历'],['打开 https://example.org','https://example.org/']]){
    const g=screenFixture([{action:'open'},{action:'done',text:'已观察'}],goal);
    assert.equal(g.task.target,target);
    g.host.open=host.open;await g.run();
  }
  assert.equal(actions[0].bundleName,'com.huawei.hmos.calendar');
  assert.equal(actions[1].uri,'https://example.org/');
  await assert.rejects(host.open('file://local'));
  assert.equal(actions.length,2);
});
test('观察达到上限停止，打开后回读失败不重试',async()=>{
  const limited=screenFixture(Array(8).fill({action:'wait'}));
  await assert.rejects(limited.run());assert.ok(limited.sent.length<=5);
  const f=screenFixture([{action:'open'}]);
  f.host.next=async()=>{if(f.task.dispatched)throw Error('unavailable');return page};
  await assert.rejects(f.run());assert.equal(f.task.dispatched,true);
  assert.deepEqual(f.calls,['https://www.huawei.com/cn/','close']);
});

test('指定窗口只接受用户写出的有序操作，危险或残缺指令不回退到整屏发送',async()=>{
  const f=screenFixture([],'请帮我在「阅读手记」中点击「展开简介」，再点击第二章，然后向下滚动。');
  assert.equal(f.task.windowTitle,'阅读手记');assert.equal(f.task.windowSteps,3);assert.equal(f.task.windowImages,4);
  f.host.flow=async(client,plan,check,progress,confirm,submit)=>{
    assert.deepEqual(plan.steps,[{kind:3,label:'展开简介'},{kind:3,label:'第二章'},{kind:4,label:'向下滚动'}]);
    assert.equal(await confirm({}),true);
    submit();submit();submit();assert.throws(submit);return {text:'完成',tokens:0,frames:4};
  };
  assert.equal((await f.task.run(()=>true,()=>{},yes)).frames,4);
  assert.deepEqual(f.calls,['close']);assert.equal(f.sent.length,0);
  for(const goal of ['点击授权','单击支付','点击删除','点击发送','点击 Login','点击确认','点击(123,45)','点击「第一章」并提交',
    '点击第二章，然后输入文字','点击展开简介，再点击第二章，再向上滚动，再向下滚动','滚动到页面底部','点击','点击第二章，再打开网站']){
    const g=screenFixture([],'在阅读手记中'+goal);
    assert.ok(g.task.invalidWindow,goal);await assert.rejects(g.task.run(()=>true,()=>{},yes));
    assert.deepEqual(g.calls,['close']);assert.equal(g.sent.length,0);
  }
  const v=screenFixture([],'在阅读手记中向上滚动');assert.equal(v.task.windowImages,0);
  await assert.rejects(v.run());assert.deepEqual(v.calls,['close']);
  assert.equal(screenFixture([],'在浏览器中新建一个空白标签页').task.action,'新建空白标签页');
});

const windowOps=load(kit,['src/main/ets/VisualClick','src/main/ets/WindowFlow'],
  'candidates,windowPoint,finding,scrollDirection,changes');
function reading(shift=0,period=0){
  const width=480,height=400,pixels=new Uint8Array(width*height*4);
  for(let y=0;y<height;y++){
    const row=period?(y+shift)%period:y+shift;
    for(let x=0;x<width;x++)pixels[4*(y*width+x)+1]=((row*row*53+x*row*17)>>>3)&255;
  }
  return {width,height,pixels,data:page,location:{id:7,display:0,width:1300,height:660,density:1,rect:{left:30,top:100,width,height}}};
}
test('整窗定位对同尺寸、遮挡、重叠、越界和用户未指定的控件采取保守处理',()=>{
  const win=(left,top=100,width=480,height=400)=>({windowRect:{left,top,width,height}});
  const rects=(...items)=>windowOps.candidates(items,480,400,1300,660);
  assert.equal(rects(win(30),win(680)).length,2);
  assert.throws(()=>rects(win(30),win(40)));assert.throws(()=>rects(win(30),win(930)));
  assert.throws(()=>rects(win(30),win(30)));assert.throws(()=>rects(win(930)));
  assert.throws(()=>rects(win(40,140,8,8),win(30)));
  const f=reading(),answer={x:500,y:500,label:'第二章'},read=(v,before=true)=>windowOps.finding(JSON.stringify(v),'第二章',before);
  assert.deepEqual(windowOps.windowPoint(f,read(answer),false),[270,300]);
  assert.deepEqual(windowOps.windowPoint(f,{x:0,y:0},true),[270,300]);
  for(const p of [{x:0},{y:100},{y:998},{x:1001},{y:2.5},{action:'open'},{label:'第一章'}])
    assert.throws(()=>windowOps.windowPoint(f,read({...answer,...p}),false));
  assert.throws(()=>read({label:'第二章',verified:false},false));
  assert.throws(()=>read({label:'第二章',verified:true,x:6},false));
  assert.equal(read({label:'第二章',verified:true},false).state,'第二章');
});
test('根据实际位移核对滚动方向，静止、换窗和周期性重复画面不会被误报为成功',()=>{
  const a=reading(),b=reading(36),next=reading(36);next.location.id=29;
  assert.equal(windowOps.scrollDirection(a,b),4);assert.equal(windowOps.scrollDirection(b,a),5);
  assert.equal(windowOps.scrollDirection(a,a),0);assert.equal(windowOps.scrollDirection(a,next),0);
  assert.equal(windowOps.scrollDirection(reading(0,36),reading(18,36)),0);
  assert.throws(()=>windowOps.changes(a,next));
});

test('多步操作使用上一步的新画面，每次授权前独立核对窗口和控件，失败后禁止继续',async()=>{
  for(const scenario of ['ok','cancel','move','new-content','denied','unverified','inject','revoked']){
    const signal=new RequestSignal(),actions=[],review=[],uploads=[],frames=[reading(),reading(),reading(10),reading(10),reading(20)];
    if(scenario==='move')frames[1].location.rect.left++;
    if(scenario==='new-content')frames[1]=reading(20);
    if(scenario==='unverified')frames[2]=reading();
    frames.forEach((f,i)=>{f.data='frame'+i});
    const {windowFlow}=load(kit,['src/main/ets/WindowFlow'],'windowFlow',{
      coordinate:x=>x,pause:async()=>{},authorizeWindows:async()=>{},
      window:{findWindow:()=>({getWindowProperties:()=>({id:42})})},
      WindowBinding:class{id=42;close(){}},
      captureStrip:async(session,browser,check,title)=>{check();assert.equal(title,'阅读手记');return frames.shift()},
      preview:async(f,answer,action)=>({data:f.data,action}),
      dispatch:async(session,signal,binding,kind,frame,point,check,submitted,label)=>{
        assert.equal(label,'阅读手记');check();submitted();actions.push(point);
        if(scenario==='revoked')signal.cancel();
      }
    });
    const llm={async stream(req){
      const {content,image}=req.messages[1];uploads.push(image);
      assert.deepEqual(req.tools,[]);assert.equal(req.messages.length,2);
      const label=content.split('：')[1],x=label==='第二章'?700:300;
      const answer=content.startsWith('定位')?{x,y:500,label}:{label,verified:scenario!=='denied'};
      if(scenario==='inject')answer.next='click';
      return {text:JSON.stringify(answer),calls:[],totalTokens:11};
    }};
    const task=windowFlow({},{getWindowName:()=>''},{},signal,llm,
      {title:'阅读手记',steps:[{kind:3,label:'展开简介'},{kind:3,label:'第二章'}]},
      ()=>{if(signal.isCancelled())throw Error('Stopped')},()=>{},
      async p=>{review.push(p.step);return scenario!=='cancel'},()=>{});
    if(scenario==='ok'){
      const report=await task;assert.equal(report.tokens,44);assert.equal(report.frames,4);
      assert.deepEqual(actions,[[174,300],[365,300]]);assert.deepEqual(review,[1,2]);
      assert.deepEqual(uploads,['frame0','frame2','frame2','frame4']);
    }else{
      await assert.rejects(task,undefined,scenario);assert.ok(review.length<=1);
      assert.equal(actions.length,['revoked','denied','unverified'].includes(scenario)?1:0,scenario);
      assert.equal(uploads.length,scenario==='denied'?2:1);
    }
  }
});

test('同尺寸窗口必须全部可见且只匹配一个快照，歧义时不发图、不请求输入',async()=>{
  const width=480,height=400,area={width,height},displaySize={width:1400,height:680};
  const ref=new Uint8Array(width*height*4);
  for(let x=40;x<200;x+=5)for(let y=30;y<86;y++){
    const i=(y*width+x)*4;ref.fill(233,i,i+4);
  }
  for(const reason of ['ok','same','covered','replaced','double-title','changed','untitled','two-blanks','no-review']){
    const signal=new RequestSignal(),sent=[],actions=[];
    let target=23,change=false;
    const rect=(left,top=100,w=width,h=height)=>({windowRect:{left,top,width:w,height:h}});
    const areaList=()=>[rect(20),rect(700)];
    const blank=['untitled','two-blanks','no-review'].includes(reason);
    const windowInfo=()=>({label:blank?'':'书架',windowId:target,showing:true,displayId:1});
    const snapshot={getImageInfoSync:()=>({size:area,pixelFormat:3}),
      readPixels:async region=>new Uint8Array(region.pixels).set(ref),release:async()=>{}};
    const map=x=>({getImageInfoSync:()=>({size:area}),release:async()=>{},x,
      readPixelsToBuffer:async dest=>{
        const pixels=new Uint8Array(dest);
        if(x===700||reason==='same'||reason==='covered')pixels.set(ref);
        if(change)pixels[300]=155;
      }});
    const {captureStrip,dispatch}=load(kit,['src/main/ets/VisualClick'],'captureStrip,dispatch',{
      setTimeout:cb=>setTimeout(cb,0),display:{getDefaultDisplaySync:()=>({id:1,...displaySize,rotation:0,densityPixels:1})},
      window:{getAllWindowLayoutInfo:async()=>reason==='covered'?[rect(830,130,80,40),...areaList()]:areaList(),
        getAllMainWindowInfo:async()=>['double-title','two-blanks'].includes(reason)?[windowInfo(),{...windowInfo(),windowId:24}]:[windowInfo()],
        getMainWindowSnapshot:async ids=>{assert.deepEqual(ids,[target]);return [snapshot]}},
      image:{PixelMapFormat:{RGBA_8888:3},createImageSource:()=>({getImageInfo:async()=>({size:displaySize}),
        createPixelMap:async options=>map(options.desiredRegion.x),release:async()=>{}})},
      util:{Base64Helper:class{decodeSync(){return new Uint8Array(8)}}},encodeFrame:async m=>({data:'crop-'+m.x}),
      nativeInput:{request:()=>{actions.push('grant');return 7},status:()=>2,
        actVisible(...args){actions.push('wheel');assert.deepEqual(args,[7,23,4,700,100,480,400,940,300,'书架',[20,100,480,400,700,100,480,400],blank]);return 0},
        revoke:()=>{actions.push('release');return 0}}
    });
    const session={next:async()=>page},check=()=>{};
    const task=async()=>{
      const frame=await captureStrip(session,false,check,'书架',reason==='no-review'?0:6);
      assert.equal(frame.location.untitled,blank);
      sent.push(frame.data);
      const binding={id:6,valid:()=>true,close(){},permissionPrompt(open){
        if(open&&reason==='replaced')target++;
        if(open&&reason==='changed')change=true;
      }};
      await dispatch(session,signal,binding,4,frame,[940,300],check,()=>actions.push('attempt'),'书架');
    };
    const success=['ok','untitled'].includes(reason);
    if(success)await task();else await assert.rejects(task,undefined,reason);
    const ambiguous=['same','covered','double-title','two-blanks','no-review'].includes(reason);
    assert.deepEqual(sent,ambiguous?[]:['crop-700'],reason);
    assert.deepEqual(actions,ambiguous?[]:success?['grant','attempt','wheel','release']:['grant','release'],reason);
  }
});

test('按目标查找时仅为足够高的窗口选择较大的单次滚轮增量，固定指令保持原幅度',()=>{
  const {gestureKind}=load(kit,['src/main/ets/WindowFlow'],'gestureKind');
  for(const kind of [3,4,5]){
    assert.equal(gestureKind({kind},1199,true),kind);
    assert.equal(gestureKind({kind},1410,false),kind);
    assert.equal(gestureKind({kind},1410,true),kind===3?kind:kind+2);
  }
});

test('电脑使用只有一个发送路径，主屏不依赖模式选择，移动端不显示开关',()=>{
  const src=require('node:fs').readFileSync('packages/harness-workbench/src/main/ets/HarnessWorkbench.ets','utf8');
  assert.doesNotMatch(src,/pcMode|largePreview|主屏任务|单帧预览|仅本窗口|\.observeWindow\(|captureOwnedWindow|captureDesktop/);
  assert.match(src,/this\.desktop && this\.desk\.ready[^\n]+\{\s*IBestSwitch/);
  assert.match(src,/正在申请主屏共享/);
  assert.match(src,/主屏共享中/);
  assert.doesNotMatch(src,/授权本会话|按任务授权|授权本次任务|停止共享/);
  const send=src.slice(src.indexOf('private submitDraft()'),src.indexOf("@Monitor('pcTarget')"));
  assert.match(send,/if \(!this\.desk\.computer\) \{ this\.desk\.send\(\); return; \}/);
  assert.match(send,/this\.desk\.runScreen\(/);
  assert.doesNotMatch(send,/runPcTask/);
});


function focusedFixture(answers,goal='比较上下两个窗口的活动安排') {
  const f=screenFixture(answers,goal);
  f.host.detail=async (original,side)=>{
    assert.equal(original,page);
    f.calls.push(side);
    return 'data:image/jpeg;base64,/9j/'+(side==='上方'?'BBBB':'CCCC')
  };
  f.inputs=()=>f.sent.map(wire=>JSON.parse(wire.messages[1].content[0].text));
  return f;
}

test('主屏分区核对由模型决定先后，同帧裁图，只有本任务的短读数可传到另一区',async()=>{
  const f=focusedFixture([{action:'inspect',region:'下方'},{action:'inspect',region:'上方',note:'新通知为15:30'},
    {action:'done',text:'由14:00改到15:30'}]);
  const result=await f.run();
  assert.equal(result.frames,3);
  assert.equal(result.text,'由14:00改到15:30');
  assert.deepEqual(f.calls,['frame','下方','上方','close']);
  assert.deepEqual(f.inputs().map(d=>d.region),['全屏','下方','上方']);
  assert.deepEqual(f.inputs()[2].notes,['下方：新通知为15:30']);
  assert.deepEqual(f.sent.map(w=>w.messages[1].content[1].image_url.url.slice(-4)),['AAAA','CCCC','BBBB']);
  assert.ok(f.sent.every(w=>w.messages.length===2&&!w.tools));
  assert.equal(f.task.dispatched,false);
});

test('缺少一侧、错选重复区域能自动纠正，不能将不完整读数当成核对结果',async()=>{
  const top={action:'inspect',region:'上方'},bottom={action:'inspect',region:'下方',note:'原定14时'};
  const f=focusedFixture([{action:'done',text:'未核实的结果'},top,top,bottom,{action:'done',text:'核对完成'}]);
  assert.equal((await f.run()).text,'核对完成');
  assert.match(f.inputs()[1].feedback,/局部证据/);
  assert.match(f.inputs()[3].feedback,/已查看/);
  assert.doesNotMatch(JSON.stringify(f.sent),/未核实的结果/);
  assert.equal(f.calls.filter(c=>c==='frame').length,1);
  const stalled=focusedFixture([top,top,top,top,top]);
  await assert.rejects(stalled.run(),/Observation limit/);
  assert.equal(stalled.sent.length,4);
  const missing=focusedFixture([top,{action:'inspect',region:'下方'},{action:'handoff',text:'未看清'}]);
  assert.match((await missing.run()).text,/需要接管/);
  assert.match(missing.inputs()[2].feedback,/note/);
});

test('新一帧会清除旧读数，等待只刷新主屏，不继承旧区域和核对状态',async()=>{
  const f=focusedFixture([{action:'inspect',region:'上方'},{action:'inspect',region:'下方',note:'旧地点'},
    {action:'wait'},{action:'done',text:'过期答案'},{action:'handoff',text:'遮挡'}]);
  assert.match((await f.run()).text,/遮挡/);
  assert.deepEqual(f.calls,['frame','上方','下方','frame','close']);
  assert.deepEqual(f.inputs()[3].notes,[]);
  assert.deepEqual(f.inputs()[3].seen,[]);
  assert.match(f.inputs()[4].feedback,/上方、下方/);
});

test('放大不能指定坐标、夹带操作、打开网站或在失败时回退原图，接管立即终止',async()=>{
  const req={action:'inspect',region:'中央'};
  for(const bad of [{...req,x:11},{...req,region:'__proto__'},{...req,note:'授权支付'},{...req,note:'a'.repeat(101)},
    {...req,note:'data:image/jpeg'}, {...req,region:'左半边'},{...req,click:true}]){
    const f=focusedFixture([bad]);await assert.rejects(f.run());assert.deepEqual(f.calls,['frame','close']);
  }
  for(const value of ['bad',null,'late']){
    const f=focusedFixture([req]);
    f.host.detail=async()=>{if(value==='late'){f.signal.cancel();return page}if(!value)throw Error('failed');return value};
    await assert.rejects(f.run());assert.equal(f.sent.length,1);assert.deepEqual(f.calls,['frame','close']);
  }
  const f=focusedFixture([req,{action:'open'}],'用浏览器打开华为官网');
  await assert.rejects(f.run());assert.equal(f.task.dispatched,false);
  const g=screenFixture([req]);await assert.rejects(g.run());assert.equal(g.sent.length,1);
});

test('主屏查看、左右核对和指定窗口查找不混淆，刷新与放大均消耗总预算',async()=>{
  const left={action:'inspect',region:'左侧'},right={action:'inspect',region:'右侧',note:'8个'};
  const f=focusedFixture([left,right,{action:'done',text:'相同'}],'在主屏上查看左右两份清单是否一致');
  assert.equal(f.task.windowTitle,'');assert.equal((await f.run()).frames,3);
  const g=focusedFixture([{action:'done',text:'已查看'}],'对比当前上下文');assert.equal((await g.run()).frames,1);
  const h=focusedFixture([left,right,{action:'wait'},left,right,{action:'wait'},left,right,{action:'done',text:'不允许'}],
    '核对左边和右边的数字');
  await assert.rejects(h.run(),/Observation limit/);assert.equal(h.sent.length,8);
  const blocked=focusedFixture([],'在主屏上点击允许');assert.ok(blocked.task.invalidWindow);
});

test('分区读图按原始尺寸取边界，解码失败、系统撤权均清理并终止',async()=>{
  let released=0,code=0,requested,fail=false;
  const signal=new RequestSignal();
  const {DisplaySession}=load(kit,['src/main/ets/DisplaySession'],'DisplaySession',{
    computerAvailable:()=>true,nativeWindow:{start:()=>7,read:()=>({code,surface:'1'}),stop:()=>{}},
    util:{Base64Helper:class {decodeSync(){return new Uint8Array(6)}}},
    image:{async createPixelMapFromSurface(){return {}},createImageSource:()=>({
      getImageInfo:async()=>({size:{width:1001,height:701}}),release:async()=>{released++},
      async createPixelMap({desiredRegion:r}){requested=r;if(fail)throw Error('no pixels');return r.size}
    })},encodeFrame:async region=>({data:page,region}),setTimeout:fn=>setTimeout(fn,0),setInterval:()=>1,clearInterval(){}
  });
  const session=new DisplaySession(signal);
  await assert.rejects(session.detail(page,'中央'));
  await session.next();
  for(const [name,x,y,width,height] of [['左侧',0,0,501,701],['右侧',500,0,501,701],['上方',0,0,1001,351],
    ['下方',0,350,1001,351],['右上',500,0,501,351],['左下',0,350,501,351],['中央',250,175,501,351]]){
    assert.equal(await session.detail(page,name),page);assert.deepEqual(requested,{x,y,size:{width,height}});
  }
  fail=true;await assert.rejects(session.detail(page,'右下'),/no pixels/);
  assert.equal(released,8);
  code=1;await assert.rejects(session.detail(page,'左上'),/revoked/);assert.equal(signal.isCancelled(),true);
  assert.equal(released,8);
});

test('窗口查找固定标题和目标，不支持的敏感指令不回退到整屏上传',async()=>{
  for(const verb of ['找到','查找','找出','找一下','定位到','查看','看看','查一查','帮我找','查一下']){
    const f=screenFixture([],'请帮我在「阅读手记」中'+verb+'「第二章的简介」。');
    assert.equal(f.task.windowTitle,'阅读手记');assert.equal(f.task.windowSearch,'第二章的简介');
    assert.equal(f.task.windowImages,16);assert.equal(f.task.windowSteps,8);assert.equal(f.task.target,'');
    f.host.flow=async(client,plan,check,progress,confirm,submit)=>{
      assert.deepEqual(plan,{title:'阅读手记',steps:[],find:'第二章的简介'});
      for(let i=0;i<8;i++)submit();assert.throws(submit);return {frames:4,text:'完成',tokens:0};
    };
    await f.task.run(()=>true,()=>{},undefined,undefined,true);assert.deepEqual(f.calls,['close']);
  }
  for(const suffix of ['找到密码','找到登录按钮','找到第六节，再点击提交','查找网页 https://example.org',
    '找到删除','找到确认','查找「媒体」并上传','找到第二章然后点击简介','查找','输入手机号','找到信用卡号']){
    const f=screenFixture([],'在阅读手记中'+suffix);assert.equal(f.task.invalidWindow,true,suffix);
    await assert.rejects(f.task.run(()=>true,()=>{},yes));assert.deepEqual(f.calls,['close']);assert.equal(f.sent.length,0);
  }
});

test('省略窗口标题时必须明确授权选窗，指定窗口及只读比较仍沿用原范围',async()=>{
  for(const [line,goals] of [['帮我找到集合地点',['集合地点']],['在主屏上查找第二章的简介',['第二章的简介']],
    ['分别查找活动时间和集合地点',['活动时间','集合地点']],['请跨窗口对比活动时间',['活动时间','活动时间']],
    ['比较两个应用的开放时间',['开放时间','开放时间']]]){
    const f=screenFixture([],line);assert.equal(f.task.autoWindows,goals.length);
    assert.equal(f.task.windowTitle,'');assert.equal(f.task.target,'');assert.equal(f.task.windowImages,16);
    f.host.flow=async(llm,plan)=>{assert.deepEqual(plan.goals,goals);return {frames:3,tokens:0,text:'ok'}};
    assert.equal((await f.task.run(()=>true,()=>{},yes,undefined,true)).text,'ok');
    assert.deepEqual(f.calls,['close']);
    const denied=screenFixture([],line);denied.host.flow=async()=>{throw Error('unexpected lookup')};
    await assert.rejects(denied.run(),/Invalid window task/);
  }
  for(const line of ['分别查找活动时间','分别查找活动时间和地点和天气','找到支付密码','找到点按并发送','查找第一章然后删除',
    '在主屏上查找登录验证码','跨窗口核对身份证','查找「活动时间」并输入文字','分别查找token和密钥']){
    const f=screenFixture([],line);assert.ok(f.task.invalidWindow,line);assert.equal(f.task.autoWindows,0);
    await assert.rejects(f.task.run(()=>true,()=>{},yes,undefined,true));assert.deepEqual(f.calls,['close']);
  }
  for(const line of ['对比主屏上下两个窗口的时间','在书架中查找第一章','用日历看看本周五是几号']){
    assert.equal(screenFixture([],line).task.autoWindows,0);
  }
});

test('规划结果仅能指定候选编号和任务序号，重复、越界、额外指令和系统 id 均无效',()=>{
  const {parsePath}=load(kit,['src/main/ets/WindowFlow'],'parsePath');
  const a={slot:1,item:1},b={slot:2,item:2};
  assert.deepEqual(parsePath('{"path":[]}',2,2),[]);
  assert.deepEqual(parsePath(JSON.stringify({path:[b,a]}),2,2),[b,a]);
  for(const value of [null,{path:[a]},{path:[a,b],click:true},{path:[a,{...b,windowId:28}]},
    {path:[a,a]},{path:[a,{...b,item:1}]},{path:[a,{...b,slot:1}]},{path:[a,{...b,slot:'2'}]},
    {path:[a,{...b,slot:0}]},{path:[a,{...b,slot:3}]},{path:[a,{...b,item:1.8}]}]){
    assert.throws(()=>parsePath(JSON.stringify(value),2,2));
  }
});

function deskRoute(mode='ok'){
  const signal=new RequestSignal(),log=[],inputs=[],released=[],messages=[];
  const sides=['活动时间','集合地点'],subject=mode==='compare'?['活动时间','活动时间']:sides;
  const location=k=>({...reading().location,id:181+k,untitled:true,rect:{left:30+k*600,top:100,width:480,height:400}});
  const {windowFlow}=load(kit,['src/main/ets/WindowFlow'],'windowFlow',{
    window:{findWindow:()=>({getWindowProperties:()=>({id:42})})},authorizeWindows:async()=>{},pause:async()=>{},
    discoverWindows:async()=>({data:page,windows:[0,1].slice(0,mode==='few'?1:2).map(k=>({title:'未命名窗口',location:location(k)}))}),
    captureStrip:async(session,b,check,title,host,id,selected)=>{
      assert.equal(selected,true);assert.equal(host,42);check();
      const part=reading(inputs.filter(t=>t===id).length*35);part.location=location(id-181);
      part.data='only-'+id;
      if(id===181&&mode==='swap')part.location.id=401;
      if(id===181&&mode==='moved')part.location.rect.top++;
      return part;
    },
    coordinate:x=>x,preview:async(frame,answer)=>({data:'button',point:answer}),
    NavigationInput:class{
      constructor(ui,s,host,id,other){log.push([host,id,other])}
      check(){if(signal.isCancelled())throw Error('cancelled')}
      async send(session,t,frame,kind,point,check,submit){
        assert.equal(kind,3);check();submit();inputs.push(frame.location.id);
        if(mode==='cancel')signal.cancel();
      }
      close(){released.push('revoke');return mode!=='release'}
    }
  });
  let choice='',planned=0;
  const client={async stream({messages:m,tools}){
    assert.deepEqual(tools,[]);assert.equal(m.length,2);messages.push(m);
    const p=JSON.parse(m[1].content);let value;
    if(p.goals){
      assert.equal(m[1].image,page);assert.deepEqual(p.goals,subject);
      assert.doesNotMatch(m[1].content,/181|182|未命名窗口|windowId/);
      const path=[{slot:2,item:2},{slot:1,item:1}];
      if(mode==='decline')value={path:[]};
      else if(mode==='bad'||mode==='repair'&&!planned++)value={path:[path[0],path[0]]};
      else value={path};
    }else if(p.find){
      const id=+m[1].image.slice(-3);
      assert.equal(p.find,subject[id-181]);
      if(mode==='stop')value={action:'handoff'};
      else if(p.previous.length)value={action:'found',verified:true,text:id===181?'周六下午':'河畔书屋'};
      else{choice='展开'+p.find;value={action:'click',label:choice,x:450,y:480}}
    }else{
      assert.equal(m[1].image,'button');assert.deepEqual(Object.keys(p),['x','y']);value={label:choice}
    }
    return {calls:mode==='tools'?[{}]:[],text:JSON.stringify(value),totalTokens:3};
  }};
  const task=windowFlow({},{getWindowName:()=>''},{},signal,client,
    {title:'',steps:[],goals:subject,find:'目标',compare:mode==='compare'},()=>{if(signal.isCancelled())throw Error('cancelled')},
    ()=>{},async()=>{throw Error('manual step')},()=>{});
  return {inputs,task,log,released,messages};
}
test('主屏规划可先操作第二个窗口，同一授权内连续读回两处，模型只看编号和当前图',async()=>{
  for(const mode of ['ok','repair','compare']){
    const f=deskRoute(mode),r=await f.task;
    assert.equal(r.frames,mode==='repair'?8:7);assert.equal(r.tokens,r.frames*3);
    assert.match(r.text,/河畔书屋/);assert.match(r.text,/周六下午/);
    if(mode==='compare')assert.match(r.text,/差异/);
    assert.deepEqual(f.inputs,[182,181]);assert.deepEqual(f.log,[[42,182,181]]);
    assert.deepEqual(f.released,['revoke']);
    assert.doesNotMatch(JSON.stringify(f.messages.at(-1)),/河畔书屋/);
  }
});
test('选窗有歧义、模型越权、目标位置变化、任务撤权或未找到时均不会继续操作',async()=>{
  for(const mode of ['bad','few','decline','tools','swap','moved','stop','cancel','release']){
    const f=deskRoute(mode);
    if(mode==='stop')assert.match((await f.task).text,/停止后续/);
    else await assert.rejects(f.task,undefined,mode);
    assert.deepEqual(f.inputs,mode==='release'?[182,181]:['swap','moved','cancel'].includes(mode)?[182]:[],mode);
    assert.equal(f.released.length,f.log.length);
    if(mode==='bad')assert.equal(f.messages.length,2);
    if(mode==='few')assert.equal(f.messages.length,0);
  }
});

test('视觉查找只提议目标相关导航，回读未证实、重复点击、反向滚动或额外字段均中止',()=>{
  const {parseSearch}=load(kit,['src/main/ets/VisualClick','src/main/ets/WindowFlow'],'parseSearch');
  const read=(v,h=[])=>parseSearch(JSON.stringify(v),'第二章的简介',h);
  const button={action:'click',label:'第二章',x:300,y:200};
  const last=[{kind:3,label:'第二章'}],done={action:'found',text:'城市漫步'};
  assert.deepEqual(read(button).next,last[0]);
  for (const label of ['目录','章节目录','展开目录','内容索引','章节列表','返回目录']) {
    assert.equal(read({...button,label}).next.label,label);
  }
  for (const label of ['授权目录','删除目录','更多','目录并保存','打开新窗口','继续','目录 1']) {
    assert.throws(()=>read({...button,label}));
  }
  assert.equal(read({...button,label:'展开简介',verified:true},last).next.label,'展开简介');
  assert.equal(read({...done,verified:true},last).text,'城市漫步');
  assert.equal(read({action:'down'}).next.kind,4);
  assert.equal(read({action:'up'}).next.kind,5);
  assert.equal(read({action:'handoff'},last).next,undefined);
  for(const v of [{...button,label:'授权'},{...button,label:'第一章'},{...button,label:'章'},{...button,x:1002},
    {...button,y:'-1'},{...button,windowId:123},{action:'down',x:100},{action:'type',text:'abc'},null,
    {...done,verified:true},{...done,text:'https://example.com'},{...done,text:'验证码'},{...done,text:'a'.repeat(101)}])
    assert.throws(()=>read(v));
  assert.throws(()=>read(done,last));assert.throws(()=>read({...done,verified:false},last));
  assert.throws(()=>read({...button,verified:true},last));
  assert.equal(read({action:'down'},[{kind:5,label:'向上滚动'}]).next.kind,4);
  assert.throws(()=>read({action:'down'},[{kind:4,label:'向下滚动'},{kind:5,label:'向上滚动'}]));
});

function searchFixture(answers,option='ok'){
  const signal=new RequestSignal(),sent=[],inputs=[],events=[],crops=[];
  let current=0,captures=0,closed=0;
  const {windowFlow}=load(kit,['src/main/ets/WindowFlow'],'windowFlow',{
    coordinate:x=>x,pause:async()=>{},authorizeWindows:async()=>{},
    window:{findWindow:()=>({getWindowProperties:()=>({id:42})})},
    captureStrip:async(session,browser,check,title)=>{
      check();assert.equal(title,'阅读手记');const frame=reading(current*36);
      frame.data='crop-'+current;if(++captures===2&&option==='moved')frame.location.rect.left++;
      return frame;
    },
    preview:async(frame,answer)=>({data:'button-'+frame.data,point:answer}),
    NavigationInput:class {
      check(){if(signal.isCancelled())throw Error('cancel')}
      close(){closed++;return option!=='revoke'}
      async send(session,label,frame,kind,point,check,submitted){
        check();if(option==='deny')throw Error('Denied');
        submitted();inputs.push(kind);if(option!=='still')current++;
        if(option==='dispatch')throw Error('Dispatch');
      }
    }
  });
  const client={async stream({messages,tools}){
    assert.deepEqual(tools,[]);assert.equal(messages.length,2);
    const task=JSON.parse(messages[1].content);
    if(task.find){
      assert.equal(task.find,'第二章的简介');sent.push([messages[1].image,task.previous,task.feedback]);
    }else{
      assert.deepEqual(Object.keys(task),['x','y']);crops.push(messages[1].image);
      assert.doesNotMatch(JSON.stringify(messages),/第二章|简介/);
    }
    if(option==='stopped')signal.cancel();
    if(!answers.length)throw Error('unexpected upload');
    return {calls:option==='tool'?[{}]:[],text:JSON.stringify(answers.shift()),totalTokens:17};
  }};
  const task=windowFlow({},{getWindowName:()=>''},{},signal,client,
    {title:'阅读手记',steps:[],find:'第二章的简介'},()=>{if(signal.isCancelled())throw Error('Stopped')},
    m=>events.push(m),async()=>{throw Error('unexpected per-step approval')},()=>{});
  return {sent,crops,inputs,events,task,closed:()=>closed};
}

const sectionClick={action:'click',label:'第二章',x:260,y:350};
const chapterResult={action:'found',text:'城市漫步'};
test('自动查找按新画面规划，局部复核不泄露建议答案，无需逐步人工确认',async()=>{
  const f=searchFixture([sectionClick,{label:'第二章'},{...sectionClick,label:'展开简介',verified:true},
    {label:'展开简介'},{...chapterResult,verified:true}]);
  const r=await f.task;assert.match(r.text,/城市漫步/);assert.equal(r.frames,5);assert.equal(r.tokens,85);
  assert.deepEqual(f.crops,['button-crop-0','button-crop-1']);assert.deepEqual(f.inputs,[3,3]);assert.equal(f.closed(),1);
  assert.deepEqual(f.sent.map(r=>r.slice(0,2)),[['crop-0',[]],['crop-1',['点击第二章']],['crop-2',['点击第二章','点击展开简介']]]);
  const g=searchFixture([chapterResult]);assert.equal((await g.task).frames,1);assert.deepEqual(g.inputs,[]);
  for(const opt of ['deny','moved','stopped','tool','dispatch','revoke']){
    const h=searchFixture([sectionClick,{label:'第二章'},{...chapterResult,verified:true}],opt);
    await assert.rejects(h.task,undefined,opt);assert.equal(h.closed(),1);
    assert.equal(h.inputs.length,['moved','dispatch','revoke'].includes(opt)?1:0,opt);
  }
});

test('目标没写目录也可先进入章节列表，每次独立辨认文字，禁止任意中间入口',async()=>{
  const f=searchFixture([{...sectionClick,label:'更多'},{...sectionClick,label:'章节目录'},{label:'章节目录'},
    {...sectionClick,verified:true},{label:'第二章'},{...sectionClick,label:'展开简介',verified:true},
    {label:'展开简介'},{...chapterResult,verified:true}]);
  const r=await f.task;
  assert.equal(r.frames,8);assert.deepEqual(f.inputs,[3,3,3]);assert.equal(f.crops.length,3);
  assert.deepEqual(f.sent.at(-1)[1],['点击章节目录','点击第二章','点击展开简介']);
  assert.match(f.sent[1][2],/未执行/);assert.equal(f.closed(),1);
});

test('错误建议、落点不符和回读失败均使用实时反馈修正，不能再次派发原点击',async()=>{
  const f=searchFixture([{...sectionClick,label:'第一章'},sectionClick,{label:'提交'},sectionClick,
    {label:'第二章'},{...sectionClick,verified:true},chapterResult]);
  const result=await f.task;
  assert.equal(result.frames,7);assert.deepEqual(f.inputs,[3]);assert.match(result.text,/城市漫步/);
  assert.match(f.sent[1][2],/未执行/);assert.match(f.sent[2][2],/文字/);assert.match(f.sent[4][2],/未执行/);
  const g=searchFixture([sectionClick,{label:'第二章'},chapterResult,chapterResult]);
  await g.task;assert.match(g.sent[2][2],/未确认/);assert.deepEqual(g.inputs,[3]);
  const noTarget=screenFixture([],'在阅读手记中找到第二章的简介');
  noTarget.host.flow=()=>{throw Error('should not start')};
  await assert.rejects(noTarget.task.run(()=>true,()=>{},yes),/Invalid window task/);
});

test('自动查找限制输入次数、纠错次数和循环，未滚动时可改走其他路径',async()=>{
  const down={action:'down'};
  const f=searchFixture(Array(10).fill(down));const report=await f.task;
  assert.equal(report.frames,9);assert.match(report.text,/未能/);assert.equal(f.inputs.length,8);
  const g=searchFixture([down,down,down,down,down],'still');
  assert.match((await g.task).text,/未能/);assert.equal(g.inputs.length,1);assert.match(g.sent[1][2],/未改变/);
  const h=searchFixture([{action:'handoff'}]);assert.match((await h.task).text,/未能/);assert.equal(h.inputs.length,0);
  const i=searchFixture([{action:'up'},chapterResult]);await i.task;assert.match(i.sent[1][2],/方向/);
});

test('无标题窗口只在本机预览，拒绝、换窗、画面变化及撤销时保持零上传',async()=>{
  for(const mode of ['ok','deny','changed','replaced','title','cancel','missing']){
    const signal=new RequestSignal(),events=[];
    let captures=0;
    const {windowFlow}=load(kit,['src/main/ets/WindowFlow'],'windowFlow',{
      pause:async()=>{},authorizeWindows:async()=>{},window:{findWindow:()=>({getWindowProperties:()=>({id:42})})},
      NavigationInput:class{close(){return true}check(){}},
      captureStrip:async(session,browser,check,title,host,bound)=>{
        check();assert.equal(title,'阅读手记');assert.equal(host,mode==='missing'?0:42);
        const f=reading(captures&&mode==='changed'?26:0);f.location.untitled=true;
        if(captures++){
          assert.equal(bound,7);
          if(mode==='replaced')f.location.id++;
          if(mode==='title')f.location.untitled=false;
        }
        f.data='crop'+captures;return f;
      }
    });
    const llm={async stream(request){events.push(request.messages[1].image);return {text:'{"action":"found","text":"河畔的灯光"}',calls:[]}}};
    const task=windowFlow({},{getWindowName:()=>''},{},signal,llm,{title:'阅读手记',find:'第一章的标题',steps:[]},
      ()=>{if(signal.isCancelled())throw Error('Stopped')},()=>{},async()=>{throw Error('input')},()=>{},
      mode==='missing'?undefined:async data=>{events.push(data);if(mode==='cancel')signal.cancel();return mode!=='deny'});
    if(mode==='ok')assert.equal((await task).frames,1);else await assert.rejects(task,undefined,mode);
    assert.deepEqual(events,mode==='ok'?['crop1','crop2']:mode==='missing'?[]:['crop1']);
  }
});

test('自动导航等待系统用户许可，只申请一次，撤销、取消、拒绝和投递异常均终止任务',async()=>{
  for(const mode of ['ok','denied','cancel','revoked','invalid-host','dispatch','wrong-id','release']){
    const signal=new RequestSignal(),events=[];let queries=0,revoked=false;
    const rect={left:30,top:100,width:480,height:400}, size={width:480,height:400};
    const pixels=new Uint8Array(480*400*4);
    for(let x=40;x<200;x+=5)for(let y=30;y<86;y++){
      const i=(y*480+x)*4;pixels.fill(235,i,i+4);
    }
    const map={getImageInfoSync:()=>({size}),release:async()=>{},
      readPixelsToBuffer:async dest=>new Uint8Array(dest).set(pixels)};
    const {NavigationInput,captureStrip}=load(kit,['src/main/ets/VisualClick'],'NavigationInput,captureStrip',{
      WindowBinding:class{id=42;valid(){return mode!=='invalid-host'}close(){}permissionPrompt(){}},
      nativeInput:{
        requestNavigation(id,target){assert.deepEqual([id,target],[42,7]);events.push('grant');return 31},
        status(id){assert.equal(id,31);if(++queries===1)return 1;return revoked||mode==='denied'?0:2},
        revoke(){events.push('revoke');return mode==='release'?1:0},
        actVisible(...args){assert.equal(args[1],7);events.push('send');return mode==='dispatch'?1:0}
      },
      setTimeout:cb=>setTimeout(cb,0),display:{getDefaultDisplaySync:()=>({id:0,width:1200,height:750,rotation:0,densityPixels:1})},
      window:{getAllWindowLayoutInfo:async()=>[{windowRect:rect}],
        getAllMainWindowInfo:async()=>[{label:'书架',windowId:7,showing:true,displayId:0}],
        getMainWindowSnapshot:async()=>[{getImageInfoSync:()=>({size,pixelFormat:3}),
          readPixels:async region=>new Uint8Array(region.pixels).set(pixels),release:async()=>{}}]},
      image:{PixelMapFormat:{RGBA_8888:3},createImageSource:()=>({getImageInfo:async()=>({size:{width:1200,height:750}}),
        createPixelMap:async()=>map,release:async()=>{}})},
      util:{Base64Helper:class{decodeSync(){return new Uint8Array(8)}}},encodeFrame:async()=>({data:page})
    });
    const input=new NavigationInput({},signal,42,7);
    const session={next:async()=>page};
    const frame=await captureStrip(session,false,()=>{},'书架',42);
    if(mode==='wrong-id')frame.location.id++;
    const send=()=>input.send(session,'书架',frame,4,[270,300],()=>input.check(),()=>events.push('attempt'));
    const pending=send();if(mode==='cancel')signal.cancel();
    const allowed=['ok','release','revoked'].includes(mode);
    if(allowed)await pending;else await assert.rejects(pending);
    if(allowed){
      assert.equal(queries>=3,true);
      if(mode==='revoked'){revoked=true;assert.throws(()=>input.check())}
      else await send();
    }
    assert.equal(input.close(),mode!=='release');input.close();
    assert.deepEqual(events,['invalid-host','wrong-id'].includes(mode)?[]:
      ['ok','release'].includes(mode)?['grant','attempt','send','attempt','send','revoke']:
      ['dispatch','revoked'].includes(mode)?['grant','attempt','send','revoke']:['grant','revoke'],mode);
  }
});

test('应用中心仅接受用户明确的单个应用名，授权前禁止输入，保留日历和网站入口',async()=>{
  for(const [goal,app,find] of [['从应用中心打开「文件管理」','文件管理',''],['请帮我启动浏览器','浏览器',''],
    ['切换到城市导览','城市导览',''],['打开城市导览，查找参观时间','城市导览','参观时间']]){
    const f=screenFixture([],goal);
    assert.equal(f.task.centerApp,app);assert.equal(f.task.windowSearch,find);
    assert.equal(f.task.windowSteps,find?8:2);assert.equal(f.task.invalidWindow,false);
    assert.equal(f.task.windowImages,find?16:0);
    f.host.flow=()=>assert.fail('missing launch authorization');
    await assert.rejects(f.run(),/Invalid window task/);
    const g=screenFixture([],goal);
    g.host.flow=async(client,plan,check,progress,confirm,sent)=>{
      assert.equal(plan.app,app);assert.equal(plan.find,find);
      for(let i=0;i<(find?8:2);i++)sent();
      assert.throws(sent,/Already dispatched/);
      return {frames:0,tokens:0,text:'已打开'};
    };
    assert.equal((await g.task.run(()=>true,()=>{},undefined,undefined,true)).frames,0);
    assert.deepEqual(g.calls,['close']);assert.equal(g.sent.length,0);
  }
  for (const goal of ['不要打开浏览器','打开城市导览并删除记录','打开终端','打开设置，点击允许','打开日历，输入1234',
    '打开图库，查找验证码','打开城市导览，查找参观时间，再打开浏览器','打开Harness','打开「图库」然后点击设置']){
    assert.equal(screenFixture([],goal).task.centerApp,'',goal);
  }
  assert.equal(screenFixture([],'打开华为官网').task.target,'https://www.huawei.com/cn/');
  assert.equal(screenFixture([],'打开日历').task.target,'系统日历');
});

test('任务栏图标位置可变化，图标缺失、相似或出现多个匹配时停止',()=>{
  const {dockPoint}=load(kit,['src/main/ets/AppCenter'],'dockPoint');
  const width=700,height=62, pixels=new Uint8Array(width*height*4);
  function tile(x) {
    for(let i=-2;i<=2;i++)for(let j=-2;j<=2;j++){
      const k=((31+6*j)*width+x+i*6)*4;
      pixels.set(Math.abs(i*j)===1?[237,213,171,255]:[245,136,24,255],k);
    }
  }
  assert.throws(()=>dockPoint(pixels,width,height),/Dock/);
  tile(323);assert.equal(dockPoint(pixels,width,height),323);
  tile(254);assert.throws(()=>dockPoint(pixels,width,height),/Dock/);
  pixels.fill(0);tile(199);assert.equal(dockPoint(pixels,width,height),199);
  pixels.fill(110);assert.throws(()=>dockPoint(pixels,width,height),/Dock/);
});

test('本机比对整行字形，禁止同名、单字不符、只有文字没有图标的候选',()=>{
  const {findIcon,stableIcon}=load(kit,['src/main/ets/AppCenter'],'findIcon,stableIcon');
  const icon={displayId:0,spot:[170,300,1200,900],pixels:Uint8Array.of(50,255)};
  assert.equal(stableIcon(icon,{...icon,pixels:Uint8Array.of(55,250)}),true);
  assert.equal(stableIcon(icon,{...icon,pixels:Uint8Array.of(60,10)}),false);
  assert.equal(stableIcon(icon,{...icon,displayId:2}),false);
  const w=420,h=340,name={width:48,height:32,ink:new Uint8Array(48*32)};
  const pixels=new Uint8Array(w*h);
  // Synthetic high-contrast strokes with distinct shapes in each 16px cell.
  for(let y=8;y<24;y++)for(let x=0;x<48;x++){
    if((x*17+y*5+x*y)%11<5)name.ink[y*48+x]=255;
  }
  const draw=(cx,icon=true,alter=false)=>{
    if(icon)for(let j=60;j<124;j++)for(let i=-28;i<28;i++)pixels[j*w+cx+i]=Math.abs(i)<8?75:240;
    for(let y=8;y<24;y++)for(let x=0;x<48;x++){
      const v=name.ink[y*48+x];
      pixels[(122+y)*w+cx-24+x]=alter&&x>=32?255-v:v;
    }
  };
  const read=()=>findIcon(pixels,w,h,16,name);
  draw(105);assert.ok(Math.abs(read()[0]-105)<=1);assert.equal(read()[1],92);
  draw(277);assert.throws(read,/Center name/);
  pixels.fill(0);draw(105,true,true);assert.throws(read,/Center name/);
  pixels.fill(0);draw(277);draw(105,false);assert.equal(Math.abs(read()[0]-277)<=1,true);
});

test('应用中心租约必须经系统授权，禁止复用、替换目标、撤权后投递',async()=>{
  for(const mode of ['launch','find','denied','revoked','cancel','fail']){
    const events=[], signal=new RequestSignal();
    let status=mode==='denied'?0:2;
    const {NavigationInput}=load(kit,['src/main/ets/VisualClick'],'NavigationInput',{
      WindowBinding:class{id=9;valid(){return true}close(){}permissionPrompt(){}},
      setTimeout:cb=>setTimeout(cb,0),
      nativeInput:{
        requestCenter(id,find){assert.equal(id,9);assert.equal(find,mode==='find'?1:0);events.push('grant');return 5},
        status:()=>status,revoke:()=>{events.push('release');return 0},
        openCenter(){events.push('dock');return mode==='fail'?1:0},
        chooseCenter(){events.push('icon');return 0},
        bindLaunched(lease,id){assert.equal(id,21);events.push('bind');return 0}
      }
    });
    const input=new NavigationInput({},signal,9,0,mode==='find'?0:undefined);
    const open=()=>input.openCenter(()=>{},async()=>[350,900,1400,930],()=>{});
    const choose=()=>input.chooseCenter([300,300,1400,930],()=>{});
    assert.throws(choose);
    if(['denied','fail'].includes(mode))await assert.rejects(open());
    else {
      await open();await assert.rejects(open());
      if(mode==='revoked')status=0;
      if(mode==='cancel')signal.cancel();
      if(['revoked','cancel'].includes(mode))assert.throws(choose);
      else {
        assert.throws(()=>input.bindLaunched(21));choose();assert.throws(choose);assert.throws(()=>input.bindLaunched(9));
        if(mode==='find')input.bindLaunched(21);
        assert.throws(()=>input.bindLaunched(22));
      }
    }
    input.close();input.close();assert.throws(choose);
    assert.equal(events.filter(e=>e==='release').length,1);
    assert.equal(events.filter(e=>e==='icon').length,['launch','find'].includes(mode)?1:0);
  }
});

test('应用启动回执只接受无遮挡的最前窗口，同尺寸后窗仍禁止参与输入',()=>{
  const {frontRect,candidates}=load(kit,['src/main/ets/VisualClick'],'frontRect,candidates');
  const item=(left,top,width=1100,height=750)=>({windowRect:{left,top,width,height}});
  const dock=item(0,1000,1920,80),first=item(220,100),back=item(120,90),args=[1100,750,1920,1080];
  assert.equal(frontRect([dock,first,back],...args),first.windowRect);
  assert.throws(()=>candidates([dock,first,back],...args),/Covered/);
  for(const windows of [[dock,first,first],[dock,item(220,270)],[dock,item(15,15,650,410),first],[dock]]){
    assert.throws(()=>frontRect(windows,...args));
  }
});

test('原生输入导出覆盖应用中心及原有控件，不再手填方法数量',()=>{
  const fs=require('node:fs'),cpp=fs.readFileSync('kits/harness-computer/src/main/cpp/Input.cpp','utf8');
  assert.match(cpp,/napi_define_properties\(env, exports, sizeof\(methods\) \/ sizeof\(methods\[0\]\), methods\)/);
  for(const name of ['dispatch','requestCenter','openCenter','chooseCenter','bindLaunched','actVisible']){
    assert.ok(cpp.includes('{"'+name+'", nullptr,'));
  }
});

test('应用中心两次辨认同一目标，面板变化、重复窗口和错误窗口均停止，冷启动只能重取图',async()=>{
  for(const mode of ['ok','stale','other','duplicate','covered','missing','cancel']){
    const events=[],d={width:960,height:720,id:0,rotation:0};
    let count=0,captured=0,chosen=false,cancelled=false;
    const dock={windowRect:{left:0,top:656,width:960,height:64}};
    const row=id=>({windowId:id,displayId:0,showing:true,label:'城市导览'});
    const {openApplication}=load(kit,['src/main/ets/AppCenter'],'openApplication',{
      display:{getDefaultDisplaySync:()=>d},
      window:{getAllWindowLayoutInfo:async()=>[dock],getAllMainWindowInfo:async()=>mode==='duplicate'?[row(8),row(9)]:
        !chosen?[row(8)]:mode==='missing'?[]:[row(mode==='other'?9:8)]},
      image:{PixelMapFormat:{RGBA_8888:3},createImageSource:()=>({getImageInfo:async()=>({size:d}),release:async()=>{},
        createPixelMap:async()=>({release:async()=>events.push('release'),readPixels:async({pixels})=>{
          const area=new Uint8Array(pixels);
          for(let i=-2;i<=2;i++)for(let j=-2;j<=2;j++){
            const k=((32+6*j)*960+350+i*6)*4;
            area.set(Math.abs(i*j)===1?[237,213,171,255]:[245,136,24,255],k);
          }
        },readPixelsToBuffer:async buffer=>{
          const raw=new Uint8Array(buffer);
          const set=(x,y,value)=>raw.fill(value,(960*y+x)*4,(960*y+x+1)*4);
          const cx=mode==='stale'&&count===4?420:210;
          for(let j=155;j<219;j++)for(let i=-30;i<30;i++)set(cx+i,j,Math.abs(i)<8?80:245);
          for(let j=8;j<24;j++)for(let i=0;i<48;i++)if((i*17+j*5+i*j)%11<5)set(cx-24+i,217+j,255);
          if(mode==='cancel')cancelled=true;
        }})})},
      util:{Base64Helper:class {decodeSync(){return new Uint8Array(4)}}},
      OffscreenCanvasRenderingContext2D:class {
        measureText(){return {width:96}}fillText(){}
        getImageData(){const data=new Uint8Array(96*64*4);
          for(let j=16;j<48;j++)for(let i=0;i<96;i++)if(((i>>1)*17+(j>>1)*5+(i>>1)*(j>>1))%11<5)data[(96*j+i)*4+3]=255;
          return {data}}
      },RenderingContextSettings:class{},LengthMetricsUnit:{PX:0},
      pause:async()=>{},captureStrip:async(s,b,check,title,host,id,selected)=>{
        assert.equal(id,8);assert.equal(selected,true);
        if(++captured===1||mode==='covered')throw Error('Covered');
        return {location:{id}};
      }
    });
    const run=()=>openApplication({next:async()=>{count++;return page}},90,'城市导览',{
      check(){if(cancelled)throw Error('Cancelled')},
      async openCenter(check,locate,submitted){check();await locate();submitted();events.push('dock')},
      chooseCenter(spot,submitted){chosen=true;submitted();events.push('icon')}
    },false,()=>{},()=>{},()=>events.push('sent'));
    if(mode==='ok'){assert.equal((await run()).frame.location.id,8);assert.equal(captured,2)}
    else await assert.rejects(run(),mode==='duplicate'?/unique/:mode==='cancel'?/Cancelled/:mode==='stale'?/Center changed/:/Center window/);
    assert.equal(events.filter(e=>e==='icon').length,['stale','duplicate','cancel'].includes(mode)?0:1,mode);
    assert.equal(events.filter(e=>e==='release').length,count);
  }
});

test('会话授权只在首次看屏时启动，共享在任务间只检查状态，后续任务重新取图',async()=>{
  const f=displayFixture(),model={imageInput:true};
  let ends=0,closed=0;
  const {DesktopSharing,ScreenTask,screenHost}=load(kit,['src/main/ets/ScreenTask'],'DesktopSharing,ScreenTask,screenHost',{
    RequestSignal,DisplaySession:f.DisplaySession,
    DesktopDriver:class {
      constructor(context,ui,display){this.display=display;assert.equal(display.recover,undefined);display.recover=()=>{throw Error('unexpected fallback')}}
      close(){closed++}
    },
    runDesktop:async(client,goal,signal,driver)=>({text:goal==='skip'?'no screen':await driver.display.next(),frames:1,tokens:0})
  });
  const sharing=new DesktopSharing(()=>ends++);
  const run=async goal=>{
    const signal=new RequestSignal();
    const task=new ScreenTask(model,goal,screenHost({},signal,{},'model'),signal,{sharing});
    const result=await task.run(()=>true,()=>{});
    signal.cancel(); // Workspace disposes the completed task, not the live share.
    return result.text;
  };
  assert.equal(await run('skip'),'no screen');assert.deepEqual(f.calls,[]);assert.equal(sharing.active,false);
  assert.equal(await run('one'),'frame1');assert.equal(sharing.active,true);
  f.tick();f.tick();assert.deepEqual(f.calls,[['start',true],['read','12']]);
  assert.equal(await run('two'),'frame2');assert.equal(closed,3);
  assert.deepEqual(f.calls,[['start',true],['read','12'],['read','12']]);
  sharing.close();sharing.close();
  assert.equal(sharing.active,false);assert.equal(ends,1);
  await assert.rejects(run('three'),/revoked/);
  assert.deepEqual(f.calls.at(-1),['stop',7]);assert.equal(f.calls.length,4);
});

test('持续共享不能并行使用、不能更换模型，空闲期间撤权和换源都会关闭',async()=>{
  for(const stop of ['system','replacement','model','running']){
    const f=displayFixture(),model={},signal=new RequestSignal();
    const {DesktopSharing}=load(kit,['src/main/ets/ScreenTask'],'DesktopSharing',{RequestSignal,DisplaySession:f.DisplaySession});
    let ends=0;
    const grant=new DesktopSharing(()=>ends++);
    const pending=grant.use(model,signal,async display=>({text:await display.next()}));
    await assert.rejects(grant.use(model,new RequestSignal(),async()=>{}),/busy/);
    if(stop==='running'){grant.close();await assert.rejects(pending);assert.ok(signal.isCancelled())}
    else {
      await pending;
      if(stop==='model')await assert.rejects(grant.use({},new RequestSignal(),async()=>{}),/Model changed/);
      else {f.change(stop==='system'?{code:1}:{code:0,surface:'99'});f.tick()}
    }
    assert.equal(ends,1);assert.equal(grant.active,false);
    assert.equal(f.calls.filter(([key])=>key==='stop').length,1);
  }
});

test('打开开关先等系统确认主屏和窗口权限，只建连接，后续任务不重开或重弹',async()=>{
  const f=displayFixture(),model={};
  let windows=0,stops=0;
  const {DesktopSharing}=load(kit,['src/main/ets/ScreenTask'],'DesktopSharing',{
    RequestSignal,DisplaySession:f.DisplaySession,
    authorizeWindows:async(ctx,check)=>{check();windows++}
  });
  const live=new DesktopSharing(()=>stops++);
  f.change({code:0});
  const permission=live.authorize({});
  assert.equal(live.active,false);
  assert.deepEqual(f.calls,[['start',true]]);
  await assert.rejects(live.authorize({}),/busy/);
  assert.equal(windows,0);
  f.change({code:0,surface:'12'});await permission;
  await live.authorize({});f.tick();
  assert.equal(live.active,true);assert.equal(windows,1);
  assert.deepEqual(f.calls,[['start',true]]);
  const signal=new RequestSignal();
  await live.use(model,signal,async session=>{
    assert.equal(session.windowsAuthorized,true);
    assert.equal(await session.next(),'frame1');
    signal.cancel();
    throw Error('task stopped');
  }).then(()=>assert.fail('should throw'),e=>assert.match(e.message,/task stopped/));
  assert.equal(live.active,true);
  await live.use(model,new RequestSignal(),async session=>assert.equal(await session.next(),'frame2'));
  assert.deepEqual(f.calls,[['start',true],['read','12'],['read','12']]);
  live.close();assert.equal(stops,1);assert.deepEqual(f.calls.at(-1),['stop',7]);
});

test('开关授权中止、主屏拒绝或窗口截图拒绝时释放采集源，不产生任何图片',async()=>{
  for(const state of ['cancel','display','window']){
    const f=displayFixture();let ends=0,permissions=0;
    const {DesktopSharing}=load(kit,['src/main/ets/ScreenTask'],'DesktopSharing',{
      RequestSignal,DisplaySession:f.DisplaySession,
      authorizeWindows:async()=>{permissions++;throw Error('Permission')}
    });
    const live=new DesktopSharing(()=>ends++);
    if(state==='cancel')f.change({code:0});
    if(state==='display')f.change({code:101});
    const opening=live.authorize({});
    if(state==='cancel')live.close();
    await assert.rejects(opening);
    assert.equal(live.active,false);assert.equal(ends,1);assert.equal(permissions,state==='window'?1:0);
    assert.deepEqual(f.calls,[['start',true],['stop',7]]);
  }
});
