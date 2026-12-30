// Node 24. 运行真实注册器与容器，只有平台、日志和导航栈由替身提供。
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { stripTypeScriptTypes } = require('node:module');
const { readFileSync } = require('node:fs');
const path = require('node:path');
const symbols = {
  Logger: { info() {}, error() {} },
  CoreServiceKeys: { NavigationService: Symbol('navigation') },
  SymbolToString: String,
  NavigationService: class {
    constructor(stack) { this.stack = stack; this.guards = []; }
    registerGuard(guard) { this.guards.push(guard); }
    clearGuards() { this.guards = []; }
    dispose() { this.clearGuards(); }
    navigateTo(route) { this.stack.push(route); }
  }
};
function load(file, names, bindings = symbols) {
  const source = readFileSync(path.join(__dirname, '..', file + '.ets'), 'utf8')
    .replace(/^import [^;]+;/gm, '').replace(/^export /gm, '');
  const js = stripTypeScriptTypes(source, { mode: 'transform' });
  const values = new Function(...Object.keys(bindings), js + '\nreturn {' + names + '};')(...Object.values(bindings));
  Object.assign(bindings, values);
  return values;
}
load('core/di/src/main/ets/ServiceContainer', 'ServiceContainer');
load('core/module/src/main/ets/ModuleRegistry', 'ModuleRegistry');
const { ModuleHost } = load('core/module/src/main/ets/ModuleHost', 'ModuleHost');

test('依赖反序注册、并发启动、冻结、逆序销毁', async () => {
  const host = new ModuleHost(), r = host.registry, steps = [];
  const feature = (moduleId, dependencies) => ({ moduleId, dependencies,
    onInit() { steps.push(moduleId); }, onDestroy() { steps.push('-' + moduleId); } });
  r.registerAll([feature('b', ['a']), feature('a')]);
  assert.throws(() => r.register(feature('a')), /Duplicate/);
  const start = r.bootstrap();
  assert.equal(r.bootstrap(), start);
  assert.throws(() => r.register(feature('late')), /closed/);
  await start;
  assert.equal(r.isBootstrapped(), true);
  assert.equal(r.getModuleState('b'), 'initialized');
  host.destroy();
  host.destroy();
  assert.deepEqual(steps, ['a', 'b', '-b', '-a']);
  await assert.rejects(r.bootstrap(), /destroyed/);
});

test('缺失依赖和环在业务钩子前失败，兼容模式仍允许缺失依赖', async () => {
  for (const cycle of [true, false]) {
    let count = 0;
    const r = new ModuleHost().registry;
    r.register({ moduleId: 'first', onInit: () => count++ });
    r.register({ moduleId: 'user', dependencies: ['auth'] });
    if (cycle) r.register({ moduleId: 'auth', dependencies: ['user'] });
    await assert.rejects(r.bootstrap(), cycle ? /user -> auth -> user/ : /Missing dependency: auth/);
    assert.equal(count, 0);
    assert.equal(r.getModuleState('user'), 'failed');
  }
  const legacy = new ModuleHost(false);
  legacy.registry.register({ moduleId: 'user', dependencies: ['auth'] });
  await legacy.registry.bootstrap();
});

test('中途销毁后不提交迟到结果，也不初始化下一个模块', async () => {
  const h = new ModuleHost(), r = h.registry;
  const gate = Promise.withResolvers();
  let active, count = 0;
  r.register({ moduleId: 'slow', async onInit(ctx) { active = ctx.isActive; await gate.promise; },
    onDestroy() { count++; } });
  r.register({ moduleId: 'later', onInit() { count++; }, onDestroy() { count++; } });
  const start = r.bootstrap();
  await Promise.resolve();
  assert.equal(active(), true);
  h.destroy();
  gate.resolve();
  await assert.rejects(start, /destroyed/);
  assert.equal(active(), false);
  assert.equal(r.isBootstrapped(), false);
  assert.equal(count, 1);
});

