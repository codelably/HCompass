const {test} = require('node:test');
const assert = require('node:assert/strict');
const {load,RequestSignal} = require('./harness-runtime.cjs');
const computer = (file, exports, imports) => load('harness-computer',['src/main/ets/'+file],exports,imports);
const {runDesktop,localTime} = computer('DesktopAgent','runDesktop,localTime',{setTimeout:fn=>queueMicrotask(fn)});
const goal = '帮我在日历中创建一个日程：提醒我明天早上9点开会。';
const create = {action:'calendar_create',title:'开会',days:1,time:'09:00',remind:0};
const jpeg = 'data:image/jpeg;base64,/9j/';
const noop = ()=>{};

function setup(decisions,overrides={},prompt=goal,options) {
  let reads=0,closed=0;
  const requests=[],events=[],actions=[];
  const signal=new RequestSignal();
  const client={imageInput:true,async stream(request,chunk,cancel){
    assert.equal(cancel,signal);
    assert.equal(request.messages.length,2);
    assert.deepEqual(request.tools,[]);
    const {content,image}=request.messages[1];
    const state=JSON.parse(content);
    assert.equal(state.goal,prompt);
    assert.ok(!content.includes(jpeg));
    requests.push({...state,image});
    const next=decisions.shift();
    assert.ok(next,'unexpected model request');
    return {text:typeof next==='string'?next:JSON.stringify(next),calls:[],totalTokens:7};
  }};
  class DisplaySession {
    close(){closed++}
  }
  class DesktopDriver {
    constructor(context,ui,session,signal,check,progress,submitted){
      this.submit=submitted;
      Object.assign(this,overrides);
    }
    async frame(){return jpeg+(++reads).toString().padStart(4,'0')}
    async detail(frame,region){actions.push(region);return jpeg+'DETA'}
    async event(draft){this.submit();events.push(draft);return '已核对日程'}
    async app(app){this.submit();actions.push(app)}
    async url(url){this.submit();actions.push(url)}
    async pointer(frame,x,y,direction){this.submit();actions.push([frame,x,y,direction])}
    close(){closed++}
  }
  const {ScreenTask,screenHost}=computer('ScreenTask','ScreenTask,screenHost',{DisplaySession,DesktopDriver,runDesktop});
  const task=new ScreenTask(client,prompt,screenHost({},signal,{},'model'),signal,options);
  return {task,run:()=>task.run(()=>true,noop),signal,events,requests,actions,closed:()=>closed};
}

test('电脑使用将原话给模型，本地日期、时长和准点提醒由结构化动作生成，零截图',async()=>{
  const example=setup([create]);
  assert.ok(example.task.modelDriven);
  assert.equal(example.task.target,'');
  assert.equal(example.task.invalidWindow,false);
  const result=await example.run();
  assert.deepEqual(result,{text:'已核对日程',frames:0,tokens:7});
  assert.equal(example.requests[0].image,undefined);
  assert.equal(example.events.length,1);
  const start=new Date(example.requests[0].localTime.replace(' ','T'));
  start.setDate(start.getDate()+1);
  start.setHours(9,0,0,0);
  assert.deepEqual(example.events[0],{title:'开会',start:start.getTime(),end:start.getTime()+3600000,remind:0});
  assert.ok(example.task.dispatched);
  assert.equal(example.closed(),2);
  await assert.rejects(example.run(),/Invalid task/);
});

test('不按目标动词拦截，模型可主动打开未出现在指令中的应用，按回读画面修正后跨窗口操作',async()=>{
  const example=setup([{action:'observe'},{action:'open_app',app:'项目手册'},
    {action:'click',x:200,y:350},{action:'click',x:245,y:301},{action:'scroll',x:240,y:500,direction:'down'},
    {action:'inspect',region:'右侧',note:'目标在右侧'},{action:'done',text:'截止日期为本周五'}],
    {async pointer(frame,x,y,direction){
      if(x===200)throw Error('Changed');
      this.submit();example.actions.push([frame,x,y,direction]);
    }},'帮我核实另一份计划中输入的截止日期');
  const result=await example.run();
  assert.deepEqual(result,{text:'截止日期为本周五',frames:6,tokens:49});
  assert.match(example.requests[3].feedback,/位置已变/);
  assert.equal(example.requests[6].image,jpeg+'DETA');
  assert.deepEqual(example.actions,['项目手册',[jpeg+'0003',245,301,''],[jpeg+'0004',240,500,'down'],'右侧']);
  assert.ok(example.requests[6].history.some(s=>s.includes('目标在右侧')));
});

test('日期冲突、无效日期和时间不触发写入，允许模型按照接口自纠',async()=>{
  const year=new Date().getFullYear()+1;
  const absolute={...create,days:undefined,date:year+'-01-02',time:'13:55',duration:25,remind:15};
  const example=setup([{...absolute,days:0},{...absolute,date:year+'-02-31'},absolute]);
  await example.run();
  assert.equal(example.events.length,1);
  assert.equal(localTime(example.events[0].end),year+'-01-02 14:20');
  assert.equal(example.events[0].remind,15);
  const bad=setup([{...create,time:'09:60'},{...create,days:-1},{...create,time:'13:12',remind:-10}]);
  await assert.rejects(bad.run(),/Agent format/);
  assert.equal(bad.events.length,0);
});

test('视觉输出不能触发日历写入或在局部图上点击，提示模型重新选择',async()=>{
  const example=setup([{action:'observe'},create,{action:'inspect',region:'左上'},
    {action:'click',x:50,y:50},{action:'handoff',text:'请提供具体时间'}]);
  assert.match((await example.run()).text,/需要接管/);
  assert.deepEqual(example.events,[]);
  assert.deepEqual(example.actions,['左上']);
  assert.equal(example.task.dispatched,false);
});

test('只接受可执行的动作参数，无须将用户文本匹配预置网站',async()=>{
  const url='https://docs.example.org/product/notes';
  const example=setup([{action:'open_url',url:'file:///tmp/test'},{action:'open_url',url},
    {action:'click',x:1200,y:10},{action:'done',text:'已看到更新日志'}],{},'浏览一下产品最近的更新日志');
  await example.run();
  assert.deepEqual(example.actions,[url]);
});

