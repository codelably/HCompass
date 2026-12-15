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
    navigateTo(route) { this.stack.push(route); }
  }
};
function load(file, names) {
  const source = readFileSync(path.join(__dirname, '..', file + '.ets'), 'utf8')
    .replace(/^import [^;]+;/gm, '').replace(/^export /gm, '');
  const js = stripTypeScriptTypes(source, { mode: 'transform' });
  const values = new Function(...Object.keys(symbols), js + '\nreturn {' + names + '};')(...Object.values(symbols));
  Object.assign(symbols, values);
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
  Object.assign(symbols, { UserRoutes: { Profile: 'profile' }, AuthRoutes: { Login: 'login' },
    getUserState: () => ({ isLoggedIn: () => authenticated }) });
  const { AuthModule } = load('packages/auth/src/main/ets/AuthModule', 'AuthModule');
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