test('诊断保留模块、阶段和错误，失败只清理一次', async () => {
  const h = new ModuleHost(), steps = [];
  h.registry.register({ moduleId: 'a', onDestroy() { steps.push('a'); } });
  h.registry.register({ moduleId: 'b', onInit() { throw Error('bad init'); },
    onDestroy() { steps.push('b'); throw Error('bad destroy'); } });
  await assert.rejects(h.registry.bootstrap(), /b \[onInit\] bad init/);
  const snapshot = h.registry.getDiagnostics()[1];
  assert.equal(snapshot.error, 'bad init');
  snapshot.phase = 'other';
  assert.equal(h.registry.getDiagnostics()[1].phase, 'onInit');
  h.destroy();
  assert.deepEqual(steps, ['b', 'a']);
});

test('宿主之间允许同名服务、路由和守卫，宿主内拒绝冲突', async () => {
  const hosts = [new ModuleHost(), new ModuleHost()];
  for (const [i, host] of hosts.entries()) {
    host.bindNavigation([]);
    host.registry.register({ moduleId: 'm', registerServices(c) { c.register('key', () => i); },
      registerRoutes(r) { r.register('home', i); }, registerGuards(n) { n.registerGuard({}); } });
    await host.registry.bootstrap();
    assert.throws(() => host.container.register('key', () => 3), /Duplicate service/);
    assert.throws(() => host.routes.register('home', 3), /Duplicate route/);
  }
  hosts[0].destroy();
  assert.throws(() => hosts[0].bindNavigation([]), /destroyed/);
  assert.equal(hosts[0].routes.getBuilder('home'), undefined);
  assert.equal(hosts[1].routes.getBuilder('home'), 1);
  assert.equal(hosts[1].container.resolve('key'), 1);
  assert.equal(hosts[1].container.resolve(symbols.CoreServiceKeys.NavigationService).guards.length, 1);
});

test('认证守卫绑定本入口，未登录转登录，已登录放行', async () => {
  let authenticated = false;
  const env = { UserRoutes: { Profile: 'profile' }, AuthRoutes: { Login: 'login' },
    getUserState: () => ({ isLoggedIn: () => authenticated }) };
  const { AuthModule } = load('packages/auth/src/main/ets/AuthModule', 'AuthModule', env);
  const h = new ModuleHost(), stack = [], nav = h.bindNavigation(stack);
  new AuthModule().registerGuards(nav);
  const guard = nav.guards[0], target = { targetRoute: 'profile' };
  assert.equal(guard.canActivate(target), false);
  guard.onReject(target, {});
  assert.deepEqual(stack, ['login']);
  authenticated = true;
  assert.equal(guard.canActivate(target), true);
  h.destroy();
  assert.equal(nav.guards.length, 0);
  const missing = new ModuleHost().registry;
  missing.register({ moduleId: 'auth', registerGuards() {} });
  await assert.rejects(missing.bootstrap(), /registerGuards.*NavigationService/);
});

test('宿主独占上下文，失败释放后可重建，旧宿主不能解绑新宿主', async () => {
  const owner = {}, old = new ModuleHost(), next = new ModuleHost();
  old.attach(owner);
  old.attach(owner);
  assert.equal(ModuleHost.requireHost(owner), old);
  assert.throws(() => next.attach(owner), /already attached/);
  assert.throws(() => old.attach({}), /already attached/);
  assert.throws(() => ModuleHost.requireHost(undefined), /No ModuleHost/);
  const nav = old.bindNavigation([]);
  old.registry.register({
    moduleId: 'bad',
    registerServices(c) { c.register('client', () => ({})); },
    registerRoutes(r) { r.register('home', {}); },
    registerGuards(n) { n.registerGuard({}); },
    onInit() { throw Error('broken'); }
  });
  await assert.rejects(old.registry.bootstrap(), /bad \[onInit\] broken/);
  assert.equal(ModuleHost.find(owner), undefined);
  assert.equal(old.container.size, 0);
  assert.equal(old.routes.getBuilder('home'), undefined);
  assert.equal(nav.guards.length, 0);
  assert.equal(old.registry.getDiagnostics()[0].error, 'broken');
  assert.throws(() => old.attach(owner), /destroyed/);
  assert.throws(() => old.container.register('late', () => 1), /disposed/);
  assert.throws(() => old.routes.register('late', {}), /disposed/);
  next.attach(owner);
  await next.registry.bootstrap();
  old.destroy();
  assert.equal(ModuleHost.find(owner), next);
  next.destroy();
  assert.equal(ModuleHost.find(owner), undefined);
});