test('回读画面未变不连点，系统拒绝或派发结果不明时没有第二次输入',async()=>{
  const click={action:'click',x:412,y:276};
  const same=setup([{action:'observe'},click,click,{action:'handoff',text:'无法核实'}],{async frame(){return jpeg+'AAAA'}});
  await same.run();
  assert.equal(same.actions.length,1);
  assert.match(same.requests[3].feedback,/未重复/);
  for(const reason of ['Dispatch','Denied','Input permission']){
    const example=setup([{action:'observe'},click,click],{async pointer(){throw Error(reason)}});
    await assert.rejects(example.run(),new RegExp(reason));
    assert.equal(example.requests.length,2);
    assert.equal(example.closed(),2);
  }
});

test('取消、调用上限和连续格式错误都能结束任务并关闭资源',async()=>{
  const cancelled=setup([create]);
  cancelled.task.stop();
  await assert.rejects(cancelled.run());
  assert.equal(cancelled.requests.length,0);
  const loop=setup(Array(16).fill({action:'observe'}));
  assert.match((await loop.run()).text,/上限/);
  assert.equal(loop.requests.length,16);
  const malformed=setup(['{','bad','{}']);
  await assert.rejects(malformed.run(),/Agent format/);
  assert.equal(malformed.closed(),2);
});

function appointment({grant=[0,0],mismatch=false,fail=false,stop=false}={}){
  let submitted=0,added=0,queried=0;
  const start=Date.now()+86400000;
  const draft={title:'核对测试',start,end:start+600000,remind:0};
  let saved;
  const calendar={
    async addEvent(event){added++;saved=event;return 42},
    async getEvents(filter){queried++;assert.deepEqual(filter,[42]);if(fail)throw Error('Read');
      return [{...saved,id:mismatch?41:42}];}
  };
  const {addAppointment}=computer('Appointment','addAppointment',{localTime,canIUse:()=>true,
    abilityAccessCtrl:{createAtManager:()=>({requestPermissionsFromUser:async(ctx,perms)=>{
      assert.deepEqual(perms,['ohos.permission.READ_CALENDAR','ohos.permission.WRITE_CALENDAR']);
      return {authResults:grant};
    }})},calendarManager:{getCalendarManager:()=>({getCalendar:async()=>calendar}),EventType:{NORMAL:0},
      EventFilter:{filterById:ids=>ids}}});
  return {run:()=>addAppointment({},draft,()=>{if(stop&&added)throw Error('Cancelled')},()=>{submitted++}),
    stats:()=>[submitted,added,queried],saved:()=>saved};
}

test('日历授权被拒不写入，准点提醒只回读刚写入的 ID，结果不明不重放',async()=>{
  const denied=appointment({grant:[0,-1]});
  assert.match(await denied.run(),/未创建/);
  assert.deepEqual(denied.stats(),[0,0,0]);
  const accepted=appointment();
  assert.match(await accepted.run(),/已设置开始时提醒/);
  assert.deepEqual(accepted.saved().reminderTime,[0]);
  assert.deepEqual(accepted.stats(),[1,1,1]);
  for(const options of [{mismatch:true},{fail:true}]){
    const unknown=appointment(options);
    assert.match(await unknown.run(),/未能核实写入结果/);
    assert.deepEqual(unknown.stats(),[1,1,1]);
  }
  const stopped=appointment({stop:true});
  await assert.rejects(stopped.run(),/Cancelled/);
  assert.deepEqual(stopped.stats(),[1,1,0]);
});

test('本机驱动按模型看到的整屏换算落点，限制在可见窗口内，释放输入授权',async()=>{
  const log=[];
  const location={id:7,rect:{left:40,top:70,width:920,height:800},width:2001,height:1201,stack:'[]',display:1};
  const frame=jpeg+'ABCD';
  const {DesktopDriver}=computer('DesktopDriver','DesktopDriver',{
    AppointmentBook:class {},authorizeWindows:async()=>log.push('grant'),
    window:{findWindow:()=>({getWindowProperties:()=>({id:6})})},
    discoverWindows:async(session,host,check,displayed)=>{
      assert.equal(displayed,frame);assert.equal(host,6);
      return {windows:[{title:'资料',location}]};
    },
    captureStrip:async(session,browser,check,title,host,id,selected,overview)=>{
      assert.equal(overview.data,frame);assert.equal(id,7);return {location};
    },
    NavigationInput:class {
      constructor(ui,signal,host,target){assert.equal(target,7)}
      async send(session,title,source,kind,point,check,submitted){
        check();submitted();log.push([title,kind,point]);
      }
      close(){log.push('release');return true}
    }
  });
  const driver=new DesktopDriver({},{getWindowName:()=>'host'},{},new RequestSignal(),noop,noop,noop);
  await assert.rejects(driver.pointer(frame,200,57,''),/Outside/);
  await assert.rejects(driver.pointer(frame,480,100,''),/Outside/);
  await driver.pointer(frame,20,59,'');
  await driver.pointer(frame,465,84,'');
  await driver.pointer(frame,20,59,'drag',undefined,1000,0);
  await driver.pointer(frame,200,300,'');
  await driver.pointer(frame,200,300,'down');
  driver.close();
  assert.deepEqual(log,['grant',['资料',3,[40,71]],['资料',3,[930,101]],['资料',10,[40,71,2000,0]],
    ['资料',3,[400,360]],['资料',4,[400,360]],'release']);
});

test('首次打开系统应用前建立主屏会话，未获得共享时不打开，启动前画面不发给模型',async()=>{
  const log=[];
  const {DesktopDriver}=computer('DesktopDriver','DesktopDriver',{AppointmentBook:class {}});
  const driver=new DesktopDriver({startAbility:async want=>log.push(want.bundleName||want.uri)}, {},
    {next:async()=>{log.push('share');return jpeg+'PRIV'}},new RequestSignal(),noop,noop,()=>log.push('submit'));
  await driver.app('日历');
  await driver.url('https://example.org/');
  assert.deepEqual(log,['share','submit','com.huawei.hmos.calendar','submit','https://example.org/']);
  const denied=new DesktopDriver({startAbility:async()=>log.push('blocked')},{},
    {next:async()=>{throw Error('Denied')}},new RequestSignal(),noop,noop,()=>log.push('blocked'));
  await assert.rejects(denied.app('日历'),/Denied/);
  assert.ok(!log.includes('blocked'));
});

