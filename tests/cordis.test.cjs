// 直接运行正式 ArkTS 源文件。跨 HAR 和 ArkTS 检查另由本地宿主构建验证。
const {test} = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const {stripTypeScriptTypes} = require('node:module');
const source = ['EffectScope','Contracts','Cordis'].map(name =>
  fs.readFileSync(path.join(__dirname,'../kits/cordis/src/main/ets',name+'.ets'),'utf8')
    .replace(/^import [^;]+;/gm,'').replace(/^export /gm,'')).join('\n');
const {Cordis, EffectScope, ServiceKey, EventKey} = new Function(
  stripTypeScriptTypes(source,{mode:'transform'}) +
    '\nreturn {Cordis,EffectScope,ServiceKey,EventKey}')();
const service = new ServiceKey('demo.service');
const status = new EventKey('demo.status');
const plugin = (id,apply,requires=[]) => ({id,apply,requires});

test('异步 LIFO，通知先执行，清理失败继续，共享关闭任务', async () => {
  const scope = new EffectScope(), log = [];
  scope.onCancel(()=>log.push('cancel'));
  scope.defer(()=>log.push('first'));
  scope.defer(()=>{throw Error('cleanup')});
  scope.defer(async()=>{log.push('begin');await Promise.resolve();log.push('end')});
  const closing = scope.close();
  assert.equal(scope.close(),closing);
  assert.equal(scope.isActive(),false);
  assert.throws(()=>scope.defer(()=>{}));
  assert.deepEqual(log,['cancel']);
  assert.equal((await closing)[0].message,'cleanup');
  assert.deepEqual(log,['cancel','begin','end','first']);
});

test('缺失、重复及环在 apply 前报错；失败后队列仍可用', async()=>{
  const host = new Cordis();
  let calls=0;
  const a=plugin('a',()=>calls++,['b']);
  await assert.rejects(host.mount([a]), /a -> b/);
  await assert.rejects(host.mount([a,a]), /duplicate/);
  await assert.rejects(host.mount([a,plugin('b',()=>calls++,['a'])]), /a -> b -> a/);
  assert.equal(calls,0);
  await host.mount([plugin('b',()=>calls++),a]);
  assert.equal(calls,2);
  await host.close();
});

test('跨宿主隔离，必须声明服务依赖，重名键不串值', async()=>{
  const one = new Cordis(), two = new Cordis();
  for (const [host,id] of [[one,1],[two,2]]) {
    await host.mount([plugin('p',c=>c.provide(service,{id}))]);
    await assert.rejects(host.mount([plugin('bad',c=>c.inject(service))]), /must require/);
    await assert.rejects(host.mount([plugin('bad',c=>c.provide(service,{}))]), /Duplicate service/);
    await host.mount([plugin('consumer',c=>{
      assert.equal(c.inject(service).id,id);
      assert.throws(()=>c.inject(new ServiceKey('demo.service')), /Missing service/);
    },['p'])]);
  }
  await one.close();assert.equal(two.list().length,2);await two.close();
});

test('逆序挂载，保护下游，显式级联并逆序等待异步清理',async()=>{
  const host = new Cordis(), log=[];
  const add=(id,requires)=>plugin(id,c=>{
    log.push(id);
    c.defer(async()=>{await Promise.resolve(); log.push('-'+id)});
  },requires);
  await host.mount([add('3',['2']),add('2',['1']),add('1',[])]);
  const snapshot=host.list();snapshot[2].requires.length=0;
  await assert.rejects(host.unmount('1'), /dependents/);
  await host.unmount('1',true);
  assert.deepEqual(log,['1','2','3','-3','-2','-1']);
  await host.close();
});

test('批次失败回收自己及本批服务、订阅，旧批保留', async()=>{
  const host=new Cordis(), log=[];
  let emitter;
  await host.mount([plugin('base',c=>{emitter=c})]);
  await assert.rejects(host.mount([
    plugin('first',c=>{c.provide(service,{});c.defer(()=>log.push('first'));c.on(status,()=>log.push('stale'))}),
    plugin('second',async c=>{c.defer(()=>{throw Error('bad cleanup')});throw Error('bad apply')})
  ]),e=>e.issues[0].pluginId==='second' && e.message.includes('bad apply'));
  await host.mount([plugin('first',c=>c.provide(service,{}))]);
  emitter.emit(status,'next');
  assert.deepEqual(log,['first']);await host.close();
});