test('关闭先同步逆序取消和销毁，再异步逆序释放，错误隔离且关闭任务唯一', async () => {
  const h = new ModuleHost(), log = [];
  let ctx;
  const feature = (moduleId) => ({
    moduleId,
    onInit(c) {
      ctx = c;
      c.onCancel(() => { log.push('cancel ' + moduleId); });
      c.onCancel(() => { if (moduleId === 'b') throw Error('abort'); });
      c.defer(() => { log.push('last ' + moduleId); });
      c.defer(async () => {
        await Promise.resolve();
        log.push('first ' + moduleId);
        if (moduleId === 'a') throw Error('drain');
      });
    },
    onDestroy() {
      assert.ok(h.container.has('service'));
      log.push('destroy ' + moduleId);
      if (moduleId === 'b') throw Error('destroy');
    }
  });
  h.container.register('service', () => 1);
  h.registry.registerAll([feature('a'), feature('b')]);
  await h.registry.bootstrap();
  const done = h.close();
  assert.equal(h.close(), done);
  assert.equal(ctx.isActive(), false);
  assert.throws(() => ctx.defer(() => {}), /destroyed/);
  assert.deepEqual(log, ['cancel b', 'cancel a', 'destroy b', 'destroy a']);
  assert.equal(h.container.has('service'), false);
  h.destroy();
  assert.deepEqual(await done, [
    { moduleId: 'b', phase: 'onCancel', error: 'abort' },
    { moduleId: 'b', phase: 'onDestroy', error: 'destroy' },
    { moduleId: 'a', phase: 'defer', error: 'drain' }
  ]);
  assert.deepEqual(log.slice(4), ['first b', 'last b', 'first a', 'last a']);
});

test('初始化中关闭会同步中止，等待在途任务退出才回收，不允许迟到注册', async () => {
  const h = new ModuleHost(), entered = Promise.withResolvers(), exit = Promise.withResolvers(), log = [];
  h.registry.register({
    moduleId: 'waiting',
    async onInit(ctx) {
      ctx.onCancel(() => { log.push('cancel'); exit.resolve(); });
      ctx.defer(() => { log.push('cleanup'); });
      entered.resolve();
      await exit.promise;
      assert.equal(ctx.isActive(), false);
      assert.throws(() => ctx.container.register('late', () => 1), /disposed/);
      assert.throws(() => ctx.onCancel(() => {}), /destroyed/);
      log.push('return');
    }
  });
  const start = h.registry.bootstrap();
  await entered.promise;
  h.destroy();
  assert.deepEqual(log, ['cancel']);
  await assert.rejects(start, /destroyed/);
  assert.deepEqual(await h.close(), []);
  assert.deepEqual(log, ['cancel', 'return', 'cleanup']);
});

test('从未启动或依赖预检失败时同样释放，独立注册器不清空外部容器', async () => {
  const h = new ModuleHost();
  h.container.register('owned', () => 1);
  h.registry.register({ moduleId: 'bad', dependencies: ['missing'] });
  await assert.rejects(h.registry.bootstrap(), /Missing dependency/);
  assert.equal(h.container.size, 0);
  assert.equal(h.registry.getDiagnostics()[0].phase, 'dependencies');
  await h.close();
  const other = new ModuleHost();
  other.container.register('external', () => 42);
  const registry = new symbols.ModuleRegistry({
    container: other.container, routeRegistry: other.routes, strict: true
  });
  registry.register({ moduleId: 'bad', dependencies: ['missing'] });
  await assert.rejects(registry.bootstrap());
  await registry.close();
  assert.equal(other.container.resolve('external'), 42);
  await other.close();
  assert.equal(other.container.size, 0);
});