const lookup={action:'calendar_lookup',days:1,time:'09:00'};
const cancel={action:'calendar_cancel',index:1};
const tomorrow=new Date();tomorrow.setDate(tomorrow.getDate()+1);tomorrow.setHours(9,0,0,0);
const meeting={title:'开会',start:tomorrow.getTime(),end:tomorrow.getTime()+3600000,remind:0};
const previous={goal,result:'已创建并核对日程「开会」'+localTime(meeting.start)};

test('按上一轮结果理解改期和取消，只发送匹配摘要，不接受模型生成的系统 ID',async()=>{
  for(const change of [cancel,{action:'calendar_update',index:1,time:'10:00'}]){
    const calls=[];
    const e=setup([lookup,{...change,id:44},change],{
      async lookup(from,to){assert.deepEqual([from,to],[meeting.start,meeting.start+60000]);return [{...meeting,id:924777}]},
      async change(index,draft){this.submit();calls.push([index,draft]);return '已核对'}
    },change===cancel?'把日程取消。':'改到明早十点。',{previous,review:async(title,detail)=>{
      assert.match(detail,/开会/);return true
    }});
    const result=await e.run();
    assert.deepEqual(e.requests[0].previous,previous);
    assert.ok(!JSON.stringify(e.requests).includes('924777'));
    assert.equal(calls.length,1);
    assert.equal(calls[0][0],0);
    if(change===cancel) assert.equal(calls[0][1],undefined);
    else assert.equal(calls[0][1].start,meeting.start+3600000);
    assert.equal(result.frames,0);
    assert.equal(result.text,'已核对');
  }
});

test('目标不唯一可要求澄清，宿主没有核对入口或用户拒绝时不派发，不改走屏幕',async()=>{
  const driver={async lookup(){return [meeting,{...meeting,title:'电话会'}]},async change(){assert.fail('must not write')}};
  const unclear=setup([lookup,{action:'clarify',text:'要取消开会还是电话会？'}],driver,'取消九点的会');
  assert.equal((await unclear.run()).text,'要取消开会还是电话会？');
  assert.equal(unclear.requests[1].events.length,2);
  for(const options of [{},{review:async()=>false}]){
    const e=setup([lookup,cancel],driver,'取消明天九点的开会',options);
    assert.match((await e.run()).text,/未确认/);
    assert.equal(e.task.dispatched,false);
    assert.equal(e.requests.length,2);
  }
});

test('系统接口无可用结果时允许模型改用 UI，用户拒绝或已派发未核实时不执行第二次写入',async()=>{
  for(const first of [lookup,create]){
    const e=setup([first,{action:'open_app',app:'日历'},{action:'done',text:'日历已显示'}],{
      async lookup(){return []},async event(){throw Error('Calendar unavailable')}
    });
    assert.equal((await e.run()).frames,1);
    assert.equal(e.requests[1].calendarUnavailable,true);
    assert.deepEqual(e.actions,['日历']);
  }
  const denied=setup([lookup],{async lookup(){throw Error('Permission')}});
  await assert.rejects(denied.run(),/Permission/);
  const unknown=setup([create],{async event(){this.submit();return '未核实'}});
  assert.equal((await unknown.run()).text,'未核实');
  assert.equal(unknown.requests.length,1);
});

test('真实日历适配器保留时长、提醒和附加字段，防止使用过时或重放的引用',async()=>{
  function mock(){
    let row={id:123,title:'开会',type:0,startTime:meeting.start,endTime:meeting.end,description:'备注',reminderTime:[0]};
    const calls=[];
    const cal={
      async getEvents(filter){
        if(filter.start!==undefined)assert.ok(filter.start<row.startTime&&filter.end>row.endTime);
        else assert.deepEqual(filter.ids,[123]);
        return row?[structuredClone(row)]:[];
      },
      async deleteEvent(id){assert.equal(id,123);calls.push('delete');row=undefined},
      async updateEvent(entry){calls.push('move');row=entry}
    };
    const {AppointmentBook}=computer('Appointment','AppointmentBook',{localTime,canIUse:()=>true,
      abilityAccessCtrl:{createAtManager:()=>({requestPermissionsFromUser:async()=>({authResults:[0,0]})})},
      calendarManager:{getCalendarManager:()=>({getCalendar:async()=>cal}),EventType:{NORMAL:0},
        EventFilter:{filterById:ids=>({ids}),filterByTime:(start,end)=>({start,end})}}});
    const book=new AppointmentBook();
    const select=()=>book.lookup({},meeting.start,meeting.start+60000,noop);
    return {book,select,row:()=>row,calls};
  }
  const e=mock();
  assert.deepEqual(await e.select(),[meeting]);
  assert.match(await e.book.change(0,{title:'开会',start:meeting.end,end:meeting.end+3600000},noop,noop),/修改并核对/);
  assert.equal(e.row().description,'备注');
  assert.deepEqual(e.row().reminderTime,[0]);
  await assert.rejects(e.book.change(0,undefined,noop,noop),/Invalid appointment/);
  const stale=mock();await stale.select();stale.row().title='已调整';
  assert.match(await stale.book.change(0,undefined,noop,noop),/已变化/);
  assert.deepEqual(stale.calls,[]);
  const recurring=mock(); recurring.row().recurrenceRule={frequency:1};assert.deepEqual(await recurring.select(),[]);
  const removed=mock();await removed.select();
  assert.match(await removed.book.change(0,undefined,noop,noop),/已取消并核对/);
  assert.deepEqual(removed.calls,['delete']);
});

test('无业务接口的操作先观察、填写、核对变更再读取结果，提交后不重复',async()=>{
  const filled=[],reviewed=[];
  const fill={action:'fill',x:260,y:460,text:'23'};
  const commit={action:'commit',x:260,y:560,text:'保存人数'};
  const e=setup([{action:'observe'},{...fill,text:'23\n'},fill,commit,commit,{action:'done',text:'已登记23人'}],{
    async pointer(frame,x,y,direction,value){this.submit();filled.push([x,y,value])}
  },'登记23人并保存',{review:async(title,detail)=>{reviewed.push(detail);return true}});
  assert.equal((await e.run()).text,'已登记23人');
  assert.deepEqual(filled,[[260,460,'23'],[260,560,undefined]]);
  assert.equal(reviewed.length,2);
  assert.match(reviewed[0],/23/);assert.match(reviewed[1],/保存人数/);
  assert.equal(e.requests.at(-1).submitted,true);
});