test('批次提交前监听不可见，派发快照、手动退订及异常隔离',async()=>{
  const host=new Cordis(),log=[];
  let sender,off;
  await host.mount([plugin('base',c=>{sender=c})]);
  await host.mount([plugin('events',c=>{
    c.on(status,e=>{log.push(e);off();c.on(status,()=>log.push('late'))});
    off=c.on(status,()=>log.push('removed'));
    c.on(status,()=>{throw Error('handler')});
    sender.emit(status,'early');
    assert.throws(()=>c.emit(status,'early'),/during apply/);
  })]);
  assert.equal(sender.emit(status,'a').length,1);
  sender.emit(status,'b');
  assert.deepEqual(log,['a','b','late']);
  await host.close();assert.throws(()=>sender.emit(status,'stale'),/Inactive/);
});

test('重载替换服务并重建所有下游；无关实例保持原代次；失败恢复原定义',async()=>{
  const host=new Cordis(), seen=[];
  const provider=v=>plugin('p',c=>c.provide(service,{v}));
  await host.mount([plugin('other',()=>{}),plugin('child',c=>seen.push(c.inject(service).v),['p']),provider(1)]);
  const initial=host.list();
  await assert.rejects(host.reload(plugin('p',()=>{},['child'])),/cycle/);
  assert.deepEqual(host.list(),initial);
  await host.reload(provider(2));
  await assert.rejects(host.reload(plugin('p',()=>{})),e=>e.restored && /Missing service/.test(e.message));
  assert.deepEqual(seen,[1,2,2]);
  assert.equal(host.list()[0].generation,initial[0].generation);
  assert.ok(host.list()[2].generation>initial[2].generation);
  await host.close();
});

test('清理出错停止重挂，避免重复占用资源',async()=>{
  const host=new Cordis();
  await host.mount([plugin('p',c=>c.defer(()=>{throw Error('release')}))]);
  await assert.rejects(host.reload(plugin('p',()=>{})),e=>!e.restored&&e.issues.length===1);
  assert.deepEqual(host.list(),[]);await host.close();
});

test('异步 apply 中关闭，同步取消、晚到结果拒绝、未提交的排队任务取消',async()=>{
  const host=new Cordis(),started=Promise.withResolvers(), log=[];
  const pending=host.mount([plugin('p',async c=>{
    c.defer(()=>log.push('released'));
    await new Promise(resolve=>{c.onCancel(resolve);started.resolve()});
    c.provide(service,{});
  })]);
  await started.promise;
  const queued=host.mount([plugin('late',()=>log.push('wrong'))]);
  const closing=host.close();
  assert.equal(closing,host.close());
  await assert.rejects(pending,/Inactive/);
  await assert.rejects(queued,/closed/);
  await closing;
  assert.deepEqual(log,['released']);assert.deepEqual(host.list(),[]);
});

test('100 次重挂不残留监听器，旧 Context 失效',async()=>{
  const host=new Cordis();let sender,calls=0,old;
  await host.mount([plugin('base',c=>{sender=c})]);
  for(let i=0;i<100;i++){
    await host.mount([plugin('listener',c=>{old=c;c.on(status,()=>calls++)})]);
    sender.emit(status,{});await host.unmount('listener');
    sender.emit(status,{});assert.equal(old.isActive(),false);
  }
  assert.equal(calls,100);await host.close();
});

test('重建原定义也失败时不留下半棵依赖树，错误包含两个失败原因',async()=>{
  const host = new Cordis();
  let count=0;
  await host.mount([plugin('other',()=>{}),plugin('p',()=>{
    if (++count>1) throw Error('old unavailable');
  }),plugin('child',()=>{},['p'])]);
  await assert.rejects(host.reload(plugin('p',()=>{throw Error('new unavailable')})),
    e=>!e.restored && /new unavailable.*restore failed.*old unavailable/.test(e.message));
  assert.deepEqual(host.list().map(p=>p.id),['other']);
  await host.close();
});

test('关闭时先取消和清理下游，取消通知报错不影响回收',async()=>{
  const host=new Cordis(), log=[];
  const add=(id,deps)=>plugin(id,c=>{
    c.onCancel(()=>{log.push('cancel '+id);if(id==='child')throw Error('failed')});
    c.defer(()=>{log.push('release '+id)});
  },deps);
  await host.mount([add('child',['root']),add('root',[])]);
  const issues=await host.close();
  assert.deepEqual(issues.map(i=>i.pluginId),['child']);
  assert.deepEqual(log,['cancel child','cancel root','release child','release root']);
});

test('文档示例使用正式导出，重载后消息仅送达一次',async()=>{
  const sample=fs.readFileSync(path.join(__dirname,'../kits/cordis/example/CordisExample.ets'),'utf8')
    .replace(/^import [^;]+;/gm,'').replace(/^export /gm,'');
  const run=new Function('Cordis','ServiceKey','EventKey',
    stripTypeScriptTypes(sample,{mode:'transform'})+'\nreturn runCordisExample;')(Cordis,ServiceKey,EventKey);
  assert.equal(await run(),'你好，小明 / 欢迎，小明');
});