test('同一运行环境中切换全局容器，A 的真实主页导航仍只推入 A 栈', async () => {
  const env = {
    ...symbols, NavPathStack: class {}, MainRoutes: { Main: 'home' },
    MAIN_NAV_SVC_KEY: 'main.nav', MainNavWrapper: {}
  };
  delete env.NavigationService;
  delete env.ModuleHost;
  load('core/di/src/main/ets/GlobalContainer', 'setContainer,getContainer,resetContainer', env);
  load('core/navigation/src/main/ets/GuardManager', 'GuardManager', env);
  load('core/navigation/src/main/ets/NavigationService', 'NavigationService', env);
  const { ModuleHost: Host } = load('core/module/src/main/ets/ModuleHost', 'ModuleHost', env);
  load('packages/main/src/main/ets/services/MainNavSvcImpl', 'MainNavSvcImpl', env);
  load('packages/main/src/main/ets/MainModule', 'MainModule', env);
  const a = new Host(), b = new Host(), paths = [];
  for (const [id, host] of [['a', a], ['b', b]]) {
    env.setContainer(host.container);
    host.bindNavigation({
      pushPath(item) { paths.push([id, item.name]); },
      async pushDestinationByName(name) { paths.push([id, name]); }
    });
    host.registry.register(new env.MainModule());
    await host.registry.bootstrap();
  }
  const service = a.container.resolve('main.nav');
  service.toMain();
  await new Promise(resolve => setImmediate(resolve));
  assert.deepEqual(paths, [['a', 'home']]);
  b.destroy();
  service.toMain();
  await new Promise(resolve => setImmediate(resolve));
  assert.deepEqual(paths, [['a', 'home'], ['a', 'home']]);
  const nav = a.container.resolve(env.CoreServiceKeys.NavigationService);
  const gate = Promise.withResolvers();
  let rejects = 0;
  nav.registerGuard({
    async canActivate(ctx) {
      await gate.promise;
      return ctx.targetRoute !== 'reject';
    },
    onReject() { rejects++; }
  });
  const push = nav.navigateTo('delayed');
  const result = nav.navigateToForResult('result');
  const direct = nav.navigateToWithResult('direct');
  const rejected = nav.navigateTo('reject');
  a.destroy();
  gate.resolve(true);
  assert.equal(await push, false);
  assert.equal(await result, undefined);
  assert.equal(await direct, false);
  assert.equal(await rejected, false);
  assert.equal(rejects, 0);
  assert.equal(nav.getPathStack(), null);
  assert.throws(() => nav.getStack(), /disposed/);
  assert.equal(nav.getGuardManager().size, 0);
  assert.throws(() => nav.registerGuard({}), /disposed/);
  assert.equal(paths.length, 2);
});

test('并发获取用户信息按各自宿主的响应配置解析，fromResult 不读取全局容器', async () => {
  let globalReads = 0;
  const env = {
    CoreServiceKeys: { HttpClient: Symbol('http') }, ObjectAssign: Object.assign,
    getContainer() { globalReads++; throw Error('Unexpected global container'); }
  };
  load('core/network/src/main/ets/ResponseParser', 'DEFAULT_PARSER_CONFIG', env);
  for (const name of ['DefaultResponseParser', 'NetworkResult', 'RequestHelper']) {
    load('core/network/src/main/ets/' + name, name, env);
  }
  load('packages/user/src/main/ets/services/datasource/UserInfoNetworkDataSourceImpl',
    'UserInfoNetworkDataSourceImpl', env);
  const hosts = [new ModuleHost(), new ModuleHost()];
  const requests = hosts.map((host, index) => {
    const successCode = 201 + index, dataField = 'payload' + index;
    host.container.register(env.CoreServiceKeys.HttpClient, () => ({
      getConfig: () => ({ responseParser: { successCode, dataField, codeField: 'status' } }),
      get: async () => ({ status: successCode, [dataField]: { id: index } })
    }));
    const source = new env.UserInfoNetworkDataSourceImpl(host.container);
    return env.RequestHelper.fromResult(source.getPersonInfo()).toast(false).execute();
  });
  assert.deepEqual(await Promise.all(requests), [{ id: 0 }, { id: 1 }]);
  assert.equal(globalReads, 0);
  await Promise.all(hosts.map(host => host.close()));
});