test('只有原始共享仍有效且连续取不到新帧才允许恢复，撤销后不能发送迟到的图像',async()=>{
  for(const revoked of [false,true]){
    const signal=new RequestSignal();let attempts=0,recoveries=0;
    const {DisplaySession}=computer('DisplaySession','DisplaySession',{computerAvailable:()=>true,
      nativeWindow:{start:()=>5,read:()=>({code:0,surface:'16'}),stop:noop},
      image:{createPixelMapFromSurface:async()=>{attempts++;return undefined}},
      setInterval:()=>2,clearInterval:noop,setTimeout:fn=>queueMicrotask(fn)});
    const session=new DisplaySession(signal);
    session.recover=async()=>{recoveries++;if(revoked)signal.cancel();return 'window only'};
    if(revoked)await assert.rejects(session.next(),/unavailable/);
    else {assert.equal(await session.next(),'window only');assert.equal(session.partial,true);}
    assert.equal(recoveries,1);
    assert.ok(attempts>=5);
    session.close();
  }
});

test('备用画面保持主屏坐标，排除宿主、隐藏、跨屏、被遮挡和尺寸冲突的窗口',async()=>{
  for(const mode of ['visible','covered','ambiguous','change']){
    let reads=0,layoutCalls=0;
    const rect={left:10,top:20,width:480,height:400};
    const items=[rect];
    if(mode==='covered')items.unshift({left:15,top:20,width:50,height:40});
    if(mode==='ambiguous')items.push({...rect,left:510});
    const main={displayId:1,windowId:17,showing:true,label:'测试'};
    const {visibleDesktop}=computer('VisualClick','visibleDesktop',{
      display:{getDefaultDisplaySync:()=>({id:1,width:1000,height:450,rotation:0})},
      window:{getAllWindowLayoutInfo:async()=>{
        if(++layoutCalls>1&&mode==='change')items[0]={...rect,left:20};
        return items.map(windowRect=>({windowRect}));
      },getAllMainWindowInfo:async()=>[main,{...main,windowId:88},{...main,displayId:2},{...main,showing:false}],
      getMainWindowSnapshot:async ids=>{
        assert.deepEqual(ids,[17]);reads++;
        return [{getImageInfoSync:()=>({size:rect,pixelFormat:1}),readPixelsToBuffer:async b=>new Uint8Array(b).fill(123),release:noop}];
      }},
      image:{PixelMapFormat:{RGBA_8888:1,BGRA_8888:2},createPixelMap:async b=>new Uint8Array(b)},
      encodeFrame:async map=>({data:[map[0],map[(20*1000+10)*4],map[(20*1000+490)*4]]})
    });
    if(mode==='visible'){
      let areas;
      assert.deepEqual(await visibleDesktop(88,noop,value=>{areas=value}),[0,123,0]);
      assert.deepEqual(areas,[{side:'左侧',left:10,top:44,right:490,bottom:934}]);
    }
    else await assert.rejects(visibleDesktop(88,noop),/No visible windows|Changed/);
    assert.equal(reads,1);
  }
});

test('中文网页搜索只发送用户给出的词，回读页面后作答，丢帧时允许模型重新规划',async()=>{
  let n=0;
  const e=setup([{action:'observe'},{action:'search_web',query:'开源鸿蒙 & ArkUI'},
    {action:'wait'},{action:'done',text:'官网标题和仓库来自结果页'}],{
    async frame(){if(!n++)throw Error('No visible windows');return jpeg+'AAAA'}
  },'帮我搜索开源鸿蒙 & ArkUI');
  assert.equal((await e.run()).text,'官网标题和仓库来自结果页');
  assert.match(e.requests[1].feedback,/可见/);
  assert.equal(e.requests[1].image,undefined);
  assert.deepEqual(e.actions,['https://cn.bing.com/search?q='+encodeURIComponent('开源鸿蒙 & ArkUI')]);
  assert.equal(e.requests.at(-1).image,jpeg+'AAAA');
  const lost=setup([{action:'observe'},{action:'observe'},{action:'observe'}],{
    async frame(){throw Error('No visible windows')}
  });
  assert.match((await lost.run()).text,/未能.*核实/);
});

test('模型不能通过搜索或 URL 附带其他查询内容，缺少核对或拒绝后不访问',async()=>{
  for(const decision of [{action:'search_web',query:'上一轮私人信息'},{action:'open_url',url:'https://example.com/?q=info'}]){
    let reviews=0;
    const e=setup([{action:'observe'},decision],{},'查找公开资料',{review:async()=>{reviews++;return false}});
    assert.match((await e.run()).text,/未确认/);
    assert.equal(reviews,1);
    assert.deepEqual(e.actions,[]);
  }
  const bad=setup([{action:'search_web',query:'鸿蒙',url:'https://example.com'},{action:'clarify',text:'请确认'}]);
  await bad.run();
  assert.deepEqual(bad.actions,[]);
});

test('只允许受控的系统应用启动标识，未知应用继续走应用中心',async()=>{
  const names=[];
  const {DesktopDriver}=computer('DesktopDriver','DesktopDriver',{AppointmentBook:class {},authorizeWindows:async()=>{throw Error('center')}});
  const driver=new DesktopDriver({startAbility:async want=>{assert.equal(want.abilityName,'MainAbility');names.push(want.bundleName)}}, {},
    {next:async()=>jpeg+'PRIV'},new RequestSignal(),noop,noop,noop);
  await driver.app('浏览器');await driver.app('文件管理');
  await assert.rejects(driver.app('com.unknown.app'),/center/);
  assert.deepEqual(names,['com.huawei.hmos.browser','com.huawei.hmos.filemanager']);
});

test('授权历史只取最近三条文字，按时间排序，不携带截图、目录或文件标识',async()=>{
  const older=[0,1,2].map(n=>({goal:'查资料'+n,result:'内容'+n,uri:'secret',data:'private'}));
  const e=setup([{action:'clarify',text:'需要日期'}],{},'其中第二项呢？',{previous,earlier:older});
  await e.run();
  assert.deepEqual(e.requests[0].earlier,[{goal:'查资料1',result:'内容1'},{goal:'查资料2',result:'内容2'}]);
  assert.deepEqual(e.requests[0].previous,previous);
  assert.doesNotMatch(JSON.stringify(e.requests[0]),/private|secret/);
});

