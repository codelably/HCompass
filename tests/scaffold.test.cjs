const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const root = path.resolve(__dirname, '..');

function cli(base, ...args) {
  return spawnSync(process.execPath, [path.join(base, 'tools/hcompass.cjs'), ...args], { encoding: 'utf8' });
}
function ok(result) {
  assert.equal(result.status, 0, result.stderr);
}
for (const preset of ['minimal', 'multi', 'full', 'no-demo']) {
  test('生成并检查 ' + preset, t => {
    const tmp = fs.mkdtempSync(path.join(require('node:os').tmpdir(), 'hc-test-'));
    t.after(() => fs.rmSync(tmp, { recursive: true, force: true }));
    const dest = path.join(tmp, 'app');
    ok(cli(root, 'init', dest, preset));
    const profile = fs.readFileSync(path.join(dest, 'build-profile.json5'), 'utf8');
    assert.doesNotMatch(profile, /signingConfig|password|kits\//i);
    const { app } = JSON.parse(fs.readFileSync(path.join(dest, 'AppScope/app.json5'), 'utf8'));
    assert.equal(app.versionName, '1.0.0');
    assert.equal(app.versionCode, 1000000);
    assert.equal(app.vendor, 'example');
    for (const dir of ['', 'entry']) {
      assert.doesNotMatch(fs.readFileSync(path.join(dest, dir, 'oh-package.json5'), 'utf8'), /@codelably\/(?:hcasthub|cordis|harness[\w-]*)|kits\//);
    }
    for (const file of ['signature', 'kits', 'local.properties', 'oh_modules', 'entry/build', 'core/module/oh_modules']) {
      assert.equal(fs.existsSync(path.join(dest, file)), false, file);
    }
    for (const name of preset === 'multi' ? ['entry', 'second'] : ['entry']) {
      const dir = path.join(dest, name, 'src/main/ets');
      const ability = fs.readFileSync(path.join(dir, 'entryability/EntryAbility.ets'), 'utf8');
      const page = fs.readFileSync(path.join(dir, 'view/EntryPage.ets'), 'utf8');
      assert.match(ability, /host\.attach\((?:this\.)?context\)/);
      assert.doesNotMatch(ability + page, /HostStore|(?:get|set)(?:Container|ModuleRegistry)\(/);
    }
    // Hvigor validates referenced files even when obfuscation is disabled.
    for (const {srcPath} of JSON.parse(profile).modules) {
      const dir = path.join(dest, srcPath);
      const settings = fs.readFileSync(path.join(dir, 'build-profile.json5'), 'utf8');
      for (const [, rule] of settings.matchAll(/"(\.\/[\w.-]+-rules\.txt)"/g)) {
        assert.ok(fs.statSync(path.join(dir, rule)).isFile(), srcPath + '/' + rule);
      }
    }
    assert.equal(profile.includes('./packages/demo'), preset === 'full');
    assert.equal(profile.includes('./second'), preset === 'multi');
    assert.notEqual(cli(root, 'init', dest, preset).status, 0);
    assert.equal(fs.existsSync(path.join(dest, 'tools/operators')), false);
    if (preset === 'minimal') {
      ok(cli(dest, 'add', 'order', 'service'));
      ok(cli(dest, 'add', 'report', 'route'));
      assert.notEqual(cli(dest, 'add', 'order').status, 0);
      assert.notEqual(cli(dest, 'add', '../outside').status, 0);
      const main = fs.readFileSync(path.join(dest, 'entry/src/main/ets/entryability/EntryAbility.ets'), 'utf8');
      assert.match(main, /module.register\(createReportModule\(\)\)/);
    }
    ok(cli(dest, 'check'));
    fs.renameSync(path.join(dest, 'core/di'), path.join(dest, 'core/broken'));
    assert.notEqual(cli(dest, 'check').status, 0);
  });
}

test('检查本地 HAR 和模块内的 Native 类型声明，缺失文件不能通过', t => {
  const tmp = fs.mkdtempSync(path.join(require('node:os').tmpdir(), 'hc-deps-'));
  t.after(() => fs.rmSync(tmp, { recursive: true, force: true }));
  const app = path.join(tmp, 'app');
  ok(cli(root, 'init', app, 'minimal'));
  const dir = path.join(app, 'entry');
  const manifest = path.join(dir, 'oh-package.json5');
  const pkg = JSON.parse(fs.readFileSync(manifest, 'utf8'));
  const native = 'src/main/cpp/types/libtest';
  const types = path.join(dir, native, 'Index.d.ts');
  fs.mkdirSync(path.dirname(types), { recursive: true });
  fs.writeFileSync(path.join(dir, native, 'oh-package.json5'),
    JSON.stringify({ name: 'libtest.so', types: 'Index.d.ts' }));
  pkg.dependencies['libtest.so'] = 'file:./' + native;
  pkg.dependencies['@example/local'] = 'file:./local.har';
  fs.writeFileSync(manifest, JSON.stringify(pkg));
  fs.writeFileSync(path.join(dir, 'local.har'), '');
  assert.notEqual(cli(app, 'check').status, 0);
  fs.writeFileSync(types, 'export const version: string;');
  ok(cli(app, 'check'));
  fs.unlinkSync(path.join(dir, 'local.har'));
  assert.notEqual(cli(app, 'check').status, 0);
});

test('harness 模板只复制智能体依赖、保留本地映射和标准模块扩展点', t => {
  const tmp = fs.mkdtempSync(path.join(require('node:os').tmpdir(), 'hc-harness-'));
  t.after(() => fs.rmSync(tmp, { recursive:true, force:true }));
  const dest = path.join(tmp, 'studio');
  ok(cli(root, 'init', dest, 'harness', 'com.example.studio'));
  assert.deepEqual(fs.readdirSync(path.join(dest,'kits')).sort(), ['cordis','harness','harness-computer','harness-llm','harness-ui']);
  const config = JSON.parse(fs.readFileSync(path.join(dest,'oh-package.json5'),'utf8'));
  assert.equal(config.overrides['@codelably/harness-llm'],'file:./kits/harness-llm');
  const profile = fs.readFileSync(path.join(dest,'build-profile.json5'),'utf8');
  assert.doesNotMatch(profile,/signingConfig|password|hcasthub/i);
  assert.ok(fs.existsSync(path.join(dest, 'tools/operators/server.cjs')));
  assert.equal(fs.existsSync(path.join(dest, 'tools/operators/node_modules')), false);
  assert.match(profile,/packages\/harness-workbench/);
  ok(cli(dest, 'add', 'report', 'route'));
  ok(cli(dest, 'check'));
});

test('本地扩展模板、版本锁、脚本拒绝与 HAR 静态登记',t=>{
  const tmp=fs.mkdtempSync(path.join(require('node:os').tmpdir(),'hc-plugin-'));
  t.after(()=>fs.rmSync(tmp,{recursive:true,force:true}));
  const app=path.join(tmp,'host');
  ok(cli(root,'init',app,'harness'));
  const run=(tool,...args)=>require('node:child_process').spawnSync(process.execPath,
    ['tools/harness-'+tool+'.cjs',...args],{cwd:app,encoding:'utf8'});
  ok(run('registry','check'));
  ok(run('registry','init','example.notes','skill'));
  const base=path.join(app,'packages/harness-workbench/registry');
  const catalog=path.join(base,'catalog.json');
  const row=JSON.parse(fs.readFileSync(catalog,'utf8'));
  row.bundles.push('example.notes');
  fs.writeFileSync(catalog,JSON.stringify(row));
  assert.notEqual(run('registry','build').status,0);
  row.revision++;
  fs.writeFileSync(catalog,JSON.stringify(row));
  ok(run('registry','build'));
  ok(run('registry','check'));
  fs.writeFileSync(path.join(base,'example.notes','script.js'),'throw Error()');
  assert.notEqual(run('registry','check').status,0);
  ok(run('native','init','example.text'));
  ok(run('native','link','example.text'));
  ok(run('native','check'));
  ok(cli(app,'check'));
  assert.notEqual(run('native','link','example.text').status,0);
  assert.match(fs.readFileSync(path.join(app,'packages/harness-workbench/src/main/ets/NativeRegistry.generated.ets'),'utf8'),/@example\/harness-plugin-text/);
  const plugin=path.join(app,'kits/harness-plugin-example-text');
  fs.appendFileSync(path.join(plugin,'Index.ets'),'// changed');
  assert.notEqual(run('native','check').status,0);
  const manifest=path.join(plugin,'harness-plugin.json');
  const m=JSON.parse(fs.readFileSync(manifest,'utf8'));
  m.permissions=['ohos.permission.INTERNET'];
  fs.writeFileSync(manifest,JSON.stringify(m));
  assert.notEqual(run('native','check').status,0);
});

test('API 24 系统智能体入口仅存在于独立宿主，普通工作台仍用 API 23',t=>{
  const tmp=fs.mkdtempSync(path.join(require('node:os').tmpdir(),'hc-agent-'));
  t.after(()=>fs.rmSync(tmp,{recursive:true,force:true}));
  for(const preset of ['harness-agent','harness']){
    const dest=path.join(tmp,preset);
    ok(cli(root,'init',dest,preset));
    const read=f=>JSON.parse(fs.readFileSync(path.join(dest,f),'utf8'));
    assert.equal(read('packages/harness-workbench/oh-package.json5').dependencies['@codelably/harness-computer'],
      'file:../../kits/harness-computer');
    assert.ok(read('build-profile.json5').modules.some(m=>m.name==='codelably_harness_computer'));
    assert.equal(read('kits/harness-computer/src/main/module.json5').module.requestPermissions, undefined);
    const config=read('build-profile.json5').app.products[0];
    const entry=read('entry/src/main/module.json5').module;
    const capture=entry.requestPermissions.filter(row=>row.name==='ohos.permission.CUSTOM_SCREEN_CAPTURE');
    assert.deepEqual(capture,[{name:'ohos.permission.CUSTOM_SCREEN_CAPTURE',reason:'$string:pc_window_check',
      usedScene:{abilities:[entry.mainElement],when:'inuse'}}]);
    assert.ok(read('entry/src/main/resources/base/element/string.json').string.some(row=>row.name==='pc_window_check'&&row.value.includes('滚动方向')));
    assert.ok(!entry.requestPermissions.some(row=>row.name==='ohos.permission.VISIBLE_WINDOW_INFO'));
    for(const name of ['ohos.permission.READ_CALENDAR','ohos.permission.WRITE_CALENDAR']){
      assert.deepEqual(entry.requestPermissions.filter(row=>row.name===name),
        [{name,reason:'$string:pc_calendar',usedScene:{abilities:[entry.mainElement],when:'inuse'}}]);
    }
    assert.ok(read('entry/src/main/resources/base/element/string.json').string.some(row=>row.name==='pc_calendar'&&row.value.includes('日程')));
    const profile='entry/src/main/resources/base/profile/agent_config.json';
    const page=fs.readFileSync(path.join(dest,'entry/src/main/ets/view/EntryPage.ets'),'utf8');
    assert.equal(page.includes('AgentPanel({'),preset==='harness-agent');
    assert.equal(page.includes('openAgent: () => { this.panel = true; }'),preset==='harness-agent');
    if(preset==='harness'){
      assert.equal(config.compatibleSdkVersion,'6.1.0(23)');
      assert.equal(entry.extensionAbilities,undefined);
      assert.ok(!fs.existsSync(path.join(dest,profile)));
    }else{
      assert.equal(config.compatibleSdkVersion,'6.1.1(24)');
      assert.equal(entry.extensionAbilities[0].type,'agent');
      assert.equal(entry.extensionAbilities[0].metadata[0].resource,'$profile:agent_config');
      const [card]=read(profile).agentCards;
      assert.deepEqual(card.skills.map(s=>s.id),['notes.outline']);
      assert.equal(card.agentId,'hcompass_notes');
      assert.equal(read('entry/oh-package.json5').dependencies['@codelably/harness'],'file:../kits/harness');
    }
  }
});
