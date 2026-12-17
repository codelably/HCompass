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
    for (const dir of ['', 'entry']) {
      assert.doesNotMatch(fs.readFileSync(path.join(dest, dir, 'oh-package.json5'), 'utf8'), /@codelably\/hcasthub|kits\//);
    }
    for (const file of ['signature', 'kits', 'local.properties', 'oh_modules', 'entry/build', 'core/module/oh_modules']) {
      assert.equal(fs.existsSync(path.join(dest, file)), false, file);
    }
    assert.equal(profile.includes('./packages/demo'), preset === 'full');
    assert.equal(profile.includes('./second'), preset === 'multi');
    assert.notEqual(cli(root, 'init', dest, preset).status, 0);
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