test('模型发起单文件写入，不接受路径、二进制、脚本、任意附加参数或无宿主核对的请求',async()=>{
  const create={action:'file_create',name:'行程.txt',text:'开会\n地点 A'};
  for(const bad of [{name:'../a.txt'},{name:'a\\b.txt'},{name:'a.js'},{name:'.hidden.txt'},
    {name:'a.\u202etxt'},{text:'a\x00b'},{text:'a'.repeat(801)},{before:'x'},{path:'/etc'},{action:'file_replace'}]){
    const e=setup([{...create,...bad},{action:'clarify',text:'请核实'}],{document:async()=>assert.fail()},'记录开会',{review:async()=>true});
    assert.equal((await e.run()).text,'请核实');
  }
  const missing=setup([create],{document:async()=>assert.fail()});
  assert.match((await missing.run()).text,/未写入/);
  const s=setup([{action:'search_web',query:'OpenHarmony'},create],{async document(edit,review){
    assert.deepEqual(edit,{mode:'create',name:create.name,text:create.text,before:undefined,source:undefined,second:undefined});
    assert.ok(await review('新建','/仅本地/行程.txt','确认写入'));this.submit();return '已新建并核对';
  }},'搜索OpenHarmony并将结果记到行程.txt',{review:async(title,details)=>details.includes('/仅本地/')});
  assert.equal((await s.run()).text,'已新建并核对');
  assert.equal(s.requests.length,2);
  assert.ok(!JSON.stringify(s.requests).includes('仅本地'));
});

function documentHost(source,mode='ok'){
  const log=[];
  const bytes=new TextEncoder().encode(source);
  const folder={isDirectory:()=>true,ino:35n};
  const {editDocument}=computer('DesktopFile','editDocument',{
    util:{TextEncoder:class {encodeInto(s){return new TextEncoder().encode(s)}},
      TextDecoder:{create:(encoding,opts)=>({decodeToString:b=>new TextDecoder(encoding,opts).decode(b)})}},
    canIUse:()=>mode!=='unsupported',picker:{DocumentSelectMode:{FOLDER:1},DocumentViewPicker:class {async select(){return mode==='cancel'?[]:['/test']}}},
    fileUri:{FileUri:class {path='/test'}},
    fileIo:{lstatSync:()=>folder,openSync:path=>({fd:path==='/test'?1:2}),closeSync:f=>log.push('close'+f.fd),
      OpenMode:{},statSync:fd=>fd===1?{ino:mode==='moved'?56n:35n}:{size:bytes.length,isFile:()=>true},
      readSync:(fd,buf)=>{new Uint8Array(buf).set(bytes);return bytes.length}},
    nativeWindow:{writeDocument:(fd,name,create,before,after)=>{
      const decode=buf=>new TextDecoder().decode(buf);
      assert.equal(fd,1);assert.equal(name,'记录.md');assert.equal(decode(before),create?'':source);
      log.push(decode(after));return typeof mode==='number'?mode:0;
    }}
  });
  return {log,run:(edit)=>editDocument({},{name:'记录.md',...edit},noop,()=>log.push('submitted'),
    async(title,detail)=>{log.push('review');assert.match(detail,/写入后全文/);return mode!=='deny'})};
}

test('原文只在本机用于对比和预览，修改后回读，替换须唯一，追加保持原有空白',async()=>{
  const edit={mode:'replace',before:'09:00',text:'10:30'};
  const a=documentHost('明早 09:00 见');
  assert.match(await a.run(edit),/回读/);
  assert.deepEqual(a.log,['close2','review','submitted','明早 10:30 见','close1']);
  const b=documentHost('第一行');
  await b.run({mode:'append',text:'\n  第二行'});
  assert.ok(b.log.includes('第一行\n  第二行'));
  for(const src of ['09:00 和 09:00','14:00']){
    const host=documentHost(src);
    assert.match(await host.run(edit),/唯一/);assert.deepEqual(host.log,['close2','close1']);
  }
  for(const mode of ['cancel','moved','deny','unsupported']){
    const host=documentHost('09:00',mode);
    await host.run(edit);assert.ok(!host.log.includes('submitted'));
  }
  for(const [code,label] of [[1,/未覆盖/],[2,/未写入/],[3,/权限/],[4,/恢复成功/],[5,/无法核实/]]){
    const host=documentHost('',code);
    assert.match(await host.run({mode:'create',text:'你好'}),label);
    assert.equal(host.log.filter(x=>x==='submitted').length,1);
  }
});

test('主屏在窗口回退之后恢复送帧时，自动回到整屏且不缓存旧帧',async()=>{
  let ok=false,windows=0;
  const {DisplaySession}=computer('DisplaySession','DisplaySession',{computerAvailable:()=>true,
    nativeWindow:{start:()=>5,read:()=>({code:0,surface:'16'}),stop:noop},encodeFrame:async()=>({data:'fresh'}),
    image:{createPixelMapFromSurface:async()=>ok?{}:undefined},
    setInterval:()=>2,clearInterval:noop,setTimeout:fn=>queueMicrotask(fn)});
  const session=new DisplaySession(new RequestSignal());
  session.recover=async()=>{windows++;return 'partial'};
  assert.equal(await session.next(),'partial');ok=true;
  assert.equal(await session.next(),'fresh');assert.equal(session.partial,false);assert.equal(windows,1);
  session.close();
});

test('大屏保留原尺寸供模型核对细字，仅当图像超限才按原比例缩小',async()=>{
  for(const fail of ['', 'Frame exceeds 1 MiB','Other error']){
    const rect={width:1900,height:1200,left:0,top:0};
    const main={displayId:1,windowId:17,showing:true,label:'浏览器'};
    let attempts=0,scales=0;
    const {visibleDesktop}=computer('VisualClick','visibleDesktop',{
      display:{getDefaultDisplaySync:()=>({id:1,width:1900,height:1200,rotation:0})},
      window:{getAllWindowLayoutInfo:async()=>[{windowRect:rect}],getAllMainWindowInfo:async()=>[main],
        getMainWindowSnapshot:async()=>[{getImageInfoSync:()=>({size:rect,pixelFormat:1}),
          readPixelsToBuffer:noop,release:noop}]},
      image:{PixelMapFormat:{RGBA_8888:1},createPixelMap:async()=>({scale:async(w,h)=>{
        assert.equal(w,0.5);assert.equal(h,0.5);scales++;
      }})},
      encodeFrame:async()=>{if(++attempts===1&&fail)throw Error(fail);return {data:'valid'}}
    });
    if(fail==='Other error')await assert.rejects(visibleDesktop(88,noop),/Other error/);
    else assert.equal(await visibleDesktop(88,noop),'valid');
    assert.equal(scales,fail==='Frame exceeds 1 MiB'?1:0);
  }
});

test('备用画面只披露有效区域，不携带窗口标识，切回主屏后清除位置提示',async()=>{
  const areas=[{side:'左侧',left:25,top:80,right:490,bottom:820}];
  let n=0;
  const e=setup([{action:'observe'},{action:'inspect',region:'右下'},{action:'inspect',region:'左侧'},{action:'observe'},{action:'done',text:'页面已核对'}],
    {visibleAreas:areas,async frame(){this.partial=++n===1;return jpeg+'AAAA'}},'核对搜索结果');
  await e.run();
  assert.equal(e.requests[0].visibleAreas,undefined);
  assert.deepEqual(e.requests[1].visibleAreas,areas);
  assert.deepEqual(e.requests[2].visibleAreas,areas);
  assert.match(e.requests[2].feedback,/未裁剪/);
  assert.deepEqual(e.actions,['左侧']);
  assert.ok(e.requests[3].history.includes('已放大左侧'));
  assert.equal(e.requests[4].visibleAreas,undefined);
});

test('网页结果允许换行和项目列表，续问时保留原排版，其他控制字符不接受',async()=>{
  const result='1. 标题 A\n2. 标题 B';
  const e=setup([{action:'observe'},{action:'done',text:result}],{},'返回两个标题');
  assert.equal((await e.run()).text,result);assert.equal(e.requests.length,2);
  const b=setup([{action:'observe'},{action:'done',text:'异常\u0000'},{action:'done',text:'B'}],{},'第二个呢',{previous:{goal:'返回两个标题',result}});
  assert.equal((await b.run()).text,'B');
  assert.equal(b.requests[0].previous.result,result);
});

test('窗口遮挡时只显示可见片段，排除已知工作台尺寸且拒绝不确定的外部同尺寸窗口',async()=>{
  const {desktopRect,exposedParts}=computer('VisualClick','desktopRect,exposedParts');
  const target={left:30,top:40,width:800,height:540},host={left:430,top:40,width:800,height:540};
  const layout=[host,target].map(windowRect=>({windowRect}));
  assert.equal(desktopRect(layout,host,800,540,1500,600),target);
  assert.deepEqual(exposedParts(layout,target,target),[{left:30,top:40,width:400,height:540}]);
  assert.deepEqual(exposedParts(layout.slice().reverse(),target,target),[target]);
  assert.throws(()=>desktopRect([...layout,{windowRect:{...target,left:100}}],host,800,540,1500,600),/Ambiguous/);
  assert.throws(()=>exposedParts([{windowRect:{...target,width:820}},...layout],target,target),/Covered/);
  assert.throws(()=>desktopRect(layout,{...host,left:500},800,540,1500,600),/Ambiguous/);
});

test('遮挡时保留每个可见片段及屏幕内的边缘，既不点击遮挡物下面，也不丢弃细条',()=>{
  const {onScreen,exposedParts}=computer('VisualClick','onScreen,exposedParts');
  const {containsPoint}=computer('DesktopDriver','containsPoint');
  const rect={left:-3,top:-4,width:29,height:16};
  const blocker={left:1,top:1,width:20,height:6};
  const side={left:3,top:6,width:1,height:6};
  const layout=[blocker,side,rect].map(windowRect=>({windowRect}));
  const exposed=exposedParts(layout,rect,onScreen(rect,24,11));
  const item={location:{rect,exposed}};
  for(let y=-4;y<13;y++)for(let x=-3;x<28;x++){
    const want=x>=0&&x<24&&y>=0&&y<11&&!(x>=1&&x<21&&y>=1&&y<7)&&!(x===3&&y>=6);
    assert.equal(containsPoint(item,x,y),want,JSON.stringify([x,y]));
    assert.equal(exposed.filter(r=>x>=r.left&&x<r.left+r.width&&y>=r.top&&y<r.top+r.height).length,+want);
  }
});

test('模型拖开遮挡窗口后用新画面普通点击，复核窗口消失且不泄露系统 ID',async()=>{
  const moves=[];
  const drag={action:'drag',x:100,y:0,endX:1000,endY:990};
  const s=setup([{action:'observe'},drag,{action:'click',x:998,y:2},{action:'done',text:'目标窗口已消失'}],{
    async pointer(...args){moves.push(args);this.submit()},
    async windowResult(){return moves.length===2?'窗口已不在系统主窗口列表中':''}
  },'移开遮挡，关闭目标窗口');
  assert.equal((await s.run()).text,'目标窗口已消失');
  assert.deepEqual(moves,[[jpeg+'0001',100,0,'drag',undefined,1000,990],[jpeg+'0002',998,2,'',undefined,undefined,undefined]]);
  assert.match(s.requests[2].history[0],/drag.*1000,990/);
  assert.match(s.requests[3].feedback,/窗口已不在/);
  assert.equal(s.requests[3].image,jpeg+'0003');
});

test('拖动拒绝非法终点、局部图、任意窗口 ID 和相同起终点',async()=>{
  const drag={action:'drag',x:0,y:0,endX:1,endY:2};
  for(const bad of [{x:-1},{y:1.5},{endX:1001},{endY:undefined},{endX:0,endY:0},{id:1},{direction:'up'},{text:'x'}]){
    const s=setup([{action:'observe'},{...drag,...bad},{action:'clarify',text:'重新定位'}]);
    assert.equal((await s.run()).text,'重新定位');
    assert.deepEqual(s.actions,[]);
  }
  const s=setup([{action:'observe'},{action:'inspect',region:'右上'},drag,{action:'clarify',text:'重新定位'}]);
  await s.run();assert.deepEqual(s.actions,['右上']);
});

test('未命中时可按新画面改动坐标，相同失败不循环，最后一个窗口消失后不尝试重开',async()=>{
  const click={action:'click',x:88,y:0};
  const first=setup([{action:'observe'},click,click],{async pointer(){throw Error('Outside')}});
  assert.match((await first.run()).text,/停止重复/);
  assert.match(first.requests[2].feedback,/拖动/);
  let n=0;
  const status='刚操作的窗口已不在系统主窗口列表中';
  const last=setup([{action:'observe'},click,{...click,y:2},{action:'done',text:status}],{
    async pointer(f,x,y){if(!y)throw Error('Outside');this.submit()},
    async windowResult(){return status},
    async frame(){if(++n===3)throw Error('No visible windows');return jpeg+'AAAA'}
  });
  assert.ok((await last.run()).text.includes(status));
  assert.equal(last.requests.length,4);
  assert.equal(last.requests[3].image,undefined);
  assert.ok(last.requests[3].feedback.includes(status));
});

test('点击回执区分仍显示、隐藏和窗口消失，拖动反馈区分是否改变布局',async()=>{
  const rect={left:11,top:22,width:850,height:550};
  const list=[{windowId:123,showing:true}],layout=[{windowRect:rect}];
  const {DesktopDriver}=computer('DesktopDriver','DesktopDriver',{AppointmentBook:class {},
    window:{getAllMainWindowInfo:async()=>list,getAllWindowLayoutInfo:async()=>layout}});
  const driver=new DesktopDriver({},{},{},new RequestSignal(),noop,noop,noop);
  const verify=async drag=>{
    driver.lastTarget={location:{id:123,display:0,rect}};
    driver.dragged=drag;
    const result=await driver.windowResult();
    assert.equal(await driver.windowResult(),'');
    assert.doesNotMatch(result,/123/);
    return result;
  };
  assert.match(await verify(false),/仍报告.*可见/);
  assert.match(await verify(true),/原位置/);
  layout[0].windowRect={...rect,width:900};
  assert.match(await verify(true),/布局已变化/);
  list[0].showing=false;
  assert.match(await verify(false),/未显示/);
  list.length=0;
  assert.match(await verify(false),/不在系统主窗口列表/);
});

test('没有下一帧时模型仍能按回执继续下一个目标，不以窗口消失结束整个任务',async()=>{
  const status='窗口已不在系统主窗口列表中';
  let reads=0;
  const s=setup([{action:'observe'},{action:'click',x:99,y:37},{action:'open_app',app:'文件管理'},
    {action:'done',text:'已切换到文件管理'}],{
    async frame(){if(++reads===2)throw Error('No visible windows');return jpeg+'AAAA'},
    async windowResult(){return status}
  },'关掉日历，再打开文件管理');
  assert.equal((await s.run()).text,'已切换到文件管理');
  assert.ok(s.requests[2].feedback.includes(status));
  assert.deepEqual(s.actions,[[jpeg+'AAAA',99,37,''],'文件管理']);
});

test('覆盖所有目标时仅传工作台位置，可请求移开再看图，禁止用任意句柄控制其他窗口',async()=>{
  let n=0;
  const workbench={side:'工作台',left:88,top:130,right:588,bottom:989},moved=[];
  const drag={action:'drag',from:'workbench',endX:520,endY:100};
  const s=setup([{action:'observe'},drag,{action:'done',text:'已移开'}],{
    workbench,async moveWorkbench(x,y){moved.push([x,y]);this.submit()},
    async frame(){if(!n++)throw Error('No visible windows');return jpeg+'BBBB'}
  },'工作台挡住资料了，移开');
  assert.equal((await s.run()).text,'已移开');
  assert.deepEqual(s.requests[1].workbench,workbench);
  assert.equal(s.requests[1].image,undefined);
  assert.deepEqual(moved,[[520,100]]);
  assert.equal(s.requests[2].image,jpeg+'BBBB');
  for(const bad of [{from:'other'},{x:123,y:365},{endX:-5},{windowId:88}]){
    const s=setup([{action:'observe'},{...drag,...bad},{action:'clarify',text:'请确认'}],
      {workbench,async moveWorkbench(){assert.fail()}});
    await s.run();assert.deepEqual(s.actions,[]);
  }
});

test('工作台移动使用自己的窗口且须匹配原画面，取消或失效后不能再移动',async()=>{
  const moves=[],props={windowRect:{left:50,top:40,width:800,height:400},displayId:0};
  const {DesktopDriver}=computer('DesktopDriver','DesktopDriver',{
    AppointmentBook:class {},display:{getDefaultDisplaySync:()=>({id:0,width:2000,height:1000})},
    window:{findWindow:()=>({getWindowProperties:()=>props,moveWindowTo:async(...xy)=>moves.push(xy)})}
  });
  const session={next:async()=>jpeg+'AAAA',active:true};
  const driver=new DesktopDriver({},{getWindowName:()=>'host'},session,new RequestSignal(),noop,noop,noop);
  assert.equal(driver.workbench,undefined);
  await driver.frame();
  assert.deepEqual(driver.workbench,{side:'工作台',left:25,top:40,right:425,bottom:440});
  await driver.moveWorkbench(999,200);
  assert.deepEqual(moves,[[1200,200]]);
  props.windowRect={...props.windowRect,left:1200,top:200};
  await assert.rejects(driver.moveWorkbench(0,0),/Changed/);
  await driver.frame();
  session.active=false;
  await assert.rejects(driver.moveWorkbench(0,0),/Changed/);
  assert.equal(moves.length,1);
});

test('远处动态内容不妨碍操作，标题栏落点变化必须重新定位',()=>{
  const {samePoint}=computer('VisualClick','samePoint');
  const location={rect:{left:50,top:40,width:160,height:100},width:250,height:140};
  for(const scale of [1,2]){
    const width=160/scale,height=100/scale;
    const a={width,height,location,pixels:new Uint8Array(width*height*4)};
    const b={...a,pixels:a.pixels.slice()};
    b.pixels[0]=255;
    assert.equal(samePoint(a,b,[209,40]),true);
    b.pixels[4*(width-1)]=255;
    assert.equal(samePoint(a,b,[209,40]),false);
    assert.equal(samePoint(a,b,[210,40]),false);
  }
});

test('备用画面不会泄露被遮挡的原始窗口像素',async()=>{
  const host={left:320,top:0,width:480,height:400},target={left:0,top:0,width:480,height:400};
  const layout=[host,target].map(windowRect=>({windowRect}));
  const {visibleDesktop}=computer('VisualClick','visibleDesktop',{
    display:{getDefaultDisplaySync:()=>({id:1,width:800,height:400,rotation:0})},
    window:{getAllWindowLayoutInfo:async()=>layout,getAllMainWindowInfo:async()=>[{windowId:23,displayId:1,showing:true}],
      getMainWindowSnapshot:async()=>[{getImageInfoSync:()=>({size:target,pixelFormat:1}),readPixelsToBuffer:b=>new Uint8Array(b).fill(111),release:noop}]},
    image:{PixelMapFormat:{RGBA_8888:1},createPixelMap:async b=>new Uint8Array(b)},
    encodeFrame:async p=>({data:[p[4*319],p[4*320],p[(800*399+319)*4],p[(800*399+324)*4]]})
  });
  assert.deepEqual(await visibleDesktop(20,noop,noop,host),[111,0,111,0]);
});

test('中文填写和站内回车分两次核对，回车复用上次落点，不能传入按键或重复提交',async()=>{
  const calls=[],reviews=[];
  const fill={action:'fill',x:245,y:390,text:'鸿蒙社区'},enter={action:'submit_search'};
  const e=setup([{action:'observe'},enter,fill,enter,enter,{action:'done',text:'找到了案例'}],
    {pointer:async(frame,x,y,op,text)=>calls.push([x,y,op,text])},'请在网页里搜索鸿蒙社区',
    {review:async(title,detail)=>{reviews.push(detail);return true}});
  await e.run();
  assert.deepEqual(calls,[[245,390,'','鸿蒙社区'],[245,390,'enter',undefined]]);
  assert.match(reviews[0],/空剪贴板/);assert.match(reviews[1],/搜索词/);
  const deny=setup([{action:'observe'},fill,enter],{},'搜资料',{review:async t=>!t.includes('回车')});
  assert.match((await deny.run()).text,/未提交搜索/);assert.equal(deny.actions.length,1);
  const invalid=setup([{action:'observe'},{...fill,text:'abc\n'},{...fill,text:'x;rm'},{action:'done',text:'停止'}]);
  await invalid.run();assert.equal(invalid.actions.length,0);
});

test('本机粘贴仅读取空状态及版本，只清理自己写入的那一版，异常也会清理',async()=>{
  for(const mode of ['ok','busy','race','exception','new-copy']){
    let rev=7,clear=0,writes=0,runs=0;const value={};
    const board={getChangeCount:()=>rev,hasDataSync:()=>mode==='busy'||writes>0,
      setDataSync(){writes++;rev+=mode==='race'?2:1},clearDataSync(){clear++}};
    const {pasteField}=computer('VisualClick','pasteField',{pasteboard:{getSystemPasteboard:()=>board,
      createData:()=>({getProperty:()=>value,setProperty:noop}),ShareOption:{LOCALDEVICE:4}},setTimeout:fn=>queueMicrotask(fn)});
    const run=()=>pasteField('社区',r=>{runs++;assert.equal(r,8);if(mode==='exception')throw Error('stop');if(mode==='new-copy')rev++;return 0});
    if(['busy','race','exception'].includes(mode))await assert.rejects(run(),/Clipboard|stop/);
    else assert.equal(await run(),0);
    assert.equal(value.shareOption,4);assert.equal(writes,mode==='busy'?0:1);
    assert.equal(runs,['busy','race'].includes(mode)?0:1);
    assert.equal(clear,['ok','exception'].includes(mode)?1:0);
  }
});

test('同目录复制、顺序合并仅创建副本，不允许复用来源名或替换路径',async()=>{
  for(const copy of [true,false]){
    const edit={action:copy?'file_copy':'file_merge',name:'副本.md',source:'甲.txt',second:copy?undefined:'乙.txt'};
    let actual;
    const e=setup([{...edit,name:'甲.txt'},{...edit,source:'../甲.txt'},edit],{document:async change=>{actual=change;return '完成'}},'合并到副本',{review:async()=>true});
    await e.run();assert.equal(actual.name,'副本.md');assert.equal(actual.source,'甲.txt');assert.equal(e.requests.length,3);
    const host=documentHost('原文');actual.name='记录.md';
    assert.match(await host.run(actual),/回读/);
    assert.ok(host.log.includes(copy?'原文':'原文\n原文'));
  }
});

test('英文填写告知输入法风险，已有剪贴板时只走原按键路径，不会覆盖或清空',async()=>{
  const reviews=[];
  const e=setup([{action:'observe'},{action:'fill',text:'harmony25',x:210,y:410},{action:'done',text:'已填写'}],
    {},'查找 harmony25',{review:async(t,d)=>{reviews.push(d);return true}});
  await e.run();
  assert.match(reviews[0],/输入法.*空剪贴板.*已有内容时改用逐字按键/);
  const board={getChangeCount:()=>8,hasDataSync:()=>true};
  const {pasteField}=computer('VisualClick','pasteField',{pasteboard:{getSystemPasteboard:()=>board,
    createData:()=>({getProperty:()=>({}),setProperty:noop}),ShareOption:{LOCALDEVICE:4}}});
  const versions=[];
  assert.equal(await pasteField('harmony25',async r=>{versions.push(r);return 0}),0);
  await assert.rejects(pasteField('Harmony25',async r=>versions.push(r)),/Clipboard busy/);
  assert.deepEqual(versions,[0]);
});

test('搜索窗口核对失败不会向模型发出新的回车机会，也不会报模型格式错误',async()=>{
  const calls=[];
  const e=setup([{action:'observe'},{action:'fill',text:'23',x:210,y:410},{action:'submit_search'}],{
    async pointer(frame,x,y,op){calls.push(op);if(op==='enter')throw Error('Changed')}
  },'站内搜索23',{review:async()=>true});
  const result=await e.run();
  assert.deepEqual(calls,['','enter']);
  assert.match(result.text,/核对.*未重试回车/);
  assert.equal(e.requests.length,3);
});

test('会话授权期间创建日程仍需独立核对，拒绝不写入',async()=>{
  for(const approved of [true,false]){
    let count=0;
    const e=setup([create],{},goal,{sharing:{use:async(client,signal,run)=>run({})},review:async(title,detail,button)=>{
      count++;assert.equal(button,'确认创建日程');assert.match(detail,/开会.*09:00/);
      return approved;
    }});
    const result=await e.run();
    assert.equal(count,1);assert.equal(e.events.length,approved?1:0);
    if(!approved)assert.match(result.text,/日程保持不变/);
  }
});
